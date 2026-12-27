import SyncCore.Sched.Step

open SyncCore SyncCore.Sched

attribute [local instance_reducible] State.step

private structure Work where
  revision : Nat
  priority : Nat
  deriving DecidableEq

private def workOf (value : String) : Option Work := do
  let [revision, priority] := value.splitOn "." | none
  return ⟨← revision.toNat?, ← priority.toNat?⟩

private def workText (work : Work) : String := s!"{work.revision}.{work.priority}"

private def classText : Class → String
  | .catchUp => "catchUp"
  | .visible => "visible"
  | .edit => "edit"
  | .refs => "refs"
  | .background => "background"
  | .pull => "pull"

private def classOf : String → Option Class
  | "refs" => some .refs
  | "visible" => some .visible
  | _ => none

private def stageOf (value : String) : Option Stage :=
  if value == "commit" then some .committing else value.toNat?.map Stage.at

private def outcomeOf (value : String) : Option (Outcome Work) := do
  match value.splitOn "/" with
  | ["next", step] => return .next (← step.toNat?)
  | ["commit"] => return .commit
  | ["done"] => return .done
  | ["again", work, keep] =>
    let replacement ← if work == "-" then some none else (workOf work).map some
    let keepFailures ← match keep with
      | "keep" => some true
      | "reset" => some false
      | _ => none
    return .again replacement keepFailures
  | ["fail"] => return .transient
  | ["reject"] => return .definite
  | _ => none

private def inputOf (value : String) : Option (Input Nat Work) := do
  match value.splitOn ":" with
  | ["want", key, work] => return .want (← key.toNat?) (← workOf work)
  | ["unwant", key] => return .unwant (← key.toNat?)
  | ["answer", token, stage, outcome] => return .answered ⟨← token.toNat?⟩ (← stageOf stage) (← outcomeOf outcome)
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | ["hold", cls] => return .hold (← classOf cls) true
  | ["release", cls] => return .hold (← classOf cls) false
  | ["timer", key, millis] => return .timer (← key.toNat?) (← millis.toNat?)
  | ["withdraw", key] => return .withdraw (← key.toNat?)
  | ["drop", key] => return .dropSlot (← key.toNat?)
  | ["clear", key] => return .clearCooldown (← key.toNat?)
  | _ => none

@[noinline, nospecialize]
private def dispatch {α : Type} {P : Nat → Type} (index : α → Nat)
    (extract : (tag : Nat) → (value : α) → tag = index value → P tag → String)
    (tag : Nat) (value : α) (decode : P tag) : String :=
  if h : tag = index value then extract tag value h decode else "invalid tag"

private def stageText (value : Stage) : String :=
  let take := dispatch Stage.ctorIdx (@Stage.ctorElim (fun _ => String))
  match value.ctorIdx with
  | 0 => take 0 value (PULift.up toString)
  | 1 => take 1 value (PULift.up "commit")
  | _ => "invalid stage"

private def outcomeText (value : Outcome Work) : String :=
  let take := dispatch Outcome.ctorIdx (@Outcome.ctorElim Work (fun _ => String))
  match value.ctorIdx with
  | 0 => take 0 value <| PULift.up fun n => s!"next/{n}"
  | 1 => take 1 value (PULift.up "commit")
  | 2 => take 2 value (PULift.up "done")
  | 3 => take 3 value <| PULift.up fun work keep => s!"again/{(work.map workText).getD "-"}/{keep}"
  | 4 => take 4 value (PULift.up "transient")
  | 5 => take 5 value (PULift.up "definite")
  | _ => "invalid outcome"

private def inputText (value : Input Nat Work) : String :=
  let take := dispatch Input.ctorIdx (@Input.ctorElim Nat Work (fun _ => String))
  match value.ctorIdx with
  | 0 => take 0 value <| PULift.up fun key work => s!"want:{key}/{workText work}"
  | 1 => take 1 value <| PULift.up fun key => s!"unwant:{key}"
  | 2 => take 2 value <| PULift.up fun token stage outcome => s!"answer:{token.n}:{stageText stage}:{outcomeText outcome}"
  | 3 => take 3 value <| PULift.up fun token => s!"fire:{token.n}"
  | 4 => take 4 value <| PULift.up fun cls on => s!"hold:{classText cls}:{on}"
  | 5 => take 5 value <| PULift.up fun key millis => s!"timer:{key}/{millis}"
  | 6 => take 6 value <| PULift.up fun key => s!"withdraw:{key}"
  | 7 => take 7 value <| PULift.up fun key => s!"drop:{key}"
  | 8 => take 8 value <| PULift.up fun key => s!"clear:{key}"
  | _ => "invalid input"

private def queueText (queue : List (Queued Nat Work)) : String :=
  String.intercalate "," (queue.map fun q => s!"{q.key}/{workText q.want}")

private def effectText (value : Effect Nat Work) : String :=
  let take := dispatch Effect.ctorIdx (@Effect.ctorElim Nat Work (fun _ => String))
  match value.ctorIdx with
  | 0 => take 0 value <| PULift.up fun token key work others => s!"send:{token.n}:{key}/{workText work}[{queueText others}]"
  | 1 => take 1 value <| PULift.up fun old new key => s!"advance:{old.n}/{new.n}:{key}"
  | 2 => take 2 value <| PULift.up fun token => s!"cancel:{token.n}"
  | 3 => take 3 value <| PULift.up fun token millis => s!"timer:{token.n}/{millis}"
  | 4 => take 4 value <| PULift.up fun key work outcome => s!"end:{key}/{workText work}:{outcomeText outcome}"
  | 5 => take 5 value <| PULift.up fun token key => s!"fire:{token.n}:{key}"
  | _ => "invalid effect"

private def base : Policy :=
  { cls := .refs, group := 0, limit := 1, perKey := true, order := .oldestFirst,
    requeue := .back, onDefinite := .reject, cancel := .onUnwant 0, delay := 0,
    settle := none, lease := none, reask := none, period := none }

private def specOf (mode : String) : Option (Spec Nat Work) := do
  let policy : Nat → Policy ← match mode with
    | "parallel" => some fun key => { base with limit := 3, lease := if key ≤ 2 then some 30 else none }
    | "keep" => some fun key => { base with limit := 2, requeue := .keep, cooldown := if key == 1 then some 25 else none }
    | "rank" => some fun key =>
      { base with group := key / 10,
                  cls := if key == 10 then .refs else .visible,
                  order := if key == 20 then .ranked else if key == 21 then .newestFirst else .oldestFirst }
    | "batch" => some fun _ => base
    | _ => none
  return {
    policy := fun key _ => policy key
    merge := fun a b => ⟨max a.revision b.revision, min a.priority b.priority⟩
    rank := fun _ want => want.priority
    keepWants := mode == "keep"
    batch := fun key _ _ => if mode == "batch" && key == 1 then [3, 2] else []
  }

@[noinline, nospecialize]
private def runSteps {K W : Type} [DecidableEq K]
    (step : (K W : Type) → DecidableEq K → Spec K W → State K W → Input K W → Stepped K W)
    (spec : Spec K W) (events : List (Input K W)) : Stepped K W :=
  events.foldl (fun acc event => acc.andThen (fun state => step K W inferInstance spec state event)) (Stepped.none initial)

private def trace (result : Stepped Nat Work) : String :=
  let s := result.state
  let effects := String.intercalate ";" (result.effects.toList.map effectText)
  let running := String.intercalate ";" (s.running.map fun r =>
    s!"{r.token.n}:{r.key}/{workText r.want}:{stageText r.stage}:{r.failures}:{r.expired}[{queueText r.others}]")
  let waiting := String.intercalate "," (s.waiting.map fun w =>
    s!"{w.key}:{(w.timer.map (fun t => toString t.n)).getD "-"}:{w.failures}:{w.cooldown}")
  let timers := String.intercalate "," (s.timers.map fun (t, k) => s!"{t.n}:{k}")
  let holds := String.intercalate "," (s.held.map classText)
  s!"{effects}|Q={queueText s.queue}|R={running}|W={waiting}|T={timers}|H={holds}|N={s.nextToken}"

private def observe (arg : String) : Option String := do
  match arg.splitOn " " with
  | ["inspect", event] => return inputText (← inputOf event)
  | ["flow", mode, commands] =>
    let spec ← specOf mode
    let events ← (commands.splitOn ",").mapM inputOf
    return trace (runSteps @State.step spec events)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
