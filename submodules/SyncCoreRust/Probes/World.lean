import Model.Run
import Model.SyncWorld

open Model

namespace WorldProbe

def observeWorld (mode : String) (run : WorldRunSummary) : String :=
  let transitions := run.kindCounts.foldl (· + ·) 0
  let channelActivity := (List.range 13).any fun n => run.kindCounts.getD (26 + n) 0 > 0
  s!"{mode} seed={run.seed} transitions={transitions} agreement={run.agreedEveryStep} monotone={run.ptsNeverDecreased} synced={run.synced} bounded={decide (run.quiescentSteps ≤ run.bound)} requests={decide (run.requests > 0)} channelActivity={channelActivity}"

def observePriority (run : PriorityRunSummary) : String :=
  s!"priority seed={run.seed} agreement={run.agreedEveryStep} sound={run.soundEveryStep} timers={run.timerEveryStep} synced={run.synced} held={decide (run.holds > 0)} kept={decide (run.kept > 0)}"

def observeOne (mode : String) (run : SyncRunSummary) (history : Bool) : String :=
  let flags := [run.agreedEveryStep, run.soundEveryStep, run.keptEveryStep, run.silentEveryStep,
    run.observedEveryStep, run.inboxEveryStep, run.refinedEveryStep, run.historyAgreedEveryStep]
  let invariants := String.intercalate "," (flags.map toString)
  let brokenClauses := (run.brokenClauses.filter (· != 0)).length
  let summary := s!"{mode} seed={run.seed} invariants={invariants} synced={run.synced} broken={brokenClauses} ordinaryWrite={(run.writes.take 5).any (· > 0)} freshWrite={decide (run.writes.getD 6 0 > 0)} pastResetWrite={decide (run.writes.getD 5 0 > 0)}"
  if history then
    let broken := (run.brokenHistory ++ run.brokenGood).filter (· != 0) |>.length
    summary ++ s!" domains={run.domainsSynced} history={run.historySynced} brokenHistory={broken}"
  else
    summary

def observe (argument : String) : String :=
  match argument.splitOn ":" with
  | [mode, seedText, stepsText, pageText] =>
    match seedText.toNat?, stepsText.toNat?, pageText.toNat? with
    | some seed, some steps, some page =>
      match mode with
      | "account" => observeWorld mode (worldRun seed steps Shape.account Limits.small)
      | "channels" => observeWorld mode (worldRun seed steps Shape.small Limits.small)
      | "priority" => observePriority (priorityRun seed steps page Shape.small Limits.small)
      | "one" => observeOne mode (syncRun seed steps page Shape.small Limits.small) false
      | "oneFresh" => observeOne mode (syncRun seed steps page Shape.small Limits.small .fresh) false
      | "oneOvertake" => observeOne mode (syncRun seed steps page Shape.small Limits.small .overtake) false
      | "oneHistory" => observeOne mode (syncRun seed steps page Shape.small Limits.small .initial true) true
      | _ => "invalid mode"
    | _, _, _ => "invalid input"
  | _ => "invalid input"

end WorldProbe

def main (args : List String) : IO Unit := do
  for argument in args do
    IO.println (WorldProbe.observe argument)
