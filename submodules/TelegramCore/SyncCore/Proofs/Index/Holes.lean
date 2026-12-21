import Proofs.Index.InOrder
import SyncCore.Index.Holes

/-!
The hole moves proved against the model (phase C4a.2, Task 11), each decision's primitives applied to the store its view
was read off: a hole in one space (`decideAddHole_refines`, test 5's `addHole` with an empty range writing nothing) or in
every space (`decideAddHoleEverywhere_refines`, `addHoleInEverySpace`), a range closed (`decideCloseRange_refines`), a
history's start (`decideHistoryStart_refines`, `HStore.startAt`), a retag (`decideRetag_refines`, `joinSpaces`) and a
sent message in place (`decideSentInPlace_refines`).
-/

namespace Model

open SyncCore.Index
open SyncCore.History (listMax)

/-! ### One space -/

theorem decideAddHole_refines (s : HStore) (sp : SyncCore.Index.Space) (lo hi : Nat) :
    (decideAddHole sp lo hi).foldl Prim.apply s = s.addHoleWrite sp lo hi := by
  unfold decideAddHole HStore.addHoleWrite
  by_cases h1 : hi < lo
  · simp only [h1, ↓reduceIte, List.foldl_nil]
  · simp only [h1, ↓reduceIte]
    by_cases h2 : sp = ⟨0, 0, 0⟩
    · simp only [h2, ↓reduceIte]; rfl
    · simp only [h2, ↓reduceIte]
      by_cases h3 : sp.tag = 0 ∧ sp.custom = 0
      · rw [ite_eq_left h3, ite_eq_left h3]
        simp [Prim.apply, SyncCore.Index.threadOf]
      · rw [ite_eq_right h3, ite_eq_right h3]; rfl

theorem decideCloseRange_refines (s : HStore) (sp : SyncCore.Index.Space) (lo hi : Nat) :
    (decideCloseRange sp lo hi).foldl Prim.apply s = s.closeRangeWrite sp lo hi := by
  unfold decideCloseRange HStore.closeRangeWrite
  by_cases h1 : hi < lo
  · simp only [h1, ↓reduceIte, List.foldl_nil]
  · simp only [h1, ↓reduceIte]
    by_cases h2 : sp = ⟨0, 0, 0⟩
    · simp only [h2, ↓reduceIte]; rfl
    · simp only [h2, ↓reduceIte]
      by_cases h3 : sp.tag = 0 ∧ sp.custom = 0
      · rw [ite_eq_left h3, ite_eq_left h3]
        simp [Prim.apply, SyncCore.Index.threadOf]
      · rw [ite_eq_right h3, ite_eq_right h3]; rfl

/-! ### Every space -/

/-- `[lo, hi]` in every space, as the primitives write it over the threads a store writes down. -/
theorem everyHoles_apply (s : HStore) (hw : ThreadsNonZero s) (lo hi : Nat) :
    (everyHoles s.threadMarks lo hi).foldl Prim.apply s = s.holeEvery lo hi := by
  unfold everyHoles HStore.threadMarks HStore.holeEvery HStore.addOthersEvery
  rw [List.foldl_cons, fold_everyThreads s hw lo hi s.writtenThreads (fun th h => h) _
    (by simp [Prim.apply, addAllIn_marks, addIn_marks])]
  have hwt : (s.addIn Space.main lo hi).writtenThreads = s.writtenThreads := by
    simp [HStore.writtenThreads, HStore.addIn, HStore.withHolesIn]
  rw [hwt]
  rfl

theorem decideAddHoleEverywhere_refines (s : HStore) (hw : ThreadsNonZero s) (lo hi : Nat) :
    (decideAddHoleEverywhere s.threadMarks lo hi).foldl Prim.apply s = s.holeEvery lo hi :=
  everyHoles_apply s hw lo hi

/-! ### A history's start -/

theorem lookup_filter_ne_space {β : Type} (l : List (Space × β)) (k x : Space) (hx : x ≠ k) :
    (l.filter fun e => e.1 != k).lookup x = l.lookup x := by
  induction l with
  | nil => rfl
  | cons a rest ih =>
    by_cases hak : a.1 = k
    · have hxa : (x == a.1) = false := by rw [hak]; simpa using hx
      rw [List.filter_cons_of_neg (by simp [hak]), ih]
      simp [List.lookup, hxa]
    · rw [List.filter_cons_of_pos (by simpa using hak)]
      by_cases hxa : x = a.1
      · subst hxa; simp [List.lookup]
      · have : (x == a.1) = false := by simpa using hxa
        simp only [List.lookup, this, ih]

theorem seeded_withHolesIn {t : HStore} {sp : Space} (h : t.seeded sp = true) (sp' : Space) (l : List (Nat × Nat)) :
    (t.withHolesIn sp' l).seeded sp = true := by
  unfold HStore.withHolesIn
  by_cases hm : sp' = Space.main
  · rw [ite_eq_left hm]; exact h
  · rw [ite_eq_right hm]
    unfold HStore.seeded at h ⊢
    by_cases hs : sp = sp'
    · subst hs; simp [List.lookup]
    · have hne : (sp == sp') = false := by simpa using hs
      simp only [List.lookup, hne]
      rw [lookup_filter_ne_space _ _ _ hs]
      exact h

theorem seeded_removeTags {t : HStore} {sp : Space} (h : t.seeded sp = true) (lo hi : Nat) :
    (t.removeTags lo hi).seeded sp = true := by
  unfold HStore.removeTags
  generalize tagSpaces = l
  induction l generalizing t with
  | nil => exact h
  | cons x rest ih => exact ih (seeded_withHolesIn h x _)

theorem seeded_of_mem {s : HStore} {sp : Space} (h : sp ∈ s.spaceHoles.map (·.1)) : s.seeded sp = true := by
  unfold HStore.seeded
  obtain ⟨e, he, rfl⟩ := List.mem_map.mp h
  cases hl : s.spaceHoles.lookup e.1 with
  | some _ => rfl
  | none =>
    exfalso
    have := List.lookup_eq_none_iff.mp hl e he
    simp at this

theorem toSpace_toIndex (s : HStore) (hw : ThreadsNonZero s) {sp : Space} (hsp : sp ∈ s.spaceHoles.map (·.1)) :
    sp.toIndex.toSpace = sp := by
  rcases sp with ⟨_ | th, x⟩
  · rfl
  · have h0 : th ≠ 0 := hw th (List.mem_filterMap.mpr ⟨(some th, x), hsp, rfl⟩)
    simp [Space.toIndex, SyncCore.Index.Space.toSpace, threadOf_split, h0]

/-- Removing `[lo, hi]` by name from spaces written down is the fan-out's removal there. -/
theorem fold_removeWritten (s : HStore) (hw : ThreadsNonZero s) (lo hi : Nat) :
    ∀ (W : List Space), (∀ sp ∈ W, sp ∈ s.spaceHoles.map (·.1)) → ∀ u : HStore, (∀ sp ∈ W, u.seeded sp = true) →
      ((W.map Space.toIndex).map fun sp => Prim.removeIn sp lo hi).foldl Prim.apply u =
        W.foldl (fun t sp => t.removeFanIn sp lo hi) u
  | [], _, _, _ => rfl
  | sp :: rest, hsub, u, hs => by
    simp only [List.map_cons, List.foldl_cons]
    have hr : u.reaches sp = true := by simp [HStore.reaches, hs sp List.mem_cons_self]
    have hstep : Prim.apply u (.removeIn sp.toIndex lo hi) = u.removeFanIn sp lo hi := by
      simp only [Prim.apply, toSpace_toIndex s hw (hsub sp List.mem_cons_self), HStore.removeFanIn, hr, ite_true]
    rw [hstep]
    exact fold_removeWritten s hw lo hi rest (fun x hx => hsub x (List.mem_cons_of_mem _ hx)) _
      (fun x hx => by
        simp only [HStore.removeFanIn, hr, ite_true, HStore.removeIn]
        exact seeded_withHolesIn (hs x (List.mem_cons_of_mem _ hx)) _ _)

/-- A fan-out over spaces no thread's tag space is among is the plain run. -/
theorem fold_removeFan_plain (lo hi : Nat) :
    ∀ (L : List Space), (∀ sp ∈ L, sp.threadTag = false) → ∀ t : HStore,
      L.foldl (fun t sp => t.removeFanIn sp lo hi) t = L.foldl (fun t sp => t.removeIn sp lo hi) t
  | [], _, _ => rfl
  | sp :: rest, h, t => by
    simp only [List.foldl_cons]
    have : t.removeFanIn sp lo hi = t.removeIn sp lo hi := by
      simp [HStore.removeFanIn, HStore.reaches, h sp List.mem_cons_self]
    rw [this]
    exact fold_removeFan_plain lo hi rest (fun x hx => h x (List.mem_cons_of_mem _ hx)) _

theorem tagSpaces_plain : ∀ sp ∈ tagSpaces, sp.threadTag = false := by
  intro sp hsp
  obtain ⟨x, _, rfl⟩ := List.mem_map.mp hsp
  rfl

theorem decideHistoryStart_refines (s : HStore) (hw : ThreadsNonZero s) (th id : Nat) :
    (decideHistoryStart s.startView th id).foldl Prim.apply s =
      s.startAt (s.startSpaces (if th = 0 then none else some th)) id := by
  unfold decideHistoryStart
  by_cases h0 : th = 0
  · simp only [h0, ↓reduceIte, HStore.startSpaces, HStore.startAt, HStore.startView, List.foldl_cons]
    unfold HStore.removeFanAllIn
    rw [List.foldl_append, List.foldl_cons]
    have hmain : s.removeFanIn Space.main 1 (id - 1) = s.removeIn Space.main 1 (id - 1) := by
      simp [HStore.removeFanIn, reaches_main]
    rw [hmain, fold_removeFan_plain 1 (id - 1) tagSpaces tagSpaces_plain]
    have hpre : Prim.apply s (.removeEverywhere 1 (id - 1)) =
        tagSpaces.foldl (fun t sp => t.removeIn sp 1 (id - 1)) (s.removeIn Space.main 1 (id - 1)) := rfl
    rw [hpre]
    refine fold_removeWritten s hw 1 (id - 1) _ (fun sp h => (List.mem_filter.mp h).1) _ (fun sp h => ?_)
    have hs := seeded_of_mem (List.mem_filter.mp h).1
    exact seeded_removeTags (seeded_withHolesIn hs _ _) 1 (id - 1)
  · simp [h0, HStore.startSpaces, HStore.startAt, Prim.apply, SyncCore.Index.threadOf]

/-! ### A retag and a sent message -/

theorem decideRetag_refines (s : HStore) (e : Nat → MsgSpaces) (id : Nat) (joined : List SyncCore.Index.Space) :
    (decideRetag (s.storeView e [id]) joined).foldl Prim.apply s =
      s.retagWrite id (joined.map SyncCore.Index.Space.toSpace) := by
  unfold decideRetag HStore.storeView HStore.retagWrite
  simp only [List.map_cons, List.map_nil, item_stored, item_id]
  by_cases hc : s.stored.contains id = true
  · simp only [hc, ↓reduceIte, HStore.joinSpaces, HStore.addFanAllIn, List.foldl_map, HStore.anchor]
    rfl
  · simp only [hc, Bool.false_eq_true, ↓reduceIte, List.foldl_nil]

theorem decideSentInPlace_refines (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (id : Nat)
    (sequenced : Bool) :
    (decideSentInPlace (s.storeView e [id]) sequenced).foldl Prim.apply s =
      s.sentInPlaceWrite (fun i => (e i).spaces) id sequenced := by
  unfold decideSentInPlace HStore.storeView HStore.sentInPlaceWrite
  simp only [List.map_cons, List.map_nil, item_stored]
  cases hc : s.stored.contains id
  · cases sequenced
    · simp only [Bool.false_eq_true, ite_false]
      rw [storeOutAll_of_not_stored _ hc]
      exact r2_apply s he id s
    · simp [Prim.apply, HStore.storeSentInPlace, item_id]
  · simp

end Model
