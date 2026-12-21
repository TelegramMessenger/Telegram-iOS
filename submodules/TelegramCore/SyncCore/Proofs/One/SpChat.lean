import Proofs.One.SpStore
import Proofs.One.Records

/-!
P outside the main history of one chat of the one world (phase C4k), kept by every write the finer store makes from an M3
move: `SpOk m S h`, over the chat's server ids `S` and the spaces map `m`, is the standalone world's `POther` and
`MarkOk`. Each write's lemma reads what it needs of the main history from `ChatG` before and after it (R1 after it, the
anchor's clauses before it) and the log's order: ids made after the stored pts play the standalone world's owed ids.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- P outside the main history and the fill marks of one chat's history, over its server's ids `S`. -/
structure SpOk (m : Nat → List Space) (S : List Nat) (h : HStore) : Prop where
  p : POther m S h
  marks : MarkOk S h

variable {m : Nat → List Space} {S : List Nat} {log : List LogEntry} {cur mine cl cl' : Nat → Prop} {h t d : HStore}
  {P Q : Nat}

/-- R1 of a history `ChatG` holds of: a server id at or below the anchor is stored or under a main hole. -/
theorem ChatG.r1 (g : ChatG log cur mine cl P h) {i : Nat} (hc : cur i) (hpos : 0 < i) (hle : i ≤ h.anchor) :
    i ∈ h.stored ∨ h.hole i := by
  by_cases hm : MadeBy log P i
  · exact g.made i hc hm
  · rcases g.later i hc hm with h1 | h1 | ⟨_, h2⟩
    · exact .inl h1
    · exact .inr h1
    · cases hs : h.synced with
      | none => simp [HStore.anchor, hs] at hle; omega
      | some a => have := h2 a hs; simp [HStore.anchor, hs] at hle; omega

/-- Deleting ids none of `S` (`Dropped`): P and the marks stay. -/
theorem SpOk.drop (sp : SpOk m S d) {D : List Nat} (Dr : Dropped d t D) (hpos : ∀ i ∈ S, 0 < i)
    (hD : ∀ i ∈ S, i ∉ D) : SpOk m S t := by
  refine ⟨fun sp' hsp i hiS hspi hs hh => ?_, MarkOk.step sp.marks Dr.marks
    (fun i hiS h' => (Dr.stored i).mpr ⟨h', hD i hiS⟩) (fun i h' => Or.inl h')⟩
  have hs' : i ∉ d.stored := fun h' => hs ((Dr.stored i).mpr ⟨h', hD i hiS⟩)
  have hh' : ¬ d.holeIn sp' i := by rwa [holeIn_of_spaceHoles hsp Dr.spaceHoles] at hh
  have hp := (provenIn_lt_iff (hpos i hiS)).mp (sp.p sp' hsp i hiS hspi hs' hh')
  refine (provenIn_lt_iff (hpos i hiS)).mpr ⟨fun j hj hjs => hp.1 j ((Dr.stored j).mp hj).1 hjs, ?_, ?_⟩
  · have : t.anchor = d.anchor := by simp [HStore.anchor, Dr.synced]
    rw [this]; exact hp.2.1
  · rw [markIn_of_marks Dr.marks]; exact hp.2.2

/-- A batch written (`Writes`: in-order delivery by the map `m`, then deletions): P and the marks stay, the ids made
after the batch's pts above it as owed ids are. -/
theorem SpOk.writes (sp : SpOk m S h) (hshape : SpacesShape m) (hS : ∀ i, cur i ↔ i ∈ S) (L : ChatLog log cur mine)
    (g : ChatG log cur mine cl P h) (g' : ChatG log cur mine cl' Q t) {D : List Nat}
    (W : Writes m log cur mine P Q h t D) : SpOk m S t := by
  obtain ⟨xs, d, B, hd, Dr⟩ := W
  have hreal : ∀ i ∈ S, 1 ≤ i ∧ i ≤ topId := fun i hi => L.real i (L.curMade i ((hS i).mpr hi)).2
  have hpos : ∀ i ∈ S, 0 < i := fun i hi => (hreal i hi).1
  have htop : ∀ i ∈ S, i ≤ topId := fun i hi => (hreal i hi).2
  have hD : ∀ i ∈ S, i ∉ D := fun i hi hD => B.gone i hD ((hS i).mpr hi)
  refine SpOk.drop ?_ Dr hpos hD
  -- R1 of `d`, from R1 of `t` (the same anchor and main holes, fewer stored ids)
  have hr1 : ∀ i ∈ S, i ≤ d.anchor → i ∈ d.stored ∨ d.hole i := fun i hi hle => by
    have ha : t.anchor = d.anchor := by simp [HStore.anchor, Dr.synced]
    rcases g'.r1 ((hS i).mpr hi) (hpos i hi) (ha ▸ hle) with h1 | h1
    · exact .inl ((Dr.stored i).mp h1).1
    · exact .inr (by simpa [HStore.hole, Dr.holes] using h1)
  rcases hd with rfl | ⟨rfl, rfl⟩
  · have hmk : ((h.deliverAll m xs).raised).marks = h.marks := by simp
    have hmono : ∀ i, i ∈ h.stored → i ∈ ((h.deliverAll m xs).raised).stored := fun i h' => by
      rw [raised_stored]; exact deliverAll_stored_mem (.inl h')
    refine ⟨?_, MarkOk.step sp.marks hmk (fun i _ h' => hmono i h') (fun i h' => Or.inl h')⟩
    cases hlo : listMin xs with
    | none =>
      have hX : h.deliverAll m xs = h := by unfold HStore.deliverAll; rw [hlo]
      rw [hX] at hr1 ⊢
      exact POther.keep sp.p hpos (fun i h' => h') (fun i _ h' => h') (fun j h' => h') rfl rfl rfl hr1
    | some lo =>
      obtain ⟨hi, hhi⟩ := listMax_some_of_min hlo
      have hxs : ∀ i ∈ xs, MadeBy log Q i ∧ ¬ MadeBy log P i := fun i hx => ⟨(B.made i hx).2.1, (B.made i hx).2.2⟩
      have hmadeOf : ∀ i ∈ S, Made log i := fun i hi => (L.curMade i ((hS i).mpr hi)).2
      refine POther.deliverAllOwing (R := S.filter fun i => !createdAtOrBeforeB log Q i) hshape sp.p hpos htop
        rfl rfl rfl rfl hlo hhi ?_ ?_ hr1
      · intro i hi'
        obtain ⟨hiS, hn⟩ := List.mem_filter.mp hi'
        have hn' : ¬ MadeBy log Q i := by
          rw [← createdAtOrBeforeB_iff]; simpa using hn
        exact L.lt_of_made (hxs hi (listMax_mem hhi)).1 (hmadeOf i hiS) hn'
      · intro i hiS hnR hs
        have hQ : MadeBy log Q i := by
          rw [← createdAtOrBeforeB_iff]
          cases hb : createdAtOrBeforeB log Q i
          · exact absurd (List.mem_filter.mpr ⟨hiS, by simp [hb]⟩) hnR
          · rfl
        rcases B.all i ((hS i).mpr hiS) hQ with hP | hx
        · cases hsy : h.synced with
          | none =>
            exact .inr ⟨rfl, L.lt_of_made hP (hxs lo (listMin_mem hlo)).1.made (hxs lo (listMin_mem hlo)).2⟩
          | some a =>
            refine .inl ⟨a, rfl, Nat.le_of_not_lt fun hlt => hs ?_⟩
            exact deliverAll_stored_mem (.inl (g.anchored a hsy i ((hS i).mpr hiS) hlt hP))
        · exact absurd (deliverAll_stored_mem (.inr hx)) hs
  · exact sp

theorem markIn_lt_of {s : HStore} {N : Nat} (hpos : 0 < N) (h : ∀ e ∈ s.marks, e.2 < N) (sp : Space) :
    s.markIn sp < N := by
  unfold HStore.markIn
  split
  · exact markOf_lt hpos h _
  · exact hpos

/-- The server's log grew (new ids, deletions): P and the marks over the server's ids now. A new id was made after
every id the log made before, so above the stored ids, the anchor (at most an id the log made) and every fill mark
(below the log's next id, `MarksOk`). -/
theorem SpOk.extend {log₀ more : List LogEntry} {cur₀ mine₀ cl₀ : Nat → Prop} {S₀ : List Nat} {R : Nat}
    (sp : SpOk m S₀ h) (hS₀ : ∀ i, cur₀ i ↔ i ∈ S₀) (hS : ∀ i, cur i ↔ i ∈ S)
    (g : ChatG log₀ cur₀ mine₀ cl₀ P h) (L₀ : ChatLog log₀ cur₀ mine₀) (L : ChatLog log cur mine)
    (E : EarlierLog log₀ log more mine₀ mine R) (hmk : ∀ e ∈ h.marks, e.2 < nextIdOf log₀) : SpOk m S h := by
  have hnew : ∀ i ∈ S, i ∉ S₀ → ¬ MadeBy log R i ∧ Made log i ∧ 0 < i := fun i hi hn => by
    have hc := (hS i).mpr hi
    refine ⟨fun hm => hn ((hS₀ i).mp (E.was L₀ L hc hm)), (L.curMade i hc).2, ?_⟩
    exact (L.real i (L.curMade i hc).2).1
  have hbig : ∀ i ∈ S, i ∉ S₀ → nextIdOf log₀ ≤ i := fun i hi hn => by
    obtain ⟨hnb, hm, hpos⟩ := hnew i hi hn
    exact nextIdOf_le hpos fun j hj => L.lt_of_made (E.made hj) hm hnb
  refine ⟨fun sp' hsp i hiS hspi hs hh => ?_, MarkOk.step sp.marks rfl (fun i _ h' => h') fun i hiS => ?_⟩
  · by_cases h0 : i ∈ S₀
    · exact sp.p sp' hsp i h0 hspi hs hh
    obtain ⟨hnb, hm, hpos⟩ := hnew i hiS h0
    have hN := hbig i hiS h0
    refine (provenIn_lt_iff hpos).mpr ⟨fun j hj _ => L.lt_of_made (E.made (g.known j hj).2) hm hnb, ?_, ?_⟩
    · cases hsy : h.synced with
      | none => simp [HStore.anchor, hsy]; exact hpos
      | some a =>
        obtain ⟨n, hn, han⟩ := g.capped a hsy
        have : n < i := L.lt_of_made (E.made hn) hm hnb
        simp [HStore.anchor, hsy]; omega
    · exact Nat.lt_of_lt_of_le (markIn_lt_of (nextIdOf_spec log₀).1 hmk sp') hN
  · by_cases h0 : i ∈ S₀
    · exact .inl h0
    · exact .inr fun th => Nat.lt_of_lt_of_le (markOf_lt (nextIdOf_spec log₀).1 hmk th) (hbig i hiS h0)

/-! ### The account reset of a chat without fill marks

An account chat's history has no fill mark (only a channel thread's fill raises one), so the account reset's hole from 1
in every space leaves every id of every space but the main history under a hole of it, but a tag's above the top. -/

/-- Without fill marks, `addOthersEvery 1 topId` holes every real id in every space but the main history. -/
theorem holeIn_addOthersEvery_all {t : HStore} (hmk : t.marks = []) (hshape : SpacesShape m) {sp : Space} {i : Nat}
    (hsp : sp ≠ Space.main) (hspi : sp ∈ m i) (h1 : 1 ≤ i) (h2 : i ≤ topId) : (t.addOthersEvery 1 topId).holeIn sp i := by
  refine holeIn_addOthersEvery_cover _ ?_ h1 h2 h1 h2
  rcases hshape i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
  · exact absurd h0 hsp
  · exact .inl h0
  · exact .inr (.inl ⟨th, rfl, by simp [HStore.markOf, hmk]; omega⟩)
  · exact .inr (.inr ⟨th, hth⟩)

/-- A store with every id of every space but the main history under a hole of it: P holds. -/
theorem pOther_of_holed {X : HStore} (hall : ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → X.holeIn sp i) :
    POther m S X := fun sp hsp i hi hspi _ hh => absurd (hall sp hsp i hi hspi) hh

theorem markOk_nil {X : HStore} (hmk : X.marks = []) : MarkOk S X := fun th => .inl (by simp [HStore.markOf, hmk])

/-- The four account reset writes of a chat (`RChat.accountReset`): P, no fill mark. -/
theorem spOk_accountReset (hshape : SpacesShape m) (hmk : h.marks = []) (hreal : ∀ i ∈ S, 1 ≤ i ∧ i ≤ topId)
    {X : HStore}
    (hX : X = accountResetStoreAll m h [] ∨ (∃ top, X = accountResetStoreAll m h [top]) ∨
      (∃ top, X = accountResetPastStoreAll m h top) ∨ X = accountResetPastNoTopAll h) :
    SpOk m S X.raised ∧ X.raised.marks = [] := by
  have hXmk : X.marks = [] := by
    rcases hX with rfl | ⟨_, rfl⟩ | ⟨_, rfl⟩ | rfl <;> simp [hmk]
  refine ⟨⟨?_, markOk_nil (by simp [hXmk])⟩, by simp [hXmk]⟩
  have hA0 : ∀ (H : List (Nat × Nat)) (σ : Option Nat) (b : List Nat) sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i →
      (({ h with holes := H, synced := σ, behind := b } : HStore).addOthersEvery 1 topId).holeIn sp i :=
    fun H σ b sp hsp i hi hspi => holeIn_addOthersEvery_all (by simpa using hmk) hshape hsp hspi (hreal i hi).1 (hreal i hi).2
  rcases hX with rfl | ⟨top, rfl⟩ | ⟨top, rfl⟩ | rfl
  · refine pOther_of_holed fun sp hsp i hi hspi => (holeIn_raised _ _ _).mpr ?_
    unfold accountResetStoreAll; simp only [show listMax ([] : List Nat) = none from rfl]
    exact hA0 _ _ _ sp hsp i hi hspi
  · intro sp hsp i hi hspi hs hh
    rw [holeIn_raised] at hh
    rw [raised_stored] at hs
    have hmax : listMax [top] = some top := listMax_single top
    obtain ⟨hst, -, -, hsy, -⟩ := accountReset_some m h hmax
    have hi0 : 0 < i := (hreal i hi).1
    have hle : ∀ j ∈ (accountResetStoreAll m h [top]).stored, j ≤ top := fun j hj => ((hst j).mp hj).2
    -- held but for a tag above the top
    have hab : sp ∈ tagSpaces ∧ top < i := by
      have hs' := hs
      unfold accountResetStoreAll at hh hs'
      simp only [hmax] at hh hs'
      generalize hB : ({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none, behind := [] } :
        HStore).addOthersEvery 1 topId = A0 at hh hs'
      have h0 : A0.holeIn sp i := by rw [← hB]; exact hA0 _ _ _ sp hsp i hi hspi
      generalize hB1 : (if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top) = A1 at hh hs'
      have h1 : A1.holeIn sp i := by
        rw [← hB1]; split
        · exact h0
        · unfold HStore.storeOutAllFresh
          exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh top) (s := A0) hsp rfl i).mpr h0)
      rw [holeIn_removeTags] at hh
      by_cases hc : sp ∈ tagSpaces ∧ top ≤ i ∧ i ≤ topId
      · refine ⟨hc.1, Nat.lt_of_le_of_ne hc.2.1 fun he => hs ((hst i).mpr ⟨.inr he.symm, by omega⟩)⟩
      · refine (hh ⟨(holeIn_of_spaceHoles hsp ?_ i).mpr h1, hc⟩).elim
        rfl
    refine (provenIn_lt_iff hi0).mpr ⟨fun j hj _ => ?_, ?_, by rw [markIn_tag _ hab.1]; exact hi0⟩
    · rw [raised_stored] at hj; have := hle j hj; omega
    · cases hr : (accountResetStoreAll m h [top]).raised.synced with
      | none => simp [HStore.anchor, hr]; exact hi0
      | some a =>
        simp only [HStore.anchor, hr, Option.getD_some]
        rcases raised_anchor_cases _ hr with e | e | ⟨_, n, hn, hlt⟩
        · rw [hsy] at e; cases e; exact hab.2
        · have := hle a e; omega
        · have := hle n hn; omega
  · refine pOther_of_holed fun sp hsp i hi hspi => (holeIn_raised _ _ _).mpr ?_
    unfold accountResetPastStoreAll; dsimp only
    generalize hB : ({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none } :
      HStore).addOthersEvery 1 topId = A0
    have h0 : A0.holeIn sp i := by rw [← hB]; exact hA0 _ _ _ sp hsp i hi hspi
    refine (holeIn_of_spaceHoles (s := if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top)
      hsp rfl i).mpr ?_
    split
    · exact h0
    · unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh top) (s := A0) hsp rfl i).mpr h0)
  · refine pOther_of_holed fun sp hsp i hi hspi => (holeIn_raised _ _ _).mpr ?_
    unfold accountResetPastNoTopAll; dsimp only
    generalize hB : ({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none } :
      HStore).addOthersEvery 1 topId = A0
    have h0 : A0.holeIn sp i := by rw [← hB]; exact hA0 _ _ _ sp hsp i hi hspi
    exact (holeIn_of_spaceHoles (s := A0) hsp rfl i).mpr h0

end Proofs
