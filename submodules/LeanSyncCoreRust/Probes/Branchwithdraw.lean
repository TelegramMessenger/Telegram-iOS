import SyncCore.One.Hold
import SyncCore.One.Launch
import SyncCore.One.Step
import SyncCore.One.Host

open SyncCore SyncCore.One

private def effect : One.Effect Handle → String
  | .machine (.priority (.hold .background)) => "hold"
  | .machine (.priority (.startTimer t n)) => s!"timer{t.n}={n}"
  | .machine (.priority (.release .background capped)) => s!"release{capped}"
  | .machine (.priority (.status .idle)) => "idle"
  | .reoffer (.history .preload e) => s!"offer{e.key.peer}"
  | .released capped => s!"done{capped}"
  | _ => "unexpected"

private def observe (s : State Handle) (result : String) : String :=
  let probe := Host.oneProbe s
  let phase := match probe.phase with
    | .idle => "idle"
    | .catchingUp => "catch"
    | .chatListCurrent => "current"
  let token := (s.sync.priority.timer.map (fun t => toString t.n)).getD "-"
  let kept := String.intercalate "," (s.glue.kept.history.map fun (_, e) => toString e.key.peer)
  s!"{result}/{phase}/{probe.held}/{token}/{s.sync.priority.nextToken}/{probe.pendingEmpty}/{kept}"

private def applyStep (s : State Handle) (action : String) : Option (State Handle × String) := do
  let step (x : Stepped Handle) := (x.state, String.intercalate "," (x.effects.toList.map effect))
  match action with
  | "begin" => return step (s.stepNow (.priority .chainStarted))
  | "idle" => return step (s.stepPriority .idle)
  | "cap" => return step (s.stepPriority (.timerFired ⟨0⟩))
  | "stale" => return step (s.stepPriority (.timerFired ⟨1⟩))
  | _ =>
    let peer ← (action.drop 1).toString.toNat?
    let e : History.Entry := ⟨⟨peer, none, 0⟩, .around 5, 60, {}⟩
    let x : History.Input Handle ← match (action.take 1).toString with
      | "w" => some (.wanted .preload e)
      | "u" => some (.unwanted .preload e)
      | "v" => some (.unwanted .view e)
      | _ => none
    match s.holdPost (.history x) with
    | .consumed n => return (n, "kept")
    | .pass n => return (n, "pass")

def main (args : List String) : IO Unit := do
  for arg in args do
    let policy :: millis :: actions := arg.splitOn " " | throw (IO.userError arg)
    let kind := if policy == "main" then Account.PolicyKind.mainApp else .notificationExtension
    let mut s := Host.oneInitial { kind, gapWaitMillis := 10, channelLimit := 2, capMillis := millis.toNat! }
    let mut frames := #[]
    for action in actions do
      let some (after, label) := applyStep s action | throw (IO.userError action)
      s := after
      frames := frames.push (observe s label)
    IO.println (String.intercalate "|" frames.toList)
