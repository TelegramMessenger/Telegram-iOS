import Model.IndexModel
import SyncCore.Writes.Top
import SyncCore.Writes.Fill
import SyncCore.Writes.Reset

/-!
The history writes against the model (phase C4b.1): what each `L1Call` writes to an `HStore` (the model write C4a's
refinement of the move's decision equals: `decideUpper_refines`, `decideAddHole_refines`,
`decideAddHoleEverywhere_refines`, `decideAnchor_refines`), and the view a write reads off a store.
-/

namespace Model

open SyncCore.History (listMin bounds)
open SyncCore.Writes

/-- What an index move writes to the model's store, `m` a message's spaces. -/
def _root_.SyncCore.Writes.L1Call.apply (m : Nat → List Space) (s : HStore) : L1Call → HStore
  | .storeUpper ids => s.storeUpper m ids
  | .addHole sp lo hi => s.addHoleWrite sp lo hi
  | .addHoleEverywhere lo hi => s.holeEvery lo hi
  | .setAnchor a => s.writeAnchor a
  | .storeFill sp page closed => s.raised.storePageIn m sp.toSpace page closed
  | .deleteIds ids =>
    { s with stored := s.stored.filter fun i => !ids.contains i, unverified := s.unverified.filter fun i => !ids.contains i }
  | .markUnverified ids => { s with unverified := s.unverified ++ ids }
  | .closeRange sp lo hi => if sp = ⟨0, 0, 0⟩ then (s.closeRangeWrite sp lo hi).raised else s.closeRangeWrite sp lo hi
  | .raiseMark th closed top => s.raiseMark th closed top
  | .storeRandom ids => s.storeRandom m ids
  | .deleteAsReceived ids =>
    { s with stored := s.stored.filter fun i => !ids.contains i, unverified := s.unverified.filter fun i => !ids.contains i }
  | .dropAnchor => { s with synced := none }
  | .markUnverifiedAll => { s with unverified := s.unverified ++ s.stored }

/-- What a write's step writes to the model's store: an index move's write; a fill's close and a channel thread's mark
(`closeFillIn`, `markAfter`); the fill-to-top raise (`fillToTop`'s, then the derived anchor's raise). -/
def _root_.SyncCore.Writes.WriteStep.apply (m : Nat → List Space) (s : HStore) : WriteStep → HStore
  | .call c => c.apply m s
  | .closeFill sp answer closed n₀ channel =>
    (s.closeFillIn m sp.toSpace answer closed n₀).markAfter s m sp.toSpace channel answer closed n₀
  | .raiseOverMainHoles n => ((s.copyMainHoles (s.anchor + 1) n).raiseTo [n]).raised

/-- The steps applied in order. -/
def _root_.SyncCore.Writes.WriteStep.applyAll (m : Nat → List Space) (s : HStore) (steps : List WriteStep) : HStore :=
  steps.foldl (WriteStep.apply m) s

/-- The calls applied in order. -/
def _root_.SyncCore.Writes.L1Call.applyAll (m : Nat → List Space) (s : HStore) (calls : List L1Call) : HStore :=
  calls.foldl (L1Call.apply m) s

/-- What a dialog's top `top` reads of a store. -/
def HStore.topView (s : HStore) (top : Nat) : TopView :=
  { anchor := s.synced, lowestAbove := listMin (s.stored.filter (top < ·)) }

/-- What a fill's commit reads of the world for its page's record `r` (reopened ids: none in the world, which keeps no
versions). -/
def HistoryWorld.fillCommitView (w : HistoryWorld) (r : PageRec) : FillCommitView :=
  { gapMoved := r.gaps != w.gaps
    invalidated := true
    shapeOk := safeShape r.entry && r.b == bounds r.entry.direction r.entry.count
    filled := r.justified
    reconciles := w.reconciles r.entry.key.peer
    cands := r.cands
    batch := r.batch
    confirmed := r.gone.isSome
    answer := r.ids
    next := r.next
    sp := r.entry.sp.toIndex
    page := r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)
    gone := r.gone.getD []
    newestAtSend := r.newest
    reopened := [] }

end Model
