import Model.Run
import Model.HistoryWorld
import Model.ReadStateWorld
import Model.OutboxWorld
import SyncCore.Priority.Hold

/-!
The priority world (M7 Task 2, decision 9): the M3 world with the priority machine beside it, and the history, read
state and outbox worlds each with the hold (the owner's rulings of 2026-11-02: no foreground poll; every chain the
existing triggers start is a catch-up, held until `chatListCurrent` or the cap).

`PWorld`: the M3 world (`main`; its `foreground` move unchanged: it re-reads the account state and polls nothing), the
priority machine and the cap's timers. The host feeds the machine what it sees of the account's effects as they are
performed: a poll's read is a chain's start, the chain's end its commit, the `idle` status `idle`; before each it reads
which of the first page's channels have work (`World.pagePending`). The first page is the host's read of the store,
an environment move (`firstPage`) with its channels and whether a hole lies above it. While `background` is held the
host does not perform the start of a reset of a channel off the first page (`PWorld.holds`): the effect stays in the M3
world's list, which a world may perform in any order, so every move of a `PWorld` is a move of the M3 world or the
priority machine's own, and the M3 world's theorems hold of `main` as they are (`Proofs/Priority/Safety.lean`). A kill
takes the machine with the app's; the extension's moves leave it alone.

`HHeldWorld`, `RHeldWorld`, `OHeldWorld`: a domain world and `held`, the host's word of whether `background` is held.
While held the host does not give the machine a background want (a revalidation batch, a stored validation, an entry of
a background outbox tag): the move that would is not taken, and the want stays where the world keeps it (the views, the
stored operation, the operation log) until the release, after which the host gives it as it stands then. Held runs are
the domain world's own runs, so its invariants hold of them as they are; the release is a quiescent move.
-/

namespace Model

open SyncCore

/-! ### The M3 world with the priority machine -/

/-- The first page's channels that have work, as the host reads them from the app's channel machine. -/
def World.pagePending (w : World) (page : List ChannelId) : List ChannelId :=
  match w.chan.core with
  | some core => Priority.pendingAmong core page
  | none => []

/-- What the host feeds the priority machine when it performs the account's effect `i`. -/
def World.priorityInput (w : World) : Choice → Option Priority.Input
  | .perform i =>
    match w.effects[i]? with
    | some (.readPollInputs _) => some .chainStarted
    | some (.endChain _ _) => some .chainEnded
    | some (.status .idle) => some .idle
    | _ => none
  | _ => none

def Choice.isExt : Choice → Bool
  | .extLaunch | .extKill | .extPerform _ | .extAnswer _ | .extFail _ | .extDeliver _ | .extFire _ => true
  | _ => false

structure PWorld where
  main : World
  prio : Priority.State := Priority.initial {}
  /-- The cap's timers started and not yet fired. -/
  timers : List Token := []
  deriving Repr, Inhabited

def startedTimers (effects : Array Priority.Effect) : List Token :=
  effects.toList.filterMap fun
    | .startTimer t _ => some t
    | _ => none

def PWorld.feed (w : PWorld) (x : Priority.Input) : PWorld :=
  let stepped := w.prio.step x
  { w with prio := stepped.state, timers := w.timers ++ startedTimers stepped.effects }

/-- The host reads the first page's channels with work again (after a move of the app's machines). -/
def PWorld.refresh (w : PWorld) : PWorld := w.feed (.pending (w.main.pagePending w.prio.firstPage))

def PWorld.feedOpt (w : PWorld) : Option Priority.Input → PWorld
  | some x => w.feed x
  | none => w

/-- The host keeps this move from happening: the start of a reset of a channel off the first page, while `background`
is held. -/
def PWorld.holds (w : PWorld) : Choice → Bool
  | .chPerform i =>
    match w.main.chan.core, w.main.chan.effects[i]? with
    | some core, some e => Priority.holdsChannelEffect w.prio core e
    | _, _ => false
  | _ => false

inductive PChoice where
  | main (c : Choice)
  /-- The host reads the first page from the store: its channels and whether a chat-list hole lies above it. -/
  | firstPage (channels : List Nat) (holeAbove : Bool)
  /-- The cap's `i`-th timer fires. -/
  | fireCap (i : Nat)
  deriving DecidableEq, Repr, Inhabited

def PChoice.quiescent : PChoice → Bool
  | .main c => c.quiescent
  | .firstPage .. => false
  | .fireCap _ => true

/-- After the M3 move `c` to `main`: a kill takes the machine with the app's; the extension's moves leave it alone;
after any other the host reads the first page's work, then feeds what it saw of the account's effect. -/
def PWorld.afterMain (w : PWorld) (c : Choice) (main : World) : PWorld :=
  match c with
  | .kill => { main, prio := Priority.initial {}, timers := [] }
  | _ =>
    if c.isExt then { w with main }
    else ({ w with main } : PWorld).refresh.feedOpt (w.main.priorityInput c)

def PWorld.next (w : PWorld) : PChoice → Option PWorld
  | .main c => if w.holds c then none else (w.main.next c).map (w.afterMain c)
  | .firstPage channels holeAbove =>
    if w.main.core.isSome then
      let page := channels.map (⟨·⟩)
      some (w.feed (.firstPage page holeAbove (w.main.pagePending page)))
    else none
  | .fireCap i => w.timers[i]?.map fun t => { w with timers := w.timers.eraseIdx i }.feed (.timerFired t)

inductive PStep : PWorld → PWorld → Prop
  | next (c : PChoice) : w.next c = some w' → PStep w w'

/-- A quiescent move: an M3 quiescent move (while no view watches, as M3's), or the cap's timer. -/
inductive PQuiescentStep : PWorld → PWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → PQuiescentStep w w'
  | fireCap (i : Nat) : w.next (.fireCap i) = some w' → PQuiescentStep w w'

inductive PQuiescentRun : PWorld → PWorld → Prop
  | refl (w : PWorld) : PQuiescentRun w w
  | step : PQuiescentStep w w₁ → PQuiescentRun w₁ w₂ → PQuiescentRun w w₂

inductive PReachable : PWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      PReachable { main := World.initial shape baseDate limits policy ptsTotalLimit }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      PReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage }
  | step : PReachable w → PStep w w' → PReachable w'

/-- `chatListCurrent`'s definition (decision 5) over the world: the chain committed, the first page read with no hole
above it, and none of its channels with work in the app's channel machine. -/
def PWorld.pageCurrent (w : PWorld) : Prop :=
  w.prio.committed = true ∧ w.prio.known = true ∧ w.prio.holeAbove = false ∧
    ∀ c ∈ w.prio.firstPage, c ∉ w.main.pagePending w.prio.firstPage

/-! ### The domain worlds with the hold -/

/-- A history move that gives the machine a background want: none in this world since the owner's ruling that an open
chat's revalidation is visible (its only background source, preload, is not in the history world); the hold is kept so
that a background source added later is held. -/
def HChoice.heldBack : HChoice → Bool
  | _ => false

structure HHeldWorld where
  h : HistoryWorld
  held : Bool := false
  deriving Repr, Inhabited

inductive HHChoice where
  | inner (c : HChoice)
  | hold
  | release
  deriving DecidableEq, Repr, Inhabited

def HHChoice.quiescent : HHChoice → Bool
  | .inner c => c.quiescent
  | .hold => false
  | .release => true

def HHeldWorld.next (w : HHeldWorld) : HHChoice → Option HHeldWorld
  | .inner c => if w.held && c.heldBack then none else (w.h.next c).map fun h => { w with h }
  | .hold => some { w with held := true }
  | .release => some { w with held := false }

inductive HHReachable : HHeldWorld → Prop
  | initial (chats : List HChat) (nextId : Nat) (spaces : List (Nat × MsgSpaces)) : (chats.map (·.peer)).Nodup →
      0 < nextId → (∀ c ∈ chats, c.server.Pairwise (· < ·) ∧ ∀ i ∈ c.server, 0 < i ∧ i < nextId ∧ i ≤ History.topId) →
      HHReachable { h := { chats, nextId, stores := [], spaces } }
  | step : HHReachable w → w.next c = some w' → HHReachable w'
  | kill : HHReachable w → HHReachable { w with h := w.h.killed }
  | launch : HHReachable w → w.h.core = none → HHReachable { w with h := w.h.launched }

inductive HHQRun : HHeldWorld → HHeldWorld → Prop
  | refl (w : HHeldWorld) : HHQRun w w
  | step {w w₁ w₂ : HHeldWorld} {c : HHChoice} : c.quiescent = true → w.next c = some w₁ → HHQRun w₁ w₂ → HHQRun w w₂

/-- A read-state move that gives the machine a background want: a stored validation. -/
def RWorld.heldBack (w : RWorld) : RChoice → Bool
  | .rs (.want k) => (w.rs.chatOf k).any fun c => c.pending == some .validate
  | _ => false

structure RHeldWorld where
  w : RWorld
  held : Bool := false
  deriving Repr, Inhabited

inductive RHChoice where
  | inner (c : RChoice)
  | hold
  | release
  deriving DecidableEq, Repr, Inhabited

def RHChoice.quiescent : RHChoice → Bool
  | .inner c => c.quiescent
  | .hold => false
  | .release => true

def RHeldWorld.next (x : RHeldWorld) : RHChoice → Option RHeldWorld
  | .inner c => if x.held && x.w.heldBack c then none else (x.w.next c).map fun w => { x with w }
  | .hold => some { x with held := true }
  | .release => some { x with held := false }

inductive RHReachable : RHeldWorld → Prop
  | initial : RReachable w → RHReachable { w }
  | step : RHReachable x → x.next c = some x' → RHReachable x'

/-- A quiescent move: an inner quiescent move (the M3 part while no view watches, as `RQuiescentStep`), or the release. -/
inductive RHQuiescentStep : RHeldWorld → RHeldWorld → Prop
  | main (c : Choice) : c.quiescent = true → (x.w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      x.next (.inner (.main c)) = some x' → RHQuiescentStep x x'
  | rs (c : RsChoice) : c.quiescent = true → x.next (.inner (.rs c)) = some x' → RHQuiescentStep x x'
  | release : x.next .release = some x' → RHQuiescentStep x x'

inductive RHQRun : RHeldWorld → RHeldWorld → Prop
  | refl (x : RHeldWorld) : RHQRun x x
  | step : RHQuiescentStep x x₁ → RHQRun x₁ x₂ → RHQRun x x₂

/-- An outbox move that gives the machine a want the hold keeps: a stored pull, or an entry of a tag held whole
(`Priority.outboxEntryHeld`). -/
def OWorld.heldBack (w : OWorld) : OChoice → Bool
  | .ob (.want i) => (w.ob.stored[i]?).any fun e => Priority.outboxEntryHeld e.slot.tag e.pull
  | _ => false

structure OHeldWorld where
  w : OWorld
  held : Bool := false
  deriving Repr, Inhabited

inductive OHChoice where
  | inner (c : OChoice)
  | hold
  | release
  deriving DecidableEq, Repr, Inhabited

def OHChoice.quiescent : OHChoice → Bool
  | .inner c => c.quiescent
  | .hold => false
  | .release => true

def OHeldWorld.next (x : OHeldWorld) : OHChoice → Option OHeldWorld
  | .inner c => if x.held && x.w.heldBack c then none else (x.w.next c).map fun w => { x with w }
  | .hold => some { x with held := true }
  | .release => some { x with held := false }

inductive OHReachable : OHeldWorld → Prop
  | initial : OReachable w → OHReachable { w }
  | step : OHReachable x → x.next c = some x' → OHReachable x'

inductive OHQuiescentStep : OHeldWorld → OHeldWorld → Prop
  | main (c : Choice) : c.quiescent = true → (x.w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      x.next (.inner (.main c)) = some x' → OHQuiescentStep x x'
  | ob (c : ObChoice) : c.quiescent = true → x.next (.inner (.ob c)) = some x' → OHQuiescentStep x x'
  | release : x.next .release = some x' → OHQuiescentStep x x'

inductive OHQRun : OHeldWorld → OHeldWorld → Prop
  | refl (x : OHeldWorld) : OHQRun x x
  | step : OHQuiescentStep x x₁ → OHQRun x₁ x₂ → OHQRun x x₂

/-! ### Runs -/

/-- The first page the runs read: the server's ranking's first `size` chats' channels (`Server.ranked`). A channel the
current chain named too long is ranked by the top its `updateChannelTooLong` carries, which is the server's own
(the owner, 2026-11-03: "use the new updateChannelTooLong with the additional fields"; before, M7a's stopgap added
every named channel, `chan.asked`). The host's fallback for an update without a top (on the page) is the host's
read, which the machine takes as given. -/
def PWorld.drawnPage (w : PWorld) (size : Nat) : List Nat :=
  (w.main.server.ranked.take size).filterMap fun r => match r.chat with
    | .channel id => some id
    | _ => none

/-- The M3 world's random pick (`World.randomStep`'s), without taking it. -/
def World.randomChoice (w : World) (rng : Rng) : Choice × Rng :=
  let enabled := ((List.range Choice.kinds).zip kindWeights).filter fun kw => w.choicesOf kw.1 > 0
  let total := enabled.foldl (fun acc kw => acc + kw.2) 0
  let drawnKind := rng.below total
  let kind := pickKind enabled drawnKind.value
  let drawnIndex := drawnKind.rng.below (w.choicesOf kind)
  (choiceOf w kind drawnIndex.value, drawnIndex.rng)

/-- A seeded random step of the priority world: the M3 world's random pick (skipped while the hold keeps it), one
step in twenty the host's read of the first page, one in twenty the cap's oldest timer. -/
def PWorld.randomStep (w : PWorld) (rng : Rng) (size : Nat) : PWorld × Rng :=
  let drawn := rng.below 20
  if drawn.value == 0 then
    ((w.next (.firstPage (w.drawnPage size) false)).getD w, drawn.rng)
  else if drawn.value == 1 && !w.timers.isEmpty then
    ((w.next (.fireCap 0)).getD w, drawn.rng)
  else
    let picked := w.main.randomChoice drawn.rng
    ((w.next (.main picked.1)).getD w, picked.2)

/-- The rng `randomStep` hands the M3 pick (to count the picks the hold kept). -/
def PWorld.rng20 (_ : PWorld) (rng : Rng) : Rng := (rng.below 20).rng

/-- The first quiescent move: the M3 world's (`quiescentChoice?`) unless the hold keeps it, else the cap's oldest
timer. -/
def PWorld.quiescentChoice? (w : PWorld) : Option PChoice :=
  match w.main.quiescentChoice? with
  | some c => if w.holds c || (w.next (.main c)).isNone then (if w.timers.isEmpty then none else some (.fireCap 0))
    else some (.main c)
  | none => if w.timers.isEmpty then none else some (.fireCap 0)

def PWorld.quiesce (w : PWorld) : Nat → PWorld
  | 0 => w
  | fuel + 1 =>
    match w.quiescentChoice? with
    | some c => match w.next c with
      | some next => next.quiesce fuel
      | none => w
    | none => w

/-- `pageCurrent`, checked. -/
def PWorld.pageCurrentB (w : PWorld) : Bool :=
  w.prio.committed && w.prio.known && !w.prio.holeAbove &&
    w.prio.firstPage.all fun c => !(w.main.pagePending w.prio.firstPage).contains c

/-- A hold has its cap's timer on its way. -/
def PWorld.timerOkB (w : PWorld) : Bool :=
  !w.prio.held || match w.prio.timer with
    | some t => w.timers.contains t
    | none => false

structure PriorityRunSummary where
  seed : Nat
  agreedEveryStep : Bool
  /-- Every step that reported `chatListCurrent` left a world where its definition holds. -/
  soundEveryStep : Bool
  /-- Every hold had its cap's timer on its way. -/
  timerEveryStep : Bool
  /-- The quiesced world is synced (the account and every channel), released and terminal. -/
  synced : Bool
  holds : Nat
  /-- M3 picks the hold kept from happening. -/
  kept : Nat
  currents : Nat
  deriving DecidableEq, Repr, Inhabited

structure PriorityRunState where
  world : PWorld
  rng : Rng
  agreed : Bool := true
  sound : Bool := true
  timer : Bool := true
  holds : Nat := 0
  kept : Nat := 0
  currents : Nat := 0

def PriorityRunState.advance (r : PriorityRunState) (size : Nat) : PriorityRunState :=
  let before := r.world
  let stepped := before.randomStep r.rng size
  let w := stepped.1
  let reported := w.prio.phase == .chatListCurrent && before.prio.phase != .chatListCurrent
  let d := (r.rng.below 20).value
  let mainPick := d != 0 && !(d == 1 && !before.timers.isEmpty)
  let picked := (before.main.randomChoice (before.rng20 r.rng)).1
  { world := w, rng := stepped.2,
    agreed := r.agreed && agreesB w.main.store w.main.server && channelsAgreeB w.main.store w.main.server w.main.chan.left,
    sound := r.sound && (!reported || w.pageCurrentB),
    timer := r.timer && w.timerOkB,
    holds := r.holds + (if w.prio.held && !before.prio.held then 1 else 0),
    kept := r.kept + (if mainPick && before.holds picked then 1 else 0),
    currents := r.currents + (if reported then 1 else 0) }

def PriorityRunState.run (size : Nat) : Nat → PriorityRunState → PriorityRunState
  | 0, r => r
  | n + 1, r => PriorityRunState.run size n (r.advance size)

/-- A seeded random session of the priority world (first page: the server's `size` newest chats' channels), then
quiescence; the checks as `worldRun`'s, and the phase against its definition. -/
def priorityRun (seed steps size : Nat) (shape : Shape) (limits : Limits) : PriorityRunSummary :=
  let start : PriorityRunState :=
    { world := { main := World.initial shape 1700000000 limits {} (drawnPtsTotalLimit seed) },
      rng := { state := seed.toUInt64 } }
  let ran := PriorityRunState.run size steps start
  let quiesced := ran.world.quiesce (2 * ran.world.main.bound + 2 * ran.world.timers.length + 4)
  { seed, agreedEveryStep := ran.agreed, soundEveryStep := ran.sound, timerEveryStep := ran.timer,
    synced := quiesced.main.syncedB && quiesced.main.channelsSyncedB && quiesced.main.terminalB && !quiesced.prio.held,
    holds := ran.holds, kept := ran.kept, currents := ran.currents }

end Model
