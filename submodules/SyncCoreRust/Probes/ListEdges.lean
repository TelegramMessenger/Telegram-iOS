import SyncCore.ChatList.Step

open SyncCore SyncCore.ChatList

private def holeOf (value : String) : Option Hole := do
  let [folder, date, message, peer] := value.splitOn "/" | none
  return ⟨← folder.toNat?, ⟨← date.toNat?, ← message.toNat?, ← peer.toNat?⟩⟩

private def tokenOf (value : String) : Option Token := do
  return ⟨← value.toNat?⟩

private def optOf (parse : String → Option α) (value : String) : Option (Option α) :=
  if value == "-" then some none else (parse value).map some

private def answerOf (value : String) : Option (Answer Nat) := do
  match value.splitOn "/" with
  | ["page", content] => return .page (← content.toNat?)
  | ["unchanged"] => return .notModified
  | ["stale"] => return .stale
  | ["offline"] => return .failed .transient
  | ["flood", seconds] => return .failed (.floodWait (← seconds.toNat?))
  | ["denied", code, reason] => return .failed (.definite (← code.toNat?) reason)
  | _ => none

private def planOf (value : String) : Option (Plan Nat) := do
  let [hole, content] := value.splitOn "@" | none
  return ⟨← holeOf hole, ← optOf String.toNat? content⟩

private def resultOf : String → Option CommitResult
  | "applied" => some .applied
  | "holeGone" => some .holeGone
  | _ => none

private def runningOf (value : String) : Option Running := do
  match value.splitOn "@" with
  | ["request", token, hole, failures] => return .request (← tokenOf token) (← holeOf hole) (← failures.toNat?)
  | ["commit", token, hole] => return .commit (← tokenOf token) (← holeOf hole)
  | _ => none

private def waitingOf (value : String) : Option Waiting := do
  let [hole, timer, failures] := value.splitOn "@" | none
  return ⟨← holeOf hole, ← optOf tokenOf timer, ← failures.toNat?⟩

private def root : Hole := ⟨0, ⟨50, 9, 3⟩⟩
private def archive : Hole := ⟨1, ⟨50, 9, 3⟩⟩
private def rootRetry : Waiting := ⟨root, some ⟨20⟩, 1⟩
private def archiveRetry : Waiting := ⟨archive, none, 2⟩
private def snapshot : State := ⟨[archive, root], some (.commit ⟨17⟩ archive), [rootRetry, archiveRetry], 21⟩

private def stateOf : String → Option State
  | "base" => some snapshot
  | "queueOrder" => some { snapshot with wanted := [root, archive] }
  | "queueMissing" => some { snapshot with wanted := [archive] }
  | "runningStage" => some { snapshot with running := some (.request ⟨17⟩ archive 2) }
  | "runningToken" => some { snapshot with running := some (.commit ⟨18⟩ archive) }
  | "runningHole" => some { snapshot with running := some (.commit ⟨17⟩ root) }
  | "runningNone" => some { snapshot with running := none }
  | "waitingOrder" => some { snapshot with waiting := [archiveRetry, rootRetry] }
  | "waitingToken" => some { snapshot with waiting := [{ rootRetry with timer := some ⟨0⟩ }, archiveRetry] }
  | "waitingReady" => some { snapshot with waiting := [{ rootRetry with timer := none }, archiveRetry] }
  | "waitingFailures" => some { snapshot with waiting := [{ rootRetry with failures := 2 }, archiveRetry] }
  | "nextToken" => some { snapshot with nextToken := 22 }
  | _ => none

private def inputOf (value : String) : Option (Input Nat) := do
  match value.splitOn "@" with
  | ["want", hole] => return .wanted (← holeOf hole)
  | ["drop", hole] => return .unwanted (← holeOf hole)
  | ["answer", token, answer] => return .answered (← tokenOf token) (← answerOf answer)
  | ["commit", token, result] => return .committed (← tokenOf token) (← resultOf result)
  | ["fire", token] => return .timerFired (← tokenOf token)
  | _ => none

private def steppedOf (value : String) : Option (Stepped Nat) := do
  let events ← (value.splitOn ",").mapM inputOf
  return events.foldl (fun acc event => acc.andThen (·.step event)) (Stepped.none initial)

private def holeText (hole : Hole) : String :=
  s!"{hole.folder}/{hole.index.timestamp}/{hole.index.messageId}/{hole.index.peer}"

private def effectText : Effect Nat → String
  | .send token hole => s!"send:{token.n}:{holeText hole}"
  | .commit token plan => s!"commit:{token.n}:{holeText plan.hole}:{(plan.content.map toString).getD "-"}"
  | .startTimer token ms => s!"timer:{token.n}:{ms}"
  | .cancel token => s!"cancel:{token.n}"

private def runningText : Option Running → String
  | none => "-"
  | some (.request token hole failures) => s!"request:{token.n}:{holeText hole}:{failures}"
  | some (.commit token hole) => s!"commit:{token.n}:{holeText hole}"

private def trace (result : Stepped Nat) : String :=
  let state := result.state
  let effects := String.intercalate ";" (result.effects.toList.map effectText)
  let wanted := String.intercalate "," (state.wanted.map holeText)
  let waiting := String.intercalate "," (state.waiting.map fun wait =>
    s!"{holeText wait.hole}:{(wait.timer.map (fun token => toString token.n)).getD "-"}:{wait.failures}")
  s!"{effects}|Q={wanted}|R={runningText state.running}|W={waiting}|N={state.nextToken}"

@[noinline, nospecialize]
private def equalText [DecidableEq α] (parse : String → Option α) (a b : String) : Option String := do
  return toString (decide ((← parse a) = (← parse b)))

@[noinline, nospecialize]
private def renderText [Repr α] (parse : String → Option α) (value : String) : Option String := do
  return String.intercalate " " (((reprStr (← parse value)).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["flow", value] => return trace (← steppedOf value)
  | ["running", a, b] => equalText runningOf a b
  | ["waiting", a, b] => equalText waitingOf a b
  | ["state", a, b] => equalText stateOf a b
  | ["result", a, b] => equalText resultOf a b
  | ["step", a, b] => equalText steppedOf a b
  | ["answer", value] => renderText answerOf value
  | ["plan", value] => renderText planOf value
  | ["running", value] => renderText runningOf value
  | ["waiting", value] => renderText waitingOf value
  | ["state", value] => renderText stateOf value
  | ["result", value] => renderText resultOf value
  | ["step", value] => renderText steppedOf value
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
