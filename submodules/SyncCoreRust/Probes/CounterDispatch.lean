import SyncCore.Counters.Step

open SyncCore.Counters

@[noinline, nospecialize]
private def extract {α β : Type} [Inhabited β] {P : Nat → Type} (idx : α → Nat)
    (f : (n : Nat) → (v : α) → n = idx v → P n → β)
    (n : Nat) (v : α) (g : P n) : β :=
  if h : n = idx v then f n v h g else default

@[noinline, nospecialize]
private def same [DecidableEq α] (x y : α) := decide (x = y)

@[noinline, nospecialize]
private def diagnostic [Repr α] (x : α) := (repr x).pretty 100000

private def keyOf : String → Option Key
  | "m" => some ⟨7, some 8, .mention⟩
  | "r" => some ⟨7, some 8, .reaction⟩
  | "p" => some ⟨7, some 8, .pollVote⟩
  | "c" => some ⟨7, none, .reaction⟩
  | _ => none

private def keyText (k : Key) : String :=
  let name := match k.kind.ctorIdx with
    | 0 => extract Kind.ctorIdx (@Kind.ctorElim (fun _ => String)) 0 k.kind <| PULift.up "m"
    | 1 => extract Kind.ctorIdx (@Kind.ctorElim (fun _ => String)) 1 k.kind <| PULift.up "r"
    | _ => extract Kind.ctorIdx (@Kind.ctorElim (fun _ => String)) 2 k.kind <| PULift.up "p"
  s!"{k.peer}.{(k.thread.map toString).getD "-"}.{name}"

private def keysText (keys : List Key) := String.intercalate "," (keys.map keyText)

private def requestText (r : Request) : String :=
  match r.ctorIdx with
  | 0 => extract Request.ctorIdx (@Request.ctorElim (fun _ => String)) 0 r <| PULift.up fun keys => s!"confirm[{keysText keys}]"
  | 1 => extract Request.ctorIdx (@Request.ctorElim (fun _ => String)) 1 r <| PULift.up fun k l h => s!"fill/{keyText k}/{l}-{h}"
  | _ => extract Request.ctorIdx (@Request.ctorElim (fun _ => String)) 2 r <| PULift.up fun k v => s!"read/{keyText k}/{v}"

private def planText (p : Plan Nat) : String :=
  match p.ctorIdx with
  | 0 => extract Plan.ctorIdx (@Plan.ctorElim Nat (fun _ => String)) 0 p <| PULift.up fun keys value => s!"confirmed[{keysText keys}]/{value}"
  | 1 => extract Plan.ctorIdx (@Plan.ctorElim Nat (fun _ => String)) 1 p <| PULift.up fun k l h value => s!"filled/{keyText k}/{l}-{h}/{value}"
  | 2 => extract Plan.ctorIdx (@Plan.ctorElim Nat (fun _ => String)) 2 p <| PULift.up fun k v value => s!"read/{keyText k}/{v}/{value}"
  | _ => extract Plan.ctorIdx (@Plan.ctorElim Nat (fun _ => String)) 3 p <| PULift.up fun r err => s!"reject/{requestText r}/{diagnostic err}"

private def answerText (a : Answer Nat) : String :=
  match a.ctorIdx with
  | 0 => extract Answer.ctorIdx (@Answer.ctorElim Nat (fun _ => String)) 0 a <| PULift.up fun value => s!"ok/{value}"
  | _ => extract Answer.ctorIdx (@Answer.ctorElim Nat (fun _ => String)) 1 a <| PULift.up fun err => diagnostic err

private def resultText (r : CommitResult) : String :=
  match r.ctorIdx with
  | 0 => extract CommitResult.ctorIdx (@CommitResult.ctorElim (fun _ => String)) 0 r <| PULift.up fun again ended =>
    s!"again[{keysText again}]/ended[{keysText ended}]"
  | _ => extract CommitResult.ctorIdx (@CommitResult.ctorElim (fun _ => String)) 1 r <| PULift.up "more"

private def inputText (i : Input Nat) : String :=
  match i.ctorIdx with
  | 0 => extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 0 i <| PULift.up fun ks => s!"show[{keysText ks}]"
  | 1 => extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 1 i <| PULift.up fun k b => s!"stats/{keyText k}/{b}"
  | 2 => extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 2 i <| PULift.up fun k l h => s!"jump/{keyText k}/{l}-{h}"
  | 3 => extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 3 i <| PULift.up fun k v => s!"read/{keyText k}/{v}"
  | 4 => extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 4 i <| PULift.up fun t a => s!"reply/{t.n}/{answerText a}"
  | 5 => extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 5 i <| PULift.up fun t r => s!"done/{t.n}/{resultText r}"
  | _ => extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 6 i <| PULift.up fun t => s!"tick/{t.n}"

private def effectText (e : Effect Nat) : String :=
  match e.ctorIdx with
  | 0 => extract Effect.ctorIdx (@Effect.ctorElim Nat (fun _ => String)) 0 e <| PULift.up fun t r => s!"send/{t.n}/{requestText r}"
  | 1 => extract Effect.ctorIdx (@Effect.ctorElim Nat (fun _ => String)) 1 e <| PULift.up fun t p => s!"commit/{t.n}/{planText p}"
  | 2 => extract Effect.ctorIdx (@Effect.ctorElim Nat (fun _ => String)) 2 e <| PULift.up fun t ms => s!"timer/{t.n}/{ms}"
  | _ => extract Effect.ctorIdx (@Effect.ctorElim Nat (fun _ => String)) 3 e <| PULift.up fun t => s!"cancel/{t.n}"

private def slotText (s : Slot) : String :=
  match s.ctorIdx with
  | 0 => extract Slot.ctorIdx (@Slot.ctorElim (fun _ => String)) 0 s <| PULift.up fun k => s!"C{keyText k}"
  | 1 => extract Slot.ctorIdx (@Slot.ctorElim (fun _ => String)) 1 s <| PULift.up fun k => s!"F{keyText k}"
  | _ => extract Slot.ctorIdx (@Slot.ctorElim (fun _ => String)) 2 s <| PULift.up fun k => s!"R{keyText k}"

private def wantText (w : Want) : String :=
  let payload := match w.ctorIdx with
    | 0 => extract Want.ctorIdx (@Want.ctorElim (fun _ => String)) 0 w <| PULift.up fun k => if k.thread.isSome then "/topic" else "/chat"
    | 1 => extract Want.ctorIdx (@Want.ctorElim (fun _ => String)) 1 w <| PULift.up fun _ l h => s!"/{l}-{h}"
    | _ => extract Want.ctorIdx (@Want.ctorElim (fun _ => String)) 2 w <| PULift.up fun _ v => s!"/{v}"
  slotText w.slot ++ payload

private def opText (o : Op) : String :=
  let phase := match o.stage.ctorIdx with
    | 0 => extract Stage.ctorIdx (@Stage.ctorElim (fun _ => String)) 0 o.stage <| PULift.up "request"
    | _ => extract Stage.ctorIdx (@Stage.ctorElim (fun _ => String)) 1 o.stage <| PULift.up "commit"
  s!"{phase}/{o.token.n}/{o.failures}/{requestText o.request}"

private def keysOf (s : String) : Option (List Key) :=
  if s == "-" then some [] else (s.splitOn ".").mapM keyOf

private def eventOf (s : String) : Option (Input Nat) := do
  match s.splitOn "/" with
  | ["show", ids] => return .visible (← keysOf ids)
  | ["stats", k, b] => return .stats (← keyOf k) (b == "1")
  | ["fill", k, l, h] => return .jump (← keyOf k) (← l.toNat?) (← h.toNat?)
  | ["read", k, v] => return .readAll (← keyOf k) (← v.toNat?)
  | ["ok", t, x] => return .answered ⟨← t.toNat?⟩ (.answered (← x.toNat?))
  | ["fail", t] => return .answered ⟨← t.toNat?⟩ (.failed .transient)
  | ["deny", t] => return .answered ⟨← t.toNat?⟩ (.failed (.definite 400 "BAD"))
  | ["done", t, again, ended] => return .committed ⟨← t.toNat?⟩ (.done (← keysOf again) (← keysOf ended))
  | ["more", t] => return .committed ⟨← t.toNat?⟩ .more
  | ["tick", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def observe (s : String) : Option String := do
  if let ["kind", a, b] := s.splitOn ":" then
    return toString (same (← keyOf a).kind (← keyOf b).kind)
  let [mode, flow] := s.splitOn ":" | none
  let mut state := initial
  let mut lines := #[]
  for i in ← (flow.splitOn ",").mapM eventOf do
    let step := state.step i
    state := step.state
    lines := lines.push (inputText i ++ ">" ++ String.intercalate "+" (step.effects.toList.map effectText))
  match mode with
  | "trace" => return String.intercalate ";" lines.toList
  | "state" => return diagnostic state
  | "queues" => return String.intercalate "|" [String.intercalate ";" (state.wanted.map wantText),
      String.intercalate ";" (state.running.map opText),
      String.intercalate ";" (state.waiting.map fun w => s!"{slotText w.slot}/{w.failures}/{(w.timer.map fun t => toString t.n).getD "-"}")]
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := observe arg | throw (IO.userError arg)
    IO.println output
