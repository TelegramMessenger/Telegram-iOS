import SyncCore.Sched.Step

open SyncCore SyncCore.Sched

private def flag : String → Option Bool
  | "0" => some false
  | "1" => some true
  | _ => none

private def classOf : String → Option Class
  | "refs" => some .refs
  | "visible" => some .visible
  | "background" => some .background
  | "catchUp" => some .catchUp
  | "edit" => some .edit
  | "pull" => some .pull
  | _ => none

private def pairs (value : String) : Option (List (Nat × Nat)) :=
  if value == "-" then some [] else
    (value.splitOn ",").mapM fun item => do
      let [a, b] := item.splitOn ":" | none
      return (← a.toNat?, ← b.toNat?)

private def policyOfText (value : String) : Option Policy := do
  let [cls, group, limit, perKey, order, requeue, cancel, idle, cooldown] := value.splitOn "/" | none
  let order : Order ← match order with
    | "old" => some .oldestFirst
    | "rank" => some .ranked
    | _ => none
  let requeue : Requeue ← match requeue with
    | "back" => some .back
    | "shown" => some .backIfShown
    | _ => none
  let cancel : CancelRule ← match cancel with
    | "never" => some .never
    | "replace" => some .onSupersede
    | "preempt" => some .preemptBelow
    | value => value.toNat?.map CancelRule.onUnwant
  let cooldown ← if cooldown == "-" then some none else some <$> cooldown.toNat?
  return { cls := ← classOf cls, group := ← group.toNat?, limit := ← limit.toNat?,
           perKey := ← flag perKey, order, requeue, onDefinite := .reject, cancel, delay := 0,
           idleOnly := ← flag idle, cooldown, settle := none, lease := none, reask := none, period := none }

private def specOf (config base overrides slots waits batches : String) : Option (Spec Nat Nat) := do
  let [keep, persist, merge] := config.splitOn "/" | none
  let base ← policyOfText base
  let policies ← if overrides == "-" then some [] else
    (overrides.splitOn ",").mapM fun row => do
      let [key, text] := row.splitOn "=" | none
      return (← key.toNat?, ← policyOfText text)
  let slotPairs ← pairs slots
  let waitPairs ← pairs waits
  let batchPairs ← pairs batches
  let merge : Nat → Nat → Nat ← match merge with
    | "latest" => some fun new _ => new
    | "max" => some max
    | _ => none
  return {
    policy := fun k _ => (policies.lookup k).getD base
    merge
    rank := fun _ want => want
    keepWants := ← flag keep
    wantsPersist := ← flag persist
    sameSlot := fun a b => slotPairs.contains (a, b)
    sameWait := fun a b => waitPairs.contains (a, b)
    batch := fun k _ _ => batchPairs.filterMap fun (a, b) => if a == k then some b else none
  }

private def eventOf (text : String) : Option (Input Nat Nat) := do
  match text.splitOn ":" with
  | ["want", k, w] => return .want (← k.toNat?) (← w.toNat?)
  | ["unwant", k] => return .unwant (← k.toNat?)
  | ["withdraw", k] => return .withdraw (← k.toNat?)
  | ["drop", k] => return .dropSlot (← k.toNat?)
  | ["hold", cls, on] => return .hold (← classOf cls) (← flag on)
  | ["fire", t] => return .timerFired ⟨← t.toNat?⟩
  | ["reply", t, stage, result] =>
    let stage ← if stage == "c" then some Stage.committing else stage.toNat?.map Stage.at
    let result : Outcome Nat ← match result with
      | "done" => some .done
      | "fail" => some .transient
      | "commit" => some .commit
      | "reject" => some .definite
      | _ => none
    return .answered ⟨← t.toNat?⟩ stage result
  | _ => none

private def queueText (xs : List (Queued Nat Nat)) : String :=
  String.intercalate "," (xs.map fun x => s!"{x.key}={x.want}")

private def effectText : Effect Nat Nat → String
  | .send t k w others => s!"send:{t.n}:{k}={w}[{queueText others}]"
  | .advanced old new k => s!"advance:{old.n}:{new.n}:{k}"
  | .cancel t => s!"cancel:{t.n}"
  | .startTimer t delay => s!"timer:{t.n}:{delay}"
  | .ended k w .done => s!"done:{k}={w}"
  | .ended k w .definite => s!"reject:{k}={w}"
  | .ended k w o => s!"end:{k}={w}:{reprStr o}"
  | .fired t k => s!"fired:{t.n}:{k}"

private def jobText (r : Running Nat Nat) : String :=
  let stage := match r.stage with
    | .at n => toString n
    | .committing => "c"
  s!"{r.token.n}:{stage}:{r.failures}:{r.expired}[{queueText r.members}]"

private def waitText (w : Waiting Nat) : String :=
  s!"{w.key}:{(w.timer.map fun t => toString t.n).getD "-"}:{w.failures}:{w.cooldown}"

@[noinline, nospecialize]
private def invoke (P : Type → Type → Type)
    (f : (K W : Type) → DecidableEq K → Spec K W → State K W → P K W → Stepped K W)
    (spec : Spec Nat Nat) (s : State Nat Nat) (arg : P Nat Nat) : Stepped Nat Nat :=
  f Nat Nat inferInstance spec s arg

@[noinline, nospecialize]
private def inspect (P : Type → Type → Type) {R : Type}
    (f : (K W : Type) → DecidableEq K → Spec K W → State K W → P K W → R)
    (spec : Spec Nat Nat) (s : State Nat Nat) (arg : P Nat Nat) : R :=
  f Nat Nat inferInstance spec s arg

@[noinline, nospecialize]
private def groupValue {R : Type}
    (f : (K W : Type) → Spec K W → State K W → Nat → R)
    (spec : Spec Nat Nat) (s : State Nat Nat) (group : Nat) : R :=
  f Nat Nat spec s group

private def observe (text : String) : Option String := do
  let config :: base :: overrides :: slots :: waits :: batches :: commands := text.splitOn ";" | none
  let spec ← specOf config base overrides slots waits batches
  let mut s : State Nat Nat := initial
  let mut rows := #[]
  for cmd in commands do
    match cmd.splitOn "/" with
    | ["queue"] => rows := rows.push (queueText s.queue)
    | ["jobs"] => rows := rows.push (String.intercalate "," (s.running.map jobText))
    | ["waits"] => rows := rows.push (String.intercalate "," (s.waiting.map waitText))
    | ["capacity", group] =>
      let g ← group.toNat?
      rows := rows.push s!"{groupValue @State.inFlight spec s g}:{groupValue @State.foreground spec s g}:{s.nextToken}"
    | ["status", key, want] =>
      let k ← key.toNat?
      let q : Queued Nat Nat := ⟨k, ← want.toNat?⟩
      rows := rows.push s!"{s.queued k}:{inspect (fun k _ => k) @State.busy spec s k}:{inspect (fun k _ => k) @State.backingOff spec s k}:{inspect (fun k _ => k) @State.failuresOf spec s k}:{inspect Queued @State.ready spec s q}"
    | _ =>
      let step ← match cmd.splitOn "/" with
        | ["apply", event] => some (invoke Input @State.apply spec s (← eventOf event))
        | ["atomic", events] =>
          some (invoke (fun k w => List (Input k w)) @State.stepAll spec s (← (events.splitOn ",").mapM eventOf))
        | [event] => some (invoke Input @State.step spec s (← eventOf event))
        | _ => none
      s := step.state
      rows := rows.push (String.intercalate "+" (step.effects.toList.map effectText))
  return String.intercalate ";" rows.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some row := observe arg | throw (IO.userError arg)
    IO.println row
