import SyncCore.Sched.Step

open SyncCore SyncCore.Sched

attribute [local instance_reducible] State.step State.stepAll

private def basePolicy : Policy :=
  { cls := .refs, group := 0, limit := 1, perKey := true, order := .oldestFirst, requeue := .back,
    onDefinite := .reject, cancel := .onUnwant 0, delay := 0, settle := none, lease := none,
    reask := none, period := none }

private def lane : Nat → Class
  | 0 => .catchUp
  | 1 => .visible
  | 2 => .edit
  | 3 => .refs
  | 4 => .background
  | _ => .pull

private def specFor (mode : String) : Option (Spec Nat Nat) := do
  let policy ← match mode with
    | "ranked" => some { basePolicy with order := .ranked }
    | "table" => some { basePolicy with order := .table }
    | "newest" => some { basePolicy with order := .newestFirst }
    | "lease" => some { basePolicy with lease := some 15 }
    | "cooldown" => some { basePolicy with cooldown := some 500 }
    | "supersede" => some { basePolicy with cancel := .onSupersede }
    | "delay" => some { basePolicy with delay := 35 }
    | "preempt" => some { basePolicy with cancel := .preemptBelow, order := .ranked }
    | "retry" => some { basePolicy with onDefinite := .retry, requeue := .front }
    | "pause" => some { basePolicy with onDefinite := .pause 90, cancel := .never }
    | "interest" => some { basePolicy with cooldown := some 70, requeue := .keep }
    | "idle" => some { basePolicy with limit := 2 }
    | "parallel" => some { basePolicy with limit := 2, perKey := false }
    | "keep" => some { basePolicy with requeue := .keep }
    | "shown" => some { basePolicy with requeue := .backIfShown, onDefinite := .rejectAndEnd }
    | "clock" => some { basePolicy with delay := 10, lease := some 25, cooldown := some 60 }
    | "arrival" => some { basePolicy with
        settle := some (40, 100)
        period := some 500
        reask := some { steps := [20, 60, 120], settleMillis := 1000 } }
    | "lanes" => some basePolicy
    | "batch" | "atomic" => some basePolicy
    | _ => none
  return {
    policy := fun key _ =>
      if mode == "lanes" then { policy with cls := lane (key % 10), group := key / 10 }
      else { policy with idleOnly := mode == "idle" && key == 0 }
    merge := max
    rank := fun _ want => want
    keepWants := mode == "batch"
    wantsPersist := mode == "interest"
    sameWait := fun a b => mode == "delay" && a / 10 == b / 10
    sameSlot := fun a b => mode == "preempt" && a / 10 == b / 10
    covers := fun _ new _ old => mode == "delay" && decide (new ≤ old)
    batch := fun key _ _ => if mode == "batch" && key == 1 then [2, 3] else []
  }

private def parseStage (stage : String) : Option Stage :=
  if stage == "c" then some .committing else stage.toNat?.map Stage.at

private def parseOutcome : String → Option (Outcome Nat)
  | "d" => some .done
  | "c" => some .commit
  | "f" => some .transient
  | "r" => some .definite
  | _ => none

private def parseEvent (event : String) : Option (Input Nat Nat) :=
  match event.splitOn ":" with
  | ["w", key, want] => do
    let key ← key.toNat?
    let want ← want.toNat?
    return .want key want
  | ["u", key] => key.toNat?.map Input.unwant
  | ["withdraw", key] => key.toNat?.map Input.withdraw
  | ["x", key] => key.toNat?.map Input.dropSlot
  | ["clear", key] => key.toNat?.map Input.clearCooldown
  | ["h"] => some (.hold .refs true)
  | ["l"] => some (.hold .refs false)
  | ["hold", key] => key.toNat?.map fun n => .hold (lane n) true
  | ["release", key] => key.toNat?.map fun n => .hold (lane n) false
  | ["t", token] => do
    let token ← token.toNat?
    return .timerFired ⟨token⟩
  | ["timer", key, millis] => do
    let key ← key.toNat?
    let millis ← millis.toNat?
    return .timer key millis
  | ["e", token, stage, "again", replacement, keep] => do
    let token ← token.toNat?
    let stage ← parseStage stage
    let want ← if replacement == "-" then some none else replacement.toNat?.map some
    let keep ← match keep with
      | "keep" => some true
      | "reset" => some false
      | _ => none
    return .answered ⟨token⟩ stage (.again want keep)
  | ["e", token, stage, "n", next] => do
    let token ← token.toNat?
    let stage ← parseStage stage
    let next ← next.toNat?
    return .answered ⟨token⟩ stage (.next next)
  | ["e", token, stage, outcome] => do
    let token ← token.toNat?
    let stage ← parseStage stage
    let outcome ← parseOutcome outcome
    return .answered ⟨token⟩ stage outcome
  | _ => none

private def queuedText (queued : Queued Nat Nat) : String := s!"{queued.key}:{queued.want}"

private def outcomeText : Outcome Nat → String
  | .done => "done"
  | .definite => "definite"
  | other => s!"{repr other}"

private def effectText : Effect Nat Nat → String
  | .send token key want others =>
    let rest := String.intercalate "+" (others.map queuedText)
    s!"send{token.n}:{key}:{want}[{rest}]"
  | .advanced old new key => s!"advance{old.n}/{new.n}:{key}"
  | .cancel token => s!"cancel{token.n}"
  | .startTimer token millis => s!"timer{token.n}:{millis}"
  | .ended key want outcome => s!"end:{key}:{want}:{outcomeText outcome}"
  | .fired token key => s!"fire{token.n}:{key}"

private def runningText (job : Running Nat Nat) : String :=
  let stage := match job.stage with
    | .at n => toString n
    | .committing => "c"
  let lease := if job.expired then "expired" else "live"
  s!"{job.token.n}:{job.key}:{job.want}:{stage}:{lease}:{job.failures}"

private def waitingText (waiting : Waiting Nat) : String :=
  let timer := (waiting.timer.map (fun token => toString token.n)).getD "-"
  let kind := if waiting.cooldown then "cooldown" else "retry"
  s!"{waiting.key}:{timer}:{kind}:{waiting.failures}"

private def observation (actual : Stepped Nat Nat) : String :=
  let effects := String.intercalate "," (actual.effects.toList.map effectText)
  let queue := String.intercalate "," (actual.state.queue.map queuedText)
  let running := String.intercalate "," (actual.state.running.map runningText)
  let waiting := String.intercalate "," (actual.state.waiting.map waitingText)
  let timers := String.intercalate "," (actual.state.timers.map fun (token, key) => s!"{token.n}:{key}")
  s!"E={effects}|Q={queue}|R={running}|W={waiting}|T={timers}|N={actual.state.nextToken}"

private def runEvents (mode commands : String) : Option (Stepped Nat Nat) := do
  let spec ← specFor mode
  let events ← (commands.splitOn ",").mapM parseEvent
  return if mode == "atomic" then initial.stepAll spec events else
    events.foldl (fun stepped event => stepped.andThen (fun state => state.step spec event)) (Stepped.none initial)

private def perform (arg : String) : Option String := do
  match arg.splitOn ";" with
  | [mode, commands] => return observation (← runEvents mode commands)
  | [mode, before, after] =>
    let a ← runEvents mode before
    let b ← runEvents mode after
    return s!"state={decide (a.state = b.state)} effects={decide (a.effects = b.effects)}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    match perform arg with
    | some actual => IO.println actual
    | none => throw (IO.userError s!"Invalid scheduler sequence: {arg}")
