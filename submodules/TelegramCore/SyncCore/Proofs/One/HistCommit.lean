import Proofs.One.ChatCommit

/-!
What a fill's commit leaves of one chat besides G (phase C4b.3b-2): its other records (no new ghost, nothing of the
server's lost), the heard fact (a stored id the app heard deleted and nothing above the stored pts touches is the
server's or a cleared top), a channel's `marked`. One shape covers the three commits: every new id is the server's when
heard and the server's or unverified when untouched; an id it settles is the server's or heard.
-/

namespace Proofs

open Model SyncCore SyncCore.History

variable {log : List LogEntry} {cur mine cl heard : Nat → Prop} {P : Nat} {h t : HStore} {sm : Nat → List Space}

/-- A stored id heard deleted that nothing above the stored pts touches is the server's or a cleared top. -/
def HeardFact (log : List LogEntry) (cur cl heard : Nat → Prop) (P : Nat) (h : HStore) : Prop :=
  ∀ i ∈ h.stored, heard i → StillAt log P i → cur i ∨ cl i

/-- The same of an unverified id of `sel`: what a revalidation settles, `sel` its page's and found ids. -/
def HeardFactU (log : List LogEntry) (cur cl heard : Nat → Prop) (P : Nat) (h : HStore) (sel : Nat → Prop) : Prop :=
  ∀ i ∈ h.stored, i ∈ h.unverified → sel i → heard i → StillAt log P i → cur i ∨ cl i

/-- What a commit's store `t` is of `h`, `sel` the ids it may settle. -/
structure CommitShape (log : List LogEntry) (cur heard sel : Nat → Prop) (P : Nat) (h t : HStore) : Prop where
  fresh : ∀ i ∈ t.stored, i ∉ h.stored → (heard i → cur i) ∧ (StillAt log P i → cur i ∨ i ∈ t.unverified)
  keep : ∀ i, cur i → i ∈ h.stored → i ∈ t.stored
  settled : ∀ i ∈ h.stored, i ∈ t.stored → i ∈ h.unverified → i ∉ t.unverified → StillAt log P i →
    cur i ∨ (heard i ∧ sel i)
  synced : t.synced = none → h.synced = none

theorem CommitShape.heardFact {sel : Nat → Prop} (S : CommitShape log cur heard sel P h t) (H : HeardFact log cur cl heard P h) :
    HeardFact log cur cl heard P t := by
  intro i hi hh hs
  by_cases h0 : i ∈ h.stored
  · exact H i h0 hh hs
  · exact .inl ((S.fresh i hi h0).1 hh)

theorem CommitShape.ghost {sel : Nat → Prop} (S : CommitShape log cur heard sel P h t)
    (H : HeardFactU log cur cl heard P h sel) :
    ∀ i ∈ t.stored, Ghost log cur cl P t i → i ∈ h.stored ∧ Ghost log cur cl P h i := by
  rintro i hi ⟨hc, hs, hu, hcl⟩
  by_cases h0 : i ∈ h.stored
  · refine ⟨h0, hc, hs, fun hu' => ?_, hcl⟩
    rcases S.settled i h0 hi hu' hu hs with h1 | h1
    · exact hc h1
    · rcases H i h0 hu' h1.2 h1.1 hs with h2 | h2
      · exact hc h2
      · exact hcl h2
  · rcases (S.fresh i hi h0).2 hs with h1 | h1
    · exact absurd h1 hc
    · exact absurd h1 hu

theorem CommitShape.marked {sel : Nat → Prop} (S : CommitShape log cur heard sel P h t)
    (H : HeardFactU log cur (fun _ => False) heard P h sel)
    (M : ∀ i ∈ h.stored, StillAt log P i → cur i ∨ i ∈ h.unverified) :
    ∀ i ∈ t.stored, StillAt log P i → cur i ∨ i ∈ t.unverified := by
  intro i hi hs
  by_cases h0 : i ∈ h.stored
  · rcases M i h0 hs with h1 | h1
    · exact .inl h1
    · by_cases hu : i ∈ t.unverified
      · exact .inr hu
      · rcases S.settled i h0 hi h1 hu hs with h2 | h2
        · exact .inl h2
        · exact .inl ((H i h0 h1 h2.2 h2.1 hs).resolve_right id)
  · exact (S.fresh i hi h0).2 hs

theorem CommitShape.record {mine sel : Nat → Prop} {n : Nat} {c : Bool} {a : PageRec}
    (S : CommitShape log cur heard sel P h t) (H : HeardFactU log cur cl heard P h sel)
    (r : RecG log cur mine cl heard P n c h sm a) : RecG log cur mine cl heard P n c t sm a :=
  r.store (S.ghost H) S.keep S.synced

theorem Owed.commit {F : Nat} {sel : Nat → Prop} (o : Owed log cur F P h) (S : CommitShape log cur heard sel P h t) : Owed log cur F P t :=
  fun i hc hm hn => S.keep i hc (o i hc hm hn)

/-! ### The three commits -/

/-- The fresh commit: the page stored but its ids heard deleted, the confirmation's gone deleted. -/
theorem commitShape_fresh {mine : Nat → Prop} {n : Nat} {c : Bool} {a : PageRec}
    (r : RecG log cur mine cl heard P n c h sm a) (hg1 : a.gaps = 1) {page G : List Nat}
    (hpg : ∀ j, j ∈ page ↔ j ∈ a.ids ∧ ¬ (heard j ∧ j ∉ h.stored ∧ ¬ cur j)) (hG : ∀ i ∈ G, ¬ cur i)
    (hs : ∀ i, i ∈ t.stored ↔ (i ∈ h.stored ∨ i ∈ page) ∧ i ∉ G) (hu : ∀ i, i ∈ t.unverified ↔ i ∈ h.unverified ∧ i ∉ G)
    (hsy : t.synced = none → h.synced = none) (sel : Nat → Prop) : CommitShape log cur heard sel P h t where
  fresh := fun i hi h0 => by
    obtain ⟨hp, _⟩ := (hs i).mp hi
    have hp := hp.resolve_left h0
    obtain ⟨hid, hnd⟩ := (hpg i).mp hp
    refine ⟨fun hh => Classical.byContradiction fun hc => hnd ⟨hh, h0, hc⟩, fun hst => .inl ?_⟩
    rcases r.ids hg1 i hid with h1 | h1 | h1
    · exact h1
    · exact Classical.byContradiction fun hc => hnd ⟨h1, h0, hc⟩
    · exact absurd hst h1
  keep := fun i hc hi => (hs i).mpr ⟨.inl hi, fun hg => hG i hg hc⟩
  settled := fun i _ hi hu' hnu _ => absurd ((hu i).mpr ⟨hu', ((hs i).mp hi).2⟩) hnu
  synced := hsy

/-- A channel's stale commit: the page stored and unverified. -/
theorem commitShape_stale {page : List Nat} (hpg : ∀ j ∈ page, heard j → j ∉ h.stored → cur j)
    (hs : ∀ i, i ∈ t.stored ↔ i ∈ h.stored ∨ i ∈ page) (hu : ∀ i, i ∈ t.unverified ↔ i ∈ h.unverified ∨ i ∈ page)
    (hsy : t.synced = none → h.synced = none) (sel : Nat → Prop) : CommitShape log cur heard sel P h t where
  fresh := fun i hi h0 => by
    have hp := ((hs i).mp hi).resolve_left h0
    exact ⟨fun hh => hpg i hp hh h0, fun _ => .inr ((hu i).mpr (.inr hp))⟩
  keep := fun i _ hi => (hs i).mpr (.inl hi)
  settled := fun i _ _ hu' hnu _ => absurd ((hu i).mpr (.inl hu')) hnu
  synced := hsy

/-- A revalidation: the page stored but its ids heard deleted, the gone deleted, the page's and the found ids settled. -/
theorem commitShape_validate {mine : Nat → Prop} {n : Nat} {c : Bool} {a : PageRec}
    (r : RecG log cur mine cl heard P n c h sm a) (hg1 : a.gaps = 1) {page G found : List Nat}
    (hpg : ∀ j, j ∈ page ↔ j ∈ a.ids ∧ ¬ (heard j ∧ j ∉ h.stored ∧ ¬ cur j)) (hG : ∀ i ∈ G, ¬ cur i)
    (hfd : ∀ j ∈ found, j ∈ a.found.getD [] ∧ j ∈ h.stored)
    (hs : ∀ i, i ∈ t.stored ↔ (i ∈ h.stored ∧ i ∉ G) ∨ (i ∈ page ∧ i ∉ h.stored))
    (hu : ∀ i, i ∈ t.unverified ↔ i ∈ h.unverified ∧ i ∉ page ∧ i ∉ found ∧ i ∉ G)
    (hsy : t.synced = none → h.synced = none) :
    CommitShape log cur heard (fun i => i ∈ a.ids ∨ i ∈ a.found.getD []) P h t where
  fresh := fun i hi h0 => by
    have hp := (((hs i).mp hi).resolve_left fun h' => h0 h'.1).1
    obtain ⟨hid, hnd⟩ := (hpg i).mp hp
    refine ⟨fun hh => Classical.byContradiction fun hc => hnd ⟨hh, h0, hc⟩, fun hst => .inl ?_⟩
    rcases r.ids hg1 i hid with h1 | h1 | h1
    · exact h1
    · exact Classical.byContradiction fun hc => hnd ⟨h1, h0, hc⟩
    · exact absurd hst h1
  keep := fun i hc hi => (hs i).mpr (.inl ⟨hi, fun hg => hG i hg hc⟩)
  settled := fun i h0 hi hu' hnu hst => by
    have hnG : i ∉ G := by
      rcases (hs i).mp hi with h1 | h1
      · exact h1.2
      · exact absurd h0 h1.2
    have hpf : i ∈ page ∨ i ∈ found := by
      by_cases hp : i ∈ page
      · exact .inl hp
      by_cases hf : i ∈ found
      · exact .inr hf
      exact absurd ((hu i).mpr ⟨hu', hp, hf, hnG⟩) hnu
    have : cur i ∨ heard i ∨ ¬ StillAt log P i := by
      rcases hpf with hp | hf
      · exact r.ids hg1 i ((hpg i).mp hp).1
      · have := (hfd i hf).1
        cases hfo : a.found with
        | none => rw [hfo] at this; cases this
        | some f => rw [hfo] at this; exact r.found hg1 f hfo i this
    have hsel : i ∈ a.ids ∨ i ∈ a.found.getD [] :=
      hpf.imp (fun hp => ((hpg i).mp hp).1) fun hf => (hfd i hf).1
    rcases this with h1 | h1 | h1
    · exact .inl h1
    · exact .inr ⟨h1, hsel⟩
    · exact absurd hst h1
  synced := hsy

end Proofs
