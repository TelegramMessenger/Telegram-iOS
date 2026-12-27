import SyncCore.ChatList.Step

open SyncCore SyncCore.ChatList

private def indexOf (value : String) : Option HoleIndex := do
  match value.splitOn "/" with
  | [timestamp, messageId, peer] => return ⟨← timestamp.toNat?, ← messageId.toNat?, ← peer.toNat?⟩
  | _ => none

private def holeOf (value : String) : Option Hole := do
  match value.splitOn "/" with
  | [folder, timestamp, messageId, peer] =>
    return ⟨← folder.toNat?, ⟨← timestamp.toNat?, ← messageId.toNat?, ← peer.toNat?⟩⟩
  | _ => none

private def tokenOf (value : String) : Option Token := do
  return ⟨← value.toNat?⟩

private def answerOf (value : String) : Option (Answer Nat) := do
  match value.splitOn "/" with
  | ["page", content] => return .page (← content.toNat?)
  | ["same"] => return .notModified
  | ["stale"] => return .stale
  | ["offline"] => return .failed .transient
  | ["flood", seconds] => return .failed (.floodWait (← seconds.toNat?))
  | ["reject", code, description] => return .failed (.definite (← code.toNat?) description)
  | _ => none

private def planOf (value : String) : Option (Plan Nat) := do
  match value.splitOn "@" with
  | [hole, "-"] => return ⟨← holeOf hole, none⟩
  | [hole, content] => return ⟨← holeOf hole, some (← content.toNat?)⟩
  | _ => none

private def inputOf (value : String) : Option (Input Nat) := do
  match value.splitOn "@" with
  | ["want", hole] => return .wanted (← holeOf hole)
  | ["drop", hole] => return .unwanted (← holeOf hole)
  | ["answer", token, answer] => return .answered (← tokenOf token) (← answerOf answer)
  | ["applied", token] => return .committed (← tokenOf token) .applied
  | ["gone", token] => return .committed (← tokenOf token) .holeGone
  | ["fire", token] => return .timerFired (← tokenOf token)
  | _ => none

private def effectOf (value : String) : Option (Effect Nat) := do
  match value.splitOn "@" with
  | ["send", token, hole] => return .send (← tokenOf token) (← holeOf hole)
  | ["write", token, hole, content] => return .commit (← tokenOf token) (← planOf (hole ++ "@" ++ content))
  | ["timer", token, millis] => return .startTimer (← tokenOf token) (← millis.toNat?)
  | ["cancel", token] => return .cancel (← tokenOf token)
  | _ => none

private def holeText (hole : Hole) : String :=
  let (timestamp, messageId, peer) := hole.index.key
  s!"{hole.folder}/{timestamp}/{messageId}/{peer}"

private def effectText : Effect Nat → String
  | .send token hole => s!"send@{token.n}@{holeText hole}"
  | .commit token plan => s!"write@{token.n}@{holeText plan.hole}@{(plan.content.map toString).getD "-"}"
  | .startTimer token millis => s!"timer@{token.n}@{millis}"
  | .cancel token => s!"cancel@{token.n}"

private def flow (inputs : List (Input Nat)) : String := Id.run do
  let mut state := initial
  let mut trace := #[]
  for input in inputs do
    let stepped := state.step input
    let text := String.intercalate "+" (stepped.effects.toList.map effectText)
    trace := trace.push (if text.isEmpty then "-" else text)
    state := stepped.state
  let wanted := String.intercalate "," (state.wanted.map holeText)
  return s!"{String.intercalate ";" trace.toList}|{wanted}|{state.nextToken}"

private def observe (command : String) : Option String := do
  match command.splitOn ":" with
  | ["index", a, b] =>
    let i ← indexOf a
    let j ← indexOf b
    let (timestamp, messageId, peer) := i.key
    return s!"({timestamp}, {messageId}, {peer})/{i.above j}/{j.above i}/{decide (i = j)}"
  | ["hole", a, b] => return toString (decide ((← holeOf a) = (← holeOf b)))
  | ["plan", a, b] => return toString (decide ((← planOf a) = (← planOf b)))
  | ["answer", a, b] => return toString (decide ((← answerOf a) = (← answerOf b)))
  | ["input", a, b] => return toString (decide ((← inputOf a) = (← inputOf b)))
  | ["effect", a, b] => return toString (decide ((← effectOf a) = (← effectOf b)))
  | ["flow", events] => return flow (← (events.splitOn ",").mapM inputOf)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
