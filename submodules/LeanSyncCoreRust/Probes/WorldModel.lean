import Model.Run
import Model.SyncWorld

open Model

private def numbers (ns : List Nat) : String :=
  String.intercalate "," (ns.map toString)

private def world (r : WorldRunSummary) : String :=
  s!"{r.seed} {r.agreedEveryStep} {r.ptsNeverDecreased} {r.synced} {r.quiescentSteps} {r.bound} {r.requests} {numbers r.kindCounts.toList}"

private def priority (r : PriorityRunSummary) : String :=
  s!"{r.seed} {r.agreedEveryStep} {r.soundEveryStep} {r.timerEveryStep} {r.synced} {r.holds} {r.kept}"

private def one (r : SyncRunSummary) : String :=
  let flags := [r.agreedEveryStep, r.soundEveryStep, r.keptEveryStep, r.silentEveryStep,
    r.observedEveryStep, r.inboxEveryStep, r.refinedEveryStep, r.historyAgreedEveryStep, r.synced,
    r.domainsSynced, r.historySynced, r.historyExact, r.agreesIn]
  let vectors := [r.brokenClauses, r.writes, r.brokenHistory, r.brokenGood, r.exactCounts, r.exactInCounts]
  String.intercalate " " ([toString r.seed] ++ flags.map toString ++ vectors.map numbers)

def main (args : List String) : IO Unit := do
  for arg in args do
    let [mode, seedText, stepsText, pageText] := arg.splitOn ":" | throw (IO.userError arg)
    let seed := seedText.toNat!
    let steps := stepsText.toNat!
    let page := pageText.toNat!
    match mode with
    | "account" => IO.println (world (worldRun seed steps Shape.account Limits.small))
    | "channels" => IO.println (world (worldRun seed steps Shape.small Limits.small))
    | "priority" => IO.println (priority (priorityRun seed steps page Shape.small Limits.small))
    | "one" => IO.println (one (syncRun seed steps page Shape.small Limits.small))
    | "oneFresh" => IO.println (one (syncRun seed steps page Shape.small Limits.small .fresh))
    | "oneOvertake" => IO.println (one (syncRun seed steps page Shape.small Limits.small .overtake))
    | "oneHistory" => IO.println (one (syncRun seed steps page Shape.small Limits.small .initial true))
    | _ => throw (IO.userError arg)
