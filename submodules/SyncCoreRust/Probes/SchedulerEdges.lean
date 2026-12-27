import SyncCore.Sched.Step

open SyncCore SyncCore.Sched

attribute [local instance_reducible] State.step State.stepAll

private def base : Policy :=
  { cls := .refs, group := 0, limit := 1, perKey := true, order := .oldestFirst, requeue := .back,
    onDefinite := .reject, cancel := .onUnwant 0, delay := 0, settle := none, lease := none,
    reask := none, period := none }

private def specOf (mode : String) : Option (Spec Nat Nat) := do
  let policy ← match mode with
    | "front" => some { base with requeue := .front }
    | "alias" => some base
    | "back" | "groups" => some { base with limit := 2 }
    | "supersede" => some { base with cancel := .onSupersede }
    | "cooldown" => some { base with cooldown := some 70 }
    | "delay" => some { base with delay := 80, limit := 2, perKey := false }
    | _ => none
  return {
    policy := fun key _ =>
      if mode == "groups" then
        { policy with group := if key == 19 then 2 else if key == 2 || key == 9 then 1 else 0,
                      idleOnly := key == 9 || key == 19 }
      else { policy with cls := if key == 9 then .visible else .refs }
    merge := max
    rank := fun _ want => want
    sameSlot := fun a b =>
      ((mode == "alias" || mode == "supersede") && a == 10 && b == 11) ||
      (mode == "cooldown" && a / 2 == b / 2)
    sameWait := fun a b => (mode == "cooldown" || mode == "delay") && a / 2 == b / 2
    batch := fun key _ _ =>
      if key != 1 then [] else
      if mode == "groups" then [2] else
      if mode == "front" || mode == "back" then [1, 2, 3, 2, 9] else []
  }

private def eventOf (value : String) : Option (Input Nat Nat) := do
  match value.splitOn ":" with
  | ["want", key, want] => return .want (← key.toNat?) (← want.toNat?)
  | ["unwant", key] => return .unwant (← key.toNat?)
  | ["withdraw", key] => return .withdraw (← key.toNat?)
  | ["drop", key] => return .dropSlot (← key.toNat?)
  | ["clear", key] => return .clearCooldown (← key.toNat?)
  | ["hold"] => return .hold .refs true
  | ["release"] => return .hold .refs false
  | ["holdVisible"] => return .hold .visible true
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | ["timer", key, ms] => return .timer (← key.toNat?) (← ms.toNat?)
  | ["done", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .done
  | ["fail", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .transient
  | ["reject", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .definite
  | ["commit", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .commit
  | ["committed", token] => return .answered ⟨← token.toNat?⟩ .committing .done
  | _ => none

private def queueText (values : List (Queued Nat Nat)) : String :=
  String.intercalate "," (values.map fun q => s!"{q.key}:{q.want}")

private def effectText : Effect Nat Nat → String
  | .send token key want others => s!"send{token.n}:{key}:{want}[{queueText others}]"
  | .advanced old new key => s!"advance{old.n}/{new.n}:{key}"
  | .cancel token => s!"cancel{token.n}"
  | .startTimer token ms => s!"timer{token.n}:{ms}"
  | .ended key want .done => s!"done:{key}:{want}"
  | .ended key want .definite => s!"rejected:{key}:{want}"
  | .ended key want _ => s!"ended:{key}:{want}"
  | .fired token key => s!"fire{token.n}:{key}"

private def classText : Class → String
  | .catchUp => "catchUp"
  | .visible => "visible"
  | .edit => "edit"
  | .refs => "refs"
  | .background => "background"
  | .pull => "pull"

private def runningText (job : Running Nat Nat) : String :=
  let stage := match job.stage with
    | .at n => toString n
    | .committing => "commit"
  s!"{job.token.n}:{job.key}:{job.want}:{stage}:{job.failures}:{job.expired}[{queueText job.others}]"

private def waitingText (wait : Waiting Nat) : String :=
  let kind := if wait.cooldown then "cooldown" else "retry"
  s!"{wait.key}:{(wait.timer.map (·.n) |>.map toString).getD "-"}:{kind}:{wait.failures}"

private def observation (result : Stepped Nat Nat) : String :=
  let state := result.state
  let effects := String.intercalate ";" (result.effects.toList.map effectText)
  let running := String.intercalate ";" (state.running.map runningText)
  let waiting := String.intercalate "," (state.waiting.map waitingText)
  let timers := String.intercalate "," (state.timers.map fun (token, key) => s!"{token.n}:{key}")
  let held := String.intercalate "," (state.held.map classText)
  s!"{effects}|Q={queueText state.queue}|R={running}|W={waiting}|T={timers}|H={held}|N={state.nextToken}"

@[noinline, nospecialize]
private def runSteps {K W : Type} [DecidableEq K] (spec : Spec K W) (start : State K W) (events : List (Input K W)) : Stepped K W :=
  events.foldl (fun acc event => acc.andThen (·.step spec event)) (Stepped.none start)

private def observe (arg : String) : Option String := do
  let [mode, events] := arg.splitOn ";" | none
  let spec ← specOf mode
  let events ← (events.splitOn ",").mapM eventOf
  return observation (runSteps spec initial events)

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
