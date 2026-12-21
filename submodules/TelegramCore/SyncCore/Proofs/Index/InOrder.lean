import Proofs.Index.Random

/-!
In-order delivery's decision refines the model (phase C4a, Task 5): the primitives `decideInOrder` emits for the view of
a store, applied to that store, give exactly the model's own delivery of the batch, `HStore.deliverAll` between the
derived anchor's raises.
-/

namespace Model

open SyncCore.Index
open SyncCore.History (listMin listMax topId)

/-- Every thread a store writes down is a real thread (thread ids are message ids, 1 and up): the store writes the
spaces of messages (`NoThreadZero`) and of the threads a host names, so every store the abstraction produces from
Postbox satisfies it. -/
def ThreadsNonZero (s : HStore) : Prop := ∀ th ∈ s.writtenThreads, th ≠ 0

/-! ### The lowest hole as the least covered id -/

/-- Two hole lists covering the same ids above `a` have the same lowest holed id above it. -/
theorem lowest_congr {L1 L2 : List (Nat × Nat)} {a : Nat}
    (h : ∀ i, a < i → ((∃ x ∈ L1, x.1 ≤ i ∧ i ≤ x.2) ↔ (∃ x ∈ L2, x.1 ≤ i ∧ i ≤ x.2))) :
    lowestHoledAbove L1 a = lowestHoledAbove L2 a := by
  cases h1 : lowestHoledAbove L1 a with
  | none =>
    cases h2 : lowestHoledAbove L2 a with
    | none => rfl
    | some l2 =>
      have hg := lowest_ge h2
      obtain ⟨x, hx, hx1, hx2⟩ := lowest_attained h2
      obtain ⟨l1, hl1, _⟩ := lowest_le (by omega : a < l2) ((h l2 (by omega)).mpr ⟨x, hx, hx1, hx2⟩)
      rw [h1] at hl1
      cases hl1
  | some l1 =>
    have hg1 := lowest_ge h1
    obtain ⟨x, hx, hx1, hx2⟩ := lowest_attained h1
    obtain ⟨l2, hl2, hle2⟩ := lowest_le (by omega : a < l1) ((h l1 (by omega)).mp ⟨x, hx, hx1, hx2⟩)
    have hg2 := lowest_ge hl2
    obtain ⟨y, hy, hy1, hy2⟩ := lowest_attained hl2
    obtain ⟨l1', hl1', hle1⟩ := lowest_le (by omega : a < l2) ((h l2 (by omega)).mpr ⟨y, hy, hy1, hy2⟩)
    rw [h1] at hl1'
    cases hl1'
    rw [hl2]
    congr 1
    omega

/-- The derived anchor does not rise twice. -/
theorem raised_idem (s : HStore) : s.raised.raised = s.raised := by
  have hv := raise_view s.raised
  rw [raised_stored, raised_holes] at hv
  rw [hv]
  suffices h : raise s.raised.synced (listMax s.stored) (s.raised.synced.bind (lowestHoledAbove s.holes)) = none by
    rw [h]; rfl
  cases ha : s.raised.synced with
  | none => rfl
  | some a' =>
    obtain ⟨a0, hs0, hle, hlt⟩ := raised_between ha
    have hsyn := raised_synced_view s
    rw [ha, hs0] at hsyn
    simp only [Option.bind_some] at hsyn ⊢
    rw [lowest_between hle hlt]
    unfold raise at hsyn ⊢
    cases hn : listMax s.stored with
    | none => rfl
    | some n =>
      rw [hn] at hsyn
      dsimp only at hsyn ⊢
      split at hsyn
      · rename_i hr
        simp at hsyn
        rw [if_neg (by omega)]
      · rename_i hr
        simp at hsyn
        rw [if_neg (by omega)]

/-! ### Writes outside the main history commute with the main history's fields -/

/-- A write that reads and writes only the spaces beside the main history. -/
def SpaceOp (f : HStore → HStore) : Prop :=
  ∀ (t : HStore) (H : List (Nat × Nat)) (S : List Nat) (Y : Option Nat),
    f { t with holes := H, stored := S, synced := Y } = { f t with holes := H, stored := S, synced := Y }

theorem spaceOp_addIn {sp : Space} (hsp : sp ≠ Space.main) (lo hi : Nat) : SpaceOp (·.addIn sp lo hi) := by
  intro t H S Y
  simp [HStore.addIn, HStore.withHolesIn, HStore.holesIn, hsp]

theorem spaceOp_removeIn {sp : Space} (hsp : sp ≠ Space.main) (lo hi : Nat) : SpaceOp (·.removeIn sp lo hi) := by
  intro t H S Y
  simp [HStore.removeIn, HStore.withHolesIn, HStore.holesIn, hsp]

theorem spaceOp_addFanIn {sp : Space} (hsp : sp ≠ Space.main) (lo hi : Nat) : SpaceOp (·.addFanIn sp lo hi) := by
  intro t H S Y
  dsimp only
  have hr : ({ t with holes := H, stored := S, synced := Y } : HStore).reaches sp = t.reaches sp := rfl
  unfold HStore.addFanIn
  rw [hr]
  split
  · have := spaceOp_addIn hsp lo hi t H S Y
    dsimp only at this
    exact this
  · rfl

theorem spaceOp_removeFanIn {sp : Space} (hsp : sp ≠ Space.main) (lo hi : Nat) :
    SpaceOp (·.removeFanIn sp lo hi) := by
  intro t H S Y
  dsimp only
  have hr : ({ t with holes := H, stored := S, synced := Y } : HStore).reaches sp = t.reaches sp := rfl
  unfold HStore.removeFanIn
  rw [hr]
  split
  · have := spaceOp_removeIn hsp lo hi t H S Y
    dsimp only at this
    exact this
  · rfl

theorem spaceOp_foldl {α : Type} (f : HStore → α → HStore) (hf : ∀ x, SpaceOp (f · x)) :
    ∀ (l : List α), SpaceOp (fun t => l.foldl f t)
  | [] => fun _ _ _ _ => rfl
  | x :: rest => by
    intro t H S Y
    dsimp only
    simp only [List.foldl_cons]
    have h1 := hf x t H S Y
    dsimp only at h1
    rw [h1]
    have h2 := spaceOp_foldl f hf rest (f t x) H S Y
    dsimp only at h2
    exact h2

theorem spaceOp_addAllIn {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    SpaceOp (·.addAllIn sps lo hi) := by
  have := spaceOp_foldl (fun t sp => if sp ∈ sps then t.addIn sp lo hi else t) (fun x t H S Y => by
    dsimp only
    split
    · rename_i hm
      have := spaceOp_addIn (h x hm) lo hi t H S Y
      dsimp only at this
      exact this
    · rfl) sps
  intro t H S Y
  have e : ∀ u : HStore, u.addAllIn sps lo hi = sps.foldl (fun t sp => if sp ∈ sps then t.addIn sp lo hi else t) u := by
    intro u
    unfold HStore.addAllIn
    exact foldl_congr_mem _ _ sps (fun x hx acc => by simp [hx]) u
  dsimp only
  rw [e, e]
  have h3 := this t H S Y
  dsimp only at h3
  exact h3

theorem spaceOp_removeAllIn {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    SpaceOp (·.removeAllIn sps lo hi) := by
  have := spaceOp_foldl (fun t sp => if sp ∈ sps then t.removeIn sp lo hi else t) (fun x t H S Y => by
    dsimp only
    split
    · rename_i hm
      have := spaceOp_removeIn (h x hm) lo hi t H S Y
      dsimp only at this
      exact this
    · rfl) sps
  intro t H S Y
  have e : ∀ u : HStore, u.removeAllIn sps lo hi =
      sps.foldl (fun t sp => if sp ∈ sps then t.removeIn sp lo hi else t) u := by
    intro u
    unfold HStore.removeAllIn
    exact foldl_congr_mem _ _ sps (fun x hx acc => by simp [hx]) u
  dsimp only
  rw [e, e]
  have h3 := this t H S Y
  dsimp only at h3
  exact h3

theorem spaceOp_addFanAllIn {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    SpaceOp (·.addFanAllIn sps lo hi) := by
  have := spaceOp_foldl (fun t sp => if sp ∈ sps then t.addFanIn sp lo hi else t) (fun x t H S Y => by
    dsimp only
    split
    · rename_i hm
      have := spaceOp_addFanIn (h x hm) lo hi t H S Y
      dsimp only at this
      exact this
    · rfl) sps
  intro t H S Y
  have e : ∀ u : HStore, u.addFanAllIn sps lo hi =
      sps.foldl (fun t sp => if sp ∈ sps then t.addFanIn sp lo hi else t) u := by
    intro u
    unfold HStore.addFanAllIn
    exact foldl_congr_mem _ _ sps (fun x hx acc => by simp [hx]) u
  dsimp only
  rw [e, e]
  have h3 := this t H S Y
  dsimp only at h3
  exact h3

theorem spaceOp_removeFanAllIn {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    SpaceOp (·.removeFanAllIn sps lo hi) := by
  have := spaceOp_foldl (fun t sp => if sp ∈ sps then t.removeFanIn sp lo hi else t) (fun x t H S Y => by
    dsimp only
    split
    · rename_i hm
      have := spaceOp_removeFanIn (h x hm) lo hi t H S Y
      dsimp only at this
      exact this
    · rfl) sps
  intro t H S Y
  have e : ∀ u : HStore, u.removeFanAllIn sps lo hi =
      sps.foldl (fun t sp => if sp ∈ sps then t.removeFanIn sp lo hi else t) u := by
    intro u
    unfold HStore.removeFanAllIn
    exact foldl_congr_mem _ _ sps (fun x hx acc => by simp [hx]) u
  dsimp only
  rw [e, e]
  have h3 := this t H S Y
  dsimp only at h3
  exact h3

theorem spaceOp_removeTags (lo hi : Nat) : SpaceOp (·.removeTags lo hi) :=
  spaceOp_removeAllIn tagSpaces_ne lo hi

/-! ### The primitives' writes in that form -/

theorem apply_removeEverywhere (u : HStore) (lo hi : Nat) :
    Prim.apply u (.removeEverywhere lo hi) =
      { u.removeTags lo hi with holes := subtractRange u.holes lo hi, stored := u.stored, synced := u.synced } := by
  have h := spaceOp_removeTags lo hi u (subtractRange u.holes lo hi) u.stored u.synced
  dsimp only at h
  simp only [Prim.apply, HStore.removeIn, HStore.withHolesIn, HStore.holesIn, ite_true]
  exact h

theorem apply_addEverywhere (u : HStore) (lo hi : Nat) :
    Prim.apply u (.addEverywhere lo hi) =
      { u.addAllIn tagSpaces lo hi with holes := (u.holes ++ uncovered u.holes lo hi), stored := u.stored, synced := u.synced } := by
  have h := spaceOp_addAllIn tagSpaces_ne lo hi u (u.holes ++ uncovered u.holes lo hi) u.stored u.synced
  dsimp only at h
  simp only [Prim.apply, HStore.addIn, HStore.withHolesIn, HStore.holesIn, ite_true]
  exact h

theorem fold_noteStored (l : List Nat) (u : HStore) :
    (l.map Prim.noteStored).foldl Prim.apply u = { u with stored := u.stored ++ l } := by
  induction l generalizing u with
  | nil => simp
  | cons x rest ih =>
    simp only [List.map_cons, List.foldl_cons]
    rw [ih]
    simp [Prim.apply, List.append_assoc]

/-! ### The view's batch as the model's -/

theorem items_ids (s : HStore) (e : Nat → MsgSpaces) (ids : List Nat) : (ids.map (s.item e)).map (·.id) = ids := by
  induction ids with
  | nil => rfl
  | cons x rest ih => simp only [List.map_cons, item_id, ih]

theorem fresh_ids (s : HStore) (e : Nat → MsgSpaces) (ids : List Nat) :
    ((ids.map (s.item e)).filter fun i => !i.stored).map (·.id) = ids.filter fun i => !s.stored.contains i := by
  rw [List.filter_map, List.map_map]
  have hc : ((·.id) ∘ s.item e) = id := by funext x; rfl
  rw [hc, List.map_id]
  rfl

theorem threadOccurrences_eq (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (id : Nat) :
    (s.item e id).threadOccurrences.map (fun r => SyncCore.Index.threadOf r.1 r.2) =
      (e id).spaces.filterMap (·.1) := by
  have h := threadRefs_threadOf s he id
  unfold Item.threadOccurrences
  rw [List.map_flatMap]
  unfold MsgSpaces.spaces
  rw [← h, List.flatMap_map]
  simp [Space.main, List.filterMap_append, List.filterMap_flatMap, List.filterMap_map, Function.comp_def, HStore.item]

theorem occurrences_eq (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (ids : List Nat) :
    ((ids.map (s.item e)).flatMap Item.threadOccurrences).map (fun r => SyncCore.Index.threadOf r.1 r.2) =
      (ids.flatMap fun i => (e i).spaces).filterMap (·.1) := by
  induction ids with
  | nil => rfl
  | cons x rest ih =>
    simp only [List.map_cons, List.flatMap_cons, List.map_append, List.filterMap_append, ih,
      threadOccurrences_eq s he x]

/-- A thread's (thread, custom) split, joined again, is the thread. -/
theorem threadOf_split (th : Nat) : SyncCore.Index.threadOf (th % customBase) (th / customBase) = th := by
  unfold SyncCore.Index.threadOf
  have hd := Nat.div_add_mod th customBase
  by_cases h : th / customBase = 0
  · rw [ite_eq_left h]; rw [h, Nat.mul_zero, Nat.zero_add] at hd; exact hd
  · rw [ite_eq_right h]; exact hd

/-- A raise from an anchor at or above the newest stored id does not rise. -/
theorem raise_le {a : Nat} {newest lowest : Option Nat} (h : ∀ x, newest = some x → x ≤ a) :
    raise (some a) newest lowest = none := by
  unfold raise
  cases newest with
  | none => rfl
  | some n =>
    have := h n rfl
    dsimp only
    rw [if_neg]
    cases lowest <;> simp <;> omega

theorem all_le_of_listMax {l : List Nat} {hi : Nat} : l.all (· ≤ hi) = (listMax l).all (· ≤ hi) := by
  cases hm : listMax l with
  | none => rw [listMax_none hm]; rfl
  | some n =>
    simp only [Option.all_some]
    apply Bool.eq_iff_iff.mpr
    simp only [List.all_eq_true, decide_eq_true_eq]
    exact ⟨fun h => h n (listMax_mem hm), fun h y hy => Nat.le_trans (listMax_ge hm y hy) h⟩

/-! ### Each case of the anchor -/

theorem spaceOp_threadStep (th lo hi : Nat) :
    SpaceOp (fun t => t.removeFanAllIn (HStore.threadSpaces th) lo hi) :=
  spaceOp_removeFanAllIn (threadSpaces_ne th) lo hi

theorem spaceOp_threadAdd (th lo : Nat) : SpaceOp (fun t =>
    (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn (HStore.threadTagSpaces th) 1 (lo - 1)) := by
  intro t H S Y
  dsimp only
  have h1 := spaceOp_addIn (sp := ((some th, 0) : Space)) (by simp [Space.main]) (max 1 (t.markOf th + 1)) (lo - 1) t H S Y
  dsimp only at h1
  have hm : ({ t with holes := H, stored := S, synced := Y } : HStore).markOf th = t.markOf th := rfl
  rw [hm, h1]
  have h2 := spaceOp_addFanAllIn (threadTagSpaces_ne th) 1 (lo - 1)
    (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)) H S Y
  dsimp only at h2
  exact h2

/-- `[L, H]`'s holes in the threads a store writes down (each thread's own space from just above its fill mark), as the
primitives write them and as `addOthersEvery` does. -/
theorem fold_everyThreads (s : HStore) (hw : ThreadsNonZero s) (L H : Nat) :
    ∀ (ths : List Nat), (∀ th ∈ ths, th ∈ s.writtenThreads) → ∀ u : HStore, u.marks = s.marks →
      ((ths.map fun th => ({ thread := th % customBase, mark := s.markOf th, custom := th / customBase } :
        ThreadMark)).flatMap (fun t => [Prim.add ⟨t.thread, 0, t.custom⟩ (max L (t.mark + 1)) H,
          Prim.addThreadTags t.thread t.custom L H])).foldl Prim.apply u =
      ths.foldl (fun t th => (t.addIn ((some th, 0) : Space) (max L (t.markOf th + 1)) H).addFanAllIn
        (HStore.threadTagSpaces th) L H) u
  | [], _, _, _ => rfl
  | th :: rest, hsub, u, hm => by
    have h0 : th ≠ 0 := hw th (hsub th List.mem_cons_self)
    simp only [List.map_cons, List.flatMap_cons, List.foldl_append, List.foldl_cons, List.foldl_nil]
    have hsp :
        (⟨th % customBase, 0, th / customBase⟩ : SyncCore.Index.Space).toSpace = ((some th, 0) : Space) := by
      simp [SyncCore.Index.Space.toSpace, threadOf_split, h0]
    have hr : u.reaches ((some th, 0) : Space) = true := by simp [HStore.reaches, Space.threadTag]
    have hmk : u.markOf th = s.markOf th := by unfold HStore.markOf; rw [hm]
    have hstep : Prim.apply
        (Prim.apply u (.add ⟨th % customBase, 0, th / customBase⟩ (max L (s.markOf th + 1)) H))
        (.addThreadTags (th % customBase) (th / customBase) L H) =
        (u.addIn ((some th, 0) : Space) (max L (u.markOf th + 1)) H).addFanAllIn
          (HStore.threadTagSpaces th) L H := by
      simp only [Prim.apply, hsp, threadOf_split, HStore.addFanIn, hr, ite_true, hmk]
    rw [hstep]
    exact fold_everyThreads s hw L H rest (fun t ht => hsub t (List.mem_cons_of_mem _ ht)) _
      (by rw [addFanAllIn_marks, addIn_marks, hm])

/-- R1's holes in the threads a store writes down, as the primitives write them and as `addOthersEvery` does. -/
theorem fold_threadPrims (s : HStore) (hw : ThreadsNonZero s) (lo : Nat) :
    ∀ (ths : List Nat), (∀ th ∈ ths, th ∈ s.writtenThreads) → ∀ u : HStore, u.marks = s.marks →
      ((ths.map fun th => ({ thread := th % customBase, mark := s.markOf th, custom := th / customBase } :
        ThreadMark)).flatMap (fun t => [Prim.add ⟨t.thread, 0, t.custom⟩ (max 1 (t.mark + 1)) (lo - 1),
          Prim.addThreadTags t.thread t.custom 1 (lo - 1)])).foldl
          Prim.apply u =
      ths.foldl (fun t th => (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn
        (HStore.threadTagSpaces th) 1 (lo - 1)) u :=
  fold_everyThreads s hw 1 (lo - 1)

theorem removeTags_setMain (t : HStore) (H : List (Nat × Nat)) (S : List Nat) (Y : Option Nat) (lo hi : Nat) :
    ({ t with holes := H, stored := S, synced := Y } : HStore).removeTags lo hi =
      { t.removeTags lo hi with holes := H, stored := S, synced := Y } := by
  have h := spaceOp_removeTags lo hi t H S Y
  dsimp only at h
  exact h

/-- The primitives of a batch above the anchor `a'`, applied: its holes gone everywhere and in its threads, its rows,
the anchor, the clear above. -/
theorem prims_above (s0 : HStore) (occs : List (Nat × Nat)) (fresh : List Nat) (a' hi anchor' : Nat) (C : Bool) :
    ((Prim.removeEverywhere (a' + 1) hi :: occs.map fun r => Prim.removeThreadEverywhere r.1 r.2 (a' + 1) hi) ++
      fresh.map Prim.noteStored ++ [Prim.setAnchor anchor'] ++
      (if C then [Prim.removeEverywhere hi topId] else [])).foldl Prim.apply s0 =
    if C then
      { ((occs.map fun r => SyncCore.Index.threadOf r.1 r.2).foldl
          (fun t th => t.removeFanAllIn (HStore.threadSpaces th) (a' + 1) hi)
          (s0.removeTags (a' + 1) hi)).removeTags hi topId with
        holes := subtractRange (subtractRange s0.holes (a' + 1) hi) hi topId, stored := s0.stored ++ fresh,
        synced := some anchor' }
    else
      { ((occs.map fun r => SyncCore.Index.threadOf r.1 r.2).foldl
          (fun t th => t.removeFanAllIn (HStore.threadSpaces th) (a' + 1) hi) (s0.removeTags (a' + 1) hi)) with
        holes := subtractRange s0.holes (a' + 1) hi, stored := s0.stored ++ fresh, synced := some anchor' } := by
  simp only [List.foldl_append, List.foldl_cons, List.foldl_nil]
  have hT : ∀ u : HStore, (occs.map fun r => Prim.removeThreadEverywhere r.1 r.2 (a' + 1) hi).foldl Prim.apply u =
      (occs.map fun r => SyncCore.Index.threadOf r.1 r.2).foldl
        (fun t th => t.removeFanAllIn (HStore.threadSpaces th) (a' + 1) hi) u := fun u => by
    rw [List.foldl_map, List.foldl_map]; rfl
  have hf := spaceOp_foldl (fun t th => t.removeFanAllIn (HStore.threadSpaces th) (a' + 1) hi)
    (fun th => spaceOp_threadStep th (a' + 1) hi) (occs.map fun r => SyncCore.Index.threadOf r.1 r.2)
    (s0.removeTags (a' + 1) hi)
    (subtractRange s0.holes (a' + 1) hi) s0.stored s0.synced
  dsimp only at hf
  rw [apply_removeEverywhere, hT]
  dsimp only
  rw [hf, fold_noteStored]
  dsimp only
  cases C with
  | false => rfl
  | true =>
    simp only [ite_true, List.foldl_cons, List.foldl_nil]
    rw [apply_removeEverywhere]
    dsimp only [Prim.apply]
    rw [removeTags_setMain]

/-- The primitives of a batch at or below the anchor: its rows and the anchor. -/
theorem prims_atOrBelow (s0 : HStore) (fresh : List Nat) (anchor' : Nat) :
    (([] : List Prim) ++ fresh.map Prim.noteStored ++ [Prim.setAnchor anchor'] ++ ([] : List Prim)).foldl Prim.apply s0 =
      { s0 with stored := s0.stored ++ fresh, synced := some anchor' } := by
  simp only [List.nil_append, List.append_nil, List.foldl_append, List.foldl_cons, List.foldl_nil, fold_noteStored]
  rfl

/-- The primitives of a batch on a chat without an anchor: R1's hole below it in the main history, every tag and every
thread the store writes down, its rows, the anchor, the clear above. -/
theorem prims_none (s : HStore) (hw : ThreadsNonZero s) (s0 : HStore) (hm : s0.marks = s.marks) (fresh : List Nat)
    (lo hi anchor' : Nat) (C : Bool) :
    ((Prim.addEverywhere 1 (lo - 1) :: (s.threadMarks.flatMap fun t =>
        [Prim.add ⟨t.thread, 0, t.custom⟩ (max 1 (t.mark + 1)) (lo - 1), Prim.addThreadTags t.thread t.custom 1 (lo - 1)])) ++
      fresh.map Prim.noteStored ++ [Prim.setAnchor anchor'] ++
      (if C then [Prim.removeEverywhere hi topId] else [])).foldl Prim.apply s0 =
    if C then
      { (s.writtenThreads.foldl (fun t th => (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn
          (HStore.threadTagSpaces th) 1 (lo - 1)) (s0.addAllIn tagSpaces 1 (lo - 1))).removeTags hi topId with
        holes := subtractRange (s0.holes ++ uncovered s0.holes 1 (lo - 1)) hi topId, stored := s0.stored ++ fresh,
        synced := some anchor' }
    else
      { (s.writtenThreads.foldl (fun t th => (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn
          (HStore.threadTagSpaces th) 1 (lo - 1)) (s0.addAllIn tagSpaces 1 (lo - 1))) with
        holes := s0.holes ++ uncovered s0.holes 1 (lo - 1), stored := s0.stored ++ fresh, synced := some anchor' } := by
  simp only [List.foldl_append, List.foldl_cons, List.foldl_nil]
  rw [apply_addEverywhere]
  dsimp only
  unfold HStore.threadMarks
  rw [fold_threadPrims s hw lo s.writtenThreads (fun th h => h) _ (by simp [addAllIn_marks, hm])]
  have hf := spaceOp_foldl (fun t th => (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn
      (HStore.threadTagSpaces th) 1 (lo - 1)) (fun th => spaceOp_threadAdd th lo) s.writtenThreads
    (s0.addAllIn tagSpaces 1 (lo - 1)) (s0.holes ++ uncovered s0.holes 1 (lo - 1)) s0.stored s0.synced
  dsimp only at hf
  rw [hf, fold_noteStored]
  dsimp only
  cases C with
  | false => rfl
  | true =>
    simp only [ite_true, List.foldl_cons, List.foldl_nil]
    rw [apply_removeEverywhere]
    dsimp only [Prim.apply]
    rw [removeTags_setMain]

/-! ### The model's delivery in the same form -/

theorem deliverAll_above (s0 : HStore) (m : Nat → List Space) (ids : List Nat) {lo hi a' : Nat}
    (hlo : listMin ids = some lo) (hhi : listMax ids = some hi) (hs : s0.synced = some a') (hlt : a' < hi) :
    s0.deliverAll m ids =
      if (s0.stored ++ ids.filter fun i => !s0.stored.contains i).all (· ≤ hi) then
        { (((ids.flatMap m).filterMap (·.1)).foldl (fun t th => t.removeFanAllIn (HStore.threadSpaces th) (a' + 1) hi)
            (s0.removeTags (a' + 1) hi)).removeTags hi topId with
          holes := subtractRange (subtractRange s0.holes (a' + 1) hi) hi topId,
          stored := s0.stored ++ ids.filter fun i => !s0.stored.contains i, synced := some (max a' hi) }
      else
        { (((ids.flatMap m).filterMap (·.1)).foldl (fun t th => t.removeFanAllIn (HStore.threadSpaces th) (a' + 1) hi)
            (s0.removeTags (a' + 1) hi)) with
          holes := subtractRange s0.holes (a' + 1) hi,
          stored := s0.stored ++ ids.filter fun i => !s0.stored.contains i, synced := some (max a' hi) } := by
  have hc : s0.clearsAbove hi = true := by simp [HStore.clearsAbove, hs, hlt]
  have ha : s0.anchor = a' := by simp [HStore.anchor, hs]
  have hf := fun (H : List (Nat × Nat)) (S : List Nat) (Y : Option Nat) =>
    spaceOp_foldl (fun t th => t.removeFanAllIn (HStore.threadSpaces th) (a' + 1) hi)
      (fun th => spaceOp_threadStep th (a' + 1) hi) ((ids.flatMap m).filterMap (·.1)) (s0.removeTags (a' + 1) hi) H S Y
  unfold HStore.deliverAll HStore.deliverInOrder
  simp only [hlo, hhi, hs, hlt, ite_true, ha, hc]
  unfold HStore.clearAboveIf HStore.clearTagsAboveIf HStore.deliverOthers
  simp only [ite_true, hlt]
  unfold HStore.clearAbove HStore.clearTagsAbove
  dsimp only
  generalize (s0.stored ++ ids.filter fun i => !s0.stored.contains i) = S
  cases hC : S.all (· ≤ hi)
  · simp only [Bool.false_eq_true, ite_false]
    rw [removeTags_setMain]
    have h1 := hf (subtractRange s0.holes (a' + 1) hi) S (some (max a' hi))
    dsimp only at h1
    rw [h1]
    dsimp only
    rw [hC]
    rfl
  · simp only [ite_true]
    rw [removeTags_setMain]
    have h1 := hf (subtractRange (subtractRange s0.holes (a' + 1) hi) hi topId) S (some (max a' hi))
    dsimp only at h1
    rw [h1]
    dsimp only
    rw [hC]
    simp only [ite_true]
    rw [removeTags_setMain]

theorem deliverAll_atOrBelow (s0 : HStore) (m : Nat → List Space) (ids : List Nat) {lo hi a' : Nat}
    (hlo : listMin ids = some lo) (hhi : listMax ids = some hi) (hs : s0.synced = some a') (hge : ¬ a' < hi) :
    s0.deliverAll m ids =
      { s0 with stored := s0.stored ++ ids.filter (fun i => !s0.stored.contains i), synced := some (max a' hi) } := by
  have hc : s0.clearsAbove hi = false := by simp [HStore.clearsAbove, hs, hge]
  have ha : s0.anchor = a' := by simp [HStore.anchor, hs]
  unfold HStore.deliverAll HStore.deliverInOrder
  simp only [hlo, hhi, hs, hge, ite_false, ha, hc]
  unfold HStore.clearAboveIf HStore.clearTagsAboveIf HStore.deliverOthers
  simp only [Bool.false_eq_true, ite_false, hge]

theorem deliverAll_none (s0 : HStore) (m : Nat → List Space) (ids : List Nat) {lo hi : Nat}
    (hlo : listMin ids = some lo) (hhi : listMax ids = some hi) (hs : s0.synced = none) :
    s0.deliverAll m ids =
      if (s0.stored ++ ids.filter fun i => !s0.stored.contains i).all (· ≤ hi) then
        { (s0.writtenThreads.foldl (fun t th => (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn
            (HStore.threadTagSpaces th) 1 (lo - 1)) (s0.addAllIn tagSpaces 1 (lo - 1))).removeTags hi topId with
          holes := subtractRange (s0.holes ++ uncovered s0.holes 1 (lo - 1)) hi topId,
          stored := s0.stored ++ ids.filter fun i => !s0.stored.contains i, synced := some (max 0 hi) }
      else
        { (s0.writtenThreads.foldl (fun t th => (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn
            (HStore.threadTagSpaces th) 1 (lo - 1)) (s0.addAllIn tagSpaces 1 (lo - 1))) with
          holes := s0.holes ++ uncovered s0.holes 1 (lo - 1),
          stored := s0.stored ++ ids.filter fun i => !s0.stored.contains i, synced := some (max 0 hi) } := by
  have hc : s0.clearsAbove hi = true := by simp [HStore.clearsAbove, hs]
  have ha : s0.anchor = 0 := by simp [HStore.anchor, hs]
  have hf := fun (H : List (Nat × Nat)) (S : List Nat) (Y : Option Nat) =>
    spaceOp_foldl (fun t th => (t.addIn ((some th, 0) : Space) (max 1 (t.markOf th + 1)) (lo - 1)).addFanAllIn
      (HStore.threadTagSpaces th) 1 (lo - 1)) (fun th => spaceOp_threadAdd th lo) s0.writtenThreads
      (s0.addAllIn tagSpaces 1 (lo - 1)) H S Y
  have hA := fun (H : List (Nat × Nat)) (S : List Nat) (Y : Option Nat) =>
    spaceOp_addAllIn tagSpaces_ne 1 (lo - 1) s0 H S Y
  unfold HStore.deliverAll HStore.deliverInOrder
  simp only [hlo, hhi, hs, ha, hc]
  unfold HStore.clearAboveIf HStore.clearTagsAboveIf HStore.deliverOthers HStore.addOthersEvery
  simp only [ite_true]
  unfold HStore.clearAbove HStore.clearTagsAbove
  dsimp only
  generalize (s0.stored ++ ids.filter fun i => !s0.stored.contains i) = S
  cases hC : S.all (· ≤ hi)
  · simp only [Bool.false_eq_true, ite_false]
    have h0 := hA (s0.holes ++ uncovered s0.holes 1 (lo - 1)) S (some (max 0 hi))
    dsimp only at h0
    rw [h0]
    have h1 := hf (s0.holes ++ uncovered s0.holes 1 (lo - 1)) S (some (max 0 hi))
    dsimp only [HStore.writtenThreads] at h1 ⊢
    simp only [h1, hC, Bool.false_eq_true, ite_false]
  · simp only [ite_true]
    have h0 := hA (subtractRange (s0.holes ++ uncovered s0.holes 1 (lo - 1)) hi topId) S (some (max 0 hi))
    dsimp only at h0
    rw [h0]
    have h1 := hf (subtractRange (s0.holes ++ uncovered s0.holes 1 (lo - 1)) hi topId) S (some (max 0 hi))
    dsimp only [HStore.writtenThreads] at h1 ⊢
    simp only [h1, hC, ite_true]
    rw [removeTags_setMain]

/-! ### The decision -/

theorem batch_le {ids : List Nat} {hi : Nat} (hhi : listMax ids = some hi) (s0 : HStore) :
    (ids.filter fun i => !s0.stored.contains i).all (· ≤ hi) = true := by
  simp only [List.all_eq_true, decide_eq_true_eq]
  exact fun x hx => listMax_ge hhi x (List.mem_filter.mp hx).1

theorem clears_eq {s : HStore} {ids : List Nat} {hi : Nat} (hhi : listMax ids = some hi) :
    (s.raised.stored ++ ids.filter fun i => !s.raised.stored.contains i).all (· ≤ hi) = (listMax s.stored).all (· ≤ hi) := by
  rw [List.all_append, batch_le hhi, Bool.and_true, raised_stored, all_le_of_listMax]

theorem foldl_six (a b c d e f : List Prim) (u : HStore) :
    (a ++ b ++ c ++ d ++ e ++ f).foldl Prim.apply u = f.foldl Prim.apply ((b ++ c ++ d ++ e).foldl Prim.apply (a.foldl Prim.apply u)) := by
  simp only [List.foldl_append]

/-- The raise after the rows, as the decision computes it, is the model's raise of the store they leave. -/
theorem post_raise (F : HStore) {a : Nat} (hF : F.synced = some a) {newest lowest : Option Nat}
    (hn : newest = listMax F.stored) (hl : lowest = lowestHoledAbove F.holes a) :
    ((raise (some a) newest lowest).toList.map Prim.setAnchor).foldl Prim.apply F = F.raised := by
  rw [raise_view F, hF, hn, hl]
  rfl

/-- A store whose anchor is at or above every stored id does not rise. -/
theorem raised_of_le (F : HStore) {a : Nat} (hF : F.synced = some a) (hle : ∀ x, listMax F.stored = some x → x ≤ a) :
    F.raised = F := by
  rw [raise_view F, hF, Option.bind_some, raise_le hle]
  rfl

/-- After a clear, every stored id is at or below the batch's newest. -/
theorem stored_le {S ids : List Nat} {hi : Nat} (hhi : listMax ids = some hi) (hC : (listMax S).all (· ≤ hi) = true)
    (p : Nat → Bool) : ∀ x, listMax (S ++ ids.filter p) = some x → x ≤ hi := by
  intro x hx
  rcases List.mem_append.mp (listMax_mem hx) with h | h
  · rw [← all_le_of_listMax] at hC
    simp only [List.all_eq_true, decide_eq_true_eq] at hC
    exact hC x h
  · exact listMax_ge hhi x (List.mem_filter.mp h).1

/-- In-order delivery's decision refines the model: its primitives, applied to the store whose view it read, are the
model's delivery of the batch between the derived anchor's raises. -/
theorem decideInOrder_refines (s : HStore) (e : Nat → MsgSpaces) (he : NoThreadZero e) (hw : ThreadsNonZero s)
    (ids : List Nat) :
    (decideInOrder (s.storeView e ids)).foldl Prim.apply s = (s.raised.deliverAll (fun i => (e i).spaces) ids).raised := by
  unfold decideInOrder HStore.storeView
  dsimp only
  rw [items_ids]
  cases hlo : listMin ids with
  | none =>
    have hn := listMin_none hlo
    subst hn
    have hd : s.raised.deliverAll (fun i => (e i).spaces) [] = s.raised := by
      unfold HStore.deliverAll; simp [listMin, listMax]
    simp only [listMax]
    rw [← raise_view s, hd, raised_idem]
  | some lo =>
    cases hhi : listMax ids with
    | none =>
      have := listMax_none hhi
      subst this
      simp [listMin] at hlo
    | some hi =>
      dsimp only
      have hlohi : lo ≤ hi := listMax_ge hhi lo (listMin_mem hlo)
      rw [foldl_six, ← raise_view s, ← raised_synced_view s, fresh_ids]
      cases ha : s.raised.synced with
      | none =>
        have hsn := raised_synced_none ha
        simp only [inOrderHoles, everyHoles, inOrderClears, hsn, Option.getD_none, Bool.true_and, ite_true]
        rw [prims_none s hw s.raised (raised_marks s) _ lo hi (max 0 hi), deliverAll_none s.raised _ ids hlo hhi ha,
          clears_eq hhi]
        have hwt : s.raised.writtenThreads = s.writtenThreads := by
          simp [HStore.writtenThreads, raised_spaceHoles]
        rw [hwt]
        simp only [raised_stored, raised_holes]
        cases hC : (listMax s.stored).all (· ≤ hi)
        · simp only [Bool.false_eq_true, ↓reduceIte]
          refine post_raise _ rfl ?_ ?_
          · dsimp only
            rw [listMax_append]
          · dsimp only
            simp only [Option.bind_some, Nat.zero_max]
            refine lowest_congr fun i hgt => ?_
            rw [inHole_append_uncovered]
            constructor
            · exact Or.inl
            · rintro (h | ⟨_, h2⟩)
              · exact h
              · omega
        · simp only [↓reduceIte, Option.toList_none, List.map_nil, List.foldl_nil]
          refine (raised_of_le _ rfl ?_).symm
          intro x hx
          have := stored_le hhi hC _ x hx
          omega
      | some a' =>
        obtain ⟨a0, hs0, hle, hlt⟩ := raised_between ha
        simp only [Option.getD_some]
        by_cases hah : a' < hi
        · simp only [inOrderHoles, inOrderClears, hah, decide_true, Bool.true_and, ↓reduceIte]
          rw [prims_above s.raised _ _ a' hi (max a' hi), occurrences_eq s he ids,
            deliverAll_above s.raised _ ids hlo hhi ha hah, clears_eq hhi]
          simp only [raised_stored, raised_holes]
          cases hC : (listMax s.stored).all (· ≤ hi)
          · simp only [Bool.false_eq_true, ↓reduceIte]
            refine post_raise _ rfl ?_ ?_
            · dsimp only
              rw [listMax_append]
            · dsimp only
              simp only [Option.bind_some]
              rw [Nat.max_eq_right (Nat.le_of_lt hah)]
              refine lowest_congr fun i hgt => ?_
              rw [inHole_subtract]
              constructor
              · intro h
                exact ⟨h, by omega⟩
              · exact And.left
          · simp only [↓reduceIte, Option.toList_none, List.map_nil, List.foldl_nil]
            refine (raised_of_le _ rfl ?_).symm
            intro x hx
            have := stored_le hhi hC _ x hx
            omega
        · simp only [inOrderHoles, inOrderClears, hah, decide_false, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
          rw [prims_atOrBelow, deliverAll_atOrBelow s.raised _ ids hlo hhi ha hah]
          simp only [raised_stored, raised_holes]
          refine post_raise _ rfl ?_ ?_
          · dsimp only
            rw [listMax_append]
          · dsimp only
            rw [hs0, Option.bind_some, Nat.max_eq_left (Nat.le_of_not_lt hah), lowest_between hle hlt]

end Model
