import Model.World
import SyncCore.Outbox.Step

/-!
The outbox's world (M6 plan decision 3, the M6b addendum A6), composed beside the M3 world as the read state's is
(M6a). The store holds the operation logs (`stored`: an entry per local change, its slot and its index in the logs,
which grow by one with every change; Postbox, so they persist across a kill). The server keeps, per slot, what it
recorded (`server`: the entries of every request it took; whatever the tag's merge rule, three-way, last writer,
server wins, fire-and-forget or apply, the server's copy takes the request's entries: the newest's value for the
replacing tags, the union for union, each in order for append, which this abstraction does not tell apart). The
environment makes local changes (any tag, any key), fails requests transiently, and refuses them definitely (a
definite answer: the server records nothing). The host feeds the machine each stored entry it does not hold (`want`),
sends each request with the slot's stored entries in its range (what the request carries), records each answer by its
request's token (what it carried, and whether the server took it), and performs commits by that record alone: the
entries the request carried leave the store, logged as rejected after a definite answer. So the world never trusts
the core's numbers for a write.

Two ghosts make the theorems' statements: `changes` (every local change made) and `rejected` (every entry a definite
answer ended, the host's log). The machine runs with the app's core: launched and killed with it. Its steps change only
this world; the M3 world's steps change it only at a kill and a launch (the account reset and the extension leave the
operation logs as they are), so every M3 theorem holds of the combined world's M3 part as it is, and the outbox's are
about this part (`Proofs/Outbox/`).
-/

namespace Model

open SyncCore

/-- A stored entry of an operation log: its slot, its index in the logs, and whether it is a pull (its adder's fetch of the
server's copy, launch sync time Part 4c) rather than a local change. -/
structure ObEntry where
  slot : Outbox.Slot
  index : Nat
  pull : Bool
  deriving DecidableEq, Repr, Inhabited

/-- What the host feeds the machine for a stored entry. -/
def ObEntry.entry (e : ObEntry) : Outbox.Entry := { slot := e.slot, first := e.index, last := e.index }

/-- A background tag's (a pull, the app log): outside `no_lost_change`. -/
def ObEntry.background (e : ObEntry) : Bool := e.slot.tag.rule.background

structure OutboxWorld where
  /-- The operation logs: one entry per local change not yet committed. -/
  stored : List ObEntry := []
  nextIndex : Nat := 0
  /-- What the server recorded (its copy of every slot). -/
  server : List ObEntry := []
  /-- Every local change made (a ghost). -/
  changes : List ObEntry := []
  /-- Every entry a definite answer ended (a ghost: the host's log). -/
  rejected : List ObEntry := []
  core : Option Outbox.State := none
  /-- The machine runs at content `Token`. -/
  effects : List (Outbox.Effect Token) := []
  /-- Requests out: the token, and the stored entries the request carries. -/
  requests : List (Token × List ObEntry) := []
  /-- The answers the host received, by request token: what the request carried, and whether the server took it (a
  definite answer: not), until a commit takes them. -/
  answered : List (Token × List ObEntry × Bool) := []
  inbox : List (Outbox.Input Token) := []
  timers : List Token := []
  deriving DecidableEq, Repr, Inhabited

/-- The stored entries a want's request carries: its slot's, in its range. -/
def OutboxWorld.carried (w : OutboxWorld) (e : Outbox.Entry) : List ObEntry :=
  w.stored.filter fun x => x.slot == e.slot && decide (e.first ≤ x.index) && decide (x.index ≤ e.last)

/-- The core takes `input`; its effects join the ones not yet performed. -/
def OutboxWorld.feed (w : OutboxWorld) (input : Outbox.Input Token) : OutboxWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

/-- The commit of request `r`: by the host's record of its answer (the latest under that token) alone, the entries it
carried leave the store, logged as rejected after a definite answer; the record goes. Without a record, nothing. -/
def OutboxWorld.commitRequest (w : OutboxWorld) (t r : Token) : OutboxWorld :=
  match w.answered.reverse.find? (·.1 == r) with
  | some (_, payload, ok) =>
    { w with stored := w.stored.filter (fun x => !payload.contains x),
             rejected := if ok then w.rejected else w.rejected ++ payload,
             answered := w.answered.filter (·.1 != r), inbox := w.inbox ++ [.committed t] }
  | none => { w with inbox := w.inbox ++ [.committed t] }

/-- The host performs an effect: a request goes out with what it carries, a commit runs by its record, a timer
starts, a cancelled request is forgotten. -/
def OutboxWorld.performEffect (w : OutboxWorld) : Outbox.Effect Token → OutboxWorld
  | .send token e => { w with requests := w.requests ++ [(token, w.carried e)] }
  | .commit token request _ => w.commitRequest token request
  | .startTimer token _ => { w with timers := w.timers ++ [token] }
  | .cancel token =>
    { w with requests := w.requests.filter (·.1 != token),
             inbox := w.inbox.filter fun i => match i with
               | .answered t _ => t != token
               | _ => true }

/-- The server takes request `r`: its copy records what it carried. -/
def OutboxWorld.answerRequest (w : OutboxWorld) (r : Token × List ObEntry) : OutboxWorld :=
  { w with server := w.server ++ r.2, answered := w.answered ++ [(r.1, r.2, true)],
           inbox := w.inbox ++ [.answered r.1 (.ok r.1)] }

/-- The server refuses request `r` definitely: nothing recorded. -/
def OutboxWorld.rejectRequest (w : OutboxWorld) (r : Token × List ObEntry) : OutboxWorld :=
  { w with answered := w.answered ++ [(r.1, r.2, false)],
           inbox := w.inbox ++ [.answered r.1 (.failed (.definite 400 "REJECTED"))] }

/-- A local change, or a pull (`pull`): an entry of slot `k` joins the logs. -/
def OutboxWorld.change (w : OutboxWorld) (k : Outbox.Slot) (pull : Bool) : OutboxWorld :=
  { w with stored := w.stored ++ [⟨k, w.nextIndex, pull⟩], changes := w.changes ++ [⟨k, w.nextIndex, pull⟩],
           nextIndex := w.nextIndex + 1 }

def OutboxWorld.killed (w : OutboxWorld) : OutboxWorld :=
  { w with core := none, effects := [], requests := [], answered := [], inbox := [], timers := [] }

def OutboxWorld.launched (w : OutboxWorld) : OutboxWorld := { w with core := some Outbox.initial }

inductive ObChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | reject (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  /-- The host feeds stored entry `i`, which the machine does not hold. -/
  | want (i : Nat)
  /-- The environment: a local change of slot `k`, or a pull its adder writes (`pull`). -/
  | change (k : Outbox.Slot) (pull : Bool)
  deriving DecidableEq, Repr, Inhabited

def ObChoice.quiescent : ObChoice → Bool
  | .perform _ | .answer _ | .deliver _ | .fire _ | .want _ => true
  | .fail _ | .reject _ | .change _ _ => false

def OutboxWorld.next (w : OutboxWorld) : ObChoice → Option OutboxWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun r => { w with requests := w.requests.eraseIdx i }.answerRequest r
  | .fail i => w.requests[i]?.map fun r =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered r.1 (.failed .transient)] }
  | .reject i => w.requests[i]?.map fun r => { w with requests := w.requests.eraseIdx i }.rejectRequest r
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input
    else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .want i =>
    match w.core, w.stored[i]? with
    | some core, some x => if core.covers x.entry then none else some (w.feed (.added x.entry x.pull))
    | _, _ => none
  | .change k pull => some (w.change k pull)

/-- The combined world: the M3 world and the outbox's. -/
structure OWorld where
  main : World
  ob : OutboxWorld
  deriving Repr, Inhabited

inductive OChoice where
  | main (c : Choice)
  | ob (c : ObChoice)
  deriving DecidableEq, Repr, Inhabited

def OChoice.quiescent : OChoice → Bool
  | .main c => c.quiescent
  | .ob c => c.quiescent

/-- What an M3 step does to the outbox: a kill takes its machine with the app's, a launch starts it once the store has
a state, a first launch's commit starts it (M8a); nothing else touches it (the operation logs persist, and the extension
does not run the outbox). `main` is the M3 world before the step. -/
def OutboxWorld.afterMain (w : OutboxWorld) (main : World) : Choice → OutboxWorld
  | .kill => w.killed
  | .launch => if main.store.state.isSome then w.launched else w
  | .commitFirstLaunch i =>
    if (main.firstLaunchAnswers[i]?).isSome && main.store.state.isNone then w.launched else w
  | _ => w

def OWorld.next (w : OWorld) : OChoice → Option OWorld
  | .main c => (w.main.next c).map fun main => { main, ob := w.ob.afterMain w.main c }
  | .ob c => (w.ob.next c).map fun ob => { w with ob }

inductive OStep : OWorld → OWorld → Prop
  | next (c : OChoice) : w.next c = some w' → OStep w w'

/-- A quiescent move of the combined world: an M3 quiescent step, or an outbox one. -/
inductive OQuiescentStep : OWorld → OWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → OQuiescentStep w w'
  | ob (c : ObChoice) : c.quiescent = true → w.next (.ob c) = some w' → OQuiescentStep w w'

/-- The app starts with empty operation logs. -/
inductive OReachable : OWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      OReachable { main := World.initial shape baseDate limits policy ptsTotalLimit, ob := {} }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      OReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage, ob := {} }
  | step : OReachable w → OStep w w' → OReachable w'

/-! ### `no_lost_change`'s vocabulary (spec section 7) -/

/-- The local changes `no_lost_change` speaks of: every change of a tag that is not in the background, pulls aside. -/
def OutboxWorld.localChanges (w : OutboxWorld) : List ObEntry := w.changes.filter fun c => !c.background && !c.pull

/-- The change's entry is still in the operation logs. -/
def OutboxWorld.inOutbox (w : OutboxWorld) (c : ObEntry) : Prop := c ∈ w.stored

/-- The server took a request that carried the change (its copy reflects it, or a newer one by the tag's merge). -/
def OutboxWorld.serverReflects (w : OutboxWorld) (c : ObEntry) : Prop := c ∈ w.server

/-- A newer change of the same slot replaces it, by the tag's coalescing. -/
def OutboxWorld.superseded (w : OutboxWorld) (c : ObEntry) : Prop :=
  c.slot.tag.rule.coalescing.supersedes = true ∧ ∃ d ∈ w.changes, d.slot = c.slot ∧ c.index < d.index

/-- A definite answer ended it (logged by the host). -/
def OutboxWorld.definitelyRejected (w : OutboxWorld) (c : ObEntry) : Prop := c ∈ w.rejected

/-- Nothing of the outbox's in flight. -/
def ObQuiet (w : OutboxWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.timers = [] ∧ w.inbox = []

/-- *Synced*'s outbox clause: the outbox is empty, and the server reflects every local change of a tag outside the
background, or a definite answer ended it. -/
def OutboxSynced (w : OutboxWorld) : Prop :=
  w.stored = [] ∧ ∀ c ∈ w.localChanges, w.serverReflects c ∨ w.definitelyRejected c

def OutboxSynced.b (w : OutboxWorld) : Bool :=
  w.stored.isEmpty && w.localChanges.all fun c => w.server.contains c || w.rejected.contains c

/-- `no_lost_change` checked on one world: every local change is in the outbox, reflected, superseded (by a newer
change of a replacing tag) or rejected. -/
def OutboxWorld.noLostChangeB (w : OutboxWorld) : Bool :=
  w.localChanges.all fun c => w.stored.contains c || w.server.contains c || w.rejected.contains c ||
    (c.slot.tag.rule.coalescing.supersedes && w.changes.any fun d => d.slot == c.slot && decide (c.index < d.index))

/-- The stronger form the world keeps (`ob_change_kept`): every change, background or not, is in the outbox, reflected
or rejected; nothing is ever dropped as superseded. -/
def OutboxWorld.keptB (w : OutboxWorld) : Bool :=
  w.changes.all fun c => w.stored.contains c || w.server.contains c || w.rejected.contains c

end Model
