import SyncCore.TopicList.Step

open SyncCore SyncCore.TopicList

private def indexOf (value : String) : Option TopicIndex := do
  match value.splitOn "." with
  | [date, message, thread] => return ⟨← date.toNat?, ← message.toNat?, ← thread.toNat?⟩
  | _ => none

private def holeOf (value : String) : Option Hole := do
  match value.splitOn "@" with
  | [peer] => return ⟨← peer.toNat?, none⟩
  | [peer, index] => return ⟨← peer.toNat?, some (← indexOf index)⟩
  | _ => none

private def idsOf (value : String) : Option (List Nat) :=
  if value == "-" then some [] else (value.splitOn ".").mapM String.toNat?

private def errorOf (value : String) : Option RequestError := do
  match value.splitOn "." with
  | ["transient"] => return .transient
  | ["flood", seconds] => return .floodWait (← seconds.toNat?)
  | ["definite", code, text] => return .definite (← code.toNat?) text
  | _ => none

private def answerOf (value : String) : Option (Answer Nat) := do
  match value.splitOn "/" with
  | ["page", content, ids] => return .page (← content.toNat?) (← idsOf ids)
  | ["stale"] => return .stale
  | ["failed", error] => return .failed (← errorOf error)
  | _ => none

private def planOf (value : String) : Option (Plan Nat) := do
  match value.splitOn "/" with
  | [hole, content, ids] => return ⟨← holeOf hole, ← content.toNat?, ← idsOf ids⟩
  | _ => none

private def tokenOf (value : String) : Option Token := do
  return ⟨← value.toNat?⟩

private def inputOf (value : String) : Option (Input Nat) := do
  match value.splitOn "/" with
  | ["want", hole] => return .wanted (← holeOf hole)
  | ["drop", hole] => return .unwanted (← holeOf hole)
  | ["page", token, content, ids] => return .answered (← tokenOf token) (.page (← content.toNat?) (← idsOf ids))
  | ["answer", token, status] => return .answered (← tokenOf token) (← answerOf status)
  | ["fail", token, error] => return .answered (← tokenOf token) (.failed (← errorOf error))
  | ["gone", token, hole, ids] => return .confirmed (← tokenOf token) (← holeOf hole) (← idsOf ids)
  | ["retry", token, error] => return .confirmFailed (← tokenOf token) (← errorOf error)
  | ["applied", token] => return .committed (← tokenOf token) .applied
  | ["moved", token] => return .committed (← tokenOf token) .boundaryMoved
  | ["fire", token] => return .timerFired (← tokenOf token)
  | _ => none

private def effectOf (value : String) : Option (Effect Nat) := do
  match value.splitOn "/" with
  | ["send", token, hole] => return .send (← tokenOf token) (← holeOf hole)
  | ["confirm", token, hole, ids] => return .confirm (← tokenOf token) (← holeOf hole) (← idsOf ids)
  | ["commit", token, hole, content, ids] =>
    return .commit (← tokenOf token) ⟨← holeOf hole, ← content.toNat?, ← idsOf ids⟩
  | ["timer", token, millis] => return .startTimer (← tokenOf token) (← millis.toNat?)
  | ["cancel", token] => return .cancel (← tokenOf token)
  | _ => none

private def holeText (hole : Hole) : String :=
  match hole.index with
  | none => toString hole.peer
  | some index => s!"{hole.peer}@{index.timestamp}.{index.messageId}.{index.thread}"

private def idsText (ids : List Nat) : String :=
  if ids.isEmpty then "-" else String.intercalate "." (ids.map toString)

private def effectText : Effect Nat → String
  | .send token hole => s!"send/{token.n}/{holeText hole}"
  | .confirm token hole ids => s!"confirm/{token.n}/{holeText hole}/{idsText ids}"
  | .commit token plan => s!"commit/{token.n}/{holeText plan.hole}/{plan.content}/{idsText plan.removed}"
  | .startTimer token millis => s!"timer/{token.n}/{millis}"
  | .cancel token => s!"cancel/{token.n}"

private def run (inputs : List (Input Nat)) : Stepped Nat :=
  inputs.foldl (fun result input => result.andThen (·.step input)) (Stepped.none initial)

@[noinline, nospecialize]
private def equalOf [DecidableEq A] (parse : String → Option A) (a b : String) : Option String := do
  return toString (decide ((← parse a) = (← parse b)))

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["above", a, b] => return toString ((← indexOf a).above (← indexOf b))
  | ["index", a, b] => equalOf indexOf a b
  | ["hole", a, b] => equalOf holeOf a b
  | ["answer", a, b] => equalOf answerOf a b
  | ["plan", a, b] => equalOf planOf a b
  | ["input", a, b] => equalOf inputOf a b
  | ["effect", a, b] => equalOf effectOf a b
  | ["flow", script] =>
    let result := run (← (script.splitOn ",").mapM inputOf)
    let state := result.state
    return s!"{String.intercalate ";" (result.effects.toList.map effectText)}|{state.nextToken}/{state.wanted.length}/{state.running.length}/{state.waiting.length}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
