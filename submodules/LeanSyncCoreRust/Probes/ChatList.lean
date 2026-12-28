import SyncCore.ChatList.Step

open SyncCore.ChatList

private def number (s : String) : Nat := s.toNat?.getD 0

private def parseHole (value : String) : Hole :=
  match (value.splitOn ",").map number with
  | [folder, date, msg, peer] => ⟨folder, ⟨date, msg, peer⟩⟩
  | [folder, date] => ⟨folder, ⟨date, 0, 1⟩⟩
  | _ => panic! "invalid hole"

private def holeName (h : Hole) : String :=
  s!"{h.folder}@{h.index.timestamp}"

private def parseInput (value : String) : Input Nat :=
  match value.splitOn ":" with
  | ["want", h] => .wanted (parseHole h)
  | ["drop", h] => .unwanted (parseHole h)
  | ["page", t, content] => .answered ⟨number t⟩ (.page (number content))
  | ["unchanged", t] => .answered ⟨number t⟩ .notModified
  | ["stale", t] => .answered ⟨number t⟩ .stale
  | ["flood", t, seconds] => .answered ⟨number t⟩ (.failed (.floodWait (number seconds)))
  | ["offline", t] => .answered ⟨number t⟩ (.failed .transient)
  | ["error", t, code, text] => .answered ⟨number t⟩ (.failed (.definite (number code) text))
  | ["denied", t] => .answered ⟨number t⟩ (.failed (.definite 403 "FORBIDDEN"))
  | ["gone", t] => .committed ⟨number t⟩ .holeGone
  | ["apply", t] => .committed ⟨number t⟩ .applied
  | ["fire", t] => .timerFired ⟨number t⟩
  | _ => panic! "invalid chat list command"

private def effectText : Effect Nat → String
  | .send t h => s!"send{t.n}:{holeName h}"
  | .commit t plan =>
    let content := (plan.content.map toString).getD "none"
    s!"write{t.n}:{holeName plan.hole}:{content}"
  | .startTimer t ms => s!"timer{t.n}:{ms}"
  | .cancel t => s!"cancel{t.n}"

private def fullName (h : Hole) : String :=
  let (date, msg, peer) := h.index.key
  s!"{h.folder}@{date}:{msg}:{peer}"

private def describeState (state : State) : String :=
  let active := match state.running with
    | none => "-"
    | some op =>
      let stage := match op with
        | .request _ _ failures => s!"request{failures}"
        | .commit .. => "commit"
      s!"{stage}#{op.token.n}={fullName op.hole}"
  let next := (state.nextHole.map fullName).getD "-"
  let waiting := state.waiting.map fun w =>
    let timer := (w.timer.map (fun t => toString t.n)).getD "ready"
    s!"{fullName w.hole}={w.failures}:{timer}"
  let queue := String.intercalate "," waiting
  s!"{active}/{next}/{queue}/{state.nextToken}"

private def retryTrace (count : Nat) : String := Id.run do
  let h := parseHole "1,80"
  let mut state := (initial.step (.wanted h : Input Nat)).state
  let mut timers : Array String := #[]
  for _ in [:count] do
    let some running := state.running | return "missing request"
    let fail := state.step (.answered running.token (.failed .transient) : Input Nat)
    let [.startTimer t ms] := fail.effects.toList | return "missing timer"
    timers := timers.push s!"{t.n}:{ms}"
    state := (fail.state.step (.timerFired t : Input Nat)).state
  let tailTimers := timers.toList.drop (count - 3)
  return String.intercalate "," tailTimers ++ "/" ++ describeState state

private def timeline (commands : List String) (inspect : Bool := false) : String := Id.run do
  let mut state := initial
  let mut events : Array String := #[]
  for input in commands do
    let result := state.step (parseInput input)
    state := result.state
    let names := result.effects.toList.map effectText
    events := events.push (if names.isEmpty then "-" else String.intercalate "+" names)
  if inspect then return describeState state
  return String.intercalate "|" events.toList ++ s!"/{state.wanted.length}/{state.waiting.length}"

private def exact (commands : List String) : String := Id.run do
  let mut s := initial
  let mut effects := #[]
  for cmd in commands do
    if cmd == "check" then
      effects := #[]
    else if cmd.startsWith "queue:" then
      s := { s with wanted := (cmd.splitOn ":").tail.map parseHole }
    else
      let result : Stepped Nat := if cmd == "start" then s.start
        else if cmd.startsWith "feed" then
          ((cmd.splitOn ";").tail.map parseInput).foldl (fun (acc : Stepped Nat) e =>
            acc.andThen (fun st => st.step e)) (Stepped.none s)
        else s.step (parseInput cmd)
      s := result.state
      effects := effects ++ result.effects
  let details := effects.toList.map fun e => match e with
    | .send t h => s!"send{t.n}:{fullName h}"
    | .commit t p => s!"write{t.n}:{fullName p.hole}:{(p.content.map toString).getD "none"}"
    | _ => effectText e
  let waiting := String.intercalate "," (s.waiting.map (fun w => fullName w.hole))
  let events := String.intercalate "," details
  return s!"effects={events} wanted={s.wanted.length} idle={s.running.isNone} waiting={waiting}"

private def observe (arg : String) : String :=
  match arg.splitOn " " with
  | "exact" :: commands => exact commands
  | "inspect" :: commands => timeline commands true
  | ["retry", count] => retryTrace (number count)
  | "highest" :: holes =>
    match highest (holes.map parseHole) with
    | none => "none"
    | some h => s!"{holeName h}:{h.index.messageId}:{h.index.peer}"
  | commands => timeline commands

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
