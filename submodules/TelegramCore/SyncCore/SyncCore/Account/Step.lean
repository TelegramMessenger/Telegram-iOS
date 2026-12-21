import SyncCore.Account.Boundary
import SyncCore.Account.Sequencing

/-!
The account domain's machine: today's operation queue (`StateOperationQueue`; the map's "Ingress and the operation
queue", "The push path", "The poll path"), every one of its kinds, as a total function from a state and an input to a
state and effects. Only the head of the queue runs (invariant 1); it waits for one token, and an input with any other
token changes nothing (invariants 3 and 5 by construction). Today's open issues are reproduced: Q4-order (a newer
chain's events overtake a batch's when a barrier or a prebuilt replay is queued), Q5 (pushes arriving during a gap
wait are dropped), Q6 (the restart arm polls again at once), Q7 (the barrier probes only when alone).
-/

namespace SyncCore.Account

inductive Op (H : Type) where
  /-- A poll; the events its chain has gathered. -/
  | fetchDifference (events : Array H)
  /-- Absorbs pushes until its 0 ms timer fires; their sources with them. -/
  | batchUpdates (groups : Array (UpdateGroup H)) (sources : Array H)
  | gapWait
  | processBatch (groups : Array (UpdateGroup H)) (sources : Array H)
  /-- Replayed states' events, delivered in their turn. -/
  | dispatchEvents (events : Array H)
  /-- `addCustomOperation`'s signal, by the host's id. -/
  | custom (id : Nat)
  /-- `pollStateUpdateCompletion`'s subscribers (the host's ids) and the incoming message ids delivered meanwhile. -/
  | stateBarrier (subscribers : List Nat) (incoming : Array H)
  /-- A final state built outside the queue (`addReplayAsynchronouslyBuiltFinalState`), replayed in its turn. -/
  | replayPrebuilt (finalState : H)
  deriving DecidableEq, Repr, Inhabited

/-- What a running commit was for, and what follows it. -/
inductive AfterCommit (H : Type) where
  | batch (followUp : FollowUp) (state : Option AccountState)
  | difference (isSlice : Bool) (events : Array H) (state : AccountState)
  | prebuilt
  deriving DecidableEq, Repr, Inhabited

/-- What the running head waits for. -/
inductive Running (H : Type) where
  | readInputs (token : Token)
  | timer (token : Token)
  | request (token : Token) (request : Request) (failures : Nat)
  /-- The backoff before the request goes out again. -/
  | retry (token : Token) (request : Request) (failures : Nat)
  | commit (token : Token) (after : AfterCommit H)
  /-- The wait before a reset to `pts` (`consecutiveResetDelay`). -/
  | resetWait (token : Token) (pts : Nat)
  | reset (token : Token) (pts : Nat)
  /-- A first launch's commit (M8b): the state the batch `batch` answered, installed with its pages; `failures`, the
  backoff's count if it writes nothing. -/
  | firstLaunchCommit (token : Token) (batch : Token) (state : AccountState) (failures : Nat)
  /-- The coordinator's answer to the chain's end; the chain's events. -/
  | endChain (token : Token) (events : Array H)
  | dispatch (token : Token)
  | custom (token : Token)
  | probe (token : Token)
  deriving DecidableEq, Repr, Inhabited

/-- The channel-reset coordinator's context, as far as the poll cycle's end is concerned. -/
inductive ChannelResets (H : Type) where
  | none
  /-- A context took a chain's end (its events already delivered): `catchingUp` until it ends. -/
  | awaiting
  /-- The context ended while the coordinator was answering the chain's end, with these events. -/
  | endedEarly (events : Option H)
  deriving DecidableEq, Repr, Inhabited

structure Entry (H : Type) where
  op : Op H
  running : Option (Running H)
  deriving DecidableEq, Repr, Inhabited

structure State (H : Type) where
  policy : Policy
  /-- The account state as the store holds it, as far as this core's commits and reads tell. -/
  stored : Option AccountState
  queue : List (Entry H)
  status : SyncStatus
  nextToken : Nat
  /-- differenceTooLong resets in a row (`consecutiveResetCount`); any other poll outcome sets it to 0. -/
  resets : Nat
  channelResets : ChannelResets H
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State H
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

/-- `isUpdating` starts true: catching up until the first poll cycle ends. -/
def initial (policy : Policy) : State H :=
  { policy, stored := none, queue := [], status := .catchingUp, nextToken := 0, resets := 0, channelResets := .none }

def Running.token : Running H → Token
  | .readInputs token | .timer token | .request token _ _ | .retry token _ _ | .commit token _ | .resetWait token _
  | .reset token _ | .firstLaunchCommit token _ _ _ | .endChain token _ | .dispatch token | .custom token
  | .probe token => token

/-- The head is running and waits for `t`. -/
def State.awaits (s : State H) (t : Token) : Bool :=
  match s.queue with
  | { running := some running, .. } :: _ => running.token == t
  | _ => false

/-- `retryRequest`'s delay before the n-th retry in a row: 0.2 s more per failure, at most 5 s. -/
def retryDelay (failures : Nat) : Nat := min 5000 (200 * failures)

/-- A push batch's plan (`runProcessBatch`): the sequenced updates and merges, and the state when a span applied,
guarded by the state it applied to. -/
def batchPlan (stored : AccountState) (groups : Array (UpdateGroup H)) (sources : Array H) : WritePlan H :=
  let sequenced := sequence stored groups
  { origin := .batch, guard := if sequenced.advanced then .state stored else .unguarded, sources,
    merges := sequenced.merges, messages := #[], updates := sequenced.updates, updatesDate := sequenced.updatesDate,
    state := if sequenced.advanced then some sequenced.state else none }

/-- A difference's plan, guarded by the state the request was made from (`.stateChangedMeanwhile` otherwise);
`differenceEmpty` keeps pts and qts and takes date and seq. -/
def differencePlan (basis : AccountState) : Answer H → Option (WritePlan H)
  | .differenceEmpty date seq content =>
    some { origin := .difference, guard := .state basis, sources := #[content], merges := #[], messages := #[],
           updates := #[], updatesDate := none, state := some { basis with date, seq } }
  | .difference messages updates state content =>
    some { origin := .difference, guard := .state basis, sources := #[content], merges := #[], messages, updates,
           updatesDate := none, state := some state }
  | .differenceSlice messages updates state content =>
    some { origin := .difference, guard := .state basis, sources := #[content], merges := #[], messages, updates,
           updatesDate := none, state := some state }
  | _ => none

def Answer.isSlice : Answer H → Bool
  | .differenceSlice .. => true
  | _ => false

def Answer.isAuthKeyDuplicated : Answer H → Bool
  | .failed (.definite 406 "AUTH_KEY_DUPLICATED") => true
  | _ => false

def Op.events : Op H → Array H
  | .fetchDifference events => events
  | _ => #[]

def Op.isDispatchEvents : Op H → Bool
  | .dispatchEvents _ => true
  | _ => false

/-! ### Building blocks -/

def State.token (s : State H) : Token := ⟨s.nextToken⟩

def State.bump (s : State H) : State H := { s with nextToken := s.nextToken + 1 }

def State.rest (s : State H) : List (Entry H) := s.queue.drop 1

/-- The head's op, if any. -/
def State.headOp (s : State H) : Option (Op H) := (s.queue.head?).map (·.op)

/-- The head's events (a poll's chain so far). -/
def State.headEvents (s : State H) : Array H := ((s.headOp).map Op.events).getD #[]

def State.pop (s : State H) : State H := { s with queue := s.rest }

def State.pushFront (s : State H) (op : Op H) : State H := { s with queue := { op, running := none } :: s.queue }

def State.append (s : State H) (op : Op H) : State H := { s with queue := s.queue ++ [{ op, running := none }] }

/-- Marks the head running. -/
def State.runHead (s : State H) (running : Running H) : State H :=
  match s.queue with
  | e :: rest => { s with queue := { e with running := some running } :: rest }
  | [] => s

def Stepped.none (s : State H) : Stepped H := { state := s, effects := #[] }

/-- Runs `next` on the state reached, keeping the effects in order. -/
def Stepped.andThen (stepped : Stepped H) (next : State H → Stepped H) : Stepped H :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

/-- The head runs `running` (made with the next token) and `effect` goes out. -/
def State.effectForHead (s : State H) (running : Running H) (effect : Effect H) : Stepped H :=
  { state := (s.runHead running).bump, effects := #[effect] }

/-- Sends `request` for the head, which then waits for its answer. -/
def State.sendForHead (s : State H) (request : Request) (failures : Nat) : Stepped H :=
  s.effectForHead (.request s.token request failures) (.send s.token request)

def State.timerForHead (s : State H) (millis : Nat) : Stepped H :=
  s.effectForHead (.timer s.token) (.startTimer s.token millis)

def State.commitForHead (s : State H) (plan : WritePlan H) (after : AfterCommit H) : Stepped H :=
  s.effectForHead (.commit s.token after) (.commit s.token plan)

def State.retryForHead (s : State H) (request : Request) (failures : Nat) : Stepped H :=
  s.effectForHead (.retry s.token request failures) (.startTimer s.token (retryDelay failures))

/-! ### Placement (`StateOperationQueue`) -/

/-- Kept by a replace behind the running entries: queued `processBatch`es. -/
def Entry.keptQueued (e : Entry H) : Bool :=
  match e.running, e.op with
  | none, .processBatch .. => true
  | _, _ => false

def Entry.queuedPrebuilt (e : Entry H) : Bool :=
  match e.running, e.op with
  | none, .replayPrebuilt _ => true
  | _, _ => false

def Entry.queuedDispatch (e : Entry H) : Bool :=
  match e.running, e.op with
  | none, .dispatchEvents _ => true
  | _, _ => false

def Entry.queuedCustom (e : Entry H) : Bool :=
  match e.running, e.op with
  | none, .custom _ => true
  | _, _ => false

def Entry.barrierSubscribers (e : Entry H) : List Nat :=
  match e.running, e.op with
  | none, .stateBarrier subscribers _ => subscribers
  | _, _ => []

def Entry.barrierIncoming (e : Entry H) : Array H :=
  match e.running, e.op with
  | none, .stateBarrier _ incoming => incoming
  | _, _ => #[]

/-- The one barrier a replace keeps: every queued barrier's subscribers and incoming ids, when there is one of
either. -/
def mergedBarrier (q : List (Entry H)) : List (Entry H) :=
  let subscribers := q.flatMap Entry.barrierSubscribers
  let incoming := q.foldl (fun acc e => acc ++ e.barrierIncoming) #[]
  if subscribers.isEmpty && incoming.isEmpty then [] else [{ op := .stateBarrier subscribers incoming, running := none }]

/-- `replace(with:)`: the running entries, the queued `processBatch`es, `op`, the merged barrier, the queued
prebuilt replays, event deliveries and custom operations; queued polls, batches and gap waits are dropped, a batch's
groups with it. -/
def State.replaceWith (s : State H) (op : Op H) : State H :=
  { s with queue := s.queue.filter (·.running.isSome) ++ s.queue.filter Entry.keptQueued ++ [{ op, running := none }] ++
      mergedBarrier s.queue ++ s.queue.filter Entry.queuedPrebuilt ++ s.queue.filter Entry.queuedDispatch ++
      s.queue.filter Entry.queuedCustom }

/-- An event delivery goes ahead of the first entry that is neither running nor an event delivery. -/
def Entry.passedByEvents (e : Entry H) : Bool := e.running.isSome || e.op.isDispatchEvents

def insertBefore (entry : Entry H) : List (Entry H) → List (Entry H)
  | [] => [entry]
  | e :: rest => if e.passedByEvents then e :: insertBefore entry rest else entry :: e :: rest

/-- `insertDispatchEvents`: nothing for no events. -/
def State.insertEvents (s : State H) (events : Array H) : State H :=
  if events.isEmpty then s else { s with queue := insertBefore { op := .dispatchEvents events, running := none } s.queue }

/-- `finishPollCycle` with no channel-reset context: the chain's events queued, then `isUpdating` false. -/
def State.finish (s : State H) (events : Array H) : Stepped H :=
  { state := { s.insertEvents events with status := .idle }, effects := #[.status .idle] }

/-! ### Starting the head (`startFirstOperation`) -/

/-- A poll: `isUpdating` true, then the read of its inputs. -/
def State.runPoll (s : State H) : Stepped H :=
  let catching := { s with status := .catchingUp }
  let announced : Array (Effect H) := if s.status == .idle then #[.status .catchingUp] else #[]
  let read := catching.effectForHead (.readInputs catching.token) (.readPollInputs catching.token)
  { state := read.state, effects := announced ++ read.effects }

/-- A batch's commit; without a stored state (unreachable once a poll has read one) the batch is dropped for a
poll. -/
def State.runBatch (s : State H) (groups : Array (UpdateGroup H)) (sources : Array H) : Stepped H :=
  match s.stored with
  | some stored =>
    s.commitForHead (batchPlan stored groups sources)
      (.batch (sequence stored groups).followUp (batchPlan stored groups sources).state)
  | none => (s.pop.replaceWith (.fetchDifference #[])).runPoll

/-- Starts the head unless it runs; a barrier is left as it is (`start` places it). -/
def State.startPlain (s : State H) : Stepped H :=
  match s.queue with
  | { op, running := none } :: _ =>
    match op with
    | .fetchDifference _ => s.runPoll
    | .batchUpdates .. => s.timerForHead 0
    | .gapWait => s.timerForHead s.policy.gapWaitMillis
    | .processBatch groups sources => s.runBatch groups sources
    | .dispatchEvents events => s.effectForHead (.dispatch s.token) (.dispatch s.token events)
    | .custom id => s.effectForHead (.custom s.token) (.runCustom s.token id)
    | .replayPrebuilt finalState => s.effectForHead (.commit s.token .prebuilt) (.replayPrebuilt s.token finalState)
    | .stateBarrier .. => Stepped.none s
  | _ => Stepped.none s

/-- A barrier with entries behind it steps aside to the end and the new head starts (a second barrier, which no input
places, is left unstarted rather than looping); alone, it probes (Q7). -/
def State.start (s : State H) : Stepped H :=
  match s.queue with
  | { op := .stateBarrier subscribers incoming, running := none } :: rest =>
    if rest.isEmpty then s.effectForHead (.probe s.token) (.probe s.token)
    else (s.pop.append (.stateBarrier subscribers incoming)).startPlain
  | _ => s.startPlain

/-! ### Inputs -/

def State.onLaunched (s : State H) : Stepped H := (s.replaceWith (.fetchDifference #[])).start

/-- `absorbUpdateGroups`, else a new `batchUpdates` at the end: a trailing batch takes the groups and the source, a
trailing gap wait drops them (Q5). -/
def absorb : List (Entry H) → Array (UpdateGroup H) → H → List (Entry H)
  | [], groups, source => [{ op := .batchUpdates groups #[source], running := none }]
  | [e], groups, source =>
    match e.op with
    | .batchUpdates queued sources => [{ e with op := .batchUpdates (queued ++ groups) (sources.push source) }]
    | .gapWait => [e]
    | _ => [e, { op := .batchUpdates groups #[source], running := none }]
  | e :: rest, groups, source => e :: absorb rest groups source

/-- The host never feeds a push before `launched`: it drops pushes before the first `reset()` (Q8). One fed anyway
queues a batch, which finds no stored state and becomes a poll (`runBatch`). -/
def State.onPushed (s : State H) (groups : Array (UpdateGroup H)) (source : H) : Stepped H :=
  { s with queue := absorb s.queue groups source }.start

/-- The poll's inputs read: getDifference from the state read, with the limit, or the first launch's batch without
one. -/
def State.onPollInputs (s : State H) (inputs : PollInputs) : Stepped H :=
  match s.queue with
  | { running := some (.readInputs _), .. } :: _ =>
    match inputs.stored with
    | some stored => { s with stored := inputs.stored }.sendForHead (.getDifference stored inputs.ptsTotalLimit) 0
    | none => { s with stored := inputs.stored }.sendForHead .firstLaunchBatch 0
  | _ => Stepped.none s

def State.onTimer (s : State H) : Stepped H :=
  match s.queue with
  | { op := .batchUpdates groups sources, running := some (.timer _) } :: _ =>
    (s.pop.pushFront (.processBatch groups sources)).start
  | { op := .gapWait, running := some (.timer _) } :: _ => (s.pop.replaceWith (.fetchDifference #[])).start
  | { running := some (.retry _ request failures), .. } :: _ => s.sendForHead request failures
  | { running := some (.resetWait _ pts), .. } :: _ => s.effectForHead (.reset s.token pts) (.resetAccount s.token pts)
  | _ => Stepped.none s

/-- The chain ends: the coordinator is asked first (`endDifferenceChain`), the head keeps the events. -/
def State.endChain (s : State H) (events : Array H) : Stepped H :=
  s.effectForHead (.endChain s.token events) (.endChain s.token events)

/-- differenceTooLong: the n-th reset in a row waits `consecutiveResetDelay(n)` first; the poll keeps the head
(invariant 11). -/
def State.onTooLong (s : State H) (pts : Nat) : Stepped H :=
  let counted := { s with resets := s.resets + 1 }
  counted.effectForHead (.resetWait counted.token pts) (.waitBeforeReset counted.token counted.resets)

/-- An answer to the head's getDifference (made from `basis` with `limit`). -/
def State.onDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (failures : Nat)
    (answer : Answer H) : Stepped H :=
  match answer with
  | .differenceTooLong pts => s.onTooLong pts
  | _ =>
    match differencePlan basis answer with
    | some plan => s.commitForHead plan (.difference answer.isSlice s.headEvents ((plan.state).getD basis))
    | none =>
      if answer.isAuthKeyDuplicated then { s with resets := 0 }.endChain s.headEvents
      else s.retryForHead (.getDifference basis limit) (failures + 1)

/-- The batch's answer, asked only without a stored state: a first launch, committed as the account reset that installs
the state with the batch's pages (M8a, M8b); any other answer sends the batch again after the backoff. -/
def State.onFirstPageAnswer (s : State H) (batch : Token) (failures : Nat) : Answer H → Stepped H
  | .firstPage state =>
    s.effectForHead (.firstLaunchCommit s.token batch state failures) (.firstLaunchCommit s.token batch state)
  | _ => s.retryForHead .firstLaunchBatch (failures + 1)

def State.onAnswered (s : State H) (answer : Answer H) : Stepped H :=
  match s.queue with
  | { running := some (.request _ (.getDifference basis limit) failures), .. } :: _ =>
    s.onDifferenceAnswer basis limit failures answer
  | { running := some (.request batch (.firstPage _ _) failures), .. } :: _ => s.onFirstPageAnswer batch failures answer
  | _ => Stepped.none s

/-- The first launch's commit ended (M8a): with a state stored, the chain goes on with a poll from it, as after a reset;
with none (no record, or answers too old to store, so it wrote nothing), the batch again after the backoff, never at
once. -/
def State.onFirstLaunchCommitDone (s : State H) (stored : Option AccountState) (failures : Nat) : Stepped H :=
  match stored with
  | some _ => ({ s.pop with stored, resets := 0 }.pushFront (.fetchDifference s.headEvents)).start
  | none => { s with stored := none }.retryForHead .firstLaunchBatch (failures + 1)

/-- The reset ended: the chain goes on with a poll at the head, from the state the store now holds. -/
def State.onResetDone (s : State H) (stored : Option AccountState) : Stepped H :=
  match s.queue with
  | { running := some (.reset _ _), .. } :: _ => ({ s.pop with stored }.pushFront (.fetchDifference s.headEvents)).start
  | { running := some (.firstLaunchCommit _ _ _ failures), .. } :: _ => s.onFirstLaunchCommitDone stored failures
  | _ => Stepped.none s

/-- The restart arm: the chain's events so far go in, then a new poll replaces the queue at once (Q6). -/
def State.restart (s : State H) (events : Array H) : Stepped H :=
  ((s.insertEvents events).replaceWith (.fetchDifference #[])).start

def State.afterBatch (s : State H) (followUp : FollowUp) : Stepped H :=
  match followUp with
  | .apply => s.start
  | .awaitGap => (s.append .gapWait).start
  | .poll => (s.replaceWith (.fetchDifference #[])).start

/-- The executor's own reason to poll comes before the core's follow-up (invariant 24). -/
def FollowUp.orPoll (forcesPoll : Bool) (followUp : FollowUp) : FollowUp := if forcesPoll then .poll else followUp

def State.onApplied (s : State H) (after : AfterCommit H) (events : Option H) (forcesPoll : Bool) : Stepped H :=
  match after with
  | .batch followUp state =>
    ({ s.pop with stored := state.or s.stored }.insertEvents events.toArray).afterBatch (followUp.orPoll forcesPoll)
  | .difference isSlice gathered state =>
    let advanced := { s with stored := some state, resets := 0 }
    if isSlice then (advanced.pop.pushFront (.fetchDifference (gathered ++ events.toArray))).start
    else advanced.endChain (gathered ++ events.toArray)
  | .prebuilt => (s.pop.insertEvents events.toArray).start

/-- A commit that wrote nothing (`rejected` with the state found, or `discarded` with the projection kept). -/
def State.onNotWritten (s : State H) (after : AfterCommit H) (stored : Option AccountState) : Stepped H :=
  let popped := { s.pop with stored }
  match after with
  | .batch .. => popped.restart #[]
  | .difference _ gathered _ => { popped with resets := 0 }.restart gathered
  | .prebuilt => popped.start

def State.onCommitted (s : State H) (result : CommitResult H) : Stepped H :=
  match s.queue, result with
  | { running := some (.commit _ after), .. } :: _, .applied events forcesPoll => s.onApplied after events forcesPoll
  | { running := some (.commit _ after), .. } :: _, .rejected found => s.onNotWritten after found
  | { running := some (.commit _ after), .. } :: _, .discarded => s.onNotWritten after s.stored
  | _, _ => Stepped.none s

/-- The coordinator's answer to the chain's end: not taken → the cycle ends; taken → the chain's events go in now and
the cycle ends with the context's, now if the context already ended, else when it does (`catchingUp` meanwhile, the
queue going on). The core path's context carries no events of the chain (each reset delivers its own as it commits),
so a taken end that left the chain's to the context lost them: a catch-up naming a channel too long notified none of
its new messages (layer 238, 2026-12-08). -/
def State.onChainEnded (s : State H) (taken : Bool) : Stepped H :=
  match s.queue with
  | { running := some (.endChain _ events), .. } :: _ =>
    if taken then
      match s.channelResets with
      | .endedEarly ended =>
        ({ s.pop with channelResets := .none }.finish (events ++ ended.toArray)).andThen State.start
      | _ => ({ s.pop with channelResets := .awaiting }.insertEvents events).start
    else (s.pop.finish events).andThen State.start
  | _ => Stepped.none s

/-- The coordinator's context ended (`cycleEnded`): during the chain's end it waits for the answer; otherwise a
waiting cycle ends. -/
def State.onChannelResetsEnded (s : State H) (events : Option H) : Stepped H :=
  match s.queue with
  | { running := some (.endChain _ _), .. } :: _ => Stepped.none { s with channelResets := .endedEarly events }
  | _ =>
    match s.channelResets with
    | .awaiting => ({ s with channelResets := .none }.finish events.toArray).andThen State.start
    | _ => Stepped.none s

/-- A delivered event batch's incoming ids go to every queued barrier. -/
def Entry.withIncoming (incoming : Array H) (e : Entry H) : Entry H :=
  match e.op with
  | .stateBarrier subscribers held => { e with op := .stateBarrier subscribers (held ++ incoming) }
  | _ => e

def State.onDispatched (s : State H) (incoming : Option H) : Stepped H :=
  match s.queue with
  | { running := some (.dispatch _), .. } :: _ =>
    { s.pop with queue := s.pop.queue.map (Entry.withIncoming incoming.toArray) }.start
  | _ => Stepped.none s

def State.onCustomDone (s : State H) : Stepped H :=
  match s.queue with
  | { running := some (.custom _), .. } :: _ => s.pop.start
  | _ => Stepped.none s

/-- The first barrier, running or not, takes the subscriber. -/
def joinBarrier (subscriber : Nat) : List (Entry H) → Option (List (Entry H))
  | [] => none
  | e :: rest =>
    match e.op with
    | .stateBarrier subscribers incoming => some ({ e with op := .stateBarrier (subscribers ++ [subscriber]) incoming } :: rest)
    | _ => (joinBarrier subscriber rest).map (e :: ·)

def State.onBarrierAdded (s : State H) (subscriber : Nat) : Stepped H :=
  match joinBarrier subscriber s.queue with
  | some queue => Stepped.none { s with queue }
  | none => (s.append (.stateBarrier [subscriber] #[])).start

/-- A cancelled subscriber leaves every barrier (its first occurrence in each). -/
def Entry.withoutSubscriber (subscriber : Nat) (e : Entry H) : Entry H :=
  match e.op with
  | .stateBarrier subscribers incoming => { e with op := .stateBarrier (subscribers.erase subscriber) incoming }
  | _ => e

/-- The barrier's `help.test` ended: alone, it passes; else it goes to the end again. -/
def State.onProbed (s : State H) : Stepped H :=
  match s.queue with
  | { op := .stateBarrier subscribers incoming, running := some (.probe _) } :: rest =>
    if rest.isEmpty then { state := s.pop, effects := #[.barrierPassed subscribers.toArray incoming] }
    else (s.pop.append (.stateBarrier subscribers incoming)).start
  | _ => Stepped.none s

def State.step (s : State H) (input : Input H) : Stepped H :=
  match input with
  | .launched => s.onLaunched
  | .storeChanged stored => Stepped.none { s with stored }
  | .pushed groups source => s.onPushed groups source
  | .pollInputs t inputs => if s.awaits t then s.onPollInputs inputs else Stepped.none s
  | .answered t answer => if s.awaits t then s.onAnswered answer else Stepped.none s
  | .committed t result => if s.awaits t then s.onCommitted result else Stepped.none s
  | .timerFired t => if s.awaits t then s.onTimer else Stepped.none s
  | .resetDone t stored => if s.awaits t then s.onResetDone stored else Stepped.none s
  | .dispatched t incoming => if s.awaits t then s.onDispatched incoming else Stepped.none s
  | .chainEnded t taken => if s.awaits t then s.onChainEnded taken else Stepped.none s
  | .channelResetsEnded events => s.onChannelResetsEnded events
  | .customAdded id => (s.append (.custom id)).start
  | .customDone t => if s.awaits t then s.onCustomDone else Stepped.none s
  | .barrierAdded subscriber => s.onBarrierAdded subscriber
  | .barrierRemoved subscriber => Stepped.none { s with queue := s.queue.map (Entry.withoutSubscriber subscriber) }
  | .probed t => if s.awaits t then s.onProbed else Stepped.none s
  | .prebuiltAdded finalState => (s.append (.replayPrebuilt finalState)).start

/-! ### The notification extension (`DifferencePolicy.notificationExtension`)

`standalonePollDifference`: the same queue, but its poll keeps the stored date (`.verifiedKeepingStoredDate`; the host
asks with `Int32.max` as the date), never resets (differenceTooLong ends it, invariant 13), sends no first-launch
batch without a stored state, gathers and delivers no events, and asks no coordinator (its channel resets are inline, in
the executor). Every other input is the app's row. -/

/-- A difference's plan with the stored date and seq kept: the plan's state is what the store will hold. The seq is kept
too (the truth server's drafts, B; owner, 2026-11-05: its recommended fix, taken under the standing instruction): the
date-max difference carries no update without pts, so the answer's seq, which counts them, would make the app drop their
sequenced pushes as already applied. -/
def extensionDifferencePlan (basis : AccountState) (answer : Answer H) : Option (WritePlan H) :=
  (differencePlan basis answer).map fun plan =>
    { plan with state := plan.state.map ({ · with date := basis.date, seq := basis.seq }) }

/-- The extension's poll ends: nothing more to ask, nothing to deliver. -/
def State.extensionEnd (s : State H) : Stepped H := ({ s.pop with resets := 0 }.finish #[]).andThen State.start

def State.extensionOnPollInputs (s : State H) (inputs : PollInputs) : Stepped H :=
  match s.queue with
  | { running := some (.readInputs _), .. } :: _ =>
    match inputs.stored with
    | some stored => { s with stored := inputs.stored }.sendForHead (.getDifference stored inputs.ptsTotalLimit) 0
    | none => { s with stored := inputs.stored }.extensionEnd
  | _ => Stepped.none s

def State.extensionOnDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (failures : Nat)
    (answer : Answer H) : Stepped H :=
  match answer with
  | .differenceTooLong _ => s.extensionEnd
  | _ =>
    match extensionDifferencePlan basis answer with
    | some plan => s.commitForHead plan (.difference answer.isSlice #[] ((plan.state).getD basis))
    | none =>
      if answer.isAuthKeyDuplicated then s.extensionEnd
      else s.retryForHead (.getDifference basis limit) (failures + 1)

def State.extensionOnAnswered (s : State H) (answer : Answer H) : Stepped H :=
  match s.queue with
  | { running := some (.request _ (.getDifference basis limit) failures), .. } :: _ =>
    s.extensionOnDifferenceAnswer basis limit failures answer
  -- It never sends the first launch's batch (no stored state ends its poll), so an answer to one ends its poll too: it
  -- never runs a first launch's commit (M8a).
  | { running := some (.request _ (.firstPage _ _) _), .. } :: _ => s.extensionEnd
  | _ => Stepped.none s

/-- A difference's commit: a slice goes on, the last one ends the poll; one not written polls again. -/
def State.extensionOnCommitted (s : State H) (result : CommitResult H) : Stepped H :=
  match s.queue, result with
  | { running := some (.commit _ (.difference isSlice _ state)), .. } :: _, .applied _ _ =>
    let advanced := { s with stored := some state, resets := 0 }
    if isSlice then (advanced.pop.pushFront (.fetchDifference #[])).start else advanced.extensionEnd
  | { running := some (.commit _ (.difference ..)), .. } :: _, .rejected found =>
    { s.pop with stored := found, resets := 0 }.restart #[]
  | { running := some (.commit _ (.difference ..)), .. } :: _, .discarded => { s.pop with resets := 0 }.restart #[]
  | _, _ => s.onCommitted result

def State.stepExtension (s : State H) (input : Input H) : Stepped H :=
  match input with
  | .pollInputs t inputs => if s.awaits t then s.extensionOnPollInputs inputs else Stepped.none s
  | .answered t answer => if s.awaits t then s.extensionOnAnswered answer else Stepped.none s
  | .committed t result => if s.awaits t then s.extensionOnCommitted result else Stepped.none s
  | _ => s.step input

/-- The step of the core's own policy: what the host runs. -/
def State.stepByPolicy (s : State H) (input : Input H) : Stepped H :=
  match s.policy.kind with
  | .mainApp => s.step input
  | .notificationExtension => s.stepExtension input

end SyncCore.Account
