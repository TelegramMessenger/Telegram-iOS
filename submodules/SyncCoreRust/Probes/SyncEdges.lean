import SyncCore.Sync

open SyncCore

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  (repr value).pretty 100000

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : String :=
  toString (decide (a = b))

private def eventOf : String → Option (Sync.Input Nat)
  | "launch" => some (.account .launched)
  | "open" => some (.channels (.opened ⟨8⟩))
  | "root" => some (.chatList (.wanted ⟨0, ⟨60, 9, 8⟩⟩))
  | "clear" => some (.chatList (.unwanted ⟨0, ⟨60, 9, 8⟩⟩))
  | "history" => some (.history (.wanted .thread ⟨⟨8, some 7, 0⟩, .range 10 30, 12, {}⟩))
  | "topics" => some (.topicList (.wanted ⟨8, none⟩))
  | "read" => some (.readState (.changed ⟨8, some 7⟩ 9))
  | "forget" => some (.readState (.dropped ⟨8, some 7⟩))
  | "story" => some (.outbox (.added ⟨⟨.viewedStories, .peer 8⟩, 9, 9⟩ false))
  | "later" => some (.outbox (.added ⟨⟨.viewedStories, .peer 8⟩, 10, 10⟩ false))
  | "ack" => some (.outbox (.answered ⟨0⟩ (.ok 37)))
  | "other" => some (.outbox (.answered ⟨0⟩ (.ok 38)))
  | "done" => some (.outbox (.committed ⟨1⟩))
  | "chain" => some (.priority .chainStarted)
  | "idle" => some (.priority .idle)
  | "cap" => some (.priority (.timerFired ⟨0⟩))
  | "refs" => some (.refs (.wanted ⟨8, .story⟩ 3 true))
  | "remove" => some (.refs (.dropped ⟨8, .story⟩))
  | "counter" => some (.counters (.readAll ⟨8, some 7, .reaction⟩ 3))
  | "held" => some (.refresh (.launched true))
  | "release" => some (.refresh (.held false))
  | "due" => some (.refresh (.due .appConfiguration))
  | "tick" => some (.refresh (.timerFired ⟨0⟩))
  | _ => none

@[noinline, nospecialize]
private def extract {α : Type} {P : Nat → Type} (idx : α → Nat)
    (f : (n : Nat) → (v : α) → n = idx v → P n → Nat)
    (n : Nat) (v : α) (g : P n) : Nat :=
  if h : n = idx v then f n v h g else panic! "Unexpected domain"

private def inputTag (i : Sync.Input Nat) : Nat :=
  let project := extract Sync.Input.ctorIdx (@Sync.Input.ctorElim Nat (fun _ => Nat))
  match i.ctorIdx with
  | 0 => project 0 i (PULift.up (·.ctorIdx))
  | 1 => project 1 i (PULift.up (·.ctorIdx))
  | 2 => project 2 i (PULift.up (·.ctorIdx))
  | 3 => project 3 i (PULift.up (·.ctorIdx))
  | 4 => project 4 i (PULift.up (·.ctorIdx))
  | 5 => project 5 i (PULift.up (·.ctorIdx))
  | 6 => project 6 i (PULift.up (·.ctorIdx))
  | 7 => project 7 i (PULift.up (·.ctorIdx))
  | 8 => project 8 i (PULift.up (·.ctorIdx))
  | 9 => project 9 i (PULift.up (·.ctorIdx))
  | 10 => project 10 i (PULift.up (·.ctorIdx))
  | _ => panic! "Unknown Input domain"

private def effectTag (e : Sync.Effect Nat) : Nat :=
  let project := extract Sync.Effect.ctorIdx (@Sync.Effect.ctorElim Nat (fun _ => Nat))
  match e.ctorIdx with
  | 0 => project 0 e (PULift.up (·.ctorIdx))
  | 1 => project 1 e (PULift.up (·.ctorIdx))
  | 2 => project 2 e (PULift.up (·.ctorIdx))
  | 3 => project 3 e (PULift.up (·.ctorIdx))
  | 4 => project 4 e (PULift.up (·.ctorIdx))
  | 5 => project 5 e (PULift.up (·.ctorIdx))
  | 6 => project 6 e (PULift.up (·.ctorIdx))
  | 7 => project 7 e (PULift.up (·.ctorIdx))
  | 8 => project 8 e (PULift.up (·.ctorIdx))
  | 9 => project 9 e (PULift.up (·.ctorIdx))
  | 10 => project 10 e (PULift.up (·.ctorIdx))
  | _ => panic! "Unknown Effect domain"

private def runOf (flow : String) : Option (Sync.Stepped Nat × List String) := do
  let inputs ← (flow.splitOn ",").mapM eventOf
  let mut result : Sync.Stepped Nat := ⟨Sync.initial {} {}, #[]⟩
  let mut trace := #[]
  for input in inputs do
    result := result.state.step input
    let out := result.effects.toList.map fun e => s!"{e.ctorIdx}.{effectTag e}"
    trace := trace.push s!"{input.ctorIdx}.{inputTag input}>{String.intercalate "+" out}"
  return (result, trace.toList)

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | ["route", flow] => return String.intercalate ";" (← runOf flow).2
  | ["result", flow] => return render (← runOf flow).1
  | ["effects", flow] => return render (← runOf flow).1.effects
  | ["same", a, b] => return equal (← runOf a).1 (← runOf b).1
  | ["state", a, b] => return equal (← runOf a).1.state (← runOf b).1.state
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
