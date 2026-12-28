import Model.SyncWorld

open Model SyncCore

private def effect : Account.Effect Unit → String
  | .readPollInputs t => s!"read{t.n}"
  | .send t (.getDifference state _) => s!"diff{t.n}@{state.pts}"
  | .send t (.firstPage a b) => s!"page{t.n}@{a}/{b}"
  | .startTimer t ms => s!"timer{t.n}@{ms}"
  | .firstLaunchCommit t batch state => s!"install{t.n}@{batch.n}/{state.pts}"
  | .commit t _ => s!"commit{t.n}"
  | .status s => s!"status{s.ctorIdx}"
  | e => (reprStr e).replace "\n" " "

private def frame (w : World) : String :=
  let effects := String.intercalate "," (w.effects.map effect)
  let requests := String.intercalate "," (w.requests.map fun r => toString r.1.n)
  let timers := String.intercalate "," (w.timers.map fun t => toString t.n)
  let store := (w.store.state.map fun s => toString s.pts).getD "-"
  s!"{store}/{w.server.pts}/{w.chan.core.isSome}:{effects}:{requests}:{timers}:{w.inbox.length}:{w.firstLaunches.length}:{w.batchPages.length}:{w.firstLaunchAnswers.length}"

private def action (command : String) : Option Choice :=
  match command.splitOn "/" with
  | ["receive", user] => some (.mutate (.receive (.user user.toNat!) none))
  | ["delete", user, id] => some (.mutate (.delete (.user user.toNat!) #[id.toNat!]))
  | ["launch"] => some .launch
  | ["kill"] => some .kill
  | ["perform", index] => some (.perform index.toNat!)
  | ["deliver", index] => some (.deliver index.toNat!)
  | ["answer", index] => some (.answer index.toNat!)
  | ["fail", index] => some (.fail index.toNat!)
  | ["fire", index] => some (.fire index.toNat!)
  | ["pages", index] => some (.answerFirstPages index.toNat!)
  | ["install", index] => some (.commitFirstLaunch index.toNat!)
  | ["push", index] => some (.deliverPush index.toNat!)
  | ["drop", index] => some (.dropPush index.toNat!)
  | _ => none

private def priorityTrace (commands : List String) : IO String := do
  let mut w : PWorld := { main := World.initial Shape.small 1700000000 Limits.small {} }
  let mut rows := #[]
  for command in commands do
    let some c := (match command.splitOn "/" with
      | ["cap", index] => some (PChoice.fireCap index.toNat!)
      | _ => (action command).map PChoice.main) | throw (IO.userError command)
    let next := w.next c
    w := next.getD w
    let timers := String.intercalate "," (w.timers.map fun t => toString t.n)
    rows := rows.push s!"{next.isSome}:{frame w.main}:{w.prio.held}:{timers}"
  return String.intercalate ";" rows.toList

private def oneTrace (fresh : Bool) (commands : List String) : IO String := do
  let main := if fresh then World.fresh Shape.small 1700000000 Limits.small {} none 50
              else World.initial Shape.small 1700000000 Limits.small {}
  let mut w : SyncWorld := { main, rstore := RStore.ofStore main.store }
  let mut rows := #[]
  for command in commands do
    let some c := (match command.splitOn "/" with
      | ["tick", wall, up, connected] => some (SChoice.tick ⟨wall.toNat!, up.toNat!, connected.toNat!⟩)
      | ["run"] => some SChoice.run
      | _ => (action command).map SChoice.main) | throw (IO.userError command)
    let next := w.next c
    w := next.getD w
    let timers := String.intercalate "," (w.glue.timers.map fun t => toString t.token.n)
    rows := rows.push s!"{next.isSome}:{frame w.main}:{w.prio.held}:{w.glue.started}:{w.glue.launchHold}:{w.view.next.isSome}:{timers}"
  return String.intercalate ";" rows.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let mode :: commands := arg.splitOn ";" | throw (IO.userError arg)
    if mode == "priority" then
      IO.println (← priorityTrace commands)
      continue
    if mode == "one" || mode == "oneFresh" then
      IO.println (← oneTrace (mode == "oneFresh") commands)
      continue
    let mut w ← match mode with
      | "fresh" => pure (World.fresh Shape.small 1000 Limits.standard {} none 1)
      | "existing" => pure (World.initial Shape.oneChat 1000 Limits.standard {})
      | _ => throw (IO.userError mode)
    let mut rows := #[]
    for command in commands do
      let some c := action command | throw (IO.userError command)
      let next := w.next c
      w := next.getD w
      rows := rows.push (s!"{next.isSome}:{frame w}")
    IO.println (String.intercalate ";" rows.toList)
