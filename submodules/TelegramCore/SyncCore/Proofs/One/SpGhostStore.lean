import Proofs.One.SpGhostM3
import Proofs.History.Views

/-!
An account chat's `XOk` kept by the store writes of history's machine in the one world (phase C4k): a dialog's top, a
space seeded, a revalidation, a fill's commit (a confirming chat's: no fill to the top, no fill mark) and a retag. Each
lemma reads what the page record and its guard give of the write's ids: a page id the chat did not store is the
server's or touched above the stored pts, an id the fill closes the chat stores or its page holds, a ghost it closes
the confirmation found gone (`closeOk`'s candidates).
-/

namespace Proofs

open Model SyncCore SyncCore.History

variable {m : Nat → List Space} {cur mk un cl : Nat → Prop} {h : HStore}

theorem commitStoreIn_synced_none (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) (h : (commitStoreIn m sp ch s page gone answer closed n₀).synced = none) :
    s.synced = none := by
  by_cases hsp : sp = Space.main
  · rw [(commitStoreIn_main' m hsp ch s page gone answer closed n₀).synced] at h
    exact commitStore_synced_none h
  · rw [(commitStoreIn_other m hsp ch s page gone answer closed n₀).synced] at h
    exact storePageIn_other_synced s m hsp page closed h

/-- A commit stores every page id it did not find gone. -/
theorem commitStoreIn_page (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    ∀ i ∈ page, i ∉ gone → i ∈ (commitStoreIn m sp ch s page gone answer closed n₀).stored := by
  intro i hi hg
  by_cases hs : i ∈ s.stored
  · exact commitStoreIn_keeps m sp ch s page gone answer closed n₀ i hs hg
  by_cases hsp : sp = Space.main
  · rw [(commitStoreIn_main' m hsp ch s page gone answer closed n₀).stored]
    simp only [commitStore, HStore.closeFill, HStore.storePage, raised_stored, List.mem_filter, List.mem_append]
    exact ⟨Or.inr ⟨hi, by simpa using hs⟩, by simpa using hg⟩
  · rw [(commitStoreIn_other m hsp ch s page gone answer closed n₀).stored]
    simp only [HStore.dropGone, List.mem_filter]
    rw [(storePageIn_other s m hsp page closed).1]
    exact ⟨List.mem_append_right _ (List.mem_filter.mpr ⟨hi, by simpa using hs⟩), by simpa using hg⟩

/-- A dialog's top, the chat's newest server id. -/
theorem XOk.dialogTop (x : XOk m cur mk un cl h) {top : Nat} (htop : cur top) (hge : ∀ i, cur i → i ≤ top) (cf : Bool) :
    XOk m cur mk un cl (h.dialogTopAll m cf false top).raised := by
  have hme := dialogTopAll_mainEq h m cf false top
  obtain ⟨hXs, _⟩ := dialogTopMain_facts h cf false top
  have hst : ∀ i, i ∈ (h.dialogTopAll m cf false top).raised.stored ↔ i ∈ h.stored ∨ i = top := fun i => by
    rw [raised_stored, hme.stored]; exact hXs i
  refine ⟨fun hsy sp hsp i hc hmk hspi hns => ?_, fun i hs hun hnc hnu hncl sp hsp hspi => ?_⟩
  · have h1 := raised_synced_none hsy
    rw [hme.synced] at h1
    have h0 : h.synced = none := by
      rcases dialogTopMain_synced_cases h cf false top with e | ⟨e, _⟩
      · rw [e] at h1; exact h1
      · rw [e] at h1; cases h1
    have hnh : i ∉ h.stored := fun h' => hns ((hst i).mpr (Or.inl h'))
    have hit : i ≠ top := fun e => hns ((hst i).mpr (Or.inr e))
    have hlt : i < top := Nat.lt_of_le_of_ne (hge i hc) hit
    exact (holeIn_raised _ _ _).mpr
      (dialogTopAll_keep h m cf false top hsp (Or.inl hlt) (x.conf h0 sp hsp i hc hmk hspi hnh))
  · rcases (hst i).mp hs with hh | rfl
    · rw [dialogTop_unverified] at hnu
      have hit : i ≠ top := fun e => hnc (e ▸ htop)
      have hk : i < top ∨ ∃ j ∈ h.stored, top < j := by
        by_cases hlt : i < top
        · exact Or.inl hlt
        · exact Or.inr ⟨i, hh, by omega⟩
      exact (holeIn_raised _ _ _).mpr (dialogTopAll_keep h m cf false top hsp hk (x.ghost i hh hun hnc hnu hncl sp hsp hspi))
    · exact absurd htop hnc

/-- A space seeded: one hole over every id of a space no store touched. -/
theorem XOk.seedIn (x : XOk m cur mk un cl h) (sp' : Space) : XOk m cur mk un cl (h.seedIn sp') := by
  have hme := seedIn_mainEq h sp'
  refine ⟨fun hsy sp hsp i hc hmk hspi hns => ?_, fun i hs hun hnc hnu hncl sp hsp hspi => ?_⟩
  · rw [hme.synced] at hsy; rw [hme.stored] at hns
    exact (holeIn_seedIn h sp' sp i).mpr (x.conf hsy sp hsp i hc hmk hspi hns)
  · rw [hme.stored] at hs; rw [hme.unverified] at hnu
    exact (holeIn_seedIn h sp' sp i).mpr (x.ghost i hs hun hnc hnu hncl sp hsp hspi)

/-- A revalidation of a chat with nothing unverified: it deletes only ids the server lacks, and stores page ids the
server has or that an entry above the stored pts touches. -/
theorem XOk.validate (x : XOk m cur mk un cl h) {page gone found : List Nat} (hgone : ∀ i, cur i → i ∉ gone)
    (hpage : ∀ i ∈ page, i ∉ h.stored → cur i ∨ ¬ un i) (hu : h.unverified = []) :
    XOk m cur mk un cl (validateStoreAll m h page gone found).raised := by
  have hme := validateStoreAll_mainEq m h page gone found
  have hst : ∀ j, j ∈ (validateStoreAll m h page gone found).raised.stored ↔
      (j ∈ h.stored ∧ j ∉ gone) ∨ (j ∈ page ∧ j ∉ h.stored) := fun j => by
    rw [raised_stored, hme.stored]; simp [validateStore]
  refine ⟨fun hsy sp hsp i hc hmk hspi hns => ?_, fun i hs hun hnc _ hncl sp hsp hspi => ?_⟩
  · have h0 : h.synced = none := by
      have := raised_synced_none hsy; rw [hme.synced] at this; exact this
    have hnh : i ∉ h.stored := fun h' => hns ((hst i).mpr (Or.inl ⟨h', hgone i hc⟩))
    exact (holeIn_raised _ _ _).mpr (validateStoreAll_holeIn m h page gone found (x.conf h0 sp hsp i hc hmk hspi hnh))
  · rcases (hst i).mp hs with ⟨hh, _⟩ | ⟨hp, hh⟩
    · exact (holeIn_raised _ _ _).mpr (validateStoreAll_holeIn m h page gone found
        (x.ghost i hh hun hnc (by rw [hu]; exact List.not_mem_nil) hncl sp hsp hspi))
    · rcases hpage i hp hh with h1 | h1
      · exact absurd h1 hnc
      · exact absurd hun h1

/-- A confirming chat's fill commit (no fill to the top, no fill mark), whatever it re-holes: an id it closes is stored
or on its page, a ghost it closes the confirmation found gone. -/
theorem XOk.fresh (hsub : ThreadTagSub m) (hmain : ∀ i, Space.main ∈ m i) (x : XOk m cur mk un cl h)
    (hu : h.unverified = []) {spf : Space} {page gone answer : List Nat} {closed J : Nat × Nat} {n₀ : Nat}
    (hgone : ∀ i, cur i → i ∉ gone) (hpage : ∀ i ∈ page, i ∉ h.stored → cur i ∨ ¬ un i)
    (hconf : ∀ i, cur i → mk i → spf ∈ m i → closed.1 ≤ i → i ≤ closed.2 → i ∈ h.stored ∨ i ∈ page)
    (hghost : ∀ i ∈ h.stored, ¬ cur i → un i → ¬ cl i → spf ∈ m i → closed.1 ≤ i → i ≤ closed.2 → i ∈ gone) :
    XOk m cur mk un cl ((commitStoreIn m spf false h page gone answer closed n₀).reholeAfter spf false J closed []).raised := by
  generalize hY : commitStoreIn m spf false h page gone answer closed n₀ = Y
  have hst : ∀ i, i ∈ (Y.reholeAfter spf false J closed []).raised.stored ↔ i ∈ Y.stored := fun i => by
    rw [raised_stored, reholeAfter_stored]
  have hho : ∀ sp i, Y.holeIn sp i → (Y.reholeAfter spf false J closed []).raised.holeIn sp i := fun sp i h' =>
    (holeIn_raised _ _ _).mpr (reholeAfter_holeIn _ _ _ _ _ h')
  have hkeep := commitStoreIn_keeps m spf false h page gone answer closed n₀
  have hpg := commitStoreIn_page m spf false h page gone answer closed n₀
  have hkept := fun {i} => commitStoreIn_kept m spf false h page gone answer closed n₀ (i := i)
  have hsub' := (commitStoreIn_sub m spf false h page gone answer closed n₀).1
  have hhole := fun {sp} (hsp : sp ≠ Space.main) {i} => commitStoreIn_conf_holeIn hsub hsp h page gone answer closed n₀
    (spf := spf) (i := i)
  rw [hY] at hkeep hpg hkept hsub' hhole
  refine ⟨fun hsy sp hsp i hc hmk hspi hns => ?_, fun i hs hun hnc _ hncl sp hsp hspi => ?_⟩
  · have h0 : h.synced = none := by
      have h1 := raised_synced_none hsy
      rw [reholeAfter_synced, ← hY] at h1
      exact commitStoreIn_synced_none m spf false h page gone answer closed n₀ h1
    rw [hst] at hns
    have hgi := hgone i hc
    have hnh : i ∉ h.stored := fun h' => hns (hkeep i h' hgi)
    refine hho sp i (hhole hsp hspi (hmain i) (fun hf ⟨h1, h2⟩ => ?_) (x.conf h0 sp hsp i hc hmk hspi hnh))
    rcases hconf i hc hmk hf h1 h2 with h3 | h3
    · exact hnh h3
    · exact hns (hpg i h3 hgi)
  · rw [hst] at hs
    have hng := (hkept hs).1
    by_cases hh : i ∈ h.stored
    · exact hho sp i (hhole hsp hspi (hmain i) (fun hf ⟨h1, h2⟩ => hng (hghost i hh hnc hun hncl hf h1 h2))
        (x.ghost i hh hun hnc (by rw [hu]; exact List.not_mem_nil) hncl sp hsp hspi))
    · rcases hsub' i hs with h1 | h1
      · exact absurd h1 hh
      · rcases hpage i h1 hh with h2 | h2
        · exact absurd h2 hnc
        · exact absurd hun h2

/-- A retag of a stored server id: the map changes at the id alone, the store gains holes. -/
theorem XOk.retag {m' : Nat → List Space} (x : XOk m cur mk un cl h) {id : Nat} (hid : id ∈ h.stored) (hcid : cur id)
    (hm : ∀ i, i ≠ id → m' i = m i) (w : HistoryWorld) (e : MsgSpaces) :
    XOk m' cur mk un cl (h.joinSpaces id (w.joinedBy id e)).raised := by
  have hme := joinSpaces_mainEq w h id e
  have hho : ∀ sp i, h.holeIn sp i → (h.joinSpaces id (w.joinedBy id e)).raised.holeIn sp i := fun sp i h' =>
    (holeIn_raised _ _ _).mpr (holeIn_addFanAllIn_of _ _ _ h')
  refine ⟨fun hsy sp hsp i hc hmk hspi hns => ?_, fun i hs hun hnc hnu hncl sp hsp hspi => ?_⟩
  · have h0 : h.synced = none := by
      have := raised_synced_none hsy; rw [hme.synced] at this; exact this
    rw [raised_stored, hme.stored] at hns
    have hne : i ≠ id := fun e => hns (e ▸ hid)
    rw [hm i hne] at hspi
    exact hho sp i (x.conf h0 sp hsp i hc hmk hspi hns)
  · rw [raised_stored, hme.stored] at hs
    rw [raised_unverified, hme.unverified] at hnu
    have hne : i ≠ id := fun e => hnc (e ▸ hcid)
    rw [hm i hne] at hspi
    exact hho sp i (x.ghost i hs hun hnc hnu hncl sp hsp hspi)

end Proofs
