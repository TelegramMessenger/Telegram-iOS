import SyncCore.Sched.Step

open SyncCore SyncCore.Sched

attribute [local instance_reducible] State.step State.stepAll

private def base : Policy :=
  { cls := .refs, group := 0, limit := 1, perKey := true, order := .oldestFirst,
    requeue := .back, onDefinite := .reject, cancel := .onUnwant 0, delay := 0,
    settle := none, lease := none, reask := none, period := none }

private def specOf (mode : String) : Option (Spec Nat Nat) := do
  let policy ← match mode with
    | "leased" | "batch" | "back" => some base
    | "retained" | "keep" => some { base with requeue := .keep }
    | "priority" => some { base with order := .ranked, cancel := .preemptBelow }
    | "front" => some { base with requeue := .front }
    | "paused" => some { base with onDefinite := .pause 45, cancel := .never }
    | _ => none
  return {
    policy := fun key _ => if mode == "leased" && key / 10 == 1 then
      { policy with delay := 30, lease := some 90, cooldown := some 70 }
      else policy
    merge := max
    rank := fun _ want => want
    keepWants := mode == "retained"
    sameSlot := fun a b => (mode == "priority" || mode == "leased") && a / 10 == b / 10
    sameWait := fun a b =>
      (mode == "priority" && a / 2 == b / 2) || (mode == "leased" && a / 10 == b / 10)
    batch := fun key _ _ => if mode == "retained" && key == 1 then [2] else []
  }

private def eventOf (value : String) : Option (Input Nat Nat) := do
  match value.splitOn ":" with
  | ["want", key, value] => return .want (← key.toNat?) (← value.toNat?)
  | ["unwant", key] => return .unwant (← key.toNat?)
  | ["withdraw", key] => return .withdraw (← key.toNat?)
  | ["clear", key] => return .clearCooldown (← key.toNat?)
  | ["drop", key] => return .dropSlot (← key.toNat?)
  | ["hold"] => return .hold .refs true
  | ["release"] => return .hold .refs false
  | ["timer", key, ms] => return .timer (← key.toNat?) (← ms.toNat?)
  | ["fire", token] => return .timerFired ⟨← token.toNat?⟩
  | ["done", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .done
  | ["commit", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .commit
  | ["committed", token] => return .answered ⟨← token.toNat?⟩ .committing .done
  | ["fail", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .transient
  | ["reject", token] => return .answered ⟨← token.toNat?⟩ (.at 0) .definite
  | ["again", token, value] => return .answered ⟨← token.toNat?⟩ (.at 0) (.again (some (← value.toNat?)) false)
  | _ => none

@[noinline, nospecialize]
private def runSteps {K W : Type} [DecidableEq K]
    (step : (K W : Type) → DecidableEq K → Spec K W → State K W → Input K W → Stepped K W)
    (spec : Spec K W) (start : State K W) (events : List (Input K W)) : Stepped K W :=
  events.foldl (fun acc event => acc.andThen (fun state => step K W inferInstance spec state event)) (Stepped.none start)

@[noinline, nospecialize]
private def runBatch {K W : Type} [DecidableEq K]
    (stepAll : (K W : Type) → DecidableEq K → Spec K W → State K W → List (Input K W) → Stepped K W)
    (spec : Spec K W) (start : State K W) (events : List (Input K W)) : Stepped K W :=
  stepAll K W inferInstance spec start events

private def queueText (queue : List (Queued Nat Nat)) : String :=
  String.intercalate "," (queue.map fun item => s!"{item.key}/{item.want}")

private def effectText : Effect Nat Nat → String
  | .send token key want others => s!"send:{token.n}:{key}/{want}[{queueText others}]"
  | .advanced old new key => s!"advance:{old.n}/{new.n}:{key}"
  | .cancel token => s!"cancel:{token.n}"
  | .startTimer token millis => s!"timer:{token.n}/{millis}"
  | .ended key want .done => s!"done:{key}/{want}"
  | .ended key want .definite => s!"reject:{key}/{want}"
  | .ended key want _ => s!"ended:{key}/{want}"
  | .fired token key => s!"fire:{token.n}:{key}"

private def runningText (job : Running Nat Nat) : String :=
  let stage := match job.stage with
    | .at n => toString n
    | .committing => "commit"
  s!"{job.token.n}:{job.key}/{job.want}:{stage}:{job.failures}:{job.expired}[{queueText job.others}]"

private def waitingText (wait : Waiting Nat) : String :=
  let kind := if wait.cooldown then "cooldown" else "wait"
  s!"{wait.key}:{(wait.timer.map (fun token => toString token.n)).getD "-"}:{kind}:{wait.failures}"

private def observe (arg : String) : Option String := do
  let [mode, transition, commands] := arg.splitOn ";" | none
  let spec ← specOf mode
  let events ← (commands.splitOn ",").mapM eventOf
  let result ← match transition with
    | "step" => some (runSteps @State.step spec initial events)
    | "batch" => some (runBatch @State.stepAll spec initial events)
    | _ => none
  let state := result.state
  let effects := String.intercalate ";" (result.effects.toList.map effectText)
  let running := String.intercalate ";" (state.running.map runningText)
  let waiting := String.intercalate "," (state.waiting.map waitingText)
  let timers := String.intercalate "," (state.timers.map fun (token, key) => s!"{token.n}:{key}")
  return s!"{effects}|Q={queueText state.queue}|R={running}|W={waiting}|T={timers}|H={state.isHeld .refs}|N={state.nextToken}"

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
