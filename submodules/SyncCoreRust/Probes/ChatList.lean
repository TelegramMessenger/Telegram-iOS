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
  | ["offline", t] => .answered ⟨number t⟩ (.failed .transient)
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

private def timeline (commands : List String) : String := Id.run do
  let mut state := initial
  let mut events : Array String := #[]
  for input in commands do
    let result := state.step (parseInput input)
    state := result.state
    let names := result.effects.toList.map effectText
    events := events.push (if names.isEmpty then "-" else String.intercalate "+" names)
  return String.intercalate "|" events.toList ++ s!"/{state.wanted.length}/{state.waiting.length}"

private def observe (arg : String) : String :=
  match arg.splitOn " " with
  | "highest" :: holes =>
    match highest (holes.map parseHole) with
    | none => "none"
    | some h => s!"{holeName h}:{h.index.messageId}:{h.index.peer}"
  | commands => timeline commands

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
