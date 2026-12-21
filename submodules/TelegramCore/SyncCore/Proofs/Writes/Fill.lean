import Proofs.Writes.Top

/-!
A fill's commit as a linked write, proved (phase C4b.1, Task 6). `writeFill_commit`: the history world's commit of a
page (`HistoryWorld.commit`, every fill but a revalidation) is `writeFill` over what the commit reads
(`HistoryWorld.fillCommitView`): the guard's outcome is the world's (nothing written when it guards or races), and the
steps it returns, applied to the chat's store, are the world's write (`commitStoreIn`, `reholeAfter`, `fillToTop`;
`staleStoreIn` for a page sent before a gap). The steps' own expansion into index moves (the close, the fill-to-top raise)
is `Proofs/Writes/Expand.lean`'s.
-/

namespace Model

open SyncCore SyncCore.History
open SyncCore.Writes

/-! ### A confirming chat's re-holes -/

/-- Postbox's `addHole` in an index space is the model's re-hole in its space (a non-empty range, a thread below the custom
tags' pseudo-threads). -/
theorem addHoleWrite_eq_addHoleOf (s : HStore) {sp : SyncCore.Index.Space} (hth : sp.thread < customBase) {lo hi : Nat}
    (hle : lo ≤ hi) : s.addHoleWrite sp lo hi = s.addHoleOf sp.toSpace lo hi := by
  obtain ⟨th, tg, cu⟩ := sp
  unfold HStore.addHoleWrite HStore.addHoleOf SyncCore.Index.Space.toSpace SyncCore.Index.threadOf
  simp only at hth ⊢
  rw [if_neg (by omega)]
  by_cases hm : (⟨th, tg, cu⟩ : SyncCore.Index.Space) = ⟨0, 0, 0⟩
  · simp only [SyncCore.Index.Space.mk.injEq] at hm
    obtain ⟨rfl, rfl, rfl⟩ := hm
    simp [Space.main]
  · rw [if_neg hm]
    by_cases hc : cu = 0
    · subst hc
      by_cases ht : tg = 0
      · subst ht
        have hth0 : th ≠ 0 := fun h => hm (by simp [h])
        simp [hth0, hth, Space.main]
      · simp [ht, Space.main]
    · have hx : customBase * cu + th ≠ 0 := by
        have : 0 < customBase * cu := Nat.mul_pos customBase_pos (Nat.pos_of_ne_zero hc)
        omega
      have hge : ¬ customBase * cu + th < customBase := by
        have : customBase ≤ customBase * cu := Nat.le_mul_of_pos_right _ (Nat.pos_of_ne_zero hc)
        omega
      have hcu : customBase * cu ≠ 0 := Nat.ne_of_gt (Nat.mul_pos customBase_pos (Nat.pos_of_ne_zero hc))
      cases tg <;> simp [hc, hx, hcu, hge, Space.main]

theorem foldl_reopened (m : Nat → List Space) (sp : SyncCore.Index.Space) (hth : sp.thread < customBase)
    (closed : Nat × Nat) :
    ∀ (l : List Nat) (t : HStore),
      ((l.filterMap fun i => if closed.1 ≤ i && i ≤ closed.2 && 1 ≤ i && i ≤ topId then some (L1Call.addHole sp i i)
          else none).map WriteStep.call).foldl (WriteStep.apply m) t =
        l.foldl (fun t i => if closed.1 ≤ i ∧ i ≤ closed.2 ∧ 1 ≤ i ∧ i ≤ topId then t.addHoleOf sp.toSpace i i else t) t
  | [], _ => rfl
  | i :: l, t => by
    by_cases hc : closed.1 ≤ i ∧ i ≤ closed.2 ∧ 1 ≤ i ∧ i ≤ topId
    · have hb : (closed.1 ≤ i && i ≤ closed.2 && 1 ≤ i && i ≤ topId) = true := by simp [hc]
      simp only [List.filterMap_cons, hb, ↓reduceIte, List.map_cons, List.foldl_cons, if_pos hc]
      rw [← foldl_reopened m sp hth closed l]
      simp only [WriteStep.apply, L1Call.apply]
      rw [addHoleWrite_eq_addHoleOf _ hth (Nat.le_refl i)]
    · have hb : (closed.1 ≤ i && i ≤ closed.2 && 1 ≤ i && i ≤ topId) = false := by
        simp only [Bool.and_eq_false_iff, decide_eq_false_iff_not]
        omega
      simp only [List.filterMap_cons, hb, Bool.false_eq_true, ↓reduceIte, List.foldl_cons, if_neg hc]
      exact foldl_reopened m sp hth closed l t

/-- The re-hole steps are the model's re-holes after the close. -/
theorem reholeSteps_apply (m : Nat → List Space) (v : FillCommitView) (closed : Nat × Nat) (t : HStore)
    (hth : v.sp.thread < customBase) (hf1 : 1 ≤ v.filled.1) (hf2 : v.filled.2 ≤ topId) (hc1 : v.filled.1 ≤ closed.1)
    (hc2 : closed.2 ≤ v.filled.2) (hc : closed.1 ≤ closed.2) :
    (reholeSteps v closed).foldl (WriteStep.apply m) t =
      t.reholeAfter v.sp.toSpace (!v.reconciles) v.filled closed v.reopened := by
  unfold reholeSteps HStore.reholeAfter
  rw [List.map_append, List.foldl_append, foldl_reopened m v.sp hth closed]
  congr 1
  cases hr : v.reconciles
  · rfl
  · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    by_cases hl : v.filled.1 < closed.1
    · by_cases hu : closed.2 < v.filled.2
      · simp only [hl, hu, ↓reduceIte, List.cons_append, List.nil_append, List.map_cons, List.map_nil,
          List.foldl_cons, List.foldl_nil, WriteStep.apply, L1Call.apply]
        rw [addHoleWrite_eq_addHoleOf _ hth (by omega), addHoleWrite_eq_addHoleOf _ hth (by omega)]
      · simp only [hl, hu, ↓reduceIte, List.append_nil, List.map_cons, List.map_nil, List.foldl_cons,
          List.foldl_nil, WriteStep.apply, L1Call.apply]
        rw [addHoleWrite_eq_addHoleOf _ hth (by omega)]
    · by_cases hu : closed.2 < v.filled.2
      · simp only [hl, hu, ↓reduceIte, List.nil_append, List.map_cons, List.map_nil, List.foldl_cons,
          List.foldl_nil, WriteStep.apply, L1Call.apply]
        rw [addHoleWrite_eq_addHoleOf _ hth (by omega)]
      · simp only [hl, hu, ↓reduceIte, List.append_nil, List.map_nil, List.foldl_nil]

/-! ### The commit -/

theorem toIndex_main_iff {sp : Space} (hsp : sp.toIndex.toSpace = sp) :
    (sp.toIndex == (⟨0, 0, 0⟩ : SyncCore.Index.Space)) = (sp == Space.main) := by
  by_cases h : sp = Space.main
  · subst h; rfl
  · have : sp.toIndex ≠ ⟨0, 0, 0⟩ := fun he => h (by rw [← hsp, he]; rfl)
    cases h1 : (sp.toIndex == (⟨0, 0, 0⟩ : SyncCore.Index.Space)) <;>
      cases h2 : (sp == Space.main) <;> simp_all [beq_iff_eq]

/-- The fill-to-top step is the model's `fillToTop`, up to the raise every write ends with. -/
theorem topSteps_apply (w : HistoryWorld) (r : PageRec) (t : HStore) (hsp : r.entry.sp.toIndex.toSpace = r.entry.sp) :
    ((topSteps (w.fillCommitView r)).foldl (WriteStep.apply w.spacesOf) t).raised =
      (w.fillToTop r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) t).raised := by
  unfold topSteps HistoryWorld.fillToTop
  simp only [HistoryWorld.fillCommitView, toIndex_main_iff hsp]
  split
  · cases hn : listMax (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) with
    | none => rfl
    | some n =>
      simp only [Option.toList_some, List.map_cons, List.map_nil, List.foldl_cons, List.foldl_nil, WriteStep.apply,
        raised_idem]
      simp only [HStore.raiseTo, listMax, Option.elim, hn]
  · rfl

theorem writeStore_raised_congr (w : HistoryWorld) (p : Nat) {X Y : HStore} (h : X.raised = Y.raised) :
    w.writeStore p X = w.writeStore p Y := by
  simp only [HistoryWorld.writeStore, h]

/-- The history world's commit of a fill (every page but a revalidation's) is `writeFill` over what it reads: nothing
written when it guards or races, else its steps applied to the chat's store (a raised store, Postbox's; a page's space
an index space names; a justified range of message ids). -/
theorem writeFill_commit (w : HistoryWorld) (token : Token) (plan : Plan Token) {r : PageRec}
    (hr : plan.content.bind w.record? = some r) (hv : r.entry.shape.validates = false)
    (hsp : r.entry.sp.toIndex.toSpace = r.entry.sp) (hth : r.entry.sp.toIndex.thread < customBase)
    (hs : (w.store r.entry.key.peer).raised = w.store r.entry.key.peer)
    (hf1 : 1 ≤ r.justified.1) (hf2 : r.justified.2 ≤ topId) :
    w.commit token plan =
      match writeFill (w.fillCommitView r) plan.closed with
      | .guarded => { w with answered := w.answered.filter (·.token != r.token),
                             inbox := w.inbox ++ [History.Input.committed token .guarded] }
      | .raced => { w with answered := w.answered.filter (·.token != r.token),
                           inbox := w.inbox ++ [History.Input.committed token .raced] }
      | .stale steps | .applied steps =>
        { w.writeStore r.entry.key.peer (WriteStep.applyAll w.spacesOf (w.store r.entry.key.peer) steps) with
          answered := w.answered.filter (·.token != r.token),
          inbox := w.inbox ++ [History.Input.committed token .applied] } := by
  have hst : staleOk (w.fillCommitView r) plan.closed = w.staleCloseOk r plan.closed := by
    simp only [staleOk, HistoryWorld.staleCloseOk, fromAnswer, HistoryWorld.fromPage, HistoryWorld.fillCommitView,
      Bool.and_assoc]
    rfl
  have hck : closeOk (w.fillCommitView r) plan.closed = w.closeOk r plan.closed := by
    simp only [closeOk, HistoryWorld.closeOk, fromAnswer, HistoryWorld.fromPage, HistoryWorld.fillCommitView, inRange,
      Bool.and_assoc]
    rfl
  have hstore : (w.store r.entry.key.peer).raised.storePageIn w.spacesOf r.entry.sp.toIndex.toSpace =
      (w.store r.entry.key.peer).storePageIn w.spacesOf r.entry.sp := by rw [hs, hsp]
  unfold HistoryWorld.commit writeFill
  rw [hr]
  simp only [hv, Bool.false_eq_true, ↓reduceIte]
  have hgap : (w.fillCommitView r).gapMoved = (r.gaps != w.gaps) := rfl
  rw [hgap]
  by_cases hg : (r.gaps != w.gaps) = true
  · simp only [hg, ↓reduceIte, hst]
    split
    · simp only
      congr 1
      refine congrArg HistoryWorld.stores (writeStore_raised_congr w _ ?_)
      symm
      simp only [staleSteps, WriteStep.applyAll, List.cons_append, List.nil_append, List.foldl_cons]
      rw [topSteps_apply w r _ hsp]
      simp only [WriteStep.apply, L1Call.apply, HistoryWorld.fillCommitView, staleStoreIn, hsp, hs]
    · rfl
  · simp only [hg, Bool.false_eq_true, ↓reduceIte, hck]
    split
    · rename_i hok
      simp only
      congr 1
      refine congrArg HistoryWorld.stores (writeStore_raised_congr w _ ?_)
      symm
      simp only [appliedSteps, WriteStep.applyAll, List.cons_append, List.foldl_cons, List.foldl_append]
      rw [topSteps_apply w r _ hsp]
      have hok' := hok
      simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq] at hok'
      obtain ⟨⟨⟨⟨⟨⟨⟨_, _⟩, hc1⟩, hc2⟩, _⟩, hc⟩, _⟩, _⟩ := hok'
      rw [reholeSteps_apply w.spacesOf (w.fillCommitView r) plan.closed _ hth hf1 hf2 hc1 hc2 hc]
      simp only [WriteStep.apply, L1Call.apply, HistoryWorld.fillCommitView, commitStoreIn, hsp, hs, List.foldl_nil]
    · rfl

end Model
