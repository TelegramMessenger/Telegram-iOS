import Proofs.History.Spaces
import Proofs.One.Stored

/-!
P outside the main history, store by store, for the one world (phase C4k): the standalone world's lemmas
(`Proofs/History/Spaces.lean`) read `HInv` and `AnchorOk` of a history world, which the one world has only at a terminal
world; these take what they read of them as hypotheses, so `ChatG` and the server's log can give them.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- In-order delivery of a batch `xs` with ids `R` still owed above it (made after the batch's pts): every id of `S`
neither stored nor held in a space afterwards is above what the space proves. `SpacesOk.deliverOwed`'s argument. -/
theorem POther.deliverAllOwing {m : Nat → List Space} {S R : List Nat} {s s₀ : HStore} (hshape : SpacesShape m)
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId)
    (hst0 : s₀.stored = s.stored) (hsy0 : s₀.synced = s.synced) (hsh0 : s₀.spaceHoles = s.spaceHoles)
    (hmk0 : s₀.marks = s.marks) {xs : List Nat} {lo hi : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi) (hR : ∀ i ∈ R, hi < i)
    (hbelow : ∀ i ∈ S, i ∉ R → i ∉ (s₀.deliverAll m xs).stored →
      (∃ a, s.synced = some a ∧ i ≤ a) ∨ (s.synced = none ∧ i < lo))
    (hr1 : ∀ i ∈ S, i ≤ (s₀.deliverAll m xs).raised.anchor →
      i ∈ (s₀.deliverAll m xs).raised.stored ∨ (s₀.deliverAll m xs).raised.hole i) :
    POther m S (s₀.deliverAll m xs).raised := by
  have hcov := cover_deliverAllOwing (R := R) (s₀ := s₀) hshape h hpos htop hst0 hsy0 hsh0 hmk0 hlo hhi hbelow
    (r1_unraised hr1)
  have hme := deliverAll_mainEq s₀ m xs
  have hXst : ∀ j, j ∈ (s₀.deliverAll m xs).stored ↔ j ∈ s.stored ∨ j ∈ xs := fun j => by
    rw [hme.stored, deliverInOrder_stored]; simp only [hst0]
  have hXa : (s₀.deliverAll m xs).anchor = max s.anchor hi := by
    rw [hme.anchor]; simp only [HStore.anchor, deliverInOrder_synced hlo hhi, Option.getD_some, hsy0]
  have hXmk : (s₀.deliverAll m xs).marks = s.marks := by
    unfold HStore.deliverAll; rw [hlo, hhi]; simp [hmk0]
  refine POther.raisedOf hpos hr1 (fun sp hsp i hiS hspi hs hh => ?_)
  by_cases hRi : i ∉ R
  · exact absurd (hcov sp hsp i hiS hspi hRi hs) hh
  replace hRi : i ∈ R := Classical.not_not.mp hRi
  have hbi : hi < i := hR i hRi
  have hs0 : i ∉ s.stored := fun h' => hs ((hXst i).mpr (Or.inl h'))
  have hmkIn : (s₀.deliverAll m xs).markIn sp = s.markIn sp :=
    markIn_of_marks (s := s) (t := s₀.deliverAll m xs) hXmk sp
  by_cases hh0 : s.holeIn sp i
  · have hE : ((s₀.deliverInOrder xs).deliverOthers m xs s₀.synced lo hi).holeIn sp i :=
      holeIn_deliverOthers_gt hbi ((holeIn_of_spaceHoles hsp (deliverInOrder_spaceHoles s₀ xs) i).mpr
        ((holeIn_of_spaceHoles hsp hsh0 i).mpr hh0))
    have hXd : s₀.deliverAll m xs =
        ((s₀.deliverInOrder xs).deliverOthers m xs s₀.synced lo hi).clearTagsAboveIf (s₀.clearsAbove hi) hi := by
      unfold HStore.deliverAll; rw [hlo, hhi]
    rw [hXd] at hh
    unfold HStore.clearTagsAboveIf at hh
    split at hh
    · rename_i hcl
      unfold HStore.clearTagsAbove at hh
      split at hh
      · rename_i hall
        rw [holeIn_removeTags] at hh
        have htag : sp ∈ tagSpaces := Classical.byContradiction fun hnt => hh ⟨hE, fun ⟨ht, _⟩ => hnt ht⟩
        have hall' : ∀ j ∈ (s₀.deliverAll m xs).stored, j ≤ hi := fun j hj => by
          rw [hXd] at hj
          have := List.all_eq_true.mp hall j (by
            unfold HStore.clearTagsAboveIf at hj; rw [if_pos hcl] at hj
            unfold HStore.clearTagsAbove at hj; rw [if_pos hall] at hj
            rwa [(removeTags_mainEq _ _ _).stored] at hj)
          simpa using this
        have hanc : s.anchor ≤ hi := by
          unfold HStore.clearsAbove at hcl
          cases hsy : s.synced with
          | none => simp [HStore.anchor, hsy]
          | some a =>
            have : s₀.synced = some a := hsy0.trans hsy
            rw [this] at hcl; simp at hcl
            simp [HStore.anchor, hsy]; omega
        refine ⟨fun j hj _ => by have := hall' j hj; omega, by rw [hXa]; omega, ?_⟩
        rw [markIn_tag _ htag]; exact hpos i hiS
      · exact absurd hE hh
    · exact absurd hE hh
  · have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 hh0)
    refine ⟨fun j hj hjs => ?_, ?_, by rw [hmkIn]; exact hp.2.2⟩
    · rcases (hXst j).mp hj with hj | hj
      · exact hp.1 j hj hjs
      · have := listMax_ge hhi j hj; omega
    · rw [hXa]; have := hp.2.1; omega

/-! ### A too-long answer over ids other than the server's -/

theorem tooLongStore_n_stored (s : HStore) (xs : List Nat) (n : Nat) :
    (tooLongStore s xs n).stored = (tooLongBase s xs n).stored := by
  unfold tooLongStore; split <;> simp

theorem tooLongStore_n_synced (s : HStore) (xs : List Nat) (n : Nat) :
    (tooLongStore s xs n).synced = (tooLongBase s xs n).synced := by
  unfold tooLongStore; split <;> simp

theorem tooLongStore_n_spaceHoles (s : HStore) (xs : List Nat) (n : Nat) :
    (tooLongStore s xs n).spaceHoles = s.spaceHoles := by
  unfold tooLongStore; split <;> simp [tooLongBase]

/-- A too-long answer over the ids `xs`, every one stored (`xs.length ≤ n`), against the server's ids `S`, which may hold
ids the answer does not (older ones below its top, newer ones above it): P outside the main history after it. Below the
top an unstored id above the anchor is under the answer's hole in every space; one at or below the anchor was held
already; above the top P held and the answer stores nothing above it, raising the anchor to the top. -/
theorem POther.tooLongOver {m : Nat → List Space} {S xs : List Nat} {s : HStore} {n : Nat} (hshape : SpacesShape m)
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (hn : xs.length ≤ n)
    (hr1 : ∀ i ∈ S, i ≤ (tooLongStoreAll m s xs n).raised.anchor →
      i ∈ (tooLongStoreAll m s xs n).raised.stored ∨ (tooLongStoreAll m s xs n).raised.hole i) :
    POther m S (tooLongStoreAll m s xs n).raised := by
  refine POther.raisedOf hpos hr1 fun sp hsp i hiS hspi hs hh => ?_
  have hme := tooLongStoreAll_mainEq_n m s xs n
  have htake : xs.reverse.take n = xs.reverse :=
    List.take_of_length_le (by rw [List.length_reverse]; exact hn)
  have hstX : ∀ j, j ∈ (tooLongStoreAll m s xs n).stored ↔ j ∈ s.stored ∨ j ∈ xs := fun j => by
    rw [hme.stored, tooLongStore_n_stored]; simp only [tooLongBase, htake, List.mem_append, List.mem_filter,
      List.mem_reverse]
    constructor
    · rintro (h' | ⟨h', _⟩)
      · exact .inl h'
      · exact .inr h'
    · rintro (h' | h')
      · exact .inl h'
      · by_cases hj : j ∈ s.stored
        · exact .inl hj
        · exact .inr ⟨h', by simpa using hj⟩
  have hmk : (tooLongStoreAll m s xs n).marks = s.marks := tooLongStoreAll_marks_n m s xs n
  have hs0 : i ∉ s.stored := fun h' => hs ((hstX i).mpr (.inl h'))
  have hix : i ∉ xs := fun h' => hs ((hstX i).mpr (.inr h'))
  have hmkIn : (tooLongStoreAll m s xs n).markIn sp = s.markIn sp := markIn_of_marks hmk sp
  have hpos' := hpos i hiS
  -- the fold of R2's holes keeps every hole of `s`
  have hfold : ∀ sp i, sp ≠ Space.main → s.holeIn sp i →
      (((xs.reverse.take n).filter fun i => !s.stored.contains i).foldl
        (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
        (tooLongStore s xs n)).holeIn sp i := fun sp i hsp h' =>
    (holeIn_foldl_addFanAllIn _ _ _ _ _ sp i).mpr
      (.inl ((holeIn_of_spaceHoles hsp (tooLongStore_n_spaceHoles s xs n) i).mpr h'))
  cases ht : listMax xs with
  | none =>
    -- nothing stored, the anchor kept
    have hxs : xs = [] := listMax_none ht
    subst hxs
    have hXa : (tooLongStoreAll m s [] n).anchor = s.anchor := by
      rw [hme.anchor]; simp [HStore.anchor, tooLongStore_n_synced, tooLongBase, ht]
    by_cases h0 : s.holeIn sp i
    · refine absurd ?_ hh
      unfold tooLongStoreAll; dsimp only; simp only [ht]
      split
      · exact (holeIn_addIn _ _ _ _ _ _).mpr (.inl (holeIn_addOthersEvery_of _ _ _ (hfold sp i hsp h0)))
      · exact hfold sp i hsp h0
    · have hp := (provenIn_lt_iff hpos').mp (h sp hsp i hiS hspi hs0 h0)
      refine ⟨fun j hj hjs => ?_, by rw [hXa]; exact hp.2.1, by rw [hmkIn]; exact hp.2.2⟩
      rcases (hstX j).mp hj with hj | hj
      · exact hp.1 j hj hjs
      · cases hj
  | some t =>
    have htx : t ∈ xs := listMax_mem ht
    have hxt : ∀ j ∈ xs, j ≤ t := listMax_ge ht
    have hit : i ≠ t := fun e => hix (e ▸ htx)
    have hXa : (tooLongStoreAll m s xs n).anchor = max s.anchor t := by
      rw [hme.anchor]; simp [HStore.anchor, tooLongStore_n_synced, tooLongBase, ht]
    by_cases h0 : s.holeIn sp i
    · -- held before: kept, but a tag's clear above the top
      by_cases hlt : i < t
      · refine absurd ?_ hh
        unfold tooLongStoreAll; dsimp only; simp only [ht]
        split
        · exact (holeIn_addIn _ _ _ _ _ _).mpr (.inl (holeIn_addOthersEvery_of _ _ _
            (holeIn_clearTagsAboveIf_of (hfold sp i hsp h0) hlt)))
        · exact holeIn_clearTagsAboveIf_of (hfold sp i hsp h0) hlt
      have hgt : t < i := by omega
      -- not held now: a tag's clear took it, so nothing is stored above the top and the anchor was below it
      have hcl : sp ∈ tagSpaces ∧ s.anchor ≤ t ∧ ∀ j ∈ s.stored, j ≤ t := by
        have hf := hfold sp i hsp h0
        generalize hS1 : (((xs.reverse.take n).filter fun i => !s.stored.contains i).foldl
          (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
          (tooLongStore s xs n)) = s1 at hf
        have hs1st : ∀ j ∈ s.stored, j ∈ s1.stored := fun j hj => by
          rw [← hS1, foldl_field (·.stored) _ (fun t _ => addFanAllIn_field (·.stored)
            (fun t sp _ _ => withHolesIn_stored t sp _) t _ _ _) _ _, tooLongStore_n_stored]
          simp [tooLongBase, hj]
        have hC : (s1.clearTagsAboveIf (s.clearsAbove t) t).holeIn sp i → False := fun h2 => hh (by
          unfold tooLongStoreAll; dsimp only; simp only [ht]; rw [hS1]
          split
          · exact (holeIn_addIn _ _ _ _ _ _).mpr (.inl (holeIn_addOthersEvery_of _ _ _ h2))
          · exact h2)
        unfold HStore.clearTagsAboveIf at hC
        split at hC
        · rename_i hc
          unfold HStore.clearTagsAbove at hC
          split at hC
          · rename_i hall
            rw [holeIn_removeTags] at hC
            have htag : sp ∈ tagSpaces := Classical.byContradiction fun hnt => hC ⟨hf, fun ⟨h1, _⟩ => hnt h1⟩
            refine ⟨htag, ?_, fun j hj => by simpa using List.all_eq_true.mp hall j (hs1st j hj)⟩
            unfold HStore.clearsAbove at hc
            cases hsy : s.synced with
            | none => simp [HStore.anchor, hsy]
            | some a => rw [hsy] at hc; simp at hc; simp [HStore.anchor, hsy]; omega
          · exact (hC hf).elim
        · exact (hC hf).elim
      refine ⟨fun j hj _ => ?_, by rw [hXa]; have := hcl.2.1; omega, by rw [markIn_tag _ hcl.1]; exact hpos'⟩
      rcases (hstX j).mp hj with hj | hj
      · have := hcl.2.2 j hj; omega
      · have := hxt j hj; omega
    · have hp := (provenIn_lt_iff hpos').mp (h sp hsp i hiS hspi hs0 h0)
      by_cases hlt : i < t
      · -- below the top, above the anchor: under the answer's hole in every space
        refine absurd ?_ hh
        have hlo : (s.synced.map (· + 1)).getD 1 ≤ i := by
          have := hp.2.1
          cases hsy : s.synced with
          | none => simp; omega
          | some a => simp [HStore.anchor, hsy] at this; simp; omega
        have hho : tooLongHole s.synced xs = some ((s.synced.map (· + 1)).getD 1, min (t - 1) topId) := by
          unfold tooLongHole; simp only [ht, Option.map_some, Option.getD_some]
          split
          · rfl
          · have := htop i hiS; omega
        unfold tooLongStoreAll; dsimp only; simp only [ht, hho]
        refine (holeIn_addIn _ _ _ _ _ _).mpr (.inl (holeIn_addOthersEvery_cover _ ?_ hlo
          (by have := htop i hiS; omega) hpos' (htop i hiS)))
        rcases hshape i sp hspi with h0' | h0' | ⟨th, rfl⟩ | ⟨th, hth⟩
        · exact absurd h0' hsp
        · exact .inl h0'
        · refine .inr (.inl ⟨th, rfl, ?_⟩)
          have := hp.2.2; rw [markIn_thread] at this
          unfold HStore.markOf
          rw [clearTagsAboveIf_marks, foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _]
          unfold tooLongStore; split
          · rw [clearAboveIf_marks]; exact this
          · exact this
        · exact .inr (.inr ⟨th, hth⟩)
      · have hgt : t < i := by omega
        refine ⟨fun j hj hjs => ?_, by rw [hXa]; have := hp.2.1; omega, by rw [hmkIn]; exact hp.2.2⟩
        rcases (hstX j).mp hj with hj | hj
        · exact hp.1 j hj hjs
        · have := hxt j hj; omega

end Proofs
