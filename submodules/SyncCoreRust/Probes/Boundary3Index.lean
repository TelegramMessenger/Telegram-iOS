import SyncCore.Index.Host

open SyncCore

attribute [local instance_reducible]
  SyncCore.Index.instDecidableEqSpace.decEq
  SyncCore.Index.instReprSpace.repr
  SyncCore.Index.instInhabitedSpace.default
  SyncCore.Index.instDecidableEqItem.decEq
  SyncCore.Index.instReprItem.repr
  SyncCore.Index.instInhabitedItem.default
  SyncCore.Index.instDecidableEqThreadMark.decEq
  SyncCore.Index.instReprThreadMark.repr
  SyncCore.Index.instInhabitedThreadMark.default
  SyncCore.Index.instDecidableEqStoreView.decEq
  SyncCore.Index.instReprStoreView.repr
  SyncCore.Index.instInhabitedStoreView.default
  SyncCore.Index.instDecidableEqFillView.decEq
  SyncCore.Index.instReprFillView.repr
  SyncCore.Index.instInhabitedFillView.default
  SyncCore.Index.instDecidableEqAnchorView.decEq
  SyncCore.Index.instReprAnchorView.repr
  SyncCore.Index.instInhabitedAnchorView.default
  SyncCore.Index.instDecidableEqMarkView.decEq
  SyncCore.Index.instReprMarkView.repr
  SyncCore.Index.instInhabitedMarkView.default
  SyncCore.Index.instDecidableEqStartView.decEq
  SyncCore.Index.instReprStartView.repr
  SyncCore.Index.instInhabitedStartView.default
  SyncCore.Index.instDecidableEqClearView.decEq
  SyncCore.Index.instReprClearView.repr
  SyncCore.Index.instInhabitedClearView.default
  SyncCore.Index.instDecidableEqPrim.decEq
  SyncCore.Index.instReprPrim.repr
  SyncCore.Index.instInhabitedPrim.default
  SyncCore.Index.instDecidableEqIdRange.decEq
  SyncCore.Index.instReprIdRange.repr
  SyncCore.Index.instInhabitedIdRange.default
  SyncCore.Index.instDecidableEqFillRead.decEq
  SyncCore.Index.instReprFillRead.repr
  SyncCore.Index.instInhabitedFillRead.default
  SyncCore.Index.instDecidableEqMarkRead.decEq
  SyncCore.Index.instReprMarkRead.repr
  SyncCore.Index.instInhabitedMarkRead.default

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def table {α : Type} (same : (a b : α) → Decidable (a = b)) (xs ys : List α) : String :=
  String.intercalate "/" (xs.map fun x => String.intercalate "," (ys.zipIdx.filterMap fun (y, index) =>
    if @decide _ (same x y) then some (toString index) else none))

@[noinline, nospecialize]
private def shows {α : Type} (print : α → Nat → Std.Format) (xs : List α) : String :=
  String.intercalate " | " (xs.map fun x => clean (print x 0))

@[noinline, nospecialize]
private def showsAt {α : Type} (print : α → Nat → Std.Format) (level : Nat) (xs : List α) : String :=
  String.intercalate " | " (xs.map fun x => clean (print x level))

@[noinline, nospecialize]
private def agree (first : String) (rest : List String) : String :=
  if rest.all (· == first) then first else "differ " ++ String.intercalate " ~ " (first :: rest)

@[noinline, nospecialize]
private def numbers {α : Type} (index : α → Nat) (xs : List α) : String :=
  String.intercalate "," (xs.map fun x => toString (index x))

@[noinline, nospecialize]
private def dispatch {α : Type} {Args : Nat → Type} {tag : α → Nat}
    (elim : (i : Nat) → (v : α) → i = tag v → Args i → String)
    (i : Nat) (v : α) (h : tag v = i) (k : Args i) : String :=
  elim i v h.symm k

private def allIndexSpace (n : Nat) : List (SyncCore.Index.Space) :=
  [(SyncCore.Index.Space.mk n (n+1) (n+2)),
   (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)),
   (SyncCore.Index.Space.mk n (n+2) (n+2)),
   (SyncCore.Index.Space.mk n (n+1) (n+3))]

private def printedIndexSpace (n : Nat) : List (SyncCore.Index.Space) :=
  [(SyncCore.Index.Space.mk n (n+1) (n+2))]

private def allIndexItem (n : Nat) : List (SyncCore.Index.Item) :=
  [(SyncCore.Index.Item.mk n true (n+2) [(n+3)] [(n+4)]),
   (SyncCore.Index.Item.mk (n+1) true (n+2) [(n+3)] [(n+4)]),
   (SyncCore.Index.Item.mk n false (n+2) [(n+3)] [(n+4)]),
   (SyncCore.Index.Item.mk n true (n+3) [(n+3)] [(n+4)]),
   (SyncCore.Index.Item.mk n true (n+2) [] [(n+4)]),
   (SyncCore.Index.Item.mk n true (n+2) [(n+4)] [(n+4)]),
   (SyncCore.Index.Item.mk n true (n+2) [(n+3), (n+3)] [(n+4)]),
   (SyncCore.Index.Item.mk n true (n+2) [(n+3)] []),
   (SyncCore.Index.Item.mk n true (n+2) [(n+3)] [(n+5)]),
   (SyncCore.Index.Item.mk n true (n+2) [(n+3)] [(n+4), (n+4)])]

private def printedIndexItem (n : Nat) : List (SyncCore.Index.Item) :=
  [(SyncCore.Index.Item.mk n true (n+2) [(n+3)] [(n+4)]),
   (SyncCore.Index.Item.mk n false (n+2) [] []),
   (SyncCore.Index.Item.mk n true (n+2) [(n+3), (n+4), (n+3)] [(n+4), (n+5), (n+4)])]

private def allIndexThreadMark (n : Nat) : List (SyncCore.Index.ThreadMark) :=
  [(SyncCore.Index.ThreadMark.mk n (n+1) (n+2)),
   (SyncCore.Index.ThreadMark.mk (n+1) (n+1) (n+2)),
   (SyncCore.Index.ThreadMark.mk n (n+2) (n+2)),
   (SyncCore.Index.ThreadMark.mk n (n+1) (n+3))]

private def printedIndexThreadMark (n : Nat) : List (SyncCore.Index.ThreadMark) :=
  [(SyncCore.Index.ThreadMark.mk n (n+1) (n+2))]

private def allIndexStoreView (n : Nat) : List (SyncCore.Index.StoreView) :=
  [(SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk none (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some (n+1)) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) none (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+2)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) none (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+3)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) none [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+4)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+5) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6)), (SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] []),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+6) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)]), (SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])])]

private def printedIndexStoreView (n : Nat) : List (SyncCore.Index.StoreView) :=
  [(SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])]),
   (SyncCore.Index.StoreView.mk none none none none [] []),
   (SyncCore.Index.StoreView.mk (some n) (some (n+1)) (some (n+2)) (some (n+3)) [(SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6)), (SyncCore.Index.ThreadMark.mk (n+5) (n+5) (n+6)), (SyncCore.Index.ThreadMark.mk (n+4) (n+5) (n+6))] [(SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)]), (SyncCore.Index.Item.mk (n+6) true (n+7) [(n+8)] [(n+9)]), (SyncCore.Index.Item.mk (n+5) true (n+7) [(n+8)] [(n+9)])])]

private def allIndexFillView (n : Nat) : List (SyncCore.Index.FillView) :=
  [(SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk none (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some (n+1)) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) none (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+2)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) none (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+3)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+4) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) none (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+5)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+6) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+7), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+8)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) []),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+8) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)]), (SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])])]

private def printedIndexFillView (n : Nat) : List (SyncCore.Index.FillView) :=
  [(SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillView.mk none none none (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) none (n+5) ((n+6), (n+7)) []),
   (SyncCore.Index.FillView.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) ((n+6), (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)]), (SyncCore.Index.Item.mk (n+8) true (n+9) [(n+10)] [(n+11)]), (SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])])]

private def allIndexAnchorView (n : Nat) : List (SyncCore.Index.AnchorView) :=
  [(SyncCore.Index.AnchorView.mk (some n) (some (n+1)) (some (n+2))),
   (SyncCore.Index.AnchorView.mk none (some (n+1)) (some (n+2))),
   (SyncCore.Index.AnchorView.mk (some (n+1)) (some (n+1)) (some (n+2))),
   (SyncCore.Index.AnchorView.mk (some n) none (some (n+2))),
   (SyncCore.Index.AnchorView.mk (some n) (some (n+2)) (some (n+2))),
   (SyncCore.Index.AnchorView.mk (some n) (some (n+1)) none),
   (SyncCore.Index.AnchorView.mk (some n) (some (n+1)) (some (n+3)))]

private def printedIndexAnchorView (n : Nat) : List (SyncCore.Index.AnchorView) :=
  [(SyncCore.Index.AnchorView.mk (some n) (some (n+1)) (some (n+2))),
   (SyncCore.Index.AnchorView.mk none none none)]

private def allIndexMarkView (n : Nat) : List (SyncCore.Index.MarkView) :=
  [(SyncCore.Index.MarkView.mk (some n) (n+1) [((n+2), (n+3))] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk none (n+1) [((n+2), (n+3))] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk (some (n+1)) (n+1) [((n+2), (n+3))] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk (some n) (n+2) [((n+2), (n+3))] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk (some n) (n+1) [] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk (some n) (n+1) [((n+3), (n+3))] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk (some n) (n+1) [((n+2), (n+3)), ((n+2), (n+3))] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk (some n) (n+1) [((n+2), (n+3))] []),
   (SyncCore.Index.MarkView.mk (some n) (n+1) [((n+2), (n+3))] [((n+4), (n+4))]),
   (SyncCore.Index.MarkView.mk (some n) (n+1) [((n+2), (n+3))] [((n+3), (n+4)), ((n+3), (n+4))])]

private def printedIndexMarkView (n : Nat) : List (SyncCore.Index.MarkView) :=
  [(SyncCore.Index.MarkView.mk (some n) (n+1) [((n+2), (n+3))] [((n+3), (n+4))]),
   (SyncCore.Index.MarkView.mk none (n+1) [] []),
   (SyncCore.Index.MarkView.mk (some n) (n+1) [((n+2), (n+3)), ((n+3), (n+3)), ((n+2), (n+3))] [((n+3), (n+4)), ((n+4), (n+4)), ((n+3), (n+4))])]

private def allIndexStartView (n : Nat) : List (SyncCore.Index.StartView) :=
  [(SyncCore.Index.StartView.mk [(SyncCore.Index.Space.mk n (n+1) (n+2))]),
   (SyncCore.Index.StartView.mk []),
   (SyncCore.Index.StartView.mk [(SyncCore.Index.Space.mk (n+1) (n+1) (n+2))]),
   (SyncCore.Index.StartView.mk [(SyncCore.Index.Space.mk n (n+1) (n+2)), (SyncCore.Index.Space.mk n (n+1) (n+2))])]

private def printedIndexStartView (n : Nat) : List (SyncCore.Index.StartView) :=
  [(SyncCore.Index.StartView.mk [(SyncCore.Index.Space.mk n (n+1) (n+2))]),
   (SyncCore.Index.StartView.mk []),
   (SyncCore.Index.StartView.mk [(SyncCore.Index.Space.mk n (n+1) (n+2)), (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)), (SyncCore.Index.Space.mk n (n+1) (n+2))])]

private def allIndexClearView (n : Nat) : List (SyncCore.Index.ClearView) :=
  [(SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk none (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some (n+1)) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some n) none [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some n) (some (n+2)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some n) (some (n+1)) [] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+3) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4)), (SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] []),
   (SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+4) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)]), (SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])])]

private def printedIndexClearView (n : Nat) : List (SyncCore.Index.ClearView) :=
  [(SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])]),
   (SyncCore.Index.ClearView.mk none none [] []),
   (SyncCore.Index.ClearView.mk (some n) (some (n+1)) [(SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4)), (SyncCore.Index.ThreadMark.mk (n+3) (n+3) (n+4)), (SyncCore.Index.ThreadMark.mk (n+2) (n+3) (n+4))] [(SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)]), (SyncCore.Index.Item.mk (n+4) true (n+5) [(n+6)] [(n+7)]), (SyncCore.Index.Item.mk (n+3) true (n+5) [(n+6)] [(n+7)])])]

private def allIndexPrim (n : Nat) : List (SyncCore.Index.Prim) :=
  [(SyncCore.Index.Prim.add (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.add (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.add (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+2) (n+2)),
   (SyncCore.Index.Prim.add (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+3)),
   (SyncCore.Index.Prim.addEverywhere n (n+1)),
   (SyncCore.Index.Prim.addEverywhere (n+1) (n+1)),
   (SyncCore.Index.Prim.addEverywhere n (n+2)),
   (SyncCore.Index.Prim.addIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.addIn (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.addIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+2) (n+2)),
   (SyncCore.Index.Prim.addIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+3)),
   (SyncCore.Index.Prim.addThreadEverywhere n (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.addThreadEverywhere (n+1) (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.addThreadEverywhere n (n+2) (n+2) (n+3)),
   (SyncCore.Index.Prim.addThreadEverywhere n (n+1) (n+3) (n+3)),
   (SyncCore.Index.Prim.addThreadEverywhere n (n+1) (n+2) (n+4)),
   (SyncCore.Index.Prim.addThreadTags n (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.addThreadTags (n+1) (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.addThreadTags n (n+2) (n+2) (n+3)),
   (SyncCore.Index.Prim.addThreadTags n (n+1) (n+3) (n+3)),
   (SyncCore.Index.Prim.addThreadTags n (n+1) (n+2) (n+4)),
   (SyncCore.Index.Prim.removeEverywhere n (n+1)),
   (SyncCore.Index.Prim.removeEverywhere (n+1) (n+1)),
   (SyncCore.Index.Prim.removeEverywhere n (n+2)),
   (SyncCore.Index.Prim.removeThreadEverywhere n (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.removeThreadEverywhere (n+1) (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.removeThreadEverywhere n (n+2) (n+2) (n+3)),
   (SyncCore.Index.Prim.removeThreadEverywhere n (n+1) (n+3) (n+3)),
   (SyncCore.Index.Prim.removeThreadEverywhere n (n+1) (n+2) (n+4)),
   (SyncCore.Index.Prim.removeIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.removeIn (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.removeIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+2) (n+2)),
   (SyncCore.Index.Prim.removeIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+3)),
   (SyncCore.Index.Prim.removeWritten n (n+1)),
   (SyncCore.Index.Prim.removeWritten (n+1) (n+1)),
   (SyncCore.Index.Prim.removeWritten n (n+2)),
   (SyncCore.Index.Prim.setAnchor n),
   (SyncCore.Index.Prim.setAnchor (n+1)),
   (SyncCore.Index.Prim.setMark n (n+1)),
   (SyncCore.Index.Prim.setMark (n+1) (n+1)),
   (SyncCore.Index.Prim.setMark n (n+2)),
   (SyncCore.Index.Prim.noteStored n),
   (SyncCore.Index.Prim.noteStored (n+1)),
   (SyncCore.Index.Prim.noteDeleted n),
   (SyncCore.Index.Prim.noteDeleted (n+1)),
   (SyncCore.Index.Prim.noteCleared : SyncCore.Index.Prim),
   (SyncCore.Index.Prim.dropMarks n),
   (SyncCore.Index.Prim.dropMarks (n+1))]

private def printedIndexPrim (n : Nat) : List (SyncCore.Index.Prim) :=
  [(SyncCore.Index.Prim.add (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.addEverywhere n (n+1)),
   (SyncCore.Index.Prim.addIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.addThreadEverywhere n (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.addThreadTags n (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.removeEverywhere n (n+1)),
   (SyncCore.Index.Prim.removeThreadEverywhere n (n+1) (n+2) (n+3)),
   (SyncCore.Index.Prim.removeIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Index.Prim.removeWritten n (n+1)),
   (SyncCore.Index.Prim.setAnchor n),
   (SyncCore.Index.Prim.setMark n (n+1)),
   (SyncCore.Index.Prim.noteStored n),
   (SyncCore.Index.Prim.noteDeleted n),
   (SyncCore.Index.Prim.noteCleared : SyncCore.Index.Prim),
   (SyncCore.Index.Prim.dropMarks n)]

private def allIndexIdRange (n : Nat) : List (SyncCore.Index.IdRange) :=
  [(SyncCore.Index.IdRange.mk n (n+1)),
   (SyncCore.Index.IdRange.mk (n+1) (n+1)),
   (SyncCore.Index.IdRange.mk n (n+2))]

private def printedIndexIdRange (n : Nat) : List (SyncCore.Index.IdRange) :=
  [(SyncCore.Index.IdRange.mk n (n+1))]

private def allIndexFillRead (n : Nat) : List (SyncCore.Index.FillRead) :=
  [(SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk none (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some (n+1)) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) none (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+2)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) none (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+3)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+4) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) none (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+5)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+6) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+7) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) []),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+8) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)]), (SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])])]

private def printedIndexFillRead (n : Nat) : List (SyncCore.Index.FillRead) :=
  [(SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])]),
   (SyncCore.Index.FillRead.mk none none none (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) none (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) []),
   (SyncCore.Index.FillRead.mk (some n) (some (n+1)) (some (n+2)) (SyncCore.Index.Space.mk (n+3) (n+4) (n+5)) (some (n+4)) (n+5) (SyncCore.Index.IdRange.mk (n+6) (n+7)) [(SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)]), (SyncCore.Index.Item.mk (n+8) true (n+9) [(n+10)] [(n+11)]), (SyncCore.Index.Item.mk (n+7) true (n+9) [(n+10)] [(n+11)])])]

private def allIndexMarkRead (n : Nat) : List (SyncCore.Index.MarkRead) :=
  [(SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk none (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk (some (n+1)) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk (some n) (n+2) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk (some n) (n+1) [] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+3) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3)), (SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] []),
   (SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+4) (n+4))]),
   (SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4)), (SyncCore.Index.IdRange.mk (n+3) (n+4))])]

private def printedIndexMarkRead (n : Nat) : List (SyncCore.Index.MarkRead) :=
  [(SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4))]),
   (SyncCore.Index.MarkRead.mk none (n+1) [] []),
   (SyncCore.Index.MarkRead.mk (some n) (n+1) [(SyncCore.Index.IdRange.mk (n+2) (n+3)), (SyncCore.Index.IdRange.mk (n+3) (n+3)), (SyncCore.Index.IdRange.mk (n+2) (n+3))] [(SyncCore.Index.IdRange.mk (n+3) (n+4)), (SyncCore.Index.IdRange.mk (n+4) (n+4)), (SyncCore.Index.IdRange.mk (n+3) (n+4))])]

private def ixNum (n : Nat) : String := if n == 2147483646 then "T" else toString n

private def ixSpace (s : Index.Space) : String := s!"{s.thread}.{s.tag}.{s.custom}"

private def ixPrim : Index.Prim → String
  | .add sp lo hi => s!"A({ixSpace sp},{ixNum lo},{ixNum hi})"
  | .addEverywhere lo hi => s!"E({ixNum lo},{ixNum hi})"
  | .addIn sp lo hi => s!"I({ixSpace sp},{ixNum lo},{ixNum hi})"
  | .addThreadEverywhere th c lo hi => s!"T({th},{c},{ixNum lo},{ixNum hi})"
  | .addThreadTags th c lo hi => s!"G({th},{c},{ixNum lo},{ixNum hi})"
  | .removeEverywhere lo hi => s!"RE({ixNum lo},{ixNum hi})"
  | .removeThreadEverywhere th c lo hi => s!"RT({th},{c},{ixNum lo},{ixNum hi})"
  | .removeIn sp lo hi => s!"RI({ixSpace sp},{ixNum lo},{ixNum hi})"
  | .removeWritten lo hi => s!"RW({ixNum lo},{ixNum hi})"
  | .setAnchor a => s!"anchor={ixNum a}"
  | .setMark th m => s!"mark({th},{m})"
  | .noteStored i => s!"+{i}"
  | .noteDeleted i => s!"-{i}"
  | .noteCleared => "clear"
  | .dropMarks th => s!"drop {th}"

private def ixPrims (a : Array Index.Prim) : String := "[" ++ ", ".intercalate (a.toList.map ixPrim) ++ "]"

private def ixRanges (l : List (Nat × Nat)) : String := "[" ++ ",".intercalate (l.map fun p => s!"{p.1}-{p.2}") ++ "]"

@[noinline, nospecialize]
private def ixTwice (earlier later : Unit → List String) : String :=
  let first := " ; ".intercalate (earlier ())
  let second := " ; ".intercalate (later ())
  if first == second then first else "differ " ++ first ++ " ~ " ++ second

@[noinline, nospecialize]
private def ixBoth (run : Unit → List String) : String := ixTwice run run

private def ixItem (id : Nat) (stored : Bool := false) (thread : Nat := 0) (tags : List Nat := [])
    (custom : List Nat := []) : Index.Item :=
  ⟨id, stored, thread, tags, custom⟩

private def ixStore (anchor newest above batch : Option Nat) (items : List Index.Item)
    (threads : List Index.ThreadMark := []) : Index.StoreView :=
  ⟨anchor, newest, above, batch, threads, items⟩

private def ixFill (anchor newest above : Option Nat) (space : Index.Space) (spaceNewest : Option Nat) (mark lo hi : Nat)
    (items : List Index.Item) : Index.FillRead :=
  ⟨anchor, newest, above, space, spaceNewest, mark, ⟨lo, hi⟩, items⟩

private def ixMain : Index.Space := ⟨0, 0, 0⟩

private def ixRangeCase (n : Nat) : String :=
  let holes : List (Nat × Nat) := [(1, 4), (6, 9), (12, 20)]
  let parts : List (Nat × Nat) := [(3, 4), (7, 7)]
  let item := ixItem 10 false (n - 1) [1] [2]
  let loose := ixItem n false 0 [] [n]
  ixBoth fun _ =>
    [ixRanges (Index.withoutRange holes 3 13), ixRanges (Index.notCovered parts 1 9), ixRanges (Index.notCovered parts n 4),
     ",".intercalate (item.otherSpaces.map ixSpace), ",".intercalate (loose.otherSpaces.map ixSpace)]

private def ixAnchorCase (n : Nat) : String :=
  let raised : Index.AnchorView := ⟨some n, some 20, some 10⟩
  let empty : Index.AnchorView := ⟨none, none, none⟩
  let top : Index.AnchorView := ⟨some 1, some 20, none⟩
  let marked : Index.MarkRead := ⟨some 3, n, [⟨6, 8⟩], [⟨9, 12⟩]⟩
  let holed : Index.MarkRead := ⟨none, 0, [⟨8, 9⟩], [⟨1, 5⟩]⟩
  ixBoth fun _ =>
    [ixPrims (Index.raiseAnchor raised), ixPrims (Index.raiseAnchor empty), ixPrims (Index.writeAnchor top 7),
     ixPrims (Index.writeAnchor top 20), ixPrims (Index.raiseMark marked 2 8), ixPrims (Index.raiseMark marked 2 10),
     ixPrims (Index.raiseMark marked 2 n), ixPrims (Index.raiseMark holed 2 9)]

private def ixRandomCase (n : Nat) : String :=
  let r1 := ixStore (some n) (some 8) none none [ixItem 6]
  let r2 := ixStore none none none none [ixItem 6 false 4 [1]]
  let r3 := ixStore (some n) (some n) none none [ixItem 3]
  let r4 := ixStore (some 1) none none none [ixItem 2]
  let r5 := ixStore none none none none [ixItem 1]
  ixBoth fun _ =>
    [ixPrims (Index.random r1), ixPrims (Index.random r2), ixPrims (Index.random r3), ixPrims (Index.random r4),
     ixPrims (Index.random r5)]

private def ixInOrderCase (n : Nat) : String :=
  let i1 := ixStore (some 1) (some 4) none none []
  let i2 := ixStore none none none none [ixItem 7, ixItem 9 true] [⟨4, 2, 0⟩]
  let i3 := ixStore (some n) (some 20) (some 6) (some 12) [ixItem 8]
  let i4 := ixStore (some 10) (some 20) (some 11) none [ixItem 8 false 4]
  let i5 := ixStore none (some 30) none (some 25) [ixItem 7]
  ixBoth fun _ =>
    [ixPrims (Index.inOrder i1), ixPrims (Index.inOrder i2), ixPrims (Index.inOrder i3), ixPrims (Index.inOrder i4),
     ixPrims (Index.inOrder i5)]

private def ixUpperCase (n : Nat) : String :=
  let u1 := ixStore (some 1) (some 4) none none []
  let u2 := ixStore none none none none [ixItem 1]
  let u3 := ixStore (some 1) none none none [ixItem 2]
  let u4 := ixStore (some 1) (some 9) (some 3) none [ixItem 9 true]
  let u5 := ixStore (some n) (some 20) (some 7) none [ixItem 8]
  let u6 := ixStore none none (some n) none [ixItem 3]
  ixBoth fun _ =>
    [ixPrims (Index.upper u1), ixPrims (Index.upper u2), ixPrims (Index.upper u3), ixPrims (Index.upper u4),
     ixPrims (Index.upper u5), ixPrims (Index.upper u6)]

private def ixFillCase (n : Nat) : String :=
  let thread : Index.Space := ⟨n - 1, 0, 0⟩
  let f1 := ixFill (some 2) (some 4) none ixMain none 0 8 12 [ixItem 9 false 0 [1], ixItem 11 true]
  let f2 := ixFill (some 2) (some 9) (some 20) ixMain none 0 n 12 [ixItem 7, ixItem 10]
  let f3 := ixFill none none (some 1) ixMain none 0 3 4 []
  let f3b := ixFill none none (some n) ixMain none 0 30 40 [ixItem 35]
  let f4 := ixFill (some 2) none none thread (some 6) 8 10 12 [ixItem 11 false 4 [1]]
  let f5 := ixFill (some 2) (some 2) none thread none 0 1 3 [ixItem 3 false 4]
  let f6 := ixFill none none none ixMain none 0 3 6 [ixItem n]
  let f7 := ixFill none none none thread none 0 1 2 []
  let f8 := ixFill (some (n + 4)) (some 4) none ixMain none 0 20 25 []
  ixBoth fun _ =>
    [ixPrims (Index.fill f1), ixPrims (Index.fill f2), ixPrims (Index.fill f3), ixPrims (Index.fill f3b),
     ixPrims (Index.fill f4), ixPrims (Index.fill f5), ixPrims (Index.fill f6), ixPrims (Index.fill f7),
     ixPrims (Index.fill f8)]

private def ixClearCase (n : Nat) : String :=
  let none' : Index.ClearView := ⟨none, none, [], []⟩
  let set : Index.ClearView := ⟨some (n + 4), some 3, [], []⟩
  let chat : Index.ClearView := ⟨some n, some 9, [⟨4, 7, 0⟩], []⟩
  let thread : Index.ClearView := ⟨none, none, [], [ixItem 8 false 4 [1], ixItem 6 true 4]⟩
  ixBoth fun _ =>
    [ixPrims (Index.clearTo none' 0), ixPrims (Index.clearTo none' n), ixPrims (Index.clearTo set n),
     ixPrims (Index.clear chat 0), ixPrims (Index.clear none' 0), ixPrims (Index.clear thread 4),
     ixPrims (Index.clear none' 4)]

private def ixHoleCase (n : Nat) : String :=
  let spaces : List Index.Space := [ixMain, ⟨n, 0, 0⟩, ⟨n, 1, 0⟩, ⟨0, 0, 3⟩]
  let marks : Array Index.ThreadMark := #[⟨4, 7, 0⟩, ⟨0, 0, 3⟩]
  ixBoth fun _ =>
    ixPrims (Index.addHole ixMain (n + 1) n) ::
      spaces.map (fun sp => ixPrims (Index.addHole sp 1 2)) ++
      [ixPrims (Index.addHoleEverywhere marks 1 9), ixPrims (Index.closeRange ixMain (n + 1) n)] ++
      spaces.map (fun sp => ixPrims (Index.closeRange sp 1 2))

private def ixStartCase (n : Nat) : String :=
  let start : Index.StartView := ⟨[⟨4, 0, 0⟩, ⟨0, 1, 0⟩]⟩
  let held := ixStore (some 2) none none none [ixItem 9 true]
  let fresh := ixStore (some 2) none none none [ixItem 9]
  let unset := ixStore none none none none [ixItem n]
  let two := ixStore none none none none [ixItem 6, ixItem 7]
  let empty := ixStore none none none none []
  let joined : Array Index.Space := #[⟨0, 1, 0⟩, ⟨4, 0, 0⟩]
  ixBoth fun _ =>
    [ixPrims (Index.historyStart start 0 n), ixPrims (Index.historyStart start 4 n), ixPrims (Index.retag held joined),
     ixPrims (Index.retag fresh joined), ixPrims (Index.retag two joined), ixPrims (Index.sentInPlace held false),
     ixPrims (Index.sentInPlace fresh true), ixPrims (Index.sentInPlace fresh false),
     ixPrims (Index.sentInPlace unset false), ixPrims (Index.sentInPlace two false),
     ixPrims (Index.sentInPlace empty false), ixPrims (Index.retag empty joined)]

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "ranges" => return ixRangeCase n
  | "anchor" => return ixAnchorCase n
  | "random" => return ixRandomCase n
  | "inorder" => return ixInOrderCase n
  | "upper" => return ixUpperCase n
  | "fill" => return ixFillCase n
  | "clear" => return ixClearCase n
  | "holes" => return ixHoleCase n
  | "start" => return ixStartCase n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Index.Space"] => return agree (table @SyncCore.Index.instDecidableEqSpace (allIndexSpace n) (allIndexSpace m)) [table @SyncCore.Index.instDecidableEqSpace.decEq (allIndexSpace n) (allIndexSpace m)]
  | ["repr", "Index.Space"] => let xs := printedIndexSpace n; return agree (shows @SyncCore.Index.instReprSpace.repr xs) [showsAt (@SyncCore.Index.instReprSpace).reprPrec 0 xs]
  | ["argument", "Index.Space"] => return showsAt @SyncCore.Index.instReprSpace.repr 1024 (printedIndexSpace n)
  | ["default", "Index.Space"] => return shows (@SyncCore.Index.instReprSpace).reprPrec [(@SyncCore.Index.instInhabitedSpace).default, @SyncCore.Index.instInhabitedSpace.default]
  | ["eq", "Index.Item"] => return agree (table @SyncCore.Index.instDecidableEqItem (allIndexItem n) (allIndexItem m)) [table @SyncCore.Index.instDecidableEqItem.decEq (allIndexItem n) (allIndexItem m)]
  | ["repr", "Index.Item"] => let xs := printedIndexItem n; return agree (shows @SyncCore.Index.instReprItem.repr xs) [showsAt (@SyncCore.Index.instReprItem).reprPrec 0 xs]
  | ["argument", "Index.Item"] => return showsAt @SyncCore.Index.instReprItem.repr 1024 (printedIndexItem n)
  | ["default", "Index.Item"] => return shows (@SyncCore.Index.instReprItem).reprPrec [(@SyncCore.Index.instInhabitedItem).default, @SyncCore.Index.instInhabitedItem.default]
  | ["eq", "Index.ThreadMark"] => return agree (table @SyncCore.Index.instDecidableEqThreadMark (allIndexThreadMark n) (allIndexThreadMark m)) [table @SyncCore.Index.instDecidableEqThreadMark.decEq (allIndexThreadMark n) (allIndexThreadMark m)]
  | ["repr", "Index.ThreadMark"] => let xs := printedIndexThreadMark n; return agree (shows @SyncCore.Index.instReprThreadMark.repr xs) [showsAt (@SyncCore.Index.instReprThreadMark).reprPrec 0 xs]
  | ["argument", "Index.ThreadMark"] => return showsAt @SyncCore.Index.instReprThreadMark.repr 1024 (printedIndexThreadMark n)
  | ["default", "Index.ThreadMark"] => return shows (@SyncCore.Index.instReprThreadMark).reprPrec [(@SyncCore.Index.instInhabitedThreadMark).default, @SyncCore.Index.instInhabitedThreadMark.default]
  | ["eq", "Index.StoreView"] => return agree (table @SyncCore.Index.instDecidableEqStoreView (allIndexStoreView n) (allIndexStoreView m)) [table @SyncCore.Index.instDecidableEqStoreView.decEq (allIndexStoreView n) (allIndexStoreView m)]
  | ["repr", "Index.StoreView"] => let xs := printedIndexStoreView n; return agree (shows @SyncCore.Index.instReprStoreView.repr xs) [showsAt (@SyncCore.Index.instReprStoreView).reprPrec 0 xs]
  | ["argument", "Index.StoreView"] => return showsAt @SyncCore.Index.instReprStoreView.repr 1024 (printedIndexStoreView n)
  | ["default", "Index.StoreView"] => return shows (@SyncCore.Index.instReprStoreView).reprPrec [(@SyncCore.Index.instInhabitedStoreView).default, @SyncCore.Index.instInhabitedStoreView.default]
  | ["eq", "Index.FillView"] => return agree (table @SyncCore.Index.instDecidableEqFillView (allIndexFillView n) (allIndexFillView m)) [table @SyncCore.Index.instDecidableEqFillView.decEq (allIndexFillView n) (allIndexFillView m)]
  | ["repr", "Index.FillView"] => let xs := printedIndexFillView n; return agree (shows @SyncCore.Index.instReprFillView.repr xs) [showsAt (@SyncCore.Index.instReprFillView).reprPrec 0 xs]
  | ["argument", "Index.FillView"] => return showsAt @SyncCore.Index.instReprFillView.repr 1024 (printedIndexFillView n)
  | ["default", "Index.FillView"] => return shows (@SyncCore.Index.instReprFillView).reprPrec [(@SyncCore.Index.instInhabitedFillView).default, @SyncCore.Index.instInhabitedFillView.default]
  | ["eq", "Index.AnchorView"] => return agree (table @SyncCore.Index.instDecidableEqAnchorView (allIndexAnchorView n) (allIndexAnchorView m)) [table @SyncCore.Index.instDecidableEqAnchorView.decEq (allIndexAnchorView n) (allIndexAnchorView m)]
  | ["repr", "Index.AnchorView"] => let xs := printedIndexAnchorView n; return agree (shows @SyncCore.Index.instReprAnchorView.repr xs) [showsAt (@SyncCore.Index.instReprAnchorView).reprPrec 0 xs]
  | ["argument", "Index.AnchorView"] => return showsAt @SyncCore.Index.instReprAnchorView.repr 1024 (printedIndexAnchorView n)
  | ["default", "Index.AnchorView"] => return shows (@SyncCore.Index.instReprAnchorView).reprPrec [(@SyncCore.Index.instInhabitedAnchorView).default, @SyncCore.Index.instInhabitedAnchorView.default]
  | ["eq", "Index.MarkView"] => return agree (table @SyncCore.Index.instDecidableEqMarkView (allIndexMarkView n) (allIndexMarkView m)) [table @SyncCore.Index.instDecidableEqMarkView.decEq (allIndexMarkView n) (allIndexMarkView m)]
  | ["repr", "Index.MarkView"] => let xs := printedIndexMarkView n; return agree (shows @SyncCore.Index.instReprMarkView.repr xs) [showsAt (@SyncCore.Index.instReprMarkView).reprPrec 0 xs]
  | ["argument", "Index.MarkView"] => return showsAt @SyncCore.Index.instReprMarkView.repr 1024 (printedIndexMarkView n)
  | ["default", "Index.MarkView"] => return shows (@SyncCore.Index.instReprMarkView).reprPrec [(@SyncCore.Index.instInhabitedMarkView).default, @SyncCore.Index.instInhabitedMarkView.default]
  | ["eq", "Index.StartView"] => return agree (table @SyncCore.Index.instDecidableEqStartView (allIndexStartView n) (allIndexStartView m)) [table @SyncCore.Index.instDecidableEqStartView.decEq (allIndexStartView n) (allIndexStartView m)]
  | ["repr", "Index.StartView"] => let xs := printedIndexStartView n; return agree (shows @SyncCore.Index.instReprStartView.repr xs) [showsAt (@SyncCore.Index.instReprStartView).reprPrec 0 xs]
  | ["argument", "Index.StartView"] => return showsAt @SyncCore.Index.instReprStartView.repr 1024 (printedIndexStartView n)
  | ["default", "Index.StartView"] => return shows (@SyncCore.Index.instReprStartView).reprPrec [(@SyncCore.Index.instInhabitedStartView).default, @SyncCore.Index.instInhabitedStartView.default]
  | ["eq", "Index.ClearView"] => return agree (table @SyncCore.Index.instDecidableEqClearView (allIndexClearView n) (allIndexClearView m)) [table @SyncCore.Index.instDecidableEqClearView.decEq (allIndexClearView n) (allIndexClearView m)]
  | ["repr", "Index.ClearView"] => let xs := printedIndexClearView n; return agree (shows @SyncCore.Index.instReprClearView.repr xs) [showsAt (@SyncCore.Index.instReprClearView).reprPrec 0 xs]
  | ["argument", "Index.ClearView"] => return showsAt @SyncCore.Index.instReprClearView.repr 1024 (printedIndexClearView n)
  | ["default", "Index.ClearView"] => return shows (@SyncCore.Index.instReprClearView).reprPrec [(@SyncCore.Index.instInhabitedClearView).default, @SyncCore.Index.instInhabitedClearView.default]
  | ["eq", "Index.Prim"] => return agree (table @SyncCore.Index.instDecidableEqPrim (allIndexPrim n) (allIndexPrim m)) [table @SyncCore.Index.instDecidableEqPrim.decEq (allIndexPrim n) (allIndexPrim m)]
  | ["repr", "Index.Prim"] => let xs := printedIndexPrim n; return agree (shows @SyncCore.Index.instReprPrim.repr xs) [showsAt (@SyncCore.Index.instReprPrim).reprPrec 0 xs]
  | ["argument", "Index.Prim"] => return showsAt @SyncCore.Index.instReprPrim.repr 1024 (printedIndexPrim n)
  | ["match", "Index.Prim"] => return String.intercalate "," [dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Index.Prim.add (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "add"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Index.Prim.addEverywhere n (n+1)) rfl (PULift.up fun _ _ => "addEverywhere"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Index.Prim.addIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "addIn"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Index.Prim.addThreadEverywhere n (n+1) (n+2) (n+3)) rfl (PULift.up fun _ _ _ _ => "addThreadEverywhere"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 4 (SyncCore.Index.Prim.addThreadTags n (n+1) (n+2) (n+3)) rfl (PULift.up fun _ _ _ _ => "addThreadTags"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 5 (SyncCore.Index.Prim.removeEverywhere n (n+1)) rfl (PULift.up fun _ _ => "removeEverywhere"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 6 (SyncCore.Index.Prim.removeThreadEverywhere n (n+1) (n+2) (n+3)) rfl (PULift.up fun _ _ _ _ => "removeThreadEverywhere"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 7 (SyncCore.Index.Prim.removeIn (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "removeIn"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 8 (SyncCore.Index.Prim.removeWritten n (n+1)) rfl (PULift.up fun _ _ => "removeWritten"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 9 (SyncCore.Index.Prim.setAnchor n) rfl (PULift.up fun _ => "setAnchor"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 10 (SyncCore.Index.Prim.setMark n (n+1)) rfl (PULift.up fun _ _ => "setMark"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 11 (SyncCore.Index.Prim.noteStored n) rfl (PULift.up fun _ => "noteStored"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 12 (SyncCore.Index.Prim.noteDeleted n) rfl (PULift.up fun _ => "noteDeleted"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 13 (SyncCore.Index.Prim.noteCleared : SyncCore.Index.Prim) rfl (PULift.up "noteCleared"),
      dispatch (Args := SyncCore.Index.Prim.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Index.Prim.ctorIdx)
        (@SyncCore.Index.Prim.ctorElim  (motive := fun _ => String)) 14 (SyncCore.Index.Prim.dropMarks n) rfl (PULift.up fun _ => "dropMarks")]
  | ["default", "Index.Prim"] => return shows (@SyncCore.Index.instReprPrim).reprPrec [(@SyncCore.Index.instInhabitedPrim).default, @SyncCore.Index.instInhabitedPrim.default]
  | ["eq", "Index.IdRange"] => return agree (table @SyncCore.Index.instDecidableEqIdRange (allIndexIdRange n) (allIndexIdRange m)) [table @SyncCore.Index.instDecidableEqIdRange.decEq (allIndexIdRange n) (allIndexIdRange m)]
  | ["repr", "Index.IdRange"] => let xs := printedIndexIdRange n; return agree (shows @SyncCore.Index.instReprIdRange.repr xs) [showsAt (@SyncCore.Index.instReprIdRange).reprPrec 0 xs]
  | ["argument", "Index.IdRange"] => return showsAt @SyncCore.Index.instReprIdRange.repr 1024 (printedIndexIdRange n)
  | ["default", "Index.IdRange"] => return shows (@SyncCore.Index.instReprIdRange).reprPrec [(@SyncCore.Index.instInhabitedIdRange).default, @SyncCore.Index.instInhabitedIdRange.default]
  | ["eq", "Index.FillRead"] => return agree (table @SyncCore.Index.instDecidableEqFillRead (allIndexFillRead n) (allIndexFillRead m)) [table @SyncCore.Index.instDecidableEqFillRead.decEq (allIndexFillRead n) (allIndexFillRead m)]
  | ["repr", "Index.FillRead"] => let xs := printedIndexFillRead n; return agree (shows @SyncCore.Index.instReprFillRead.repr xs) [showsAt (@SyncCore.Index.instReprFillRead).reprPrec 0 xs]
  | ["argument", "Index.FillRead"] => return showsAt @SyncCore.Index.instReprFillRead.repr 1024 (printedIndexFillRead n)
  | ["default", "Index.FillRead"] => return shows (@SyncCore.Index.instReprFillRead).reprPrec [(@SyncCore.Index.instInhabitedFillRead).default, @SyncCore.Index.instInhabitedFillRead.default]
  | ["eq", "Index.MarkRead"] => return agree (table @SyncCore.Index.instDecidableEqMarkRead (allIndexMarkRead n) (allIndexMarkRead m)) [table @SyncCore.Index.instDecidableEqMarkRead.decEq (allIndexMarkRead n) (allIndexMarkRead m)]
  | ["repr", "Index.MarkRead"] => let xs := printedIndexMarkRead n; return agree (shows @SyncCore.Index.instReprMarkRead.repr xs) [showsAt (@SyncCore.Index.instReprMarkRead).reprPrec 0 xs]
  | ["argument", "Index.MarkRead"] => return showsAt @SyncCore.Index.instReprMarkRead.repr 1024 (printedIndexMarkRead n)
  | ["default", "Index.MarkRead"] => return shows (@SyncCore.Index.instReprMarkRead).reprPrec [(@SyncCore.Index.instInhabitedMarkRead).default, @SyncCore.Index.instInhabitedMarkRead.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
