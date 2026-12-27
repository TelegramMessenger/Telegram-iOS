import SyncCore.Sched.Step

open SyncCore SyncCore.Sched

private def keys (s : String) : Option (List Nat) :=
  if s == "-" then some [] else (s.splitOn ",").mapM String.toNat?

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def parseSpec (text : String) : Option (Spec Nat Nat) := do
  let [order, retry, cancel, failure, limit, lease, delay, cooldown, perKey, keep, persist,
       merge, slotKeys, waitKeys, batchKeys, idleKeys] := text.splitOn "/" | none
  let order : Order ← match order with
    | "old" => some .oldestFirst
    | "new" => some .newestFirst
    | "rank" => some .ranked
    | "table" => some .table
    | _ => none
  let requeue : Requeue ← match retry with
    | "keep" => some .keep
    | "front" => some .front
    | "back" => some .back
    | "shown" => some .backIfShown
    | _ => none
  let cancel : CancelRule ← match cancel with
    | "never" => some .never
    | "replace" => some .onSupersede
    | "preempt" => some .preemptBelow
    | value => value.toNat?.map CancelRule.onUnwant
  let onDefinite : OnDefinite ← match failure with
    | "reject" => some .reject
    | "end" => some .rejectAndEnd
    | "retry" => some .retry
    | value => value.toNat?.map OnDefinite.pause
  let combine : Nat → Nat → Nat ← match merge with
    | "latest" => some fun x _ => x
    | "max" => some max
    | _ => none
  let slots ← keys slotKeys
  let waits ← keys waitKeys
  let batch ← keys batchKeys
  let idle ← keys idleKeys
  let policy : Policy := {
    cls := .refs, group := 0, limit := ← limit.toNat?, perKey := ← flag perKey,
    order, requeue, onDefinite, cancel, delay := ← delay.toNat?, lease := lease.toNat?,
    cooldown := cooldown.toNat?, settle := none, reask := none, period := none }
  return {
    policy := fun k _ => { policy with idleOnly := idle.contains k }
    merge := combine
    rank := fun _ w => w
    keepWants := ← flag keep
    wantsPersist := ← flag persist
    sameSlot := fun a b => slots.contains a && slots.contains b
    sameWait := fun a b => waits.contains a && waits.contains b
    batch := fun k _ _ => if batch.contains k then batch else []
  }

private def outcome (fields : List String) : Option (Outcome Nat) := do
  match fields with
  | ["done"] => return .done
  | ["fail"] => return .transient
  | ["reject"] => return .definite
  | ["commit"] => return .commit
  | ["next", n] => return .next (← n.toNat?)
  | ["again", w, keep] => return .again w.toNat? (← flag keep)
  | _ => none

private def parseEvent (text : String) : Option (Input Nat Nat) := do
  match text.splitOn ":" with
  | ["want", k, w] => return .want (← k.toNat?) (← w.toNat?)
  | ["drop", k] => return .dropSlot (← k.toNat?)
  | ["unwant", k] => return .unwant (← k.toNat?)
  | ["withdraw", k] => return .withdraw (← k.toNat?)
  | ["clear", k] => return .clearCooldown (← k.toNat?)
  | ["hold", b] => return .hold .refs (← flag b)
  | ["timer", k, ms] => return .timer (← k.toNat?) (← ms.toNat?)
  | ["fire", t] => return .timerFired ⟨← t.toNat?⟩
  | "reply" :: t :: phase :: rest =>
    let stage ← if phase == "c" then some Stage.committing else phase.toNat?.map Stage.at
    return .answered ⟨← t.toNat?⟩ stage (← outcome rest)
  | _ => none

private def queuedText (q : Queued Nat Nat) := s!"{q.key}={q.want}"
private def queueText (qs : List (Queued Nat Nat)) := String.intercalate "," (qs.map queuedText)

private def effectText : Effect Nat Nat → String
  | .send t k w others => s!"send:{t.n}:{k}={w}[{queueText others}]"
  | .advanced t u k => s!"advance:{t.n}:{u.n}:{k}"
  | .cancel t => s!"cancel:{t.n}"
  | .startTimer t ms => s!"timer:{t.n}:{ms}"
  | .ended k w .done => s!"done:{k}={w}"
  | .ended k w .definite => s!"reject:{k}={w}"
  | .ended k w o => s!"end:{k}={w}:{reprStr o}"
  | .fired t k => s!"fired:{t.n}:{k}"

private def jobText (r : Running Nat Nat) :=
  let stage := match r.stage with
    | .committing => "c"
    | .at n => toString n
  s!"{r.token.n}:{stage}:{r.failures}:{r.expired}[{queueText r.members}]"

private def waitText (w : Waiting Nat) :=
  s!"{w.key}:{(w.timer.map fun t => toString t.n).getD "-"}:{w.failures}:{w.cooldown}"

@[noinline, nospecialize]
private def invoke (P : Type → Type → Type)
    (f : (K W : Type) → DecidableEq K → Spec K W → State K W → P K W → Stepped K W)
    (spec : Spec Nat Nat) (s : State Nat Nat) (arg : P Nat Nat) : Stepped Nat Nat :=
  f Nat Nat inferInstance spec s arg

@[noinline, nospecialize]
private def inspectKey {α : Type}
    (f : (K W : Type) → DecidableEq K → Spec K W → State K W → K → α)
    (spec : Spec Nat Nat) (s : State Nat Nat) (k : Nat) : α :=
  f Nat Nat inferInstance spec s k

@[noinline, nospecialize]
private def inspectGroup {α : Type}
    (f : (K W : Type) → Spec K W → State K W → Nat → α)
    (spec : Spec Nat Nat) (s : State Nat Nat) (g : Nat) : α :=
  f Nat Nat spec s g

private def transition (spec : Spec Nat Nat) (s : State Nat Nat) (cmd : String) : Option (Stepped Nat Nat) := do
  match cmd.splitOn "/" with
  | ["apply", event] => return invoke Input @State.apply spec s (← parseEvent event)
  | ["start", fuel] => return invoke (fun _ _ => Nat) @State.startAll spec s (← fuel.toNat?)
  | ["atomic", events] => return invoke (fun k w => List (Input k w)) @State.stepAll spec s (← (events.splitOn ",").mapM parseEvent)
  | [event] => return invoke Input @State.step spec s (← parseEvent event)
  | _ => none

private def observe (text : String) : Option String := do
  let header :: commands := text.splitOn ";" | none
  let spec ← parseSpec header
  let mut s : State Nat Nat := initial
  let mut rows := #[]
  for cmd in commands do
    match cmd.splitOn "/" with
    | ["queue"] => rows := rows.push (queueText s.queue)
    | ["jobs"] => rows := rows.push (String.intercalate "," (s.running.map jobText))
    | ["waits"] => rows := rows.push (String.intercalate "," (s.waiting.map waitText))
    | ["next"] => rows := rows.push (((s.nextWant spec).map queuedText).getD "-")
    | ["capacity", group] =>
      let g ← group.toNat?
      rows := rows.push s!"{inspectGroup @State.inFlight spec s g}:{inspectGroup @State.foreground spec s g}:{s.token.n}"
    | ["status", key, want] =>
      let k ← key.toNat?
      let q : Queued Nat Nat := ⟨k, ← want.toNat?⟩
      rows := rows.push s!"{s.queued k}:{inspectKey @State.busy spec s k}:{inspectKey @State.backingOff spec s k}:{inspectKey @State.failuresOf spec s k}:{s.ready spec q}"
    | _ =>
      let next ← transition spec s cmd
      s := next.state
      rows := rows.push (String.intercalate "+" (next.effects.toList.map effectText))
  return String.intercalate ";" rows.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some row := observe arg | throw (IO.userError arg)
    IO.println row
