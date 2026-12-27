import SyncCore.ReadState.Step

open SyncCore SyncCore.ReadState

@[noinline, nospecialize]
private def extract {α : Type} {P : Nat → Type} (idx : α → Nat)
    (project : (n : Nat) → (value : α) → n = idx value → P n → String)
    (n : Nat) (value : α) (reader : P n) : String :=
  if h : n = idx value then project n value h reader else "wrong-variant"

@[noinline, nospecialize]
private def apply (f : α → β → γ) (a : α) (b : β) : γ := f a b

@[noinline, nospecialize]
private def equal [DecidableEq α] (left right : α) : Bool := decide (left = right)

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def keyOf (text : String) : Option Key := do
  match text.splitOn "/" with
  | [p] => return ⟨← p.toNat?, none⟩
  | [p, t] => return ⟨← p.toNat?, some (← t.toNat?)⟩
  | _ => none

private def inputOf (text : String) : Option (Input String) := do
  match text.splitOn ":" with
  | ["read", k, n] => return .changed (← keyOf k) (← n.toNat?)
  | ["check", k, n] => return .validate (← keyOf k) (← n.toNat?)
  | ["drop", k] => return .dropped (← keyOf k)
  | ["ack", t, payload] => return .answered ⟨← t.toNat?⟩ (.pushed payload)
  | ["state", t, n, payload] => return .answered ⟨← t.toNat?⟩ (.state (← n.toNat?) payload)
  | ["deny", t, code, reason] => return .answered ⟨← t.toNat?⟩ (.failed (.definite (← code.toNat?) reason))
  | ["flood", t, n] => return .answered ⟨← t.toNat?⟩ (.failed (.floodWait (← n.toNat?)))
  | ["fail", t] => return .answered ⟨← t.toNat?⟩ (.failed .transient)
  | ["done", t] => return .committed ⟨← t.toNat?⟩ .applied
  | ["stale", t] => return .committed ⟨← t.toNat?⟩ .superseded
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def keyText (k : Key) : String :=
  s!"{k.peer}/{(k.thread.map toString).getD "-"}"

private def errorText (error : RequestError) : String :=
  let project := extract RequestError.ctorIdx (@RequestError.ctorElim (fun _ => String))
  match error.ctorIdx with
  | 0 => project 0 error (PULift.up "transient")
  | 1 => project 1 error (PULift.up fun seconds => s!"flood/{seconds}")
  | _ => project 2 error (PULift.up fun code reason => s!"definite/{code}/{reason}")

private def answerText (answer : Answer String) : String :=
  let project := extract Answer.ctorIdx (@Answer.ctorElim String (fun _ => String))
  match answer.ctorIdx with
  | 0 => project 0 answer (PULift.up fun value => s!"ack/{value}")
  | 1 => project 1 answer (PULift.up fun mark content => s!"state/{mark}/{content}")
  | _ => project 2 answer (PULift.up errorText)

private def commitText (result : CommitResult) : String :=
  let project := extract CommitResult.ctorIdx (@CommitResult.ctorElim (fun _ => String))
  if result.ctorIdx == 0 then project 0 result (PULift.up "applied")
  else project 1 result (PULift.up "superseded")

private def inputText (input : Input String) : String :=
  let project := extract Input.ctorIdx (@Input.ctorElim String (fun _ => String))
  match input.ctorIdx with
  | 0 => project 0 input (PULift.up fun k mark => s!"read/{keyText k}/{mark}")
  | 1 => project 1 input (PULift.up fun k mark => s!"check/{keyText k}/{mark}")
  | 2 => project 2 input (PULift.up fun k => s!"drop/{keyText k}")
  | 3 => project 3 input (PULift.up fun t result => s!"answer/{t.n}/{answerText result}")
  | 4 => project 4 input (PULift.up fun t result => s!"commit/{t.n}/{commitText result}")
  | _ => project 5 input (PULift.up fun t => s!"timer/{t.n}")

private def requestText (request : Request) : String :=
  let project := extract Request.ctorIdx (@Request.ctorElim (fun _ => String))
  if request.ctorIdx == 0 then project 0 request (PULift.up fun mark => s!"push/{mark}")
  else project 1 request (PULift.up "validate")

private def planText (plan : Plan String) : String :=
  let project := extract Plan.ctorIdx (@Plan.ctorElim String (fun _ => String))
  match plan.ctorIdx with
  | 0 => project 0 plan (PULift.up fun k mark value => s!"pushed/{keyText k}/{mark}/{value}")
  | 1 => project 1 plan (PULift.up fun k mark value => s!"validated/{keyText k}/{mark}/{value}")
  | _ => project 2 plan (PULift.up fun k mark error => s!"rejected/{keyText k}/{mark}/{errorText error}")

private def effectText (effect : Effect String) : String :=
  let project := extract Effect.ctorIdx (@Effect.ctorElim String (fun _ => String))
  match effect.ctorIdx with
  | 0 => project 0 effect (PULift.up fun t k r => s!"send/{t.n}/{keyText k}/{requestText r}")
  | 1 => project 1 effect (PULift.up fun t plan => s!"commit/{t.n}/{planText plan}")
  | 2 => project 2 effect (PULift.up fun t ms => s!"delay/{t.n}/{ms}")
  | _ => project 3 effect (PULift.up fun t => s!"cancel/{t.n}")

private def stageText (stage : Stage) : String :=
  let project := extract Stage.ctorIdx (@Stage.ctorElim (fun _ => String))
  if stage.ctorIdx == 0 then project 0 stage (PULift.up "r")
  else project 1 stage (PULift.up "c")

private def wantText (w : Want) : String :=
  s!"{keyText w.key}/{w.mark}/{if w.push then "p" else "v"}"

private def opText (op : Op) : String :=
  s!"{op.token.n}/{wantText op.want}/{stageText op.stage}/{op.failures}"

private def waitingText (w : Waiting) : String :=
  s!"{keyText w.key}/{(w.timer.map (fun t => toString t.n)).getD "-"}/{w.failures}"

private def snapshot (s : State) : String :=
  let ws := String.intercalate "," (s.wanted.map wantText)
  let rs := String.intercalate "," (s.running.map opText)
  let ts := String.intercalate "," (s.waiting.map waitingText)
  s!"W[{ws}] R[{rs}] T[{ts}] N{s.token.n}"

private def effectsText (es : Array (Effect String)) : String :=
  if es.isEmpty then "-" else String.intercalate "+" (es.toList.map effectText)

private def replay (script : String) : Option (List (Input String × Stepped String)) := do
  let inputs ← (script.splitOn ",").mapM inputOf
  let mut state := initial
  let mut results := #[]
  for input in inputs do
    let next := apply State.step state input
    results := results.push (input, next)
    state := next.state
  return results.toList

private def stateAndEffects (script : String) : Option (Stepped String) := do
  let steps ← replay script
  let some (_, last) := steps.getLast? | none
  return { last with effects := steps.foldl (fun es step => es ++ step.2.effects) #[] }

private def observe (arg : String) : Option String := do
  match arg.splitOn "|" with
  | ["dispatch", script] =>
    let steps ← replay script
    return String.intercalate ";" (steps.map fun (input, result) => s!"{inputText input}>{effectsText result.effects}")
  | ["trace", script] =>
    let steps ← replay script
    return String.intercalate " | " (steps.map fun (_, result) => s!"{effectsText result.effects} {snapshot result.state}")
  | ["tail", script] =>
    let some (_, result) := (← replay script).getLast? | none
    return s!"{effectsText result.effects} {snapshot result.state}"
  | ["repr", script] =>
    let some (_, result) := (← replay script).getLast? | none
    return render result
  | ["eq", a, b] =>
    let left ← stateAndEffects a
    let right ← stateAndEffects b
    return s!"{equal left.state right.state}/{equal left right}"
  | ["variants"] =>
    let stage : Stage := .request
    let result : CommitResult := .applied
    return render [equal stage .request, equal stage .committing, equal Stage.committing .request,
      equal Stage.committing .committing, equal result .applied, equal result .superseded,
      equal CommitResult.superseded .applied, equal CommitResult.superseded .superseded]
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observation := observe arg | throw (IO.userError arg)
    IO.println observation
