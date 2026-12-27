import SyncCore.ChatList.Host

open SyncCore SyncCore.ChatList

@[noinline, nospecialize]
private def dispatch {α β : Type} {P : Nat → Type} (ctorIdx : α → Nat)
    (eliminate : (n : Nat) → (value : α) → n = ctorIdx value → P n → β)
    (fallback : β) (index : Nat) (value : α) (projection : P index) : β :=
  if valid : index = ctorIdx value then eliminate index value valid projection else fallback

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def same [DecidableEq α] (left right : α) : String :=
  toString (decide (left = right))

@[noinline, nospecialize]
private def applyOne (f : α → β) (value : α) : β :=
  f value

@[noinline, nospecialize]
private def applyTwo (f : α → β → γ) (left : α) (right : β) : γ :=
  f left right

private def holeOf (value : String) : Option Hole := do
  let [folder, time, message, peer] := value.splitOn "." | none
  return ⟨← folder.toNat?, ⟨← time.toNat?, ← message.toNat?, ← peer.toNat?⟩⟩

private def tokenOf (value : String) : Option Token :=
  value.toNat?.map Token.mk

private def errorOf (value : String) : Option RequestError := do
  match value.splitOn "." with
  | ["transient"] => return .transient
  | ["flood", seconds] => return .floodWait (← seconds.toNat?)
  | ["definite", code, message] => return .definite (← code.toNat?) message
  | _ => none

private def resultOf : String → Option CommitResult
  | "applied" => some .applied
  | "gone" => some .holeGone
  | _ => none

private def inputOf (contentOf : String → Option H) (value : String) : Option (Input H) := do
  match value.splitOn "/" with
  | ["want", hole] => return .wanted (← holeOf hole)
  | ["drop", hole] => return .unwanted (← holeOf hole)
  | ["page", token, content] => return .answered (← tokenOf token) (.page (← contentOf content))
  | ["unchanged", token] => return .answered (← tokenOf token) .notModified
  | ["stale", token] => return .answered (← tokenOf token) .stale
  | ["fail", token, error] => return .answered (← tokenOf token) (.failed (← errorOf error))
  | ["done", token, result] => return .committed (← tokenOf token) (← resultOf result)
  | ["fire", token] => return .timerFired (← tokenOf token)
  | _ => none

private def inputNat := inputOf String.toNat?

private def holeText (hole : Hole) : String :=
  let (time, message, peer) := applyOne HoleIndex.key hole.index
  s!"{hole.folder}.{time}.{message}.{peer}"

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood/{seconds}"
  | .definite code message => s!"definite/{code}/{message}"

private def resultText (result : CommitResult) : String :=
  let project := dispatch CommitResult.ctorIdx (@CommitResult.ctorElim (fun _ => String)) "unknown result"
  match result.ctorIdx with
  | 0 => project 0 result (PULift.up "applied")
  | 1 => project 1 result (PULift.up "gone")
  | _ => "unknown result"

private def answerText (contentText : H → String) (answer : Answer H) : String :=
  let project := dispatch Answer.ctorIdx (@Answer.ctorElim H (fun _ => String)) "unknown answer"
  match answer.ctorIdx with
  | 0 => project 0 answer <| PULift.up fun content => s!"page/{contentText content}"
  | 1 => project 1 answer (PULift.up "unchanged")
  | 2 => project 2 answer (PULift.up "stale")
  | 3 => project 3 answer <| PULift.up fun error => "failed/" ++ errorText error
  | _ => "unknown answer"

private def inputText (contentText : H → String) (input : Input H) : String :=
  let project := dispatch Input.ctorIdx (@Input.ctorElim H (fun _ => String)) "unknown input"
  match input.ctorIdx with
  | 0 => project 0 input <| PULift.up fun hole => s!"want/{holeText hole}"
  | 1 => project 1 input <| PULift.up fun hole => s!"drop/{holeText hole}"
  | 2 => project 2 input <| PULift.up fun token answer => s!"answer/{token.n}/{answerText contentText answer}"
  | 3 => project 3 input <| PULift.up fun token result => s!"committed/{token.n}/{resultText result}"
  | 4 => project 4 input <| PULift.up fun token => s!"fire/{token.n}"
  | _ => "unknown input"

private def effectText (contentText : H → String) (effect : Effect H) : String :=
  let project := dispatch Effect.ctorIdx (@Effect.ctorElim H (fun _ => String)) "unknown effect"
  match effect.ctorIdx with
  | 0 => project 0 effect <| PULift.up fun token hole => s!"send/{token.n}/{holeText hole}"
  | 1 => project 1 effect <| PULift.up fun token plan =>
    s!"commit/{token.n}/{holeText plan.hole}/{(plan.content.map contentText).getD "-"}"
  | 2 => project 2 effect <| PULift.up fun token duration => s!"timer/{token.n}/{duration}"
  | 3 => project 3 effect <| PULift.up fun token => s!"cancel/{token.n}"
  | _ => "unknown effect"

private def runningText (running : Running) : String :=
  let project := dispatch Running.ctorIdx (@Running.ctorElim (fun _ => String)) "unknown running"
  match running.ctorIdx with
  | 0 => project 0 running <| PULift.up fun token hole failures => s!"request/{token.n}/{holeText hole}/{failures}"
  | 1 => project 1 running <| PULift.up fun token hole => s!"commit/{token.n}/{holeText hole}"
  | _ => "unknown running"

private def run (start : State) (step : State → Input H → State × Array (Effect H))
    (inputs : List (Input H)) : State × Array (Effect H) :=
  inputs.foldl (fun (state, effects) input =>
    let (next, more) := step state input
    (next, effects ++ more)) (start, #[])

private def natStep (state : State) (input : Input Nat) : State × Array (Effect Nat) :=
  let stepped := applyTwo State.step state input
  (stepped.state, stepped.effects)

private def natRun (script : String) : Option (State × Array (Effect Nat)) := do
  return run initial natStep (← (script.splitOn ",").mapM inputNat)

private def snapshot (state : State) : String :=
  let wanted := String.intercalate "," (state.wanted.map holeText)
  let running := (state.running.map runningText).getD "-"
  let waiting := String.intercalate "," (state.waiting.map fun wait =>
    let timer := (wait.timer.map (toString ∘ Token.n)).getD "-"
    s!"{holeText wait.hole}/{timer}/{wait.failures}")
  s!"{(applyOne State.token state).n}/[{wanted}]/{running}/[{waiting}]"

private def trace (contentText : H → String) (state : State) (effects : Array (Effect H)) : String :=
  String.intercalate ";" (effects.toList.map (effectText contentText)) ++ "|" ++ snapshot state

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["host", script] =>
    let inputs ← (script.splitOn ",").mapM (inputOf (H := Handle) (fun _ => none))
    let (state, effects) := run Host.chatListInitial Host.chatListStep inputs
    return trace (fun _ => "opaque") state effects
  | ["flow", script] =>
    let (state, effects) ← natRun script
    return trace toString state effects
  | ["input", value] =>
    let input ← inputNat value
    return s!"{input.ctorIdx}|{inputText toString input}"
  | ["running", script] =>
    let state := (← natRun script).1
    let running ← state.running
    return s!"{running.ctorIdx}|{runningText running}|{(applyOne Running.token running).n}/{holeText (applyOne Running.hole running)}"
  | ["selection", script, sought] =>
    let state := (← natRun script).1
    let hole ← holeOf sought
    return s!"{applyTwo State.backingOff state hole}/{applyTwo State.failuresOf state hole}/{(state.nextHole.map holeText).getD "-"}/{(applyOne State.token state).n}"
  | ["rank", left, right] =>
    let a ← holeOf left
    let b ← holeOf right
    return s!"{holeText a}/{holeText b}|{applyTwo HoleIndex.above a.index b.index}/{applyTwo HoleIndex.above b.index a.index}/{same a.index b.index}/{same a b}"
  | ["highest", holes] =>
    let parsed ← if holes == "-" then some [] else (holes.splitOn ",").mapM holeOf
    return (applyOne highest parsed |>.map holeText).getD "-"
  | ["step", script] =>
    let (state, effects) ← natRun script
    return render ({ state, effects } : Stepped Nat)
  | ["step-eq", a, b] =>
    let (state, effects) ← natRun a
    let (otherState, otherEffects) ← natRun b
    return same ({ state, effects } : Stepped Nat) { state := otherState, effects := otherEffects }
  | ["state-eq", a, b] => return same (← natRun a).1 (← natRun b).1
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
