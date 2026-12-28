import Lean
import SyncCore.Refresh.Step
import SyncCore.History.Step
import SyncCore.Outbox.Step
import SyncCore.Counters.Step
import SyncCore.Sched.Step

open Lean SyncCore

deriving instance FromJson, ToJson for Token, RequestError

namespace SyncCore.Refresh
deriving instance FromJson, ToJson for Entry
deriving instance FromJson for Input
deriving instance ToJson for Rule, EntryState, State, Effect
end SyncCore.Refresh

namespace SyncCore.History
deriving instance FromJson, ToJson for Key, Direction, Shape, Entry, Bounds, Source
deriving instance FromJson for Answer, CommitResult, Input
deriving instance ToJson for Stage, Fill, Waiting, State, Plan, Effect
end SyncCore.History

namespace SyncCore.Outbox
deriving instance FromJson, ToJson for Tag, EntryKey, Slot, Entry
deriving instance FromJson for Answer, Input
deriving instance ToJson for KeyKind, Coalescing, Merge, TagRule, Stage, Op, Waiting, State, Plan, Effect
end SyncCore.Outbox

namespace SyncCore.Counters
deriving instance FromJson, ToJson for Kind, Key, Want
deriving instance FromJson for Answer, CommitResult, Input
deriving instance ToJson for Slot, Stage, Request, Op, Waiting, State, Plan, Effect
end SyncCore.Counters

namespace SyncCore.Sched
deriving instance FromJson, ToJson for Class, Stage, Outcome
deriving instance FromJson for Order, Requeue, OnDefinite, CancelRule, Ladder, Policy, Input
deriving instance ToJson for Queued, Running, Waiting, State, Effect
end SyncCore.Sched

private def readArg [FromJson α] (args : Array Json) (index : Nat) : Except String α := do
  let some value := args[index]? | throw s!"Missing argument {index}"
  fromJson? value

private def trace [ToJson S] [ToJson E] (initial : S) (step : S → I → S × Array E)
    (setup actions : List I) (measure : S → Json := fun _ => .null) : Json := Id.run do
  let before := setup.foldl (fun state input => (step state input).1) initial
  let mut state := before
  let mut effects := #[]
  for input in actions do
    let (next, emitted) := step state input
    state := next
    effects := effects ++ emitted
  return Json.mkObj [("before", toJson before), ("state", toJson state), ("effects", toJson effects),
    ("measure", measure state)]

def observe (input : String) : Except String Json := do
  let args ← (← Json.parse input).getArr?
  let arg {α : Type} [FromJson α] (i : Nat) : Except String α := readArg args i
  match (← arg 0 : String) with
  | "refresh" =>
    return trace Refresh.initial (fun s i => let r := s.step i; (r.state, r.effects)) (← arg 1) (← arg 2)
      (fun s => toJson (s.inFlight, s.active))
  | "refreshRules" =>
    return Json.mkObj [("lease", toJson Refresh.leaseMillis),
      ("entries", toJson (Refresh.Entry.all.map fun e => (e, e.rule)))]
  | "history" =>
    return trace (History.initial : History.State Nat)
      (fun s i => let r := s.step i; (r.state, r.effects)) (← arg 1) (← arg 2)
  | "historyStart" =>
    let r := ({ History.initial with wanted := ← arg 1 } : History.State Nat).start
    return toJson r.effects
  | "bounds" => return toJson (History.bounds (← arg 1) (← arg 2))
  | "closed" =>
    let entry : History.Entry ← arg 1
    return toJson (History.closedBy entry (History.bounds entry.direction entry.count) (← arg 2) (← arg 3) (← arg 4) (← arg 5))
  | "confirmPlan" => return toJson (History.confirmPlan (← arg 1) (← arg 2) (← arg 3) (← arg 4))
  | "outbox" =>
    return trace Outbox.initial (fun s (i : Outbox.Input Nat) => let r := s.step i; (r.state, r.effects)) (← arg 1) (← arg 2)
  | "outboxRules" =>
    let tags : List Outbox.Tag ← arg 1
    return toJson (tags.map fun tag => (tag.rule, tag.rule.coalescing.merges))
  | "counters" =>
    return trace Counters.initial
      (fun s (i : Counters.Input Nat) => let r := s.step i; (r.state, r.effects)) (← arg 1) (← arg 2)
  | "counterStart" =>
    let r : Counters.Stepped Nat := ({ Counters.initial with visible := ← arg 1, wanted := ← arg 2 }).start
    return toJson r.effects
  | "sched" =>
    let policy : Sched.Policy ← arg 1
    let keeps : Bool ← arg 2
    let batches : List (Nat × List Nat) ← arg 3
    let spec : Sched.Spec Nat Nat := {
      policy := fun _ _ => policy
      merge := max
      rank := fun _ _ => 0
      keepWants := keeps
      batch := fun k _ _ => ((batches.find? (·.1 == k)).map (·.2)).getD []
    }
    return trace (Sched.initial : Sched.State Nat Nat)
      (fun s i => let r := s.step spec i; (r.state, r.effects)) (← arg 4) (← arg 5)
  | name => throw s!"Unknown step observation: {name}"

def main (args : List String) : IO Unit :=
  for arg in args do
    match observe arg with
    | .ok observation => IO.println observation.compress
    | .error message => throw (IO.userError message)
