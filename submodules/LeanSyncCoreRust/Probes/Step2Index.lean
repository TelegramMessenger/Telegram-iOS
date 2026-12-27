import SyncCore.Index.Host

open SyncCore
open SyncCore.Index (Space Item ThreadMark StoreView FillView AnchorView MarkView StartView ClearView Prim)

namespace Step2IndexProbe

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def num (s : String) : Option Nat := s.toNat?

private def opt (s : String) : Option (Option Nat) :=
  if s == "-" then some none else s.toNat?.map some

private def ids (s : String) : Option (List Nat) :=
  if s == "-" then some [] else (s.splitOn ",").mapM String.toNat?

private def pair (s : String) : Option (Nat × Nat) := do
  let [a, b] := s.splitOn ":" | none
  return (← num a, ← num b)

private def pairs (s : String) : Option (List (Nat × Nat)) :=
  if s == "-" then some [] else (s.splitOn ",").mapM pair

private def range (s : String) : Option Index.IdRange := (pair s).map fun p => ⟨p.1, p.2⟩

private def ranges (s : String) : Option (List Index.IdRange) :=
  if s == "-" then some [] else (s.splitOn ",").mapM range

private def space (s : String) : Option Space := do
  let [a, b, c] := s.splitOn "." | none
  return ⟨← num a, ← num b, ← num c⟩

@[noinline, nospecialize] private def use1 {α β : Type} (f : α → β) (a : α) : β := f a

@[noinline, nospecialize] private def use2 {α β γ : Type} (f : α → β → γ) (a : α) (b : β) : γ := f a b

@[noinline, nospecialize] private def useEq {α : Type} (f : (a b : α) → Decidable (a = b)) (a b : α) : Bool :=
  @decide _ (f a b)

@[noinline, nospecialize] private def useElim {α K : Type} {idx : α → Nat} {n : Nat}
    (f : (t : α) → idx t = n → K → String) (t : α) (h : idx t = n) (k : K) : String := f t h k

private def bit (b : Bool) : String := if b then "1" else "0"

private def fmt (f : Std.Format) : String := f.pretty 1000000

private def both {α : Type} (parse : String → Option α) (same other : α → α → Bool) (show_ : α → Nat → Std.Format)
    (extra : Bool → α → String) (zero : α) : List String → Option String
  | ["eq", a, b] => do
    let x ← parse a
    let y ← parse b
    return bit (same x y) ++ bit (same y x) ++ bit (same x x) ++ bit (other x y) ++ bit (other y x)
  | ["repr", a, p] => do
    let x ← parse a
    return fmt (use2 show_ x (← num p))
  | ["tag", variant, a] => do
    let x ← parse a
    return extra (variant == "l") x
  | ["zero"] => some (fmt (use2 show_ zero 0))
  | _ => none

private def words (f : List String → Option α) (s : String) : Option α := f (s.splitOn " ")


private def listed (f : List String → Option α) (s : String) : Option (List α) :=
  if s == "-" then some [] else (s.splitOn "+").mapM fun x => f (x.splitOn "_")

private def item : List String → Option Index.Item
  | [i, st, th, tags, custom] => do return ⟨← num i, ← flag st, ← num th, ← ids tags, ← ids custom⟩
  | _ => none

private def threadMark : List String → Option ThreadMark
  | [t, m, c] => do return ⟨← num t, ← num m, ← num c⟩
  | _ => none

private def spaceValue : List String → Option Space
  | [s] => space s
  | _ => none

private def idRange : List String → Option Index.IdRange
  | [s] => range s
  | _ => none

private def spaces (s : String) : Option (List Space) :=
  if s == "-" then some [] else (s.splitOn "+").mapM space

private def storeView : List String → Option StoreView
  | [a, n, la, lb, threads, its] => do
    return ⟨← opt a, ← opt n, ← opt la, ← opt lb, ← listed threadMark threads, ← listed item its⟩
  | _ => none

private def fillView : List String → Option FillView
  | [a, n, la, sp, sn, m, closed, its] => do
    return ⟨← opt a, ← opt n, ← opt la, ← space sp, ← opt sn, ← num m, ← pair closed, ← listed item its⟩
  | _ => none

private def fillRead : List String → Option Index.FillRead
  | [a, n, la, sp, sn, m, closed, its] => do
    return ⟨← opt a, ← opt n, ← opt la, ← space sp, ← opt sn, ← num m, ← range closed, ← listed item its⟩
  | _ => none

private def anchorView : List String → Option AnchorView
  | [a, n, l] => do return ⟨← opt a, ← opt n, ← opt l⟩
  | _ => none

private def markView : List String → Option MarkView
  | [a, m, c, h] => do return ⟨← opt a, ← num m, ← pairs c, ← pairs h⟩
  | _ => none

private def markRead : List String → Option Index.MarkRead
  | [a, m, c, h] => do return ⟨← opt a, ← num m, ← ranges c, ← ranges h⟩
  | _ => none

private def startView : List String → Option StartView
  | [s] => do return ⟨← spaces s⟩
  | _ => none

private def clearView : List String → Option ClearView
  | [a, n, t, its] => do return ⟨← opt a, ← opt n, ← listed threadMark t, ← listed item its⟩
  | _ => none

private def prim : List String → Option Prim
  | ["add", s, a, b] => do return .add (← space s) (← num a) (← num b)
  | ["addEverywhere", a, b] => do return .addEverywhere (← num a) (← num b)
  | ["addIn", s, a, b] => do return .addIn (← space s) (← num a) (← num b)
  | ["addThreadEverywhere", t, c, a, b] => do return .addThreadEverywhere (← num t) (← num c) (← num a) (← num b)
  | ["addThreadTags", t, c, a, b] => do return .addThreadTags (← num t) (← num c) (← num a) (← num b)
  | ["removeEverywhere", a, b] => do return .removeEverywhere (← num a) (← num b)
  | ["removeThreadEverywhere", t, c, a, b] => do return .removeThreadEverywhere (← num t) (← num c) (← num a) (← num b)
  | ["removeIn", s, a, b] => do return .removeIn (← space s) (← num a) (← num b)
  | ["removeWritten", a, b] => do return .removeWritten (← num a) (← num b)
  | ["setAnchor", a] => do return .setAnchor (← num a)
  | ["setMark", t, m] => do return .setMark (← num t) (← num m)
  | ["noteStored", a] => do return .noteStored (← num a)
  | ["noteDeleted", a] => do return .noteDeleted (← num a)
  | ["noteCleared"] => some .noteCleared
  | ["dropMarks", t] => do return .dropMarks (← num t)
  | _ => none

private def primTag (lam : Bool) (x : Prim) : String :=
  let index := toString (use1 @Prim.ctorIdx x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 a1 a2 => s!"add {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.add.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.add.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 => s!"addEverywhere {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.addEverywhere.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.addEverywhere.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 a1 a2 => s!"addIn {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.addIn.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.addIn.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 a1 a2 a3 => s!"addThreadEverywhere {reprStr a0} {reprStr a1} {reprStr a2} {reprStr a3}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.addThreadEverywhere.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.addThreadEverywhere.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 4 then
    let k := (fun a0 a1 a2 a3 => s!"addThreadTags {reprStr a0} {reprStr a1} {reprStr a2} {reprStr a3}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.addThreadTags.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.addThreadTags.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 5 then
    let k := (fun a0 a1 => s!"removeEverywhere {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.removeEverywhere.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.removeEverywhere.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 6 then
    let k := (fun a0 a1 a2 a3 => s!"removeThreadEverywhere {reprStr a0} {reprStr a1} {reprStr a2} {reprStr a3}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.removeThreadEverywhere.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.removeThreadEverywhere.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 7 then
    let k := (fun a0 a1 a2 => s!"removeIn {reprStr a0} {reprStr a1} {reprStr a2}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.removeIn.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.removeIn.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 8 then
    let k := (fun a0 a1 => s!"removeWritten {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.removeWritten.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.removeWritten.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 9 then
    let k := (fun a0 => s!"setAnchor {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.setAnchor.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.setAnchor.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 10 then
    let k := (fun a0 a1 => s!"setMark {reprStr a0} {reprStr a1}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.setMark.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.setMark.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 11 then
    let k := (fun a0 => s!"noteStored {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.noteStored.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.noteStored.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 12 then
    let k := (fun a0 => s!"noteDeleted {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.noteDeleted.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.noteDeleted.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 13 then
    let k := "noteCleared"
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.noteCleared.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.noteCleared.elim (fun _ => String)) x h k)
  else if h : x.ctorIdx = 14 then
    let k := (fun a0 => s!"dropMarks {reprStr a0}")
    index ++ " " ++ (if lam then useElim (fun t p k => @Prim.dropMarks.elim (fun _ => String) t p k) x h k
      else useElim (@Prim.dropMarks.elim (fun _ => String)) x h k)
  else index

private def observe : List String → Option String
  | kind :: op :: rest =>
    match kind with
    | "Space" => both (words spaceValue) (useEq Index.instDecidableEqSpace) (useEq Index.instDecidableEqSpace.decEq) (use2 @Index.instReprSpace.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : Space)) ()) (op :: rest)
    | "Item" => both (words item) (useEq Index.instDecidableEqItem) (useEq Index.instDecidableEqItem.decEq) (use2 @Index.instReprItem.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : Index.Item)) ()) (op :: rest)
    | "ThreadMark" => both (words threadMark) (useEq Index.instDecidableEqThreadMark) (useEq Index.instDecidableEqThreadMark.decEq) (use2 @Index.instReprThreadMark.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : ThreadMark)) ()) (op :: rest)
    | "StoreView" => both (words storeView) (useEq Index.instDecidableEqStoreView) (useEq Index.instDecidableEqStoreView.decEq) (use2 @Index.instReprStoreView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : StoreView)) ()) (op :: rest)
    | "FillView" => both (words fillView) (useEq Index.instDecidableEqFillView) (useEq Index.instDecidableEqFillView.decEq) (use2 @Index.instReprFillView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : FillView)) ()) (op :: rest)
    | "AnchorView" => both (words anchorView) (useEq Index.instDecidableEqAnchorView) (useEq Index.instDecidableEqAnchorView.decEq) (use2 @Index.instReprAnchorView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : AnchorView)) ()) (op :: rest)
    | "MarkView" => both (words markView) (useEq Index.instDecidableEqMarkView) (useEq Index.instDecidableEqMarkView.decEq) (use2 @Index.instReprMarkView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : MarkView)) ()) (op :: rest)
    | "StartView" => both (words startView) (useEq Index.instDecidableEqStartView) (useEq Index.instDecidableEqStartView.decEq) (use2 @Index.instReprStartView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : StartView)) ()) (op :: rest)
    | "ClearView" => both (words clearView) (useEq Index.instDecidableEqClearView) (useEq Index.instDecidableEqClearView.decEq) (use2 @Index.instReprClearView.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : ClearView)) ()) (op :: rest)
    | "Prim" => both (words prim) (useEq Index.instDecidableEqPrim) (useEq Index.instDecidableEqPrim.decEq) (use2 @Index.instReprPrim.repr) primTag (use1 (fun _ : Unit => (default : Prim)) ()) (op :: rest)
    | "IdRange" => both (words idRange) (useEq Index.instDecidableEqIdRange) (useEq Index.instDecidableEqIdRange.decEq) (use2 @Index.instReprIdRange.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : Index.IdRange)) ()) (op :: rest)
    | "FillRead" => both (words fillRead) (useEq Index.instDecidableEqFillRead) (useEq Index.instDecidableEqFillRead.decEq) (use2 @Index.instReprFillRead.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : Index.FillRead)) ()) (op :: rest)
    | "MarkRead" => both (words markRead) (useEq Index.instDecidableEqMarkRead) (useEq Index.instDecidableEqMarkRead.decEq) (use2 @Index.instReprMarkRead.repr) (fun _ _ => "-") (use1 (fun _ : Unit => (default : Index.MarkRead)) ()) (op :: rest)
    | _ => none
  | _ => none

end Step2IndexProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    match Step2IndexProbe.observe (arg.splitOn "|") with
    | some out => IO.println out
    | none => throw (IO.userError s!"invalid {arg}")
