import SyncCore.One.Step
import SyncCore.Sched.Policy

open SyncCore

@[noinline, nospecialize]
private def constructorName [Repr α] (convert : Nat → α) (ordinal : Nat) : String :=
  ((reprStr (convert ordinal)).splitOn ".").getLast?.getD ""

private def observe (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "Account.FollowUp" => return constructorName Account.FollowUp.ofNat n
  | "Account.PlanOrigin" => return constructorName Account.PlanOrigin.ofNat n
  | "Account.PolicyKind" => return constructorName Account.PolicyKind.ofNat n
  | "Channels.PlanOrigin" => return constructorName Channels.PlanOrigin.ofNat n
  | "Channels.PolicyKind" => return constructorName Channels.PolicyKind.ofNat n
  | "ChatList.CommitResult" => return constructorName ChatList.CommitResult.ofNat n
  | "Counters.Kind" => return constructorName Counters.Kind.ofNat n
  | "Counters.Stage" => return constructorName Counters.Stage.ofNat n
  | "History.Source" => return constructorName History.Source.ofNat n
  | "History.CommitResult" => return constructorName History.CommitResult.ofNat n
  | "One.BeforeStart" => return constructorName One.BeforeStart.ofNat n
  | "One.ClockKind" => return constructorName One.ClockKind.ofNat n
  | "One.Domain" => return constructorName One.Domain.ofNat n
  | "Outbox.Coalescing" => return constructorName Outbox.Coalescing.ofNat n
  | "Outbox.KeyKind" => return constructorName Outbox.KeyKind.ofNat n
  | "Outbox.Merge" => return constructorName Outbox.Merge.ofNat n
  | "Outbox.Stage" => return constructorName Outbox.Stage.ofNat n
  | "Outbox.Tag" => return constructorName Outbox.Tag.ofNat n
  | "Priority.Class" => return constructorName Priority.Class.ofNat n
  | "Priority.PolicyKind" => return constructorName Priority.PolicyKind.ofNat n
  | "Priority.Status" => return constructorName Priority.Status.ofNat n
  | "ReadState.CommitResult" => return constructorName ReadState.CommitResult.ofNat n
  | "ReadState.Stage" => return constructorName ReadState.Stage.ofNat n
  | "Refresh.Entry" => return constructorName Refresh.Entry.ofNat n
  | "Refs.CommitResult" => return constructorName Refs.CommitResult.ofNat n
  | "Refs.Kind" => return constructorName Refs.Kind.ofNat n
  | "Refs.Stage" => return constructorName Refs.Stage.ofNat n
  | "Sched.Class" => return constructorName Sched.Class.ofNat n
  | "Sched.Order" => return constructorName Sched.Order.ofNat n
  | "Sched.Requeue" => return constructorName Sched.Requeue.ofNat n
  | "SyncStatus" => return constructorName SyncStatus.ofNat n
  | "TopicList.CommitResult" => return constructorName TopicList.CommitResult.ofNat n
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
