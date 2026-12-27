import SyncCore.Counters.Step

open SyncCore SyncCore.Counters

private def kindOf : String → Option Kind
  | "m" => some .mention
  | "r" => some .reaction
  | "p" => some .pollVote
  | _ => none

private def keyOf (s : String) : Option Key := do
  match s.splitOn "/" with
  | [p, k] => return ⟨← p.toNat?, none, ← kindOf k⟩
  | [p, t, k] => return ⟨← p.toNat?, some (← t.toNat?), ← kindOf k⟩
  | _ => none

private def keysOf (s : String) : Option (List Key) :=
  if s == "-" then some [] else (s.splitOn ",").mapM keyOf

private def requestOf (s : String) : Option Request := do
  match s.splitOn ":" with
  | ["confirm", ks] => return .confirm (← keysOf ks)
  | ["fill", k, a, b] => return .fill (← keyOf k) (← a.toNat?) (← b.toNat?)
  | ["read", k, v] => return .readAll (← keyOf k) (← v.toNat?)
  | _ => none

private def errorOf (s : String) : Option RequestError := do
  match s.splitOn ":" with
  | ["transient"] => return .transient
  | ["flood", n] => return .floodWait (← n.toNat?)
  | ["error", code, why] => return .definite (← code.toNat?) why
  | _ => none

private def answerOf (s : String) : Option (Answer (List Nat)) := do
  match s.splitOn ":" with
  | ["ok", data] => return .answered (← (data.splitOn ",").mapM String.toNat?)
  | _ => return .failed (← errorOf s)

private def resultOf (s : String) : Option CommitResult := do
  match s.splitOn ":" with
  | ["more"] => return .more
  | ["done", again, ended] => return .done (← keysOf again) (← keysOf ended)
  | _ => none

private def planOf (s : String) : Option (Plan (List Nat)) := do
  let [req, answer] := s.splitOn "=" | none
  let r ← requestOf req
  match ← answerOf answer with
  | .answered data => return r.plan data
  | .failed e => return .rejected r e

private def inputOf (s : String) : Option (Input (List Nat)) := do
  match s.splitOn ":" with
  | ["visible", ks] => return .visible (← keysOf ks)
  | ["stats", k, "1"] => return .stats (← keyOf k) true
  | ["stats", k, "0"] => return .stats (← keyOf k) false
  | ["jump", k, lo, hi] => return .jump (← keyOf k) (← lo.toNat?) (← hi.toNat?)
  | ["read", k, v] => return .readAll (← keyOf k) (← v.toNat?)
  | "answer" :: t :: xs => return .answered ⟨← t.toNat?⟩ (← answerOf (String.intercalate ":" xs))
  | "commit" :: t :: xs => return .committed ⟨← t.toNat?⟩ (← resultOf (String.intercalate ":" xs))
  | ["fire", t] => return .timerFired ⟨← t.toNat?⟩
  | _ => none

private def effectOf (s : String) : Option (Effect (List Nat)) := do
  match s.splitOn ":" with
  | "send" :: t :: xs => return .send ⟨← t.toNat?⟩ (← requestOf (String.intercalate ":" xs))
  | "write" :: t :: xs => return .commit ⟨← t.toNat?⟩ (← planOf (String.intercalate ":" xs))
  | ["timer", t, ms] => return .startTimer ⟨← t.toNat?⟩ (← ms.toNat?)
  | ["cancel", t] => return .cancel ⟨← t.toNat?⟩
  | _ => none

@[noinline, nospecialize]
private def compareParsed {α : Type} [DecidableEq α] (parse : String → Option α)
    (a b : String) : Option String := do
  return toString (decide ((← parse a) = (← parse b)))

private def checkFlow (rows : List String) : Option String := do
  let mut state := initial
  let mut i := 0
  for row in rows do
    let [action, expected] := row.splitOn ">" | none
    let next := state.step (← inputOf action)
    let effects ← if expected == "-" then some [] else (expected.splitOn "+").mapM effectOf
    if next.effects.toList ≠ effects then return s!"step {i}: {repr next.effects}"
    state := next.state
    i := i + 1
  return s!"ok:{i}"

private def observe (s : String) : Option String := do
  match s.splitOn "|" with
  | ["key", a, b] => compareParsed keyOf a b
  | ["request", a, b] => compareParsed requestOf a b
  | ["answer", a, b] => compareParsed answerOf a b
  | ["plan", a, b] => compareParsed planOf a b
  | ["result", a, b] => compareParsed resultOf a b
  | ["input", a, b] => compareParsed inputOf a b
  | ["effect", a, b] => compareParsed effectOf a b
  | "flow" :: rows => checkFlow rows
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
