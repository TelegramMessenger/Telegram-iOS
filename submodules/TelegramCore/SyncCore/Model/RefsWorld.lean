import Model.World
import SyncCore.Refs.Step

/-!
The reference follow-ups' world (M7b Task 2), composed beside the M3 world as the read state's is (M6a). Each key (a chat
and a kind, `Refs.Key`) has the store's registered generation (`gen`: every commit that stores a message referencing
something the store lacks registers it under its key, a generation up), the generation the store has settled
(`settled`), the persisted want (`pending`: visible or not), and its targets. A target is a referenced id with the
server's copy (a version, or none once deleted on the server), the store's copy, and whether the app deleted it lately
(the record of recent deletions).

The environment registers references (a commit that stored first), deletes or edits a target on the server, deletes one
in the app (the record), and stores one through the update stream (never one the app deleted). The host feeds the machine
each persisted want it does not hold (`want`), sends its requests, records each answer by its request's token with the
server's copies of the key's targets up to the request's generation, and performs commits guarded as the host does: a
target is written only where the store has no copy and the app did not delete it lately (absent-only writes, the record
of recent deletions), the key settled up to the commit's generation, the persisted want settled once nothing newer is
registered. A definite answer settles the generation without a write (its targets definitely missing).

The machine runs with the app's core: launched and killed with it; the persisted wants survive a kill. Its steps change
only this world; the M3 world's steps change it only at a kill and a launch. So every M3 theorem holds of the combined
world's M3 part as it is, and the follow-ups' are about this part (`Proofs/Refs/`). The extension runs no follow-up
machine: its commits resolve inline and persist a want for what they leave, which is a registration here.
-/

namespace Model

open SyncCore

/-- A persisted want's class: visible (an open chat's, a first-page top message's, a topic retry) or not. -/
inductive RfOp where
  | visible
  | refs
  deriving DecidableEq, Repr, Inhabited

def RfOp.isVisible (op : RfOp) : Bool := op == .visible

def RfOp.want (op : RfOp) (k : Refs.Key) (gen : Nat) : Refs.Want := { key := k, gen, visible := op.isVisible }

def RfOp.input (op : RfOp) (k : Refs.Key) (gen : Nat) : Refs.Input Token := .wanted k gen op.isVisible

/-- A referenced id under a key: registered at `gen`; the server's copy (a version, none: deleted on the server), the
store's, and the record of recent deletions. -/
structure RfTarget where
  id : Nat
  gen : Nat
  server : Option Nat
  stored : Option Nat := none
  deleted : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- A key: its registered and settled generations, its persisted want, its targets (each id once). -/
structure RfChat where
  key : Refs.Key
  settled : Nat
  gen : Nat
  pending : Option RfOp := none
  targets : List RfTarget := []
  deriving DecidableEq, Repr, Inhabited

/-- What an answer carried: the server's copy of each target registered up to the request's generation. -/
abbrev RfSnapshot := List (Nat × Option Nat)

structure RefsWorld where
  chats : List RfChat
  core : Option Refs.State := none
  /-- The machine runs at content `Token`: an answer's content is its request's token, which its commit carries back. -/
  effects : List (Refs.Effect Token) := []
  requests : List (Token × Refs.Key × Refs.Request) := []
  /-- The answers the host received, by request token: the key, the generation and the server's copies, until a commit
  takes them. -/
  answered : List (Token × Refs.Key × Nat × RfSnapshot) := []
  inbox : List (Refs.Input Token) := []
  timers : List Token := []
  deriving DecidableEq, Repr, Inhabited

def RefsWorld.chatOf (w : RefsWorld) (k : Refs.Key) : Option RfChat := w.chats.find? (·.key == k)

def RefsWorld.genOf (w : RefsWorld) (k : Refs.Key) : Nat := ((w.chatOf k).map (·.gen)).getD 0

def RefsWorld.settledOf (w : RefsWorld) (k : Refs.Key) : Nat := ((w.chatOf k).map (·.settled)).getD 0

def RefsWorld.update (w : RefsWorld) (k : Refs.Key) (f : RfChat → RfChat) : RefsWorld :=
  { w with chats := w.chats.map fun c => if c.key == k then f c else c }

def RefsWorld.feed (w : RefsWorld) (input : Refs.Input Token) : RefsWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

/-- The server's copies of a key's targets registered up to `gen`. -/
def RfChat.snapshot (c : RfChat) (gen : Nat) : RfSnapshot :=
  (c.targets.filter (·.gen ≤ gen)).map fun t => (t.id, t.server)

/-- A target written from an answer's copy: only where the store has none and the app did not delete it lately. -/
def RfTarget.fill (t : RfTarget) (copy : Option Nat) : RfTarget :=
  match t.stored, copy with
  | none, some v => if t.deleted then t else { t with stored := some v }
  | _, _ => t

/-- The key settled up to `g`, its persisted want settled once nothing newer is registered. -/
def RfChat.settleTo (c : RfChat) (g : Nat) : RfChat :=
  { c with settled := max c.settled g, pending := if c.gen ≤ max c.settled g then none else c.pending }

/-- The guarded write of an answer: each target up to `g` filled from its copy, then the key settled up to `g`. -/
def RfChat.write (c : RfChat) (g : Nat) (snap : RfSnapshot) : RfChat :=
  RfChat.settleTo { c with targets := c.targets.map fun t =>
      if t.gen ≤ g then t.fill ((snap.find? (·.1 == t.id)).bind (·.2)) else t } g

/-- A commit carrying an answer: it applies with the answer the host recorded under its content, for its key and
generation (the latest record under that token); the record goes. Without one nothing is written: the operation ends and
the persisted want, still unsettled, is fed again (`want`). -/
def RefsWorld.settleAnswer (w : RefsWorld) (t : Token) (k : Refs.Key) (g : Nat) (content : Token) : RefsWorld :=
  let w' := { w with answered := w.answered.filter (·.1 != content) }
  match w.answered.reverse.find? (·.1 == content) with
  | some (_, k', g', snap) =>
    if k' == k && g' == g then
      { w'.update k (fun c => c.write g snap) with inbox := w'.inbox ++ [.committed t .applied] }
    else { w' with inbox := w'.inbox ++ [.committed t .applied] }
  | none => { w' with inbox := w'.inbox ++ [.committed t .applied] }

def RefsWorld.performEffect (w : RefsWorld) : Refs.Effect Token → RefsWorld
  | .send token k request => { w with requests := w.requests ++ [(token, k, request)] }
  | .commit token plan =>
    match plan with
    | .resolved k g content => w.settleAnswer token k g content
    | .rejected k g _ =>
      { w.update k (fun c => c.settleTo g) with inbox := w.inbox ++ [.committed token .applied] }
  | .startTimer token _ => { w with timers := w.timers ++ [token] }
  | .cancel token =>
    { w with requests := w.requests.filter (·.1 != token),
             inbox := w.inbox.filter fun i => match i with
               | .answered t _ => t != token
               | _ => true }

/-- The server answers request `r` with its copies of the key's targets up to the request's generation. -/
def RefsWorld.answerRequest (w : RefsWorld) (r : Token × Refs.Key × Refs.Request) : RefsWorld :=
  let snap := ((w.chatOf r.2.1).map (·.snapshot r.2.2.gen)).getD []
  { w with answered := w.answered ++ [(r.1, r.2.1, r.2.2.gen, snap)], inbox := w.inbox ++ [.answered r.1 (.resolved r.1)] }

def RefsWorld.killed (w : RefsWorld) : RefsWorld :=
  { w with core := none, effects := [], requests := [], answered := [], inbox := [], timers := [] }

def RefsWorld.launched (w : RefsWorld) : RefsWorld := { w with core := some Refs.initial }

/-- A target of key `k` changed by `f`. -/
def RefsWorld.updateTarget (w : RefsWorld) (k : Refs.Key) (id : Nat) (f : RfTarget → RfTarget) : RefsWorld :=
  w.update k fun c => { c with targets := c.targets.map fun t => if t.id == id then f t else t }

def RfChat.hasTarget (c : RfChat) (id : Nat) : Bool := c.targets.any (·.id == id)

def RfChat.targetOf (c : RfChat) (id : Nat) : Option RfTarget := c.targets.find? (·.id == id)

inductive RfChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  /-- A definite refusal of request `i` (the server means it). -/
  | refuse (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  /-- The host feeds a key's persisted want the machine does not hold. -/
  | want (k : Refs.Key)
  /-- The environment: a commit stores a message referencing `id` under `k` (the server has it, or not), on screen or
  not; the server deletes or edits a target; the app deletes one (the record); the update stream stores one. -/
  | register (k : Refs.Key) (id : Nat) (present visible : Bool)
  | serverDelete (k : Refs.Key) (id : Nat)
  | serverEdit (k : Refs.Key) (id : Nat)
  | appDelete (k : Refs.Key) (id : Nat)
  | storeElsewhere (k : Refs.Key) (id : Nat)
  deriving DecidableEq, Repr, Inhabited

def RfChoice.quiescent : RfChoice → Bool
  | .perform _ | .answer _ | .deliver _ | .fire _ | .want _ => true
  | .fail _ | .refuse _ | .register .. | .serverDelete .. | .serverEdit .. | .appDelete .. | .storeElsewhere .. => false

def RefsWorld.next (w : RefsWorld) : RfChoice → Option RefsWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun r => { w with requests := w.requests.eraseIdx i }.answerRequest r
  | .fail i => w.requests[i]?.map fun r =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered r.1 (.failed .transient)] }
  | .refuse i => w.requests[i]?.map fun r =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered r.1 (.failed (.definite 400 "MSG_ID_INVALID"))] }
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input
    else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .want k =>
    match w.core, w.chatOf k with
    | some core, some c =>
      match c.pending with
      | some op => if core.covers (op.want k c.gen) then none else some (w.feed (op.input k c.gen))
      | none => none
    | _, _ => none
  | .register k id present visible =>
    match w.chatOf k with
    | some c =>
      if c.hasTarget id then none
      else some (w.update k fun c =>
        { c with gen := c.gen + 1,
                 targets := c.targets ++ [{ id, gen := c.gen + 1, server := if present then some 0 else none }],
                 pending := some (if visible || c.pending == some .visible then .visible else .refs) })
    | none => none
  | .serverDelete k id =>
    match w.chatOf k with
    | some c => if c.hasTarget id then some (w.updateTarget k id fun t => { t with server := none }) else none
    | none => none
  | .serverEdit k id =>
    match w.chatOf k with
    | some c => if c.hasTarget id then some (w.updateTarget k id fun t => { t with server := t.server.map (· + 1) }) else none
    | none => none
  | .appDelete k id =>
    match w.chatOf k with
    | some c => if c.hasTarget id then some (w.updateTarget k id fun t => { t with stored := none, deleted := true }) else none
    | none => none
  | .storeElsewhere k id =>
    match w.chatOf k with
    | some c =>
      match c.targetOf id with
      | some t => if t.deleted || t.server.isNone then none
        else some (w.updateTarget k id fun t => if t.deleted then t else { t with stored := t.server })
      | none => none
    | none => none

/-- The combined world: the M3 world and the follow-ups'. -/
structure FWorld where
  main : World
  rf : RefsWorld
  deriving Repr, Inhabited

inductive FChoice where
  | main (c : Choice)
  | rf (c : RfChoice)
  deriving DecidableEq, Repr, Inhabited

def FChoice.quiescent : FChoice → Bool
  | .main c => c.quiescent
  | .rf c => c.quiescent

/-- What an M3 step does to the follow-ups: a kill takes their machine with the app's, a launch starts it once the
store has a state, a first launch's commit starts it (M8a). `main` is the M3 world before the step. -/
def RefsWorld.afterMain (w : RefsWorld) (main : World) : Choice → RefsWorld
  | .kill => w.killed
  | .launch => if main.store.state.isSome then w.launched else w
  | .commitFirstLaunch i =>
    if (main.firstLaunchAnswers[i]?).isSome && main.store.state.isNone then w.launched else w
  | _ => w

def FWorld.next (w : FWorld) : FChoice → Option FWorld
  | .main c => (w.main.next c).map fun main => { main, rf := w.rf.afterMain w.main c }
  | .rf c => (w.rf.next c).map fun rf => { w with rf }

inductive FStep : FWorld → FWorld → Prop
  | next (c : FChoice) : w.next c = some w' → FStep w w'

inductive FQuiescentStep : FWorld → FWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → FQuiescentStep w w'
  | rf (c : RfChoice) : c.quiescent = true → w.next (.rf c) = some w' → FQuiescentStep w w'

/-- A key registered beyond what is settled has its want persisted (refs_registered's per-key form). -/
def RfChat.owed (c : RfChat) : Prop := c.settled < c.gen → c.pending.isSome = true

/-- No target the app deleted lately has a stored copy. -/
def RfChat.clean (c : RfChat) : Prop := ∀ t ∈ c.targets, t.deleted = true → t.stored = none

inductive FReachable : FWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (keys : List Refs.Key) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages → keys.Nodup →
      FReachable { main := World.initial shape baseDate limits policy ptsTotalLimit,
                   rf := { chats := keys.map fun k => { key := k, settled := 0, gen := 0 } } }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat)
      (keys : List Refs.Key) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages → keys.Nodup →
      FReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage,
                   rf := { chats := keys.map fun k => { key := k, settled := 0, gen := 0 } } }
  | step : FReachable w → FStep w w' → FReachable w'

def RfQuiet (w : RefsWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.timers = [] ∧ w.inbox = []

/-- Synced: every key settled up to its registered generation, and no want persisted. -/
def RefsSynced (w : RefsWorld) : Prop := ∀ c ∈ w.chats, c.gen ≤ c.settled ∧ c.pending = none

def RefsSynced.b (w : RefsWorld) : Bool := w.chats.all fun c => decide (c.gen ≤ c.settled) && c.pending.isNone

def RfChat.owedB (c : RfChat) : Bool := !(decide (c.settled < c.gen)) || c.pending.isSome

def RfChat.cleanB (c : RfChat) : Bool := c.targets.all fun t => !t.deleted || t.stored.isNone

end Model
