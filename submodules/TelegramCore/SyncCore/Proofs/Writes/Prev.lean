import Proofs.Writes.Reset
import SyncCore.Writes.Prev

/-!
A channel's previous-state write (phase C4b.2a, Task 5): the batch's stores (the answer's top `.UpperHistoryBlock`, then
its other messages `.Random`, each one C4a decision), then `writePreviousState`'s calls, say of the chat's history what
the model's too-long answer (`tooLongStoreAll`, raised) says, up to `HStore.Same`, but for the two ghosts no index write
moves (what is owed, `behind`, and the ids the answer leaves unverified, the channel's `invalidatedPts`).
-/

namespace Model

open SyncCore.History (topId listMin listMax)
open SyncCore.Writes

/-! ### One message stored out of order -/

/-- R2's spaces of a message `id` whose ids under the hole below it `[a + 1, id − 1]` go: the main history, and each
other space of it that the store reaches. -/
def R2At (m : Nat → List Space) (t : HStore) (id : Nat) (sp : Space) : Prop :=
  sp = Space.main ∨ (sp ∈ (m id).filter (· != Space.main) ∧ t.reaches sp = true)

theorem holeIn_storeOutFresh (t : HStore) (id : Nat) (sp : Space) (i : Nat) :
    (t.storeOutFresh id).holeIn sp i ↔ t.holeIn sp i ∨ (sp = Space.main ∧ t.anchor + 1 ≤ i ∧ i ≤ id - 1) := by
  by_cases hsp : sp = Space.main
  · subst hsp
    simp only [HStore.holeIn, holesIn_main, HStore.storeOutFresh]
    rw [inHole_append_uncovered]
    simp
  · rw [holeIn_of_spaceHoles hsp (t := t.storeOutFresh id) (s := t) rfl]
    simp [hsp]

theorem reaches_storeOutFresh (t : HStore) (id : Nat) (sp : Space) : (t.storeOutFresh id).reaches sp = t.reaches sp :=
  reaches_of_spaceHoles rfl sp

theorem holeIn_storeOutAllFresh (m : Nat → List Space) (t : HStore) (id : Nat) (sp : Space) (i : Nat) :
    (t.storeOutAllFresh m id).holeIn sp i ↔ t.holeIn sp i ∨ (R2At m t id sp ∧ t.anchor + 1 ≤ i ∧ i ≤ id - 1) := by
  unfold HStore.storeOutAllFresh
  rw [holeIn_addFanAllIn, holeIn_storeOutFresh, reaches_storeOutFresh]
  unfold R2At
  constructor
  · rintro ((h | ⟨h1, h2, h3⟩) | ⟨h1, h2, h3, h4⟩)
    · exact Or.inl h
    · exact Or.inr ⟨Or.inl h1, h2, h3⟩
    · exact Or.inr ⟨Or.inr ⟨h1, h2⟩, h3, h4⟩
  · rintro (h | ⟨h1 | ⟨h1, h2⟩, h3, h4⟩)
    · exact Or.inl (Or.inl h)
    · exact Or.inl (Or.inr ⟨h1, h3, h4⟩)
    · exact Or.inr ⟨h1, h2, h3, h4⟩

theorem reaches_storeOutAllFresh (m : Nat → List Space) (t : HStore) (id : Nat) (sp : Space) :
    (t.storeOutAllFresh m id).reaches sp = t.reaches sp := by
  unfold HStore.storeOutAllFresh
  rw [reaches_addFanAllIn, reaches_storeOutFresh]

theorem seeded_storeOutAllFresh (m : Nat → List Space) (t : HStore) (id : Nat) (sp : Space) :
    (t.storeOutAllFresh m id).seeded sp = true ↔
      t.seeded sp = true ∨ (sp ∈ (m id).filter (· != Space.main) ∧ sp ≠ Space.main ∧ t.reaches sp = true) := by
  unfold HStore.storeOutAllFresh
  rw [seeded_addFanAllIn_iff, reaches_storeOutFresh]
  simp [HStore.seeded, HStore.storeOutFresh]

theorem shell_storeOutAllFresh_synced (m : Nat → List Space) (t : HStore) (id : Nat) :
    (t.storeOutAllFresh m id).synced = t.synced ∧ (t.storeOutAllFresh m id).unverified = t.unverified ∧
      (t.storeOutAllFresh m id).behind = t.behind ∧ (t.storeOutAllFresh m id).marks = t.marks ∧
      (t.storeOutAllFresh m id).stored = t.stored ++ [id] := by
  have h := shell_addFanAllIn (t.storeOutFresh id) ((m id).filter (· != Space.main)) (t.anchor + 1) (id - 1)
  exact ⟨h.synced, h.unverified, h.behind, h.marks, h.stored⟩

/-! ### A batch stored out of order, under one anchor -/

/-- What a batch `l` of `.Random` stores (Postbox's rows, the anchor fixed through the batch) writes, over `t`. -/
theorem foldl_storeOutAll (m : Nat → List Space) : ∀ (l : List Nat) (t : HStore),
    let F := l.foldl (fun t i => t.storeOutAll m i) t
    F.synced = t.synced ∧ F.unverified = t.unverified ∧ F.behind = t.behind ∧ F.marks = t.marks ∧
      (∀ i, i ∈ F.stored ↔ i ∈ t.stored ∨ i ∈ l) ∧ (∀ sp, F.reaches sp = t.reaches sp) ∧
      (∀ sp, F.seeded sp = true ↔ t.seeded sp = true ∨
        ∃ id ∈ l, id ∉ t.stored ∧ sp ∈ (m id).filter (· != Space.main) ∧ sp ≠ Space.main ∧ t.reaches sp = true) ∧
      (∀ sp i, F.holeIn sp i ↔ t.holeIn sp i ∨
        ∃ id ∈ l, id ∉ t.stored ∧ R2At m t id sp ∧ t.anchor + 1 ≤ i ∧ i ≤ id - 1)
  | [], t => by
    refine ⟨rfl, rfl, rfl, rfl, fun i => by simp, fun _ => rfl, fun sp => by simp, fun sp i => by simp⟩
  | x :: rest, t => by
    simp only [List.foldl_cons]
    by_cases hx : t.stored.contains x = true
    · rw [storeOutAll_of_stored m hx]
      have hxs : x ∈ t.stored := by simpa using hx
      obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := foldl_storeOutAll m rest t
      refine ⟨h1, h2, h3, h4, fun i => ?_, h6, fun sp => ?_, fun sp i => ?_⟩
      · rw [h5]; simp only [List.mem_cons]
        constructor
        · rintro (h | h)
          · exact Or.inl h
          · exact Or.inr (Or.inr h)
        · rintro (h | h | h)
          · exact Or.inl h
          · subst h; exact Or.inl hxs
          · exact Or.inr h
      · rw [h7]
        constructor
        · rintro (h | ⟨id, hid, h⟩)
          · exact Or.inl h
          · exact Or.inr ⟨id, List.mem_cons_of_mem _ hid, h⟩
        · rintro (h | ⟨id, hid, h⟩)
          · exact Or.inl h
          · rcases List.mem_cons.mp hid with he | he
            · subst he; exact absurd hxs h.1
            · exact Or.inr ⟨id, he, h⟩
      · rw [h8]
        constructor
        · rintro (h | ⟨id, hid, h⟩)
          · exact Or.inl h
          · exact Or.inr ⟨id, List.mem_cons_of_mem _ hid, h⟩
        · rintro (h | ⟨id, hid, h⟩)
          · exact Or.inl h
          · rcases List.mem_cons.mp hid with he | he
            · subst he; exact absurd hxs h.1
            · exact Or.inr ⟨id, he, h⟩
    · have hx' : t.stored.contains x = false := by simpa using hx
      have hxs : x ∉ t.stored := by simpa using hx
      rw [storeOutAll_of_not_stored m hx']
      obtain ⟨f1, f2, f3, f4, f5⟩ := shell_storeOutAllFresh_synced m t x
      obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := foldl_storeOutAll m rest (t.storeOutAllFresh m x)
      have hr : ∀ sp, (t.storeOutAllFresh m x).reaches sp = t.reaches sp := reaches_storeOutAllFresh m t x
      have ha : (t.storeOutAllFresh m x).anchor = t.anchor := by simp [HStore.anchor, f1]
      have hmem : ∀ id, id ∉ (t.storeOutAllFresh m x).stored ↔ id ∉ t.stored ∧ id ≠ x := by
        intro id; rw [f5]; simp
      have hR : ∀ id sp, R2At m (t.storeOutAllFresh m x) id sp ↔ R2At m t id sp := by
        intro id sp; unfold R2At; rw [hr]
      refine ⟨h1.trans f1, h2.trans f2, h3.trans f3, h4.trans f4, fun i => ?_, fun sp => (h6 sp).trans (hr sp),
        fun sp => ?_, fun sp i => ?_⟩
      · rw [h5, f5]
        simp only [List.mem_append, List.mem_cons, List.mem_singleton, List.not_mem_nil, or_false]
        constructor
        · rintro ((h | h) | h)
          · exact Or.inl h
          · exact Or.inr (Or.inl h)
          · exact Or.inr (Or.inr h)
        · rintro (h | h | h)
          · exact Or.inl (Or.inl h)
          · exact Or.inl (Or.inr h)
          · exact Or.inr h
      · rw [h7, seeded_storeOutAllFresh]
        constructor
        · rintro ((h | ⟨h1, h2, h3⟩) | ⟨id, hid, h⟩)
          · exact Or.inl h
          · exact Or.inr ⟨x, List.mem_cons_self .., hxs, h1, h2, h3⟩
          · rw [hmem, hr] at h
            exact Or.inr ⟨id, List.mem_cons_of_mem _ hid, h.1.1, h.2⟩
        · rintro (h | ⟨id, hid, h⟩)
          · exact Or.inl (Or.inl h)
          · by_cases he : id = x
            · subst he; exact Or.inl (Or.inr h.2)
            · rcases List.mem_cons.mp hid with he' | he'
              · exact absurd he' he
              · refine Or.inr ⟨id, he', ?_⟩
                rw [hmem, hr]; exact ⟨⟨h.1, he⟩, h.2⟩
      · rw [h8, holeIn_storeOutAllFresh, ha]
        constructor
        · rintro ((h | h) | ⟨id, hid, h⟩)
          · exact Or.inl h
          · exact Or.inr ⟨x, List.mem_cons_self .., hxs, h⟩
          · rw [hmem, hR] at h
            exact Or.inr ⟨id, List.mem_cons_of_mem _ hid, h.1.1, h.2⟩
        · rintro (h | ⟨id, hid, h⟩)
          · exact Or.inl (Or.inl h)
          · by_cases he : id = x
            · subst he; exact Or.inl (Or.inr h.2)
            · rcases List.mem_cons.mp hid with he' | he'
              · exact absurd he' he
              · refine Or.inr ⟨id, he', ?_⟩
                rw [hmem, hR]; exact ⟨⟨h.1, he⟩, h.2⟩

/-! ### The clears above a top -/

/-- The main history's and every tag's holes from `x` up, cleared when `c` holds and nothing is stored above `x`. -/
def HStore.clears (t : HStore) (c : Bool) (x : Nat) : HStore := (t.clearAboveIf c x).clearTagsAboveIf c x

theorem reaches_removeTags (t : HStore) (lo hi : Nat) (sp : Space) : (t.removeTags lo hi).reaches sp = t.reaches sp := by
  unfold HStore.removeTags
  have : ∀ (L : List Space), (∀ x ∈ L, x.threadTag = false) → ∀ u : HStore,
      (L.foldl (fun t sp => t.removeIn sp lo hi) u).reaches sp = u.reaches sp := by
    intro L
    induction L with
    | nil => intro _ u; rfl
    | cons x rest ih =>
      intro hL u
      rw [List.foldl_cons, ih (fun y hy => hL y (List.mem_cons_of_mem _ hy))]
      by_cases he : sp = x
      · subst he; rw [reaches_of_plain _ (hL _ List.mem_cons_self), reaches_of_plain _ (hL _ List.mem_cons_self)]
      · exact reaches_withHolesIn_other u _ he
  exact this tagSpaces tagSpaces_plain t

theorem clears_shell (t : HStore) (c : Bool) (x : Nat) : Shell (t.clears c x) t := by
  unfold HStore.clears HStore.clearAboveIf HStore.clearTagsAboveIf HStore.clearAbove HStore.clearTagsAbove
  split <;> (try split) <;> (try split) <;> first
    | exact Shell.refl _
    | exact shell_removeTags _ _ _
    | exact (shell_removeTags _ _ _).trans ⟨rfl, rfl, rfl, rfl, rfl⟩
    | exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem clears_of_not {t : HStore} {c : Bool} {x : Nat} (h : (c && t.stored.all (· ≤ x)) = false) : t.clears c x = t := by
  unfold HStore.clears HStore.clearAboveIf HStore.clearTagsAboveIf HStore.clearAbove HStore.clearTagsAbove
  cases c
  · rfl
  · simp only [Bool.true_and] at h
    simp [h]

theorem clears_of {t : HStore} {c : Bool} {x : Nat} (h : (c && t.stored.all (· ≤ x)) = true) :
    t.clears c x = ({ t with holes := subtractRange t.holes x topId } : HStore).removeTags x topId := by
  unfold HStore.clears HStore.clearAboveIf HStore.clearTagsAboveIf HStore.clearAbove HStore.clearTagsAbove
  simp only [Bool.and_eq_true] at h
  rw [h.1]
  simp only [if_true, h.2]

theorem holeIn_clears (t : HStore) (c : Bool) (x : Nat) (sp : Space) (i : Nat) :
    (t.clears c x).holeIn sp i ↔
      t.holeIn sp i ∧ ¬ ((c && t.stored.all (· ≤ x)) = true ∧ (sp = Space.main ∨ sp ∈ tagSpaces) ∧ x ≤ i ∧ i ≤ topId) := by
  cases h : (c && t.stored.all (· ≤ x))
  · rw [clears_of_not h]; simp
  · rw [clears_of h, holeIn_removeTags]
    by_cases hsp : sp = Space.main
    · subst hsp
      have hnt : Space.main ∉ tagSpaces := fun h => tagSpaces_ne _ h rfl
      simp only [HStore.holeIn, holesIn_main, inHole_subtract]
      simp [hnt]
    · rw [holeIn_of_spaceHoles hsp (t := ({ t with holes := subtractRange t.holes x topId } : HStore)) (s := t) rfl]
      simp [hsp]

theorem seeded_clears (t : HStore) (c : Bool) (x : Nat) (sp : Space) :
    (t.clears c x).seeded sp = true ↔ t.seeded sp = true ∨ ((c && t.stored.all (· ≤ x)) = true ∧ sp ∈ tagSpaces) := by
  cases h : (c && t.stored.all (· ≤ x))
  · rw [clears_of_not h]; simp
  · rw [clears_of h, seeded_removeTags_iff]; simp [HStore.seeded]

theorem reaches_clears (t : HStore) (c : Bool) (x : Nat) (sp : Space) : (t.clears c x).reaches sp = t.reaches sp := by
  cases h : (c && t.stored.all (· ≤ x))
  · rw [clears_of_not h]
  · rw [clears_of h, reaches_removeTags]; exact reaches_of_spaceHoles rfl sp

/-! ### The model's fans of a batch, from one start -/

theorem foldl_fans (F : Nat → List Space) (lo : Nat) : ∀ (l : List Nat) (t : HStore),
    let G := l.foldl (fun t id => t.addFanAllIn (F id) lo (id - 1)) t
    Shell G t ∧ (∀ sp, G.reaches sp = t.reaches sp) ∧
      (∀ sp, G.seeded sp = true ↔ t.seeded sp = true ∨ ∃ id ∈ l, sp ∈ F id ∧ sp ≠ Space.main ∧ t.reaches sp = true) ∧
      (∀ sp i, G.holeIn sp i ↔ t.holeIn sp i ∨ ∃ id ∈ l, sp ∈ F id ∧ t.reaches sp = true ∧ lo ≤ i ∧ i ≤ id - 1)
  | [], t => ⟨Shell.refl t, fun _ => rfl, fun sp => by simp, fun sp i => by simp⟩
  | x :: rest, t => by
    simp only [List.foldl_cons]
    obtain ⟨h1, h2, h3, h4⟩ := foldl_fans F lo rest (t.addFanAllIn (F x) lo (x - 1))
    have hr : ∀ sp, (t.addFanAllIn (F x) lo (x - 1)).reaches sp = t.reaches sp := fun sp => reaches_addFanAllIn _ _ _ _ _
    refine ⟨h1.trans (shell_addFanAllIn _ _ _ _), fun sp => (h2 sp).trans (hr sp), fun sp => ?_, fun sp i => ?_⟩
    · rw [h3, seeded_addFanAllIn_iff, hr]
      constructor
      · rintro ((h | h) | ⟨id, hid, h⟩)
        · exact Or.inl h
        · exact Or.inr ⟨x, List.mem_cons_self .., h⟩
        · exact Or.inr ⟨id, List.mem_cons_of_mem _ hid, h⟩
      · rintro (h | ⟨id, hid, h⟩)
        · exact Or.inl (Or.inl h)
        · rcases List.mem_cons.mp hid with he | he
          · subst he; exact Or.inl (Or.inr h)
          · exact Or.inr ⟨id, he, h⟩
    · rw [h4, holeIn_addFanAllIn, hr]
      constructor
      · rintro ((h | h) | ⟨id, hid, h⟩)
        · exact Or.inl h
        · exact Or.inr ⟨x, List.mem_cons_self .., h⟩
        · exact Or.inr ⟨id, List.mem_cons_of_mem _ hid, h⟩
      · rintro (h | ⟨id, hid, h⟩)
        · exact Or.inl (Or.inl h)
        · rcases List.mem_cons.mp hid with he | he
          · subst he; exact Or.inl (Or.inr h)
          · exact Or.inr ⟨id, he, h⟩

/-! ### `Same` through the previous-state holes -/

theorem HStore.Same.addOthersEvery {a b : HStore} (h : a.Same b) (lo hi : Nat) :
    (a.addOthersEvery lo hi).Same (b.addOthersEvery lo hi) := by
  refine HStore.Same.ofShell (shell_addOthersEvery a lo hi) (shell_addOthersEvery b lo hi) h ?_ ?_
  · intro sp
    apply Bool.eq_iff_iff.mpr
    rw [seeded_addOthersEvery_iff, seeded_addOthersEvery_iff, h.seeded]
    constructor
    · rintro (h1 | h1 | ⟨th, hth, he⟩)
      · exact Or.inl h1
      · exact Or.inr (Or.inl h1)
      · exact Or.inr (Or.inr ⟨th, (h.writtenThreads th).mp hth, he⟩)
    · rintro (h1 | h1 | ⟨th, hth, he⟩)
      · exact Or.inl h1
      · exact Or.inr (Or.inl h1)
      · exact Or.inr (Or.inr ⟨th, (h.writtenThreads th).mpr hth, he⟩)
  · intro sp i
    rw [holeIn_addOthersEvery_iff, holeIn_addOthersEvery_iff, h.holeInIff, h.oe]

theorem HStore.Same.withGhosts {a b : HStore} (h : a.Same b) (y : Option Nat) (u bh : List Nat) :
    ({ a with synced := y, unverified := u, behind := bh } : HStore).Same { b with synced := y, unverified := u, behind := bh } :=
  ⟨h.stored, rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, h.marks, h.seeded, h.holes⟩

/-! ### The anchor the top's store leaves -/

/-- The top's store moves a raised store's anchor only when the top lies at most just above it: a top higher up holes
the id just above the anchor (R2), or was stored already with that id under a hole. -/
theorem upper_anchor_moved (m : Nat → List Space) {s : HStore} (hs : s.raised = s) {T a a' : Nat}
    (ha : s.synced = some a)
    (h' : ((if s.stored.contains T then s else s.storeOutAllFresh m T).clears (s.clearsAbove T) T).raised.synced = some a')
    (hlt : a < a') : T ≤ a + 1 := by
  generalize hX : (if s.stored.contains T then s else s.storeOutAllFresh m T).clears (s.clearsAbove T) T = X at h'
  have hXs : Shell X (if s.stored.contains T then s else s.storeOutAllFresh m T) := by rw [← hX]; exact clears_shell _ _ _
  have hXy : X.synced = some a := by
    rw [hXs.synced]; split
    · exact ha
    · exact (shell_storeOutAllFresh_synced m s T).1.trans ha
  obtain ⟨a0, ha0, hle, hl⟩ := raised_between h'
  rw [hXy] at ha0; cases ha0
  refine Nat.le_of_not_lt fun hT => ?_
  -- The id just above the anchor is under a hole of `X`'s main history.
  have hcov : X.hole (a + 1) := by
    rw [← holeIn_main, ← hX, holeIn_clears]
    refine ⟨?_, fun hc => by omega⟩
    by_cases hc : s.stored.contains T = true
    · rw [if_pos hc]
      -- `s` raised with a stored id above the anchor: the id just above it is holed.
      have hTs : T ∈ s.stored := by simpa using hc
      rw [holeIn_main]
      apply Classical.byContradiction
      intro hno
      cases hn : listMax s.stored with
      | none => rw [listMax_none hn] at hTs; cases hTs
      | some n =>
        have hnT := listMax_ge hn T hTs
        have hfix := hs
        have hsy : s.raised.synced = some (max a (raiseTarget s.holes a n)) := raised_synced_of s ha hn
        rw [hs, ha] at hsy
        have hr : raiseTarget s.holes a n ≤ a := by simp at hsy; omega
        unfold raiseTarget at hr
        cases hlo : lowestHoledAbove s.holes a with
        | none => rw [hlo] at hr; simp at hr; omega
        | some l =>
          rw [hlo] at hr
          simp at hr
          have hl1 := lowest_ge hlo
          have hla : l = a + 1 := by omega
          subst hla
          exact hno (by
            obtain ⟨h, hm, h1, h2⟩ := lowest_attained hlo
            exact ⟨h, hm, h1, h2⟩)
    · rw [if_neg hc, holeIn_storeOutAllFresh]
      refine Or.inr ⟨Or.inl rfl, ?_, ?_⟩
      · show (s.synced.getD 0) + 1 ≤ a + 1
        rw [ha]; exact Nat.le_refl _
      · omega
  obtain ⟨h, hm, h1, h2⟩ := hcov
  obtain ⟨l, hl', hle'⟩ := lowest_le (Nat.lt_succ_self a) ⟨h, hm, h1, h2⟩
  have := hl l hl'
  omega

/-! ### The model's too-long answer, staged -/

theorem listMax_snoc_top {rest : List Nat} {T : Nat} (h : ∀ i ∈ rest, i < T) : listMax (rest ++ [T]) = some T := by
  rw [listMax_append]
  cases hn : listMax rest with
  | none => rfl
  | some n =>
    have := h n (listMax_mem hn)
    simp only [listMax, Option.elim, SyncCore.Index.optMax]
    congr 1; omega

/-- The model's fresh ids of an answer `rest ++ [T]`, each of its messages the chat did not hold. -/
def prevFresh (s : HStore) (rest : List Nat) (T : Nat) : List Nat :=
  (((rest ++ [T]).reverse.take (rest.length + 1)).filter fun i => !s.stored.contains i)

theorem mem_prevFresh {s : HStore} {rest : List Nat} {T i : Nat} :
    i ∈ prevFresh s rest T ↔ (i = T ∨ i ∈ rest) ∧ i ∉ s.stored := by
  unfold prevFresh
  have hlen : (rest ++ [T]).reverse.length = rest.length + 1 := by simp
  rw [← hlen, List.take_length]
  simp only [List.mem_filter, List.mem_reverse, List.mem_append, List.mem_singleton, Bool.not_eq_true']
  have hc : ∀ i, s.stored.contains i = false ↔ i ∉ s.stored := fun i => by simp
  simp only [hc]
  constructor
  · rintro ⟨h1 | h1, h2⟩
    · exact ⟨Or.inr h1, h2⟩
    · exact ⟨Or.inl h1, h2⟩
  · rintro ⟨h1 | h1, h2⟩
    · exact ⟨Or.inr h1, h2⟩
    · exact ⟨Or.inl h1, h2⟩

/-- The model's too-long answer of `rest ++ [T]` before its previous-state holes in every space (`tooLongStoreAll`'s
`s2`). -/
def prevModelS2 (m : Nat → List Space) (s : HStore) (rest : List Nat) (T : Nat) : HStore :=
  ((prevFresh s rest T).foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
    ((tooLongBase s (rest ++ [T]) (rest.length + 1)).clearAboveIf (s.clearsAbove T) T)).clearTagsAboveIf
    (s.clearsAbove T) T

theorem tooLongHole_snoc (s : HStore) {rest : List Nat} {T : Nat} (h : ∀ i ∈ rest, i < T) (hT : T ≤ topId) :
    tooLongHole s.synced (rest ++ [T]) = if s.anchor + 1 ≤ T - 1 then some (s.anchor + 1, T - 1) else none := by
  unfold tooLongHole
  rw [listMax_snoc_top h]
  simp only [show min (T - 1) topId = T - 1 by omega, Option.map, Option.getD]
  unfold HStore.anchor
  cases s.synced <;> rfl

theorem tooLongStoreAll_snoc (m : Nat → List Space) (s : HStore) {rest : List Nat} {T : Nat} (h : ∀ i ∈ rest, i < T)
    (hT : T ≤ topId) :
    tooLongStoreAll m s (rest ++ [T]) (rest.length + 1) =
      if s.anchor + 1 ≤ T - 1 then ((prevModelS2 m s rest T).addOthersEvery (s.anchor + 1) (T - 1)).addIn pinnedSpace 1 (T - 1)
      else prevModelS2 m s rest T := by
  unfold tooLongStoreAll prevModelS2 prevFresh
  simp only [tooLongStore, listMax_snoc_top h, tooLongHole_snoc s h hT]
  by_cases hc : s.anchor + 1 ≤ T - 1
  · simp only [hc, if_true]
  · simp only [hc, if_false]

/-! ### The two clears one at a time -/

theorem holeIn_clearAboveIf_iff (t : HStore) (c : Bool) (x : Nat) (sp : Space) (i : Nat) :
    (t.clearAboveIf c x).holeIn sp i ↔
      t.holeIn sp i ∧ ¬ ((c && t.stored.all (· ≤ x)) = true ∧ sp = Space.main ∧ x ≤ i ∧ i ≤ topId) := by
  unfold HStore.clearAboveIf HStore.clearAbove
  cases c
  · simp
  · by_cases h : t.stored.all (· ≤ x) = true
    · simp only [if_true, h, Bool.and_self, true_and]
      by_cases hsp : sp = Space.main
      · subst hsp
        simp only [HStore.holeIn, holesIn_main, inHole_subtract]
        simp
      · rw [holeIn_of_spaceHoles hsp (t := ({ t with holes := subtractRange t.holes x topId } : HStore)) (s := t) rfl]
        simp [hsp]
    · simp only [if_true, Bool.true_and]
      rw [if_neg h]
      simp [h]

theorem holeIn_clearTagsAboveIf_iff (t : HStore) (c : Bool) (x : Nat) (sp : Space) (i : Nat) :
    (t.clearTagsAboveIf c x).holeIn sp i ↔
      t.holeIn sp i ∧ ¬ ((c && t.stored.all (· ≤ x)) = true ∧ sp ∈ tagSpaces ∧ x ≤ i ∧ i ≤ topId) := by
  unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
  cases c
  · simp
  · by_cases h : t.stored.all (· ≤ x) = true
    · simp only [if_true, h, Bool.and_self, true_and]
      rw [holeIn_removeTags]
    · simp only [if_true, Bool.true_and]
      rw [if_neg h]
      simp [h]

theorem seeded_clearAboveIf (t : HStore) (c : Bool) (x : Nat) (sp : Space) :
    (t.clearAboveIf c x).seeded sp = t.seeded sp := by
  simp [HStore.seeded]

theorem seeded_clearTagsAboveIf_iff (t : HStore) (c : Bool) (x : Nat) (sp : Space) :
    (t.clearTagsAboveIf c x).seeded sp = true ↔
      t.seeded sp = true ∨ ((c && t.stored.all (· ≤ x)) = true ∧ sp ∈ tagSpaces) := by
  unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
  cases c
  · simp
  · by_cases h : t.stored.all (· ≤ x) = true
    · simp only [if_true, h, Bool.and_self, true_and]
      rw [seeded_removeTags_iff]
    · simp only [if_true, Bool.true_and]
      rw [if_neg h]
      simp [h]

theorem shell_clearTagsAboveIf (t : HStore) (c : Bool) (x : Nat) : Shell (t.clearTagsAboveIf c x) t := by
  unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
  split
  · split
    · exact shell_removeTags _ _ _
    · exact Shell.refl _
  · exact Shell.refl _

theorem reaches_clearTagsAboveIf (t : HStore) (c : Bool) (x : Nat) (sp : Space) :
    (t.clearTagsAboveIf c x).reaches sp = t.reaches sp := by
  unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
  split
  · split
    · exact reaches_removeTags _ _ _ _
    · rfl
  · rfl

/-! ### The model's stage before the previous-state holes -/

/-- Whether the clears above the top run (the top's store's `clearsAbove`, nothing stored above the top). -/
def prevClears (s : HStore) (T : Nat) : Prop := (s.clearsAbove T && s.stored.all (· ≤ T)) = true

theorem all_le_append_fresh {l f : List Nat} {T : Nat} (hf : ∀ i ∈ f, i ≤ T) :
    (l ++ f).all (· ≤ T) = l.all (· ≤ T) := by
  rw [List.all_append]
  have : f.all (· ≤ T) = true := List.all_eq_true.mpr fun i hi => by simpa using hf i hi
  rw [this, Bool.and_true]

theorem prevModelS2_facts (m : Nat → List Space) (s : HStore) {rest : List Nat} {T : Nat} (hr : ∀ i ∈ rest, i < T)
    (hT : T ≤ topId) :
    let S := prevModelS2 m s rest T
    S.synced = some (max s.anchor T) ∧ S.marks = s.marks ∧
      (∀ i, i ∈ S.stored ↔ i ∈ s.stored ∨ i = T ∨ i ∈ rest) ∧ (∀ sp, S.reaches sp = s.reaches sp) ∧
      (∀ sp, S.seeded sp = true ↔ s.seeded sp = true ∨
        (∃ id ∈ prevFresh s rest T, sp ∈ (m id).filter (· != Space.main) ∧ sp ≠ Space.main ∧ s.reaches sp = true) ∨
        (prevClears s T ∧ sp ∈ tagSpaces)) ∧
      (∀ sp i, S.holeIn sp i ↔
        ((s.holeIn sp i ∨ (sp = Space.main ∧ s.anchor + 1 ≤ i ∧ i ≤ T - 1)) ∨
          ∃ id ∈ prevFresh s rest T, sp ∈ (m id).filter (· != Space.main) ∧ s.reaches sp = true ∧
            s.anchor + 1 ≤ i ∧ i ≤ id - 1) ∧
        ¬ (prevClears s T ∧ (sp = Space.main ∨ sp ∈ tagSpaces) ∧ T ≤ i ∧ i ≤ topId)) := by
  intro S
  have hfle : ∀ i ∈ prevFresh s rest T, i ≤ T := by
    intro i hi
    rcases (mem_prevFresh.mp hi).1 with h | h
    · omega
    · exact Nat.le_of_lt (hr i h)
  generalize hB : tooLongBase s (rest ++ [T]) (rest.length + 1) = B
  have hBst : B.stored = s.stored ++ prevFresh s rest T := by rw [← hB]; rfl
  have hBsy : B.synced = some (max s.anchor T) := by
    rw [← hB]; unfold tooLongBase; rw [listMax_snoc_top hr]
  have hBm : B.marks = s.marks := by rw [← hB]; rfl
  have hBsh : B.spaceHoles = s.spaceHoles := by rw [← hB]; rfl
  have hBall : B.stored.all (· ≤ T) = s.stored.all (· ≤ T) := by rw [hBst, all_le_append_fresh hfle]
  have hBh : ∀ sp i, B.holeIn sp i ↔ s.holeIn sp i ∨ (sp = Space.main ∧ s.anchor + 1 ≤ i ∧ i ≤ T - 1) := by
    intro sp i
    by_cases hsp : sp = Space.main
    · subst hsp
      have hh : B.holes = s.holes ++ ((tooLongHole s.synced (rest ++ [T])).map fun h => uncovered s.holes h.1 h.2).getD [] := by
        rw [← hB]; rfl
      simp only [HStore.holeIn, holesIn_main, hh, tooLongHole_snoc s hr hT]
      by_cases hc : s.anchor + 1 ≤ T - 1
      · simp only [hc, if_true, Option.map, Option.getD]
        rw [inHole_append_uncovered]; simp
      · simp only [hc, if_false, Option.map, Option.getD, List.append_nil]
        constructor
        · intro h; exact Or.inl h
        · rintro (h | ⟨-, h1, h2⟩)
          · exact h
          · omega
    · rw [holeIn_of_spaceHoles hsp hBsh]; simp [hsp]
  have hBr : ∀ sp, B.reaches sp = s.reaches sp := reaches_of_spaceHoles hBsh
  generalize hC : B.clearAboveIf (s.clearsAbove T) T = C
  obtain ⟨f1, f2, f3, f4⟩ := foldl_fans (fun id => (m id).filter (· != Space.main)) (s.anchor + 1) (prevFresh s rest T) C
  have hS : S = ((prevFresh s rest T).foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1)
      (id - 1)) C).clearTagsAboveIf (s.clearsAbove T) T := by
    show prevModelS2 m s rest T = _
    unfold prevModelS2; rw [hB, hC]
  generalize hG : (prevFresh s rest T).foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main))
    (s.anchor + 1) (id - 1)) C = G at f1 f2 f3 f4 hS
  have hCst : C.stored = B.stored := by rw [← hC]; exact clearAboveIf_stored _ _ _
  have hCr : ∀ sp, C.reaches sp = s.reaches sp := fun sp => by
    rw [← hC]; exact (reaches_of_spaceHoles (clearAboveIf_spaceHoles _ _ _) sp).trans (hBr sp)
  have hGall : G.stored.all (· ≤ T) = s.stored.all (· ≤ T) := by rw [f1.stored, hCst, hBall]
  have hSsh := shell_clearTagsAboveIf G (s.clearsAbove T) T
  rw [← hS] at hSsh
  refine ⟨?_, ?_, fun i => ?_, fun sp => ?_, fun sp => ?_, fun sp i => ?_⟩
  · rw [hSsh.synced, f1.synced, ← hC, clearAboveIf_synced, hBsy]
  · rw [hSsh.marks, f1.marks, ← hC]; simpa using hBm
  · rw [hSsh.stored, f1.stored, hCst, hBst, List.mem_append, mem_prevFresh]
    constructor
    · rintro (h | ⟨h | h, -⟩)
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr h)
    · rintro (h | h | h)
      · exact Or.inl h
      · by_cases hs : i ∈ s.stored
        · exact Or.inl hs
        · exact Or.inr ⟨Or.inl h, hs⟩
      · by_cases hs : i ∈ s.stored
        · exact Or.inl hs
        · exact Or.inr ⟨Or.inr h, hs⟩
  · rw [hS, reaches_clearTagsAboveIf, f2, hCr]
  · rw [hS, seeded_clearTagsAboveIf_iff, f3, hGall, hCr]
    have hCs : C.seeded sp = s.seeded sp := by
      rw [← hC, seeded_clearAboveIf]; simp [HStore.seeded, hBsh]
    rw [hCs]
    unfold prevClears
    constructor
    · rintro ((h | h) | h)
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr h)
    · rintro (h | h | h)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr h)
      · exact Or.inr h
  · rw [hS, holeIn_clearTagsAboveIf_iff, f4, hGall, ← hC, holeIn_clearAboveIf_iff, hBall, hBh,
      reaches_of_spaceHoles (clearAboveIf_spaceHoles _ _ _), hBr]
    unfold prevClears
    have hnt : Space.main ∉ tagSpaces := fun h => tagSpaces_ne _ h rfl
    constructor
    · rintro ⟨(⟨h, hc⟩ | ⟨id, hid, h1, h2, h3, h4⟩), hc2⟩
      · refine ⟨Or.inl h, fun ⟨e1, e2, e3⟩ => ?_⟩
        rcases e2 with e2 | e2
        · exact hc ⟨e1, e2, e3⟩
        · exact hc2 ⟨e1, e2, e3⟩
      · refine ⟨Or.inr ⟨id, hid, h1, h2, h3, h4⟩, fun ⟨e1, e2, e3⟩ => ?_⟩
        rcases e2 with e2 | e2
        · subst e2; simp at h1
        · exact hc2 ⟨e1, e2, e3⟩
    · rintro ⟨h | ⟨id, hid, h1, h2, h3, h4⟩, hc⟩
      · exact ⟨Or.inl ⟨h, fun ⟨e1, e2, e3⟩ => hc ⟨e1, Or.inl e2, e3⟩⟩, fun ⟨e1, e2, e3⟩ => hc ⟨e1, Or.inr e2, e3⟩⟩
      · exact ⟨Or.inr ⟨id, hid, h1, h2, h3, h4⟩, fun ⟨e1, e2, e3⟩ => hc ⟨e1, Or.inr e2, e3⟩⟩

/-! ### The host's stores: the top, then the rest -/

/-- The top's store before its raise (`storeUpper [T]` on a raised store). -/
def prevX0 (m : Nat → List Space) (s : HStore) (T : Nat) : HStore :=
  (if s.stored.contains T then s else s.storeOutAllFresh m T).clears (s.clearsAbove T) T

theorem storeUpper_prevX0 (m : Nat → List Space) {s : HStore} (hs : s.raised = s) (T : Nat) :
    s.storeUpper m [T] = (prevX0 m s T).raised := by
  simp only [HStore.storeUpper, listMax, Option.elim, hs, List.foldl_cons, List.foldl_nil, HStore.storeOutAll,
    prevX0, HStore.clears]

theorem prevX0_facts (m : Nat → List Space) (s : HStore) (T : Nat) :
    let X := prevX0 m s T
    X.synced = s.synced ∧ X.unverified = s.unverified ∧ X.behind = s.behind ∧ X.marks = s.marks ∧
      (∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i = T) ∧ (∀ sp, X.reaches sp = s.reaches sp) ∧
      (∀ sp, X.seeded sp = true ↔ s.seeded sp = true ∨
        (T ∉ s.stored ∧ sp ∈ (m T).filter (· != Space.main) ∧ sp ≠ Space.main ∧ s.reaches sp = true) ∨
        (prevClears s T ∧ sp ∈ tagSpaces)) ∧
      (∀ sp i, X.holeIn sp i ↔
        (s.holeIn sp i ∨ (T ∉ s.stored ∧ R2At m s T sp ∧ s.anchor + 1 ≤ i ∧ i ≤ T - 1)) ∧
          ¬ (prevClears s T ∧ (sp = Space.main ∨ sp ∈ tagSpaces) ∧ T ≤ i ∧ i ≤ topId)) := by
  intro X
  generalize hB : (if s.stored.contains T then s else s.storeOutAllFresh m T) = B
  have hX : X = B.clears (s.clearsAbove T) T := by show prevX0 m s T = _; unfold prevX0; rw [hB]
  have hXs : Shell X B := by rw [hX]; exact clears_shell _ _ _
  by_cases hT : s.stored.contains T = true
  · have hTs : T ∈ s.stored := by simpa using hT
    rw [if_pos hT] at hB
    subst hB
    have hall : (s.clearsAbove T && X.stored.all (· ≤ T)) = (s.clearsAbove T && s.stored.all (· ≤ T)) := by
      rw [hXs.stored]
    refine ⟨hXs.synced, hXs.unverified, hXs.behind, hXs.marks, fun i => ?_, fun sp => ?_, fun sp => ?_, fun sp i => ?_⟩
    · rw [hXs.stored]
      constructor
      · exact Or.inl
      · rintro (h | h)
        · exact h
        · subst h; exact hTs
    · rw [hX, reaches_clears]
    · rw [hX, seeded_clears]
      unfold prevClears
      constructor
      · rintro (h | h)
        · exact Or.inl h
        · exact Or.inr (Or.inr h)
      · rintro (h | ⟨h, -⟩ | h)
        · exact Or.inl h
        · exact absurd hTs h
        · exact Or.inr h
    · rw [hX, holeIn_clears]
      unfold prevClears
      constructor
      · rintro ⟨h, hc⟩
        exact ⟨Or.inl h, hc⟩
      · rintro ⟨h | ⟨h, -⟩, hc⟩
        · exact ⟨h, hc⟩
        · exact absurd hTs h
  · have hT' : s.stored.contains T = false := by simpa using hT
    have hTs : T ∉ s.stored := by simpa using hT
    rw [if_neg hT] at hB
    subst hB
    obtain ⟨f1, f2, f3, f4, f5⟩ := shell_storeOutAllFresh_synced m s T
    have hle : ∀ i ∈ [T], i ≤ T := by simp
    have hall : (s.storeOutAllFresh m T).stored.all (· ≤ T) = s.stored.all (· ≤ T) := by
      rw [f5, all_le_append_fresh hle]
    refine ⟨hXs.synced.trans f1, hXs.unverified.trans f2, hXs.behind.trans f3, hXs.marks.trans f4, fun i => ?_,
      fun sp => ?_, fun sp => ?_, fun sp i => ?_⟩
    · rw [hXs.stored, f5]; simp
    · rw [hX, reaches_clears, reaches_storeOutAllFresh]
    · rw [hX, seeded_clears, seeded_storeOutAllFresh, hall]
      unfold prevClears
      constructor
      · rintro ((h | h) | h)
        · exact Or.inl h
        · exact Or.inr (Or.inl ⟨hTs, h⟩)
        · exact Or.inr (Or.inr h)
      · rintro (h | ⟨-, h⟩ | h)
        · exact Or.inl (Or.inl h)
        · exact Or.inl (Or.inr h)
        · exact Or.inr h
    · rw [hX, holeIn_clears, holeIn_storeOutAllFresh, hall]
      unfold prevClears
      constructor
      · rintro ⟨h | h, hc⟩
        · exact ⟨Or.inl h, hc⟩
        · exact ⟨Or.inr ⟨hTs, h⟩, hc⟩
      · rintro ⟨h | ⟨-, h⟩, hc⟩
        · exact ⟨Or.inl h, hc⟩
        · exact ⟨Or.inr h, hc⟩

/-! ### The host's stage is the model's -/

/-- The anchor after the top's store: at or above the old one, and above it only when the top lies at most just above
the old one. -/
theorem prevX1_anchor (m : Nat → List Space) {s : HStore} (hs : s.raised = s) (T : Nat) :
    s.anchor ≤ (prevX0 m s T).raised.anchor ∧
      ((prevX0 m s T).raised.anchor = s.anchor ∨ T ≤ s.anchor + 1) := by
  obtain ⟨f1, -⟩ := prevX0_facts m s T
  cases ha : s.synced with
  | none =>
    have : (prevX0 m s T).raised.synced = none := by
      rw [raised_synced_of_none _ (Or.inl (f1.trans ha)), f1, ha]
    simp [HStore.anchor, this, ha]
  | some a =>
    cases h' : (prevX0 m s T).raised.synced with
    | none =>
      have := raised_synced_none h'
      rw [f1, ha] at this; cases this
    | some a' =>
      obtain ⟨a0, ha0, hle, -⟩ := raised_between h'
      rw [f1, ha] at ha0
      have he0 : a = a0 := Option.some.inj ha0
      subst he0
      simp only [HStore.anchor, h', ha, Option.getD]
      refine ⟨hle, ?_⟩
      by_cases he : a' = a
      · exact Or.inl he
      · exact Or.inr (upper_anchor_moved m hs ha h' (by omega))

/-- The host's stores, then the main hole of the previous state (the rest of its holes in every space are
`addOthersEvery`'s, on both sides), say what the model's stage says, but for the anchor and the ghosts. -/
theorem prev_stage_same (m : Nat → List Space) {s : HStore} (hs : s.raised = s) {T : Nat} (hT : T ≤ topId)
    {rest : List Nat} (hr : ∀ i ∈ rest, i < T) (y : Option Nat) (u bh : List Nat) :
    let Y := rest.foldl (fun t i => t.storeOutAll m i) (prevX0 m s T).raised
    let Z := if s.anchor + 1 ≤ T - 1 then Y.addIn Space.main (s.anchor + 1) (T - 1) else Y
    ({ Z with synced := y, unverified := u, behind := bh } : HStore).Same
      { prevModelS2 m s rest T with synced := y, unverified := u, behind := bh } := by
  intro Y Z
  obtain ⟨x1, x2, x3, x4, x5, x6, x7, x8⟩ := prevX0_facts m s T
  generalize hX : prevX0 m s T = X at x1 x2 x3 x4 x5 x6 x7 x8
  obtain ⟨y1, y2, y3, y4, y5, y6, y7, y8⟩ := foldl_storeOutAll m rest X.raised
  obtain ⟨n1, n2, n3, n4, n5, n6⟩ := prevModelS2_facts m s hr hT
  have hanc := prevX1_anchor m hs T
  rw [hX] at hanc
  have hYdef : Y = rest.foldl (fun t i => t.storeOutAll m i) X.raised := by rw [← hX]
  have hXr : ∀ sp, X.raised.reaches sp = s.reaches sp := fun sp =>
    (reaches_of_spaceHoles (raised_spaceHoles X) sp).trans (x6 sp)
  have hXst : ∀ i, i ∈ X.raised.stored ↔ i ∈ s.stored ∨ i = T := fun i => by rw [raised_stored]; exact x5 i
  have hrest_ns : ∀ id ∈ rest, (id ∉ X.raised.stored ↔ id ∉ s.stored) := by
    intro id hid
    have := hr id hid
    rw [hXst]
    constructor
    · intro h hs'; exact h (Or.inl hs')
    · rintro h (h' | h')
      · exact h h'
      · omega
  have hR : ∀ id sp, R2At m X.raised id sp ↔ R2At m s id sp := fun id sp => by unfold R2At; rw [hXr]
  -- The fields of `Z`.
  have hZsh : Shell Z Y := by
    show Shell (if s.anchor + 1 ≤ T - 1 then Y.addIn Space.main (s.anchor + 1) (T - 1) else Y) Y
    split
    · exact shell_addIn _ _ _ _
    · exact Shell.refl _
  have hZseed : ∀ sp, Z.seeded sp = Y.seeded sp := fun sp => by
    show (if s.anchor + 1 ≤ T - 1 then Y.addIn Space.main (s.anchor + 1) (T - 1) else Y).seeded sp = _
    split
    · apply Bool.eq_iff_iff.mpr; rw [seeded_addIn_iff]; simp
    · rfl
  have hZh : ∀ sp i, Z.holeIn sp i ↔ Y.holeIn sp i ∨ (sp = Space.main ∧ s.anchor + 1 ≤ i ∧ i ≤ T - 1) := by
    intro sp i
    show (if s.anchor + 1 ≤ T - 1 then Y.addIn Space.main (s.anchor + 1) (T - 1) else Y).holeIn sp i ↔ _
    split
    · rw [holeIn_addIn]
      constructor
      · rintro (h | ⟨h1, h2⟩)
        · exact Or.inl h
        · exact Or.inr ⟨h1.symm, h2⟩
      · rintro (h | ⟨h1, h2⟩)
        · exact Or.inl h
        · exact Or.inr ⟨h1.symm, h2⟩
    · constructor
      · exact Or.inl
      · rintro (h | ⟨-, h1, h2⟩)
        · exact h
        · omega
  refine ⟨fun i => ?_, rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun th => ?_, fun sp => ?_, fun sp i => ?_⟩
  · show i ∈ Z.stored ↔ i ∈ (prevModelS2 m s rest T).stored
    rw [hZsh.stored, n3, hYdef, y5, hXst]
    constructor
    · rintro ((h | h) | h)
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr h)
    · rintro (h | h | h)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr h)
      · exact Or.inr h
  · show (Z.marks.lookup th).getD 0 = ((prevModelS2 m s rest T).marks.lookup th).getD 0
    rw [hZsh.marks, hYdef, y4, raised_marks, x4, n2]
  · show Z.seeded sp = (prevModelS2 m s rest T).seeded sp
    apply Bool.eq_iff_iff.mpr
    rw [hZseed, hYdef, y7, n5]
    have hXs : X.raised.seeded sp = X.seeded sp := by unfold HStore.seeded; rw [raised_spaceHoles]
    rw [hXs, x7, hXr]
    constructor
    · rintro ((h | ⟨hTs, h⟩ | h) | ⟨id, hid, hn, h⟩)
      · exact Or.inl h
      · exact Or.inr (Or.inl ⟨T, mem_prevFresh.mpr ⟨Or.inl rfl, hTs⟩, h⟩)
      · exact Or.inr (Or.inr h)
      · exact Or.inr (Or.inl ⟨id, mem_prevFresh.mpr ⟨Or.inr hid, (hrest_ns id hid).mp hn⟩, h⟩)
    · rintro (h | ⟨id, hid, h⟩ | h)
      · exact Or.inl (Or.inl h)
      · obtain ⟨hid1 | hid1, hns⟩ := mem_prevFresh.mp hid
        · subst hid1; exact Or.inl (Or.inr (Or.inl ⟨hns, h⟩))
        · exact Or.inr ⟨id, hid1, (hrest_ns id hid1).mpr hns, h⟩
      · exact Or.inl (Or.inr (Or.inr h))
  · show Z.inHoleIn sp i = (prevModelS2 m s rest T).inHoleIn sp i
    apply inHoleIn_eq_of_iff
    rw [hZh, hYdef, y8, holeIn_raised, x8, n6]
    have hA1 : s.anchor ≤ X.raised.anchor := hanc.1
    constructor
    · rintro ((⟨h | ⟨hTs, hR2, h1, h2⟩, hc⟩ | ⟨id, hid, hns, hR2, h1, h2⟩) | ⟨he, h1, h2⟩)
      · exact ⟨Or.inl (Or.inl h), hc⟩
      · rcases hR2 with he | ⟨hf, hre⟩
        · exact ⟨Or.inl (Or.inr ⟨he, h1, h2⟩), hc⟩
        · exact ⟨Or.inr ⟨T, mem_prevFresh.mpr ⟨Or.inl rfl, hTs⟩, hf, hre, h1, h2⟩, hc⟩
      · have hidT := hr id hid
        have hc : ¬ (prevClears s T ∧ (sp = Space.main ∨ sp ∈ tagSpaces) ∧ T ≤ i ∧ i ≤ topId) :=
          fun ⟨_, _, h3, _⟩ => by omega
        rw [hR] at hR2
        rcases hR2 with he | ⟨hf, hre⟩
        · exact ⟨Or.inl (Or.inr ⟨he, by omega, by omega⟩), hc⟩
        · exact ⟨Or.inr ⟨id, mem_prevFresh.mpr ⟨Or.inr hid, (hrest_ns id hid).mp hns⟩, hf, hre, by omega, h2⟩, hc⟩
      · exact ⟨Or.inl (Or.inr ⟨he, h1, h2⟩), fun ⟨_, _, h3, _⟩ => by omega⟩
    · rintro ⟨(h | ⟨he, h1, h2⟩) | ⟨id, hid, hf, hre, h1, h2⟩, hc⟩
      · exact Or.inl (Or.inl ⟨Or.inl h, hc⟩)
      · exact Or.inr ⟨he, h1, h2⟩
      · obtain ⟨hid1 | hid1, hns⟩ := mem_prevFresh.mp hid
        · subst hid1
          exact Or.inl (Or.inl ⟨Or.inr ⟨hns, Or.inr ⟨hf, hre⟩, h1, h2⟩, hc⟩)
        · have hidT := hr id hid1
          rcases hanc.2 with ha | ha
          · refine Or.inl (Or.inr ⟨id, hid1, (hrest_ns id hid1).mpr hns, (hR id sp).mpr (Or.inr ⟨hf, hre⟩), ?_, h2⟩)
            rw [ha]; exact h1
          · omega

/-! ### The ghosts and the anchor commute with the hole moves -/

/-- The store with its anchor and both ghosts set. -/
def HStore.withG (t : HStore) (y : Option Nat) (u bh : List Nat) : HStore :=
  { t with synced := y, unverified := u, behind := bh }

theorem withG_withHolesIn (t : HStore) (y : Option Nat) (u bh : List Nat) (sp : Space) (l : List (Nat × Nat)) :
    (t.withG y u bh).withHolesIn sp l = (t.withHolesIn sp l).withG y u bh := by
  unfold HStore.withHolesIn HStore.withG; split <;> rfl

theorem withG_holesIn (t : HStore) (y : Option Nat) (u bh : List Nat) (sp : Space) :
    (t.withG y u bh).holesIn sp = t.holesIn sp := rfl

theorem withG_addIn (t : HStore) (y : Option Nat) (u bh : List Nat) (sp : Space) (lo hi : Nat) :
    (t.withG y u bh).addIn sp lo hi = (t.addIn sp lo hi).withG y u bh := by
  unfold HStore.addIn; rw [withG_holesIn, withG_withHolesIn]

theorem withG_reaches (t : HStore) (y : Option Nat) (u bh : List Nat) (sp : Space) :
    (t.withG y u bh).reaches sp = t.reaches sp := rfl

theorem withG_addFanAllIn (t : HStore) (y : Option Nat) (u bh : List Nat) (sps : List Space) (lo hi : Nat) :
    (t.withG y u bh).addFanAllIn sps lo hi = (t.addFanAllIn sps lo hi).withG y u bh := by
  unfold HStore.addFanAllIn
  induction sps generalizing t with
  | nil => rfl
  | cons x rest ih =>
    simp only [List.foldl_cons]
    have : (t.withG y u bh).addFanIn x lo hi = (t.addFanIn x lo hi).withG y u bh := by
      unfold HStore.addFanIn; rw [withG_reaches]; split
      · exact withG_addIn _ _ _ _ _ _ _
      · rfl
    rw [this, ih]

theorem withG_addAllIn (t : HStore) (y : Option Nat) (u bh : List Nat) (sps : List Space) (lo hi : Nat) :
    (t.withG y u bh).addAllIn sps lo hi = (t.addAllIn sps lo hi).withG y u bh := by
  unfold HStore.addAllIn
  induction sps generalizing t with
  | nil => rfl
  | cons x rest ih => simp only [List.foldl_cons]; rw [withG_addIn, ih]

theorem withG_addOthersEvery (t : HStore) (y : Option Nat) (u bh : List Nat) (lo hi : Nat) :
    (t.withG y u bh).addOthersEvery lo hi = (t.addOthersEvery lo hi).withG y u bh := by
  unfold HStore.addOthersEvery
  have hw : (t.withG y u bh).writtenThreads = t.writtenThreads := rfl
  rw [hw, withG_addAllIn]
  generalize t.addAllIn tagSpaces lo hi = t0
  generalize t.writtenThreads = L
  induction L generalizing t0 with
  | nil => rfl
  | cons th rest ih =>
    simp only [List.foldl_cons]
    have hm : (t0.withG y u bh).markOf th = t0.markOf th := rfl
    rw [hm, withG_addIn, withG_addFanAllIn, ih]

theorem withG_raised_same (t : HStore) (u bh : List Nat) :
    (t.withG t.synced u bh).raised = t.raised.withG t.raised.synced u bh := by
  rw [raised_shell (t.withG t.synced u bh)]
  have : (t.withG t.synced u bh).raised.synced = t.raised.synced :=
    raised_synced_congr (fun _ => Iff.rfl) rfl (fun _ => Iff.rfl)
  rw [this, raised_shell t]
  rfl

/-! ### The derived raise along its path -/

/-- Raising from any id between an anchor and where the raise from it ends ends there too. -/
theorem raise_path (t : HStore) {a b r : Nat} (ha : t.synced = some a) (hr : t.raised.synced = some r) (hab : a ≤ b)
    (hbr : b ≤ r) : ({ t with synced := some b } : HStore).raised.synced = some r := by
  obtain ⟨a0, ha0, hle, hl⟩ := raised_between hr
  rw [ha] at ha0
  have he : a = a0 := Option.some.inj ha0
  subst he
  cases hn : listMax t.stored with
  | none =>
    rw [raised_synced_of_none t (Or.inr hn), ha] at hr
    have : a = r := Option.some.inj hr
    subst this
    have hb : b = a := by omega
    subst hb
    exact raised_synced_of_none _ (Or.inr hn)
  | some n =>
    rw [raised_synced_of t ha hn] at hr
    have hr' := Option.some.inj hr
    rw [raised_synced_of ({ t with synced := some b } : HStore) rfl hn]
    have hlb : lowestHoledAbove t.holes b = lowestHoledAbove t.holes a :=
      lowest_between hab (fun l hl' => Nat.lt_of_le_of_lt hbr (hl l hl'))
    have : raiseTarget t.holes b n = raiseTarget t.holes a n := by unfold raiseTarget; rw [hlb]
    show some (max b (raiseTarget t.holes b n)) = some r
    rw [this]; congr 1; omega

/-! ### Small facts the assembly reads -/

theorem addHoleWrite_pinned (t : HStore) {hi : Nat} (h1 : 1 ≤ hi) :
    t.addHoleWrite pinnedIndexSpace 1 hi = t.addIn pinnedSpace 1 hi := by
  unfold HStore.addHoleWrite
  rw [if_neg (by omega), if_neg (by decide), if_neg (by decide)]
  rfl

theorem holeEvery_split (t : HStore) (lo hi : Nat) : t.holeEvery lo hi = (t.addIn Space.main lo hi).addOthersEvery lo hi := rfl

/-- Two lists alike in their newest id. -/
theorem listMax_of_bounded {l l' : List Nat} {n : Nat} (hn : listMax l = some n) (hsub : ∀ i ∈ l, i ∈ l')
    (hle : ∀ i ∈ l', i ∈ l ∨ i ≤ n) : listMax l' = some n := by
  have hnl' : n ∈ l' := hsub n (listMax_mem hn)
  cases hm : listMax l' with
  | none => rw [listMax_none hm] at hnl'; cases hnl'
  | some n' =>
    have h1 := listMax_ge hm n hnl'
    rcases hle n' (listMax_mem hm) with h | h
    · have := listMax_ge hn n' h; congr 1; omega
    · congr 1; omega

/-- The raise of two stores alike in their newest stored id, anchor and the main history's covered ids. -/
theorem raised_synced_congr_max {X Z : HStore} (hn : listMax Z.stored = listMax X.stored) (hsy : Z.synced = X.synced)
    (hh : ∀ i, Z.hole i ↔ X.hole i) : Z.raised.synced = X.raised.synced := by
  cases ha : X.synced with
  | none =>
    rw [raised_synced_of_none Z (Or.inl (hsy.trans ha)), raised_synced_of_none X (Or.inl ha), hsy, ha]
  | some a =>
    cases hm : listMax X.stored with
    | none =>
      rw [raised_synced_of_none Z (Or.inr (hn.trans hm)), raised_synced_of_none X (Or.inr hm), hsy, ha]
    | some n =>
      rw [raised_synced_of Z (hsy.trans ha) (hn.trans hm), raised_synced_of X ha hm, raiseTarget_congr (n := n) (a := a)
        (H1 := Z.holes) (H2 := X.holes) hh]

/-- The previous-state hole's top below an answer's top. -/
theorem prevHoleTop_of {T : Nat} (h1 : 1 ≤ T) (hT : T ≤ topId) : prevHoleTop T = T - 1 := by
  unfold prevHoleTop
  rw [if_neg (by simp; omega)]
  omega

/-! ### The assembly -/

/-- A top more than one above a raised store's anchor leaves the id just above the anchor under a hole. -/
theorem prevX0_hole_next (m : Nat → List Space) {s : HStore} (hs : s.raised = s) {T a : Nat} (ha : s.synced = some a)
    (hT : a + 1 < T) : (prevX0 m s T).hole (a + 1) := by
  rw [← holeIn_main, (prevX0_facts m s T).2.2.2.2.2.2.2]
  refine ⟨?_, fun hc => by omega⟩
  by_cases hTs : T ∈ s.stored
  · left
    rw [holeIn_main]
    apply Classical.byContradiction
    intro hno
    cases hn : listMax s.stored with
    | none => rw [listMax_none hn] at hTs; cases hTs
    | some n =>
      have hnT := listMax_ge hn T hTs
      have hsy : s.raised.synced = some (max a (raiseTarget s.holes a n)) := raised_synced_of s ha hn
      rw [hs, ha] at hsy
      have hr : raiseTarget s.holes a n ≤ a := by simp at hsy; omega
      unfold raiseTarget at hr
      cases hlo : lowestHoledAbove s.holes a with
      | none => rw [hlo] at hr; simp at hr; omega
      | some l =>
        rw [hlo] at hr
        simp at hr
        have hl1 := lowest_ge hlo
        have hla : l = a + 1 := by omega
        subst hla
        exact hno (lowest_attained hlo)
  · right
    refine ⟨hTs, Or.inl rfl, ?_, by omega⟩
    show (s.synced.getD 0) + 1 ≤ a + 1
    rw [ha]; exact Nat.le_refl _

/-- The raise of two stores from one anchor, alike in their newest id and above the anchor in their covered ids. -/
theorem raised_synced_above {X Z : HStore} {a : Nat} (hz : Z.synced = some a) (hx : X.synced = some a)
    (hn : listMax Z.stored = listMax X.stored) (hh : ∀ i, a < i → (Z.hole i ↔ X.hole i)) :
    Z.raised.synced = X.raised.synced := by
  cases hm : listMax X.stored with
  | none => rw [raised_synced_of_none Z (Or.inr (hn.trans hm)), raised_synced_of_none X (Or.inr hm), hz, hx]
  | some n =>
    rw [raised_synced_of Z hz (hn.trans hm), raised_synced_of X hx hm]
    unfold raiseTarget
    rw [lowest_congr (L1 := Z.holes) (L2 := X.holes) (a := a) hh]

/-- A channel's previous-state write: the batch's stores (the answer's top `.UpperHistoryBlock`, then its other
messages `.Random`, Postbox's batches in the server's order, newest first), then `writePreviousState`'s calls with
the hole's start the prepass read (the anchor + 1, 1 without one) and the anchor the finalize reads, applied to a raised
store, say of the chat's history what the model's too-long answer says (`tooLongStoreAll`, raised), but for the ids it
leaves unverified (the channel's `invalidatedPts`) and what is owed: ghosts no index write moves. -/
theorem writePreviousState_refines (m : Nat → List Space) {s : HStore} (hs : s.raised = s) {T : Nat} (hT1 : 1 ≤ T)
    (hT : T ≤ topId) {rest : List Nat} (hr : ∀ i ∈ rest, i < T) :
    let X := L1Call.applyAll m s [.storeUpper [T], .storeRandom rest]
    (L1Call.applyAll m X (writePreviousState ⟨s.anchor + 1, X.synced⟩ T)).Same
      { (tooLongStoreAll m s (rest ++ [T]) (rest.length + 1)).raised with
        unverified := s.unverified, behind := s.behind } := by
  intro X
  obtain ⟨x1, x2, x3, x4, x5, x6, x7, x8⟩ := prevX0_facts m s T
  generalize hX0 : prevX0 m s T = X0 at x1 x2 x3 x4 x5 x6 x7 x8
  obtain ⟨y1, y2, y3, y4, y5, y6, y7, y8⟩ := foldl_storeOutAll m rest X0.raised
  generalize hY : rest.foldl (fun t i => t.storeOutAll m i) X0.raised = Y at y1 y2 y3 y4 y5 y6 y7 y8
  have hXY : X = Y.raised := by
    show L1Call.apply m (L1Call.apply m s (.storeUpper [T])) (.storeRandom rest) = _
    simp only [L1Call.apply]
    rw [storeUpper_prevX0 m hs T, hX0]
    unfold HStore.storeRandom
    rw [raised_idem, hY]
  have hYu : Y.unverified = s.unverified := by rw [y2, raised_unverified, x2]
  have hYb : Y.behind = s.behind := by rw [y3, raised_behind, x3]
  have hXG : X = Y.withG X.synced s.unverified s.behind := by
    rw [hXY, raised_shell Y, ← hYu, ← hYb]; rfl
  -- The previous state's holes.
  generalize hlo : s.anchor + 1 = lo
  generalize hhi : T - 1 = hi
  have hcalls : writePreviousState ⟨lo, X.synced⟩ T =
      (if lo ≤ hi then [.addHoleEverywhere lo hi, .addHole pinnedIndexSpace 1 hi] else []) ++
        (if X.synced.all (· < T) then [.setAnchor T] else []) := by
    unfold writePreviousState
    simp only [prevHoleTop_of hT1 hT, hhi]
    have : (T != 0) = true := by simp; omega
    simp only [this, Bool.true_and]
  rw [hcalls]
  -- The stage before the holes in every space, on both sides.
  generalize hZ : (if lo ≤ hi then Y.addIn Space.main lo hi else Y) = Z
  have hstage := prev_stage_same m hs hT hr
  simp only [hX0, hY, hlo, hhi, hZ] at hstage
  -- `F`: the holes in every space but the main history's, and the pinned tag's.
  have hF : ∀ (t : HStore) (σ : Option Nat) (u bh : List Nat),
      (if lo ≤ hi then ((t.addOthersEvery lo hi).addIn pinnedSpace 1 hi) else t).withG σ u bh =
        if lo ≤ hi then (((t.withG σ u bh).addOthersEvery lo hi).addIn pinnedSpace 1 hi) else t.withG σ u bh := by
    intro t σ u bh
    split
    · rw [withG_addOthersEvery, withG_addIn]
    · rfl
  have hK : ∀ σ : Option Nat,
      ((if lo ≤ hi then ((Z.addOthersEvery lo hi).addIn pinnedSpace 1 hi) else Z).withG σ s.unverified s.behind).Same
        ((if lo ≤ hi then (((prevModelS2 m s rest T).addOthersEvery lo hi).addIn pinnedSpace 1 hi)
          else prevModelS2 m s rest T).withG σ s.unverified s.behind) := by
    intro σ
    rw [hF, hF]
    have h0 : (Z.withG σ s.unverified s.behind).Same ((prevModelS2 m s rest T).withG σ s.unverified s.behind) :=
      hstage σ s.unverified s.behind
    split
    · rename_i hle
      have h1 := (h0.addOthersEvery lo hi).addHoleWrite pinnedIndexSpace 1 hi
      rwa [addHoleWrite_pinned _ (by omega), addHoleWrite_pinned _ (by omega)] at h1
    · exact h0
  have hM : tooLongStoreAll m s (rest ++ [T]) (rest.length + 1) =
      if lo ≤ hi then (((prevModelS2 m s rest T).addOthersEvery lo hi).addIn pinnedSpace 1 hi)
      else prevModelS2 m s rest T := by
    rw [tooLongStoreAll_snoc m s hr hT, hlo, hhi]
  rw [hM]
  generalize hMM : (if lo ≤ hi then (((prevModelS2 m s rest T).addOthersEvery lo hi).addIn pinnedSpace 1 hi)
      else prevModelS2 m s rest T) = M at hK
  -- The holes' moves on the host's side.
  have hW : L1Call.applyAll m X (if lo ≤ hi then [.addHoleEverywhere lo hi, .addHole pinnedIndexSpace 1 hi] else []) =
      (if lo ≤ hi then ((Z.addOthersEvery lo hi).addIn pinnedSpace 1 hi) else Z).withG X.synced s.unverified s.behind := by
    rw [← hZ]
    split
    · rename_i hle
      show (X.holeEvery lo hi).addHoleWrite pinnedIndexSpace 1 hi = _
      rw [addHoleWrite_pinned _ (by omega), holeEvery_split, hXG, withG_addIn, withG_addOthersEvery, withG_addIn]
      rfl
    · exact hXG
  generalize hFZ : (if lo ≤ hi then ((Z.addOthersEvery lo hi).addIn pinnedSpace 1 hi) else Z) = FZ at hW hK
  have hMS : ∀ σ, (prevModelS2 m s rest T).synced = σ → True := fun _ _ => trivial
  have hMsy : M.synced = some (max s.anchor T) := by
    rw [← hMM]; split
    · rw [(shell_addIn _ _ _ _).synced, (shell_addOthersEvery _ _ _).synced]; exact (prevModelS2_facts m s hr hT).1
    · exact (prevModelS2_facts m s hr hT).1
  have htarget : ({ M.raised with unverified := s.unverified, behind := s.behind } : HStore) =
      (M.withG M.synced s.unverified s.behind).raised := by
    rw [withG_raised_same]; rfl
  rw [htarget]
  simp only [L1Call.applyAll, List.foldl_append] at hW ⊢
  rw [hW]
  have hAX : s.anchor ≤ X.anchor := by
    have h1 := (prevX1_anchor m hs T).1
    rw [hX0] at h1
    have h2 : Y.anchor = X0.raised.anchor := by simp [HStore.anchor, y1]
    have h3 := anchor_le_raised Y
    rw [hXY]; omega
  by_cases hc : X.synced.all (· < T) = true
  · simp only [hc, if_true, List.foldl_cons, List.foldl_nil, L1Call.apply, HStore.writeAnchor]
    have hXT : X.anchor < T := by
      cases hx : X.synced with
      | none => simp [HStore.anchor, hx]; omega
      | some x => rw [hx] at hc; simp at hc; simp [HStore.anchor, hx]; omega
    have hmax : max s.anchor T = T := by omega
    rw [hMsy, hmax]
    exact (hK (some T)).raised
  · have hc' : X.synced.all (· < T) = false := by simpa using hc
    simp only [hc', Bool.false_eq_true, if_false, List.foldl_nil]
    obtain ⟨y, hy⟩ : ∃ y, X.synced = some y := by
      cases hx : X.synced with
      | none => rw [hx] at hc'; simp at hc'
      | some y => exact ⟨y, rfl⟩
    have hTy : T ≤ y := by rw [hy] at hc'; simpa using hc'
    obtain ⟨A, hA⟩ : ∃ A, s.synced = some A := by
      cases h : s.synced with
      | none =>
        exfalso
        have h0 : X0.raised.synced = none := by rw [raised_synced_of_none _ (Or.inl (x1.trans h)), x1, h]
        have h1 : Y.raised.synced = none := by rw [raised_synced_of_none _ (Or.inl (y1.trans h0)), y1, h0]
        rw [hXY, h1] at hy; cases hy
      | some A => exact ⟨A, rfl⟩
    have hAn : s.anchor = A := by simp [HStore.anchor, hA]
    obtain ⟨a1, ha1⟩ : ∃ a1, X0.raised.synced = some a1 := by
      cases h : X0.raised.synced with
      | none => have := raised_synced_none h; rw [x1, hA] at this; cases this
      | some a1 => exact ⟨a1, rfl⟩
    have hYr : Y.raised.synced = some y := by rw [← hXY]; exact hy
    have hAa1 : A ≤ a1 := by
      obtain ⟨a0, ha0, hle, -⟩ := raised_between ha1
      rw [x1, hA] at ha0
      rw [← Option.some.inj ha0] at hle; exact hle
    have ha1y : a1 ≤ y := by
      obtain ⟨a0, ha0, hle, -⟩ := raised_between hYr
      rw [y1, ha1] at ha0
      rw [← Option.some.inj ha0] at hle; exact hle
    have hTX0 : T ∈ X0.stored := (x5 T).2 (Or.inr rfl)
    obtain ⟨n, hn⟩ : ∃ n, listMax X0.stored = some n := by
      cases h : listMax X0.stored with
      | none => rw [listMax_none h] at hTX0; cases hTX0
      | some n => exact ⟨n, rfl⟩
    have hTn := listMax_ge hn T hTX0
    have hYmax : listMax Y.stored = listMax X0.stored := by
      rw [hn]
      refine listMax_of_bounded hn (fun i hi => (y5 i).2 (Or.inl (by rw [raised_stored]; exact hi))) fun i hi => ?_
      rcases (y5 i).1 hi with h | h
      · rw [raised_stored] at h; exact Or.inl h
      · have := hr i h; exact Or.inr (by omega)
    have hC : ({ Y with synced := some A } : HStore).raised.synced = some y := by
      by_cases he : a1 = A
      · rw [← hYr]
        exact raised_synced_congr_max rfl (by rw [y1, ha1, he]) (fun _ => Iff.rfl)
      · have hlt : A < a1 := by omega
        have hTA : T ≤ A + 1 := upper_anchor_moved m hs hA (by rw [← hX0] at ha1; exact ha1) hlt
        have hYX0 : ∀ i, Y.hole i ↔ X0.hole i := by
          intro i
          rw [← holeIn_main, ← holeIn_main, y8]
          have hra : X0.raised.anchor = a1 := by simp [HStore.anchor, ha1]
          constructor
          · rintro (h | ⟨id, hid, -, -, h1, h2⟩)
            · rw [holeIn_main] at h ⊢; simpa [HStore.hole] using h
            · have := hr id hid; omega
          · intro h; left; rw [holeIn_main] at h ⊢; simpa [HStore.hole] using h
        have hA1 : ({ Y with synced := some A } : HStore).raised.synced = some a1 := by
          rw [← ha1]
          exact raised_synced_congr_max hYmax (by rw [x1, hA]) hYX0
        have hP := raise_path ({ Y with synced := some A } : HStore) rfl hA1 hAa1 (Nat.le_refl a1)
        have hY1 : Y.raised.synced = some a1 := by
          rw [← hP]; exact raised_synced_congr_max rfl (by rw [y1, ha1]) (fun _ => Iff.rfl)
        rw [hYr] at hY1
        rw [hA1, hY1]
    have hP := raise_path ({ Y with synced := some A } : HStore) rfl hC (Nat.le_max_left A T)
      (show max A T ≤ y by omega)
    have hFs : FZ.stored = Y.stored := by
      rw [← hFZ, ← hZ]
      by_cases hl : lo ≤ hi
      · simp only [hl, ↓reduceIte]
        rw [(shell_addIn _ _ _ _).stored, (shell_addOthersEvery _ _ _).stored, (shell_addIn _ _ _ _).stored]
      · simp only [hl, ↓reduceIte]
    have hFh : ∀ i, max A T < i → (FZ.hole i ↔ Y.hole i) := by
      intro i hi'
      rw [← hFZ, ← hZ]
      by_cases hl : lo ≤ hi
      · simp only [hl, ↓reduceIte]
        rw [← holeIn_main, ← holeIn_main, holeIn_addIn, holeIn_addOthersEvery_iff, holeIn_addIn]
        constructor
        · rintro (((h | ⟨-, -, h⟩) | ⟨-, h, -⟩) | ⟨-, -, h⟩)
          · exact h
          all_goals omega
        · intro h; exact Or.inl (Or.inl (Or.inl h))
      · simp only [hl, ↓reduceIte]
    have hR : (FZ.withG (some (max A T)) s.unverified s.behind).raised = FZ.withG (some y) s.unverified s.behind := by
      rw [raised_shell]
      have : (FZ.withG (some (max A T)) s.unverified s.behind).raised.synced = some y := by
        rw [← hP]
        exact raised_synced_above rfl rfl (show listMax FZ.stored = listMax Y.stored by rw [hFs]) hFh
      rw [this]; rfl
    rw [hy, hMsy, hAn, ← hR]
    exact (hK (some (max A T))).raised

/-! ### A forum's topic list reset -/

theorem shell_seedIn (s : HStore) (sp : Space) : Shell (s.seedIn sp) s := by
  unfold HStore.seedIn; split
  · exact Shell.refl s
  · exact shell_withHolesIn _ _ _

/-- A fold of steps each holing `[lo, hi]` in one space and seeding it. -/
theorem foldl_holeLike {α : Type} (g : HStore → α → HStore) (f : α → Space) (lo hi : Nat) :
    ∀ (l : List α) (u : HStore), (∀ u, ∀ x ∈ l, Shell (g u x) u ∧
      (∀ sp, (g u x).seeded sp = true ↔ u.seeded sp = true ∨ sp = f x) ∧
      (∀ sp i, (g u x).holeIn sp i ↔ u.holeIn sp i ∨ (sp = f x ∧ lo ≤ i ∧ i ≤ hi))) →
    Shell (l.foldl g u) u ∧ (∀ sp, (l.foldl g u).seeded sp = true ↔ u.seeded sp = true ∨ sp ∈ l.map f) ∧
      (∀ sp i, (l.foldl g u).holeIn sp i ↔ u.holeIn sp i ∨ (sp ∈ l.map f ∧ lo ≤ i ∧ i ≤ hi))
  | [], u, _ => ⟨Shell.refl u, fun _ => by simp, fun _ _ => by simp⟩
  | x :: rest, u, hg => by
    obtain ⟨g1, g2, g3⟩ := hg u x (List.mem_cons_self ..)
    obtain ⟨h1, h2, h3⟩ := foldl_holeLike g f lo hi rest (g u x) fun u y hy => hg u y (List.mem_cons_of_mem _ hy)
    simp only [List.foldl_cons, List.map_cons, List.mem_cons]
    refine ⟨h1.trans g1, fun sp => ?_, fun sp i => ?_⟩
    · rw [h2, g2]; exact or_assoc
    · rw [h3, g3]
      constructor
      · rintro ((h | ⟨he, h⟩) | ⟨hm, h⟩)
        · exact Or.inl h
        · exact Or.inr ⟨Or.inl he, h⟩
        · exact Or.inr ⟨Or.inr hm, h⟩
      · rintro (h | ⟨he | hm, h⟩)
        · exact Or.inl (Or.inl h)
        · exact Or.inl (Or.inr ⟨he, h⟩)
        · exact Or.inr ⟨hm, h⟩

theorem seedAdd_like (u : HStore) {x : Space} (hx : x ≠ Space.main) (lo hi : Nat) :
    Shell ((u.seedIn x).addIn x lo hi) u ∧
      (∀ sp, ((u.seedIn x).addIn x lo hi).seeded sp = true ↔ u.seeded sp = true ∨ sp = x) ∧
      (∀ sp i, ((u.seedIn x).addIn x lo hi).holeIn sp i ↔ u.holeIn sp i ∨ (sp = x ∧ lo ≤ i ∧ i ≤ hi)) := by
  refine ⟨(shell_addIn _ _ _ _).trans (shell_seedIn _ _), fun sp => ?_, fun sp i => ?_⟩
  · rw [seeded_addIn_iff]
    have h1 : (u.seedIn x).seeded sp = true → u.seeded sp = true ∨ sp = x := by
      unfold HStore.seedIn; split
      · exact Or.inl
      · intro h; rcases (seeded_withHolesIn_iff _ _ _ _).1 h with h | ⟨h, -⟩
        · exact Or.inl h
        · exact Or.inr h
    have h2 : u.seeded sp = true → (u.seedIn x).seeded sp = true := by
      unfold HStore.seedIn; split
      · exact id
      · intro h; exact (seeded_withHolesIn_iff _ _ _ _).2 (Or.inl h)
    constructor
    · rintro (h | ⟨h, -⟩)
      · exact h1 h
      · exact Or.inr h
    · rintro (h | h)
      · exact Or.inl (h2 h)
      · exact Or.inr ⟨h, hx⟩
  · rw [holeIn_addIn, holeIn_seedIn]
    constructor
    · rintro (h | ⟨he, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨he.symm, h⟩
    · rintro (h | ⟨he, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨he.symm, h⟩

theorem addHole_thread_tag (m : Nat → List Space) (u : HStore) {th tag lo hi : Nat} (hth : th ≠ 0) (htag : tag ≠ 0)
    (hlo : lo ≤ hi) : L1Call.apply m u (.addHole ⟨th, tag, 0⟩ lo hi) = u.addIn ((some th, tag) : Space) lo hi := by
  show u.addHoleWrite _ lo hi = _
  unfold HStore.addHoleWrite
  rw [if_neg (by omega), if_neg (by intro h; cases h; exact hth rfl), if_neg (by simp [htag])]
  simp [SyncCore.Index.Space.toSpace, SyncCore.Index.threadOf, hth]

/-- One topic of a forum's topic list reset (`topicReset`: the topic's own space `.everywhere`, then each of its tag
spaces by name) says of the chat's history what the model's step of `topicListReset` says. -/
theorem topicReset_step (m : Nat → List Space) (t : HStore) {th lower : Nat} (hth : th ≠ 0)
    (hlo : max 1 lower ≤ topId) :
    (L1Call.applyAll m t (topicReset hTags th lower)).Same
      ((HStore.threadTagSpaces th).foldl (fun u sp => (u.seedIn sp).addIn sp (max 1 lower) topId)
        (t.addIn ((some th, 0) : Space) (max 1 lower) topId)) := by
  generalize hl : max 1 lower = lo at hlo
  have hfirst : L1Call.apply m t (.addHole ⟨th, 0, 0⟩ lo topId) = t.addFanAllIn (HStore.threadSpaces th) lo topId := by
    show t.addHoleWrite _ lo topId = _
    unfold HStore.addHoleWrite
    rw [if_neg (by omega), if_neg (by intro h; cases h; exact hth rfl), if_pos ⟨rfl, rfl⟩]
  have htags : ∀ tag ∈ hTags, tag ≠ 0 := by decide
  unfold topicReset
  simp only [hl, L1Call.applyAll, List.foldl_cons, List.foldl_map, hfirst]
  generalize hF : t.addFanAllIn (HStore.threadSpaces th) lo topId = F
  have hFs := shell_addFanAllIn t (HStore.threadSpaces th) lo topId
  rw [hF] at hFs
  obtain ⟨a1, a2, a3⟩ := foldl_holeLike (fun u tag => L1Call.apply m u (.addHole ⟨th, tag, 0⟩ lo topId))
    (fun tag => ((some th, tag) : Space)) lo topId hTags F fun u tag htag => by
      rw [addHole_thread_tag m u hth (htags tag htag) hlo]
      refine ⟨shell_addIn _ _ _ _, fun sp => ?_, fun sp i => ?_⟩
      · rw [seeded_addIn_iff]
        have hne : ((some th, tag) : Space) ≠ Space.main := by simp [Space.main]
        constructor
        · rintro (h | ⟨h, -⟩)
          · exact Or.inl h
          · exact Or.inr h
        · rintro (h | h)
          · exact Or.inl h
          · exact Or.inr ⟨h, hne⟩
      · rw [holeIn_addIn]
        constructor
        · rintro (h | ⟨he, h⟩)
          · exact Or.inl h
          · exact Or.inr ⟨he.symm, h⟩
        · rintro (h | ⟨he, h⟩)
          · exact Or.inl h
          · exact Or.inr ⟨he.symm, h⟩
  have hown : ((some th, 0) : Space) ≠ Space.main := by simp [Space.main]
  have hreach : t.reaches ((some th, 0) : Space) = true := by simp [HStore.reaches, Space.threadTag]
  have htm : Space.main ∉ HStore.threadTagSpaces th := by simp [HStore.threadTagSpaces, Space.main]
  obtain ⟨b1, b2, b3⟩ := foldl_holeLike (fun u sp => (u.seedIn sp).addIn sp lo topId) id lo topId
    (HStore.threadTagSpaces th) (t.addIn ((some th, 0) : Space) lo topId) fun u sp hsp =>
      seedAdd_like u (fun h => htm (h ▸ hsp)) lo topId
  have hmap : hTags.map (fun tag => ((some th, tag) : Space)) = HStore.threadTagSpaces th := rfl
  rw [hmap] at a2 a3
  rw [List.map_id] at b2 b3
  have htagReach : ∀ sp ∈ HStore.threadTagSpaces th, sp ≠ Space.main := fun sp hsp h => htm (h ▸ hsp)
  refine HStore.Same.ofShell (a1.trans hFs) (b1.trans (shell_addIn _ _ _ _)) (HStore.Same.refl t) (fun sp => ?_)
    (fun sp i => ?_)
  · apply Bool.eq_iff_iff.2
    rw [a2, b2, ← hF, seeded_addFanAllIn_iff, seeded_addIn_iff]
    simp only [HStore.threadSpaces, List.mem_cons]
    constructor
    · rintro ((h | ⟨he | hm, -, -⟩) | hm)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨he, hown⟩)
      · exact Or.inr hm
      · exact Or.inr hm
    · rintro ((h | ⟨he, -⟩) | hm)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨Or.inl he, he ▸ hown, he ▸ hreach⟩)
      · exact Or.inr hm
  · rw [a3, b3, ← hF, holeIn_addFanAllIn, holeIn_addIn]
    simp only [HStore.threadSpaces, List.mem_cons]
    constructor
    · rintro ((h | ⟨he | hm, -, h⟩) | ⟨hm, h⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨he.symm, h⟩)
      · exact Or.inr ⟨hm, h⟩
      · exact Or.inr ⟨hm, h⟩
    · rintro ((h | ⟨he, h⟩) | ⟨hm, h⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨Or.inl he.symm, he ▸ hreach, h⟩)
      · exact Or.inr ⟨hm, h⟩

end Model
