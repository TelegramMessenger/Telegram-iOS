import SyncCore.Refs.Step

open SyncCore SyncCore.Refs

@[noinline, nospecialize]
private def dispatch {α : Type} {Args : Nat → Type} {tag : α → Nat}
    (elim : (i : Nat) → (v : α) → i = tag v → Args i → String)
    (i : Nat) (v : α) (h : tag v = i) (k : Args i) : String :=
  elim i v h.symm k

@[noinline, nospecialize]
private def equal [DecidableEq α] (x y : α) := decide (x = y)

private def keyText (k : Key) : String :=
  let run := dispatch (Args := Kind.ctorElimType (motive := fun _ => String))
    (tag := Kind.ctorIdx) (Kind.ctorElim (motive := fun _ => String))
  let kind := match h : k.kind.ctorIdx with
    | 0 => run 0 k.kind h (PULift.up "reply")
    | 1 => run 1 k.kind h (PULift.up "message")
    | 2 => run 2 k.kind h (PULift.up "story")
    | 3 => run 3 k.kind h (PULift.up "topic")
    | 4 => run 4 k.kind h (PULift.up "emoji")
    | _ => "unknown"
  s!"{kind}/{k.peer}"

private def stageText (s : Stage) : String :=
  let run := dispatch (Args := Stage.ctorElimType (motive := fun _ => String))
    (tag := Stage.ctorIdx) (Stage.ctorElim (motive := fun _ => String))
  match h : s.ctorIdx with
  | 0 => run 0 s h (PULift.up "request")
  | 1 => run 1 s h (PULift.up "commit")
  | _ => "unknown"

private def resultText (r : CommitResult) : String :=
  let run := dispatch (Args := CommitResult.ctorElimType (motive := fun _ => String))
    (tag := CommitResult.ctorIdx) (CommitResult.ctorElim (motive := fun _ => String))
  match h : r.ctorIdx with
  | 0 => run 0 r h (PULift.up "applied")
  | 1 => run 1 r h (PULift.up "tooOld")
  | _ => "unknown"

private def errorText : RequestError → String
  | .definite code reason => s!"{code}/{reason}"
  | .floodWait seconds => s!"flood/{seconds}"
  | .transient => "transient"

private def ids (content : Array Nat) : String :=
  "[" ++ String.intercalate "," (content.toList.map toString) ++ "]"

private def answerText (a : Answer (Array Nat)) : String :=
  let run := dispatch (Args := Answer.ctorElimType (H := Array Nat) (motive := fun _ => String))
    (tag := Answer.ctorIdx) (Answer.ctorElim (H := Array Nat) (motive := fun _ => String))
  match h : a.ctorIdx with
  | 0 => run 0 a h (PULift.up fun xs => s!"found{ids xs}")
  | 1 => run 1 a h (PULift.up fun e => s!"failed:{errorText e}")
  | _ => "unknown"

private def planText (p : Plan (Array Nat)) : String :=
  let run := dispatch (Args := Plan.ctorElimType (H := Array Nat) (motive := fun _ => String))
    (tag := Plan.ctorIdx) (Plan.ctorElim (H := Array Nat) (motive := fun _ => String))
  match h : p.ctorIdx with
  | 0 => run 0 p h (PULift.up fun k g xs => s!"resolve:{keyText k}@{g}{ids xs}")
  | 1 => run 1 p h (PULift.up fun k g e => s!"reject:{keyText k}@{g}:{errorText e}")
  | _ => "unknown"

private def inputText (i : Input (Array Nat)) : String :=
  let run := dispatch (Args := Input.ctorElimType (H := Array Nat) (motive := fun _ => String))
    (tag := Input.ctorIdx) (Input.ctorElim (H := Array Nat) (motive := fun _ => String))
  match h : i.ctorIdx with
  | 0 => run 0 i h (PULift.up fun k g v => s!"want:{keyText k}@{g}:{v}")
  | 1 => run 1 i h (PULift.up fun k => s!"drop:{keyText k}")
  | 2 => run 2 i h (PULift.up fun t a => s!"answer{t.n}:{answerText a}")
  | 3 => run 3 i h (PULift.up fun t r => s!"ack{t.n}:{resultText r}")
  | 4 => run 4 i h (PULift.up fun t => s!"fire{t.n}")
  | _ => "unknown"

private def effectText (e : Effect (Array Nat)) : String :=
  let run := dispatch (Args := Effect.ctorElimType (H := Array Nat) (motive := fun _ => String))
    (tag := Effect.ctorIdx) (Effect.ctorElim (H := Array Nat) (motive := fun _ => String))
  match h : e.ctorIdx with
  | 0 => run 0 e h (PULift.up fun t k r => s!"send{t.n}:{keyText k}@{r.gen}")
  | 1 => run 1 e h (PULift.up fun t p => s!"write{t.n}:{planText p}")
  | 2 => run 2 e h (PULift.up fun t ms => s!"wait{t.n}:{ms}")
  | 3 => run 3 e h (PULift.up fun t => s!"cancel{t.n}")
  | _ => "unknown"

private def scenario (name : String) (n : Nat) : Option (List (Input (Array Nat))) :=
  let reply : Key := ⟨57, .reply⟩
  let msg : Key := ⟨57, .message⟩
  let story : Key := ⟨57, .story⟩
  let topic : Key := ⟨57, .topic⟩
  let emoji : Key := ⟨0, .emoji⟩
  match name with
  | "replay" => some [.wanted reply n true, .answered ⟨0⟩ (.resolved #[4, 2, 4]),
      .wanted reply (n+1) false, .committed ⟨1⟩ .tooOld, .answered ⟨2⟩ (.resolved #[]), .committed ⟨3⟩ .applied]
  | "denied" => some [.wanted topic n false, .answered ⟨0⟩ (.failed (.definite 403 "PRIVATE")),
      .wanted topic (n+1) true, .committed ⟨1⟩ .applied, .answered ⟨2⟩ (.resolved #[13])]
  | "retry" => some [.wanted emoji n true, .answered ⟨0⟩ (.failed (.floodWait 61)), .timerFired ⟨1⟩,
      .answered ⟨2⟩ (.failed .transient), .timerFired ⟨1⟩, .timerFired ⟨3⟩, .dropped emoji]
  | "replace" => some [.wanted story n false, .dropped story, .wanted msg n false,
      .answered ⟨0⟩ (.resolved #[9]), .answered ⟨1⟩ (.resolved #[9]), .dropped msg, .committed ⟨2⟩ .applied]
  | "cancel" => some [.wanted reply 1 false, .wanted msg 2 false, .wanted story 3 false,
      .wanted topic 4 false, .wanted emoji n true, .dropped msg, .dropped story]
  | _ => none

private def traceSteps (xs : List (Input (Array Nat))) : String := Id.run do
  let mut state := initial
  let mut lines := #[]
  for x in xs do
    let next := state.step x
    let output := String.intercalate "+" (next.effects.toList.map effectText)
    let stages := String.intercalate "," (next.state.running.map fun op =>
      s!"{op.token.n}:{stageText op.stage}")
    lines := lines.push s!"{inputText x}>{output}({stages})"
    state := next.state
  let active := state.running.filter fun op => equal op.stage Stage.request
  let committing := state.running.filter fun op => equal op.stage Stage.committing
  return s!"{String.intercalate "|" lines.toList} requests={active.length} commits={committing.length}"

private def observe (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  let xs ← scenario name n
  return traceSteps xs

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
