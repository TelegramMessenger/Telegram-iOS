import SyncCore.Channels.Boundary

/-!
The channel domain's machine (M3 plan decisions 2 and 3): per channel, one request or commit at a time, pushes held
while it runs, and the map's "Channels" rows with the plan's rulings: a failure retries with the account's backoff
and holds nothing but its own channel; a reset is retried until it commits; a partial difference is continued (C4);
CHANNEL_PRIVATE / CHANNEL_INVALID exclude the channel until it is sighted; every write is guarded by its own
channel's state (C1 gone); a too-long answer without a dialog pts retries (C8). Channels never wait for each other or
for the account.
-/

namespace SyncCore.Channels

/-- What a running commit was for. -/
inductive After where
  /-- A pushed prefix; `poll` when a gap or a hole follows it. -/
  | push (poll : Bool)
  /-- A difference that moved the pts; `again` when it was partial (C4). -/
  | difference (again : Bool)
  | tooLong
  | reset
  deriving DecidableEq, Repr, Inhabited

/-- What a busy channel waits for. A request carries the state it was decided against, which guards its plan. -/
inductive Running where
  /-- The store's state is being read before a reset (`reset`) or a poll asks. -/
  | read (token : Token) (reset : Bool)
  | request (token : Token) (request : Request) (basis : Option ChannelState) (failures : Nat)
  /-- The backoff before the request goes out again. -/
  | retry (token : Token) (request : Request) (basis : Option ChannelState) (failures : Nat)
  /-- A commit; the state it writes. -/
  | commit (token : Token) (planned : ChannelState) (after : After)
  deriving DecidableEq, Repr, Inhabited

def Running.token : Running → Token
  | .read token _ | .request token .. | .retry token .. | .commit token .. => token

structure Channel (H : Type) where
  /-- The channel's state as the store holds it, as far as this core's commits and the host's reads tell. -/
  stored : Option ChannelState := none
  running : Option Running := none
  /-- Pushed records held while the channel was busy, and their pushes' sources, sequenced when it is idle. -/
  held : Array (UpdateRecord H) := #[]
  sources : Array H := #[]
  wantPoll : Bool := false
  wantReset : Bool := false
  /-- The store has an access hash for it (the last push's word): a gap without one asks nothing. -/
  reachable : Bool := true
  /-- Views watching it; their polls run while there is one. -/
  watchers : Nat := 0
  /-- A view's timer asked for a poll (M3's follow-up 1): polled while a view still watches, dropped at the last
  unwatch. Every other reason to poll is `wantPoll`. -/
  viewWant : Bool := false
  /-- The running poll was asked for by a view alone: its retries end once no view watches. -/
  viewOnly : Bool := false
  /-- The last difference's `timeout ?? 30`, in seconds. -/
  timeout : Nat := 30
  viewTimer : Option Token := none
  /-- CHANNEL_PRIVATE / CHANNEL_INVALID until sighted: no polls, resets or view polls. -/
  excluded : Bool := false
  deriving DecidableEq, Repr, Inhabited

def Channel.awaits (c : Channel H) (t : Token) : Bool :=
  (c.running.map (·.token == t)).getD false || c.viewTimer == some t

def Channel.idle (c : Channel H) : Bool := c.running.isNone

structure State (H : Type) where
  policy : Policy
  /-- Every channel the core has touched, newest first; one entry per channel. -/
  channels : List (ChannelId × Channel H)
  /-- The resets a committed difference asked for that have not committed or been excluded (the coordinator's
  context); `resetsSettled` when it empties. -/
  accountAsked : List ChannelId
  nextToken : Nat
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State H
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

def initial (policy : Policy) : State H := { policy, channels := [], accountAsked := [], nextToken := 0 }

/-! ### Building blocks -/

def State.get (s : State H) (id : ChannelId) : Channel H := (s.channels.lookup id).getD {}

def State.set (s : State H) (id : ChannelId) (c : Channel H) : State H :=
  { s with channels := (id, c) :: s.channels.filter (·.1 != id) }

def State.token (s : State H) : Token := ⟨s.nextToken⟩

def Stepped.none (s : State H) : Stepped H := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped H) (next : State H → Stepped H) : Stepped H :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

/-- The channel runs `running` (made with the next token) and `effect` goes out. -/
def State.run (s : State H) (id : ChannelId) (c : Channel H) (running : Token → Running)
    (effect : Token → Effect H) : Stepped H :=
  { state := { s with nextToken := s.nextToken + 1 }.set id { c with running := some (running s.token) },
    effects := #[effect s.token] }

def State.send (s : State H) (id : ChannelId) (c : Channel H) (request : Request) (basis : Option ChannelState)
    (failures : Nat) : Stepped H :=
  s.run id c (fun t => .request t request basis failures) (fun t => .send t request)

/-- A poll reads the stored state first. -/
def State.poll (s : State H) (id : ChannelId) (c : Channel H) : Stepped H :=
  s.run id { c with wantPoll := false, viewWant := false, viewOnly := !c.wantPoll } (fun t => .read t false)
    (fun t => .readState t id)

def State.reset (s : State H) (id : ChannelId) (c : Channel H) : Stepped H :=
  s.run id { c with wantReset := false, viewOnly := false } (fun t => .read t true) (fun t => .readState t id)

/-- The state read: a reset asks for the dialog, a poll (`pollChannel`) asks from the stored pts (1 without a state);
both are guarded by what was read. -/
def State.onStateRead (s : State H) (id : ChannelId) (c : Channel H) (reset : Bool) (stored : Option ChannelState) :
    Stepped H :=
  let c := { c with running := none, stored }
  if reset then s.send id c (.dialog id) stored 0
  else s.send id c (.difference id ((stored.map (·.pts)).getD 1) s.policy.limit) stored 0

def State.commit (s : State H) (id : ChannelId) (c : Channel H) (plan : WritePlan H) (after : After) : Stepped H :=
  s.run id c (fun t => .commit t plan.state after) (fun t => .commit t plan)

/-- `retryRequest`'s delay before the n-th retry in a row: the account's curve (`Account.retryDelay`). -/
def retryDelay (failures : Nat) : Nat := min 5000 (200 * failures)

def State.retry (s : State H) (id : ChannelId) (c : Channel H) (request : Request) (basis : Option ChannelState)
    (failures : Nat) : Stepped H :=
  s.run id c (fun t => .retry t request basis failures) (fun t => .startTimer t (retryDelay failures))

/-- The account's context no longer waits for `id`; `resetsSettled` when it waited for nothing else. -/
def State.settle (s : State H) (id : ChannelId) : Stepped H :=
  if s.accountAsked.contains id then
    let rest := s.accountAsked.filter (· != id)
    { state := { s with accountAsked := rest }, effects := if rest.isEmpty then #[.resetsSettled] else #[] }
  else Stepped.none s

/-- A view poll after `millis` unless one is pending, while a view watches the app's channel. -/
def State.viewTimer (s : State H) (id : ChannelId) (c : Channel H) (millis : Nat) : Stepped H :=
  if c.watchers > 0 && c.viewTimer.isNone && !c.excluded && s.policy.kind == .mainApp then
    { state := { s with nextToken := s.nextToken + 1 }.set id { c with viewTimer := some s.token },
      effects := #[.startTimer s.token millis] }
  else Stepped.none (s.set id c)

/-! ### Sequencing a channel's pushed records (`UpdateInterpreter+Channels.swift`) -/

structure Sequenced (H : Type) where
  pts : Nat
  afterHole : Bool
  kept : Array (UpdateRecord H)
  deriving DecidableEq, Repr, Inhabited

def Sequenced.add (r : Sequenced H) (u : UpdateRecord H) : Sequenced H :=
  match u.span with
  | some span =>
    match classify r.pts r.afterHole span with
    | .alreadyApplied => r
    | .apply => { r with pts := span.last, kept := r.kept.push u }
    | .gap => { r with afterHole := true }
  | none => r

def spanEnd (u : UpdateRecord H) : Nat := (u.span.map (·.last)).getD 0

/-- The span rule against `pts`, by span end (stable, as the account's): the applying prefix, the pts it reaches, and
whether a gap was seen. Span-less records are kept, first. -/
def sequenceRecords (pts : Nat) (records : Array (UpdateRecord H)) : Sequenced H :=
  let spanned := (records.toList.filter (·.span.isSome)).mergeSort fun a b => decide (spanEnd a ≤ spanEnd b)
  spanned.foldl Sequenced.add { pts, afterHole := false, kept := records.filter (·.span.isNone) }

/-! ### The channel's next work -/

/-- Nothing held: a wanted poll (a view's only while one watches), else the view timer. -/
def State.pollOrWait (s : State H) (id : ChannelId) (c : Channel H) : Stepped H :=
  if (c.wantPoll || (c.viewWant && decide (0 < c.watchers))) && c.reachable && !c.excluded then s.poll id c
  else s.viewTimer id { c with wantPoll := false, viewWant := false } (c.timeout * 1000)

/-- The held records against the stored state: an unknown state polls (the records are not applied, the poll brings
them), the applying prefix commits guarded by the stored state, a gap polls after it. -/
def State.sequenceHeld (s : State H) (id : ChannelId) (c : Channel H) : Stepped H :=
  let cleared := { c with held := #[], sources := #[] }
  match c.stored with
  | none => s.pollOrWait id { cleared with wantPoll := true }
  | some stored =>
    let r := sequenceRecords stored.pts c.held
    let poll := r.afterHole && c.reachable && !c.excluded
    if r.kept.isEmpty then s.pollOrWait id { cleared with wantPoll := c.wantPoll || poll }
    else
      s.commit id cleared
        { origin := .push, channel := id, guard := some stored, sources := c.sources, messages := #[], updates := r.kept,
          hole := none, state := { stored with pts := r.pts } } (.push poll)

/-- An idle channel's next work: an excluded one settles the account's context and does nothing; then a reset, the
held pushes, a poll, the view timer. -/
def State.next (s : State H) (id : ChannelId) (c : Channel H) : Stepped H :=
  if !c.idle then Stepped.none (s.set id c)
  else if c.excluded then
    (s.set id { c with held := #[], sources := #[], wantPoll := false, wantReset := false }).settle id
  else if c.wantReset then s.reset id c
  else if !c.held.isEmpty then s.sequenceHeld id c
  else s.pollOrWait id c

/-! ### The rows -/

/-- `updateChannelTooLong`'s pts is already reached. -/
def pastHint : Option ChannelState → Option Nat → Bool
  | some stored, some pts => decide (pts ≤ stored.pts)
  | _, _ => false

/-- A push's part for the channel: held while it is busy, sequenced now otherwise. An idle channel's state is the
snapshot's (every commit of this core has ended, and another writer may have moved it). A push is a sighting: an
excluded channel whose updates arrive is included again and polls. -/
def State.onPushed (s : State H) (group : ChannelGroup H) (source : H) : Stepped H :=
  let id := group.channel
  let c := s.get id
  let c := if c.excluded then { c with excluded := false, wantPoll := true } else c
  match group with
  | .updates _ stored reachable records =>
    let c := { c with reachable, held := c.held ++ records, sources := c.sources.push source,
                      stored := if c.idle then stored else c.stored }
    s.next id c
  | .tooLong _ stored reachable pts =>
    let c := { c with reachable, stored := if c.idle then stored else c.stored }
    s.next id { c with wantPoll := c.wantPoll || (!pastHint c.stored pts && reachable) }

/-- One channel's reset is wanted, unless it is excluded. -/
def State.askReset (s : State H) (id : ChannelId) : Stepped H :=
  let c := s.get id
  if c.excluded then Stepped.none s else s.next id { c with wantReset := true }

/-- The account's context still waits for a channel's reset: a chain that ends now is taken (`chainEnded … true`). -/
def State.contextPending (s : State H) : Bool := !s.accountAsked.isEmpty

/-- A context that waits for no channel settles at once. -/
def State.onResetAsked (s : State H) (ids : List ChannelId) (fromAccount : Bool) : Stepped H :=
  let ids := ids.eraseDups
  let asked := if fromAccount then ids.filter (fun id => !(s.get id).excluded) else []
  let s := { s with accountAsked := (s.accountAsked ++ asked).eraseDups }
  let start := ids.foldl (fun acc id => acc.andThen (·.askReset id)) (Stepped.none s)
  if fromAccount && s.accountAsked.isEmpty then { start with effects := start.effects.push .resetsSettled }
  else start

/-- A sighted channel polls: whatever happened while it was excluded is behind its stored state. -/
def State.onSighted (s : State H) (id : ChannelId) : Stepped H :=
  let c := s.get id
  if c.excluded then s.next id { c with excluded := false, wantPoll := true } else Stepped.none s

def State.onWatched (s : State H) (id : ChannelId) : Stepped H :=
  let c := s.get id
  let watched := { c with watchers := c.watchers + 1 }
  if c.watchers == 0 && watched.idle then s.viewTimer id watched 1000 else Stepped.none (s.set id watched)

/-- An opened chat is a sighting too (the store has the chat to open). -/
def State.onOpened (s : State H) (id : ChannelId) : Stepped H :=
  let c := s.get id
  s.next id { c with excluded := false, wantPoll := true }

/-- A view stops watching; the last one's leaving drops the view's poll (M3's follow-up 1). -/
def State.onUnwatched (s : State H) (id : ChannelId) : Stepped H :=
  let c := s.get id
  let watchers := c.watchers - 1
  Stepped.none (s.set id { c with watchers, viewTimer := if watchers == 0 then none else c.viewTimer,
                                  viewWant := c.viewWant && watchers != 0 })

/-- Another writer moved the channel (the account reset, decision 4): the core takes what the store holds and polls
from it, after whatever runs (a running request keeps the state it was decided against, which guards its write). -/
def State.onStoreChanged (s : State H) (id : ChannelId) (stored : Option ChannelState) : Stepped H :=
  let c := s.get id
  if c.stored == stored then Stepped.none s
  else s.next id { c with stored, wantPoll := true }

/-- The excluded channel stops: no wants, no view poll, its held pushes dropped; the account's context stops waiting
for it. -/
def State.exclude (s : State H) (id : ChannelId) (c : Channel H) : Stepped H :=
  s.next id { c with running := none, excluded := true, viewTimer := none }

/-- A difference answer's write: its records and pts, guarded by the state the request was read for. -/
def differencePlan (id : ChannelId) (basis : Option ChannelState) (pts : Nat) (messages : Array (MessageRecord H))
    (updates : Array (UpdateRecord H)) (content : H) : WritePlan H :=
  { origin := .difference, channel := id, guard := basis, sources := #[content], messages, updates, hole := none,
    state := { pts, invalidated := basis.bind (·.invalidated) } }

/-- A too-long answer's write: the hole below the dialog's top, its newest messages, the dialog's pts. -/
def tooLongPlan (id : ChannelId) (basis : Option ChannelState) (pts : Nat) (top : Option Nat)
    (messages : Array (MessageRecord H)) (content : H) : WritePlan H :=
  { origin := .tooLong, channel := id, guard := basis, sources := #[content], messages, updates := #[],
    hole := some top, state := { pts, invalidated := some pts } }

/-- A reset's write: the hole below the dialog's top, the top message, the dialog's pts, and `invalidatedPts` at it
(`resetChannels` writes both, so the history revalidates what the store held before). -/
def resetPlan (id : ChannelId) (basis : Option ChannelState) (pts : Nat) (top : Option Nat)
    (messages : Array (MessageRecord H)) (content : H) : WritePlan H :=
  { origin := .reset, channel := id, guard := basis, sources := #[content], messages, updates := #[],
    hole := some top, state := { pts, invalidated := some pts } }

def State.onAnswer (s : State H) (id : ChannelId) (c : Channel H) (request : Request) (basis : Option ChannelState)
    (failures : Nat) (answer : Answer H) : Stepped H :=
  let c := { c with running := none }
  match request, answer with
  | .difference .., .difference pts final timeout messages updates content =>
    let c := { c with timeout := timeout.getD 30 }
    -- An answer that does not move the channel forward writes nothing (a channel's pts never goes back by a
    -- difference); a partial one that moved it continues (C4).
    if decide ((basis.map (·.pts)).getD 0 < pts) then
      s.commit id c (differencePlan id basis pts messages updates content) (.difference !final)
    else s.next id c
  | .difference .., .tooLong (some pts) top timeout messages content =>
    s.commit id { c with timeout := timeout.getD 30 } (tooLongPlan id basis pts top messages content) .tooLong
  | .dialog _, .dialog (some pts) top messages content =>
    s.commit id c (resetPlan id basis pts top messages content) .reset
  | _, .unavailable | .dialog _, .dialog none .. => s.exclude id c
  | _, _ =>
    -- A view's poll that no view watches any more is not retried (M3's follow-up 1).
    if c.viewOnly && c.watchers == 0 then s.next id { c with viewOnly := false }
    else s.retry id c request basis (failures + 1)

def State.onCommitted (s : State H) (id : ChannelId) (c : Channel H) (planned : ChannelState) (after : After)
    (result : CommitResult) : Stepped H :=
  let c := { c with running := none }
  match result, after with
  | .applied, .push poll => s.next id { c with stored := some planned, wantPoll := c.wantPoll || poll }
  | .applied, .difference again => s.next id { c with stored := some planned, wantPoll := c.wantPoll || again }
  | .applied, .tooLong => s.next id { c with stored := some planned }
  | .applied, .reset =>
    let c := { c with stored := some planned }
    ((s.set id c).settle id).andThen fun s => s.next id c
  | .rejected found, .reset => s.next id { c with stored := found, wantReset := true }
  | .rejected found, _ => s.next id { c with stored := found, wantPoll := true }

def State.onTimerFired (s : State H) (id : ChannelId) (c : Channel H) (t : Token) : Stepped H :=
  match c.running with
  | some (.retry token request basis failures) =>
    if token == t then
      if c.viewOnly && c.watchers == 0 then s.next id { c with running := none, viewOnly := false }
      else s.send id c request basis failures
    else Stepped.none s
  | _ =>
    if c.viewTimer == some t then
      let c := { c with viewTimer := none }
      if c.idle then s.next id { c with viewWant := true } else Stepped.none (s.set id { c with viewWant := true })
    else Stepped.none s

/-- The channel waiting for `t`, if one is. -/
def State.awaiting (s : State H) (t : Token) : Option (ChannelId × Channel H) :=
  s.channels.find? (·.2.awaits t)

def State.step (s : State H) : Input H → Stepped H
  | .pushed group source => s.onPushed group source
  | .resetAsked ids fromAccount => s.onResetAsked ids fromAccount
  | .sighted id => s.onSighted id
  | .watched id => if s.policy.kind == .mainApp then s.onWatched id else Stepped.none s
  | .unwatched id => if s.policy.kind == .mainApp then s.onUnwatched id else Stepped.none s
  | .opened id => if s.policy.kind == .mainApp then s.onOpened id else Stepped.none s
  | .storeChanged id stored => s.onStoreChanged id stored
  | .stateRead t stored =>
    match s.awaiting t with
    | some (id, c) =>
      match c.running with
      | some (.read token reset) => if token == t then s.onStateRead id c reset stored else Stepped.none s
      | _ => Stepped.none s
    | none => Stepped.none s
  | .answered t answered answer =>
    match s.awaiting t with
    | some (id, c) =>
      match c.running with
      | some (.request token request basis failures) =>
        if token == t && request == answered then s.onAnswer id c request basis failures answer else Stepped.none s
      | _ => Stepped.none s
    | none => Stepped.none s
  | .committed t result =>
    match s.awaiting t with
    | some (id, c) =>
      match c.running with
      | some (.commit token planned after) =>
        if token == t then s.onCommitted id c planned after result else Stepped.none s
      | _ => Stepped.none s
    | none => Stepped.none s
  | .timerFired t =>
    match s.awaiting t with
    | some (id, c) => s.onTimerFired id c t
    | none => Stepped.none s

end SyncCore.Channels
