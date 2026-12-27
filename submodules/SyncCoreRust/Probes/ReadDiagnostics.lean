import SyncCore.ReadState.Step
import SyncCore.TopicList.Step

open SyncCore

private def key : ReadState.Key := ⟨13, some 0⟩
private def hole : TopicList.Hole := ⟨13, some ⟨1800, 42, 0⟩⟩
private def top : TopicList.Hole := ⟨13, none⟩

private def readAnswer : String → Option (ReadState.Answer Nat)
  | "push" => some (.pushed 70)
  | "state" => some (.state 32 81)
  | "changed" => some (.state 32 82)
  | "behind" => some (.state 27 81)
  | "fail" => some (.failed .transient)
  | "deny" => some (.failed (.definite 403 "PRIVATE"))
  | "wait" => some (.failed (.floodWait 9))
  | _ => none

private def topicAnswer : String → Option (TopicList.Answer Nat)
  | "page" => some (.page 71 [6, 2, 6])
  | "changed" => some (.page 72 [6, 2, 6])
  | "reverse" => some (.page 71 [2, 6, 6])
  | "complete" => some (.page 71 [])
  | "stale" => some .stale
  | "fail" => some (.failed .transient)
  | "deny" => some (.failed (.definite 403 "PRIVATE"))
  | _ => none

private def readEvent (text : String) : Option (ReadState.Input Nat) := do
  match text.splitOn "/" with
  | ["read", n] => return .changed key (← n.toNat?)
  | ["check", n] => return .validate key (← n.toNat?)
  | ["chat"] => return .changed ⟨13, none⟩ 30
  | ["drop"] => return .dropped key
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | ["done", t] => return .committed ⟨← t.toNat?⟩ .applied
  | ["stale", t] => return .committed ⟨← t.toNat?⟩ .superseded
  | [name, t] => return .answered ⟨← t.toNat?⟩ (← readAnswer name)
  | _ => none

private def topicEvent (text : String) : Option (TopicList.Input Nat) := do
  match text.splitOn "/" with
  | ["want"] => return .wanted hole
  | ["top"] => return .wanted top
  | ["drop"] => return .unwanted hole
  | ["timer", t] => return .timerFired ⟨← t.toNat?⟩
  | ["done", t] => return .committed ⟨← t.toNat?⟩ .applied
  | ["moved", t] => return .committed ⟨← t.toNat?⟩ .boundaryMoved
  | ["reject", t] => return .confirmFailed ⟨← t.toNat?⟩ (.definite 401 "NO_ACCESS")
  | ["gone", t] => return .confirmed ⟨← t.toNat?⟩ hole [2, 6]
  | ["none", t] => return .confirmed ⟨← t.toNat?⟩ hole []
  | ["wrong", t] => return .confirmed ⟨← t.toNat?⟩ top [2, 6]
  | [name, t] => return .answered ⟨← t.toNat?⟩ (← topicAnswer name)
  | _ => none

private def readFlow (text : String) : Option (ReadState.Stepped Nat) := do
  let events ← (text.splitOn ",").mapM readEvent
  return events.foldl (fun (r : ReadState.Stepped Nat) e => r.andThen (·.step e)) (.none ReadState.initial)

private def topicFlow (text : String) : Option (TopicList.Stepped Nat) := do
  let events ← (text.splitOn ",").mapM topicEvent
  return events.foldl (fun (r : TopicList.Stepped Nat) e => r.andThen (·.step e)) (.none TopicList.initial)

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def same [DecidableEq α] (left right : α) : String :=
  toString (decide (left = right))

private def observe (text : String) : Option String := do
  match text.splitOn ":" with
  | ["ra", s] => return render (← readAnswer s)
  | ["ta", s] => return render (← topicAnswer s)
  | ["ri", s] => return render (← readEvent s)
  | ["ti", s] => return render (← topicEvent s)
  | ["rp", s] =>
    let some (.commit _ plan) := (← readFlow s).effects.back? | none
    return render plan
  | ["tp", s] =>
    let some (.commit _ plan) := (← topicFlow s).effects.back? | none
    return render plan
  | ["read", s] => return render (← readFlow s)
  | ["topic", s] => return render (← topicFlow s)
  | ["read", a, b] => return same (← readFlow a) (← readFlow b)
  | ["topic", a, b] => return same (← topicFlow a) (← topicFlow b)
  | ["rs", a, b] => return same (← readFlow a).state (← readFlow b).state
  | ["ts", a, b] => return same (← topicFlow a).state (← topicFlow b).state
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
