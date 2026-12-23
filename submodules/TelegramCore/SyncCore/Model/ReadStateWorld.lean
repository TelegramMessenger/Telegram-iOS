import Model.World
import SyncCore.ReadState.Step

/-!
The read state's world (M6 plan decision 2), composed beside the M3 world as the topic lists' is (M5c). Each slot (a
chat or a thread, `ReadState.Key`) has the server's read mark and newest message id, and the store's local mark and
stored operation (Postbox's read-state synchronization table: a push or a validation; R-6 makes threads persisted
slots too). The environment reads locally (the local mark goes up, a push is stored), reads elsewhere (the server's
mark goes up; delivered to the app as a read update that raises the local mark when ahead, or lost), receives
messages (the top goes up) and asks a validation. The host feeds the machine each stored operation it does not hold
(`want`), sends its requests, records each answer by its request's token (a commit's content names it, as the topic
lists' page), and performs commits guarded by the store's local mark: a push the server took, or a validation's read
state, applies only when the local mark is at or below the plan's mark, and then settles the stored operation (the host
turns a push queued to sync after it into a validation, as the old path does: a stored validation the model's world can
always add). The
server's `readHistory` sets its mark to the higher of its own and the pushed one; a validation reads it.

The machine runs with the app's core: launched and killed with it. Its steps change only this world; the M3 world's
steps change it only at a kill, a launch and the account reset's commit, which writes every slot's server read state
keeping a local mark ahead of the server's and storing its push (R-2, R-3: `resetIncomingReadStatesKeepingLocalMarks`).
So every M3 theorem holds of the combined world's M3 part as it is, and the read state's are about this part
(`Proofs/ReadState/`).
-/

namespace Model

open SyncCore

/-- A stored read-state operation (the synchronization table's): push the local mark, or validate against the
server. -/
inductive RsOp where
  | push
  | validate
  deriving DecidableEq, Repr, Inhabited

/-- What the host feeds the machine for a stored operation: the slot's want at its local mark. -/
def RsOp.want (op : RsOp) (k : ReadState.Key) (mark : Nat) : ReadState.Want :=
  { key := k, mark, push := op == .push }

def RsOp.input (op : RsOp) (k : ReadState.Key) (mark : Nat) : ReadState.Input Token :=
  match op with
  | .push => .changed k mark
  | .validate => .validate k mark

/-- A slot: the server's read mark and newest message id, the store's local mark and stored operation. -/
structure RsChat where
  key : ReadState.Key
  server : Nat
  top : Nat
  localMark : Nat
  pending : Option RsOp := none
  deriving DecidableEq, Repr, Inhabited

structure ReadStateWorld where
  /-- The slots, each key once. -/
  chats : List RsChat
  core : Option ReadState.State := none
  /-- The machine runs at content `Token`: an answer's content is its request's token, which its commit carries back. -/
  effects : List (ReadState.Effect Token) := []
  requests : List (Token × ReadState.Key × ReadState.Request) := []
  /-- The answers the host received, by request token: the slot and the mark the server has (a push's, or the one a
  validation read), until a commit takes them. -/
  answered : List (Token × ReadState.Key × Nat) := []
  inbox : List (ReadState.Input Token) := []
  timers : List Token := []
  deriving DecidableEq, Repr, Inhabited

def ReadStateWorld.chatOf (w : ReadStateWorld) (k : ReadState.Key) : Option RsChat := w.chats.find? (·.key == k)

def ReadStateWorld.localOf (w : ReadStateWorld) (k : ReadState.Key) : Nat := ((w.chatOf k).map (·.localMark)).getD 0

def ReadStateWorld.serverOf (w : ReadStateWorld) (k : ReadState.Key) : Nat := ((w.chatOf k).map (·.server)).getD 0

/-- The slot `k` changed by `f`. -/
def ReadStateWorld.update (w : ReadStateWorld) (k : ReadState.Key) (f : RsChat → RsChat) : ReadStateWorld :=
  { w with chats := w.chats.map fun c => if c.key == k then f c else c }

/-- The core takes `input`; its effects join the ones not yet performed. -/
def ReadStateWorld.feed (w : ReadStateWorld) (input : ReadState.Input Token) : ReadStateWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

/-- The guarded write: with the store's local mark at or below `mark`, the stored operation is settled (and, for a
validation's read state, the local mark raised to `mark`); otherwise nothing is written. -/
def ReadStateWorld.settle (w : ReadStateWorld) (t : Token) (k : ReadState.Key) (mark : Nat) (write : Bool) :
    ReadStateWorld :=
  if w.localOf k ≤ mark then
    { w.update k (fun c => { c with localMark := if write then max c.localMark mark else c.localMark,
                                    pending := none }) with
      inbox := w.inbox ++ [.committed t .applied] }
  else { w with inbox := w.inbox ++ [.committed t .superseded] }

/-- A commit carrying an answer: it applies only with the answer the host recorded under its content, for its slot and
mark (the latest record under that token), then through `settle`; the record goes. -/
def ReadStateWorld.settleAnswer (w : ReadStateWorld) (t : Token) (k : ReadState.Key) (mark : Nat) (content : Token)
    (write : Bool) : ReadStateWorld :=
  let w' := { w with answered := w.answered.filter (·.1 != content) }
  if w.answered.reverse.find? (·.1 == content) = some (content, k, mark) then w'.settle t k mark write
  else { w' with inbox := w'.inbox ++ [.committed t .superseded] }

/-- The host performs an effect: a request goes out, a commit runs guarded, a timer starts, a cancelled request is
forgotten. -/
def ReadStateWorld.performEffect (w : ReadStateWorld) : ReadState.Effect Token → ReadStateWorld
  | .send token k request => { w with requests := w.requests ++ [(token, k, request)] }
  | .commit token plan =>
    match plan with
    | .pushed k mark content => w.settleAnswer token k mark content false
    | .validated k mark content => w.settleAnswer token k mark content true
    | .rejected k mark _ => w.settle token k mark false
  | .startTimer token _ => { w with timers := w.timers ++ [token] }
  | .cancel token =>
    { w with requests := w.requests.filter (·.1 != token),
             inbox := w.inbox.filter fun i => match i with
               | .answered t _ => t != token
               | _ => true }

/-- The server answers request `r`: a push raises its mark to the pushed one (`readHistory`), a validation reads it. -/
def ReadStateWorld.answerRequest (w : ReadStateWorld) (r : Token × ReadState.Key × ReadState.Request) :
    ReadStateWorld :=
  match r.2.2 with
  | .push mark =>
    { w.update r.2.1 (fun c => { c with server := max c.server mark }) with
      answered := w.answered ++ [(r.1, r.2.1, mark)], inbox := w.inbox ++ [.answered r.1 (.pushed r.1)] }
  | .validate =>
    { w with answered := w.answered ++ [(r.1, r.2.1, w.serverOf r.2.1)],
             inbox := w.inbox ++ [.answered r.1 (.state (w.serverOf r.2.1) r.1)] }

def ReadStateWorld.killed (w : ReadStateWorld) : ReadStateWorld :=
  { w with core := none, effects := [], requests := [], answered := [], inbox := [], timers := [] }

def ReadStateWorld.launched (w : ReadStateWorld) : ReadStateWorld := { w with core := some ReadState.initial }

/-- The account reset's write (`resetIncomingReadStatesKeepingLocalMarks`): every slot takes the server's read state,
except a local mark ahead of the server's, which is kept with a push stored (R-2, R-3); the reset clears the other
stored operations. -/
def ReadStateWorld.resetMarks (w : ReadStateWorld) : ReadStateWorld :=
  { w with chats := w.chats.map fun c =>
      if c.server < c.localMark then { c with pending := some .push } else { c with localMark := c.server, pending := none } }

inductive RsChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  /-- The host feeds a slot's stored operation the machine does not hold. -/
  | want (k : ReadState.Key)
  /-- The environment: a local read up to `mark`; a read elsewhere up to `mark`, its update delivered or lost; a new
  message; something asks the slot to be validated. -/
  | readLocal (k : ReadState.Key) (mark : Nat)
  | readElsewhere (k : ReadState.Key) (mark : Nat) (delivered : Bool)
  | arrive (k : ReadState.Key)
  | askValidate (k : ReadState.Key)
  deriving DecidableEq, Repr, Inhabited

def RsChoice.quiescent : RsChoice → Bool
  | .perform _ | .answer _ | .deliver _ | .fire _ | .want _ => true
  | .fail _ | .readLocal .. | .readElsewhere .. | .arrive _ | .askValidate _ => false

def ReadStateWorld.next (w : ReadStateWorld) : RsChoice → Option ReadStateWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun r => { w with requests := w.requests.eraseIdx i }.answerRequest r
  | .fail i => w.requests[i]?.map fun r =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered r.1 (.failed .transient)] }
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input
    else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .want k =>
    match w.core, w.chatOf k with
    | some core, some c =>
      match c.pending with
      | some op => if core.covers (op.want k c.localMark) then none else some (w.feed (op.input k c.localMark))
      | none => none
    | _, _ => none
  | .readLocal k mark =>
    match w.chatOf k with
    | some c =>
      if c.localMark < mark && mark ≤ c.top then
        some (w.update k fun c => { c with localMark := max c.localMark mark, pending := some .push })
      else none
    | none => none
  | .readElsewhere k mark delivered =>
    match w.chatOf k with
    | some c =>
      if c.server < mark && mark ≤ c.top then
        some (w.update k fun c => { c with server := max c.server mark,
                                           localMark := if delivered then max c.localMark mark else c.localMark })
      else none
    | none => none
  | .arrive k => (w.chatOf k).map fun _ => w.update k fun c => { c with top := c.top + 1 }
  | .askValidate k =>
    (w.chatOf k).map fun _ =>
      w.update k fun c => { c with pending := some (if c.pending == some .push then .push else .validate) }

/-- The combined world: the M3 world and the read state's. -/
structure RWorld where
  main : World
  rs : ReadStateWorld
  deriving Repr, Inhabited

inductive RChoice where
  | main (c : Choice)
  | rs (c : RsChoice)
  deriving DecidableEq, Repr, Inhabited

def RChoice.quiescent : RChoice → Bool
  | .main c => c.quiescent
  | .rs c => c.quiescent

/-- What an M3 step does to the read state: a kill and a launch take its machine with the app's; the account reset's
commit writes every slot's server read state, keeping a local mark ahead and its push. -/
def ReadStateWorld.afterMain (w : ReadStateWorld) (main : World) : Choice → ReadStateWorld
  | .kill => w.killed
  | .launch => if main.store.state.isSome then w.launched else w
  | .commitAccountReset i =>
    if (main.accountResetAnswers[i]?).isSome && main.store.state.isSome then w.resetMarks else w
  | .commitFirstLaunch i =>
    if (main.firstLaunchAnswers[i]?).isSome && main.store.state.isNone then w.resetMarks.launched else w
  | _ => w

def RWorld.next (w : RWorld) : RChoice → Option RWorld
  | .main c => (w.main.next c).map fun main => { main, rs := w.rs.afterMain w.main c }
  | .rs c => (w.rs.next c).map fun rs => { w with rs }

inductive RStep : RWorld → RWorld → Prop
  | next (c : RChoice) : w.next c = some w' → RStep w w'

/-- A quiescent move of the combined world: an M3 quiescent step, or a read-state one. -/
inductive RQuiescentStep : RWorld → RWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → RQuiescentStep w w'
  | rs (c : RsChoice) : c.quiescent = true → w.next (.rs c) = some w' → RQuiescentStep w w'

/-- A slot's local mark ahead of the server's has its push stored. -/
def RsChat.owed (c : RsChat) : Prop := c.server < c.localMark → c.pending = some .push

inductive RReachable : RWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (chats : List RsChat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      (chats.map (·.key)).Nodup → (∀ c ∈ chats, c.owed) →
      RReachable { main := World.initial shape baseDate limits policy ptsTotalLimit, rs := { chats } }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat)
      (chats : List RsChat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      (chats.map (·.key)).Nodup → (∀ c ∈ chats, c.owed) →
      RReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage, rs := { chats } }
  | step : RReachable w → RStep w w' → RReachable w'

/-- Nothing of the read state's in flight. -/
def RsQuiet (w : ReadStateWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.timers = [] ∧ w.inbox = []

/-- Synced: every slot's server mark at or past its local mark, and no operation stored. -/
def ReadStateSynced (w : ReadStateWorld) : Prop := ∀ c ∈ w.chats, c.localMark ≤ c.server ∧ c.pending = none

def ReadStateSynced.b (w : ReadStateWorld) : Bool := w.chats.all fun c => decide (c.localMark ≤ c.server) && c.pending.isNone

def RsChat.owedB (c : RsChat) : Bool := !(decide (c.server < c.localMark)) || c.pending == some .push

end Model
