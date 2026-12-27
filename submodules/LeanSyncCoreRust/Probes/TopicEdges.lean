import SyncCore.TopicList.Host

open SyncCore SyncCore.TopicList

@[noinline, nospecialize]
private def render [Repr H] (value : H) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def same [DecidableEq H] (left right : H) : String :=
  toString (decide (left = right))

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
  | ["definite", code, reason] => return .definite (← code.toNat?) reason
  | _ => none

private def resultOf : String → Option CommitResult
  | "applied" => some .applied
  | "moved" => some .boundaryMoved
  | _ => none

private def tokenOf (value : String) : Option Token :=
  value.toNat?.map Token.mk

private def inputOf (contentOf : String → Option H) (value : String) : Option (Input H) := do
  match value.splitOn "/" with
  | ["want", hole] => return .wanted (← holeOf hole)
  | ["drop", hole] => return .unwanted (← holeOf hole)
  | ["page", token, content, ids] => return .answered (← tokenOf token) (.page (← contentOf content) (← idsOf ids))
  | ["stale", token] => return .answered (← tokenOf token) .stale
  | ["fail", token, error] => return .answered (← tokenOf token) (.failed (← errorOf error))
  | ["gone", token, hole, ids] => return .confirmed (← tokenOf token) (← holeOf hole) (← idsOf ids)
  | ["retry", token, error] => return .confirmFailed (← tokenOf token) (← errorOf error)
  | ["done", token, result] => return .committed (← tokenOf token) (← resultOf result)
  | ["fire", token] => return .timerFired (← tokenOf token)
  | _ => none

private def stageOf (value : String) : Option (Stage Nat) := do
  match value.splitOn "/" with
  | ["request"] => return .request
  | ["confirming", content] => return .confirming (← content.toNat?)
  | ["committing"] => return .committing
  | _ => none

private def inputNat := inputOf String.toNat?

private def holeText (hole : Hole) : String :=
  match hole.index with
  | none => toString hole.peer
  | some index => s!"{hole.peer}@{index.timestamp}.{index.messageId}.{index.thread}"

private def idsText (ids : List Nat) : String :=
  if ids.isEmpty then "-" else String.intercalate "." (ids.map toString)

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait n => s!"flood/{n}"
  | .definite code reason => s!"definite/{code}/{reason}"

@[noinline, nospecialize]
private def projectResult (index : Nat) (result : CommitResult) (valid : index = result.ctorIdx)
    (projection : @CommitResult.ctorElimType (fun _ => String) index) : String :=
  CommitResult.ctorElim index result valid projection

private def resultText (result : CommitResult) : String :=
  match h : result.ctorIdx with
  | 0 => projectResult 0 result h.symm ⟨"applied"⟩
  | 1 => projectResult 1 result h.symm ⟨"moved"⟩
  | _ => "unknown result"

@[noinline, nospecialize]
private def projectAnswer (index : Nat) (answer : Answer H) (valid : index = answer.ctorIdx)
    (projection : @Answer.ctorElimType H (fun _ => String) index) : String :=
  Answer.ctorElim index answer valid projection

private def answerText (contentText : H → String) (answer : Answer H) : String :=
  match h : answer.ctorIdx with
  | 0 => projectAnswer 0 answer h.symm ⟨fun content ids => s!"page/{contentText content}/{idsText ids}"⟩
  | 1 => projectAnswer 1 answer h.symm ⟨"stale"⟩
  | 2 => projectAnswer 2 answer h.symm ⟨fun error => "failed/" ++ errorText error⟩
  | _ => "unknown answer"

@[noinline, nospecialize]
private def projectInput (index : Nat) (input : Input H) (valid : index = input.ctorIdx)
    (projection : @Input.ctorElimType H (fun _ => String) index) : String :=
  Input.ctorElim index input valid projection

private def inputText (contentText : H → String) (input : Input H) : String :=
  match h : input.ctorIdx with
  | 0 => projectInput 0 input h.symm ⟨fun hole => s!"want/{holeText hole}"⟩
  | 1 => projectInput 1 input h.symm ⟨fun hole => s!"drop/{holeText hole}"⟩
  | 2 => projectInput 2 input h.symm ⟨fun token answer => s!"answer/{token.n}/{answerText contentText answer}"⟩
  | 3 => projectInput 3 input h.symm ⟨fun token hole ids => s!"confirmed/{token.n}/{holeText hole}/{idsText ids}"⟩
  | 4 => projectInput 4 input h.symm ⟨fun token error => s!"confirmation-failed/{token.n}/{errorText error}"⟩
  | 5 => projectInput 5 input h.symm ⟨fun token result => s!"committed/{token.n}/{resultText result}"⟩
  | 6 => projectInput 6 input h.symm ⟨fun token => s!"fire/{token.n}"⟩
  | _ => "unknown input"

@[noinline, nospecialize]
private def projectEffect (index : Nat) (effect : Effect H) (valid : index = effect.ctorIdx)
    (projection : @Effect.ctorElimType H (fun _ => String) index) : String :=
  Effect.ctorElim index effect valid projection

private def effectText (contentText : H → String) (effect : Effect H) : String :=
  match h : effect.ctorIdx with
  | 0 => projectEffect 0 effect h.symm ⟨fun token hole => s!"send/{token.n}/{holeText hole}"⟩
  | 1 => projectEffect 1 effect h.symm ⟨fun token hole ids => s!"confirm/{token.n}/{holeText hole}/{idsText ids}"⟩
  | 2 => projectEffect 2 effect h.symm ⟨fun token plan => s!"commit/{token.n}/{holeText plan.hole}/{contentText plan.content}/{idsText plan.removed}"⟩
  | 3 => projectEffect 3 effect h.symm ⟨fun token duration => s!"timer/{token.n}/{duration}"⟩
  | 4 => projectEffect 4 effect h.symm ⟨fun token => s!"cancel/{token.n}"⟩
  | _ => "unknown effect"

@[noinline, nospecialize]
private def projectStage (index : Nat) (stage : Stage H) (valid : index = stage.ctorIdx)
    (projection : @Stage.ctorElimType H (fun _ => String) index) : String :=
  Stage.ctorElim index stage valid projection

private def stageText (contentText : H → String) (stage : Stage H) : String :=
  match h : stage.ctorIdx with
  | 0 => projectStage 0 stage h.symm ⟨"request"⟩
  | 1 => projectStage 1 stage h.symm ⟨fun content => "confirming/" ++ contentText content⟩
  | 2 => projectStage 2 stage h.symm ⟨"committing"⟩
  | _ => "unknown stage"

private def run (start : State H) (step : State H → Input H → State H × Array (Effect H))
    (inputs : List (Input H)) : State H × Array (Effect H) :=
  inputs.foldl (fun (state, effects) input =>
    let (next, more) := step state input
    (next, effects ++ more)) (start, #[])

private def natStep (state : State Nat) (input : Input Nat) : State Nat × Array (Effect Nat) :=
  let stepped := state.step input
  (stepped.state, stepped.effects)

private def natRun (script : String) : Option (State Nat × Array (Effect Nat)) := do
  return run initial natStep (← (script.splitOn ",").mapM inputNat)

private def snapshot (contentText : H → String) (state : State H) : String :=
  let wanted := String.intercalate "," (state.wanted.map holeText)
  let running := String.intercalate "," (state.running.map fun fill =>
    s!"{fill.token.n}/{holeText fill.hole}/{fill.failures}/{stageText contentText fill.stage}")
  let waiting := String.intercalate "," (state.waiting.map fun wait =>
    let token := (wait.timer.map (toString ∘ Token.n)).getD "-"
    s!"{holeText wait.hole}/{token}/{wait.failures}")
  s!"{state.nextToken}/[{wanted}]/[{running}]/[{waiting}]"

private def trace (contentText : H → String) (state : State H) (effects : Array (Effect H)) : String :=
  String.intercalate ";" (effects.toList.map (effectText contentText)) ++ "|" ++ snapshot contentText state

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["host", script] =>
    let inputs ← (script.splitOn ",").mapM (inputOf (H := Handle) (fun _ => none))
    let (state, effects) := run Host.topicListInitial Host.topicListStep inputs
    return trace (fun _ => "opaque") state effects
  | ["input", value] =>
    let input ← inputNat value
    return s!"{input.ctorIdx}|{inputText toString input}"
  | ["commit-result", a, b] => return same (← resultOf a) (← resultOf b)
  | ["stage", value] =>
    let stage ← stageOf value
    return s!"{stage.ctorIdx}|{stageText toString stage}|{render stage}"
  | ["stage-eq", a, b] => return same (← stageOf a) (← stageOf b)
  | ["state", script] => return render (← natRun script).1
  | ["step", script] =>
    let (state, effects) ← natRun script
    return render ({ state, effects } : Stepped Nat)
  | ["state-eq", a, b] => return same (← natRun a).1 (← natRun b).1
  | ["step-eq", a, b] =>
    let (state, effects) ← natRun a
    let (otherState, otherEffects) ← natRun b
    return same ({ state, effects } : Stepped Nat) { state := otherState, effects := otherEffects }
  | ["flow", script] =>
    let (state, effects) ← natRun script
    return trace toString state effects
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
