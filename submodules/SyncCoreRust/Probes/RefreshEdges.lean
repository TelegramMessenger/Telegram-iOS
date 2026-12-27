import SyncCore.Refresh.Host

open SyncCore.Refresh

@[noinline, nospecialize]
private def extract {α β : Type} [Inhabited β] {P : Nat → Type} (idx : α → Nat)
    (f : (n : Nat) → (v : α) → n = idx v → P n → β)
    (n : Nat) (v : α) (g : P n) : β :=
  if h : n = idx v then f n v h g else default

@[noinline, nospecialize]
private def same [DecidableEq α] (a b : α) : Bool := decide (a = b)

private def entryAt (index : String) : Option Entry := do
  return ← Entry.all[← index.toNat?]?

private def entryLabel (entry : Entry) : String :=
  match entry.ctorIdx with
  | 10 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 10 entry <| PULift.up "bots"
  | 12 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 12 entry <| PULift.up "reactions"
  | 15 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 15 entry <| PULift.up "statuses"
  | 36 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 36 entry <| PULift.up "sounds"
  | 41 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 41 entry <| PULift.up "game"
  | 42 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 42 entry <| PULift.up "styles"
  | 45 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 45 entry <| PULift.up "browser"
  | 47 => extract Entry.ctorIdx (@Entry.ctorElim (fun _ => String)) 47 entry <| PULift.up "theme"
  | n => toString n

private def eventOf (s : String) : Option Input := do
  match s.splitOn "/" with
  | ["launch"] => return .launched false
  | ["heldLaunch"] => return .launched true
  | ["due", n] => return .due (← entryAt n)
  | ["reset"] => return .sessionReset
  | ["hold"] => return .held true
  | ["release"] => return .held false
  | ["answer", t] => return .answered ⟨← t.toNat?⟩ none
  | ["answer", t, ms] => return .answered ⟨← t.toNat?⟩ (some (← ms.toNat?))
  | ["fail", t] => return .failed ⟨← t.toNat?⟩
  | ["tick", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def inputText (i : Input) : String :=
  match i.ctorIdx with
  | 0 => extract Input.ctorIdx (@Input.ctorElim (fun _ => String)) 0 i <| PULift.up fun held => s!"launch/{held}"
  | 1 => extract Input.ctorIdx (@Input.ctorElim (fun _ => String)) 1 i <| PULift.up fun e => s!"due/{entryLabel e}"
  | 2 => extract Input.ctorIdx (@Input.ctorElim (fun _ => String)) 2 i <| PULift.up "reset"
  | 3 => extract Input.ctorIdx (@Input.ctorElim (fun _ => String)) 3 i <| PULift.up fun on => s!"hold/{on}"
  | 4 => extract Input.ctorIdx (@Input.ctorElim (fun _ => String)) 4 i <| PULift.up fun t ms =>
    s!"ok/{t.n}/{(ms.map toString).getD "-"}"
  | 5 => extract Input.ctorIdx (@Input.ctorElim (fun _ => String)) 5 i <| PULift.up fun t => s!"fail/{t.n}"
  | 6 => extract Input.ctorIdx (@Input.ctorElim (fun _ => String)) 6 i <| PULift.up fun t => s!"tick/{t.n}"
  | _ => panic! "Unknown refresh input"

private def effectText (e : Effect) : String :=
  match e.ctorIdx with
  | 0 => extract Effect.ctorIdx (@Effect.ctorElim (fun _ => String)) 0 e <| PULift.up fun t entry hash =>
    s!"send/{t.n}/{entryLabel entry}/{hash}"
  | 1 => extract Effect.ctorIdx (@Effect.ctorElim (fun _ => String)) 1 e <| PULift.up fun t ms => s!"timer/{t.n}/{ms}"
  | _ => panic! "Unknown refresh effect"

private def runOf (start flow : String) : Option (Stepped × List String) := do
  let initialState ← if start == "cold" then some Host.refreshInitial else do
    let nextToken ← start.toNat?
    some { Host.refreshInitial with held := false, launched := true, nextToken }
  let mut result := Stepped.none initialState
  let mut trace := #[]
  for i in ← (flow.splitOn ",").mapM eventOf do
    result := result.state.step i
    let output := String.intercalate "+" (result.effects.toList.map effectText)
    trace := trace.push (inputText i ++ ">" ++ output)
  return (result, trace.toList)

private def observe (s : String) : Option String := do
  match s.splitOn ":" with
  | ["route", start, flow] =>
    let (result, lines) ← runOf start flow
    let state := result.state
    return s!"{String.intercalate ";" lines}|{state.active}/{state.inFlight}/{state.nextToken}"
  | ["lookup", start, flow, token] =>
    let state := (← runOf start flow).1.state
    let t : SyncCore.Token := ⟨← token.toNat?⟩
    return String.intercalate "/" ([state.running? t, state.expiring? t, state.timed? t].map fun x =>
      (x.map entryLabel).getD "-")
  | ["state", a, b] => return toString (same (← runOf "0" a).1.state (← runOf "0" b).1.state)
  | ["result", a, b] => return toString (same (← runOf "0" a).1 (← runOf "0" b).1)
  | ["identity", n] =>
    let entry ← entryAt n
    let stepped := Host.refreshInitial.step (.due entry)
    let selected := stepped.state.entries.filter (·.due)
    let identical := stepped.state.entries.filter fun e => same e.entry entry
    return s!"{entry.ctorIdx}/{selected.length}/{identical.length}/{stepped.effects.size}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := observe arg | throw (IO.userError arg)
    IO.println output
