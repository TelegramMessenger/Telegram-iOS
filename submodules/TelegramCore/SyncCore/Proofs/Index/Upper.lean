import Proofs.Index.InOrder
import Model.HoleStoreRun

/-!
A dialog's top's decision refines the model (C4a.2, Task 9): the primitives `decideUpper` emits for the view of a store,
applied to that store, give exactly the model's store of the batch as a dialog's top (`HStore.storeUpper`: R2 as
`.Random`, then the main history's and the tags' holes from the batch's newest up cleared, between the derived anchor's
raises), which on a raised store is test 5's `.upper` op (`storeUpper_upper`).
-/

namespace Model

open SyncCore.Index
open SyncCore.History (listMax topId)

/-! ### The clear above -/

theorem inOrderClears_synced (s : HStore) (n : Option Nat) (hi : Nat) :
    inOrderClears s.synced n hi = (s.clearsAbove hi && n.all (· ≤ hi)) := by
  unfold inOrderClears HStore.clearsAbove
  cases s.synced <;> rfl

/-- The clear as the decision writes it (one primitive, when the batch lies above the anchor and nothing stored before
it lies above its newest) is the model's `clearAboveIf` and `clearTagsAboveIf`, whose own reads of what is stored see the
batch's rows (`hst`). -/
theorem upper_clear (F : HStore) (c : Bool) (n : Option Nat) (hi : Nat)
    (hst : F.stored.all (· ≤ hi) = n.all (· ≤ hi)) :
    (if (c && n.all (· ≤ hi)) = true then [Prim.removeEverywhere hi topId] else []).foldl Prim.apply F =
      (F.clearAboveIf c hi).clearTagsAboveIf c hi := by
  cases c
  · simp [HStore.clearAboveIf, HStore.clearTagsAboveIf]
  · cases hn : n.all (· ≤ hi)
    · simp [HStore.clearAboveIf, HStore.clearTagsAboveIf, HStore.clearAbove, HStore.clearTagsAbove, hst, hn]
    · simp only [Bool.true_and, ite_true, List.foldl_cons, List.foldl_nil, apply_removeEverywhere,
        HStore.clearAboveIf, HStore.clearTagsAboveIf, HStore.clearAbove, HStore.clearTagsAbove, hst, hn]
      exact (removeTags_setMain F (subtractRange F.holes hi topId) F.stored F.synced hi topId).symm

/-! ### The raise after a clear -/

/-- A raise from `a` stopped by a hole above every candidate id does not rise past what no hole stops it at. -/
theorem raise_above_newest {a x : Nat} {N : Option Nat} (hN : ∀ n, N = some n → n < x) :
    raise (some a) N (some x) = raise (some a) N none := by
  unfold raise
  cases N with
  | none => rfl
  | some n =>
    have := hN n rfl
    simp only [Option.map_some, Option.map_none, Option.getD_some, Option.getD_none]
    rw [Nat.min_eq_left (by omega)]

/-- The raise after the clear of `[hi, topId]` from an anchor `a` below `hi`, with every candidate id at most `hi`: the
lowest hole above `a` the clear left is the old one when that lies below `hi` or above `topId` (the clear took nothing
below it); when the old one lay in `[hi, topId]`, whatever the clear left lies above `topId`, past every candidate. -/
theorem raise_after_clear (H : List (Nat × Nat)) {a hi : Nat} {N : Option Nat} (_hah : a < hi)
    (hN : ∀ n, N = some n → n ≤ hi) :
    raise (some a) N (lowestHoledAbove (subtractRange H hi topId) a) =
      raise (some a) N ((lowestHoledAbove H a).filter fun l => l < hi || topId < l) := by
  have hsub : ∀ i, a < i → (∃ h ∈ subtractRange H hi topId, h.1 ≤ i ∧ i ≤ h.2) →
      ∃ l, lowestHoledAbove H a = some l ∧ l ≤ i ∧ ¬ (hi ≤ i ∧ i ≤ topId) := by
    intro i hai hc
    obtain ⟨hcH, hout⟩ := (inHole_subtract H hi topId i).mp hc
    obtain ⟨l, hl, hle⟩ := lowest_le hai hcH
    exact ⟨l, hl, hle, hout⟩
  cases hL : lowestHoledAbove H a with
  | none =>
    cases hS : lowestHoledAbove (subtractRange H hi topId) a with
    | none => rfl
    | some x =>
      obtain ⟨l, hl, -, -⟩ := hsub x (by have := lowest_ge hS; omega) (lowest_attained hS)
      rw [hL] at hl
      cases hl
  | some l =>
    have hal : a < l := by have := lowest_ge hL; omega
    by_cases hp : (l < hi || topId < l) = true
    · simp only [Option.filter_some, hp, ↓reduceIte]
      have hcl : ∃ h ∈ subtractRange H hi topId, h.1 ≤ l ∧ l ≤ h.2 := by
        refine (inHole_subtract H hi topId l).mpr ⟨lowest_attained hL, ?_⟩
        simp only [Bool.or_eq_true, decide_eq_true_eq] at hp
        omega
      obtain ⟨x, hx, hxl⟩ := lowest_le hal hcl
      obtain ⟨l', hl', hlx, -⟩ := hsub x (by have := lowest_ge hx; omega) (lowest_attained hx)
      rw [hL] at hl'
      cases hl'
      rw [hx, show x = l by omega]
    · simp only [Option.filter_some, hp, Bool.false_eq_true, ↓reduceIte]
      simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hp
      cases hS : lowestHoledAbove (subtractRange H hi topId) a with
      | none => rfl
      | some x =>
        obtain ⟨l', hl', hlx, hout⟩ := hsub x (by have := lowest_ge hS; omega) (lowest_attained hS)
        rw [hL] at hl'
        cases hl'
        exact raise_above_newest fun n hn => by have := hN n hn; omega

/-! ### The decision -/

theorem newItems_mem : ∀ (seen : List Nat) (l : List Item), ∀ i ∈ newItems seen l, i ∈ l
  | _, [] => by simp [newItems]
  | seen, j :: rest => by
    intro i hi
    unfold newItems at hi
    split at hi
    · exact List.mem_cons_of_mem _ (newItems_mem seen rest i hi)
    · rcases List.mem_cons.mp hi with h | h
      · rw [h]; exact List.mem_cons_self
      · exact List.mem_cons_of_mem _ (newItems_mem _ rest i h)

/-- After the batch's rows, every stored id is at most the batch's newest exactly when every id stored before it was. -/
theorem upper_stored_le (s : HStore) (e : Nat → MsgSpaces) {ids : List Nat} {hi : Nat} (hhi : listMax ids = some hi) :
    (s.stored ++ (newItems [] (ids.map (s.item e))).map (·.id)).all (· ≤ hi) = (listMax s.stored).all (· ≤ hi) := by
  rw [List.all_append, ← all_le_of_listMax]
  have : ((newItems [] (ids.map (s.item e))).map (·.id)).all (· ≤ hi) = true := by
    simp only [List.all_eq_true, List.mem_map, decide_eq_true_eq]
    rintro x ⟨i, hi', rfl⟩
    obtain ⟨id, hid, rfl⟩ := List.mem_map.mp (newItems_mem [] _ i hi')
    exact listMax_ge hhi id hid
  rw [this, Bool.and_true]

/-- A dialog's top's decision refines the model: its primitives, applied to the store whose view it read, are the
model's store of the batch as a dialog's top. -/
theorem decideUpper_refines (s : HStore) (e : Nat → MsgSpaces) (he : NoThreadZero e) (ids : List Nat) :
    (decideUpper (s.storeView e ids)).foldl Prim.apply s = s.storeUpper (fun i => (e i).spaces) ids := by
  unfold decideUpper HStore.storeUpper HStore.storeView
  dsimp only
  rw [items_ids]
  cases hhi : listMax ids with
  | none =>
    dsimp only
    exact (raise_view s).symm
  | some hi =>
    dsimp only
    rw [List.foldl_append, List.foldl_append, List.foldl_append, ← raise_view s, ← raised_synced_view s]
    have hbase : s.raised.anchor = s.raised.synced.getD 0 := rfl
    have hc0 : ∀ x, s.raised.stored.contains x = (s.stored.contains x || ([] : List Nat).contains x) := fun x => by
      rw [raised_stored]; simp
    rw [mid_apply s he (s.raised.synced.getD 0) ids [] s.raised hbase hc0]
    generalize hF : ids.foldl (fun t i => t.storeOutAll (fun i => (e i).spaces) i) s.raised = F
    have hFs : F.synced = s.raised.synced := by rw [← hF]; exact fold_synced _ ids _
    have hFst : F.stored = s.stored ++ (newItems [] (ids.map (s.item e))).map (·.id) := by
      rw [← hF, fold_stored s e ids [] s.raised hc0, raised_stored]
    rw [inOrderClears_synced, upper_clear F _ _ hi (by rw [hFst]; exact upper_stored_le s e hhi)]
    generalize hG : (F.clearAboveIf (s.raised.clearsAbove hi) hi).clearTagsAboveIf (s.raised.clearsAbove hi) hi = G
    have hGm : MainEq G (F.clearAboveIf (s.raised.clearsAbove hi) hi) := by
      rw [← hG]; exact clearTagsAboveIf_mainEq _ _ _
    have hGs : G.synced = s.raised.synced := by rw [hGm.synced, clearAboveIf_synced, hFs]
    have hGst : G.stored = F.stored := by rw [hGm.stored, clearAboveIf_stored]
    rw [raise_view G, hGs]
    cases ha : s.raised.synced with
    | none =>
      have h1 : ∀ (c : Bool) (x y : Option Nat), (if c = true then (none : Option Nat) else raise none x y) = none := by
        intro c x y; split <;> rfl
      simp only [h1]
      rfl
    | some a' =>
      simp only [Option.getD_some, Option.bind_some]
      have hb : s.raised.anchor = a' := by simp [HStore.anchor, ha]
      have hca : s.raised.clearsAbove hi = decide (a' < hi) := by simp [HStore.clearsAbove, ha]
      by_cases hyes : holesAbove a' (newItems [] (ids.map (s.item e))) = true
      · simp only [hyes, ↓reduceIte]
        obtain ⟨x, hx, h1, h2⟩ := fold_holes_cover s e a' ids [] s.raised hb hc0 hyes
        rw [hF] at hx
        -- R2's hole over the anchor's next id lies below the batch's newest, which the clear does not reach.
        have hlt : a' + 1 < hi := by
          unfold holesAbove at hyes
          obtain ⟨i, hi', hle⟩ := List.any_eq_true.mp hyes
          obtain ⟨id, hid, rfl⟩ := List.mem_map.mp (newItems_mem [] _ i hi')
          have := listMax_ge hhi id hid
          have hle' := of_decide_eq_true hle
          simp only [item_id] at hle'
          omega
        have hcov : ∃ h ∈ G.holes, h.1 ≤ a' + 1 ∧ a' + 1 ≤ h.2 := by
          rw [hGm.holes]
          unfold HStore.clearAboveIf HStore.clearAbove
          split
          · split
            · exact (inHole_subtract F.holes hi topId (a' + 1)).mpr ⟨⟨x, hx, h1, h2⟩, by omega⟩
            · exact ⟨x, hx, h1, h2⟩
          · exact ⟨x, hx, h1, h2⟩
        rw [raise_covered hcov]
      · have hno : holesAbove a' (newItems [] (ids.map (s.item e))) = false := by simpa using hyes
        simp only [hno, Bool.false_eq_true, ↓reduceIte]
        have hFh : F.holes = s.holes := by
          rw [← hF, fold_holes_same s e a' ids [] s.raised hb hc0 hno, raised_holes]
        obtain ⟨a0, hs0, hle, hlt⟩ := raised_between ha
        have hlow : s.synced.bind (lowestHoledAbove s.holes) = lowestHoledAbove s.holes a' := by
          rw [hs0, Option.bind_some, lowest_between hle hlt]
        have hFall : F.stored.all (· ≤ hi) = (listMax s.stored).all (· ≤ hi) := by
          rw [hFst]; exact upper_stored_le s e hhi
        rw [hGst, hFst, listMax_append, hlow, hGm.holes, hca]
        by_cases hah : a' < hi
        · cases hC : (listMax s.stored).all (· ≤ hi)
          · simp only [hah, hC, decide_true, Bool.true_and, Bool.false_eq_true, ↓reduceIte, HStore.clearAboveIf,
              HStore.clearAbove, hFall, hFh]
          · have hN : ∀ n, optMax (listMax s.stored) (listMax ((newItems [] (ids.map (s.item e))).map (·.id))) =
                some n → n ≤ hi := by
              intro n hn
              rw [← listMax_append] at hn
              have hall := upper_stored_le s e hhi
              rw [hC] at hall
              simp only [List.all_eq_true, decide_eq_true_eq] at hall
              exact hall n (listMax_mem hn)
            simp only [hah, hC, decide_true, Bool.and_self, ↓reduceIte, HStore.clearAboveIf, HStore.clearAbove,
              hFall, hFh]
            rw [raise_after_clear s.holes hah hN]
        · simp only [hah, decide_false, Bool.false_and, Bool.false_eq_true, ↓reduceIte, HStore.clearAboveIf, hFh]

/-- On a raised store, the model's store of one dialog top is test 5's `.upper` op. -/
theorem storeUpper_upper (cfg : HoleRunConfig) (s : HStore) (hs : s.raised = s) (top : Nat) :
    s.storeUpper cfg.spacesOf [top] = cfg.apply s (.upper top) := by
  simp only [HStore.storeUpper, listMax, Option.elim, hs, List.foldl_cons, List.foldl_nil, HoleRunConfig.apply]

end Model
