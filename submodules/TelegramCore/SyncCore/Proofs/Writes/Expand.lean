import Proofs.Writes.Fill
import Proofs.Index.Same

/-!
The steps that read the store where the host reads it (phase C4b.1, Task 6): a fill's close and the fill-to-top raise
expand, at the store they run on, into C4a's index moves (`expandClose`, `expandRaise`), and those moves write what the
step's model write does up to what the store says of the chat (`HStore.Same`, the covered-ids bridge of C4a). Postbox's
hole reads give merged ranges, so the expansion is taken over any view that covers the same ids as the store's holes
there; the model's close takes the same ids in other pieces, and raises the anchor once where Postbox raises it after
each piece.
-/

namespace Model

open SyncCore SyncCore.History
open SyncCore.Writes

/-! ### Ranges: proper pieces and what they cover -/

/-- Every piece is a range with something in it. -/
def Proper (L : List (Nat × Nat)) : Prop := ∀ p ∈ L, p.1 ≤ p.2

/-- The ids a list of ranges covers. -/
def Cov (L : List (Nat × Nat)) (i : Nat) : Prop := ∃ h ∈ L, h.1 ≤ i ∧ i ≤ h.2

theorem proper_subtractRange {L : List (Nat × Nat)} (h : Proper L) (a b : Nat) : Proper (subtractRange L a b) := by
  intro p hp
  simp only [subtractRange, List.mem_flatMap] at hp
  obtain ⟨g, hg, hp⟩ := hp
  have := h g hg
  split at hp
  · simp only [List.mem_singleton] at hp; subst hp; exact this
  · rcases List.mem_append.mp hp with hp | hp
    · split at hp
      · simp only [List.mem_singleton] at hp; subst hp; dsimp only; omega
      · cases hp
    · split at hp
      · simp only [List.mem_singleton] at hp; subst hp; dsimp only; omega
      · cases hp

theorem proper_uncovered (L : List (Nat × Nat)) (lo hi : Nat) : Proper (uncovered L lo hi) := by
  unfold uncovered
  have h0 : Proper (if lo ≤ hi then [(lo, hi)] else []) := by
    intro p hp
    split at hp
    · simp only [List.mem_singleton] at hp; subst hp; assumption
    · cases hp
  generalize (if lo ≤ hi then [(lo, hi)] else []) = acc at h0
  induction L generalizing acc with
  | nil => exact h0
  | cons x rest ih => exact ih _ (proper_subtractRange h0 _ _)

theorem cov_uncovered (L : List (Nat × Nat)) (lo hi i : Nat) :
    Cov (uncovered L lo hi) i ↔ (lo ≤ i ∧ i ≤ hi) ∧ ¬ Cov L i :=
  inHole_uncovered L lo hi i

theorem cov_clipTo (L : List (Nat × Nat)) (k : Option (Nat × Nat)) (i : Nat) :
    Cov (clipTo L k) i ↔ Cov L i ∧ ∃ lo hi, k = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi := by
  cases k with
  | none => simp [Cov, clipTo]
  | some w =>
    obtain ⟨lo, hi⟩ := w
    simp only [Cov, clipTo, List.mem_filterMap, Option.some.injEq, Prod.mk.injEq]
    constructor
    · rintro ⟨h, ⟨g, hg, hh⟩, h1, h2⟩
      split at hh
      · simp only [Option.some.injEq] at hh; subst hh
        dsimp only at h1 h2
        exact ⟨⟨g, hg, by omega, by omega⟩, lo, hi, ⟨rfl, rfl⟩, by omega, by omega⟩
      · cases hh
    · rintro ⟨⟨g, hg, h1, h2⟩, lo', hi', ⟨e1, e2⟩, h3, h4⟩
      subst e1 e2
      exact ⟨_, ⟨g, hg, if_pos (by omega)⟩, by dsimp only; omega, by dsimp only; omega⟩

theorem proper_clipTo (L : List (Nat × Nat)) (k : Option (Nat × Nat)) : Proper (clipTo L k) := by
  cases k with
  | none => intro p hp; simp [clipTo] at hp
  | some w =>
    intro p hp
    simp only [clipTo, List.mem_filterMap] at hp
    obtain ⟨g, _, hh⟩ := hp
    split at hh
    · simp only [Option.some.injEq] at hh; subst hh; assumption
    · cases hh

/-- A proper list is empty exactly when it covers nothing. -/
theorem proper_nil_iff {L : List (Nat × Nat)} (h : Proper L) : L = [] ↔ ∀ i, ¬ Cov L i := by
  constructor
  · rintro rfl i ⟨_, hm, _⟩; cases hm
  · intro hn
    cases L with
    | nil => rfl
    | cons p rest => exact absurd ⟨p, List.mem_cons_self, Nat.le_refl _, h p List.mem_cons_self⟩ (hn p.1)

/-- Two proper lists covering the same ids are empty together. -/
theorem proper_nil_congr {L L' : List (Nat × Nat)} (h : Proper L) (h' : Proper L') (hc : ∀ i, Cov L i ↔ Cov L' i) :
    L = [] ↔ L' = [] := by
  rw [proper_nil_iff h, proper_nil_iff h']
  exact forall_congr' fun i => not_congr (hc i)

/-- `uncovered` leaves nothing exactly when every id of the range is covered. -/
theorem uncovered_nil_iff (L : List (Nat × Nat)) (lo hi : Nat) :
    uncovered L lo hi = [] ↔ ∀ i, lo ≤ i → i ≤ hi → Cov L i := by
  rw [proper_nil_iff (proper_uncovered L lo hi)]
  simp only [cov_uncovered]
  constructor
  · intro h i h1 h2; exact Classical.byContradiction fun hc => h i ⟨⟨h1, h2⟩, hc⟩
  · rintro h i ⟨⟨h1, h2⟩, hc⟩; exact hc (h i h1 h2)

/-- A proper list has a piece reaching `top` exactly when it covers an id at or above it. -/
theorem proper_any_iff {L : List (Nat × Nat)} (h : Proper L) (top : Nat) :
    L.any (fun p => decide (top ≤ p.2)) = true ↔ ∃ i, top ≤ i ∧ Cov L i := by
  simp only [List.any_eq_true, decide_eq_true_eq]
  constructor
  · rintro ⟨p, hp, ht⟩; exact ⟨p.2, ht, p, hp, h p hp, Nat.le_refl _⟩
  · rintro ⟨i, ht, p, hp, _, h2⟩; exact ⟨p, hp, by omega⟩

theorem cov_append {L K : List (Nat × Nat)} {i : Nat} : Cov (L ++ K) i ↔ Cov L i ∨ Cov K i := by
  simp only [Cov, List.mem_append]
  constructor
  · rintro ⟨h, hm | hm, h1, h2⟩
    · exact Or.inl ⟨h, hm, h1, h2⟩
    · exact Or.inr ⟨h, hm, h1, h2⟩
  · rintro (⟨h, hm, h1, h2⟩ | ⟨h, hm, h1, h2⟩)
    · exact ⟨h, Or.inl hm, h1, h2⟩
    · exact ⟨h, Or.inr hm, h1, h2⟩

/-! ### The fields a hole move leaves alone -/

/-- Two stores alike but for their holes. -/
structure Shell (a b : HStore) : Prop where
  stored : a.stored = b.stored
  synced : a.synced = b.synced
  unverified : a.unverified = b.unverified
  behind : a.behind = b.behind
  marks : a.marks = b.marks

theorem Shell.refl (a : HStore) : Shell a a := ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem Shell.trans {a b c : HStore} (h1 : Shell a b) (h2 : Shell b c) : Shell a c :=
  ⟨h1.stored.trans h2.stored, h1.synced.trans h2.synced, h1.unverified.trans h2.unverified, h1.behind.trans h2.behind,
    h1.marks.trans h2.marks⟩

theorem shell_withHolesIn (s : HStore) (sp : Space) (l : List (Nat × Nat)) : Shell (s.withHolesIn sp l) s := by
  unfold HStore.withHolesIn; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem shell_addIn (s : HStore) (sp : Space) (lo hi : Nat) : Shell (s.addIn sp lo hi) s := shell_withHolesIn _ _ _

theorem shell_removeIn (s : HStore) (sp : Space) (lo hi : Nat) : Shell (s.removeIn sp lo hi) s := shell_withHolesIn _ _ _

theorem shell_foldl {α : Type} (f : HStore → α → HStore) (hf : ∀ t x, Shell (f t x) t) :
    ∀ (l : List α) (t : HStore), Shell (l.foldl f t) t
  | [], t => Shell.refl t
  | x :: rest, t => (shell_foldl f hf rest (f t x)).trans (hf t x)

theorem shell_addFanIn (s : HStore) (sp : Space) (lo hi : Nat) : Shell (s.addFanIn sp lo hi) s := by
  unfold HStore.addFanIn; split
  · exact shell_addIn _ _ _ _
  · exact Shell.refl _

theorem shell_removeFanIn (s : HStore) (sp : Space) (lo hi : Nat) : Shell (s.removeFanIn sp lo hi) s := by
  unfold HStore.removeFanIn; split
  · exact shell_removeIn _ _ _ _
  · exact Shell.refl _

theorem shell_addAllIn (s : HStore) (sps : List Space) (lo hi : Nat) : Shell (s.addAllIn sps lo hi) s :=
  shell_foldl _ (fun t sp => shell_addIn t sp lo hi) _ _

theorem shell_addFanAllIn (s : HStore) (sps : List Space) (lo hi : Nat) : Shell (s.addFanAllIn sps lo hi) s :=
  shell_foldl _ (fun t sp => shell_addFanIn t sp lo hi) _ _

theorem shell_removeFanAllIn (s : HStore) (sps : List Space) (lo hi : Nat) : Shell (s.removeFanAllIn sps lo hi) s :=
  shell_foldl _ (fun t sp => shell_removeFanIn t sp lo hi) _ _

theorem shell_removeTags (s : HStore) (lo hi : Nat) : Shell (s.removeTags lo hi) s :=
  shell_foldl _ (fun t sp => shell_removeIn t sp lo hi) _ _

theorem shell_addOthersEvery (s : HStore) (lo hi : Nat) : Shell (s.addOthersEvery lo hi) s := by
  unfold HStore.addOthersEvery
  exact (shell_foldl _ (fun t th => (shell_addFanAllIn _ _ _ _).trans (shell_addIn _ _ _ _)) _ _).trans
    (shell_addAllIn _ _ _ _)

theorem shell_holeEvery (s : HStore) (lo hi : Nat) : Shell (s.holeEvery lo hi) s :=
  (shell_addOthersEvery _ _ _).trans (shell_addIn _ _ _ _)

theorem shell_closeRangeWrite (s : HStore) (sp : SyncCore.Index.Space) (lo hi : Nat) :
    Shell (s.closeRangeWrite sp lo hi) s := by
  unfold HStore.closeRangeWrite
  split
  · exact Shell.refl _
  · split
    · exact (shell_removeTags _ _ _).trans (shell_removeIn _ _ _ _)
    · split
      · exact shell_removeFanAllIn _ _ _ _
      · exact shell_removeIn _ _ _ _

theorem shell_addHoleWrite (s : HStore) (sp : SyncCore.Index.Space) (lo hi : Nat) :
    Shell (s.addHoleWrite sp lo hi) s := by
  unfold HStore.addHoleWrite
  split
  · exact Shell.refl _
  · split
    · exact shell_addAllIn _ _ _ _
    · split
      · exact shell_addFanAllIn _ _ _ _
      · exact shell_addIn _ _ _ _

theorem shell_closeThreadTags (s : HStore) (sp : Space) (parts : List (Nat × Nat)) :
    Shell (s.closeThreadTags sp parts) s := by
  rcases sp with ⟨_ | th, n⟩
  · exact Shell.refl _
  · unfold HStore.closeThreadTags
    dsimp only
    by_cases h : n = 0 ∧ th < customBase
    · rw [if_pos h]
      exact shell_foldl (fun (t : HStore) (p : Nat × Nat) => t.removeFanAllIn (HStore.threadTagSpaces th) p.1 p.2)
        (fun t p => shell_removeFanAllIn t (HStore.threadTagSpaces th) p.1 p.2) parts s
    · rw [if_neg h]; exact Shell.refl _

theorem shell_copyMainHoles (s : HStore) (lo hi : Nat) : Shell (s.copyMainHoles lo hi) s := by
  unfold HStore.copyMainHoles
  exact shell_foldl (fun (t : HStore) (h : Nat × Nat) => t.addOthersEvery h.1 h.2)
    (fun t h => shell_addOthersEvery t h.1 h.2) _ s

/-- A raise moves the anchor only. -/
theorem raised_shell (s : HStore) : s.raised = { s with synced := s.raised.synced } := by
  obtain ⟨a, ha⟩ := raised_eq s
  rw [ha]

/-! ### Seeded spaces -/

theorem seeded_withHolesIn_iff (s : HStore) (sp sp' : Space) (l : List (Nat × Nat)) :
    (s.withHolesIn sp l).seeded sp' = true ↔ s.seeded sp' = true ∨ (sp' = sp ∧ sp ≠ Space.main) := by
  unfold HStore.withHolesIn HStore.seeded
  split
  · rename_i hm
    simp only
    constructor
    · exact Or.inl
    · rintro (h | ⟨_, h⟩)
      · exact h
      · exact absurd hm h
  · rename_i hm
    simp only [List.lookup]
    by_cases he : sp' = sp
    · subst he; simp [hm]
    · have hb : (sp' == sp) = false := by simpa using he
      simp only [hb]
      rw [lookup_filter_ne _ he]
      simp [he]

/-! ### The raise reads the covered ids only, and raising piece by piece is raising once -/

/-- No covered id in `(a, b]`: the lowest holed id above `b` is the lowest above `a`. -/
theorem lowest_skip {L : List (Nat × Nat)} {a b : Nat} (hab : a ≤ b) (hs : ∀ j, a < j → j ≤ b → ¬ Cov L j) :
    lowestHoledAbove L b = lowestHoledAbove L a := by
  cases ha : lowestHoledAbove L a with
  | none =>
    cases hb : lowestHoledAbove L b with
    | none => rfl
    | some l =>
      have hg := lowest_ge hb
      obtain ⟨l', hl', _⟩ := lowest_le (by omega : a < l) (lowest_attained hb)
      rw [ha] at hl'; cases hl'
  | some l =>
    have hg := lowest_ge ha
    have hcov := lowest_attained ha
    have hlb : b < l := Nat.lt_of_not_le fun hc => hs l (by omega) hc hcov
    obtain ⟨l', hl', hle⟩ := lowest_le hlb hcov
    have hg' := lowest_ge hl'
    obtain ⟨l'', hl'', hle'⟩ := lowest_le (by omega : a < l') (lowest_attained hl')
    rw [ha] at hl''; cases hl''
    rw [hl']; congr 1; omega

theorem raiseTarget_congr {H1 H2 : List (Nat × Nat)} {a n : Nat} (h : ∀ i, Cov H1 i ↔ Cov H2 i) :
    raiseTarget H1 a n = raiseTarget H2 a n := by
  unfold raiseTarget; rw [lowest_congr (fun i _ => h i)]

/-- The raise of two stores alike in stored ids, anchor and the main history's covered ids. -/
theorem raised_synced_congr {X Z : HStore} (hst : ∀ i, i ∈ Z.stored ↔ i ∈ X.stored) (hsy : Z.synced = X.synced)
    (hh : ∀ i, Z.hole i ↔ X.hole i) : Z.raised.synced = X.raised.synced := by
  cases ha : X.synced with
  | none =>
    rw [raised_synced_of_none Z (Or.inl (hsy.trans ha)), raised_synced_of_none X (Or.inl ha), hsy, ha]
  | some a =>
    have hn := listMax_congr hst
    cases hm : listMax X.stored with
    | none =>
      rw [raised_synced_of_none Z (Or.inr (hn.trans hm)), raised_synced_of_none X (Or.inr hm), hsy, ha]
    | some n =>
      rw [raised_synced_of Z (hsy.trans ha) (hn.trans hm), raised_synced_of X ha hm, raiseTarget_congr (n := n) (a := a)
        (H1 := Z.holes) (H2 := X.holes) hh]

/-- Raising under more holes, then under fewer, is raising under the fewer (a close's raise after each piece). -/
theorem raise_shrink (X Z : HStore) (hst : Z.stored = X.stored) (hsy : Z.synced = X.synced)
    (hh : ∀ i, Z.hole i → X.hole i) : ({ Z with synced := X.raised.synced } : HStore).raised.synced = Z.raised.synced := by
  cases ha : X.synced with
  | none =>
    rw [raised_synced_of_none X (Or.inl ha), ha]
    rw [← ha, ← hsy]
  | some a =>
    cases hm : listMax X.stored with
    | none =>
      rw [raised_synced_of_none X (Or.inr hm), ha, ← ha, ← hsy]
    | some n =>
      have hmZ : listMax Z.stored = some n := by rw [hst]; exact hm
      rw [raised_synced_of X ha hm, raised_synced_of Z (hsy.trans ha) hmZ]
      have hT : raiseTarget X.holes a n ≤ raiseTarget Z.holes a n := raiseTarget_mono (fun i h => hh i h)
      by_cases hle : raiseTarget X.holes a n ≤ a
      · rw [show max a (raiseTarget X.holes a n) = a by omega,
          raised_synced_of ({ Z with synced := some a } : HStore) rfl hmZ]
      · rw [show max a (raiseTarget X.holes a n) = raiseTarget X.holes a n by omega]
        -- No hole of `X`, so none of `Z`, lies in `(a, r]`.
        have hskip : ∀ j, a < j → j ≤ raiseTarget X.holes a n → ¬ Cov Z.holes j := by
          intro j h1 h2 hc
          obtain ⟨l, hl, hlj⟩ := lowest_le h1 (hh j hc)
          have h3 : raiseTarget X.holes a n ≤ l - 1 := by
            unfold raiseTarget; rw [hl]; simp only [Option.map_some, Option.getD_some]; omega
          have := lowest_ge hl
          omega
        rw [raised_synced_of ({ Z with synced := some (raiseTarget X.holes a n) } : HStore) rfl hmZ]
        have hsame : raiseTarget Z.holes (raiseTarget X.holes a n) n = raiseTarget Z.holes a n := by
          have hl := lowest_skip (L := Z.holes) (a := a) (b := raiseTarget X.holes a n) (by omega) hskip
          rw [show raiseTarget Z.holes (raiseTarget X.holes a n) n =
            ((lowestHoledAbove Z.holes (raiseTarget X.holes a n)).map fun l => min n (l - 1)).getD n from rfl, hl]
          rfl
        dsimp only
        rw [hsame]
        congr 1; omega

/-! ### Building `Same` -/

theorem inHoleIn_eq_of_iff {a b : HStore} {sp : Space} {i : Nat} (h : a.holeIn sp i ↔ b.holeIn sp i) :
    a.inHoleIn sp i = b.inHoleIn sp i := by
  rw [Bool.eq_iff_iff, inHoleIn_iff, inHoleIn_iff]; exact h

/-- Two stores whose other fields are those of two `Same` stores, with the same seeded spaces and covered ids. -/
theorem HStore.Same.ofShell {a b a0 b0 : HStore} (ha : Shell a a0) (hb : Shell b b0) (h0 : a0.Same b0)
    (hs : ∀ sp, a.seeded sp = b.seeded sp) (hh : ∀ sp i, a.holeIn sp i ↔ b.holeIn sp i) : a.Same b where
  stored i := by rw [ha.stored, hb.stored]; exact h0.stored i
  synced := by rw [ha.synced, hb.synced]; exact h0.synced
  unverified i := by rw [ha.unverified, hb.unverified]; exact h0.unverified i
  behind i := by rw [ha.behind, hb.behind]; exact h0.behind i
  marks th := by unfold HStore.markOf; rw [ha.marks, hb.marks]; exact h0.marks th
  seeded := hs
  holes sp i := inHoleIn_eq_of_iff (hh sp i)

theorem HStore.Same.withSynced {a b : HStore} (h : a.Same b) (y : Option Nat) :
    ({ a with synced := y } : HStore).Same { b with synced := y } :=
  ⟨h.stored, rfl, h.unverified, h.behind, h.marks, h.seeded, h.holes⟩

theorem HStore.Same.raised {a b : HStore} (h : a.Same b) : a.raised.Same b.raised := by
  rw [raised_shell a, raised_shell b]
  have hsy : a.raised.synced = b.raised.synced :=
    raised_synced_congr (fun i => (h.stored i).symm) h.synced.symm (fun i => (h.hole i).symm) |>.symm
  rw [hsy]; exact h.withSynced _

/-! ### Seeded spaces, `reaches` and the threads written down, through the hole moves -/

theorem threadTag_of_threadTagSpaces {sp : Space} {th : Nat} (h : sp ∈ HStore.threadTagSpaces th) : sp.threadTag = true := by
  simp only [HStore.threadTagSpaces, List.mem_map] at h
  obtain ⟨t, ht, rfl⟩ := h
  have := hTags_ne_zero t ht
  simp [Space.threadTag, this]

theorem seeded_of_reaches {s : HStore} {sp : Space} (ht : sp.threadTag = true) (h : s.reaches sp = true) :
    s.seeded sp = true := by
  unfold HStore.reaches at h; simpa [ht] using h

theorem reaches_of_plain (s : HStore) {sp : Space} (h : sp.threadTag = false) : s.reaches sp = true := by
  unfold HStore.reaches; simp [h]

theorem own_plain (th : Nat) : Space.threadTag ((some th, 0) : Space) = false := by simp [Space.threadTag]

theorem reaches_addIn_plain (t : HStore) {x : Space} (hx : x.threadTag = false) (lo hi : Nat) (sp : Space) :
    (t.addIn x lo hi).reaches sp = t.reaches sp := by
  by_cases he : sp = x
  · subst he; rw [reaches_of_plain _ hx, reaches_of_plain _ hx]
  · exact reaches_withHolesIn_other t _ he

theorem reaches_addAllIn_plain (t : HStore) {sps : List Space} (h : ∀ x ∈ sps, x.threadTag = false) (lo hi : Nat)
    (sp : Space) : (t.addAllIn sps lo hi).reaches sp = t.reaches sp := by
  unfold HStore.addAllIn
  induction sps generalizing t with
  | nil => rfl
  | cons x rest ih =>
    rw [List.foldl_cons, ih _ (fun y hy => h y (List.mem_cons_of_mem _ hy)),
      reaches_addIn_plain _ (h x List.mem_cons_self)]

theorem seeded_addIn_iff (s : HStore) (x sp : Space) (lo hi : Nat) :
    (s.addIn x lo hi).seeded sp = true ↔ s.seeded sp = true ∨ (sp = x ∧ x ≠ Space.main) :=
  seeded_withHolesIn_iff _ _ _ _

theorem seeded_removeIn_iff (s : HStore) (x sp : Space) (lo hi : Nat) :
    (s.removeIn x lo hi).seeded sp = true ↔ s.seeded sp = true ∨ (sp = x ∧ x ≠ Space.main) :=
  seeded_withHolesIn_iff _ _ _ _

theorem seeded_addAllIn_iff (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) :
    (s.addAllIn sps lo hi).seeded sp = true ↔ s.seeded sp = true ∨ (sp ∈ sps ∧ sp ≠ Space.main) := by
  unfold HStore.addAllIn
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    rw [List.foldl_cons, ih, seeded_addIn_iff]
    constructor
    · rintro ((h | ⟨rfl, hm⟩) | ⟨hm, hn⟩)
      · exact Or.inl h
      · exact Or.inr ⟨List.mem_cons_self, hm⟩
      · exact Or.inr ⟨List.mem_cons_of_mem _ hm, hn⟩
    · rintro (h | ⟨hm, hn⟩)
      · exact Or.inl (Or.inl h)
      · rcases List.mem_cons.mp hm with rfl | hm
        · exact Or.inl (Or.inr ⟨rfl, hn⟩)
        · exact Or.inr ⟨hm, hn⟩

/-- A fan-out writes down only spaces it reaches, so a thread's tag space it seeds was seeded. -/
theorem seeded_addFanAllIn_iff (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) :
    (s.addFanAllIn sps lo hi).seeded sp = true ↔ s.seeded sp = true ∨ (sp ∈ sps ∧ sp ≠ Space.main ∧ s.reaches sp = true) := by
  unfold HStore.addFanAllIn
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    rw [List.foldl_cons, ih, reaches_addFanIn]
    have hx : (s.addFanIn x lo hi).seeded sp = true ↔ s.seeded sp = true ∨ (sp = x ∧ x ≠ Space.main ∧ s.reaches x = true) := by
      unfold HStore.addFanIn
      split
      · rename_i hr
        rw [seeded_addIn_iff]
        constructor
        · rintro (h | ⟨h1, h2⟩)
          · exact Or.inl h
          · exact Or.inr ⟨h1, h2, hr⟩
        · rintro (h | ⟨h1, h2, _⟩)
          · exact Or.inl h
          · exact Or.inr ⟨h1, h2⟩
      · rename_i hr
        constructor
        · exact Or.inl
        · rintro (h | ⟨_, _, h⟩)
          · exact h
          · exact absurd h hr
    rw [hx]
    constructor
    · rintro ((h | ⟨rfl, hm, hr⟩) | ⟨hm, hn, hr⟩)
      · exact Or.inl h
      · exact Or.inr ⟨List.mem_cons_self, hm, hr⟩
      · exact Or.inr ⟨List.mem_cons_of_mem _ hm, hn, hr⟩
    · rintro (h | ⟨hm, hn, hr⟩)
      · exact Or.inl (Or.inl h)
      · rcases List.mem_cons.mp hm with rfl | hm
        · exact Or.inl (Or.inr ⟨rfl, hn, hr⟩)
        · exact Or.inr ⟨hm, hn, hr⟩

theorem seeded_removeFanAllIn_iff (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) :
    (s.removeFanAllIn sps lo hi).seeded sp = true ↔
      s.seeded sp = true ∨ (sp ∈ sps ∧ sp ≠ Space.main ∧ s.reaches sp = true) := by
  unfold HStore.removeFanAllIn
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    rw [List.foldl_cons, ih, reaches_removeFanIn]
    have hx : (s.removeFanIn x lo hi).seeded sp = true ↔
        s.seeded sp = true ∨ (sp = x ∧ x ≠ Space.main ∧ s.reaches x = true) := by
      unfold HStore.removeFanIn
      split
      · rename_i hr
        rw [seeded_removeIn_iff]
        constructor
        · rintro (h | ⟨h1, h2⟩)
          · exact Or.inl h
          · exact Or.inr ⟨h1, h2, hr⟩
        · rintro (h | ⟨h1, h2, _⟩)
          · exact Or.inl h
          · exact Or.inr ⟨h1, h2⟩
      · rename_i hr
        constructor
        · exact Or.inl
        · rintro (h | ⟨_, _, h⟩)
          · exact h
          · exact absurd h hr
    rw [hx]
    constructor
    · rintro ((h | ⟨rfl, hm, hr⟩) | ⟨hm, hn, hr⟩)
      · exact Or.inl h
      · exact Or.inr ⟨List.mem_cons_self, hm, hr⟩
      · exact Or.inr ⟨List.mem_cons_of_mem _ hm, hn, hr⟩
    · rintro (h | ⟨hm, hn, hr⟩)
      · exact Or.inl (Or.inl h)
      · rcases List.mem_cons.mp hm with rfl | hm
        · exact Or.inl (Or.inr ⟨rfl, hn, hr⟩)
        · exact Or.inr ⟨hm, hn, hr⟩

theorem seeded_removeTags_iff (s : HStore) (lo hi : Nat) (sp : Space) :
    (s.removeTags lo hi).seeded sp = true ↔ s.seeded sp = true ∨ sp ∈ tagSpaces := by
  unfold HStore.removeTags
  have : ∀ (sps : List Space) (t : HStore), (∀ x ∈ sps, x ≠ Space.main) →
      ((sps.foldl (fun t sp => t.removeIn sp lo hi) t).seeded sp = true ↔ t.seeded sp = true ∨ sp ∈ sps) := by
    intro sps
    induction sps with
    | nil => intro t _; simp
    | cons x rest ih =>
      intro t hne
      rw [List.foldl_cons, ih _ (fun y hy => hne y (List.mem_cons_of_mem _ hy)), seeded_removeIn_iff]
      have hx := hne x List.mem_cons_self
      constructor
      · rintro ((h | ⟨rfl, _⟩) | h)
        · exact Or.inl h
        · exact Or.inr List.mem_cons_self
        · exact Or.inr (List.mem_cons_of_mem _ h)
      · rintro (h | h)
        · exact Or.inl (Or.inl h)
        · rcases List.mem_cons.mp h with rfl | h
          · exact Or.inl (Or.inr ⟨rfl, hx⟩)
          · exact Or.inr h
  exact this _ _ tagSpaces_ne

/-- A thread is written down when any of its spaces is. -/
theorem mem_writtenThreads_iff (s : HStore) (th : Nat) :
    th ∈ s.writtenThreads ↔ ∃ n, s.seeded ((some th, n) : Space) = true := by
  unfold HStore.writtenThreads
  constructor
  · intro h
    obtain ⟨k, hk, hk1⟩ := List.mem_filterMap.mp h
    obtain ⟨k1, n⟩ := k
    simp only at hk1; subst hk1
    exact ⟨n, seeded_of_mem hk⟩
  · rintro ⟨n, hn⟩
    unfold HStore.seeded at hn
    cases hl : s.spaceHoles.lookup ((some th, n) : Space) with
    | none => rw [hl] at hn; cases hn
    | some v => exact List.mem_filterMap.mpr ⟨(some th, n), lookup_keys hl, rfl⟩

/-- `addOthersEvery` writes down every tag and the own space of every thread written down; nothing else. -/
theorem seeded_addOthersEvery_iff (s : HStore) (lo hi : Nat) (sp : Space) :
    (s.addOthersEvery lo hi).seeded sp = true ↔
      s.seeded sp = true ∨ sp ∈ tagSpaces ∨ ∃ th ∈ s.writtenThreads, sp = ((some th, 0) : Space) := by
  unfold HStore.addOthersEvery
  have hfold : ∀ (l : List Nat) (t : HStore), (l.foldl (fun t th => (t.addIn ((some th, 0) : Space)
      (max lo (t.markOf th + 1)) hi).addFanAllIn (HStore.threadTagSpaces th) lo hi) t).seeded sp = true ↔
      t.seeded sp = true ∨ ∃ th ∈ l, sp = ((some th, 0) : Space) := by
    intro l
    induction l with
    | nil => intro t; simp
    | cons x rest ih =>
      intro t
      rw [List.foldl_cons, ih, seeded_addFanAllIn_iff, seeded_addIn_iff]
      have hne : ((some x, 0) : Space) ≠ Space.main := by simp [Space.main]
      constructor
      · rintro (((h | ⟨rfl, _⟩) | ⟨hm, _, hr⟩) | ⟨th, hth, rfl⟩)
        · exact Or.inl h
        · exact Or.inr ⟨x, List.mem_cons_self, rfl⟩
        · rw [reaches_addIn_plain _ (own_plain x)] at hr
          exact Or.inl (seeded_of_reaches (threadTag_of_threadTagSpaces hm) hr)
        · exact Or.inr ⟨th, List.mem_cons_of_mem _ hth, rfl⟩
      · rintro (h | ⟨th, hth, rfl⟩)
        · exact Or.inl (Or.inl (Or.inl h))
        · rcases List.mem_cons.mp hth with rfl | hth
          · exact Or.inl (Or.inl (Or.inr ⟨rfl, hne⟩))
          · exact Or.inr ⟨th, hth, rfl⟩
  rw [hfold, seeded_addAllIn_iff]
  constructor
  · rintro ((h | ⟨hm, _⟩) | h)
    · exact Or.inl h
    · exact Or.inr (Or.inl hm)
    · exact Or.inr (Or.inr h)
  · rintro (h | h | h)
    · exact Or.inl (Or.inl h)
    · exact Or.inl (Or.inr ⟨h, tagSpaces_ne _ h⟩)
    · exact Or.inr h

theorem reaches_addOthersEvery (s : HStore) (lo hi : Nat) (sp : Space) :
    (s.addOthersEvery lo hi).reaches sp = s.reaches sp := by
  cases ht : sp.threadTag
  · rw [reaches_of_plain _ ht, reaches_of_plain _ ht]
  · unfold HStore.reaches
    rw [ht]
    simp only [Bool.not_true, Bool.false_or]
    rw [Bool.eq_iff_iff, seeded_addOthersEvery_iff]
    constructor
    · rintro (h | h | ⟨th, _, rfl⟩)
      · exact h
      · rw [tagSpaces_plain _ h] at ht; cases ht
      · rw [own_plain] at ht; cases ht
    · exact Or.inl

theorem writtenThreads_addOthersEvery (s : HStore) (lo hi : Nat) (th : Nat) :
    th ∈ (s.addOthersEvery lo hi).writtenThreads ↔ th ∈ s.writtenThreads := by
  rw [mem_writtenThreads_iff, mem_writtenThreads_iff]
  constructor
  · rintro ⟨n, hn⟩
    rcases (seeded_addOthersEvery_iff _ _ _ _).mp hn with h | h | ⟨th', hth', he⟩
    · exact ⟨n, h⟩
    · have := tagSpaces_fst h; simp at this
    · simp only [Prod.mk.injEq, Option.some.injEq] at he
      obtain ⟨rfl, rfl⟩ := he
      exact (mem_writtenThreads_iff _ _).mp hth'
  · rintro ⟨n, hn⟩
    exact ⟨n, (seeded_addOthersEvery_iff _ _ _ _).mpr (Or.inl hn)⟩

/-! ### Where `addOthersEvery` holes, in terms `Same` keeps -/

/-- Where `addOthersEvery` holes an id of its range: every tag, a thread's own space written down above its mark, a
thread's tag space it reaches. -/
def OE (s : HStore) (sp : Space) (i : Nat) : Prop :=
  sp ∈ tagSpaces ∨ (∃ th ∈ s.writtenThreads, sp = ((some th, 0) : Space) ∧ s.markOf th < i) ∨
    (∃ th ∈ s.writtenThreads, sp ∈ HStore.threadTagSpaces th ∧ s.reaches sp = true)

theorem cov_cons {p : Nat × Nat} {L : List (Nat × Nat)} {i : Nat} : Cov (p :: L) i ↔ (p.1 ≤ i ∧ i ≤ p.2) ∨ Cov L i := by
  simp only [Cov, List.mem_cons]
  constructor
  · rintro ⟨h, rfl | hm, h1, h2⟩
    · exact Or.inl ⟨h1, h2⟩
    · exact Or.inr ⟨h, hm, h1, h2⟩
  · rintro (⟨h1, h2⟩ | ⟨h, hm, h1, h2⟩)
    · exact ⟨p, Or.inl rfl, h1, h2⟩
    · exact ⟨h, Or.inr hm, h1, h2⟩

theorem holeIn_addOthersEvery_iff (s : HStore) (lo hi : Nat) (sp : Space) (i : Nat) :
    (s.addOthersEvery lo hi).holeIn sp i ↔ s.holeIn sp i ∨ (lo ≤ i ∧ i ≤ hi ∧ OE s sp i) := by
  unfold HStore.addOthersEvery
  have hfold : ∀ (l : List Nat) (t : HStore), t.marks = s.marks → (∀ x, t.reaches x = s.reaches x) →
      ((l.foldl (fun t th => (t.addIn ((some th, 0) : Space) (max lo (t.markOf th + 1)) hi).addFanAllIn
        (HStore.threadTagSpaces th) lo hi) t).holeIn sp i ↔ t.holeIn sp i ∨ (lo ≤ i ∧ i ≤ hi ∧
          ((∃ th ∈ l, sp = ((some th, 0) : Space) ∧ s.markOf th < i) ∨
            (∃ th ∈ l, sp ∈ HStore.threadTagSpaces th ∧ s.reaches sp = true)))) := by
    intro l
    induction l with
    | nil => intro t _ _; simp
    | cons x rest ih =>
      intro t hm hr
      have hm' : ((t.addIn ((some x, 0) : Space) (max lo (t.markOf x + 1)) hi).addFanAllIn
          (HStore.threadTagSpaces x) lo hi).marks = s.marks := by simp [hm]
      have hr' : ∀ y, ((t.addIn ((some x, 0) : Space) (max lo (t.markOf x + 1)) hi).addFanAllIn
          (HStore.threadTagSpaces x) lo hi).reaches y = s.reaches y := fun y => by
        rw [reaches_addFanAllIn, reaches_addIn_plain _ (own_plain x), hr]
      have hmk : t.markOf x = s.markOf x := by unfold HStore.markOf; rw [hm]
      rw [List.foldl_cons, ih _ hm' hr', holeIn_addFanAllIn, holeIn_addIn, reaches_addIn_plain _ (own_plain x), hr, hmk]
      constructor
      · rintro (((h | ⟨he, h1, h2⟩) | ⟨hmm, hrr, h1, h2⟩) | ⟨h1, h2, (⟨th, hth, he, hk⟩ | ⟨th, hth, hmm, hrr⟩)⟩)
        · exact Or.inl h
        · exact Or.inr ⟨by omega, h2, Or.inl ⟨x, List.mem_cons_self, he.symm, by omega⟩⟩
        · exact Or.inr ⟨h1, h2, Or.inr ⟨x, List.mem_cons_self, hmm, hrr⟩⟩
        · exact Or.inr ⟨h1, h2, Or.inl ⟨th, List.mem_cons_of_mem _ hth, he, hk⟩⟩
        · exact Or.inr ⟨h1, h2, Or.inr ⟨th, List.mem_cons_of_mem _ hth, hmm, hrr⟩⟩
      · rintro (h | ⟨h1, h2, (⟨th, hth, he, hk⟩ | ⟨th, hth, hmm, hrr⟩)⟩)
        · exact Or.inl (Or.inl (Or.inl h))
        · rcases List.mem_cons.mp hth with rfl | hth
          · exact Or.inl (Or.inl (Or.inr ⟨he.symm, Nat.max_le.mpr ⟨h1, hk⟩, h2⟩))
          · exact Or.inr ⟨h1, h2, Or.inl ⟨th, hth, he, hk⟩⟩
        · rcases List.mem_cons.mp hth with rfl | hth
          · exact Or.inl (Or.inr ⟨hmm, hrr, h1, h2⟩)
          · exact Or.inr ⟨h1, h2, Or.inr ⟨th, hth, hmm, hrr⟩⟩
  rw [hfold _ _ (by simp) (fun y => reaches_addAllIn_plain _ tagSpaces_plain _ _ _), holeIn_addAllIn]
  unfold OE
  constructor
  · rintro ((h | ⟨hm, h1, h2⟩) | ⟨h1, h2, h | h⟩)
    · exact Or.inl h
    · exact Or.inr ⟨h1, h2, Or.inl hm⟩
    · exact Or.inr ⟨h1, h2, Or.inr (Or.inl h)⟩
    · exact Or.inr ⟨h1, h2, Or.inr (Or.inr h)⟩
  · rintro (h | ⟨h1, h2, hm | h | h⟩)
    · exact Or.inl (Or.inl h)
    · exact Or.inl (Or.inr ⟨hm, h1, h2⟩)
    · exact Or.inr ⟨h1, h2, Or.inl h⟩
    · exact Or.inr ⟨h1, h2, Or.inr h⟩

theorem oe_addOthersEvery (s : HStore) (lo hi : Nat) (sp : Space) (i : Nat) :
    OE (s.addOthersEvery lo hi) sp i ↔ OE s sp i := by
  unfold OE
  simp only [writtenThreads_addOthersEvery, reaches_addOthersEvery, HStore.markOf, addOthersEvery_marks]

theorem HStore.Same.writtenThreads {a b : HStore} (h : a.Same b) (th : Nat) :
    th ∈ a.writtenThreads ↔ th ∈ b.writtenThreads := by
  rw [mem_writtenThreads_iff, mem_writtenThreads_iff]; simp only [h.seeded]

theorem HStore.Same.reaches {a b : HStore} (h : a.Same b) (sp : Space) : a.reaches sp = b.reaches sp := by
  unfold HStore.reaches; rw [h.seeded]

theorem HStore.Same.oe {a b : HStore} (h : a.Same b) (sp : Space) (i : Nat) : OE a sp i ↔ OE b sp i := by
  unfold OE; simp only [h.writtenThreads, h.reaches, h.marks]

theorem spaceHoles_addIn_main (t : HStore) (lo hi : Nat) : (t.addIn Space.main lo hi).spaceHoles = t.spaceHoles := by
  simp [HStore.addIn, HStore.withHolesIn]

theorem oe_of_spaceHoles {s t : HStore} (h : t.spaceHoles = s.spaceHoles) (hm : t.marks = s.marks) (sp : Space)
    (i : Nat) : OE t sp i ↔ OE s sp i := by
  have hw : t.writtenThreads = s.writtenThreads := by unfold HStore.writtenThreads; rw [h]
  unfold OE; simp only [hw, reaches_of_spaceHoles h, HStore.markOf, hm]

theorem holeIn_holeEvery_iff (s : HStore) (lo hi : Nat) (sp : Space) (i : Nat) :
    (s.holeEvery lo hi).holeIn sp i ↔ s.holeIn sp i ∨ (lo ≤ i ∧ i ≤ hi ∧ (sp = Space.main ∨ OE s sp i)) := by
  unfold HStore.holeEvery
  rw [holeIn_addOthersEvery_iff, holeIn_addIn,
    oe_of_spaceHoles (spaceHoles_addIn_main s lo hi) (addIn_marks _ _ _ _)]
  constructor
  · rintro ((h | ⟨he, h1, h2⟩) | ⟨h1, h2, h⟩)
    · exact Or.inl h
    · exact Or.inr ⟨h1, h2, Or.inl he.symm⟩
    · exact Or.inr ⟨h1, h2, Or.inr h⟩
  · rintro (h | ⟨h1, h2, he | h⟩)
    · exact Or.inl (Or.inl h)
    · exact Or.inl (Or.inr ⟨he.symm, h1, h2⟩)
    · exact Or.inr ⟨h1, h2, h⟩

theorem seeded_holeEvery_iff (s : HStore) (lo hi : Nat) (sp : Space) :
    (s.holeEvery lo hi).seeded sp = true ↔
      s.seeded sp = true ∨ sp ∈ tagSpaces ∨ ∃ th ∈ s.writtenThreads, sp = ((some th, 0) : Space) := by
  unfold HStore.holeEvery
  have hw : (s.addIn Space.main lo hi).writtenThreads = s.writtenThreads := by
    unfold HStore.writtenThreads; rw [spaceHoles_addIn_main]
  have hs : (s.addIn Space.main lo hi).seeded sp = s.seeded sp := by
    unfold HStore.seeded; rw [spaceHoles_addIn_main]
  rw [seeded_addOthersEvery_iff, hw, hs]

theorem oe_holeEvery (s : HStore) (lo hi : Nat) (sp : Space) (i : Nat) : OE (s.holeEvery lo hi) sp i ↔ OE s sp i := by
  unfold HStore.holeEvery
  rw [oe_addOthersEvery, oe_of_spaceHoles (spaceHoles_addIn_main s lo hi) (addIn_marks _ _ _ _)]

theorem writtenThreads_holeEvery (s : HStore) (lo hi : Nat) (th : Nat) :
    th ∈ (s.holeEvery lo hi).writtenThreads ↔ th ∈ s.writtenThreads := by
  unfold HStore.holeEvery
  rw [writtenThreads_addOthersEvery]
  have hw : (s.addIn Space.main lo hi).writtenThreads = s.writtenThreads := by
    unfold HStore.writtenThreads; rw [spaceHoles_addIn_main]
  rw [hw]

/-! ### Folds of them over pieces -/

theorem holeIn_foldl_addOthersEvery_iff (L : List (Nat × Nat)) (s : HStore) (sp : Space) (i : Nat) :
    (L.foldl (fun t h => t.addOthersEvery h.1 h.2) s).holeIn sp i ↔ s.holeIn sp i ∨ (Cov L i ∧ OE s sp i) := by
  induction L generalizing s with
  | nil => simp [Cov]
  | cons p rest ih =>
    rw [List.foldl_cons, ih, oe_addOthersEvery, holeIn_addOthersEvery_iff, cov_cons]
    constructor
    · rintro ((h | ⟨h1, h2, ho⟩) | ⟨hc, ho⟩)
      · exact Or.inl h
      · exact Or.inr ⟨Or.inl ⟨h1, h2⟩, ho⟩
      · exact Or.inr ⟨Or.inr hc, ho⟩
    · rintro (h | ⟨⟨h1, h2⟩ | hc, ho⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨h1, h2, ho⟩)
      · exact Or.inr ⟨hc, ho⟩

theorem seeded_foldl_addOthersEvery_iff (L : List (Nat × Nat)) (s : HStore) (sp : Space) :
    (L.foldl (fun t h => t.addOthersEvery h.1 h.2) s).seeded sp = true ↔
      s.seeded sp = true ∨ (L ≠ [] ∧ (sp ∈ tagSpaces ∨ ∃ th ∈ s.writtenThreads, sp = ((some th, 0) : Space))) := by
  induction L generalizing s with
  | nil => simp
  | cons p rest ih =>
    rw [List.foldl_cons, ih, seeded_addOthersEvery_iff]
    simp only [writtenThreads_addOthersEvery]
    constructor
    · rintro ((h | h) | ⟨_, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
    · rintro (h | ⟨_, h⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr h)

theorem holeIn_foldl_holeEvery_iff (L : List (Nat × Nat)) (s : HStore) (sp : Space) (i : Nat) :
    (L.foldl (fun t h => t.holeEvery h.1 h.2) s).holeIn sp i ↔
      s.holeIn sp i ∨ (Cov L i ∧ (sp = Space.main ∨ OE s sp i)) := by
  induction L generalizing s with
  | nil => simp [Cov]
  | cons p rest ih =>
    rw [List.foldl_cons, ih, oe_holeEvery, holeIn_holeEvery_iff, cov_cons]
    constructor
    · rintro ((h | ⟨h1, h2, ho⟩) | ⟨hc, ho⟩)
      · exact Or.inl h
      · exact Or.inr ⟨Or.inl ⟨h1, h2⟩, ho⟩
      · exact Or.inr ⟨Or.inr hc, ho⟩
    · rintro (h | ⟨⟨h1, h2⟩ | hc, ho⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨h1, h2, ho⟩)
      · exact Or.inr ⟨hc, ho⟩

theorem seeded_foldl_holeEvery_iff (L : List (Nat × Nat)) (s : HStore) (sp : Space) :
    (L.foldl (fun t h => t.holeEvery h.1 h.2) s).seeded sp = true ↔
      s.seeded sp = true ∨ (L ≠ [] ∧ (sp ∈ tagSpaces ∨ ∃ th ∈ s.writtenThreads, sp = ((some th, 0) : Space))) := by
  induction L generalizing s with
  | nil => simp
  | cons p rest ih =>
    rw [List.foldl_cons, ih, seeded_holeEvery_iff]
    simp only [writtenThreads_holeEvery]
    constructor
    · rintro ((h | h) | ⟨_, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
    · rintro (h | ⟨_, h⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr h)

theorem clipTo_empty (L : List (Nat × Nat)) {lo hi : Nat} (h : hi < lo) : clipTo L (some (lo, hi)) = [] := by
  simp only [clipTo]
  rw [List.filterMap_eq_nil_iff]
  intro x _
  rw [if_neg (by omega)]

/-! ### The fill-to-top raise -/

/-- The fill-to-top raise's moves, read off a store `Same` to the model's (the anchor, and a list of ranges covering the
store's main holes it passes), write what the model's raise does, up to `Same`. -/
theorem expandRaise_same (m : Nat → List Space) {t s : HStore} (hts : t.Same s) (hfix : s.raised.synced = s.synced)
    (v : RaiseView) (n : Nat) (ha : v.anchor = t.synced)
    (hp : t.anchor + 1 ≤ n → Proper v.passed ∧ ∀ i, Cov v.passed i ↔ t.hole i ∧ t.anchor + 1 ≤ i ∧ i ≤ n) :
    (L1Call.applyAll m t (expandRaise v n)).Same (WriteStep.apply m s (.raiseOverMainHoles n)) := by
  have hanc : s.anchor = t.anchor := by unfold HStore.anchor; rw [hts.synced]
  have hXa : (s.copyMainHoles (t.anchor + 1) n).anchor = t.anchor := by
    rw [← hanc]; unfold HStore.anchor; rw [(shell_copyMainHoles s _ n).synced]
  simp only [WriteStep.apply, HStore.raiseTo, listMax_single, hanc, hXa]
  -- What the moves write before the anchor: each passed main hole in every space.
  have hcore : ∀ (L : List (Nat × Nat)), Proper L → (∀ i, Cov L i ↔ t.hole i ∧ t.anchor + 1 ≤ i ∧ i ≤ n) →
      (L.foldl (fun x h => x.holeEvery h.1 h.2) t).Same (s.copyMainHoles (t.anchor + 1) n) := by
    intro L hpL hcL
    have hclip : ∀ i, Cov (clipTo s.holes (some (t.anchor + 1, n))) i ↔ Cov L i := by
      intro i
      rw [cov_clipTo, hcL]
      constructor
      · rintro ⟨hh, _, _, he, h1, h2⟩
        simp only [Option.some.injEq, Prod.mk.injEq] at he
        obtain ⟨rfl, rfl⟩ := he
        exact ⟨(hts.hole i).mpr hh, h1, h2⟩
      · rintro ⟨hh, h1, h2⟩
        exact ⟨(hts.hole i).mp hh, _, _, rfl, h1, h2⟩
    have hnil := proper_nil_congr hpL (proper_clipTo _ _) (fun i => (hclip i).symm)
    unfold HStore.copyMainHoles
    refine HStore.Same.ofShell
      (shell_foldl (fun (x : HStore) (h : Nat × Nat) => x.holeEvery h.1 h.2) (fun x h => shell_holeEvery x h.1 h.2) L t)
      (shell_foldl (fun (x : HStore) (h : Nat × Nat) => x.addOthersEvery h.1 h.2)
        (fun x h => shell_addOthersEvery x h.1 h.2) _ s) hts (fun sp => ?_) (fun sp i => ?_)
    · rw [Bool.eq_iff_iff, seeded_foldl_holeEvery_iff, seeded_foldl_addOthersEvery_iff, hts.seeded]
      simp only [ne_eq, hnil, hts.writtenThreads]
    · rw [holeIn_foldl_holeEvery_iff, holeIn_foldl_addOthersEvery_iff, hclip, hts.oe, hts.holeIn]
      constructor
      · rintro (h | ⟨hc, rfl | ho⟩)
        · exact Or.inl h
        · exact Or.inl ((holeIn_main s i).mpr ((hts.hole i).mp ((hcL i).mp hc).1))
        · exact Or.inr ⟨hc, ho⟩
      · rintro (h | ⟨hc, ho⟩)
        · exact Or.inl h
        · exact Or.inr ⟨hc, Or.inr ho⟩
  cases hsy : t.synced with
  | some a =>
    have hta : t.anchor = a := by unfold HStore.anchor; rw [hsy]; rfl
    by_cases hna : n ≤ a
    · -- The anchor is at or above `n`: no move, and the model's raise leaves the (raised) store.
      have hx : expandRaise v n = [] := by unfold expandRaise; rw [ha, hsy]; simp [hna]
      rw [hx, hta]
      have hc : s.copyMainHoles (a + 1) n = s := by
        unfold HStore.copyMainHoles; rw [clipTo_empty _ (by omega)]; rfl
      rw [hc, show max a n = a by omega]
      have hss : s.synced = some a := hts.synced.symm.trans hsy
      have he : ({ s with synced := some a } : HStore) = s := by rw [← hss]
      rw [he, raised_of_synced hfix]
      simpa [L1Call.applyAll] using hts
    · have hx : expandRaise v n = (v.passed.map fun p => L1Call.addHoleEverywhere p.1 p.2) ++ [L1Call.setAnchor n] := by
        unfold expandRaise; rw [ha, hsy]; simp [hna, show a + 1 ≤ n by omega]
      rw [hx, hta, show max a n = n by omega]
      obtain ⟨hpL, hcL⟩ := hp (by rw [hta]; omega)
      rw [hta] at hcL hcore
      simp only [L1Call.applyAll, List.foldl_append, List.foldl_map, List.foldl_cons, List.foldl_nil, L1Call.apply,
        HStore.writeAnchor]
      exact ((hcore v.passed hpL hcL).withSynced _).raised
  | none =>
    have hta : t.anchor = 0 := by unfold HStore.anchor; rw [hsy]; rfl
    rw [hta, show max 0 n = n by omega]
    rw [hta] at hcore hp
    by_cases hn : 1 ≤ n
    · have hx : expandRaise v n = (v.passed.map fun p => L1Call.addHoleEverywhere p.1 p.2) ++ [L1Call.setAnchor n] := by
        unfold expandRaise; rw [ha, hsy]; simp [hn]
      rw [hx]
      obtain ⟨hpL, hcL⟩ := hp hn
      simp only [L1Call.applyAll, List.foldl_append, List.foldl_map, List.foldl_cons, List.foldl_nil, L1Call.apply,
        HStore.writeAnchor]
      exact ((hcore v.passed hpL hcL).withSynced _).raised
    · have hx : expandRaise v n = [L1Call.setAnchor n] := by
        unfold expandRaise; rw [ha, hsy]; simp [hn]
      rw [hx]
      simp only [L1Call.applyAll, List.foldl_cons, List.foldl_nil, L1Call.apply, HStore.writeAnchor]
      have hc0 : ∀ i, Cov ([] : List (Nat × Nat)) i ↔ t.hole i ∧ 0 + 1 ≤ i ∧ i ≤ n :=
        fun i => Iff.intro (fun ⟨_, h, _⟩ => absurd h List.not_mem_nil) (fun ⟨_, h1, h2⟩ => absurd (Nat.le_trans h1 h2) hn)
      have h0 := hcore [] (fun _ h => by cases h) hc0
      exact (h0.withSynced _).raised

/-! ### A thread's mark reads the covered ids only -/

theorem HStore.Same.raiseMark {a b : HStore} (h : a.Same b) (th : Nat) {P Q : List (Nat × Nat)} (hP : Proper P)
    (hQ : Proper Q) (hc : ∀ i, Cov P i ↔ Cov Q i) (top : Nat) : (a.raiseMark th P top).Same (b.raiseMark th Q top) := by
  have hfl : max (a.markOf th) a.anchor = max (b.markOf th) b.anchor := by
    rw [h.marks th]; unfold HStore.anchor; rw [h.synced]
  have hany : P.any (fun p => decide (top ≤ p.2)) = Q.any (fun p => decide (top ≤ p.2)) := by
    rw [Bool.eq_iff_iff, proper_any_iff hP, proper_any_iff hQ]
    exact ⟨fun ⟨i, h1, h2⟩ => ⟨i, h1, (hc i).mp h2⟩, fun ⟨i, h1, h2⟩ => ⟨i, h1, (hc i).mpr h2⟩⟩
  have hunc : ∀ lo hi, (uncovered (P ++ a.holesIn ((some th, 0) : Space)) lo hi == []) =
      (uncovered (Q ++ b.holesIn ((some th, 0) : Space)) lo hi == []) := by
    intro lo hi
    rw [Bool.eq_iff_iff, beq_iff_eq, beq_iff_eq, uncovered_nil_iff, uncovered_nil_iff]
    have : ∀ i, Cov (P ++ a.holesIn ((some th, 0) : Space)) i ↔ Cov (Q ++ b.holesIn ((some th, 0) : Space)) i := by
      intro i
      rw [cov_append, cov_append, hc i]
      exact or_congr Iff.rfl (h.holeIn _ i)
    exact forall_congr' fun i => imp_congr_right fun _ => imp_congr_right fun _ => this i
  unfold HStore.raiseMark
  simp only [hfl, hany, hunc]
  split
  · refine ⟨h.stored, h.synced, h.unverified, h.behind, fun th' => ?_, h.seeded, h.holes⟩
    unfold HStore.markOf
    by_cases he : th' = th
    · subst he; simp [List.lookup]
    · have hb : (th' == th) = false := by simpa using he
      simp only [List.lookup, hb, lookup_filter_ne_nat _ he]
      exact h.marks th'
  · exact h

/-! ### What the close takes -/

theorem proper_closeParts (v : CloseView) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    Proper (closeParts v answer closed n₀) := by
  unfold closeParts; rw [notCovered_uncovered]; exact proper_uncovered _ _ _

/-- The close's pieces cover the closed range but the view's holes in I-2's window. -/
theorem cov_closeParts (v : CloseView) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) (i : Nat) :
    Cov (closeParts v answer closed n₀) i ↔ (closed.1 ≤ i ∧ i ≤ closed.2) ∧
      ¬ ((keptWindow v.proven answer closed n₀).isSome ∧ Cov v.keptHoles i) := by
  unfold closeParts
  rw [notCovered_uncovered, cov_uncovered]
  split
  · rename_i hs; simp [hs]
  · rename_i hs; simp only [hs, Bool.false_eq_true, false_and, not_false_eq_true, and_true]
    simp [Cov]

/-- The model's I-2 window is the linked one over the newest id the space proves. -/
theorem keptBelowNewer_eq (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    keptBelowNewer s answer closed n₀ = keptWindow s.proven answer closed n₀ := rfl

theorem keptBelowNewerIn_eq (s : HStore) (m : Nat → List Space) (sp : Space) (answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) : keptBelowNewerIn s m sp answer closed n₀ = keptWindow (s.provenIn m sp) answer closed n₀ := rfl

/-- With a view whose holes cover the space's in the window, the close's pieces cover what the model's close takes. -/
theorem cov_closeParts_model {v : CloseView} {answer : List Nat} {closed : Nat × Nat} {n₀ : Nat} {H : List (Nat × Nat)}
    (hkv : ∀ lo hi, keptWindow v.proven answer closed n₀ = some (lo, hi) →
      ∀ i, Cov v.keptHoles i ↔ Cov H i ∧ lo ≤ i ∧ i ≤ hi) (i : Nat) :
    Cov (closeParts v answer closed n₀) i ↔ Cov (uncovered (clipTo H (keptWindow v.proven answer closed n₀)) closed.1 closed.2) i := by
  rw [cov_closeParts, cov_uncovered, cov_clipTo]
  apply and_congr Iff.rfl
  apply not_congr
  cases hk : keptWindow v.proven answer closed n₀ with
  | none => simp
  | some w =>
    obtain ⟨lo, hi⟩ := w
    simp only [Option.isSome_some, true_and, hkv lo hi hk i, Option.some.injEq, Prod.mk.injEq]
    constructor
    · rintro ⟨hh, h1, h2⟩; exact ⟨hh, lo, hi, ⟨rfl, rfl⟩, h1, h2⟩
    · rintro ⟨hh, _, _, ⟨rfl, rfl⟩, h1, h2⟩; exact ⟨hh, h1, h2⟩

/-- The close in one space: the model's `closeSkipping` and the moves' removal of the pieces cover alike. -/
theorem close_logic {Hs C W : Prop} : (Hs ∧ ¬ (C ∧ ¬ (Hs ∧ W))) ↔ (Hs ∧ (¬ C ∨ W)) := by
  by_cases hH : Hs <;> by_cases hC : C <;> by_cases hW : W <;> simp [hH, hC, hW]

/-! ### A main fill's close -/

/-- One piece of a main fill's close, as the moves write it: out of the main history and every tag, then the raise. -/
def closeMainStep (t : HStore) (p : Nat × Nat) : HStore := ((t.removeIn Space.main p.1 p.2).removeTags p.1 p.2).raised

theorem holeIn_closeMainStep (t : HStore) (p : Nat × Nat) (sp : Space) (i : Nat) :
    (closeMainStep t p).holeIn sp i ↔ t.holeIn sp i ∧ ¬ ((sp = Space.main ∨ sp ∈ tagSpaces) ∧ p.1 ≤ i ∧ i ≤ p.2) := by
  unfold closeMainStep
  rw [holeIn_raised, holeIn_removeTags, holeIn_removeIn]
  constructor
  · rintro ⟨⟨h, h1⟩, h2⟩
    refine ⟨h, fun ⟨hs, hr⟩ => ?_⟩
    rcases hs with rfl | hs
    · exact h1 ⟨rfl, hr⟩
    · exact h2 ⟨hs, hr⟩
  · rintro ⟨h, h1⟩
    exact ⟨⟨h, fun ⟨he, hr⟩ => h1 ⟨Or.inl he.symm, hr⟩⟩, fun ⟨hs, hr⟩ => h1 ⟨Or.inr hs, hr⟩⟩

theorem holeIn_foldl_closeMain (Q : List (Nat × Nat)) (t : HStore) (sp : Space) (i : Nat) :
    (Q.foldl closeMainStep t).holeIn sp i ↔ t.holeIn sp i ∧ ¬ ((sp = Space.main ∨ sp ∈ tagSpaces) ∧ Cov Q i) := by
  induction Q generalizing t with
  | nil => simp [Cov]
  | cons p rest ih =>
    rw [List.foldl_cons, ih, holeIn_closeMainStep, cov_cons]
    constructor
    · rintro ⟨⟨h, h1⟩, h2⟩
      refine ⟨h, fun ⟨hs, hc⟩ => ?_⟩
      rcases hc with hc | hc
      · exact h1 ⟨hs, hc⟩
      · exact h2 ⟨hs, hc⟩
    · rintro ⟨h, h1⟩
      exact ⟨⟨h, fun ⟨hs, hc⟩ => h1 ⟨hs, Or.inl hc⟩⟩, fun ⟨hs, hc⟩ => h1 ⟨hs, Or.inr hc⟩⟩

theorem seeded_foldl_closeMain (Q : List (Nat × Nat)) (t : HStore) (sp : Space) :
    (Q.foldl closeMainStep t).seeded sp = true ↔ t.seeded sp = true ∨ (Q ≠ [] ∧ sp ∈ tagSpaces) := by
  induction Q generalizing t with
  | nil => simp
  | cons p rest ih =>
    rw [List.foldl_cons, ih]
    have hstep : (closeMainStep t p).seeded sp = true ↔ t.seeded sp = true ∨ sp ∈ tagSpaces := by
      unfold closeMainStep
      have : (((t.removeIn Space.main p.1 p.2).removeTags p.1 p.2).raised).seeded sp =
          ((t.removeIn Space.main p.1 p.2).removeTags p.1 p.2).seeded sp := by
        unfold HStore.seeded; rw [raised_spaceHoles]
      rw [this, seeded_removeTags_iff, seeded_removeIn_iff]
      constructor
      · rintro ((h | ⟨_, h⟩) | h)
        · exact Or.inl h
        · exact absurd rfl h
        · exact Or.inr h
      · rintro (h | h)
        · exact Or.inl (Or.inl h)
        · exact Or.inr h
    rw [hstep]
    constructor
    · rintro ((h | h) | ⟨_, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
    · rintro (h | ⟨_, h⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr h)

/-- The moves' close and a store alike but for its anchor. -/
theorem foldl_closeMain_eq (Q : List (Nat × Nat)) (t : HStore) :
    ∃ y, Shell (Q.foldl closeMainStep t) { t with synced := y } := by
  induction Q generalizing t with
  | nil => exact ⟨t.synced, Shell.refl _⟩
  | cons p rest ih =>
    rw [List.foldl_cons]
    obtain ⟨y, hy⟩ := ih (closeMainStep t p)
    refine ⟨y, hy.trans ?_⟩
    have h1 : Shell ((t.removeIn Space.main p.1 p.2).removeTags p.1 p.2) t :=
      (shell_removeTags _ _ _).trans (shell_removeIn _ _ _ _)
    unfold closeMainStep
    rw [raised_shell]
    exact ⟨h1.stored, rfl, h1.unverified, h1.behind, h1.marks⟩

/-- The moves' anchor: the raise under the holes left, as the model raises once. -/
theorem synced_foldl_closeMain (Q : List (Nat × Nat)) (t : HStore) (hfix : t.raised.synced = t.synced) (Z : HStore)
    (hst : Z.stored = t.stored) (hsy : Z.synced = t.synced) (hh : ∀ i, Z.hole i ↔ t.hole i ∧ ¬ Cov Q i) :
    (Q.foldl closeMainStep t).synced = Z.raised.synced := by
  induction Q generalizing t Z with
  | nil =>
    simp only [List.foldl_nil]
    rw [← hfix]
    exact (raised_synced_congr (fun i => by rw [hst]) hsy (fun i => by rw [hh i]; simp [Cov])).symm
  | cons p rest ih =>
    rw [List.foldl_cons]
    have hX := (shell_removeTags (t.removeIn Space.main p.1 p.2) p.1 p.2).trans (shell_removeIn t Space.main p.1 p.2)
    have hmain : ∀ i, (closeMainStep t p).hole i ↔ t.hole i ∧ ¬ (p.1 ≤ i ∧ i ≤ p.2) := by
      intro i
      rw [← holeIn_main, ← holeIn_main, holeIn_closeMainStep]
      simp
    have hfix1 : (closeMainStep t p).raised.synced = (closeMainStep t p).synced := by
      unfold closeMainStep; exact raised_raised_synced _
    have hst1 : (closeMainStep t p).stored = t.stored := by unfold closeMainStep; rw [raised_stored, hX.stored]
    rw [ih (closeMainStep t p) hfix1 { Z with synced := (closeMainStep t p).synced } (by rw [hst1]; exact hst) rfl
      (fun i => by
        show Z.hole i ↔ _
        rw [hh i, hmain i, cov_cons]
        constructor
        · rintro ⟨h, hc⟩; exact ⟨⟨h, fun hr => hc (Or.inl hr)⟩, fun hr => hc (Or.inr hr)⟩
        · rintro ⟨⟨h, h1⟩, h2⟩; exact ⟨h, fun hc => hc.elim h1 h2⟩)]
    unfold closeMainStep
    exact raise_shrink _ Z (hst.trans hX.stored.symm) (hsy.trans hX.synced.symm) (fun i hz => by
      rw [← holeIn_main, holeIn_removeTags, holeIn_removeIn, holeIn_main]
      obtain ⟨h, hc⟩ := (hh i).mp hz
      exact ⟨⟨h, fun ⟨_, hr⟩ => hc ((cov_cons).mpr (Or.inl hr))⟩, fun ⟨hm, _⟩ => tagSpaces_ne _ hm rfl⟩)

theorem seeded_foldl_removeTags (P : List (Nat × Nat)) (t : HStore) (sp : Space) :
    (P.foldl (fun t p => t.removeTags p.1 p.2) t).seeded sp = true ↔ t.seeded sp = true ∨ (P ≠ [] ∧ sp ∈ tagSpaces) := by
  induction P generalizing t with
  | nil => simp
  | cons p rest ih =>
    rw [List.foldl_cons, ih, seeded_removeTags_iff]
    constructor
    · rintro ((h | h) | ⟨_, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
      · exact Or.inr ⟨List.cons_ne_nil _ _, h⟩
    · rintro (h | ⟨_, h⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr h)

theorem setHoles_eq (s : HStore) (l : List (Nat × Nat)) : ({ s with holes := l } : HStore) = s.withHolesIn Space.main l := by
  simp [HStore.withHolesIn]

theorem toSpace_main : (⟨0, 0, 0⟩ : SyncCore.Index.Space).toSpace = Space.main := by
  simp [SyncCore.Index.Space.toSpace, SyncCore.Index.threadOf, Space.main]

theorem closeFillIn_main_eq (s : HStore) (m : Nat → List Space) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    s.closeFillIn m Space.main answer closed n₀ =
      (uncovered (clipTo s.holes (keptBelowNewer s answer closed n₀)) closed.1 closed.2).foldl
        (fun t p => t.removeTags p.1 p.2) (s.closeFill answer closed n₀) := by
  unfold HStore.closeFillIn; rw [if_pos rfl]

/-- A main fill's close: the moves, read off the store after the page (the newest id it proves, and a list of ranges
covering its main holes in I-2's window), write the model's close up to `Same`. -/
theorem expandClose_main (m : Nat → List Space) (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat)
    (channel : Bool) (v : CloseView) (hfix : s.raised.synced = s.synced) (hpv : v.proven = s.proven)
    (hkv : ∀ lo hi, keptWindow v.proven answer closed n₀ = some (lo, hi) →
      ∀ i, Cov v.keptHoles i ↔ s.hole i ∧ lo ≤ i ∧ i ≤ hi) :
    (L1Call.applyAll m s (expandClose v ⟨0, 0, 0⟩ answer closed n₀ channel)).Same
      (WriteStep.apply m s (.closeFill ⟨0, 0, 0⟩ answer closed n₀ channel)) := by
  have hparts : L1Call.applyAll m s (expandClose v ⟨0, 0, 0⟩ answer closed n₀ channel) =
      (closeParts v answer closed n₀).foldl closeMainStep s := by
    simp only [expandClose, L1Call.applyAll, bne_self_eq_false, Bool.and_false, Bool.false_and, Bool.false_eq_true,
      ite_false, List.append_nil, List.foldl_map]
    refine foldl_congr_mem _ _ _ (fun p hp t => ?_) _
    have hp1 := proper_closeParts v answer closed n₀ p hp
    simp [L1Call.apply, closeMainStep, HStore.closeRangeWrite, show ¬ p.2 < p.1 by omega]
  rw [hparts]
  simp only [WriteStep.apply, toSpace_main, markAfter_main]
  rw [closeFillIn_main_eq]
  simp only [HStore.closeFill]
  rw [setHoles_eq]
  -- The pieces on both sides cover alike.
  have hk : keptBelowNewer s answer closed n₀ = keptWindow v.proven answer closed n₀ := by rw [keptBelowNewer_eq, hpv]
  have hcov : ∀ i, Cov (closeParts v answer closed n₀) i ↔
      Cov (uncovered (clipTo s.holes (keptBelowNewer s answer closed n₀)) closed.1 closed.2) i := by
    rw [hk]; exact cov_closeParts_model hkv
  have hwin : ∀ lo hi, keptBelowNewer s answer closed n₀ = some (lo, hi) → closed.1 ≤ lo ∧ lo ≤ hi ∧ hi ≤ closed.2 :=
    fun lo hi h => keptBelowNewer_window h
  -- What the model's close leaves in the main history.
  have hZ : ∀ i, (s.withHolesIn Space.main (closeSkipping s.holes closed (keptBelowNewer s answer closed n₀))).hole i ↔
      s.hole i ∧ ¬ Cov (closeParts v answer closed n₀) i := by
    intro i
    rw [← holeIn_main, holeIn_withHolesIn_same, inHole_closeSkipping _ _ _ hwin, hcov, cov_uncovered, cov_clipTo]
    exact close_logic.symm
  obtain ⟨y, hE⟩ := foldl_closeMain_eq (closeParts v answer closed n₀) s
  have hM : Shell ((uncovered (clipTo s.holes (keptBelowNewer s answer closed n₀)) closed.1 closed.2).foldl
      (fun t p => t.removeTags p.1 p.2)
      (s.withHolesIn Space.main (closeSkipping s.holes closed (keptBelowNewer s answer closed n₀))).raised)
      (s.withHolesIn Space.main (closeSkipping s.holes closed (keptBelowNewer s answer closed n₀))).raised :=
    shell_foldl (fun (t : HStore) (p : Nat × Nat) => t.removeTags p.1 p.2) (fun t p => shell_removeTags t p.1 p.2) _ _
  have hW := shell_withHolesIn s Space.main (closeSkipping s.holes closed (keptBelowNewer s answer closed n₀))
  have hR : ∀ X : HStore, X.raised.stored = X.stored ∧ X.raised.unverified = X.unverified ∧
      X.raised.behind = X.behind ∧ X.raised.marks = X.marks := fun X => by rw [raised_shell X]; exact ⟨rfl, rfl, rfl, rfl⟩
  have hnil := proper_nil_congr (proper_closeParts v answer closed n₀) (proper_uncovered _ _ _) hcov
  refine ⟨fun i => ?_, ?_, fun i => ?_, fun i => ?_, fun th => ?_, fun sp => ?_, fun sp i => ?_⟩
  · rw [hE.stored, hM.stored, (hR _).1, hW.stored]
  · rw [hM.synced, synced_foldl_closeMain _ s hfix _ hW.stored hW.synced hZ]
  · rw [hE.unverified, hM.unverified, (hR _).2.1, hW.unverified]
  · rw [hE.behind, hM.behind, (hR _).2.2.1, hW.behind]
  · unfold HStore.markOf; rw [hE.marks, hM.marks, (hR _).2.2.2, hW.marks]
  · have hsW : ((s.withHolesIn Space.main (closeSkipping s.holes closed (keptBelowNewer s answer closed n₀))).raised).seeded sp
        = s.seeded sp := by
      unfold HStore.seeded; rw [raised_spaceHoles]; simp [HStore.withHolesIn]
    rw [Bool.eq_iff_iff, seeded_foldl_closeMain, seeded_foldl_removeTags, hsW]
    simp only [ne_eq, hnil]
  · apply inHoleIn_eq_of_iff
    rw [holeIn_foldl_closeMain, holeIn_foldl_removeTags, holeIn_raised]
    by_cases hm : sp = Space.main
    · subst hm
      rw [holeIn_main, holeIn_main, hZ i]
      have hnt : Space.main ∉ tagSpaces := fun h => tagSpaces_ne _ h rfl
      constructor
      · rintro ⟨h, hc⟩; exact ⟨⟨h, fun hp => hc ⟨Or.inl rfl, hp⟩⟩, fun ⟨ht, _⟩ => hnt ht⟩
      · rintro ⟨⟨h, hp⟩, _⟩; exact ⟨h, fun ⟨_, hc⟩ => hp hc⟩
    · rw [holeIn_withHolesIn_other _ _ hm, hcov]
      constructor
      · rintro ⟨h, hc⟩; exact ⟨h, fun ⟨ht, hp⟩ => hc ⟨Or.inr ht, hp⟩⟩
      · rintro ⟨h, hc⟩
        refine ⟨h, fun ⟨hs, hp⟩ => ?_⟩
        rcases hs with he | ht
        · exact hm he
        · exact hc ⟨ht, hp⟩

/-! ### A thread's and any other space's close -/

theorem holeIn_foldl_removeFanAllIn (sps : List Space) (Q : List (Nat × Nat)) (t : HStore) (sp : Space) (i : Nat) :
    (Q.foldl (fun t p => t.removeFanAllIn sps p.1 p.2) t).holeIn sp i ↔
      t.holeIn sp i ∧ ¬ (sp ∈ sps ∧ t.reaches sp = true ∧ Cov Q i) := by
  induction Q generalizing t with
  | nil => simp [Cov]
  | cons p rest ih =>
    rw [List.foldl_cons, ih, holeIn_removeFanAllIn, reaches_removeFanAllIn, cov_cons]
    constructor
    · rintro ⟨⟨h, h1⟩, h2⟩
      refine ⟨h, fun ⟨hm, hr, hc⟩ => ?_⟩
      rcases hc with hc | hc
      · exact h1 ⟨hm, hr, hc⟩
      · exact h2 ⟨hm, hr, hc⟩
    · rintro ⟨h, h1⟩
      exact ⟨⟨h, fun ⟨hm, hr, hc⟩ => h1 ⟨hm, hr, Or.inl hc⟩⟩, fun ⟨hm, hr, hc⟩ => h1 ⟨hm, hr, Or.inr hc⟩⟩

/-- A fan-out's removal over spaces each a thread's tag space or written down already writes nothing down. -/
theorem seeded_foldl_removeFanAllIn (sps : List Space) (Q : List (Nat × Nat)) (t : HStore)
    (h : ∀ x ∈ sps, x.threadTag = true ∨ t.seeded x = true) (sp : Space) :
    (Q.foldl (fun t p => t.removeFanAllIn sps p.1 p.2) t).seeded sp = t.seeded sp := by
  induction Q generalizing t with
  | nil => rfl
  | cons p rest ih =>
    have hstep : ∀ x, (t.removeFanAllIn sps p.1 p.2).seeded x = t.seeded x := by
      intro x
      rw [Bool.eq_iff_iff, seeded_removeFanAllIn_iff]
      constructor
      · rintro (hx | ⟨hm, _, hr⟩)
        · exact hx
        · rcases h x hm with ht | hs
          · exact seeded_of_reaches ht hr
          · exact hs
      · exact Or.inl
    rw [List.foldl_cons, ih _ (fun x hx => by rw [hstep]; exact h x hx), hstep]

theorem holeIn_foldl_removeIn (x : Space) (Q : List (Nat × Nat)) (t : HStore) (sp : Space) (i : Nat) :
    (Q.foldl (fun t p => t.removeIn x p.1 p.2) t).holeIn sp i ↔ t.holeIn sp i ∧ ¬ (x = sp ∧ Cov Q i) := by
  induction Q generalizing t with
  | nil => simp [Cov]
  | cons p rest ih =>
    rw [List.foldl_cons, ih, holeIn_removeIn, cov_cons]
    constructor
    · rintro ⟨⟨h, h1⟩, h2⟩
      refine ⟨h, fun ⟨hm, hc⟩ => ?_⟩
      rcases hc with hc | hc
      · exact h1 ⟨hm, hc⟩
      · exact h2 ⟨hm, hc⟩
    · rintro ⟨h, h1⟩
      exact ⟨⟨h, fun ⟨hm, hc⟩ => h1 ⟨hm, Or.inl hc⟩⟩, fun ⟨hm, hc⟩ => h1 ⟨hm, Or.inr hc⟩⟩

theorem seeded_foldl_removeIn (x : Space) (Q : List (Nat × Nat)) (t : HStore) (hx : t.seeded x = true) (sp : Space) :
    (Q.foldl (fun t p => t.removeIn x p.1 p.2) t).seeded sp = t.seeded sp := by
  induction Q generalizing t with
  | nil => rfl
  | cons p rest ih =>
    have hstep : ∀ y, (t.removeIn x p.1 p.2).seeded y = t.seeded y := by
      intro y
      rw [Bool.eq_iff_iff, seeded_removeIn_iff]
      constructor
      · rintro (hy | ⟨rfl, _⟩)
        · exact hy
        · exact hx
      · exact Or.inl
    rw [List.foldl_cons, ih _ (by rw [hstep]; exact hx), hstep]

theorem threadSpaces_cases {th : Nat} {x : Space} (h : x ∈ HStore.threadSpaces th) :
    x = ((some th, 0) : Space) ∨ x ∈ HStore.threadTagSpaces th := by
  simpa [HStore.threadSpaces] using h

theorem toSpace_own {th : Nat} (h0 : th ≠ 0) : (⟨th, 0, 0⟩ : SyncCore.Index.Space).toSpace = ((some th, 0) : Space) := by
  simp [SyncCore.Index.Space.toSpace, SyncCore.Index.threadOf, h0]

/-- A space with a tag or a custom tag: not the main history, and no thread's own space below `customBase`. -/
theorem toSpace_other {sp : SyncCore.Index.Space} (h : sp.tag ≠ 0 ∨ sp.custom ≠ 0) :
    sp.toSpace ≠ Space.main ∧ ∀ th, sp.toSpace = ((some th, 0) : Space) → customBase ≤ th := by
  obtain ⟨th, tg, cu⟩ := sp
  simp only at h
  simp only [SyncCore.Index.Space.toSpace, SyncCore.Index.threadOf, Space.main]
  rcases h with ht | hc
  · constructor
    · intro he; simp only [Prod.mk.injEq] at he; exact ht he.2
    · intro th' he; simp only [Prod.mk.injEq] at he; exact absurd he.2 ht
  · have hpos : 0 < customBase * cu := Nat.mul_pos (by decide) (Nat.pos_of_ne_zero hc)
    rw [if_neg hc, if_neg (by omega)]
    constructor
    · intro he; simp at he
    · intro th' he
      simp only [Prod.mk.injEq, Option.some.injEq] at he
      rw [← he.1]
      exact Nat.le_trans (Nat.le_mul_of_pos_right _ (Nat.pos_of_ne_zero hc)) (Nat.le_add_right _ _)

theorem closeThreadTags_id (t : HStore) {x : Space} (h : ∀ th, x = ((some th, 0) : Space) → customBase ≤ th)
    (parts : List (Nat × Nat)) : t.closeThreadTags x parts = t := by
  obtain ⟨o, n⟩ := x
  cases o with
  | none => rfl
  | some th =>
    unfold HStore.closeThreadTags
    dsimp only
    rw [if_neg]
    rintro ⟨rfl, hc⟩
    exact absurd (h th rfl) (by omega)

theorem markAfter_own_none (s' s : HStore) (m : Nat → List Space) (th : Nat) (channel : Bool) {answer : List Nat}
    (hl : listMax answer = none) (closed : Nat × Nat) (n₀ : Nat) :
    s'.markAfter s m ((some th, 0) : Space) channel answer closed n₀ = s' := by
  simp only [HStore.markAfter, hl]

theorem markAfter_own_some (s' s : HStore) (m : Nat → List Space) (th : Nat) (channel : Bool) {answer : List Nat}
    {top : Nat} (hl : listMax answer = some top) (closed : Nat × Nat) (n₀ : Nat) :
    s'.markAfter s m ((some th, 0) : Space) channel answer closed n₀ =
      if channel then s'.raiseMark th (uncovered (clipTo (s.holesIn ((some th, 0) : Space))
        (keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀)) closed.1 closed.2) top else s' := by
  simp only [HStore.markAfter, hl]

/-- A channel thread's fill of its own space: the moves (the pieces out of the thread's spaces, then its mark) write the
model's close and mark up to `Same`. -/
theorem expandClose_own (m : Nat → List Space) (s : HStore) {th : Nat} (h0 : th ≠ 0) (hth : th < customBase)
    (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) (channel : Bool) (v : CloseView)
    (hseed : s.seeded ((some th, 0) : Space) = true) (hpv : v.proven = s.provenIn m ((some th, 0) : Space))
    (hkv : ∀ lo hi, keptWindow v.proven answer closed n₀ = some (lo, hi) →
      ∀ i, Cov v.keptHoles i ↔ s.holeIn ((some th, 0) : Space) i ∧ lo ≤ i ∧ i ≤ hi) :
    (L1Call.applyAll m s (expandClose v ⟨th, 0, 0⟩ answer closed n₀ channel)).Same
      (WriteStep.apply m s (.closeFill ⟨th, 0, 0⟩ answer closed n₀ channel)) := by
  have hne : (⟨th, 0, 0⟩ : SyncCore.Index.Space) ≠ ⟨0, 0, 0⟩ := fun he => h0 (by cases he; rfl)
  have hom : ((some th, 0) : Space) ≠ Space.main := by simp [Space.main]
  have hk : keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀ = keptWindow v.proven answer closed n₀ := by
    rw [keptBelowNewerIn_eq, hpv]
  have hcov : ∀ i, Cov (closeParts v answer closed n₀) i ↔ Cov (uncovered (clipTo (s.holesIn ((some th, 0) : Space))
      (keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀)) closed.1 closed.2) i := by
    rw [hk]; exact cov_closeParts_model hkv
  have hwin : ∀ lo hi, keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀ = some (lo, hi) →
      closed.1 ≤ lo ∧ lo ≤ hi ∧ hi ≤ closed.2 := fun lo hi h => by
    have := keptBelowNewerIn_window h; exact ⟨this.1, this.2.1, this.2.2.1⟩
  -- The close's moves.
  have hE0 : (closeParts v answer closed n₀).foldl (fun t p => L1Call.apply m t (.closeRange ⟨th, 0, 0⟩ p.1 p.2)) s =
      (closeParts v answer closed n₀).foldl (fun t p => t.removeFanAllIn (HStore.threadSpaces th) p.1 p.2) s := by
    refine foldl_congr_mem _ _ _ (fun p hp t => ?_) _
    have hp1 := proper_closeParts v answer closed n₀ p hp
    simp only [L1Call.apply, if_neg hne, HStore.closeRangeWrite, if_neg (show ¬ p.2 < p.1 by omega)]
    simp
  -- The model's close.
  have hM0 : s.closeFillIn m ((some th, 0) : Space) answer closed n₀ =
      (s.withHolesIn ((some th, 0) : Space) (closeSkipping (s.holesIn ((some th, 0) : Space)) closed
        (keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀))).closeThreadTags ((some th, 0) : Space)
        (uncovered (clipTo (s.holesIn ((some th, 0) : Space)) (keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀))
          closed.1 closed.2) := by
    unfold HStore.closeFillIn; rw [if_neg hom]
  obtain ⟨X, hX⟩ : ∃ X, X = s.withHolesIn ((some th, 0) : Space) (closeSkipping (s.holesIn ((some th, 0) : Space)) closed
    (keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀)) := ⟨_, rfl⟩
  obtain ⟨P, hP⟩ : ∃ P, P = uncovered (clipTo (s.holesIn ((some th, 0) : Space))
    (keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀)) closed.1 closed.2 := ⟨_, rfl⟩
  have hcovP : ∀ i, Cov (closeParts v answer closed n₀) i ↔ Cov P i := by rw [hP]; exact hcov
  have hXr : ∀ x, X.reaches x = s.reaches x := fun x => by
    rw [hX]; exact reaches_withHolesIn s x _ (reaches_of_plain s (own_plain th))
  have hsame0 : ((closeParts v answer closed n₀).foldl (fun t p => t.removeFanAllIn (HStore.threadSpaces th) p.1 p.2) s).Same
      (X.closeThreadTags ((some th, 0) : Space) P) := by
    refine HStore.Same.ofShell (shell_foldl (fun (t : HStore) (p : Nat × Nat) => t.removeFanAllIn (HStore.threadSpaces th) p.1 p.2)
      (fun t p => shell_removeFanAllIn t _ p.1 p.2) _ s)
      ((shell_closeThreadTags _ _ _).trans (by rw [hX]; exact shell_withHolesIn _ _ _))
      (HStore.Same.refl s) (fun sp => ?_) (fun sp i => ?_)
    · rw [seeded_foldl_removeFanAllIn _ _ s (fun x hx => by
        rcases threadSpaces_cases hx with rfl | ht
        · exact Or.inr hseed
        · exact Or.inl (threadTag_of_threadTagSpaces ht))]
      have hct : (X.closeThreadTags ((some th, 0) : Space) P).seeded sp = X.seeded sp := by
        unfold HStore.closeThreadTags
        dsimp only
        rw [if_pos ⟨rfl, hth⟩]
        exact seeded_foldl_removeFanAllIn _ _ X (fun x hx => Or.inl (threadTag_of_threadTagSpaces hx)) sp
      rw [hct, hX, Bool.eq_iff_iff, seeded_withHolesIn_iff]
      exact ⟨Or.inl, fun h => h.elim id fun ⟨he, _⟩ => he ▸ hseed⟩
    · rw [holeIn_foldl_removeFanAllIn, holeIn_closeThreadTags, hXr]
      by_cases hso : sp = ((some th, 0) : Space)
      · subst hso
        rw [hX, holeIn_withHolesIn_same, inHole_closeSkipping _ _ _ hwin, hcovP, hP, cov_uncovered, cov_clipTo,
          reaches_of_plain _ (own_plain th)]
        have hl := close_logic (Hs := s.holeIn ((some th, 0) : Space) i) (C := closed.1 ≤ i ∧ i ≤ closed.2)
          (W := ∃ lo hi, keptBelowNewerIn s m ((some th, 0) : Space) answer closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi)
        constructor
        · rintro ⟨h, hc⟩
          refine ⟨hl.mp ⟨h, fun hcw => hc ⟨List.mem_cons_self, rfl, hcw⟩⟩, ?_⟩
          rintro ⟨⟨th', he, _, hm⟩, _⟩
          simp only [Prod.mk.injEq, Option.some.injEq] at he
          obtain ⟨rfl, -⟩ := he
          exact own_not_threadTag _ _ hm
        · rintro ⟨h, _⟩
          have := hl.mpr h
          exact ⟨this.1, fun ⟨_, _, hc⟩ => this.2 hc⟩
      · rw [hX, holeIn_withHolesIn_other _ _ hso]
        by_cases htt : sp ∈ HStore.threadTagSpaces th
        · constructor
          · rintro ⟨h, hc⟩
            exact ⟨h, fun ⟨_, hr, hp⟩ => hc ⟨List.mem_cons_of_mem _ htt, hr, (hcovP i).mpr hp⟩⟩
          · rintro ⟨h, hc⟩
            exact ⟨h, fun ⟨_, hr, hp⟩ => hc ⟨⟨th, rfl, hth, htt⟩, hr, (hcovP i).mp hp⟩⟩
        · constructor
          · rintro ⟨h, _⟩
            refine ⟨h, fun ⟨⟨th', he, _, hm⟩, _⟩ => ?_⟩
            simp only [Prod.mk.injEq, Option.some.injEq] at he
            obtain ⟨rfl, -⟩ := he
            exact htt hm
          · rintro ⟨h, _⟩
            refine ⟨h, fun ⟨hm, _⟩ => ?_⟩
            rcases threadSpaces_cases hm with he | ht
            · exact hso he
            · exact htt ht
  -- The mark.
  have hcond : (channel && th != 0 && (0 : Nat) == 0 && (0 : Nat) == 0) = channel := by
    simp [show (th != 0) = true by simpa using h0]
  simp only [expandClose, hcond, L1Call.applyAll, List.foldl_append, List.foldl_map]
  rw [hE0]
  simp only [WriteStep.apply, toSpace_own h0, hM0]
  rw [← hX, ← hP]
  cases hl : listMax answer with
  | none =>
    rw [markAfter_own_none _ _ _ _ _ hl]
    cases channel <;> simpa using hsame0
  | some top =>
    rw [markAfter_own_some _ _ _ _ _ hl, ← hP]
    cases channel
    · simpa using hsame0
    · simp only [ite_true, Option.toList_some, List.map_cons, List.map_nil, List.foldl_cons, List.foldl_nil, L1Call.apply]
      exact hsame0.raiseMark th (proper_closeParts _ _ _ _) (by rw [hP]; exact proper_uncovered _ _ _) hcovP top

/-- A fill of a tag's or a custom tag's space: the moves (the pieces out of the space) write the model's close up to
`Same`; the model raises no mark there (a channel's custom tag's fill, which it would raise one for, is excluded by
`hcu`: custom tags are Saved Messages'). -/
theorem expandClose_other (m : Nat → List Space) (s : HStore) {sp : SyncCore.Index.Space} (hsp : sp.tag ≠ 0 ∨ sp.custom ≠ 0)
    (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) (channel : Bool) (v : CloseView)
    (hseed : s.seeded sp.toSpace = true) (hcu : channel = true → sp.tag = 0 → sp.custom = 0)
    (hpv : v.proven = s.provenIn m sp.toSpace)
    (hkv : ∀ lo hi, keptWindow v.proven answer closed n₀ = some (lo, hi) →
      ∀ i, Cov v.keptHoles i ↔ s.holeIn sp.toSpace i ∧ lo ≤ i ∧ i ≤ hi) :
    (L1Call.applyAll m s (expandClose v sp answer closed n₀ channel)).Same
      (WriteStep.apply m s (.closeFill sp answer closed n₀ channel)) := by
  obtain ⟨hom, hnt⟩ := toSpace_other hsp
  have hne : sp ≠ ⟨0, 0, 0⟩ := fun he => by subst he; simp at hsp
  have hnz : ¬ (sp.tag = 0 ∧ sp.custom = 0) := fun ⟨h1, h2⟩ => hsp.elim (· h1) (· h2)
  have hk : keptBelowNewerIn s m sp.toSpace answer closed n₀ = keptWindow v.proven answer closed n₀ := by
    rw [keptBelowNewerIn_eq, hpv]
  have hcov : ∀ i, Cov (closeParts v answer closed n₀) i ↔ Cov (uncovered (clipTo (s.holesIn sp.toSpace)
      (keptBelowNewerIn s m sp.toSpace answer closed n₀)) closed.1 closed.2) i := by
    rw [hk]; exact cov_closeParts_model hkv
  have hwin : ∀ lo hi, keptBelowNewerIn s m sp.toSpace answer closed n₀ = some (lo, hi) →
      closed.1 ≤ lo ∧ lo ≤ hi ∧ hi ≤ closed.2 := fun lo hi h => by
    have := keptBelowNewerIn_window h; exact ⟨this.1, this.2.1, this.2.2.1⟩
  have hE0 : (closeParts v answer closed n₀).foldl (fun t p => L1Call.apply m t (.closeRange sp p.1 p.2)) s =
      (closeParts v answer closed n₀).foldl (fun t p => t.removeIn sp.toSpace p.1 p.2) s := by
    refine foldl_congr_mem _ _ _ (fun p hp t => ?_) _
    have hp1 := proper_closeParts v answer closed n₀ p hp
    simp only [L1Call.apply, if_neg hne, HStore.closeRangeWrite, if_neg (show ¬ p.2 < p.1 by omega), if_neg hnz]
  have hcond : (channel && sp.thread != 0 && sp.tag == 0 && sp.custom == 0) = false := by
    rcases hsp with h | h <;> simp [h]
  -- The model writes the close alone.
  have hmark : ∀ s' : HStore, s'.markAfter s m sp.toSpace channel answer closed n₀ = s' := by
    intro s'
    unfold HStore.markAfter
    split
    · rename_i th top he _
      have hcb := hnt th he
      have htag : sp.tag = 0 := by
        have := congrArg Prod.snd he
        simpa [SyncCore.Index.Space.toSpace] using this
      cases channel
      · rfl
      · have hc0 := hcu rfl htag
        exact absurd hcb (by
          have := congrArg Prod.fst he
          simp only [SyncCore.Index.Space.toSpace, SyncCore.Index.threadOf, hc0, ite_true] at this
          split at this
          · simp at this
          · simp only [Option.some.injEq] at this; rw [← this]; omega)
    · rfl
  simp only [expandClose, hcond, Bool.false_eq_true, ite_false, List.append_nil, L1Call.applyAll, List.foldl_map]
  rw [hE0]
  simp only [WriteStep.apply, hmark]
  unfold HStore.closeFillIn
  rw [if_neg hom, closeThreadTags_id _ hnt]
  refine HStore.Same.ofShell (shell_foldl (fun (t : HStore) (p : Nat × Nat) => t.removeIn sp.toSpace p.1 p.2)
    (fun t p => shell_removeIn t _ p.1 p.2) _ s) (shell_withHolesIn _ _ _) (HStore.Same.refl s) (fun x => ?_) (fun x i => ?_)
  · rw [seeded_foldl_removeIn _ _ s hseed, Bool.eq_iff_iff, seeded_withHolesIn_iff]
    exact ⟨Or.inl, fun h => h.elim id fun ⟨he, _⟩ => he ▸ hseed⟩
  · rw [holeIn_foldl_removeIn]
    by_cases hx : x = sp.toSpace
    · subst hx
      rw [holeIn_withHolesIn_same, inHole_closeSkipping _ _ _ hwin, hcov, cov_uncovered, cov_clipTo]
      constructor
      · rintro ⟨h, hc⟩; exact close_logic.mp ⟨h, fun hcw => hc ⟨rfl, hcw⟩⟩
      · intro h; have := close_logic.mpr h; exact ⟨this.1, fun ⟨_, hc⟩ => this.2 hc⟩
    · rw [holeIn_withHolesIn_other _ _ hx]
      exact ⟨fun h => h.1, fun h => ⟨h, fun ⟨he, _⟩ => hx he.symm⟩⟩

/-- A fill's close in any space: the moves, read off the store after the page (the newest id its space proves, and a list
of ranges covering the space's holes in I-2's window), write the model's close and a channel thread's mark up to `Same`.
The store before the close is raised (Postbox raises at every write) and has the fill's space written down (the page's
store wrote it). -/
theorem expandClose_same (m : Nat → List Space) (s : HStore) (sp : SyncCore.Index.Space) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) (channel : Bool) (v : CloseView) (hth : sp.thread < customBase)
    (hfix : s.raised.synced = s.synced) (hseed : sp.toSpace ≠ Space.main → s.seeded sp.toSpace = true)
    (hcu : channel = true → sp.tag = 0 → sp.custom = 0)
    (hpv : v.proven = if sp = ⟨0, 0, 0⟩ then s.proven else s.provenIn m sp.toSpace)
    (hkv : ∀ lo hi, keptWindow v.proven answer closed n₀ = some (lo, hi) →
      ∀ i, Cov v.keptHoles i ↔ s.holeIn sp.toSpace i ∧ lo ≤ i ∧ i ≤ hi) :
    (L1Call.applyAll m s (expandClose v sp answer closed n₀ channel)).Same
      (WriteStep.apply m s (.closeFill sp answer closed n₀ channel)) := by
  by_cases hm : sp = ⟨0, 0, 0⟩
  · subst hm
    rw [if_pos rfl] at hpv
    rw [toSpace_main] at hkv
    exact expandClose_main m s answer closed n₀ channel v hfix hpv (fun lo hi hw i => by
      rw [hkv lo hi hw i, holeIn_main])
  · rw [if_neg hm] at hpv
    by_cases hz : sp.tag = 0 ∧ sp.custom = 0
    · obtain ⟨th, tg, cu⟩ := sp
      simp only at hz hth
      obtain ⟨rfl, rfl⟩ := hz
      have h0 : th ≠ 0 := fun h => hm (by rw [h])
      rw [toSpace_own h0] at hseed hpv hkv
      exact expandClose_own m s h0 hth answer closed n₀ channel v (hseed (by simp [Space.main])) hpv hkv
    · have hsp : sp.tag ≠ 0 ∨ sp.custom ≠ 0 := by
        by_cases ht : sp.tag = 0
        · exact Or.inr fun hc => hz ⟨ht, hc⟩
        · exact Or.inl ht
      exact expandClose_other m s hsp answer closed n₀ channel v (hseed (toSpace_other hsp).1) hcu hpv hkv

end Model
