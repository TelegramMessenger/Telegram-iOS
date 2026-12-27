import SyncCore.Index.Host

open SyncCore.Index

private def parseList (parse : String → Option α) (text : String) : Option (List α) :=
  if text == "-" then some [] else (text.splitOn ",").mapM parse

private def ids (s : String) : Option (List Nat) :=
  if s == "-" then some [] else (s.splitOn "+").mapM String.toNat?

private def item (s : String) : Option Item := do
  let [n, held, thread, tags, custom] := s.splitOn ":" | none
  let stored ← match held with
    | "held" => some true
    | "new" => some false
    | _ => none
  return ⟨← n.toNat?, stored, ← thread.toNat?, ← ids tags, ← ids custom⟩

private def space (s : String) : Option Space := do
  let [t, tag, c] := s.splitOn ":" | none
  return ⟨← t.toNat?, ← tag.toNat?, ← c.toNat?⟩

private def threadMark (s : String) : Option ThreadMark := do
  let [t, mark, c] := s.splitOn ":" | none
  return ⟨← t.toNat?, ← mark.toNat?, ← c.toNat?⟩

private def interval (s : String) : Option IdRange := do
  let [lo, hi] := s.splitOn ":" | none
  return ⟨← lo.toNat?, ← hi.toNat?⟩

private def store (s : String) : Option StoreView := do
  let [a, n, h, b, ts, rows] := s.splitOn "/" | none
  return ⟨a.toNat?, n.toNat?, h.toNat?, b.toNat?, ← parseList threadMark ts, ← parseList item rows⟩

@[noinline, nospecialize]
private def invoke (callback : α → β → γ) (x : α) (y : β) := callback x y

@[noinline, nospecialize]
private def invokeRange (callback : α → Nat → Nat → β) (x : α) (r : IdRange) := callback x r.lo r.hi

private def writes (ps : Array Prim) := (repr ps).pretty 1000000

private def observe (text : String) : Option String := do
  match text.splitOn " " with
  | ["fresh", seen, rows] =>
    let fresh := newItems (← ids seen) (← parseList item rows)
    return (repr fresh).pretty 1000000
  | ["holes", a, rows] =>
    return toString (invoke holesAbove (← a.toNat?) (← parseList item rows))
  | ["fan", ts, r] =>
    return writes (invokeRange decideAddHoleEverywhere (← parseList threadMark ts) (← interval r)).toArray
  | ["hostFan", ts, r] =>
    return writes (invokeRange addHoleEverywhere (← parseList threadMark ts).toArray (← interval r))
  | ["random", v] => return writes (SyncCore.Index.random (← store v))
  | ["ordered", v] => return writes (inOrder (← store v))
  | ["upper", v] => return writes (upper (← store v))
  | ["retag", v, joined] => return writes (invoke retag (← store v) (← parseList space joined).toArray)
  | ["clear", a, n, ts, rows, t] =>
    let v : ClearView := ⟨a.toNat?, n.toNat?, ← parseList threadMark ts, ← parseList item rows⟩
    return writes (invoke SyncCore.Index.clear v (← t.toNat?))
  | ["mark", a, m, closed, holes, t, top] =>
    let v : MarkRead := ⟨a.toNat?, ← m.toNat?, ← parseList interval closed, ← parseList interval holes⟩
    return writes (raiseMark v (← t.toNat?) (← top.toNat?))
  | ["fill", a, n, h, sp, sn, m, r, rows] =>
    let v : FillRead := ⟨a.toNat?, n.toNat?, h.toNat?, ← space sp, sn.toNat?, ← m.toNat?,
                         ← interval r, ← parseList item rows⟩
    return writes (fill v)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some row := observe arg | throw (IO.userError arg)
    IO.println row
