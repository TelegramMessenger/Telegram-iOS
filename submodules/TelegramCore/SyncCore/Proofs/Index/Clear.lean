import Proofs.Index.Holes
import SyncCore.Index.Clear

/-!
The clears proved against the model (phase C4a.2, Task 11): the interactive clear (`decideClearTo_refines`, `clearTo`
from top 1, the host's owed ids kept), a whole chat's claim-less clear (`decideClear_chat_refines`, `clearChat`) and a
thread's (`decideClear_thread_refines`, `clearThread`), each decision's primitives applied to the store its view was
read off.
-/

namespace Model

open SyncCore.Index
open SyncCore.History (listMin listMax topId)

theorem decideClearTo_refines (s : HStore) (e : Nat → MsgSpaces) (top : Nat) :
    (decideClearTo (s.clearView e 0) top).foldl Prim.apply s = s.clearToWrite top := by
  unfold decideClearTo HStore.clearToWrite
  by_cases h0 : top = 0
  · simp only [h0, ↓reduceIte, List.foldl_cons, List.foldl_nil, Prim.apply]
  · simp only [h0, ↓reduceIte, List.foldl_cons, List.foldl_nil]
    have hb : (((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top).behind = s.behind := by
      rw [(removeTags_mainEq _ 1 top).behind]; simp [HStore.removeIn]
    generalize ht : ((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top = t at hb
    simp only [Prim.apply, HStore.clearTo, HStore.clearView, ht]
    cases t
    simp only at hb
    subst hb
    rfl

/-- The threads a store writes down, their marks gone, are the threads of the store without marks. -/
theorem threadMarks_unmarked (s : HStore) :
    s.threadMarks.map (fun t => { t with mark := 0 }) = ({ s with marks := [] } : HStore).threadMarks := by
  unfold HStore.threadMarks
  rw [List.map_map]
  rfl

theorem noteCleared_apply (s t : HStore) (h : t.stored = s.stored) :
    Prim.apply t .noteCleared = t.deleteIds s.stored := by
  simp [Prim.apply, h]

theorem decideClear_chat_refines (s : HStore) (e : Nat → MsgSpaces) (hw : ThreadsNonZero s) :
    (decideClear (s.clearView e 0) 0).foldl Prim.apply s = s.clearChat := by
  unfold decideClear
  simp only [↓reduceIte, HStore.clearView, List.foldl_append, List.foldl_cons, List.foldl_nil]
  have hdrop : Prim.apply s (.dropMarks 0) = ({ s with marks := [] } : HStore) := rfl
  rw [hdrop, threadMarks_unmarked]
  have hw' : ThreadsNonZero ({ s with marks := [] } : HStore) := hw
  rw [everyHoles_apply _ hw']
  rw [clearChat_eq]
  unfold HStore.holeEvery
  apply noteCleared_apply
  rw [(addOthersEvery_mainEq _ _ _).stored]
  simp [HStore.addIn]

/-- A message's spaces are the main history's, then its others. -/
theorem spaces_main_cons (e : MsgSpaces) : e.spaces = Space.main :: e.spaces.filter (· != Space.main) := by
  unfold MsgSpaces.spaces
  rw [List.filter_cons_of_neg (by simp)]
  congr 1
  refine (List.filter_eq_self.mpr fun x hx => ?_).symm
  simp only [List.mem_append, List.mem_flatMap, List.mem_cons, List.mem_map] at hx
  rcases hx with ⟨th, _, rfl | ⟨t, _, rfl⟩⟩ | ⟨t, ht, rfl⟩
  · simp [Space.main]
  · simp [Space.main]
  · have : t ≠ 0 := hTags_ne_zero t (by simpa using (List.mem_filter.mp ht).2)
    simp [Space.main, this]

/-- An item's holes over `[lo, hi]` in the main history and its other spaces are its message's fan-out there. -/
theorem itemHoles_apply (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (id lo hi : Nat) (t : HStore) :
    ((((⟨0, 0, 0⟩ : SyncCore.Index.Space) :: (s.item e id).otherSpaces).map fun sp => Prim.add sp lo hi).foldl
      Prim.apply t) = t.addFanAllIn (e id).spaces lo hi := by
  rw [spaces_main_cons (e id), ← otherSpaces_toSpace s he id]
  unfold HStore.addFanAllIn
  rw [List.map_cons, List.foldl_cons, List.foldl_cons, List.foldl_map, List.foldl_map]
  rfl

theorem decideClear_thread_refines (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (th : Nat) (h0 : th ≠ 0) :
    (decideClear (s.clearView e th) th).foldl Prim.apply s = s.clearThread (fun i => (e i).spaces) th := by
  unfold decideClear HStore.clearThread
  simp only [h0, ↓reduceIte, HStore.clearView, items_ids]
  have hdrop : Prim.apply s (.dropMarks th) = ({ s with marks := s.marks.filter (·.1 != th) } : HStore) := by
    simp [Prim.apply, h0]
  cases hlo : listMin (s.threadIds (fun i => (e i).spaces) th) with
  | none => simp only [List.foldl_cons, List.foldl_nil, hdrop]
  | some lo =>
    cases hhi : listMax (s.threadIds (fun i => (e i).spaces) th) with
    | none => simp only [List.foldl_cons, List.foldl_nil, hdrop]
    | some hi =>
      simp only [List.foldl_cons, List.foldl_append, hdrop]
      rw [List.flatMap_map, List.foldl_flatMap]
      simp only [itemHoles_apply s he, List.foldl_map]
      rfl

end Model
