import SyncCore.Index.Host

open SyncCore.Index

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : String := toString (decide (a = b))

private def row : Item := ⟨17, false, 4, [3], [0]⟩
private def old : Item := ⟨14, true, 4, [], []⟩
private def page : FillRead := ⟨some 5, some 10, some 9, ⟨4, 3, 1⟩, some 11, 12, ⟨15, 20⟩, [row, old]⟩
private def mark : MarkRead := ⟨some 5, 8, [⟨14, 16⟩, ⟨9, 10⟩], [⟨11, 13⟩]⟩

private def fillOf : String → Option FillRead
  | "base" => some page
  | "anchor" => some {page with anchor := none}
  | "newest" => some {page with newest := none}
  | "lowest" => some {page with lowestAboveAnchor := none}
  | "space" => some {page with space := ⟨4, 3, 0⟩}
  | "floor" => some {page with spaceNewest := some 16}
  | "mark" => some {page with mark := 0}
  | "lo" => some {page with closed := ⟨18, 20⟩}
  | "hi" => some {page with closed := ⟨15, 21⟩}
  | "custom" => some {page with items := [{row with custom := [1]}, old]}
  | "order" => some {page with items := [old, row]}
  | "empty" => some {page with items := []}
  | "existing" => some {page with items := [old]}
  | "main" => some {page with space := default, items := [{row with custom := []}, old]}
  | "adjacent" => some ⟨some 5, some 6, none, ⟨4, 0, 0⟩, some 6, 0, ⟨7, 7⟩, [⟨7, false, 4, [], []⟩]⟩
  | "gap" => some ⟨some 5, some 6, none, ⟨4, 0, 0⟩, some 6, 0, ⟨8, 8⟩, [⟨8, false, 4, [], []⟩]⟩
  | _ => none

private def markOf : String → Option MarkRead
  | "base" => some mark
  | "anchor" => some {mark with anchor := some 16}
  | "mark" => some {mark with mark := 16}
  | "order" => some {mark with closed := mark.closed.reverse}
  | "short" => some {mark with closed := [⟨14, 15⟩, ⟨9, 10⟩]}
  | "gap" => some {mark with holes := [⟨11, 12⟩]}
  | "bridge" => some {mark with holes := [⟨11, 12⟩, ⟨13, 13⟩]}
  | "onlyHoles" => some {mark with closed := [], holes := [⟨9, 16⟩]}
  | _ => none

@[noinline, nospecialize]
private def applyDecision (f : α → β → Array Prim) (a : α) (b : β) := render (f a b)

@[noinline, nospecialize]
private def startDecision (f : StartView → Nat → Nat → Array Prim) (thread : Nat) :=
  render (f ⟨[⟨4, 0, 0⟩, ⟨0, 3, 0⟩]⟩ thread 17)

private def observe (arg : String) : Option String := do
  let store : StoreView := ⟨some 5, some 17, none, none, [], [old]⟩
  match arg.splitOn ":" with
  | ["read"] => return render page
  | ["view"] => return render page.view
  | ["mark"] => return render mark
  | ["markView"] => return render mark.view
  | ["range"] => return render page.closed
  | ["range", lo, hi] => return equal page.closed (⟨← lo.toNat?, ← hi.toNat?⟩ : IdRange)
  | ["fill", a, b] => return equal (← fillOf a) (← fillOf b)
  | ["mark", a, b] => return equal (← markOf a) (← markOf b)
  | ["fill", name] => return render (fill (← fillOf name))
  | ["raise", name] => return render (raiseMark (← markOf name) 4 16)
  | ["start", thread] => return startDecision historyStart (← thread.toNat?)
  | ["retag"] => return applyDecision retag store #[⟨4, 3, 1⟩, ⟨0, 3, 1⟩]
  | ["sent", flag] => return applyDecision sentInPlace {store with items := [{row with custom := [], tags := []}]} (flag == "yes")
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
