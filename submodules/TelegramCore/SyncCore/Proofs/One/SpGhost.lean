import Proofs.One.SpAgrees
import Proofs.History.GhostsKept

/-!
An account chat's holes outside the main history before an anchor, and its ghosts under a hole of every space they lie
in (phase C4k): `XOk`, the standalone world's `ConfOk` and `GhostsIn` of a confirming chat over the one world's log at the
stored pts. A server id made by the stored pts that a chat without an anchor does not store lies under a hole of each of
its spaces but the main history; a stored id the server lacks, that no entry above the stored pts touches, neither
unverified nor a history-clear top, lies under a hole of each of its spaces but the main history. This module: the
store's writes an M3 move makes.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- An account chat's holes before an anchor and its ghosts, outside the main history: `mk` the ids made by the stored
pts, `un` the ids no entry above it touches, `cl` its history-clear tops. -/
structure XOk (m : Nat → List Space) (cur mk un cl : Nat → Prop) (h : HStore) : Prop where
  conf : h.synced = none → ∀ sp, sp ≠ Space.main → ∀ i, cur i → mk i → sp ∈ m i → i ∉ h.stored → h.holeIn sp i
  ghost : ∀ i ∈ h.stored, un i → ¬ cur i → i ∉ h.unverified → ¬ cl i → ∀ sp, sp ≠ Space.main → sp ∈ m i →
    h.holeIn sp i

variable {m : Nat → List Space} {log log₀ more : List LogEntry} {cur cur₀ mine mine₀ cl cl₀ : Nat → Prop}
  {h t d : HStore} {P Q R : Nat}

/-- A batch written (`Writes`): in-order delivery anchors a chat, and clears outside the main history only above the
anchor or the batch's newest, where no ghost is (`ChatOk.above`, the log's order). -/
theorem XOk.writes (x : XOk m cur (MadeBy log P) (StillAt log P) cl h) (L : ChatLog log cur mine)
    (g : ChatG log cur mine cl P h) {D : List Nat} (W : Writes m log cur mine P Q h t D) :
    XOk m cur (MadeBy log Q) (StillAt log Q) cl t := by
  obtain ⟨xs, d, B, hd, Dr⟩ := W
  have hd' : (d = (h.deliverAll m xs).raised ∧ xs ≠ []) ∨ (∀ i, i ∈ d.stored ↔ i ∈ h.stored) ∧ (d.synced = none → h.synced = none) ∧
      d.unverified = h.unverified ∧ d.spaceHoles = h.spaceHoles ∧ ∀ i, i ∉ xs := by
    rcases hd with rfl | ⟨rfl, rfl⟩
    · cases hlo : listMin xs with
      | none =>
        have hX : h.deliverAll m xs = h := by unfold HStore.deliverAll; rw [hlo]
        have hx := listMin_none hlo
        right; rw [hX]
        exact ⟨fun i => by rw [raised_stored], raised_synced_none, by rw [raised_unverified],
          by rw [raised_spaceHoles], fun i hi => by rw [hx] at hi; cases hi⟩
      | some lo => exact .inl ⟨rfl, fun hx => by rw [hx] at hlo; cases hlo⟩
    · exact .inr ⟨fun _ => Iff.rfl, id, rfl, rfl, fun _ h' => by cases h'⟩
  refine ⟨fun hn sp hsp i hc hm hspi hs => ?_, fun i hi hs hnc hnu hncl sp hsp hspi => ?_⟩
  · rw [Dr.synced] at hn
    have hiD : i ∉ D := fun h' => B.gone i h' hc
    have hds : i ∉ d.stored := fun h' => hs ((Dr.stored i).mpr ⟨h', hiD⟩)
    rw [holeIn_of_spaceHoles hsp Dr.spaceHoles]
    rcases hd' with ⟨rfl, hne⟩ | ⟨hst, hsy, -, hsh, hnx⟩
    · exfalso
      obtain ⟨lo, hlo⟩ : ∃ lo, listMin xs = some lo := by
        cases hl : listMin xs with
        | none => exact absurd (listMin_none hl) hne
        | some lo => exact ⟨lo, rfl⟩
      obtain ⟨hi, hhi⟩ := listMax_some_of_min hlo
      have := raised_synced_none hn
      rw [(deliverAll_mainEq h m xs).synced, deliverInOrder_synced hlo hhi] at this
      cases this
    · rw [holeIn_of_spaceHoles hsp hsh]
      have hP : MadeBy log P i := (B.all i hc hm).resolve_right (hnx i)
      exact x.conf (hsy hn) sp hsp i hc hP hspi fun h' => hds ((hst i).mpr h')
  · obtain ⟨hid, hiD⟩ := (Dr.stored i).mp hi
    have hnu' : i ∉ d.unverified := fun h' => hnu ((Dr.unverified i).mpr ⟨h', hiD⟩)
    rw [holeIn_of_spaceHoles hsp Dr.spaceHoles]
    have still : ∀ (hk : mine i ∧ Made log i), StillAt log P i := fun hk =>
      ((B.still L hk.1 hk.2 hs).resolve_right (fun h' => h'.elim hnc hiD))
    rcases hd' with ⟨rfl, -⟩ | ⟨hst, -, hun, hsh, -⟩
    · rw [raised_stored, (deliverAll_mainEq h m xs).stored, deliverInOrder_stored] at hid
      rw [raised_unverified, (deliverAll_mainEq h m xs).unverified, deliverInOrder_unverified] at hnu'
      rcases hid with hih | hix
      · have hsP := still (g.known i hih)
        have hold := x.ghost i hih hsP hnc hnu' hncl sp hsp hspi
        refine (holeIn_raised _ _ _).mpr (holeIn_deliverAll_keep hsp hold ?_ ?_)
        · intro a hsy
          refine Nat.le_of_not_lt fun hlt => ?_
          rcases g.above a hsy i hih hlt hsP with h' | h' | h'
          · exact hnu' h'
          · exact hnc h'
          · exact hncl h'
        · intro _ t' ht'
          have hx := B.made t' (listMax_mem ht')
          exact L.lt_of_made (madeBy_of_still (g.known i hih).2 hsP) hx.2.1.made hx.2.2
      · have hx := B.made i hix
        exact absurd (madeBy_of_still hx.2.1.made (still ⟨hx.1, hx.2.1.made⟩)) hx.2.2
    · have hih := (hst i).mp hid
      rw [holeIn_of_spaceHoles hsp hsh]
      exact x.ghost i hih (still (g.known i hih)) hnc (by rwa [hun] at hnu') hncl sp hsp hspi

/-- The server's log grew above the stored pts: new ids were made after it, a deletion above it leaves the id touched. -/
theorem XOk.extend (x : XOk m cur₀ (MadeBy log₀ P) (StillAt log₀ P) cl₀ h) (L₀ : ChatLog log₀ cur₀ mine₀)
    (L : ChatLog log cur mine) (E : EarlierLog log₀ log more mine₀ mine R) (hP : P ≤ R) (hcl : ∀ i, cl₀ i → cl i) :
    XOk m cur (MadeBy log P) (StillAt log P) cl h := by
  have made₀ : ∀ i, MadeBy log P i → MadeBy log₀ P i := fun i ⟨e, he, hp, hc⟩ => by
    rw [E.eq] at he
    rcases List.mem_append.mp he with he | he
    · exact ⟨e, he, hp, hc⟩
    · have := E.lt e he; omega
  refine ⟨fun hn sp hsp i hc hm hspi hs => ?_, fun i hi hs hnc hnu hncl sp hsp hspi => ?_⟩
  · exact x.conf hn sp hsp i (E.was L₀ L hc (hm.mono hP)) (made₀ i hm) hspi hs
  · refine x.ghost i hi (fun e he hp => hs e (E.eq ▸ List.mem_append_left _ he) hp) (fun hc => hnc ?_) hnu
      (fun h' => hncl (hcl i h')) sp hsp hspi
    exact E.cur_now L₀ L hc (hs.mono hP)

/-- The account reset's four writes hole every real id of every space but the main history, a tag's from the top up
aside in the listed form. -/
theorem reset_holed (hshape : SpacesShape m) (hmk : h.marks = []) {X : HStore}
    {sp : Space} (hsp : sp ≠ Space.main) {i : Nat} (hspi : sp ∈ m i) (h1 : 1 ≤ i) (h2 : i ≤ topId)
    (hX : X = accountResetStoreAll m h [] ∨ (∃ top, X = accountResetStoreAll m h [top] ∧ ¬ (sp ∈ tagSpaces ∧ top ≤ i)) ∨
      (∃ top, X = accountResetPastStoreAll m h top) ∨ X = accountResetPastNoTopAll h) : X.raised.holeIn sp i := by
  have hA0 : ∀ (H : List (Nat × Nat)) (σ : Option Nat) (b : List Nat),
      (({ h with holes := H, synced := σ, behind := b } : HStore).addOthersEvery 1 topId).holeIn sp i :=
    fun H σ b => holeIn_addOthersEvery_all (by simpa using hmk) hshape hsp hspi h1 h2
  rw [holeIn_raised]
  rcases hX with rfl | ⟨top, rfl, hc⟩ | ⟨top, rfl⟩ | rfl
  · unfold accountResetStoreAll; simp only [show listMax ([] : List Nat) = none from rfl]
    exact hA0 _ _ _
  · have hmax : listMax [top] = some top := listMax_single top
    unfold accountResetStoreAll
    simp only [hmax]
    generalize hB : ({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none, behind := [] } :
      HStore).addOthersEvery 1 topId = A0
    have h0 : A0.holeIn sp i := by rw [← hB]; exact hA0 _ _ _
    generalize hB1 : (if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top) = A1
    have hA1 : A1.holeIn sp i := by
      rw [← hB1]; split
      · exact h0
      · unfold HStore.storeOutAllFresh
        exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh top) (s := A0) hsp rfl i).mpr h0)
    rw [holeIn_removeTags]
    exact ⟨(holeIn_of_spaceHoles (t := { A1 with stored := A1.stored.filter (· ≤ top), unverified := A1.unverified.filter (· ≤ top), holes := subtractRange A1.holes top topId, synced := some top }) (s := A1) hsp rfl i).mpr hA1,
      fun hc' => hc ⟨hc'.1, hc'.2.1⟩⟩
  · unfold accountResetPastStoreAll; dsimp only
    generalize hB : ({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none } :
      HStore).addOthersEvery 1 topId = A0
    have h0 : A0.holeIn sp i := by rw [← hB]; exact hA0 _ _ _
    refine (holeIn_of_spaceHoles (s := if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top)
      hsp rfl i).mpr ?_
    split
    · exact h0
    · unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh top) (s := A0) hsp rfl i).mpr h0)
  · unfold accountResetPastNoTopAll; dsimp only
    generalize hB : ({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none } :
      HStore).addOthersEvery 1 topId = A0
    have h0 : A0.holeIn sp i := by rw [← hB]; exact hA0 _ _ _
    exact (holeIn_of_spaceHoles (s := A0) hsp rfl i).mpr h0

/-- The listed reset's top is under no hole of the main history. -/
theorem accountReset_top_not_hole (m : Nat → List Space) (h : HStore) {top : Nat} (ht : top ≤ topId) :
    ¬ (accountResetStoreAll m h [top]).hole top := by
  intro hh
  unfold accountResetStoreAll at hh
  simp only [listMax_single] at hh
  rw [HStore.hole, (removeTags_mainEq _ top topId).holes] at hh
  exact ((inHole_subtract _ _ _ _).mp hh).2 ⟨Nat.le_refl _, ht⟩

/-- The account reset's four writes of a chat without fill marks: everything holed outside the main history, but a
tag's from a listed top up, where the anchor is and the top is unverified, the server's or a history-clear top. -/
theorem xOk_reset {mk un : Nat → Prop} (hshape : SpacesShape m) (hmk : h.marks = []) {X : HStore}
    (hreal : ∀ i, cur i ∨ i ∈ X.stored → 1 ≤ i ∧ i ≤ topId)
    (hX : X = accountResetStoreAll m h [] ∨
      (∃ top, X = accountResetStoreAll m h [top] ∧ (un top → top ∈ X.unverified ∨ cur top ∨ cl top)) ∨
      (∃ top, X = accountResetPastStoreAll m h top) ∨ X = accountResetPastNoTopAll h) :
    XOk m cur mk un cl X.raised := by
  rcases hX with e | ⟨top, rfl, hun⟩ | e | e
  · exact ⟨fun _ sp hsp i hc _ hspi _ => let hr := hreal i (.inl hc); reset_holed hshape hmk hsp hspi hr.1 hr.2 (.inl e),
      fun i hi _ _ _ _ sp hsp hspi => let hr := hreal i (.inr (by rwa [raised_stored] at hi));
        reset_holed hshape hmk hsp hspi hr.1 hr.2 (.inl e)⟩
  · obtain ⟨hs, -, -, hsy, -⟩ := accountReset_some m h (listMax_single top)
    refine ⟨fun hn => ?_, fun i hi hu hnc hnu hncl sp hsp hspi => ?_⟩
    · have := raised_synced_none hn; rw [hsy] at this; cases this
    · rw [raised_stored] at hi
      have hr := hreal i (.inr hi)
      have h2 := ((hs i).mp hi).2
      refine reset_holed hshape hmk hsp hspi hr.1 hr.2 (.inr (.inl ⟨top, rfl, fun hc => ?_⟩))
      have he : i = top := Nat.le_antisymm h2 hc.2
      subst he
      rcases hun hu with h' | h' | h'
      · exact hnu (by rwa [raised_unverified])
      · exact hnc h'
      · exact hncl h'
  · exact ⟨fun _ sp hsp i hc _ hspi _ => let hr := hreal i (.inl hc);
        reset_holed hshape hmk hsp hspi hr.1 hr.2 (.inr (.inr (.inl e))),
      fun i hi _ _ _ _ sp hsp hspi => let hr := hreal i (.inr (by rwa [raised_stored] at hi));
        reset_holed hshape hmk hsp hspi hr.1 hr.2 (.inr (.inr (.inl e)))⟩
  · exact ⟨fun _ sp hsp i hc _ hspi _ => let hr := hreal i (.inl hc);
        reset_holed hshape hmk hsp hspi hr.1 hr.2 (.inr (.inr (.inr e))),
      fun i hi _ _ _ _ sp hsp hspi => let hr := hreal i (.inr (by rwa [raised_stored] at hi));
        reset_holed hshape hmk hsp hspi hr.1 hr.2 (.inr (.inr (.inr e)))⟩

end Proofs
