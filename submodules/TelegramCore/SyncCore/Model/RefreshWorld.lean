import Model.Run
import SyncCore.Refresh.Step

/-!
The refresh world (launch sync time, Part 4a, Task 4), composed beside the M3 world as the follow-ups' is (`RefsWorld`),
with the hold as the priority world's held domain worlds have it (`OHeldWorld`: `held` a Boolean, the host's word of
whether `background` is held; `hold` not quiescent, `release` quiescent, standing for the cap).

Each entry (`RxEntryWorld`) has the server's version of its list (`serverVersion`, raised by a server change, signalled
or not), the store's copy (`stored`: the version of the latest answer the host stored) and the ghost `owed`: the server's
version at the latest trigger that no stored answer computed after it has followed yet. The triggers: the launch (every
entry), a timer the machine takes (its entry), a change push (from the server's change on: delivered, it is the
machine's `due`; lost, the M3 world's session reset owes it), a session reset (every push-signalled entry) and a refresh
request (a state event: `updateConfig`, a transcription refresh). A server change nothing signals reaches the store at
the entry's next trigger, as today; nothing claims more.

The host feeds the machine at the launch (`launched` with the hold), at each trigger (`due`, `sessionReset`), at each
hold and release (`held`), and with what the network brings (`RxMsg`): an answer carries the server's version as of the
server's answer (`answer`), stored when the host takes it (`deliver`), so a trigger between the two is not covered by it;
a failure; a fired timer. The host performs a step's effects before it feeds the next input, so a hold finds no send
pending (`hold` is enabled only then): while held, nothing is sent (`Proofs/Refresh/Safety.lean`).

Every send starts its lease (launch sync time, Part 4e), a timer under the request's own token, which goes through the
world as any timer. Taken while the request runs within it, it expires the request: still in flight, no longer counted
toward the cap (`invB` reads `active`), and a lease that fires after its request's answer changes nothing. The model has
no clock, so a lease can fire at once and more than `cap` requests can be in flight. The stall moves (`RxChoice.stalls`:
effects performed, timers fired, the release, fired timers taken) answer no request: a run of them is what requests that
never end leave the machine (`Proofs/Refresh/Stall.lean`).

The machine runs with the app's core: launched once the store has a state (at a launch, or at the first launch's commit,
as the other domains' machines), killed with it; a kill drops what is in flight and the pushes to the dead process (the
launch makes every entry due). The M3 steps change this world only at a kill, a launch, a first launch's commit, a
session reset's delivery (`deliverReset`, `deliverCoveredReset`) and a lost refresh push (`Choice.dropOther`, which owes
the M3 world's session reset); the extension runs no refresh. So every M3 theorem holds of the combined world's M3 part.
-/

namespace Model

open SyncCore

/-- An entry: the server's version, the store's copy, and the version owed by the latest trigger not yet followed. -/
structure RxEntryWorld where
  entry : Refresh.Entry
  serverVersion : Nat := 0
  stored : Nat := 0
  owed : Option Nat := none
  deriving DecidableEq, Repr, Inhabited

/-- What the network brings the host: an answer (its request's token and entry, the server's version it carries), a
failure, a timer's firing. -/
inductive RxMsg where
  | answered (token : Token) (entry : Refresh.Entry) (version : Nat)
  | failed (token : Token)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

structure RefreshWorld where
  entries : List RxEntryWorld
  core : Option Refresh.State := none
  /-- The host's word of whether `background` is held. -/
  held : Bool := false
  effects : List Refresh.Effect := []
  requests : List (Token × Refresh.Entry) := []
  inbox : List RxMsg := []
  timers : List Token := []
  /-- Change pushes on their way (push-signalled entries only). -/
  pushes : List Refresh.Entry := []
  deriving DecidableEq, Repr, Inhabited

/-- Before anything: every entry at version 0, stored and owed nothing, no machine. -/
def RefreshWorld.start : RefreshWorld := { entries := Refresh.Entry.all.map fun e => { entry := e } }

def RefreshWorld.entry (w : RefreshWorld) (e : Refresh.Entry) : RxEntryWorld :=
  (w.entries.find? (·.entry == e)).getD { entry := e }

def RefreshWorld.update (w : RefreshWorld) (e : Refresh.Entry) (f : RxEntryWorld → RxEntryWorld) : RefreshWorld :=
  { w with entries := w.entries.map fun x => if x.entry == e then f x else x }

/-- A trigger: owed the server's version now. -/
def RxEntryWorld.trigger (x : RxEntryWorld) : RxEntryWorld := { x with owed := some x.serverVersion }

def RefreshWorld.owe (w : RefreshWorld) (e : Refresh.Entry) : RefreshWorld := w.update e RxEntryWorld.trigger

/-- An answer of version `v` stored: the copy becomes `v`, and a trigger it covers is followed. -/
def RxEntryWorld.storeAt (x : RxEntryWorld) (v : Nat) : RxEntryWorld :=
  { x with stored := v, owed := if x.owed.all (· ≤ v) then none else x.owed }

def RefreshWorld.feed (w : RefreshWorld) (input : Refresh.Input) : RefreshWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

def RefreshWorld.performEffect (w : RefreshWorld) : Refresh.Effect → RefreshWorld
  | .send token entry _ => { w with requests := w.requests ++ [(token, entry)] }
  | .startTimer token _ => { w with timers := w.timers ++ [token] }

/-- The executor's wait after an answer: transcription models' schedule is the executor's (the stored list's age), every
other entry's the rule's period. -/
def rxExecutorNext : Refresh.Entry → Option Nat
  | .transcriptionModels => some 86400000
  | _ => none

/-- The server answers request `r` with its version now. -/
def RefreshWorld.answerRequest (w : RefreshWorld) (r : Token × Refresh.Entry) : RefreshWorld :=
  { w with inbox := w.inbox ++ [.answered r.1 r.2 (w.entry r.2).serverVersion] }

/-- A fired timer the machine takes is its entry's trigger. -/
def RefreshWorld.oweTimed (w : RefreshWorld) (t : Token) : RefreshWorld :=
  match w.core.bind (·.timed? t) with
  | some e => w.owe e
  | none => w

/-- The host takes what the network brought: an answer is stored, then the machine hears it. -/
def RefreshWorld.deliverMsg (w : RefreshWorld) : RxMsg → RefreshWorld
  | .answered t e v => (w.update e (·.storeAt v)).feed (.answered t (rxExecutorNext e))
  | .failed t => w.feed (.failed t)
  | .timerFired t => (w.oweTimed t).feed (.timerFired t)

def RefreshWorld.killed (w : RefreshWorld) : RefreshWorld :=
  { w with core := none, effects := [], requests := [], inbox := [], timers := [], pushes := [] }

/-- The machine starts (held as the host says): every entry triggered. -/
def RefreshWorld.launched (w : RefreshWorld) : RefreshWorld :=
  ({ w with core := some Refresh.initial, entries := w.entries.map RxEntryWorld.trigger } : RefreshWorld).feed
    (.launched w.held)

/-- A session reset reaches the app: every push-signalled entry triggered. -/
def RefreshWorld.sessionReset (w : RefreshWorld) : RefreshWorld :=
  ({ w with entries := w.entries.map fun x => if x.entry.rule.pushSignalled then x.trigger else x } : RefreshWorld).feed
    .sessionReset

/-- The server changes an entry's list. -/
def RefreshWorld.raise (w : RefreshWorld) (e : Refresh.Entry) : RefreshWorld :=
  w.update e fun x => { x with serverVersion := x.serverVersion + 1 }

/-- A change push goes out: the push stands for the change's trigger from now on, delivered or lost. -/
def RefreshWorld.signal (w : RefreshWorld) (e : Refresh.Entry) : RefreshWorld :=
  ({ w with pushes := w.pushes ++ [e] } : RefreshWorld).owe e

/-- A send the machine emitted and the host has not performed. -/
def RefreshWorld.sendPending (w : RefreshWorld) : Bool := w.effects.any (·.isSend)

inductive RxChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  /-- The server changes an entry's list; a signalled change of a push-signalled entry pushes. -/
  | serverChange (e : Refresh.Entry) (signalled : Bool)
  | deliverPush (i : Nat)
  /-- The priority machine holds (a catch-up started): the host feeds the hold, its earlier effects performed. -/
  | hold
  /-- The release (the catch-up's end, or the cap). -/
  | release
  /-- A state event asks for an entry (`updateConfig`, a refresh request). -/
  | refreshRequested (e : Refresh.Entry)
  deriving DecidableEq, Repr, Inhabited

def RxChoice.quiescent : RxChoice → Bool
  | .perform _ | .answer _ | .deliver _ | .fire _ | .deliverPush _ | .release => true
  | .fail _ | .serverChange .. | .hold | .refreshRequested _ => false

def RefreshWorld.next (w : RefreshWorld) : RxChoice → Option RefreshWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun r => { w with requests := w.requests.eraseIdx i }.answerRequest r
  | .fail i => w.requests[i]?.map fun r =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.failed r.1] }
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun m => { w with inbox := w.inbox.eraseIdx i }.deliverMsg m else none
  | .fire i => w.timers[i]?.map fun t => { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] }
  | .serverChange e signalled =>
    if signalled && e.rule.pushSignalled then some ((w.raise e).signal e) else some (w.raise e)
  | .deliverPush i =>
    if w.core.isSome then w.pushes[i]?.map fun e => ({ w with pushes := w.pushes.eraseIdx i }.owe e).feed (.due e)
    else none
  | .hold => if w.sendPending then none else some ({ w with held := true }.feed (.held true))
  | .release => some ({ w with held := false }.feed (.held false))
  | .refreshRequested e => if w.core.isSome then some ((w.owe e).feed (.due e)) else none

/-- What an M3 step does to the refresh world: a kill takes the machine with the app's, a launch starts it once the
store has a state, a first launch's commit starts it (M8a), a session reset's delivery triggers every push-signalled
entry, a lost refresh push leaves the network. `main` is the M3 world before the step. -/
def RefreshWorld.afterMain (w : RefreshWorld) (main : World) : Choice → RefreshWorld
  | .kill => w.killed
  | .launch => if main.store.state.isSome then w.launched else w
  | .commitFirstLaunch i =>
    if (main.firstLaunchAnswers[i]?).isSome && main.store.state.isNone then w.launched else w
  | .deliverReset | .deliverCoveredReset => w.sessionReset
  | .dropOther i => { w with pushes := w.pushes.eraseIdx i }
  | _ => w

/-- The combined world: the M3 world and the refresh world. -/
structure RXWorld where
  main : World
  rx : RefreshWorld
  deriving Repr, Inhabited

inductive RXChoice where
  | main (c : Choice)
  | rx (c : RxChoice)
  deriving DecidableEq, Repr, Inhabited

def RXChoice.quiescent : RXChoice → Bool
  | .main c => c.quiescent
  | .rx c => c.quiescent

def RXWorld.next (w : RXWorld) : RXChoice → Option RXWorld
  | .main c => (w.main.next c).map fun main => { main, rx := w.rx.afterMain w.main c }
  | .rx c => (w.rx.next c).map fun rx => { w with rx }

inductive RXStep : RXWorld → RXWorld → Prop
  | next (c : RXChoice) : w.next c = some w' → RXStep w w'

/-- A quiescent move: an M3 quiescent move while no view watches (else an unwatch), as `FQuiescentStep`, or a refresh
one. -/
inductive RXQuiescentStep : RXWorld → RXWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → RXQuiescentStep w w'
  | rx (c : RxChoice) : c.quiescent = true → w.next (.rx c) = some w' → RXQuiescentStep w w'

inductive RXQuiescentRun : RXWorld → RXWorld → Prop
  | refl (w : RXWorld) : RXQuiescentRun w w
  | step : RXQuiescentStep w w₁ → RXQuiescentRun w₁ w₂ → RXQuiescentRun w w₂

/-- The moves that answer no request (launch sync time, Part 4e): an effect performed, a timer fired, the release, and the
host taking a fired timer (`deliver` of a `timerFired`). A request that never ends is one these moves leave in flight. -/
def RxChoice.stalls (rx : RefreshWorld) : RxChoice → Bool
  | .perform _ | .fire _ | .release => true
  | .deliver i => match rx.inbox[i]? with
    | some (.timerFired _) => true
    | _ => false
  | _ => false

/-- A run of stall moves: nothing is answered or fails, nothing changes on the server, no hold. A fired timer taken
may still make its entry due (a period's timer); a lease's makes nothing due, and the theorem takes leases only. -/
inductive RXStallRun : RXWorld → RXWorld → Prop
  | refl (w : RXWorld) : RXStallRun w w
  | step (c : RxChoice) : c.stalls w.rx = true → w.next (.rx c) = some w₁ → RXStallRun w₁ w₂ → RXStallRun w w₂

inductive RXReachable : RXWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      RXReachable { main := World.initial shape baseDate limits policy ptsTotalLimit, rx := RefreshWorld.start }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      RXReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage, rx := RefreshWorld.start }
  | step : RXReachable w → RXStep w w' → RXReachable w'

/-- Refreshed: every trigger so far has been followed by a stored answer computed after it. -/
def RxSynced (w : RefreshWorld) : Prop := ∀ e, (w.entry e).owed = none

def RxSynced.b (w : RefreshWorld) : Bool := w.entries.all (·.owed.isNone)

/-! ### The invariants the proofs read, as Booleans (checked after every step of the seeded sessions) -/

def _root_.SyncCore.Refresh.Effect.sendToken : Refresh.Effect → Option Token
  | .send t .. => some t
  | .startTimer .. => none

def RxMsg.flightToken : RxMsg → Option Token
  | .answered t .. | .failed t => some t
  | .timerFired _ => none

/-- The tokens of what a request in flight has on its way: its send, the request, its answer or failure. -/
def RefreshWorld.flightTokens (w : RefreshWorld) : List Token :=
  w.effects.filterMap Refresh.Effect.sendToken ++ w.requests.map (·.1) ++ w.inbox.filterMap RxMsg.flightToken

/-- The machine's state of an entry. -/
def _root_.SyncCore.Refresh.State.of (s : Refresh.State) (e : Refresh.Entry) : Refresh.EntryState :=
  (s.entries.find? (·.entry == e)).getD { entry := e }

/-- A timer's token on its way: its effect, the world's timer, its firing. -/
def RefreshWorld.timerOnWay (w : RefreshWorld) (t : Token) : Bool :=
  w.effects.any (fun e => match e with | .startTimer t' _ => t' == t | _ => false) || w.timers.contains t ||
    w.inbox.contains (.timerFired t)

/-- An entry's request in flight carries an answer covering `v` if it has been answered. -/
def RefreshWorld.answerCovers (w : RefreshWorld) (t : Token) (e : Refresh.Entry) (v : Nat) : Bool :=
  w.inbox.all fun m => match m with
    | .answered t' e' v' => !(t' == t && e' == e) || decide (v ≤ v')
    | _ => true

/-- What makes an owed entry's refresh come: due, a request in flight whose answer (if any) covers it, a timer on its
way, a change push on its way, or (push-signalled) a session reset the M3 world owes. -/
def RXWorld.obligedB (w : RXWorld) (e : Refresh.Entry) : Bool :=
  match (w.rx.entry e).owed, w.rx.core with
  | some v, some s =>
    let x := s.of e
    x.due || x.timer.isSome ||
      (match x.inFlight with
        | some t => w.rx.answerCovers t e v
        | none => false) ||
      w.rx.pushes.contains e || (e.rule.pushSignalled && decide (0 < w.main.owedResets))
  | _, _ => true

def RXWorld.invB (w : RXWorld) : Bool :=
  let rx := w.rx
  -- the machine runs exactly when the app's core does over a store with a state
  rx.core.isSome == (w.main.core.isSome && w.main.store.state.isSome) &&
  rx.entries.map (·.entry) == Refresh.Entry.all &&
  rx.pushes.all (·.rule.pushSignalled) &&
  rx.entries.all (fun x => x.owed.all (· ≤ x.serverVersion) && decide (x.stored ≤ x.serverVersion)) &&
  (!rx.held || !rx.sendPending) &&
  match rx.core with
  | none => rx.effects.isEmpty && rx.requests.isEmpty && rx.inbox.isEmpty && rx.timers.isEmpty
  | some s =>
    s.held == rx.held && s.launched &&
    decide (s.active ≤ Refresh.cap) &&
    decide rx.flightTokens.Nodup &&
    -- every item in flight is its entry's request in flight, and every request in flight has one
    rx.effects.all (fun e => match e with
      | .send t entry _ => (s.of entry).inFlight == some t
      | _ => true) &&
    rx.requests.all (fun r => (s.of r.2).inFlight == some r.1) &&
    rx.inbox.all (fun m => match m with
      | .answered t entry v => (s.of entry).inFlight == some t &&
          decide ((rx.entry entry).stored ≤ v) && decide (v ≤ (rx.entry entry).serverVersion)
      | .failed t => s.entries.any (·.inFlight == some t)
      | .timerFired _ => true) &&
    s.entries.all (fun x => match x.inFlight with
      | some t => rx.flightTokens.contains t
      | none => true) &&
    s.entries.all (fun x => match x.timer with
      | some t => rx.timerOnWay t
      | none => true) &&
    -- every request in flight within its lease has its lease on its way (Part 4e: the lease's timer runs under the
    -- request's own token)
    s.entries.all (fun x => match x.inFlight with
      | some t => x.expired || rx.timerOnWay t
      | none => true) &&
    Refresh.Entry.all.all w.obligedB

/-! ### Seeded runs -/

/-- The M3 world's random pick, without taking it (as the priority world's). -/
def World.rxRandomChoice (w : World) (rng : Rng) : Choice × Rng :=
  let enabled := ((List.range Choice.kinds).zip kindWeights).filter fun kw => w.choicesOf kw.1 > 0
  let total := enabled.foldl (fun acc kw => acc + kw.2) 0
  let drawnKind := rng.below total
  let kind := pickKind enabled drawnKind.value
  let drawnIndex := drawnKind.rng.below (w.choicesOf kind)
  (choiceOf w kind drawnIndex.value, drawnIndex.rng)

/-- The refresh world's moves (and the M3 world's loss of a refresh push), by kind: how many choices, and which. -/
def RXWorld.rxChoicesOf (w : RXWorld) : Nat → Nat
  | 0 => w.rx.effects.length
  | 1 | 2 => w.rx.requests.length
  | 3 => if w.rx.core.isSome then w.rx.inbox.length else 0
  | 4 => w.rx.timers.length
  | 5 => 2 * Refresh.Entry.all.length
  | 6 => if w.rx.core.isSome then w.rx.pushes.length else 0
  | 7 => if w.rx.sendPending then 0 else 1
  | 8 => 1
  | 9 => if w.rx.core.isSome then Refresh.Entry.all.length else 0
  | 10 => w.rx.pushes.length
  | _ => 0

def rxChoiceOf (kind index : Nat) : RXChoice :=
  match kind with
  | 0 => .rx (.perform index)
  | 1 => .rx (.answer index)
  | 2 => .rx (.fail index)
  | 3 => .rx (.deliver index)
  | 4 => .rx (.fire index)
  | 5 => .rx (.serverChange (Refresh.Entry.all.getD (index / 2) .attachMenuBots) (index % 2 == 0))
  | 6 => .rx (.deliverPush index)
  | 7 => .rx .hold
  | 8 => .rx .release
  | 9 => .rx (.refreshRequested (Refresh.Entry.all.getD index .appConfiguration))
  | _ => .main (.dropOther index)

def rxKindWeights : List Nat := [20, 10, 3, 20, 5, 6, 10, 2, 4, 2, 3]

/-- A seeded random step: the M3 world's pick one step in two, a refresh move otherwise. -/
def RXWorld.randomStep (w : RXWorld) (rng : Rng) : RXWorld × Rng :=
  let side := rng.below 2
  if side.value == 0 then
    let picked := w.main.rxRandomChoice side.rng
    ((w.next (.main picked.1)).getD w, picked.2)
  else
    let enabled := ((List.range rxKindWeights.length).zip rxKindWeights).filter fun kw => w.rxChoicesOf kw.1 > 0
    let total := enabled.foldl (fun acc kw => acc + kw.2) 0
    let drawnKind := side.rng.below total
    let kind := pickKind enabled drawnKind.value
    let drawnIndex := drawnKind.rng.below (w.rxChoicesOf kind)
    ((w.next (rxChoiceOf kind drawnIndex.value)).getD w, drawnIndex.rng)

/-- An owed entry the machine holds idle with its timer in the world's list: the timer to fire. -/
def RXWorld.owedTimer? (w : RXWorld) : Option Nat :=
  match w.rx.core with
  | some s =>
    let idle := Refresh.Entry.all.filter fun e =>
      (w.rx.entry e).owed.isSome && !(s.of e).due && (s.of e).inFlight.isNone
    (idle.filterMap fun e => (s.of e).timer.bind fun t => w.rx.timers.idxOf? t).head?
  | none => none

/-- The first quiescent move of the liveness proofs' run: the M3 world's until it is terminal, then the release, a
refresh move that drains what is on its way, a push's delivery, and last an owed entry's timer. -/
def RXWorld.quiescentChoice? (w : RXWorld) : Option RXChoice :=
  match w.main.quiescentChoice? with
  | some c => some (.main c)
  | none =>
    if w.rx.held then some (.rx .release) else
    match [RxChoice.perform 0, .answer 0, .deliver 0, .deliverPush 0].find? (fun c => (w.rx.next c).isSome) with
    | some c => some (.rx c)
    | none => w.owedTimer?.map fun i => .rx (.fire i)

def RXWorld.quiesce (w : RXWorld) : Nat → RXWorld
  | 0 => w
  | fuel + 1 =>
    match w.quiescentChoice? with
    | some c => match w.next c with
      | some next => next.quiesce fuel
      | none => w
    | none => w

structure RefreshRunSummary where
  seed : Nat
  /-- `invB` held after every step. -/
  invEveryStep : Bool
  /-- The quiesced world: the M3 world synced and terminal, every trigger followed, no push left. -/
  synced : Bool
  sends : Nat
  drops : Nat
  resets : Nat
  deriving DecidableEq, Repr, Inhabited

structure RefreshRunState where
  world : RXWorld
  rng : Rng
  inv : Bool := true
  sends : Nat := 0
  drops : Nat := 0
  resets : Nat := 0

def RefreshRunState.advance (r : RefreshRunState) : RefreshRunState :=
  let stepped := r.world.randomStep r.rng
  let w := stepped.1
  { world := w, rng := stepped.2, inv := r.inv && w.invB,
    sends := r.sends + (if w.rx.requests.length > r.world.rx.requests.length then 1 else 0),
    drops := r.drops + (if w.main.owedResets > r.world.main.owedResets && w.rx.pushes.length < r.world.rx.pushes.length
      then 1 else 0),
    resets := r.resets + (if w.main.owedResets < r.world.main.owedResets && w.main.core.isSome then 1 else 0) }

def RefreshRunState.run : Nat → RefreshRunState → RefreshRunState
  | 0, r => r
  | n + 1, r => RefreshRunState.run n r.advance

/-- A seeded random session of the refresh world over the M3 world's shape (a fresh login for an even seed), then
quiescence: the invariants after every step, and the quiesced world synced. -/
def refreshRun (seed steps : Nat) (shape : Shape) (limits : Limits) : RefreshRunSummary :=
  let start : RefreshRunState := { world := { main := runStart seed shape limits, rx := RefreshWorld.start },
                                   rng := { state := seed.toUInt64 } }
  let ran := RefreshRunState.run steps start
  let fuel := 2 * ran.world.main.bound + 40 * (ran.world.rx.effects.length + ran.world.rx.requests.length +
    ran.world.rx.inbox.length + ran.world.rx.pushes.length + 10)
  let quiesced := ran.world.quiesce fuel
  { seed, invEveryStep := ran.inv && quiesced.invB,
    synced := quiesced.main.syncedB && quiesced.main.terminalB && RxSynced.b quiesced.rx && quiesced.rx.pushes.isEmpty,
    sends := ran.sends, drops := ran.drops, resets := ran.resets }

end Model
