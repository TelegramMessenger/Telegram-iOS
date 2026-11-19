import SyncCore.History.Step
import SyncCore.Core

/-!
The history machine at the host's content type (`H := Handle`), for the bindings (`Bindings/Spec.lean`): a fresh
machine, and one step, which returns the state first so that the generated Swift replaces the machine's object in place.
The host holds it beside the account's, the channels' and the chat list's, on the same queue; its tokens are its own.

A closed range crosses as an `IdRange`: the bindings carry a pair only as a function's result, so the step's effects are
the machine's with each `(lo, hi)` read out (`HostEffect`, `HostPlan`), nothing else changed.
-/

namespace SyncCore.History

/-- A closed range of ids, `lo` to `hi` inclusive (an empty one when `hi < lo`). -/
structure IdRange where
  lo : Nat
  hi : Nat
  deriving DecidableEq, Repr, Inhabited

def IdRange.of (r : Nat × Nat) : IdRange := { lo := r.1, hi := r.2 }

/-- `Plan` as the host reads it. -/
structure HostPlan (H : Type) where
  entry : Entry
  content : Option H
  closed : IdRange
  gone : List Nat

/-- `Effect` as the host reads it. -/
inductive HostEffect (H : Type) where
  | send (token : Token) (entry : Entry) (bounds : Bounds)
  | readCandidates (token : Token) (entry : Entry) (closed : IdRange) (ids : List Nat) (content : Option H)
  | confirm (token : Token) (entry : Entry) (batch : List Nat) (content : Option H)
  | commit (token : Token) (plan : HostPlan H)
  | startTimer (token : Token) (millis : Nat)
  | cancel (token : Token)

instance {H : Type} : Inhabited (HostPlan H) := ⟨{ entry := default, content := none, closed := default, gone := [] }⟩

instance {H : Type} : Inhabited (HostEffect H) := ⟨.cancel default⟩

def Effect.toHost {H : Type} : Effect H → HostEffect H
  | .send token entry bounds => .send token entry bounds
  | .readCandidates token entry closed ids content => .readCandidates token entry (IdRange.of closed) ids content
  | .confirm token entry batch content => .confirm token entry batch content
  | .commit token plan =>
    .commit token { entry := plan.entry, content := plan.content, closed := IdRange.of plan.closed, gone := plan.gone }
  | .startTimer token millis => .startTimer token millis
  | .cancel token => .cancel token

namespace Host

def historyInitial : State Handle := SyncCore.History.initial

def historyStep (s : State Handle) (input : Input Handle) : State Handle × Array (HostEffect Handle) :=
  let stepped := s.step input
  (stepped.state, stepped.effects.map Effect.toHost)

end Host

end SyncCore.History
