import SyncCore.Index.Types

open SyncCore.Index

@[noinline, nospecialize]
private def compact [Repr α] (x : α) : String :=
  let text := (repr x).pretty 10000
  text.replace "SyncCore.Index.Prim." ""

@[noinline, nospecialize]
private def matchesAt [DecidableEq α] (xs : List α) : String :=
  String.intercalate "/" (xs.map fun x =>
    String.intercalate "," (xs.zipIdx.filterMap fun (y, i) =>
      if x = y then some (toString i) else none))

private def item (n : Nat) : Item :=
  {id := n, stored := true, thread := 5, tags := [3, 7], custom := [0, 4]}

private def stores (n : Nat) : List StoreView :=
  let x := item n
  let m : ThreadMark := ⟨5, 11, 0⟩
  let s : StoreView := ⟨none, some n, none, some 19, [m], [x]⟩
  let row := fun y => {s with items := [y]}
  let thread := fun y => {s with threads := [y]}
  [s, {s with anchor := some 0}, {s with newest := none}, {s with lowestAboveAnchor := some 19},
   {s with lowestAboveBatch := none}, thread {m with thread := 6}, thread {m with mark := 0},
   thread {m with custom := 1}, row {x with id := n+1}, row {x with stored := false},
   row {x with thread := 0}, row {x with tags := [7, 3]}, row {x with custom := [4, 0]},
   {s with items := [x, {x with id := n+1}]}, {s with items := [{x with id := n+1}, x]}]

private def fills (n : Nat) : List FillView :=
  let f : FillView := ⟨some 2, some 11, some 6, ⟨5, 3, 1⟩, some 8, 7, (9, 12), [item n]⟩
  [f, {f with anchor := none}, {f with newest := none}, {f with lowestAboveAnchor := none},
   {f with space := ⟨0, 3, 1⟩}, {f with space := ⟨5, 0, 1⟩}, {f with space := ⟨5, 3, 0⟩},
   {f with spaceNewest := none}, {f with mark := 0}, {f with closed := (10, 12)},
   {f with closed := (9, 11)}, {f with items := [item (n+1)]}]

private def writes (t c lo hi : Nat) : List Prim :=
  let sp : Space := ⟨t, 3, c⟩
  [.add sp lo hi, .addEverywhere lo hi, .addIn sp lo hi,
   .addThreadEverywhere t c lo hi, .addThreadTags t c lo hi,
   .removeEverywhere lo hi, .removeThreadEverywhere t c lo hi, .removeIn sp lo hi,
   .removeWritten lo hi, .setAnchor hi, .setMark t hi, .noteStored hi, .noteDeleted hi,
   .noteCleared, .dropMarks t]

private def observe (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  let s : Space := ⟨n, 3, 0⟩
  let t : ThreadMark := {thread := n, mark := 7}
  let x : Item := {id := 9, stored := false, thread := n, tags := [3]}
  let a : AnchorView := ⟨none, some n, some 13⟩
  let m : MarkView := ⟨some 2, n, [(6, 8), (9, 12)], [(13, 16)]⟩
  let b : StartView := ⟨[default, s]⟩
  let c : ClearView := ⟨some 2, some 9, [t], [x]⟩
  let ws := writes n 1 9 12
  match name with
  | "store" => return matchesAt (stores n)
  | "fill" => return matchesAt (fills n)
  | "anchor" => return matchesAt [a, {a with anchor := some 0}, {a with newest := none}, {a with lowestAbove := none}]
  | "mark" => return matchesAt [m, {m with anchor := none}, {m with mark := n+1},
      {m with closed := m.closed.reverse}, {m with holes := [(13, 15)]}]
  | "start" => return matchesAt [b, {b with spaces := b.spaces.reverse}, {b with spaces := [s]}]
  | "clear" => return matchesAt [c, {c with anchor := none}, {c with newest := none},
      {c with threads := [{t with mark := 0}]}, {c with items := [{x with stored := true}]}]
  | "identity" => return matchesAt ws
  | "change" =>
    let changed := [writes (n+1) 1 9 12, writes n 2 9 12, writes n 1 10 12, writes n 1 9 13]
    return String.intercalate "/" (ws.zipIdx.map fun (w, i) =>
      String.join (changed.map fun ys => if ys[i]? = some w then "0" else "1"))
  | "writes" => return String.intercalate "|" (ws.map compact)
  | "defaults" => return String.intercalate "|" [compact (default : Space), compact t, compact x, compact (default : Prim)]
  | "empty" => return String.intercalate "|" [compact (default : StoreView), compact (default : FillView),
      compact (default : AnchorView), compact (default : MarkView), compact (default : StartView), compact (default : ClearView)]
  | "views" => return String.intercalate "|" [compact (stores n).head!, compact (fills n).head!,
      compact a, compact m, compact b, compact c]
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
