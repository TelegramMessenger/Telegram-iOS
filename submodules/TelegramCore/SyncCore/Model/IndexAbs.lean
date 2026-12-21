import Model.IndexModel
import Model.HoleStoreRun
import SyncCore.Index.Host

/-!
The trusted base's unit tests (phase C4a.2, Task 12; the proved-store design's §5, "the views" and "the primitives"):
Postbox's tables read as the model's store (`abs`, the design's §4.2), so that each view Postbox reads can be compared
with the view the model reads off that store (`HStore.storeView` and the others) and each primitive Postbox writes with
`Prim.apply`. The Swift side (`submodules/Postbox/Tests/ProvedIndexTrustedRowsTests.swift`) reads a chat's tables into
an `AbsStore` and asks for the texts below: a store's (`absStoreText`), a primitive's result (`absApplyText`), the view
the model reads (`abs…ViewText`) and the view Postbox read (`…Text` of the bindings' value). Every text is made here, so
the two sides cannot differ in format.
-/

namespace Model

open SyncCore.History (listMax topId)

/-- A space written down beside the main history, as Postbox's tables hold it: a thread (0 for none), a tag (0 for
none), a custom tag (0 for none, else its `MessageCustomTagIdTable` id + 1) and its holes. -/
structure AbsSpace where
  thread : Nat
  tag : Nat
  custom : Nat
  holes : Array SyncCore.Index.IdRange
  deriving Repr, Inhabited

/-- A thread's fill mark (below `Int32.max`: Postbox's `Int32.max` is none, and crosses as no mark). -/
structure AbsMark where
  thread : Nat
  mark : Nat
  deriving Repr, Inhabited

/-- A chat's index as Postbox's tables hold it (`abs`): its stored messages with their spaces (`HoleMsg`: the thread 0
when the seed gives it no holes, the tags a mask of the seed's hole tags, the custom tags' ids when the seed holes the
whole chat's custom spaces); the anchor as a read gives it (the row, or the seed's initial one, which the first read
stores); the main history's holes (one hole over every id when the chat's hole index is not initialized); every other
space written down: each hole tag's when the chat's hole index is initialized; each thread's own space when its hole
index is initialized or it stores a message (one hole over every id when not initialized), each of its seeded tag
spaces; each initialized custom tag space; the threads' fill marks. -/
structure AbsStore where
  msgs : Array HoleMsg
  anchor : Option Nat
  main : Array SyncCore.Index.IdRange
  spaces : Array AbsSpace
  marks : Array AbsMark
  deriving Repr, Inhabited

/-- The ranges as the model holds them. -/
def absRanges (l : Array SyncCore.Index.IdRange) : List (Nat × Nat) := l.toList.map SyncCore.Index.IdRange.pair

/-- The model's store of Postbox's tables. -/
def AbsStore.toHStore (a : AbsStore) : HStore :=
  { stored := a.msgs.toList.map (·.id)
    holes := absRanges a.main
    synced := a.anchor
    spaceHoles := a.spaces.toList.map fun sp => (holeSpace sp.thread sp.tag sp.custom, absRanges sp.holes)
    marks := a.marks.toList.map fun m => (m.thread, m.mark) }

/-- A message's spaces as the model takes them. -/
def HoleMsg.msgSpaces (m : HoleMsg) : MsgSpaces :=
  { thread := if m.thread == 0 then none else some m.thread, tags := hTags.filter fun b => Nat.land m.tags b != 0,
    custom := m.custom.toList }

/-- The spaces of each id: a message of `batch` first (a batch's messages, as they will be stored), then a stored one's,
else the main history's alone. -/
def AbsStore.spacesOf (a : AbsStore) (batch : Array HoleMsg) (id : Nat) : MsgSpaces :=
  match batch.toList.find? (·.id == id) with
  | some m => m.msgSpaces
  | none => match a.msgs.toList.find? (·.id == id) with
    | some m => m.msgSpaces
    | none => {}

/-! ## Texts -/

/-- Sorted, without repeats. -/
def sortedNats (l : List Nat) : List Nat := (l.mergeSort (· ≤ ·)).eraseDups

/-- Sorted, without repeats. -/
def sortedStrings (l : List String) : List String := (l.mergeSort fun x y => decide (x ≤ y)).eraseDups

/-- The ids `l` covers, as sorted disjoint ranges with no two adjacent (Postbox's merging; the model's lists may overlap
or touch): equal exactly when the covered ids are. -/
def normRanges (l : List (Nat × Nat)) : List (Nat × Nat) :=
  let sorted := (l.filter fun r => r.1 ≤ r.2).mergeSort fun x y => x.1 ≤ y.1
  (sorted.foldl (fun (acc : List (Nat × Nat)) r =>
    match acc with
    | last :: rest => if r.1 ≤ last.2 + 1 then (last.1, max last.2 r.2) :: rest else r :: acc
    | [] => [r]) []).reverse

def rangesText (l : List (Nat × Nat)) : String :=
  "[" ++ ",".intercalate ((normRanges l).map fun r => if r.1 = r.2 then toString r.1 else s!"{r.1}-{r.2}") ++ "]"

def optText : Option Nat → String
  | some n => toString n
  | none => "-"

def natsText (l : List Nat) : String := "[" ++ ",".intercalate (l.map toString) ++ "]"

/-- A space `thread/tag/custom` (an index space). -/
def spaceText (sp : SyncCore.Index.Space) : String := s!"{sp.thread}/{sp.tag}/{sp.custom}"

/-- A store's text, equal exactly when the two stores say the same (the design's §4.2 `≈`): the stored ids, the anchor,
the fill marks (a mark of 0 is none), the main history's holes, and the holes of each space written down but one whose
holes cover every id, as the ids they cover (a space not written down is one hole over every id, so one written with
that hole says the same). `unverified` and `behind` have no Postbox field. -/
def absText (s : HStore) : String :=
  let spaces := sortedStrings ((s.spaceHoles.filter fun e => normRanges e.2 != [(1, topId)]).map fun e =>
    s!" {spaceText (Space.toIndex e.1)}={rangesText e.2}")
  let marks := (s.marks.filter fun m => m.2 != 0).map fun m => s!"{m.1}:{m.2}"
  s!"stored={natsText (sortedNats s.stored)} anchor={optText s.synced} main={rangesText s.holes}" ++
    String.join spaces ++ " marks=[" ++ ",".intercalate (sortedStrings marks) ++ "]"

/-- A store's text. -/
def absStoreText (a : AbsStore) : String := absText a.toHStore

/-- A primitive's result's text: `Prim.apply` on the store. -/
def absApplyText (a : AbsStore) (p : SyncCore.Index.Prim) : String := absText (Prim.apply a.toHStore p)

def itemText (i : SyncCore.Index.Item) : String :=
  s!"{i.id}:{i.stored}:{i.thread}:{natsText (sortedNats i.tags)}:{natsText (sortedNats i.custom)}"

/-- Threads as a set (each decision's writes over them commute and repeat harmlessly: `everyHoles`). -/
def threadsText (l : List SyncCore.Index.ThreadMark) : String :=
  "[" ++ ",".intercalate (sortedStrings (l.map fun t => s!"{t.thread}/{t.custom}:{t.mark}")) ++ "]"

/-- A store's view, with the facts a decision reads: the batch's items in its order (a decision folds them in it) and
the anchor always; the newest stored id and the lowest main hole above the anchor when `anchorFacts` (every store's but
a retag's and a sent message's: `decideRetag_frame`, `decideSentInPlace_frame`); the lowest main hole above the batch
and the threads when `batchFacts` (in-order delivery's: `decideRandom_frame`, `decideUpper_frame`). -/
def storeViewText (v : SyncCore.Index.StoreView) (anchorFacts batchFacts : Bool) : String :=
  s!"anchor={optText v.anchor}" ++
    (if anchorFacts then s!" newest={optText v.newest} aboveAnchor={optText v.lowestAboveAnchor}" else "") ++
    (if batchFacts then s!" aboveBatch={optText v.lowestAboveBatch} threads={threadsText v.threads}" else "") ++
    " items=[" ++ ",".intercalate (v.items.map itemText) ++ "]"

/-- A fill's view: its space's newest as the decision reads it, through the floor's maximum with the anchor and the mark
(`decideFill_frame`: Postbox's read is exact only above them). -/
def fillReadText (v : SyncCore.Index.FillRead) : String :=
  s!"anchor={optText v.anchor} newest={optText v.newest} aboveAnchor={optText v.lowestAboveAnchor} " ++
    s!"space={spaceText v.space} floor={max (max (v.anchor.getD 0) (v.spaceNewest.getD 0)) v.mark} mark={v.mark} " ++
    s!"closed={v.closed.lo}-{v.closed.hi} items=[" ++ ",".intercalate (v.items.map itemText) ++ "]"

def anchorViewText (v : SyncCore.Index.AnchorView) : String :=
  s!"anchor={optText v.anchor} newest={optText v.newest} above={optText v.lowestAbove}"

/-- A fill mark's view: what the close took and the thread's holes, as the ids they cover. -/
def markReadText (v : SyncCore.Index.MarkRead) : String :=
  s!"anchor={optText v.anchor} mark={v.mark} closed={rangesText (v.closed.map SyncCore.Index.IdRange.pair)} " ++
    s!"holes={rangesText (v.holes.map SyncCore.Index.IdRange.pair)}"

/-- A start's view: the spaces as a set (the decision's removal in each commutes). -/
def startViewText (v : SyncCore.Index.StartView) : String :=
  "spaces=[" ++ ",".intercalate (sortedStrings (v.spaces.map spaceText)) ++ "]"

/-- A clear's view: the threads as a set, the items sorted by id (the decision reads their bounds and each one's spaces,
whose writes commute). -/
def clearViewText (v : SyncCore.Index.ClearView) : String :=
  s!"anchor={optText v.anchor} newest={optText v.newest} threads={threadsText v.threads} items=[" ++
    ",".intercalate ((v.items.mergeSort fun x y => x.id ≤ y.id).map itemText) ++ "]"

/-- The threads Postbox read. -/
def threadMarksText (l : Array SyncCore.Index.ThreadMark) : String := threadsText l.toList

/-- The view a store of `batch` reads of the model's store. -/
def absStoreViewText (a : AbsStore) (batch : Array HoleMsg) (anchorFacts batchFacts : Bool) : String :=
  storeViewText (a.toHStore.storeView (a.spacesOf batch) (batch.toList.map (·.id))) anchorFacts batchFacts

/-- The view a fill of `sp` storing `page` and closing `closed` reads of the model's store. -/
def absFillViewText (a : AbsStore) (sp : SyncCore.Index.Space) (page : Array HoleMsg) (closed : SyncCore.Index.IdRange) :
    String :=
  let v := a.toHStore.fillView (a.spacesOf page) sp (page.toList.map (·.id)) closed.pair
  fillReadText
    { anchor := v.anchor, newest := v.newest, lowestAboveAnchor := v.lowestAboveAnchor, space := v.space,
      spaceNewest := v.spaceNewest, mark := v.mark, closed := ⟨v.closed.1, v.closed.2⟩, items := v.items }

/-- The view the raise on its own reads of the model's store. -/
def absRaiseViewText (a : AbsStore) : String := anchorViewText a.toHStore.raiseView

/-- The view the anchor's write of `x` reads of the model's store. -/
def absAnchorViewText (a : AbsStore) (x : Nat) : String := anchorViewText (a.toHStore.anchorView x)

/-- The view thread `th`'s fill mark's raise reads of the model's store, the close having taken `closed`. -/
def absMarkViewText (a : AbsStore) (th : Nat) (closed : Array SyncCore.Index.IdRange) : String :=
  let v := a.toHStore.markView th (absRanges closed)
  markReadText
    { anchor := v.anchor, mark := v.mark, closed := v.closed.map fun r => { lo := r.1, hi := r.2 },
      holes := v.holes.map fun r => { lo := r.1, hi := r.2 } }

/-- The value a fill's view crosses the bindings as (`absFillViewText`'s) reads back as that view: `FillRead.view` drops
nothing, so a fill Postbox read whose text is the model's reads the model's view, but for what `fillReadText` leaves out
(the space's newest id below the floor, which `decideFill_frame` proves the decision does not read). -/
theorem absFillRead_view (v : SyncCore.Index.FillView) :
    ({ anchor := v.anchor, newest := v.newest, lowestAboveAnchor := v.lowestAboveAnchor, space := v.space,
       spaceNewest := v.spaceNewest, mark := v.mark, closed := ⟨v.closed.1, v.closed.2⟩, items := v.items } :
      SyncCore.Index.FillRead).view = v := by
  cases v; rfl

/-- The value a fill mark's view crosses the bindings as (`absMarkViewText`'s) reads back as that view. -/
theorem absMarkRead_view (v : SyncCore.Index.MarkView) :
    ({ anchor := v.anchor, mark := v.mark, closed := v.closed.map fun r => ⟨r.1, r.2⟩,
       holes := v.holes.map fun r => ⟨r.1, r.2⟩ } : SyncCore.Index.MarkRead).view = v := by
  cases v; simp [SyncCore.Index.MarkRead.view, SyncCore.Index.IdRange.pair, List.map_map, Function.comp_def]

/-- The view a history's start reads of the model's store. -/
def absStartViewText (a : AbsStore) : String := startViewText a.toHStore.startView

/-- The view a clear of thread `th` (0: the whole chat) reads of the model's store. -/
def absClearViewText (a : AbsStore) (th : Nat) : String := clearViewText (a.toHStore.clearView (a.spacesOf #[]) th)

/-- The threads `addHoleInEverySpace` reads of the model's store (`HStore.threadMarks`). -/
def absThreadsText (a : AbsStore) : String := threadsText a.toHStore.threadMarks

end Model
