import Proofs.One.HistRecords

/-!
A chat-list page's dialog top in the one world (phase C4e, H7): history's `dialogTop` move without a channel state
(`HChoice.ofMachine`), the chat's server top stored by `HStore.dialogTopAll`. It writes one chat of the projection and
keeps of it G (`ChatG`) and what the app heard deleted (`CommitShape`, nothing settled), so it is a `OneWrite`.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- A dialog top without a channel state: an anchor stays; a chat without one takes the top only where nothing is stored
above it. -/
theorem dialogTopMain_synced_noState (s : HStore) (cf : Bool) (top : Nat) :
    (∀ a, s.synced = some a → (s.dialogTopMain cf false top).synced = some a) ∧
    (s.synced = none → (s.dialogTopMain cf false top).synced = none ∨
      ((s.dialogTopMain cf false top).synced = some top ∧ ∀ j ∈ s.stored, j ≤ top)) := by
  obtain ⟨y1, y2⟩ := dialogTopMain_synced s cf false top
  constructor
  · intro a ha
    rcases y1 a ha with h | ⟨h, hat, hcf⟩
    · exact h
    · -- a channel's raise below the top needs a new state
      exfalso
      unfold HStore.dialogTopMain at h
      dsimp only at h
      revert h
      generalize hB1 : (if s.stored.contains top = true then s else s.storeOutFresh top) = B1
      have f1y : B1.synced = s.synced := by rw [← hB1]; split <;> rfl
      generalize hB2 : B1.clearAboveIf (s.clearsAbove top) top = B2
      have f2y : B2.synced = some a := by rw [← hB2]; simp [f1y, ha]
      have hn : B2.topTakesAnchor cf false top = false := by
        unfold HStore.topTakesAnchor; rw [f2y]; simp
      simp only [hn, Bool.false_eq_true, ↓reduceIte]
      intro h
      split at h
      · split at h <;> (simp only [f2y, Option.some.injEq] at h; omega)
      · simp only [f2y, Option.some.injEq] at h; omega
  · intro hn
    rcases y2 hn with h | ⟨h, hno⟩
    · exact .inl h
    · right
      refine ⟨h, fun j hj => Nat.le_of_not_lt fun hlt => ?_⟩
      -- without a state only a confirming chat takes the top
      unfold HStore.dialogTopMain at h
      dsimp only at h
      revert h
      generalize hB1 : (if s.stored.contains top = true then s else s.storeOutFresh top) = B1
      have f1y : B1.synced = s.synced := by rw [← hB1]; split <;> rfl
      have f1s : ∀ i, i ∈ s.stored → i ∈ B1.stored := fun i hi => by
        rw [← hB1]; split
        · exact hi
        · simp [HStore.storeOutFresh, hi]
      generalize hB2 : B1.clearAboveIf (s.clearsAbove top) top = B2
      have f2y : B2.synced = none := by rw [← hB2]; simp [f1y, hn]
      have f2s : B2.stored = B1.stored := by rw [← hB2]; simp
      have hany : B2.stored.any (top < ·) = true := by
        rw [f2s]; simp only [List.any_eq_true, decide_eq_true_eq]; exact ⟨j, f1s j hj, hlt⟩
      have hno' : B2.topTakesAnchor cf false top = false := by
        unfold HStore.topTakesAnchor; rw [f2y]
        cases cf
        · rfl
        · simp [hany]
      simp only [hno', Bool.false_eq_true, ↓reduceIte]
      intro h
      split at h
      · split at h <;> simp [f2y] at h
      · simp [f2y] at h

variable {cur mk un cl kn cap : Nat → Prop} {h : HStore}

/-- A dialog top of the server's newest id `top`, without a channel state, keeps the clauses. -/
theorem ChatOk.dialogTopMain (ok : ChatOk cur mk un cl kn cap h) (cf : Bool) {top : Nat} (hcur : cur top)
    (hle : ∀ i, cur i → i ≤ top) (hpos : ∀ i, cur i → 1 ≤ i) (hkt : kn top) (hkc : ∀ i, kn i → cap i) :
    ChatOk cur mk un cl kn cap (h.dialogTopMain cf false top) := by
  obtain ⟨hs, hu, _, hkeep, hr2⟩ := dialogTopMain_facts h cf false top
  obtain ⟨y1, y2⟩ := dialogTopMain_synced_noState h cf top
  -- the anchor after: the old one, or the top over a chat that had none and stores nothing above it
  have hy : ∀ a, (h.dialogTopMain cf false top).synced = some a →
      h.synced = some a ∨ (a = top ∧ h.synced = none ∧ ∀ j ∈ h.stored, j ≤ top) := by
    intro a ha
    cases hsn : h.synced with
    | some b => rw [y1 b hsn] at ha; exact .inl ha
    | none =>
      rcases y2 hsn with h0 | ⟨h0, hno⟩
      · rw [h0] at ha; cases ha
      · rw [h0] at ha; simp only [Option.some.injEq] at ha; exact .inr ⟨ha.symm, rfl, hno⟩
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro i hc hm
    rcases ok.made i hc hm with h1 | h1
    · exact .inl ((hs i).mpr (.inl h1))
    · by_cases hlt : i < top
      · exact .inr (hkeep i h1 (.inl hlt))
      · exact .inl ((hs i).mpr (.inr (Nat.le_antisymm (hle i hc) (Nat.le_of_not_lt hlt))))
  · intro i hc hm
    by_cases he : i = top
    · exact .inl ((hs i).mpr (.inr he))
    have hlt : i < top := Nat.lt_of_le_of_ne (hle i hc) he
    rcases ok.later i hc hm with h1 | h1 | ⟨hab, han⟩
    · exact .inl ((hs i).mpr (.inl h1))
    · exact .inr (.inl (hkeep i h1 (.inl hlt)))
    · have hnt : top ∉ h.stored := fun ht => absurd (hab top ht) (by omega)
      refine .inr (.inl (hr2 hnt i ?_ (by omega)))
      unfold HStore.anchor
      cases hsn : h.synced with
      | none => simpa using hpos i hc
      | some a => have := han a hsn; simp only [Option.getD_some]; omega
  · intro i hi hun
    rcases (hs i).mp hi with hi | rfl
    · rcases ok.ghost i hi hun with h1 | h1 | h1 | h1
      · exact .inl (hu ▸ h1)
      · exact .inr (.inl h1)
      · exact .inr (.inr (.inl h1))
      · by_cases hlt : i < top
        · exact .inr (.inr (.inr (hkeep i h1 (.inl hlt))))
        · by_cases he : i = top
          · subst he; exact .inr (.inl hcur)
          · exact .inr (.inr (.inr (hkeep i h1 (.inr ⟨i, hi, by omega⟩))))
    · exact .inr (.inl hcur)
  · intro a ha i hc hl hm
    rcases hy a ha with h1 | ⟨rfl, _, _⟩
    · exact (hs i).mpr (.inl (ok.anchored a h1 i hc hl hm))
    · exact absurd (hle i hc) (by omega)
  · intro a ha i hi hl hun
    rw [hu]
    rcases hy a ha with h1 | ⟨rfl, _, hno⟩
    · rcases (hs i).mp hi with hi | rfl
      · exact ok.above a h1 i hi hl hun
      · exact .inr (.inl hcur)
    · rcases (hs i).mp hi with hi | rfl
      · exact absurd (hno i hi) (by omega)
      · omega
  · intro i hi
    rcases (hs i).mp hi with hi | rfl
    · exact ok.known i hi
    · exact hkt
  · intro a ha
    rcases hy a ha with h1 | ⟨rfl, _, _⟩
    · exact ok.capped a h1
    · exact ⟨a, hkc a hkt, Nat.le_refl _⟩
  · intro a ha hc
    rcases hy a ha with h1 | ⟨rfl, _, _⟩
    · exact (hs a).mpr (.inl (ok.top a h1 hc))
    · exact (hs a).mpr (.inr rfl)

/-- The store a dialog top writes, raised: the clauses kept. -/
theorem ChatOk.dialogTopAll (ok : ChatOk cur mk un cl kn cap h) (m : Nat → List Space) (cf : Bool) {top : Nat}
    (hcur : cur top) (hle : ∀ i, cur i → i ≤ top) (hpos : ∀ i, cur i → 1 ≤ i) (hkt : kn top)
    (hkc : ∀ i, kn i → cap i) :
    ChatOk cur mk un cl kn cap (h.dialogTopAll m cf false top).raised :=
  ((ok.dialogTopMain cf hcur hle hpos hkt hkc).congr (dialogTopAll_mainEq h m cf false top)).raised hkc

/-- A dialog top settles nothing: it stores only the top, which the server has, keeps every stored id and its anchor. -/
theorem commitShape_dialogTop {log : List LogEntry} {cur heard : Nat → Prop} {P : Nat} (m : Nat → List Space)
    (cf : Bool) {top : Nat} (hcur : cur top) :
    CommitShape log cur heard (fun _ => False) P h (h.dialogTopAll m cf false top).raised := by
  have e := dialogTopAll_mainEq h m cf false top
  obtain ⟨hs, hu, _, _, _⟩ := dialogTopMain_facts h cf false top
  obtain ⟨y1, _⟩ := dialogTopMain_synced_noState h cf top
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro i hi hn
    rw [raised_stored, e.stored] at hi
    rcases (hs i).mp hi with hi | rfl
    · exact absurd hi hn
    · exact ⟨fun _ => hcur, fun _ => .inl hcur⟩
  · intro i _ hi; rw [raised_stored, e.stored]; exact (hs i).mpr (.inl hi)
  · intro i _ _ hu1 hu2
    rw [raised_unverified, e.unverified, hu] at hu2; exact absurd hu1 hu2
  · intro h0
    have h1 := raised_synced_none h0
    rw [e.synced] at h1
    cases hsn : h.synced with
    | none => rfl
    | some a => rw [y1 a hsn] at h1; cases h1

theorem dialogTop_unverified (m : Nat → List Space) (cf : Bool) (top : Nat) :
    (h.dialogTopAll m cf false top).raised.unverified = h.unverified := by
  rw [raised_unverified, (dialogTopAll_mainEq h m cf false top).unverified, (dialogTopMain_facts h cf false top).2.1]

end Proofs
