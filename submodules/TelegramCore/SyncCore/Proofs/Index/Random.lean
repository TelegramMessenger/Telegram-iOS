import Model.IndexModel
import Proofs.History.Safety

/-!
The out-of-order store's decision refines the model (phase C4a, Task 4): the primitives `decideRandom` emits for the view
of a store, applied to that store, give exactly the model's own run of the batch (`HStore.storeRandom`): the derived
anchor raised before the rows, each message's `storeOutAll`, raised after.
-/

namespace Model

open SyncCore.Index
open SyncCore.History (listMax)

/-- No message's thread is 0. Thread ids are message ids, 1 and up (a forum's General topic is 1, a channel's posts lie
in thread 1, Postbox's `threadId` is a message id), and the index names no thread 0 (0 is none, as test 5's
`holeSpace`), so every store the abstraction produces from Postbox satisfies it. -/
def NoThreadZero (e : Nat → MsgSpaces) : Prop := ∀ i, (e i).thread ≠ some 0

/-! ### The raise -/

/-- The raise of a store as the decision computes it from its view. -/
theorem raise_view (s : HStore) :
    s.raised = ((raise s.synced (listMax s.stored) (s.synced.bind (lowestHoledAbove s.holes))).toList.map
      Prim.setAnchor).foldl Prim.apply s := by
  unfold HStore.raised raise
  cases hs : s.synced with
  | none => simp
  | some a =>
    cases hn : listMax s.stored with
    | none => simp
    | some n =>
      simp only [Option.bind_some]
      split
      · simp [Prim.apply]
      · simp

theorem raised_synced_view (s : HStore) :
    s.raised.synced = (raise s.synced (listMax s.stored) (s.synced.bind (lowestHoledAbove s.holes))).or s.synced := by
  unfold HStore.raised raise
  cases hs : s.synced with
  | none => simp [hs]
  | some a =>
    cases hn : listMax s.stored with
    | none => simp [hs]
    | some n =>
      simp only [Option.bind_some]
      split
      · rfl
      · simp [hs]

/-- Every well-formed hole reaching above `a` lies at or above the lowest holed id above it. -/
theorem lowest_lower {holes : List (Nat × Nat)} {a l : Nat} (hl : lowestHoledAbove holes a = some l) :
    ∀ h ∈ holes, h.1 ≤ h.2 → a < h.2 → l ≤ max h.1 (a + 1) := by
  intro h hm h1 h2
  obtain ⟨l', hl', hle⟩ := (lowest_fold holes a none).2 h hm h1 h2
  unfold lowestHoledAbove at hl
  rw [hl] at hl'
  cases hl'
  exact hle

/-- With no holed id above `a`, every well-formed hole ends at or below it. -/
theorem lowest_none {holes : List (Nat × Nat)} {a : Nat} (hl : lowestHoledAbove holes a = none) :
    ∀ h ∈ holes, h.1 ≤ h.2 → h.2 ≤ a := by
  intro h hm h1
  refine Nat.le_of_not_lt fun h2 => ?_
  obtain ⟨l', hl', _⟩ := (lowest_fold holes a none).2 h hm h1 h2
  unfold lowestHoledAbove at hl
  rw [hl] at hl'
  cases hl'

/-- Two folds whose steps agree on every element agree. -/
theorem foldl_congr_mem {α β : Type} (f g : β → α → β) :
    ∀ (l : List α), (∀ x ∈ l, ∀ acc, f acc x = g acc x) → ∀ acc, l.foldl f acc = l.foldl g acc
  | [], _, _ => rfl
  | x :: rest, h, acc => by
    simp only [List.foldl_cons]
    rw [h x List.mem_cons_self acc]
    exact foldl_congr_mem f g rest (fun y hy => h y (List.mem_cons_of_mem _ hy)) _

/-- The lowest holed id above an anchor is the lowest above any anchor between it and that id: a raise below it passes
no hole. -/
theorem lowest_between {holes : List (Nat × Nat)} {a b : Nat} (hab : a ≤ b)
    (hb : ∀ l, lowestHoledAbove holes a = some l → b < l) :
    lowestHoledAbove holes b = lowestHoledAbove holes a := by
  cases hl : lowestHoledAbove holes a with
  | none =>
    have hn := lowest_none hl
    unfold lowestHoledAbove
    have : ∀ x ∈ holes, ∀ acc : Option Nat,
        (if x.1 ≤ x.2 && b < x.2 then some ((acc.map (min (max x.1 (b + 1)))).getD (max x.1 (b + 1))) else acc) = acc := by
      intro x hx acc
      by_cases hw : x.1 ≤ x.2
      · have := hn x hx hw
        have : ¬ b < x.2 := by omega
        simp [this]
      · simp [hw]
    rw [foldl_congr_mem _ (fun acc _ => acc) holes this none]
    have hid : ∀ (l : List (Nat × Nat)) (acc : Option Nat), l.foldl (fun acc _ => acc) acc = acc := by
      intro l
      induction l with
      | nil => intro acc; rfl
      | cons x rest ih => intro acc; exact ih acc
    exact hid holes none
  | some l =>
    have hbl := hb l hl
    have hlow := lowest_lower hl
    rw [← hl]
    unfold lowestHoledAbove
    refine foldl_congr_mem _ _ holes (fun x hx acc => ?_) none
    by_cases hw : x.1 ≤ x.2
    · by_cases hax : a < x.2
      · have hle := hlow x hx hw hax
        have hbx : b < x.2 := by omega
        have hmax : max x.1 (b + 1) = max x.1 (a + 1) := by omega
        simp [hw, hax, hbx, hmax]
      · have hbx : ¬ b < x.2 := by omega
        simp [hbx, hax]
    · simp [hw]

/-- The raise rises from the store's anchor to below the lowest hole above it, or stays. -/
theorem raised_between {s : HStore} {a' : Nat} (h : s.raised.synced = some a') :
    ∃ a0, s.synced = some a0 ∧ a0 ≤ a' ∧ ∀ l, lowestHoledAbove s.holes a0 = some l → a' < l := by
  rw [raised_synced_view] at h
  cases hs : s.synced with
  | none => simp [hs, raise] at h
  | some a0 =>
    rw [hs] at h
    simp only [Option.bind_some] at h
    refine ⟨a0, rfl, ?_⟩
    unfold raise at h
    cases hn : listMax s.stored with
    | none =>
      rw [hn] at h; simp at h; subst h
      exact ⟨Nat.le_refl _, fun l hl => lowest_ge hl⟩
    | some n =>
      rw [hn] at h
      dsimp only at h
      split at h
      · rename_i hlt
        simp at h
        subst h
        refine ⟨Nat.le_of_lt hlt, fun l hl => ?_⟩
        have := lowest_ge hl
        rw [hl]; simp; omega
      · simp at h; subst h
        exact ⟨Nat.le_refl _, fun l hl => lowest_ge hl⟩

/-- The raise of an anchor under a hole at or below the anchor's next id does not rise. -/
theorem raise_covered {a : Nat} {newest : Option Nat} {holes : List (Nat × Nat)}
    (hc : ∃ h ∈ holes, h.1 ≤ a + 1 ∧ a + 1 ≤ h.2) : raise (some a) newest (lowestHoledAbove holes a) = none := by
  obtain ⟨l, hl, hle⟩ := lowest_le (Nat.lt_succ_self a) hc
  unfold raise
  cases newest with
  | none => rfl
  | some n =>
    rw [hl]; simp; omega

/-! ### The batch -/

theorem item_id (s : HStore) (e : Nat → MsgSpaces) (id : Nat) : (s.item e id).id = id := rfl
theorem item_stored (s : HStore) (e : Nat → MsgSpaces) (id : Nat) : (s.item e id).stored = s.stored.contains id := rfl

theorem listMax_append : ∀ (l1 l2 : List Nat), listMax (l1 ++ l2) = optMax (listMax l1) (listMax l2)
  | [], l2 => by rw [List.nil_append]; cases listMax l2 <;> rfl
  | x :: rest, l2 => by
    simp only [List.cons_append, listMax]
    rw [listMax_append rest l2]
    cases h1 : listMax rest <;> cases h2 : listMax l2 <;> simp [optMax, Option.elim] <;> omega

theorem flatMap_congr_mem {α β : Type} {l : List α} {f g : α → List β} (h : ∀ a ∈ l, f a = g a) :
    l.flatMap f = l.flatMap g := by
  induction l with
  | nil => rfl
  | cons x xs ih =>
    simp only [List.flatMap_cons]
    rw [h x List.mem_cons_self, ih fun a ha => h a (List.mem_cons_of_mem _ ha)]

/-- A message's threads (its thread, its custom tags' pseudo-threads) are none of them 0. -/
theorem threads_ne_zero {e : Nat → MsgSpaces} (he : NoThreadZero e) (id : Nat) : ∀ th ∈ (e id).threads, th ≠ 0 := by
  intro th hth
  have hb : 0 < customBase := Nat.two_pow_pos 64
  unfold MsgSpaces.threads at hth
  simp only [List.mem_append, List.mem_flatMap, List.mem_cons, List.mem_map, Option.mem_toList] at hth
  rcases hth with h | ⟨c, _, h | ⟨x, _, h⟩⟩
  · intro h0; exact he id (by rw [h, h0])
  · subst h; unfold customThread; have := Nat.mul_pos hb (show 0 < c + 1 by omega); simp only [Option.getD_none]; omega
  · subst h; unfold customThread; have := Nat.mul_pos hb (show 0 < c + 1 by omega); omega

/-- An item's threads, as (thread, custom), are the model's threads of its message. -/
theorem threadRefs_threadOf (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (id : Nat) :
    (s.item e id).threadRefs.map (fun r => SyncCore.Index.threadOf r.1 r.2) = (e id).threads := by
  unfold Item.threadRefs HStore.item MsgSpaces.threads
  dsimp only
  cases hth : (e id).thread with
  | none => simp [SyncCore.Index.threadOf, customThread, List.map_flatMap]
  | some th =>
    have h0 : th ≠ 0 := fun h0 => he id (by rw [hth, h0])
    simp [SyncCore.Index.threadOf, customThread, h0, List.map_flatMap]

/-- An item's other spaces are the model's spaces of its message beside the main history. -/
theorem otherSpaces_toSpace (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (id : Nat) :
    (s.item e id).otherSpaces.map SyncCore.Index.Space.toSpace = (e id).spaces.filter (· != Space.main) := by
  have hT : ∀ t ∈ (e id).tags.filter hTags.contains, t ≠ 0 := fun t ht =>
    hTags_ne_zero t (by simpa using (List.mem_filter.mp ht).2)
  have hrest : ∀ x ∈ ((e id).threads.flatMap fun th => ((some th, 0) : Space) ::
      ((e id).tags.filter hTags.contains).map fun t => ((some th, t) : Space)) ++
      ((e id).tags.filter hTags.contains).map (fun t => ((none, t) : Space)), x ≠ Space.main := by
    intro x hx
    simp only [List.mem_append, List.mem_flatMap, List.mem_cons, List.mem_map] at hx
    rcases hx with ⟨th, _, rfl | ⟨t, _, rfl⟩⟩ | ⟨t, ht, rfl⟩
    · simp [Space.main]
    · simp [Space.main]
    · intro he'
      simp only [Space.main, Prod.mk.injEq, true_and] at he'
      exact hT t ht he'
  have hnz : ∀ r ∈ (s.item e id).threadRefs, SyncCore.Index.threadOf r.1 r.2 ≠ 0 := fun r hr =>
    threads_ne_zero he id _ (by rw [← threadRefs_threadOf s he id]; exact List.mem_map_of_mem hr)
  have hsp : ∀ r ∈ (s.item e id).threadRefs, ∀ t, (⟨r.1, t, r.2⟩ : SyncCore.Index.Space).toSpace =
      ((some (SyncCore.Index.threadOf r.1 r.2), t) : Space) := fun r hr t => by
    simp [SyncCore.Index.Space.toSpace, hnz r hr]
  unfold MsgSpaces.spaces
  rw [List.filter_cons_of_neg (by simp), List.filter_eq_self.mpr (fun x hx => by simpa using hrest x hx),
    ← threadRefs_threadOf s he id]
  unfold Item.otherSpaces
  rw [List.map_append, List.map_flatMap, List.flatMap_map]
  congr 1
  · refine flatMap_congr_mem fun r hr => ?_
    rw [List.map_cons, List.map_map, hsp r hr 0]
    congr 1
    refine List.map_congr_left fun t _ => ?_
    exact hsp r hr t
  · rw [List.map_map]
    refine List.map_congr_left fun t _ => ?_
    simp [SyncCore.Index.Space.toSpace, SyncCore.Index.threadOf]

/-- An item's R2, from the store's own anchor, is the model's R2 of its message. -/
theorem r2_apply (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (id : Nat) (t : HStore) :
    ((s.item e id).r2 t.anchor).foldl Prim.apply t = t.storeOutAllFresh (fun i => (e i).spaces) id := by
  have h1 : Prim.apply (Prim.apply t (.add ⟨0, 0, 0⟩ (t.anchor + 1) (id - 1))) (.noteStored id) = t.storeOutFresh id := by
    have hm : (⟨0, 0, 0⟩ : SyncCore.Index.Space).toSpace = Space.main := rfl
    simp only [Prim.apply, hm, HStore.addFanIn, reaches_main, ite_true, HStore.addIn, HStore.withHolesIn,
      HStore.holesIn, HStore.storeOutFresh]
  unfold Item.r2 HStore.storeOutAllFresh
  simp only [List.foldl_cons, item_id]
  rw [h1, ← otherSpaces_toSpace s he id]
  unfold HStore.addFanAllIn
  rw [List.foldl_map, List.foldl_map]
  rfl

theorem stored_contains_snoc (t : HStore) (seen : List Nat) (s : HStore) (id x : Nat)
    (hc : t.stored.contains x = (s.stored.contains x || seen.contains x)) :
    (t.stored ++ [id]).contains x = (s.stored.contains x || (id :: seen).contains x) := by
  rw [List.contains_append, hc]
  simp only [List.contains_cons, List.contains_nil, Bool.or_false]
  generalize s.stored.contains x = A
  generalize seen.contains x = B
  generalize (x == id) = C
  cases A <;> cases B <;> cases C <;> rfl

/-- The batch's new messages, R2 and row each from the anchor `base`, are the model's `storeOutAll` of each id: a message
the store held before the batch, or earlier in it, holes nothing. -/
theorem mid_apply (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (base : Nat) :
    ∀ (ids seen : List Nat) (t : HStore), t.anchor = base →
      (∀ x, t.stored.contains x = (s.stored.contains x || seen.contains x)) →
      ((newItems seen (ids.map (s.item e))).flatMap (fun i => i.r2 base)).foldl Prim.apply t =
        ids.foldl (fun t i => t.storeOutAll (fun i => (e i).spaces) i) t
  | [], _, _, _, _ => by simp [newItems]
  | id :: rest, seen, t, ha, hc => by
    simp only [List.map_cons, newItems, List.foldl_cons, item_id]
    by_cases hk : ((s.item e id).stored || seen.contains id) = true
    · simp only [hk, Bool.false_eq_true, ↓reduceIte]
      have ht : t.stored.contains id = true := by rw [hc id]; exact hk
      rw [storeOutAll_of_stored _ ht]
      exact mid_apply s he base rest seen t ha hc
    · simp only [hk, Bool.false_eq_true, ↓reduceIte]
      have ht : t.stored.contains id = false := by rw [hc id]; simpa [item_stored] using hk
      rw [storeOutAll_of_not_stored _ ht, List.flatMap_cons, List.foldl_append, ← ha, r2_apply s he id t, ha]
      refine mid_apply s he base rest (id :: seen) _ ?_ ?_
      · rw [MainEq.anchor (storeOutAllFresh_mainEq _ _ _)]; exact ha
      · intro x
        rw [(storeOutAllFresh_mainEq _ _ _).stored]
        exact stored_contains_snoc t seen s id x (hc x)

theorem fold_synced (m : Nat → List Space) :
    ∀ (ids : List Nat) (t : HStore), (ids.foldl (fun t i => t.storeOutAll m i) t).synced = t.synced
  | [], _ => rfl
  | id :: rest, t => by
    simp only [List.foldl_cons]
    rw [fold_synced m rest]
    unfold HStore.storeOutAll; split
    · rfl
    · exact (storeOutAllFresh_mainEq _ _ _).synced

theorem fold_stored (s : HStore) (e : Nat → MsgSpaces) :
    ∀ (ids seen : List Nat) (t : HStore), (∀ x, t.stored.contains x = (s.stored.contains x || seen.contains x)) →
      (ids.foldl (fun t i => t.storeOutAll (fun i => (e i).spaces) i) t).stored =
        t.stored ++ (newItems seen (ids.map (s.item e))).map (·.id)
  | [], _, _, _ => by simp [newItems]
  | id :: rest, seen, t, hc => by
    simp only [List.map_cons, newItems, List.foldl_cons, item_id]
    by_cases hk : ((s.item e id).stored || seen.contains id) = true
    · simp only [hk, Bool.false_eq_true, ↓reduceIte]
      have ht : t.stored.contains id = true := by rw [hc id]; exact hk
      rw [storeOutAll_of_stored _ ht]
      exact fold_stored s e rest seen t hc
    · simp only [hk, Bool.false_eq_true, ↓reduceIte]
      have ht : t.stored.contains id = false := by rw [hc id]; simpa [item_stored] using hk
      rw [storeOutAll_of_not_stored _ ht]
      have hst : (t.storeOutAllFresh (fun i => (e i).spaces) id).stored = t.stored ++ [id] := by
        rw [(storeOutAllFresh_mainEq _ _ _).stored]; rfl
      rw [fold_stored s e rest (id :: seen) _ (fun x => by rw [hst]; exact stored_contains_snoc t seen s id x (hc x)),
        hst, List.map_cons, List.append_assoc]
      rfl

theorem uncovered_empty (holes : List (Nat × Nat)) {lo hi : Nat} (h : hi < lo) : uncovered holes lo hi = [] := by
  unfold uncovered
  rw [if_neg (by omega)]
  induction holes with
  | nil => rfl
  | cons x rest ih => simp only [List.foldl_cons]; simpa [subtractRange] using ih

theorem holes_storeOutAllFresh (t : HStore) (m : Nat → List Space) (id : Nat) :
    (t.storeOutAllFresh m id).holes = t.holes ++ uncovered t.holes (t.anchor + 1) (id - 1) := by
  rw [(storeOutAllFresh_mainEq _ _ _).holes]; rfl

/-- With R2 below no new message reaching above the anchor, the batch leaves the main history's holes as they were. -/
theorem fold_holes_same (s : HStore) (e : Nat → MsgSpaces) (base : Nat) :
    ∀ (ids seen : List Nat) (t : HStore), t.anchor = base →
      (∀ x, t.stored.contains x = (s.stored.contains x || seen.contains x)) →
      holesAbove base (newItems seen (ids.map (s.item e))) = false →
      (ids.foldl (fun t i => t.storeOutAll (fun i => (e i).spaces) i) t).holes = t.holes
  | [], _, _, _, _, _ => rfl
  | id :: rest, seen, t, ha, hc, hno => by
    simp only [List.map_cons, newItems, List.foldl_cons, item_id] at hno ⊢
    by_cases hk : ((s.item e id).stored || seen.contains id) = true
    · simp only [hk, Bool.false_eq_true, ↓reduceIte] at hno
      have ht : t.stored.contains id = true := by rw [hc id]; exact hk
      rw [storeOutAll_of_stored _ ht]
      exact fold_holes_same s e base rest seen t ha hc hno
    · simp only [hk, Bool.false_eq_true, ↓reduceIte] at hno
      have ht : t.stored.contains id = false := by rw [hc id]; simpa [item_stored] using hk
      simp only [holesAbove, List.any_cons, Bool.or_eq_false_iff, decide_eq_false_iff_not] at hno
      rw [storeOutAll_of_not_stored _ ht]
      have hst : (t.storeOutAllFresh (fun i => (e i).spaces) id).stored = t.stored ++ [id] := by
        rw [(storeOutAllFresh_mainEq _ _ _).stored]; rfl
      rw [fold_holes_same s e base rest (id :: seen) _
          (by rw [MainEq.anchor (storeOutAllFresh_mainEq _ _ _)]; exact ha)
          (fun x => by rw [hst]; exact stored_contains_snoc t seen s id x (hc x)) hno.2,
        holes_storeOutAllFresh, uncovered_empty _ (by simp only [HStore.item] at hno; omega), List.append_nil]

theorem fold_holes_mono (m : Nat → List Space) :
    ∀ (ids : List Nat) (t : HStore), ∀ h ∈ t.holes, h ∈ (ids.foldl (fun t i => t.storeOutAll m i) t).holes
  | [], _, _, hh => hh
  | id :: rest, t, h, hh => by
    simp only [List.foldl_cons]
    refine fold_holes_mono m rest _ h ?_
    unfold HStore.storeOutAll; split
    · exact hh
    · rw [holes_storeOutAllFresh]; exact List.mem_append_left _ hh

/-- With R2 below a new message reaching above the anchor, the anchor's next id lies under a hole after the batch. -/
theorem fold_holes_cover (s : HStore) (e : Nat → MsgSpaces) (base : Nat) :
    ∀ (ids seen : List Nat) (t : HStore), t.anchor = base →
      (∀ x, t.stored.contains x = (s.stored.contains x || seen.contains x)) →
      holesAbove base (newItems seen (ids.map (s.item e))) = true →
      ∃ h ∈ (ids.foldl (fun t i => t.storeOutAll (fun i => (e i).spaces) i) t).holes, h.1 ≤ base + 1 ∧ base + 1 ≤ h.2
  | [], _, _, _, _, hyes => by simp [newItems, holesAbove] at hyes
  | id :: rest, seen, t, ha, hc, hyes => by
    simp only [List.map_cons, newItems, List.foldl_cons, item_id] at hyes ⊢
    by_cases hk : ((s.item e id).stored || seen.contains id) = true
    · simp only [hk, Bool.false_eq_true, ↓reduceIte] at hyes
      have ht : t.stored.contains id = true := by rw [hc id]; exact hk
      rw [storeOutAll_of_stored _ ht]
      exact fold_holes_cover s e base rest seen t ha hc hyes
    · simp only [hk, Bool.false_eq_true, ↓reduceIte] at hyes
      have ht : t.stored.contains id = false := by rw [hc id]; simpa [item_stored] using hk
      rw [storeOutAll_of_not_stored _ ht]
      have hst : (t.storeOutAllFresh (fun i => (e i).spaces) id).stored = t.stored ++ [id] := by
        rw [(storeOutAllFresh_mainEq _ _ _).stored]; rfl
      have ha' : (t.storeOutAllFresh (fun i => (e i).spaces) id).anchor = base := by
        rw [MainEq.anchor (storeOutAllFresh_mainEq _ _ _)]; exact ha
      have hc' := fun x => (by rw [hst]; exact stored_contains_snoc t seen s id x (hc x) :
        (t.storeOutAllFresh (fun i => (e i).spaces) id).stored.contains x = (s.stored.contains x || (id :: seen).contains x))
      simp only [holesAbove, List.any_cons, Bool.or_eq_true, decide_eq_true_eq] at hyes
      rcases hyes with hnow | hlater
      · obtain ⟨x, hx, h1, h2⟩ := (inHole_append_uncovered t.holes (t.anchor + 1) (id - 1) (base + 1)).mpr
          (Or.inr ⟨by omega, by simp only [HStore.item] at hnow; omega⟩)
        refine ⟨x, fold_holes_mono _ rest _ x ?_, h1, h2⟩
        rw [holes_storeOutAllFresh]; exact hx
      · exact fold_holes_cover s e base rest (id :: seen) _ ha' hc' hlater

/-! ### The decision -/

/-- The out-of-order store's decision reads neither the main history's lowest hole above the batch nor the threads, which
only in-order delivery decides by, so Postbox's view of a `.Random` store leaves them out (`ProvedIndexRules.swift`): the
decision on that view is the one on `HStore.storeView`'s. -/
theorem decideRandom_frame (v : StoreView) (b : Option Nat) (ts : List ThreadMark) :
    decideRandom { v with lowestAboveBatch := b, threads := ts } = decideRandom v := rfl

/-- The out-of-order store's decision refines the model: its primitives, applied to the store whose view it read, are the
model's run of the batch. -/
theorem decideRandom_refines (s : HStore) (e : Nat → MsgSpaces) (he : NoThreadZero e) (ids : List Nat) :
    (decideRandom (s.storeView e ids)).foldl Prim.apply s = s.storeRandom (fun i => (e i).spaces) ids := by
  unfold decideRandom HStore.storeRandom HStore.storeView
  dsimp only
  rw [List.foldl_append, List.foldl_append, ← raise_view s, ← raised_synced_view s]
  have hbase : s.raised.anchor = s.raised.synced.getD 0 := rfl
  have hc0 : ∀ x, s.raised.stored.contains x = (s.stored.contains x || ([] : List Nat).contains x) := fun x => by
    rw [raised_stored]; simp
  rw [mid_apply s he (s.raised.synced.getD 0) ids [] s.raised hbase hc0]
  generalize hF : ids.foldl (fun t i => t.storeOutAll (fun i => (e i).spaces) i) s.raised = F
  rw [raise_view F]
  have hFs : F.synced = s.raised.synced := by rw [← hF]; exact fold_synced _ ids _
  congr 1
  congr 1
  cases ha : s.raised.synced with
  | none =>
    rw [hFs, ha]
    split <;> rfl
  | some a' =>
    rw [hFs, ha]
    simp only [Option.getD_some, Option.bind_some]
    split
    · rename_i hyes
      have hb : s.raised.anchor = a' := by simp [HStore.anchor, ha]
      obtain ⟨x, hx, h1, h2⟩ := fold_holes_cover s e a' ids [] s.raised hb hc0 hyes
      rw [hF] at hx
      rw [raise_covered ⟨x, hx, h1, h2⟩]
    · rename_i hno
      have hb : s.raised.anchor = a' := by simp [HStore.anchor, ha]
      have hFh : F.holes = s.holes := by
        rw [← hF, fold_holes_same s e a' ids [] s.raised hb hc0 (by simpa using hno), raised_holes]
      have hFst : F.stored = s.stored ++ (newItems [] (ids.map (s.item e))).map (·.id) := by
        rw [← hF, fold_stored s e ids [] s.raised hc0, raised_stored]
      obtain ⟨a0, hs0, hle, hlt⟩ := raised_between ha
      rw [hFh, hFst, listMax_append, hs0, Option.bind_some, lowest_between hle hlt]

end Model
