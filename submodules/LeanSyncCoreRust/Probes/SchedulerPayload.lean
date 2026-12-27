import SyncCore.Sched.Step

open SyncCore SyncCore.Sched

attribute [local instance_reducible] State.step

private def boolOf : String → Option Bool
  | "true" => some true
  | "false" => some false
  | _ => none

private def classOf : String → Option Class
  | "visible" => some .visible
  | "refs" => some .refs
  | _ => none

private def stageOf (value : String) : Option Stage :=
  if value == "commit" then some .committing else value.toNat?.map Stage.at

private def outcomeOf (value : String) : Option (Outcome Nat) := do
  match value.splitOn "." with
  | ["next", step] => return .next (← step.toNat?)
  | ["commit"] => return .commit
  | ["done"] => return .done
  | ["again", "-", keep] => return .again none (← boolOf keep)
  | ["again", want, keep] => return .again (some (← want.toNat?)) (← boolOf keep)
  | ["transient"] => return .transient
  | ["definite"] => return .definite
  | _ => none

private def inputOf (value : String) : Option (Input Nat Nat) := do
  match value.splitOn "/" with
  | ["want", key, want] => return .want (← key.toNat?) (← want.toNat?)
  | ["unwant", key] => return .unwant (← key.toNat?)
  | ["answered", token, stage, outcome] => return .answered ⟨← token.toNat?⟩ (← stageOf stage) (← outcomeOf outcome)
  | ["timerFired", token] => return .timerFired ⟨← token.toNat?⟩
  | ["hold", lane, enabled] => return .hold (← classOf lane) (← boolOf enabled)
  | ["timer", key, ms] => return .timer (← key.toNat?) (← ms.toNat?)
  | ["withdraw", key] => return .withdraw (← key.toNat?)
  | ["dropSlot", key] => return .dropSlot (← key.toNat?)
  | ["clearCooldown", key] => return .clearCooldown (← key.toNat?)
  | _ => none

private def queuedOf (value : String) : Option (Queued Nat Nat) := do
  let [key, want] := value.splitOn "." | none
  return ⟨← key.toNat?, ← want.toNat?⟩

private def batchOf (value : String) : Option (List (Queued Nat Nat)) :=
  if value == "-" then some [] else (value.splitOn ",").mapM queuedOf

private def effectOf (value : String) : Option (Effect Nat Nat) := do
  match value.splitOn "/" with
  | ["send", token, key, want, others] =>
    return .send ⟨← token.toNat?⟩ (← key.toNat?) (← want.toNat?) (← batchOf others)
  | ["advanced", old, new, key] => return .advanced ⟨← old.toNat?⟩ ⟨← new.toNat?⟩ (← key.toNat?)
  | ["cancel", token] => return .cancel ⟨← token.toNat?⟩
  | ["startTimer", token, ms] => return .startTimer ⟨← token.toNat?⟩ (← ms.toNat?)
  | ["ended", key, want, outcome] => return .ended (← key.toNat?) (← want.toNat?) (← outcomeOf outcome)
  | ["fired", token, key] => return .fired ⟨← token.toNat?⟩ (← key.toNat?)
  | _ => none

private def job : Running Nat Nat := ⟨⟨17⟩, 4, 40, [⟨9, 90⟩, ⟨7, 70⟩], 2, .at 3, true⟩
private def otherJob : Running Nat Nat := ⟨⟨18⟩, 5, 50, [], 0, .committing, false⟩

private def runningOf : String → Option (Running Nat Nat)
  | "base" => some job
  | "token" => some { job with token := ⟨19⟩ }
  | "key" => some { job with key := 5 }
  | "want" => some { job with want := 42 }
  | "batchOrder" => some { job with others := [⟨7, 70⟩, ⟨9, 90⟩] }
  | "batchKey" => some { job with others := [⟨9, 90⟩, ⟨8, 70⟩] }
  | "batchWant" => some { job with others := [⟨9, 90⟩, ⟨7, 71⟩] }
  | "batchMissing" => some { job with others := [⟨9, 90⟩] }
  | "failures" => some { job with failures := 3 }
  | "stage" => some { job with stage := .at 4 }
  | "commit" => some { job with stage := .committing }
  | "expired" => some { job with expired := false }
  | _ => none

private def waiting : Waiting Nat := ⟨8, some ⟨21⟩, 3, false⟩
private def cooldown : Waiting Nat := ⟨6, some ⟨22⟩, 0, true⟩

private def waitingOf : String → Option (Waiting Nat)
  | "base" => some waiting
  | "key" => some { waiting with key := 9 }
  | "token" => some { waiting with timer := some ⟨0⟩ }
  | "elapsed" => some { waiting with timer := none }
  | "elapsedZero" => some { waiting with timer := none, failures := 0 }
  | "failures" => some { waiting with failures := 4 }
  | "cooldown" => some { waiting with cooldown := true }
  | _ => none

private def snapshot : State Nat Nat :=
  ⟨[⟨8, 80⟩, ⟨6, 60⟩], [job, otherJob], [waiting, cooldown],
   [(⟨23⟩, 8), (⟨24⟩, 6)], [.visible, .refs], 25⟩

private def stateOf : String → Option (State Nat Nat)
  | "initial" => some initial
  | "base" => some snapshot
  | "queueOrder" => some { snapshot with queue := [⟨6, 60⟩, ⟨8, 80⟩] }
  | "queueWant" => some { snapshot with queue := [⟨8, 80⟩, ⟨6, 61⟩] }
  | "runningOrder" => some { snapshot with running := [otherJob, job] }
  | "runningLease" => some { snapshot with running := [{ job with expired := false }, otherJob] }
  | "waitingOrder" => some { snapshot with waiting := [cooldown, waiting] }
  | "waitingTimer" => some { snapshot with waiting := [{ waiting with timer := none }, cooldown] }
  | "timerOrder" => some { snapshot with timers := [(⟨24⟩, 6), (⟨23⟩, 8)] }
  | "timerToken" => some { snapshot with timers := [(⟨0⟩, 8), (⟨24⟩, 6)] }
  | "timerKey" => some { snapshot with timers := [(⟨23⟩, 9), (⟨24⟩, 6)] }
  | "heldOrder" => some { snapshot with held := [.refs, .visible] }
  | "heldClass" => some { snapshot with held := [.visible, .edit] }
  | "next" => some { snapshot with nextToken := 26 }
  | _ => none

private def delayed : Spec Nat Nat := {
  policy := fun _ _ =>
    { cls := .refs, group := 0, limit := 1, perKey := true, order := .oldestFirst,
      requeue := .back, onDefinite := .reject, cancel := .onUnwant 0, delay := 12,
      settle := none, lease := none, reask := none, period := none }
  merge := max
  rank := fun _ want => want
}

@[noinline, nospecialize]
private def runSteps {K W : Type} [DecidableEq K]
    (step : (K W : Type) → DecidableEq K → Spec K W → State K W → Input K W → Stepped K W)
    (spec : Spec K W) (events : List (Input K W)) : Stepped K W :=
  events.foldl (fun result event => result.andThen (fun state => step K W inferInstance spec state event))
    (Stepped.none initial)

private def steppedOf (value : String) : Option (Stepped Nat Nat) := do
  let events ← (value.splitOn ",").mapM inputOf
  return runSteps @State.step delayed events

@[noinline, nospecialize]
private def equalText [DecidableEq α] (parse : String → Option α) (a b : String) : Option String := do
  return toString (decide ((← parse a) = (← parse b)))

@[noinline, nospecialize]
private def renderText [Repr α] (parse : String → Option α) (value : String) : Option String := do
  return String.intercalate " " (((reprStr (← parse value)).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["input", a, b] => equalText inputOf a b
  | ["effect", a, b] => equalText effectOf a b
  | ["stage", a, b] => equalText stageOf a b
  | ["outcome", a, b] => equalText outcomeOf a b
  | ["queued", a, b] => equalText queuedOf a b
  | ["running", a, b] => equalText runningOf a b
  | ["waiting", a, b] => equalText waitingOf a b
  | ["state", a, b] => equalText stateOf a b
  | ["step", a, b] => equalText steppedOf a b
  | ["input", a] => renderText inputOf a
  | ["effect", a] => renderText effectOf a
  | ["stage", a] => renderText stageOf a
  | ["outcome", a] => renderText outcomeOf a
  | ["queued", a] => renderText queuedOf a
  | ["running", a] => renderText runningOf a
  | ["waiting", a] => renderText waitingOf a
  | ["state", a] => renderText stateOf a
  | ["step", a] => renderText steppedOf a
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
