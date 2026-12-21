import Proofs.History.Ghosts
import Proofs.History.Revalidation

/-!
`GhostsOk` across a fill's commit and every move (phase C4i): `ghostsOk_always`. A confirming chat's fresh commit closes
only ids its confirmation answered (the guard), and a ghost it would uncover in a space it fills is one the confirmation
found gone, which the commit deletes; a revalidation closes nothing.
-/

namespace Model

open SyncCore SyncCore.History

/-- `closeOk_noGhost` in any space the id lies in. -/
theorem closeOk_noGhostIn {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered)
    (hgap : r.gaps = w.gaps) {closed : Nat × Nat} (hk : w.closeOk r closed = true)
    (hr : w.reconciles r.entry.key.peer = true) {i : Nat}
    (hs : i ∈ (w.store r.entry.key.peer).stored) (hsp : r.entry.sp ∈ w.spacesOf i)
    (hns : i ∉ w.serverIds r.entry.key.peer)
    (hu : i ∉ (w.store r.entry.key.peer).unverified) (hc1 : closed.1 ≤ i) (hc2 : i ≤ closed.2) :
    i ∈ r.gone.getD [] := by
  have ok := hi.records r hrm hgap (known_of_reconciles hr)
  simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hk
  obtain ⟨⟨⟨⟨⟨⟨⟨_, _⟩, hj1⟩, hj2⟩, hrec⟩, _⟩, _⟩, _⟩ := hk
  have hin : inRange r.justified i = true := by simp [inRange]; omega
  rw [hr] at hrec
  simp only [Bool.not_true, Bool.false_or] at hrec
  cases hcs' : r.cands with
  | none => rw [hcs'] at hrec; simp at hrec
  | some cs =>
    rw [hcs'] at hrec
    simp only [List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true', Bool.and_eq_true,
      Option.isSome_iff_exists] at hrec
    have hic := ok.cands cs hcs' i hs hsp hns hu hin
    rcases hrec i hic with h' | ⟨hb', g, hg⟩
    · simp [inRange] at h'; omega
    · have := ok.batch g hg i (by simpa using hb') hns hs hu
      rw [hg]; simpa using this

theorem markAfter_false (s' s : HStore) (m : Nat → List Space) (sp : Space) (answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) : s'.markAfter s m sp false answer closed n₀ = s' := by
  unfold HStore.markAfter; split
  · simp
  · rfl

/-- A confirming chat's commit keeps a hole of a space `sp` (not the main history) at an id of `sp` that the fill's
range does not reach in the fill's space. -/
theorem commitStoreIn_conf_holeIn {m : Nat → List Space} (hsub : ThreadTagSub m) {spf sp : Space}
    (hsp : sp ≠ Space.main) (s : HStore) (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) {i : Nat}
    (hspi : sp ∈ m i) (hmi : Space.main ∈ m i) (hno : spf ∈ m i → ¬ (closed.1 ≤ i ∧ i ≤ closed.2))
    (h : s.holeIn sp i) : (commitStoreIn m spf false s page gone answer closed n₀).holeIn sp i := by
  by_cases hf : spf = Space.main
  · subst hf
    obtain ⟨s2, _, _, _, _, hh, heq⟩ := commitMain_shape m false s page gone answer closed n₀
    rw [heq, holeIn_foldl_removeTags, holeIn_closeFill _ _ _ _ hsp]
    refine ⟨(hh sp hsp i).mpr (Or.inl h), fun ⟨_, p, hp, hp1, hp2⟩ => hno hmi ?_⟩
    exact ((inHole_uncovered _ _ _ i).mp ⟨p, hp, hp1, hp2⟩).1
  · obtain ⟨s2, _, _, _, _, hh, hhf, heq⟩ := commitOther_shape m hf false s page gone answer closed n₀
    rw [heq, markAfter_false, holeIn_closeThreadTags]
    refine ⟨?_, fun ⟨⟨th, hth, _, htt⟩, _, p, hp, hp1, hp2⟩ => ?_⟩
    · by_cases hss : sp = spf
      · subst hss
        refine (holeIn_withHolesIn_same _ _ _ i).mpr ((inHole_closeSkipping _ _ _
          (fun lo hi hk => by have := keptBelowNewerIn_window hk; omega) i).mpr ⟨?_, Or.inl (hno hspi)⟩)
        exact (hhf i).mpr (Or.inl h)
      · exact (holeIn_withHolesIn_other _ _ hss i).mpr ((hh sp hsp hss i).mpr (Or.inl h))
    · exact hno (hth ▸ hsub i th sp htt hspi) ((inHole_uncovered _ _ _ i).mp ⟨p, hp, hp1, hp2⟩).1

theorem commitStoreIn_false_marks (m : Nat → List Space) (sp : Space) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : (commitStoreIn m sp false s page gone answer closed n₀).marks = s.marks := by
  simp [commitStoreIn, markAfter_false]

/-- A commit's stored id is not one it found gone, and stays unverified if it was. -/
theorem commitStoreIn_kept (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) {i : Nat} (h : i ∈ (commitStoreIn m sp ch s page gone answer closed n₀).stored) :
    i ∉ gone ∧ (i ∈ s.unverified → i ∈ (commitStoreIn m sp ch s page gone answer closed n₀).unverified) := by
  by_cases hsp : sp = Space.main
  · have e := commitStoreIn_main' m hsp ch s page gone answer closed n₀
    rw [e.stored] at h; rw [e.unverified]
    simp only [commitStore, closeFill_stored, closeFill_unverified, List.mem_filter, storePage_unverified,
      Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at h ⊢
    exact ⟨h.2, fun hu => ⟨hu, h.2⟩⟩
  · have e := commitStoreIn_other m hsp ch s page gone answer closed n₀
    rw [e.stored] at h; rw [e.unverified]
    simp only [HStore.dropGone, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not] at h ⊢
    exact ⟨h.2, fun hu => ⟨by rw [(storePageIn_other s m hsp page closed).2.1]; exact hu, h.2⟩⟩

theorem fillToTop_conf {w : HistoryWorld} {r : PageRec} (h : w.reconciles r.entry.key.peer = true) (page : List Nat)
    (s : HStore) : w.fillToTop r page s = s := by
  simp [HistoryWorld.fillToTop, h]

theorem staleStoreIn_sub (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore) (page ids answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    ∀ i ∈ (staleStoreIn m sp ch s page ids answer closed n₀).stored, i ∈ s.stored ∨ i ∈ page := by
  intro i hi
  by_cases hsp : sp = Space.main
  · rw [(staleStoreIn_main' m hsp ch s page ids answer closed n₀).stored] at hi
    simp only [staleStore, closeFill_stored, storePage_stored, List.mem_filter, List.mem_append] at hi
    rcases hi with h | h
    · exact Or.inl h
    · exact Or.inr h.1
  · rw [(staleStoreIn_other m hsp ch s page ids answer closed n₀).stored] at hi
    simp only [HStore.addUnverified] at hi
    rw [(storePageIn_other s m hsp page closed).1] at hi
    rcases List.mem_append.mp hi with h | h
    · exact Or.inl h
    · exact Or.inr (List.mem_filter.mp h).1

theorem GhostsOk.commit {w : HistoryWorld} (hi : HInv w) (h : GhostsOk w) {t : Token} {plan : Plan Token}
    (hi' : HInv (w.commit t plan)) (ha' : AnchorOk (w.commit t plan)) : GhostsOk (w.commit t plan) := by
  simp only [HistoryWorld.commit] at hi' ha' ⊢
  rcases hr : plan.content.bind w.record? with _ | r
  · simp only [hr] at hi' ha' ⊢
    exact h.congr rfl rfl
  simp only [hr] at hi' ha' ⊢
  obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
  cases hval : r.entry.shape.validates
  · simp only [hval, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
    cases hg : (r.gaps != w.gaps)
    · simp only [hg, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
      have hg' : r.gaps = w.gaps := by simpa using hg
      cases hok : w.closeOk r plan.closed
      · simp only [hok, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
        exact h.congr rfl rfl
      simp only [hok, ↓reduceIte] at hi' ha' ⊢
      refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
        (fun c' hc' hp => ?_)
      have hgc := h c' hc'
      rw [hp] at hgc
      have hk : (w.chat? r.entry.key.peer).isSome = true := by rw [← hp, chat?_of_mem hi.nodup hc']; rfl
      have ok := hi.records r hrm hg' hk
      have hsv : w.serverIds r.entry.key.peer = c'.server := by rw [← hp, serverIds_of_mem hi.nodup hc']
      have hpage : ∀ i ∈ r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)), i ∈ c'.server :=
        fun i h' => by
          obtain ⟨h1, h2⟩ := List.mem_filter.mp h'
          rcases ok.ids i h1 with h3 | h3
          · rw [hsv] at h3; exact h3
          · simp [h3] at h2
      by_cases hrc0 : c'.reconciles = false
      · refine hgc.chan hrc0 (realOf hi' ha' hc') (fun i hi1 hns => ?_)
        rw [raised_stored, fillToTop_stored, reholeAfter_stored] at hi1
        rcases (commitStoreIn_sub _ _ _ _ _ _ _ _ _).1 i hi1 with h' | h'
        · exact h'
        · exact absurd (hpage i h') hns
      have hrc : c'.reconciles = true := by simpa using hrc0
      have hrw : w.reconciles r.entry.key.peer = true := by rw [← hp, reconciles_of_mem hi.nodup hc']; exact hrc
      rw [fillToTop_conf hrw, hrw]
      simp only [Bool.not_true]
      generalize hC : commitStoreIn w.spacesOf r.entry.sp false (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids plan.closed
        r.newest = C
      have hsub := (commitStoreIn_sub w.spacesOf r.entry.sp false (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids plan.closed
        r.newest).1
      rw [hC] at hsub
      have hkept := fun {i} (hi1 : i ∈ C.stored) => by
        have := commitStoreIn_kept w.spacesOf r.entry.sp false (w.store r.entry.key.peer)
          (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids plan.closed
          r.newest (i := i) (by rw [hC]; exact hi1)
        rw [hC] at this; exact this
      have hnew : ∀ i ∈ C.stored, i ∉ c'.server → i ∈ (w.store r.entry.key.peer).stored := fun i hi1 hns => by
        rcases hsub i hi1 with h' | h'
        · exact h'
        · exact absurd (hpage i h') hns
      refine GhostsIn.step hgc rfl (realOf hi' ha' hc') (fun hm th => ?_) (fun i hi1 hns => ?_)
        (fun _ _ i hi1 hns hnu _ _ sp hsp hspi => ?_)
      · rw [markOf_raised, markOf_of_marks (reholeAfter_marks _ _ _ _ _ _), ← hC,
          markOf_of_marks (commitStoreIn_false_marks _ _ _ _ _ _ _ _)]
        exact hm th
      · rw [raised_stored, reholeAfter_stored] at hi1; exact hnew i hi1 hns
      · rw [raised_stored, reholeAfter_stored] at hi1
        rw [raised_unverified, reholeAfter_unverified] at hnu
        have his := hnew i hi1 hns
        have hnuS : i ∉ (w.store r.entry.key.peer).unverified := fun hu => hnu ((hkept hi1).2 hu)
        refine Or.inl ⟨hns, hnuS, hspi, fun hh => (holeIn_raised _ _ _).mpr (reholeAfter_holeIn _ _ _ _ _ ?_)⟩
        rw [← hC]
        refine commitStoreIn_conf_holeIn (threadTagSub w) hsp _ _ _ _ _ _ hspi (spacesOf_main w i)
          (fun hsf ⟨c1, c2⟩ => (hkept hi1).1 (closeOk_noGhostIn hi hrm hg' hok hrw his hsf
            (by rw [hsv]; exact hns) hnuS c1 c2)) hh
    · simp only [hg, ↓reduceIte] at hi' ha' ⊢
      cases hok : w.staleCloseOk r plan.closed
      · simp only [hok, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
        exact h.congr rfl rfl
      simp only [hok, ↓reduceIte] at hi' ha' ⊢
      refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
        (fun c' hc' hp => ?_)
      have hgc := h c' hc'
      rw [hp] at hgc
      have hrc : c'.reconciles = false := by
        have hnr : w.reconciles r.entry.key.peer = false := by
          simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, Bool.not_eq_true'] at hok; exact hok.1.1.1.1.1.1.1
        rw [← hp, reconciles_of_mem hi.nodup hc'] at hnr; exact hnr
      refine hgc.chanReal hrc (fun i hi1 => ?_)
      rw [raised_stored, fillToTop_stored] at hi1
      rcases staleStoreIn_sub _ _ _ _ _ _ _ _ _ i hi1 with h' | h'
      · exact Or.inl h'
      · exact Or.inr ((hi.stale r hrm).real i (List.mem_filter.mp h').1)
  · simp only [hval, ↓reduceIte] at hi' ha' ⊢
    cases hg : (r.gaps != w.gaps)
    · simp only [hg, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
      have hg' : r.gaps = w.gaps := by simpa using hg
      refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
        (fun c' hc' hp => ?_)
      have hgc := h c' hc'
      rw [hp] at hgc
      have hk : (w.chat? r.entry.key.peer).isSome = true := by rw [← hp, chat?_of_mem hi.nodup hc']; rfl
      have ok := hi.records r hrm hg' hk
      have hsv : w.serverIds r.entry.key.peer = c'.server := by rw [← hp, serverIds_of_mem hi.nodup hc']
      generalize hP : r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)) = page
      generalize hF : ((r.found.getD []).filter fun i => !w.deleted.contains (r.entry.key.peer, i) &&
        (w.store r.entry.key.peer).stored.contains i && !(r.gone.getD []).contains i) = found
      have hpage : ∀ i ∈ page, i ∈ c'.server := fun i h' => by
        rw [← hP] at h'
        obtain ⟨h1, h2⟩ := List.mem_filter.mp h'
        rcases ok.ids i h1 with h3 | h3
        · rw [← hsv]; exact h3
        · simp [h3] at h2
      have hme := validateStoreAll_mainEq w.spacesOf (w.store r.entry.key.peer) page (r.gone.getD []) found
      by_cases hrc0 : c'.reconciles = false
      · refine hgc.chan hrc0 (realOf hi' ha' hc') (fun i hi1 hns => ?_)
        rw [raised_stored, hme.stored, validateStore_stored] at hi1
        rcases hi1 with h' | h'
        · exact h'.1
        · exact absurd (hpage i h'.1) hns
      have hfound : ∀ i ∈ found, i ∈ c'.server := fun i h' => by
        rw [← hF] at h'
        obtain ⟨h1, h2⟩ := List.mem_filter.mp h'
        cases hf : r.found with
        | none => rw [hf] at h1; cases h1
        | some f =>
          rw [hf] at h1
          rcases ok.found f hf i h1 with h3 | h3
          · rw [← hsv]; exact h3
          · simp [h3] at h2
      refine GhostsIn.step hgc rfl (realOf hi' ha' hc') (fun hm th => ?_) (fun i hi1 hns => ?_)
        (fun _ _ i hi1 hns hnu _ _ sp _ hspi => ?_)
      · rw [markOf_raised, markOf_of_marks (validateStoreAll_marks _ _ _ _ _)]; exact hm th
      · rw [raised_stored, hme.stored, validateStore_stored] at hi1
        rcases hi1 with h' | h'
        · exact h'.1
        · exact absurd (hpage i h'.1) hns
      · rw [raised_stored, hme.stored, validateStore_stored] at hi1
        rw [raised_unverified, hme.unverified, validateStore_unverified] at hnu
        rcases hi1 with ⟨his, hgo⟩ | h'
        · refine Or.inl ⟨hns, fun hu => hnu ⟨hu, fun h' => hns (hpage i h'), fun h' => hns (hfound i h'), hgo⟩,
            hspi, fun hh => (holeIn_raised _ _ _).mpr (validateStoreAll_holeIn _ _ _ _ _ hh)⟩
        · exact absurd (hpage i h'.1) hns
    · simp only [hg, ↓reduceIte] at hi' ha' ⊢
      exact h.congr rfl rfl

theorem GhostsOk.next {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (hcl : w.cleared = []) (hi' : HInv w')
    (ha' : AnchorOk w') (h : GhostsOk w) {c : HChoice} (hp : c.isPushBatch = false) (hn : w.next c = some w') :
    GhostsOk w' := by
  cases c with
  | newMessages => simp [HChoice.isPushBatch] at hp
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    have h0 : GhostsOk { w with effects := w.effects.eraseIdx i } := h.congr rfl rfl
    cases e with
    | send t entry b => exact h0.congr rfl rfl
    | readCandidates t entry closed ids content =>
      simp only [HistoryWorld.performEffect]; split
      · exact h0.congr rfl rfl
      · exact h0.congr rfl rfl
    | confirm t entry batch content =>
      simp only [HistoryWorld.performEffect]; split
      · exact h0.congr rfl rfl
      · exact h0.congr rfl rfl
    | commit t plan =>
      exact GhostsOk.commit (w := { w with effects := w.effects.eraseIdx i }) (hi.congr rfl rfl rfl rfl rfl rfl)
        h0 hi' ha'
    | startTimer t ms => exact h0.congr rfl rfl
    | cancel t => exact h0.congr rfl rfl
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl rfl
  | fail i | refuse i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    split <;> exact h.congr rfl rfl
  | confirmFail i | refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl rfl
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact (h.congr rfl rfl : GhostsOk { w with inbox := w.inbox.eraseIdx i }).feed x
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl rfl
  | want peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact h.feed _
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.feed _
  | validate peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact h.feed _
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.feed _
  | viewOn peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact h.congr rfl rfl
  | viewOff peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.congr rfl rfl
    · cases hn
  | newMessage peer => exact GhostsOk.newMessage hi ha hcl hi' ha' h hn
  | delete peer id => exact GhostsOk.delete hi hi' ha' h hn
  | gap peer lo hi'' drop => exact GhostsOk.gap hi hi' ha' h hn
  | missed peer => exact GhostsOk.missed hi hi' ha' h hn
  | foreignWrite peer id => exact GhostsOk.foreignWrite hi' ha' h hn
  | tooLong peer drop => exact GhostsOk.tooLong hi hi' ha' h hn
  | resetPastNoTop peer => exact GhostsOk.resetPastNoTop hi hi' ha' h hn
  | resetPast peer top => exact GhostsOk.resetPast hi hi' ha' h hn
  | channelReset peer how => exact GhostsOk.channelReset hi hi' ha' h hn
  | dialogTop peer ns => exact GhostsOk.dialogTop hi hi' ha' h hn
  | seed peer sp => exact GhostsOk.seed h hn
  | deliverOwed peer more => exact GhostsOk.deliverOwed hi ha hcl hi' ha' h hn
  | retag peer id e => exact GhostsOk.retag hi hi' ha' h hn
  | clearedTo peer top => exact GhostsOk.clearedTo h hn
  | clear peer th => exact GhostsOk.clear hi' ha' h hn
  | historyStart peer th id => exact GhostsOk.historyStart hi' ha' h hn
  | sentInPlace peer => exact GhostsOk.sentInPlace hi hi' ha' h hn
  | link peer sp id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
      · cases hn; exact h.feed _
    · cases hn
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.feed _

theorem ghostsOk_chain {w w' : HistoryWorld} (hc : HChain w w') (hr : HReachable w) (h : GhostsOk w) :
    GhostsOk w' := by
  induction hc with
  | refl => exact h
  | step c hp hs _ ih =>
    have a := hInvAll_always hr
    have b := hInvAll_always (HReachable.step hr hs)
    exact ih (HReachable.step hr hs) (GhostsOk.next a.1 a.2.2 hr.cleared b.1 b.2.2 h hp hs)

theorem ghostsOk_step {w w' : HistoryWorld} (hr : HReachable w) (h : GhostsOk w) {c : HChoice}
    (hs : w.next c = some w') : GhostsOk w' := by
  cases hp : c.isPushBatch
  · have a := hInvAll_always hr
    have b := hInvAll_always (HReachable.step hr hs)
    exact GhostsOk.next a.1 a.2.2 hr.cleared b.1 b.2.2 h hp hs
  · cases c <;> simp [HChoice.isPushBatch] at hp
    exact ghostsOk_chain (newMessages_chain hs) hr h

/-- In every reachable world, a confirming chat's stored id the server lacks that is not unverified lies under a hole
of every space it lies in but the main history, its threads' fill marks are 0 and its stored ids real. -/
theorem ghostsOk_always {w : HistoryWorld} (h : HReachable w) : GhostsOk w := by
  induction h with
  | initial chats nextId spaces hn hpos hc => exact ghostsOk_initial chats nextId spaces
  | step hw hs ih => exact ghostsOk_step hw ih hs
  | kill _ ih => exact ih.congr rfl rfl
  | launch _ _ ih => exact ih.congr rfl rfl

end Model
