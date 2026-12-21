import Model.HistoryWorld
import SyncCore.Index.Store

/-!
The index's decisions against the history model (phase C4a, Task 4): an index space as the model's `Space`, what each
primitive writes to an `HStore`, the view a decision reads off a store, and the model's own run of an out-of-order store
(`HStore.storeRandom`), which `Proofs/Index/Random.lean` proves the decision's primitives refine.
-/

namespace SyncCore.Index

/-- The model's thread of an index thread `th` (0 for none) and custom tag `cu` (0 for none, else Postbox's id + 1): the
custom tag's pseudo-thread (`Model.customThread`) or the thread. -/
def threadOf (th cu : Nat) : Nat := if cu = 0 then th else Model.customBase * cu + th

/-- The model's space of an index space (0 for no thread, as test 5's `holeSpace`; a custom tag's space as its
pseudo-thread's). -/
def Space.toSpace (sp : Space) : Model.Space :=
  (if threadOf sp.thread sp.custom = 0 then none else some (threadOf sp.thread sp.custom), sp.tag)

end SyncCore.Index

namespace Model

open SyncCore.History (listMax)

/-- What a primitive writes to the model's store: a hole in one space through the fan-out (a thread's tag space only
where it is seeded, Postbox's `addIfSeeded`; the main history and every other space always), the main history's and
the tags' writes as Postbox's main table makes them, a thread's own and seeded tag spaces as its thread table does,
a hole in one named space (a thread's tag space seeded by the write) or its removal there, the interactive clear's
removal in every space written down but a custom tag's (`clearTo`'s), the anchor, a thread's fill mark, a batch's row
and the rows a deletion or a clear took, the fill marks a clear drops. -/
def Prim.apply (s : HStore) : SyncCore.Index.Prim → HStore
  | .add sp lo hi => s.addFanIn sp.toSpace lo hi
  | .addIn sp lo hi => s.addIn sp.toSpace lo hi
  | .addEverywhere lo hi => (s.addIn Space.main lo hi).addAllIn tagSpaces lo hi
  | .addThreadEverywhere th cu lo hi => s.addFanAllIn (HStore.threadSpaces (SyncCore.Index.threadOf th cu)) lo hi
  | .addThreadTags th cu lo hi => s.addFanAllIn (HStore.threadTagSpaces (SyncCore.Index.threadOf th cu)) lo hi
  | .removeEverywhere lo hi => (s.removeIn Space.main lo hi).removeTags lo hi
  | .removeThreadEverywhere th cu lo hi => s.removeFanAllIn (HStore.threadSpaces (SyncCore.Index.threadOf th cu)) lo hi
  | .removeIn sp lo hi => s.removeIn sp.toSpace lo hi
  | .removeWritten lo hi =>
    { s with spaceHoles := s.spaceHoles.map fun e => (e.1, if e.1.isCustom then e.2 else subtractRange e.2 lo hi) }
  | .setAnchor a => { s with synced := some a }
  | .setMark th mk => { s with marks := (th, mk) :: s.marks.filter (·.1 != th) }
  | .noteStored id => { s with stored := s.stored ++ [id] }
  | .noteDeleted id => s.deleteId id
  | .noteCleared => s.deleteIds s.stored
  | .dropMarks th => if th = 0 then { s with marks := [] } else { s with marks := s.marks.filter (·.1 != th) }

/-- The threads a store writes down, with their fill marks (what `addHoleInEverySpace` reads); a custom tag's
pseudo-thread as its thread and custom tag. -/
def HStore.threadMarks (s : HStore) : List SyncCore.Index.ThreadMark :=
  s.writtenThreads.map fun th => { thread := th % customBase, mark := s.markOf th, custom := th / customBase }

/-- A batch's message as a decision reads it: whether the store held it before the batch, its thread (0 for none), its
hole tags, its custom tags. -/
def HStore.item (s : HStore) (e : Nat → MsgSpaces) (id : Nat) : SyncCore.Index.Item :=
  { id, stored := s.stored.contains id, thread := (e id).thread.getD 0, tags := (e id).tags.filter hTags.contains,
    custom := (e id).custom }

/-- The view a store's rule reads of the store before a batch `ids` (each field as `StoreView` says). -/
def HStore.storeView (s : HStore) (e : Nat → MsgSpaces) (ids : List Nat) : SyncCore.Index.StoreView :=
  { anchor := s.synced
    newest := listMax s.stored
    lowestAboveAnchor := s.synced.bind (lowestHoledAbove s.holes)
    lowestAboveBatch := (listMax ids).bind (lowestHoledAbove s.holes)
    threads := if s.synced = none then s.threadMarks else []
    items := ids.map (s.item e) }

/-- The model's out-of-order store of a batch (Postbox's `addMessages(…, .Random)`): the derived anchor raised before
the rows, each message's `storeOutAll` (R2 for one the store lacks, nothing for one it holds), raised after. -/
def HStore.storeRandom (s : HStore) (m : Nat → List Space) (ids : List Nat) : HStore :=
  (ids.foldl (fun t i => t.storeOutAll m i) s.raised).raised

/-- The model's store of a dialog's top (Postbox's `addMessages(…, .UpperHistoryBlock)`; test 5's `HoleOp.upper` and
`dialogTopAll`'s first half, for a batch): the derived anchor raised before the rows, each message's `storeOutAll`, the
main history's and every tag's holes from the batch's newest up cleared when it lies above the anchor and nothing is
stored above it (`clearsAbove`, `clearAbove`, `clearTagsAbove`), raised after. -/
def HStore.storeUpper (s : HStore) (m : Nat → List Space) (ids : List Nat) : HStore :=
  match listMax ids with
  | some hi =>
    let s1 := ids.foldl (fun t i => t.storeOutAll m i) s.raised
    ((s1.clearAboveIf (s.raised.clearsAbove hi) hi).clearTagsAboveIf (s.raised.clearsAbove hi) hi).raised
  | none => s.raised

/-- The view a fill's store reads of the store before its page `page` of the index space `sp`, closing `closed` (each field
as `FillView` says; the space's newest exact). -/
def HStore.fillView (s : HStore) (e : Nat → MsgSpaces) (sp : SyncCore.Index.Space) (page : List Nat)
    (closed : Nat × Nat) : SyncCore.Index.FillView :=
  { anchor := s.synced
    newest := listMax s.stored
    lowestAboveAnchor := s.synced.bind (lowestHoledAbove s.holes)
    space := sp
    spaceNewest := listMax (s.stored.filter fun i => (e i).spaces.contains sp.toSpace)
    mark := s.markIn sp.toSpace
    closed
    items := page.map (s.item e) }

/-- The anchor's write, then the derived anchor's raise (Postbox's `setMessageHistoryAnchor`, the spec's §4.4 row: a
dialog's first anchor, `dialogTopAll`'s, raised as every write is). -/
def HStore.writeAnchor (s : HStore) (a : Nat) : HStore := ({ s with synced := some a } : HStore).raised

/-- The view the raise on its own reads of a store (each field as `AnchorView` says: the lowest hole above the anchor). -/
def HStore.raiseView (s : HStore) : SyncCore.Index.AnchorView :=
  { anchor := s.synced, newest := listMax s.stored, lowestAbove := s.synced.bind (lowestHoledAbove s.holes) }

/-- The view the anchor's write of `a` reads of a store (the lowest hole above `a`). -/
def HStore.anchorView (s : HStore) (a : Nat) : SyncCore.Index.AnchorView :=
  { anchor := s.synced, newest := listMax s.stored, lowestAbove := lowestHoledAbove s.holes a }

/-- The view a thread `th`'s fill mark's raise reads of a store, the close having taken `closed` of the thread's own
space. -/
def HStore.markView (s : HStore) (th : Nat) (closed : List (Nat × Nat)) : SyncCore.Index.MarkView :=
  { anchor := s.synced, mark := s.markOf th, closed, holes := s.holesIn (some th, 0) }

/-- An index space of a model space written down (a thread's as its thread and custom tag: `Space.toSpace`'s inverse on
a space whose thread is not 0). -/
def Space.toIndex (sp : Space) : SyncCore.Index.Space :=
  match sp.1 with
  | some th => ⟨th % customBase, sp.2, th / customBase⟩
  | none => ⟨0, sp.2, 0⟩

/-- Postbox's `addHole` of `[lo, hi]` in one space (test 5's `addHole`): the main history's through every tag, a
thread's own space through its seeded tag spaces (a fan-out), any other space by name; an empty range writes nothing. -/
def HStore.addHoleWrite (s : HStore) (sp : SyncCore.Index.Space) (lo hi : Nat) : HStore :=
  if hi < lo then s
  else if sp = ⟨0, 0, 0⟩ then s.addAllIn (Space.main :: tagSpaces) lo hi
  else if sp.tag = 0 ∧ sp.custom = 0 then s.addFanAllIn (HStore.threadSpaces sp.thread) lo hi
  else s.addIn sp.toSpace lo hi

/-- Postbox's `removeHole` of `[lo, hi]` in one space (test 5's `removeHole`, the interim `closeHistoryRange`): the main
history's and every tag's, a thread's own space's and its seeded tag spaces', any other space's by name; an empty range
writes nothing. -/
def HStore.closeRangeWrite (s : HStore) (sp : SyncCore.Index.Space) (lo hi : Nat) : HStore :=
  if hi < lo then s
  else if sp = ⟨0, 0, 0⟩ then (s.removeIn Space.main lo hi).removeTags lo hi
  else if sp.tag = 0 ∧ sp.custom = 0 then s.removeFanAllIn (HStore.threadSpaces sp.thread) lo hi
  else s.removeIn sp.toSpace lo hi

/-- Postbox's `addHoleInEverySpace` (test 5's `holeEvery`): `[lo, hi]` in the main history, then every other space
(`addOthersEvery`). -/
def HStore.holeEvery (s : HStore) (lo hi : Nat) : HStore := (s.addIn Space.main lo hi).addOthersEvery lo hi

/-- A retag's write (test 5's `retag`): for a message the chat holds, R2's hole below it in each space it joins. -/
def HStore.retagWrite (s : HStore) (id : Nat) (joined : List Space) : HStore :=
  if s.stored.contains id then s.joinSpaces id joined else s

/-- The account's sent message taking its id in place (test 5's `sentInPlace`): nothing for a message the chat holds;
its row when sequenced (`storeSentInPlace`); else Postbox's `.Random` store of it (`storeOutAll`). -/
def HStore.sentInPlaceWrite (s : HStore) (m : Nat → List Space) (id : Nat) (sequenced : Bool) : HStore :=
  if s.stored.contains id then s else if sequenced then s.storeSentInPlace id else s.storeOutAll m id

/-- The interactive clear's write (Postbox's `clearHistoryToTop`): `clearTo` from top 1, the owed ids kept (`behind` is
the host's, not Postbox's); at top 0 the rows and the marks alone (Postbox's `guard top >= 1`). -/
def HStore.clearToWrite (s : HStore) (top : Nat) : HStore :=
  if top = 0 then { s.deleteIds s.stored with marks := [] } else { s.clearTo top with behind := s.behind }

/-- The view a history's start reads of a store: the spaces written down but a custom tag's, as the store lists them. -/
def HStore.startView (s : HStore) : SyncCore.Index.StartView :=
  { spaces := ((s.spaceHoles.map (·.1)).filter fun sp => !sp.isCustom).map Space.toIndex }

/-- The view a clear reads of a store: the anchor, the newest stored id, and for a whole chat's (`th` 0) the threads
written down, for a thread's the messages it deletes. -/
def HStore.clearView (s : HStore) (e : Nat → MsgSpaces) (th : Nat) : SyncCore.Index.ClearView :=
  { anchor := s.synced, newest := listMax s.stored, threads := if th = 0 then s.threadMarks else [],
    items := if th = 0 then [] else (s.threadIds (fun i => (e i).spaces) th).map (s.item e) }

end Model
