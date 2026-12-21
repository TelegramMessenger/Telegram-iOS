import Proofs.History.Spaces

/-!
The covered-ids bridge (phase C4a, Task 5; P3 of the plan): Postbox's index merges ranges and orders threads its own way,
so what its primitives compute is `Prim.apply`'s record only up to what that record says of the chat: the same stored
ids, anchor, unverified and owed ids, fill marks, spaces written down, and covered ids in every space. `HStore.Same` is
that congruence. The history invariants read a store only through it, so they hold of a world whose store is replaced
by one `Same` to it (`chatSpaces_same`, `hInv_store_same`, `spacesOk_store_same`): the refinements' `=` against `HStore`
carries to the running store once test 5 checks Postbox against `Same`.
-/

namespace Model

open SyncCore.History (listMax)

/-- Two stores that say the same of a chat's history: the same stored, unverified and owed ids (as sets), the same
anchor, fill marks and spaces written down, and the same covered ids in every space. -/
structure HStore.Same (a b : HStore) : Prop where
  stored : ∀ i, i ∈ a.stored ↔ i ∈ b.stored
  synced : a.synced = b.synced
  unverified : ∀ i, i ∈ a.unverified ↔ i ∈ b.unverified
  behind : ∀ i, i ∈ a.behind ↔ i ∈ b.behind
  marks : ∀ th, a.markOf th = b.markOf th
  seeded : ∀ sp, a.seeded sp = b.seeded sp
  holes : ∀ sp i, a.inHoleIn sp i = b.inHoleIn sp i

theorem HStore.Same.refl (a : HStore) : a.Same a :=
  ⟨fun _ => Iff.rfl, rfl, fun _ => Iff.rfl, fun _ => Iff.rfl, fun _ => rfl, fun _ => rfl, fun _ _ => rfl⟩

theorem HStore.Same.symm {a b : HStore} (h : a.Same b) : b.Same a :=
  ⟨fun i => (h.stored i).symm, h.synced.symm, fun i => (h.unverified i).symm, fun i => (h.behind i).symm,
    fun th => (h.marks th).symm, fun sp => (h.seeded sp).symm, fun sp i => (h.holes sp i).symm⟩

theorem HStore.Same.trans {a b c : HStore} (h1 : a.Same b) (h2 : b.Same c) : a.Same c :=
  ⟨fun i => (h1.stored i).trans (h2.stored i), h1.synced.trans h2.synced,
    fun i => (h1.unverified i).trans (h2.unverified i), fun i => (h1.behind i).trans (h2.behind i),
    fun th => (h1.marks th).trans (h2.marks th), fun sp => (h1.seeded sp).trans (h2.seeded sp),
    fun sp i => (h1.holes sp i).trans (h2.holes sp i)⟩

/-! ### What the invariants read of a store -/

theorem HStore.Same.holeIn {a b : HStore} (h : a.Same b) (sp : Space) (i : Nat) : a.holeIn sp i ↔ b.holeIn sp i := by
  rw [← inHoleIn_iff, ← inHoleIn_iff, h.holes sp i]

theorem HStore.Same.hole {a b : HStore} (h : a.Same b) (i : Nat) : a.hole i ↔ b.hole i := by
  have := h.holeIn Space.main i
  simpa only [HStore.holeIn, holesIn_main, HStore.hole] using this

/-- Lists with the same members have the same largest. -/
theorem listMax_congr {l1 l2 : List Nat} (h : ∀ i, i ∈ l1 ↔ i ∈ l2) : listMax l1 = listMax l2 := by
  cases h1 : listMax l1 with
  | none =>
    cases h2 : listMax l2 with
    | none => rfl
    | some n2 =>
      have hm := (h n2).mpr (listMax_mem h2)
      rw [listMax_none h1] at hm
      cases hm
  | some n1 =>
    cases h2 : listMax l2 with
    | none =>
      have hm := (h n1).mp (listMax_mem h1)
      rw [listMax_none h2] at hm
      cases hm
    | some n2 =>
      have h12 := listMax_ge h2 n1 ((h n1).mp (listMax_mem h1))
      have h21 := listMax_ge h1 n2 ((h n2).mpr (listMax_mem h2))
      exact congrArg some (Nat.le_antisymm h12 h21)

theorem HStore.Same.newestIn {a b : HStore} (h : a.Same b) (m : Nat → List Space) (sp : Space) :
    a.newestIn m sp = b.newestIn m sp := by
  unfold HStore.newestIn
  rw [listMax_congr (l2 := b.stored.filter fun i => (m i).contains sp) fun i => by simp only [List.mem_filter, h.stored i]]

theorem HStore.Same.markIn {a b : HStore} (h : a.Same b) (sp : Space) : a.markIn sp = b.markIn sp := by
  rcases sp with ⟨_ | th, _ | t⟩
  · rfl
  · rfl
  · exact h.marks th
  · rfl

theorem HStore.Same.provenIn {a b : HStore} (h : a.Same b) (m : Nat → List Space) (sp : Space) :
    a.provenIn m sp = b.provenIn m sp := by
  unfold HStore.provenIn HStore.anchor
  rw [h.newestIn m sp, h.synced, h.markIn sp]

/-! ### The invariants -/

/-- What a chat keeps outside the main history (P, its marks, a confirming chat's holes before its anchor) holds of a
store `Same` to one it holds of. -/
theorem chatSpaces_same {m : Nat → List Space} {c : HChat} {a b : HStore} (h : ChatSpaces m c a) (hs : a.Same b) :
    ChatSpaces m c b :=
  { p := fun sp hsp i hi hm hst hh => by
      rw [← hs.provenIn m sp]
      exact h.p sp hsp i hi hm (fun h' => hst ((hs.stored i).mp h')) (fun h' => hh ((hs.holeIn sp i).mp h'))
    marks := fun th => by
      rw [← hs.marks th]
      rcases h.marks th with h0 | h0 | h0
      · exact Or.inl h0
      · exact Or.inr (Or.inl ((hs.stored _).mp h0))
      · exact Or.inr (Or.inr h0)
    conf := fun hsy sp hsp i hi hm hst hb =>
      (hs.holeIn sp i).mp (h.conf (hs.synced.trans hsy) sp hsp i hi hm (fun h' => hst ((hs.stored i).mp h'))
        (fun h' => hb ((hs.behind i).mp h'))) }

/-- A world whose stores are each `Same` to another's keeps its invariant. -/
theorem HInv.same {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps) (ha : w'.answered = w.answered)
    (hS : ∀ p, (w'.store p).Same (w.store p)) (hsp : w'.spaces = w.spaces := by first | rfl | simp)
    (hcl : w'.cleared = w.cleared := by first | rfl | simp) : HInv w' := by
  have hstored : ∀ p i, i ∈ (w'.store p).stored ↔ i ∈ (w.store p).stored := fun p i => (hS p).stored i
  have hunv : ∀ p i, i ∈ (w'.store p).unverified ↔ i ∈ (w.store p).unverified := fun p i => (hS p).unverified i
  have hbeh : ∀ p i, i ∈ (w'.store p).behind ↔ i ∈ (w.store p).behind := fun p i => (hS p).behind i
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  have hrec : ∀ r, RecOk w r → RecOk w' r := fun r h =>
    { ids := fun i hi' => by rw [hsv, hd]; exact h.ids i hi'
      window := fun h1 h2 i hi' hsp' hin => by
        rw [hsv] at hi'; rw [hstored, hbeh]; exact h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hin
      cands := fun cs hcs i hi' hsp' hns hu hin => by
        rw [hstored] at hi'; rw [hunv] at hu; rw [hsv] at hns
        exact h.cands cs hcs i hi' (spacesOf_congr hsp i ▸ hsp') hns hu hin
      gone := fun g hg' i hi' => by rw [hsv, hn]; exact h.gone g hg' i hi'
      batch := fun g hg' i hi' hns hsi hu => by
        rw [hsv] at hns; rw [hstored] at hsi; rw [hunv] at hu; exact h.batch g hg' i hi' hns hsi hu
      found := fun f hf i hi' => by rw [hsv, hd]; exact h.found f hf i hi' }
  have hstale : ∀ r, StaleOk w r → StaleOk w' r := fun r h =>
    { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next
      window := fun h1 h2 i hi' hsp' hlt hin => by
        rw [hsv] at hi'; rw [hstored]; exact h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hlt hin }
  exact { nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos,
          fresh := by rw [hc, hn]; exact hi.fresh,
          storedFresh := fun p i h => by rw [hstored] at h; rw [hn]; exact hi.storedFresh p i h,
          deletedOff := fun p i h => by
            rw [hd] at h; rw [hsv, hstored, hn]; exact hi.deletedOff p i h,
          agrees := fun c hcm i h1 h2 h3 => by
            rw [hc] at hcm; rw [hunv] at h2; rw [hbeh] at h3; rw [hstored, hcl]
            exact hi.agrees c hcm i (fun hh => h1 (((hS c.peer).hole i).mpr hh)) h2 h3,
          ghosts := fun c hcm hr i h1 h2 => by
            rw [hc] at hcm; rw [hstored] at h1; rw [hunv]; exact hi.ghosts c hcm hr i h1 h2,
          records := fun r hr hgr hk => by rw [ha] at hr; rw [hg] at hgr; exact hrec r (hi.records r hr hgr (known_of_chats hc hk))
          stale := fun r hr => by rw [ha] at hr; exact hstale r (hi.stale r hr)
          clearedOff := fun q hq => by
            rw [hcl] at hq
            obtain ⟨h1, h2, h3, h4, h5⟩ := hi.clearedOff q hq
            exact ⟨by rw [hsv]; exact h1, by rw [hn]; exact h2, h3, h4, fun b hb => h5 b ((hbeh q.1 b).mp hb)⟩ }

theorem store_setStore_same_of {w : HistoryWorld} {p : Nat} {F : HStore} (hF : F.Same (w.store p)) (q : Nat) :
    ((w.setStore p F).store q).Same (w.store q) := by
  rw [store_setStore]
  by_cases hq : q = p
  · subst hq
    simp only [ite_true]
    exact hF
  · simp only [hq, ite_false]
    exact HStore.Same.refl _

/-- The history invariant holds of a world whose store of a chat is replaced by one `Same` to it. -/
theorem hInv_store_same {w : HistoryWorld} (hi : HInv w) {p : Nat} {F : HStore} (hF : F.Same (w.store p)) :
    HInv (w.setStore p F) :=
  hi.same rfl rfl rfl rfl rfl (store_setStore_same_of hF) rfl

/-- What every chat keeps outside the main history holds of a world whose store of a chat is replaced by one `Same` to
it. -/
theorem spacesOk_store_same {w : HistoryWorld} (h : SpacesOk w) {p : Nat} {F : HStore} (hF : F.Same (w.store p)) :
    SpacesOk (w.setStore p F) := by
  intro c hc
  have hsp : (w.setStore p F).spacesOf = w.spacesOf := rfl
  rw [hsp]
  exact chatSpaces_same (h c hc) (store_setStore_same_of hF c.peer).symm

end Model
