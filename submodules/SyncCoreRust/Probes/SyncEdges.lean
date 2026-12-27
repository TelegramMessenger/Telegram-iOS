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

private def inputTag (i : Sync.Input Nat) : Nat :=
  match h : i.ctorIdx with
  | 0 => Sync.Input.account.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 1 => Sync.Input.channels.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 2 => Sync.Input.chatList.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 3 => Sync.Input.history.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 4 => Sync.Input.topicList.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 5 => Sync.Input.readState.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 6 => Sync.Input.outbox.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 7 => Sync.Input.priority.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 8 => Sync.Input.refs.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 9 => Sync.Input.counters.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | 10 => Sync.Input.refresh.elim (motive := fun _ => Nat) i h (·.ctorIdx)
  | _ => panic! "Unknown Input domain"

private def effectTag (e : Sync.Effect Nat) : Nat :=
  match h : e.ctorIdx with
  | 0 => Sync.Effect.account.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 1 => Sync.Effect.channels.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 2 => Sync.Effect.chatList.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 3 => Sync.Effect.history.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 4 => Sync.Effect.topicList.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 5 => Sync.Effect.readState.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 6 => Sync.Effect.outbox.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 7 => Sync.Effect.priority.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 8 => Sync.Effect.refs.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 9 => Sync.Effect.counters.elim (motive := fun _ => Nat) e h (·.ctorIdx)
  | 10 => Sync.Effect.refresh.elim (motive := fun _ => Nat) e h (·.ctorIdx)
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
