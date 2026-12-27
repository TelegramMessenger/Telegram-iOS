import SyncCore.Index.Host

open SyncCore

set_option compiler.small 0

private def number (s : String) : Nat := s.toNat?.getD 0

private def numbers (text : String) : List Nat := (text.splitOn "+").filter (fun part => part != "" && part != "-") |>.map number

private def parts (text : String) : List String := (text.splitOn ",").filter (fun part => part != "" && part != "-")

private def space (text : String) : Index.Space :=
  match text.splitOn "." with
  | [thread, tag, custom] => ⟨number thread, number tag, number custom⟩
  | _ => ⟨0, 0, 0⟩

private def spaces (text : String) : List Index.Space := (parts text).map space

private def item (text : String) : Index.Item :=
  match text.splitOn ":" with
  | [id, stored, thread, tags, custom] => ⟨number id, stored == "1", number thread, numbers tags, numbers custom⟩
  | _ => ⟨number text, false, 0, [], []⟩

private def items (text : String) : List Index.Item := (parts text).map item

private def mark (text : String) : Index.ThreadMark :=
  match text.splitOn ":" with
  | [thread, value, custom] => ⟨number thread, number value, number custom⟩
  | _ => ⟨number text, 0, 0⟩

private def marks (text : String) : List Index.ThreadMark := (parts text).map mark

private def store (text : String) : Index.StoreView :=
  match text.splitOn ";" with
  | [anchor, newest, above, batch, threads, rows] =>
    ⟨anchor.toNat?, newest.toNat?, above.toNat?, batch.toNat?, marks threads, items rows⟩
  | _ => ⟨none, none, none, none, [], []⟩

private def fill (text : String) : Index.FillRead :=
  match text.splitOn ";" with
  | [anchor, newest, above, sp, spaceNewest, value, lo, hi, rows] =>
    ⟨anchor.toNat?, newest.toNat?, above.toNat?, space sp, spaceNewest.toNat?, number value, ⟨number lo, number hi⟩,
      items rows⟩
  | _ => ⟨none, none, none, ⟨0, 0, 0⟩, none, 0, ⟨0, 0⟩, []⟩

private def clearing (text : String) : Index.ClearView :=
  match text.splitOn ";" with
  | [anchor, newest, threads, rows] => ⟨anchor.toNat?, newest.toNat?, marks threads, items rows⟩
  | _ => ⟨none, none, [], []⟩

private def bound (n : Nat) : String := if n == 2147483646 then "T" else toString n

private def spaceName (s : Index.Space) : String := s!"{s.thread}.{s.tag}.{s.custom}"

private def prim : Index.Prim → String
  | .add sp lo hi => s!"A({spaceName sp},{bound lo},{bound hi})"
  | .addEverywhere lo hi => s!"E({bound lo},{bound hi})"
  | .addIn sp lo hi => s!"I({spaceName sp},{bound lo},{bound hi})"
  | .addThreadEverywhere th c lo hi => s!"T({th},{c},{bound lo},{bound hi})"
  | .addThreadTags th c lo hi => s!"G({th},{c},{bound lo},{bound hi})"
  | .removeEverywhere lo hi => s!"RE({bound lo},{bound hi})"
  | .removeThreadEverywhere th c lo hi => s!"RT({th},{c},{bound lo},{bound hi})"
  | .removeIn sp lo hi => s!"RI({spaceName sp},{bound lo},{bound hi})"
  | .removeWritten lo hi => s!"RW({bound lo},{bound hi})"
  | .setAnchor a => s!"anchor={bound a}"
  | .setMark th m => s!"mark({th},{m})"
  | .noteStored i => s!"+{i}"
  | .noteDeleted i => s!"-{i}"
  | .noteCleared => "clear"
  | .dropMarks th => s!"drop {th}"

private def prims (l : List Index.Prim) : String := "[" ++ ", ".intercalate (l.map prim) ++ "]"

private def pairs (l : List (Nat × Nat)) : String := ",".intercalate (l.map fun p => s!"{p.1}.{p.2}")

private def spaceList (l : List Index.Space) : String := ",".intercalate (l.map spaceName)

@[noinline, nospecialize]
private def now {α : Type} (show_ : α → String) (x : α) : String := show_ x

@[noinline, nospecialize]
private def later {α : Type} (show_ : α → String) (x : α) : String := show_ x ++ ""

@[noinline, nospecialize]
private def kept {α : Type} (show_ : α → String) (act : α → String) (x : α) : String :=
  let before := now show_ x
  let result := act x
  result ++ " # " ++ (if later show_ x == before then "unchanged" else "changed")

@[noinline, nospecialize]
private def once {α : Type} (act : α → String) (x : α) : String := act x ++ " # unchanged"

@[noinline, nospecialize]
private def holding {α β : Type} (pick : α → β) (show_ : β → String) (act : α → String) (x : α) : String :=
  let field := pick x
  let before := now show_ field
  let result := act x
  result ++ " # " ++ (if later show_ field == before then "unchanged" else "changed")

@[noinline, nospecialize]
private def loose {α : Type} (xs : List α) : List α := xs.foldl (fun acc x => x :: acc) []

private def shownItems (l : List Index.Item) : String := " ".intercalate (l.map fun i => toString (repr i))

private def itemTags (l : List Index.Item) : List (List Nat × List Nat) := l.map fun i => (i.tags, i.custom)

private def shownTags (l : List (List Nat × List Nat)) : String := toString (repr l)

private def storeAct (random inOrder upper : Index.StoreView → Array Index.Prim)
    (retag : Index.StoreView → Array Index.Space → Array Index.Prim)
    (sent : Index.StoreView → Bool → Array Index.Prim) (name extra : String) (v : Index.StoreView) : String :=
  match name with
  | "random" => prims (random v).toList
  | "inorder" => prims (inOrder v).toList
  | "upper" => prims (upper v).toList
  | "retag" => prims (retag v (spaces extra).toArray).toList
  | _ => prims (sent v (extra == "1")).toList

@[noinline, nospecialize]
private def clearAct (clearTo clear : Index.ClearView → Nat → Array Index.Prim) (name extra : String)
    (v : Index.ClearView) : String :=
  if name == "to" then prims (clearTo v (number extra)).toList else prims (clear v (number extra)).toList

@[noinline, nospecialize]
private def itemAct (r2 : Index.Item → Nat → List Index.Prim) (other : Index.Item → List Index.Space)
    (refs occurrences : Index.Item → List (Nat × Nat)) (above : Nat → List Index.Item → Bool)
    (holes : Index.StoreView → Option Nat → Nat → Nat → List Index.Prim) (name extra : String)
    (v : Index.StoreView) : String :=
  match name with
  | "r2" => " ".intercalate (v.items.map fun i => prims (r2 i (number extra)))
  | "other" => " ".intercalate (v.items.map fun i => "[" ++ spaceList (other i) ++ "]")
  | "refs" => " ".intercalate (v.items.map fun i => "[" ++ pairs (refs i) ++ "]")
  | "occurrences" => " ".intercalate (v.items.map fun i => "[" ++ pairs (occurrences i) ++ "]")
  | "above" => toString (above (number extra) v.items)
  | _ =>
    match extra.splitOn "." with
    | [a, lo, hi] => prims (holes v a.toNat? (number lo) (number hi))
    | _ => "unknown"

private def startAct (start : Index.StartView → Nat → Nat → List Index.Prim)
    (retag : Index.StoreView → List Index.Space → List Index.Prim) (name text : String) : String :=
  match text.splitOn ";" with
  | [list, first, second] =>
    if name == "start" then prims (start ⟨spaces list⟩ (number first) (number second))
    else prims (retag ⟨none, none, none, none, [], items first⟩ (spaces list))
  | _ => "unknown"

private def observe (arg : String) : String :=
  match arg.splitOn "|" with
  | ["store", mode, name, extra, text] =>
    let act := storeAct @Index.random @Index.inOrder @Index.upper @Index.retag @Index.sentInPlace name extra
    let full := fun (v : Index.StoreView) => toString (repr v)
    match mode with
    | "kept" => kept full act (store text)
    | "once" => once act (store text)
    | "items" => holding (fun v => v.items) shownItems act (store text)
    | "rows" => holding (fun v => loose v.items) shownItems act (store text)
    | "tags" => holding (fun v => itemTags v.items) shownTags act (store text)
    | _ => holding (fun v => v.threads) (fun l => toString (repr l)) act (store text)
  | ["item", mode, name, extra, text] =>
    let act := itemAct @Index.Item.r2 @Index.Item.otherSpaces @Index.Item.threadRefs @Index.Item.threadOccurrences
      @Index.holesAbove @Index.inOrderHoles name extra
    let full := fun (v : Index.StoreView) => toString (repr v)
    match mode with
    | "kept" => kept full act (store text)
    | "once" => once act (store text)
    | "items" => holding (fun v => v.items) shownItems act (store text)
    | "rows" => holding (fun v => loose v.items) shownItems act (store text)
    | _ => holding (fun v => itemTags v.items) shownTags act (store text)
  | ["fill", mode, text] =>
    let act := fun (v : Index.FillRead) => prims (Index.fill v).toList
    let full := fun (v : Index.FillRead) => toString (repr v)
    match mode with
    | "kept" => kept full act (fill text)
    | "once" => once act (fill text)
    | "items" => holding (fun v => v.items) shownItems act (fill text)
    | "rows" => holding (fun v => loose v.items) shownItems act (fill text)
    | _ => holding (fun v => itemTags v.items) shownTags act (fill text)
  | ["clear", mode, name, extra, text] =>
    let act := clearAct @Index.clearTo @Index.clear name extra
    let full := fun (v : Index.ClearView) => toString (repr v)
    match mode with
    | "kept" => kept full act (clearing text)
    | "once" => once act (clearing text)
    | "items" => holding (fun v => v.items) shownItems act (clearing text)
    | "rows" => holding (fun v => loose v.items) shownItems act (clearing text)
    | "tags" => holding (fun v => itemTags v.items) shownTags act (clearing text)
    | _ => holding (fun v => v.threads) (fun l => toString (repr l)) act (clearing text)
  | ["start", name, text] => startAct @Index.decideHistoryStart @Index.decideRetag name text
  | ["everywhere", threads, lo, hi] => prims (Index.decideAddHoleEverywhere (marks threads) (number lo) (number hi))
  | _ => "unknown"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
