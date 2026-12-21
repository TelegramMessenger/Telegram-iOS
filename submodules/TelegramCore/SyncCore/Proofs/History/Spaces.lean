import Proofs.History.Safety

/-!
G in every space (the no-hidden-gap plan's Task 3): in every reachable world, every server id of a space that a chat's
store neither stores nor holes there is above every id the store keeps in that space (`history_agrees_in_always`).

The invariant is P (`SpacesOk`): such an id is above what the space proves (`HStore.provenIn`: the space's newest stored
id, the chat's anchor, a thread's fill mark). G in the space follows at once. In the main history P is R1 and G, which
the main invariants give in every world (`hInvAll_always`); each step keeps P in the other spaces given the main
invariants of the worlds before and after it.
-/

namespace Model

open SyncCore SyncCore.History

/-! ### P -/

/-- P in one store, over the server ids `S` and their spaces `m`: an id of a space neither stored nor held there is above
what the space proves. -/
def PIn (m : Nat → List Space) (S : List Nat) (s : HStore) : Prop :=
  ∀ sp : Space, ∀ i ∈ S, sp ∈ m i → i ∉ s.stored → ¬ s.holeIn sp i → s.provenIn m sp < i

/-- P outside the main history (the part a step's own lemmas prove). -/
def POther (m : Nat → List Space) (S : List Nat) (s : HStore) : Prop :=
  ∀ sp : Space, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ s.stored → ¬ s.holeIn sp i → s.provenIn m sp < i

theorem PIn.other {m : Nat → List Space} {S : List Nat} {s : HStore} (h : PIn m S s) : POther m S s :=
  fun sp _ i hi hsp hs hh => h sp i hi hsp hs hh

theorem getD_listMax_lt {l : List Nat} {i : Nat} (hi : 0 < i) : (listMax l).getD 0 < i ↔ ∀ j ∈ l, j < i := by
  cases h : listMax l with
  | none => simp only [Option.getD_none]; rw [listMax_none h]; simpa using hi
  | some n =>
    simp only [Option.getD_some]
    exact ⟨fun hn j hj => Nat.lt_of_le_of_lt (listMax_ge h j hj) hn, fun hall => hall n (listMax_mem h)⟩

theorem newestIn_lt_iff {s : HStore} {m : Nat → List Space} {sp : Space} {i : Nat} (hi : 0 < i) :
    s.newestIn m sp < i ↔ ∀ j ∈ s.stored, sp ∈ m j → j < i := by
  unfold HStore.newestIn
  rw [getD_listMax_lt hi]
  simp only [List.mem_filter, List.contains_iff_mem, and_imp]

theorem provenIn_lt_iff {s : HStore} {m : Nat → List Space} {sp : Space} {i : Nat} (hi : 0 < i) :
    s.provenIn m sp < i ↔ (∀ j ∈ s.stored, sp ∈ m j → j < i) ∧ s.anchor < i ∧ s.markIn sp < i := by
  unfold HStore.provenIn
  rw [Nat.max_lt, Nat.max_lt, newestIn_lt_iff hi, and_assoc]

/-- G in a space from P: an id of the space neither stored nor held there is above every id stored in the space. -/
theorem PIn.g {m : Nat → List Space} {S : List Nat} {s : HStore} (h : PIn m S s) (hpos : ∀ i ∈ S, 0 < i)
    {sp : Space} {i : Nat} (hi : i ∈ S) (hsp : sp ∈ m i) (hs : i ∉ s.stored) (hh : ¬ s.holeIn sp i) :
    ∀ j ∈ s.stored, sp ∈ m j → j < i :=
  ((provenIn_lt_iff (hpos i hi)).mp (h sp i hi hsp hs hh)).1

theorem holeIn_main (s : HStore) (i : Nat) : s.holeIn Space.main i ↔ s.hole i := by
  simp [HStore.holeIn, HStore.hole, holesIn_main]

theorem markIn_main (s : HStore) : s.markIn Space.main = 0 := rfl

/-- P in the main history, from the main invariants: R1 puts an id at or below the anchor under a hole, G above every
stored id. -/
theorem pIn_main {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {c : HChat} (hc : c ∈ w.chats) {i : Nat}
    (hiS : i ∈ c.server) (hs : i ∉ (w.store c.peer).stored) (hh : ¬ (w.store c.peer).holeIn Space.main i) :
    (w.store c.peer).provenIn w.spacesOf Space.main < i := by
  rw [holeIn_main] at hh
  have hg := hAgrees_server_of hi h.unverified (fun c hc b hb hbs => (h.chat c hc).owed b hb hbs) c hc i hiS
  refine (provenIn_lt_iff (hi.pos c hc i hiS)).mpr ⟨fun j hj _ => ?_, ?_, ?_⟩
  · rcases hg with hg | hg | hg
    · exact absurd hg hs
    · exact absurd hg hh
    · exact hg j hj
  · refine Nat.lt_of_not_le fun hle => ?_
    rcases (h.chat c hc).r1 i hiS hle with h' | h'
    · exact hs h'
    · exact hh h'
  · rw [markIn_main]; exact hi.pos c hc i hiS

theorem PIn.of_other {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {c : HChat} (hc : c ∈ w.chats)
    (ho : POther w.spacesOf c.server (w.store c.peer)) : PIn w.spacesOf c.server (w.store c.peer) := by
  intro sp i hiS hsp hs hh
  by_cases hm : sp = Space.main
  · subst hm; exact pIn_main hi h hc hiS hs hh
  · exact ho sp hm i hiS hsp hs hh

/-! ### A message's spaces -/

/-- A message lies in the main history, a tag's space, its thread's own space or one of its thread's tag spaces (a
topic's media tab: D18 of the proved-store design). -/
def SpacesShape (m : Nat → List Space) : Prop :=
  ∀ i sp, sp ∈ m i → sp = Space.main ∨ sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0)) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th

theorem spacesShape (w : HistoryWorld) : SpacesShape w.spacesOf := by
  intro i sp h
  simp only [HistoryWorld.spacesOf, MsgSpaces.spaces, List.mem_cons, List.mem_append, List.mem_map,
    List.mem_flatMap, Option.mem_toList, List.mem_filter] at h
  rcases h with h | ⟨th, _, h | ⟨t, ⟨_, hc⟩, h⟩⟩ | ⟨t, ⟨_, hc⟩, h⟩
  · exact Or.inl h
  · exact Or.inr (Or.inr (Or.inl ⟨th, h⟩))
  · refine Or.inr (Or.inr (Or.inr ⟨th, ?_⟩))
    subst h
    simp only [HStore.threadTagSpaces, List.mem_map]
    exact ⟨t, by simpa using hc, rfl⟩
  · refine Or.inr (Or.inl ?_)
    subst h
    simp only [tagSpaces, List.mem_map]
    exact ⟨t, by simpa using hc, rfl⟩

/-- A message in one of a thread's tag spaces lies in the thread's own space too. -/
def ThreadTagSub (m : Nat → List Space) : Prop :=
  ∀ i th sp, sp ∈ HStore.threadTagSpaces th → sp ∈ m i → ((some th, 0) : Space) ∈ m i

theorem threadTagSub (w : HistoryWorld) : ThreadTagSub w.spacesOf := by
  intro i th sp hth h
  simp only [HStore.threadTagSpaces, List.mem_map] at hth
  obtain ⟨b, hb, rfl⟩ := hth
  have hb0 := hTags_ne_zero b hb
  simp only [HistoryWorld.spacesOf, MsgSpaces.spaces, List.mem_cons, List.mem_append, List.mem_map,
    List.mem_flatMap, Option.mem_toList, List.mem_filter] at h ⊢
  rcases h with h | ⟨th', hth', h | ⟨t, _, h⟩⟩ | ⟨t, _, h⟩
  · simp [Space.main] at h
  · simp only [Prod.mk.injEq, Option.some.injEq] at h; exact absurd h.2 hb0
  · simp only [Prod.mk.injEq, Option.some.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact Or.inr (Or.inl ⟨th', hth', Or.inl rfl⟩)
  · simp at h

theorem tagSpaces_fst {sp : Space} (h : sp ∈ tagSpaces) : sp.1 = none := by
  simp only [tagSpaces, List.mem_map] at h
  obtain ⟨t, _, rfl⟩ := h
  rfl

theorem markIn_tag (s : HStore) {sp : Space} (h : sp ∈ tagSpaces) : s.markIn sp = 0 := by
  obtain ⟨a, b⟩ := sp
  have : a = none := tagSpaces_fst h
  subst this; rfl

theorem markIn_thread (s : HStore) (th : Nat) : s.markIn ((some th, 0) : Space) = s.markOf th := rfl

/-- A thread's tag space has no fill mark (the mark is the thread's own space's). -/
theorem markIn_threadTag (s : HStore) {sp : Space} {th : Nat} (h : sp ∈ HStore.threadTagSpaces th) : s.markIn sp = 0 := by
  simp only [HStore.threadTagSpaces, List.mem_map] at h
  obtain ⟨b, hb, rfl⟩ := h
  cases b with
  | zero => exact absurd rfl (hTags_ne_zero 0 hb)
  | succ k => rfl

/-- A thread's own space is none of any thread's tag spaces. -/
theorem own_not_threadTag (th th' : Nat) : ((some th, 0) : Space) ∉ HStore.threadTagSpaces th' := by
  intro h
  simp only [HStore.threadTagSpaces, List.mem_map] at h
  obtain ⟨b, hb, he⟩ := h
  simp only [Prod.mk.injEq] at he
  exact hTags_ne_zero b hb he.2

/-! ### A space's holes through the store operations -/

theorem holeIn_withHolesIn_same (s : HStore) (sp : Space) (l : List (Nat × Nat)) (i : Nat) :
    (s.withHolesIn sp l).holeIn sp i ↔ ∃ h ∈ l, h.1 ≤ i ∧ i ≤ h.2 := by
  simp only [HStore.holeIn, holesIn_withHolesIn_same]

theorem holeIn_withHolesIn_other (s : HStore) {sp sp' : Space} (l : List (Nat × Nat)) (hne : sp' ≠ sp) (i : Nat) :
    (s.withHolesIn sp l).holeIn sp' i ↔ s.holeIn sp' i := by
  simp only [HStore.holeIn, holesIn_withHolesIn_other s l hne]

/-- A space other than the main history keeps its holes through a step that keeps the spaces' holes. -/
theorem holeIn_of_spaceHoles {s t : HStore} {sp : Space} (hsp : sp ≠ Space.main) (h : t.spaceHoles = s.spaceHoles)
    (i : Nat) : t.holeIn sp i ↔ s.holeIn sp i := by
  simp [HStore.holeIn, HStore.holesIn, hsp, h]

theorem holeIn_addIn (s : HStore) (sp' sp : Space) (lo hi i : Nat) :
    (s.addIn sp' lo hi).holeIn sp i ↔ s.holeIn sp i ∨ (sp' = sp ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.addIn
  by_cases he : sp' = sp
  · subst he
    rw [holeIn_withHolesIn_same, inHole_append_uncovered]
    simp [HStore.holeIn]
  · rw [holeIn_withHolesIn_other s _ (Ne.symm he)]
    simp [he]

theorem holeIn_removeIn (s : HStore) (sp' sp : Space) (lo hi i : Nat) :
    (s.removeIn sp' lo hi).holeIn sp i ↔ s.holeIn sp i ∧ ¬ (sp' = sp ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.removeIn
  by_cases he : sp' = sp
  · subst he
    rw [holeIn_withHolesIn_same, inHole_subtract]
    simp [HStore.holeIn]
  · rw [holeIn_withHolesIn_other s _ (Ne.symm he)]
    simp [he]

theorem holeIn_addAllIn (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) (i : Nat) :
    (s.addAllIn sps lo hi).holeIn sp i ↔ s.holeIn sp i ∨ (sp ∈ sps ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.addAllIn
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_addIn]
    simp only [List.mem_cons]
    constructor
    · rintro ((h | ⟨rfl, h⟩) | ⟨h1, h2⟩)
      · exact Or.inl h
      · exact Or.inr ⟨Or.inl rfl, h⟩
      · exact Or.inr ⟨Or.inr h1, h2⟩
    · rintro (h | ⟨rfl | h1, h2⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨rfl, h2⟩)
      · exact Or.inr ⟨h1, h2⟩

theorem holeIn_removeTags (s : HStore) (lo hi : Nat) (sp : Space) (i : Nat) :
    (s.removeTags lo hi).holeIn sp i ↔ s.holeIn sp i ∧ ¬ (sp ∈ tagSpaces ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.removeTags
  generalize tagSpaces = sps
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_removeIn]
    simp only [List.mem_cons]
    constructor
    · rintro ⟨⟨h, h1⟩, h2⟩
      refine ⟨h, ?_⟩
      rintro ⟨rfl | hm, hr⟩
      · exact h1 ⟨rfl, hr⟩
      · exact h2 ⟨hm, hr⟩
    · rintro ⟨h, h1⟩
      exact ⟨⟨h, fun ⟨he, hr⟩ => h1 ⟨Or.inl he.symm, hr⟩⟩, fun ⟨hm, hr⟩ => h1 ⟨Or.inr hm, hr⟩⟩

/-- `removeAllIn` takes `[lo, hi]` out of each of `sps`. -/
theorem holeIn_removeAllIn (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) (i : Nat) :
    (s.removeAllIn sps lo hi).holeIn sp i ↔ s.holeIn sp i ∧ ¬ (sp ∈ sps ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.removeAllIn
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_removeIn]
    simp only [List.mem_cons]
    constructor
    · rintro ⟨⟨h, h1⟩, h2⟩
      refine ⟨h, ?_⟩
      rintro ⟨rfl | hm, hr⟩
      · exact h1 ⟨rfl, hr⟩
      · exact h2 ⟨hm, hr⟩
    · rintro ⟨h, h1⟩
      exact ⟨⟨h, fun ⟨he, hr⟩ => h1 ⟨Or.inl he.symm, hr⟩⟩, fun ⟨hm, hr⟩ => h1 ⟨Or.inr hm, hr⟩⟩

/-! ### Lazy seeding: a fan-out reaches a thread's tag space only once it is seeded -/

theorem reaches_withHolesIn (s : HStore) {x : Space} (sp : Space) (l : List (Nat × Nat)) (hx : s.reaches x = true) :
    (s.withHolesIn x l).reaches sp = s.reaches sp := by
  by_cases hm : x = Space.main
  · subst hm; simp [HStore.withHolesIn, HStore.reaches, HStore.seeded]
  · by_cases he : sp = x
    · subst he
      have hl : (s.withHolesIn sp l).spaceHoles.lookup sp = some l := by
        simp [HStore.withHolesIn, hm, List.lookup]
      rw [hx]; unfold HStore.reaches HStore.seeded; rw [hl]; simp
    · have hl : (s.withHolesIn x l).spaceHoles.lookup sp = s.spaceHoles.lookup sp := by
        simp [HStore.withHolesIn, hm, List.lookup, show (sp == x) = false by simpa using he,
          lookup_filter_ne s.spaceHoles he]
      unfold HStore.reaches HStore.seeded; rw [hl]

theorem reaches_withHolesIn_other (s : HStore) {x sp : Space} (l : List (Nat × Nat)) (he : sp ≠ x) :
    (s.withHolesIn x l).reaches sp = s.reaches sp := by
  by_cases hm : x = Space.main
  · subst hm; simp [HStore.withHolesIn, HStore.reaches, HStore.seeded]
  · have hl : (s.withHolesIn x l).spaceHoles.lookup sp = s.spaceHoles.lookup sp := by
      simp [HStore.withHolesIn, hm, List.lookup, show (sp == x) = false by simpa using he,
        lookup_filter_ne s.spaceHoles he]
    unfold HStore.reaches HStore.seeded; rw [hl]

theorem reaches_addFanIn (s : HStore) (x sp : Space) (lo hi : Nat) : (s.addFanIn x lo hi).reaches sp = s.reaches sp := by
  unfold HStore.addFanIn; split
  · rename_i hx; unfold HStore.addIn; exact reaches_withHolesIn s sp _ hx
  · rfl

theorem reaches_removeFanIn (s : HStore) (x sp : Space) (lo hi : Nat) :
    (s.removeFanIn x lo hi).reaches sp = s.reaches sp := by
  unfold HStore.removeFanIn; split
  · rename_i hx; unfold HStore.removeIn; exact reaches_withHolesIn s sp _ hx
  · rfl

theorem reaches_addFanAllIn (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) :
    (s.addFanAllIn sps lo hi).reaches sp = s.reaches sp := by
  unfold HStore.addFanAllIn
  exact foldl_field (fun t => t.reaches sp) _ (fun t x => reaches_addFanIn t x sp lo hi) sps s

theorem reaches_removeFanAllIn (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) :
    (s.removeFanAllIn sps lo hi).reaches sp = s.reaches sp := by
  unfold HStore.removeFanAllIn
  exact foldl_field (fun t => t.reaches sp) _ (fun t x => reaches_removeFanIn t x sp lo hi) sps s

theorem holeIn_addFanIn (s : HStore) (sp' sp : Space) (lo hi i : Nat) :
    (s.addFanIn sp' lo hi).holeIn sp i ↔ s.holeIn sp i ∨ (sp' = sp ∧ s.reaches sp' = true ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.addFanIn
  split
  · rename_i hr
    rw [holeIn_addIn]
    constructor
    · rintro (h | ⟨he, h1, h2⟩)
      · exact Or.inl h
      · exact Or.inr ⟨he, hr, h1, h2⟩
    · rintro (h | ⟨he, _, h1, h2⟩)
      · exact Or.inl h
      · exact Or.inr ⟨he, h1, h2⟩
  · rename_i hr
    constructor
    · exact Or.inl
    · rintro (h | ⟨_, hr', _⟩)
      · exact h
      · exact absurd hr' hr

theorem holeIn_removeFanIn (s : HStore) (sp' sp : Space) (lo hi i : Nat) :
    (s.removeFanIn sp' lo hi).holeIn sp i ↔ s.holeIn sp i ∧ ¬ (sp' = sp ∧ s.reaches sp' = true ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.removeFanIn
  split
  · rename_i hr
    rw [holeIn_removeIn]
    constructor
    · rintro ⟨h, hn⟩; exact ⟨h, fun ⟨he, _, h1, h2⟩ => hn ⟨he, h1, h2⟩⟩
    · rintro ⟨h, hn⟩; exact ⟨h, fun ⟨he, h1, h2⟩ => hn ⟨he, hr, h1, h2⟩⟩
  · rename_i hr
    constructor
    · intro h; exact ⟨h, fun ⟨_, hr', _⟩ => hr hr'⟩
    · exact fun h => h.1

/-- A fan-out's addition: `[lo, hi]` in each of `sps` it reaches. -/
theorem holeIn_addFanAllIn (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) (i : Nat) :
    (s.addFanAllIn sps lo hi).holeIn sp i ↔ s.holeIn sp i ∨ (sp ∈ sps ∧ s.reaches sp = true ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.addFanAllIn
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_addFanIn, reaches_addFanIn]
    simp only [List.mem_cons]
    constructor
    · rintro ((h | ⟨rfl, hr, h⟩) | ⟨h1, hr, h2⟩)
      · exact Or.inl h
      · exact Or.inr ⟨Or.inl rfl, hr, h⟩
      · exact Or.inr ⟨Or.inr h1, hr, h2⟩
    · rintro (h | ⟨rfl | h1, hr, h2⟩)
      · exact Or.inl (Or.inl h)
      · exact Or.inl (Or.inr ⟨rfl, hr, h2⟩)
      · exact Or.inr ⟨h1, hr, h2⟩

/-- A fan-out's removal: `[lo, hi]` out of each of `sps` it reaches. -/
theorem holeIn_removeFanAllIn (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) (i : Nat) :
    (s.removeFanAllIn sps lo hi).holeIn sp i ↔
      s.holeIn sp i ∧ ¬ (sp ∈ sps ∧ s.reaches sp = true ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.removeFanAllIn
  induction sps generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_removeFanIn, reaches_removeFanIn]
    simp only [List.mem_cons]
    constructor
    · rintro ⟨⟨h, h1⟩, h2⟩
      refine ⟨h, ?_⟩
      rintro ⟨rfl | hm, hr⟩
      · exact h1 ⟨rfl, hr⟩
      · exact h2 ⟨hm, hr⟩
    · rintro ⟨h, h1⟩
      refine ⟨⟨h, fun ⟨he, hr⟩ => h1 ⟨Or.inl he.symm, ?_⟩⟩, fun ⟨hm, hr⟩ => h1 ⟨Or.inr hm, hr⟩⟩
      subst he; exact hr

theorem holeIn_addFanAllIn_of {s : HStore} (sps : List Space) (lo hi : Nat) {sp : Space} {i : Nat} (h : s.holeIn sp i) :
    (s.addFanAllIn sps lo hi).holeIn sp i :=
  (holeIn_addFanAllIn _ _ _ _ _ _).mpr (Or.inl h)

theorem holeIn_removeFanAllIn_sub {s : HStore} {sps : List Space} {lo hi : Nat} {sp : Space} {i : Nat}
    (h : (s.removeFanAllIn sps lo hi).holeIn sp i) : s.holeIn sp i :=
  ((holeIn_removeFanAllIn _ _ _ _ _ _).mp h).1

/-- A thread's own close into its tag spaces takes `parts` out of each seeded tag space of the thread `spf` names, nothing
else. -/
theorem holeIn_closeThreadTags (s : HStore) (spf : Space) (parts : List (Nat × Nat)) (sp : Space) (i : Nat) :
    (s.closeThreadTags spf parts).holeIn sp i ↔ s.holeIn sp i ∧
      ¬ ((∃ th, spf = ((some th, 0) : Space) ∧ th < customBase ∧ sp ∈ HStore.threadTagSpaces th) ∧ s.reaches sp = true ∧
        ∃ p ∈ parts, p.1 ≤ i ∧ i ≤ p.2) := by
  unfold HStore.closeThreadTags
  obtain ⟨o, n⟩ := spf
  cases o with
  | none => simp
  | some th =>
    dsimp only
    split
    · rename_i hn
      obtain ⟨rfl, hc⟩ := hn
      induction parts generalizing s with
      | nil => simp
      | cons p rest ih =>
        rw [List.foldl_cons, ih, holeIn_removeFanAllIn, reaches_removeFanAllIn]
        constructor
        · rintro ⟨⟨h, h1⟩, h2⟩
          refine ⟨h, fun ⟨⟨th', he, _, hm⟩, hr, q, hq, hq1, hq2⟩ => ?_⟩
          simp only [Prod.mk.injEq, Option.some.injEq] at he
          obtain ⟨rfl, -⟩ := he
          rcases List.mem_cons.mp hq with rfl | hq
          · exact h1 ⟨hm, hr, hq1, hq2⟩
          · exact h2 ⟨⟨_, rfl, hc, hm⟩, hr, q, hq, hq1, hq2⟩
        · rintro ⟨h, h1⟩
          exact ⟨⟨h, fun ⟨hm, hr, hq1, hq2⟩ => h1 ⟨⟨th, rfl, hc, hm⟩, hr, p, List.mem_cons_self, hq1, hq2⟩⟩,
            fun ⟨hm, hr, q, hq, hq1, hq2⟩ => h1 ⟨hm, hr, q, List.mem_cons_of_mem _ hq, hq1, hq2⟩⟩
    · rename_i hn
      constructor
      · intro h
        refine ⟨h, fun ⟨⟨th', he, hc, _⟩, _⟩ => hn ?_⟩
        simp only [Prod.mk.injEq, Option.some.injEq] at he
        obtain ⟨rfl, rfl⟩ := he
        exact ⟨rfl, hc⟩
      · exact fun h => h.1

/-- `addOthersEvery` only adds holes. -/
theorem holeIn_addOthersEvery_of (s : HStore) (lo hi : Nat) {sp : Space} {i : Nat} (h : s.holeIn sp i) :
    (s.addOthersEvery lo hi).holeIn sp i := by
  unfold HStore.addOthersEvery
  generalize s.writtenThreads = ths
  have h0 : (s.addAllIn tagSpaces lo hi).holeIn sp i := (holeIn_addAllIn _ _ _ _ _ _).mpr (Or.inl h)
  generalize s.addAllIn tagSpaces lo hi = t at h0
  induction ths generalizing t with
  | nil => exact h0
  | cons x rest ih =>
    simp only [List.foldl_cons]
    exact ih _ (holeIn_addFanAllIn_of _ _ _ ((holeIn_addIn _ _ _ _ _ _).mpr (Or.inl h0)))

/-- A space no hole was ever written for is one hole: every real id is under it. -/
theorem holeIn_unwritten {s : HStore} {sp : Space} (hsp : sp ≠ Space.main) (hl : s.spaceHoles.lookup sp = none)
    {i : Nat} (h1 : 1 ≤ i) (h2 : i ≤ topId) : s.holeIn sp i := by
  simp only [HStore.holeIn, HStore.holesIn, hsp, ite_false, hl, Option.getD_none, List.mem_singleton]
  exact ⟨_, rfl, h1, h2⟩

/-- A space a fan-out does not reach (a thread's tag space not seeded) is one hole over every real id. -/
theorem holeIn_of_not_reaches {s : HStore} {sp : Space} (h : ¬ s.reaches sp = true) {i : Nat} (h1 : 1 ≤ i)
    (h2 : i ≤ topId) : s.holeIn sp i := by
  have hne := ne_main_of_not_reaches h
  have hl : s.spaceHoles.lookup sp = none := by
    cases hl : s.spaceHoles.lookup sp with
    | none => rfl
    | some v => exact absurd (by unfold HStore.reaches HStore.seeded; rw [hl]; simp) h
  exact holeIn_unwritten hne hl h1 h2

/-- Over the real ids a fan-out's addition is `addAllIn`'s: a space it does not reach is one hole over them already. -/
theorem holeIn_addFanAllIn_b (s : HStore) (sps : List Space) (lo hi : Nat) (sp : Space) {i : Nat} (h1 : 1 ≤ i)
    (h2 : i ≤ topId) : (s.addFanAllIn sps lo hi).holeIn sp i ↔ s.holeIn sp i ∨ (sp ∈ sps ∧ lo ≤ i ∧ i ≤ hi) := by
  rw [holeIn_addFanAllIn]
  constructor
  · rintro (h | ⟨hm, _, hr⟩)
    · exact Or.inl h
    · exact Or.inr ⟨hm, hr⟩
  · rintro (h | ⟨hm, hr⟩)
    · exact Or.inl h
    · by_cases hre : s.reaches sp = true
      · exact Or.inr ⟨hm, hre, hr⟩
      · exact Or.inl (holeIn_of_not_reaches hre h1 h2)


theorem lookup_keys {l : List (Space × List (Nat × Nat))} {k : Space} {v : List (Nat × Nat)} (h : l.lookup k = some v) :
    k ∈ l.map (·.1) := by
  induction l with
  | nil => simp [List.lookup] at h
  | cons x rest ih =>
    obtain ⟨k', v'⟩ := x
    simp only [List.lookup] at h
    split at h
    · rename_i hk
      have : k = k' := by simpa using hk
      subst this; simp
    · exact List.mem_cons_of_mem _ (ih h)

/-- A thread with any space written down is among those `addOthersEvery` holes. -/
theorem mem_writtenThreads {s : HStore} {th n : Nat} (h : s.spaceHoles.lookup ((some th, n) : Space) ≠ none) :
    th ∈ s.writtenThreads := by
  cases hl : s.spaceHoles.lookup ((some th, n) : Space) with
  | none => exact absurd hl h
  | some v =>
    unfold HStore.writtenThreads
    exact List.mem_filterMap.mpr ⟨(some th, n), lookup_keys hl, rfl⟩

/-- A fold of steps each keeping a hole of `sp` over `i` keeps it. -/
theorem foldl_holeIn_keep {α : Type} (f : HStore → α → HStore) {sp : Space} {i : Nat}
    (hkeep : ∀ t y, t.holeIn sp i → (f t y).holeIn sp i) : ∀ (l : List α) (t : HStore), t.holeIn sp i →
      (l.foldl f t).holeIn sp i
  | [], _, h => h
  | y :: rest, t, h => foldl_holeIn_keep f hkeep rest _ (hkeep t y h)

/-- A fold whose step at `x ∈ l` holes `sp` over `i` (given `P`, which every step keeps), the others keeping it. -/
theorem foldl_holeIn_of_mem {α : Type} (f : HStore → α → HStore) (P : HStore → Prop) {sp : Space} {i : Nat}
    (hkeep : ∀ t y, t.holeIn sp i → (f t y).holeIn sp i) (hP : ∀ t y, P t → P (f t y)) {x : α}
    (hstep : ∀ t, P t → (f t x).holeIn sp i) : ∀ (l : List α), x ∈ l → ∀ t, P t → (l.foldl f t).holeIn sp i
  | [], hx, _, _ => absurd hx List.not_mem_nil
  | y :: rest, hx, t, ht => by
    rw [List.foldl_cons]
    by_cases hyx : y = x
    · subst hyx; exact foldl_holeIn_keep f hkeep rest _ (hstep t ht)
    · exact foldl_holeIn_of_mem f P hkeep hP hstep rest ((List.mem_cons.mp hx).resolve_left (fun h => hyx h.symm)) _
        (hP t y ht)

/-- `addOthersEvery` holes every tag over its range, every thread's own space written down above the thread's mark,
and every tag space of a thread written down over its range (a topic's media tab: the mark proves the thread's own space
only). -/
theorem holeIn_addOthersEvery_cover (s : HStore) {lo hi : Nat} {sp : Space} {i : Nat}
    (hsp : sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0) ∧ s.markOf th < i) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th)
    (h1 : lo ≤ i) (h2 : i ≤ hi) (hpos : 1 ≤ i) (htop : i ≤ topId) : (s.addOthersEvery lo hi).holeIn sp i := by
  by_cases h0 : s.holeIn sp i
  · exact holeIn_addOthersEvery_of s lo hi h0
  unfold HStore.addOthersEvery
  have hkeep : ∀ (t : HStore) (y : Nat), t.holeIn sp i →
      ((t.addIn ((some y, 0) : Space) (max lo (t.markOf y + 1)) hi).addFanAllIn (HStore.threadTagSpaces y) lo hi).holeIn
        sp i :=
    fun t y h => holeIn_addFanAllIn_of _ _ _ ((holeIn_addIn _ _ _ _ _ _).mpr (Or.inl h))
  rcases hsp with ht | ⟨th, rfl, hmk⟩ | ⟨th, hth⟩
  · exact foldl_holeIn_keep _ hkeep _ _ ((holeIn_addAllIn _ _ _ _ _ _).mpr (Or.inr ⟨ht, h1, h2⟩))
  · have hne : ((some th, 0) : Space) ≠ Space.main := by simp [Space.main]
    have hw : th ∈ s.writtenThreads := by
      cases hl : s.spaceHoles.lookup ((some th, 0) : Space) with
      | none => exact absurd (holeIn_unwritten hne hl hpos htop) h0
      | some v => exact mem_writtenThreads (by rw [hl]; simp)
    refine foldl_holeIn_of_mem _ (fun t : HStore => t.marks = s.marks) hkeep
      (fun t y ht => by rw [addFanAllIn_marks, addIn_marks, ht]) (fun t ht => ?_) _ hw _ (addAllIn_marks _ _ _ _)
    have hm : t.markOf th < i := by unfold HStore.markOf; rw [ht]; exact hmk
    exact holeIn_addFanAllIn_of _ _ _
      ((holeIn_addIn _ _ _ _ _ _).mpr (Or.inr ⟨rfl, Nat.max_le.mpr ⟨h1, hm⟩, h2⟩))
  · have hne : sp ≠ Space.main := threadTagSpaces_ne th sp hth
    have hsp1 : ∃ n, sp = ((some th, n) : Space) := by
      simp only [HStore.threadTagSpaces, List.mem_map] at hth
      obtain ⟨b, _, rfl⟩ := hth
      exact ⟨b, rfl⟩
    obtain ⟨n, hn⟩ := hsp1
    have hw : th ∈ s.writtenThreads := by
      cases hl : s.spaceHoles.lookup sp with
      | none => exact absurd (holeIn_unwritten hne hl hpos htop) h0
      | some v => rw [hn] at hl; exact mem_writtenThreads (n := n) (by rw [hl]; simp)
    exact foldl_holeIn_of_mem _ (fun _ => True) hkeep (fun _ _ _ => trivial)
      (fun t _ => (holeIn_addFanAllIn_b _ _ _ _ _ hpos htop).mpr (Or.inr ⟨hth, h1, h2⟩)) _ hw _ trivial

theorem holeIn_raised (s : HStore) (sp : Space) (i : Nat) : s.raised.holeIn sp i ↔ s.holeIn sp i := by
  simp only [HStore.holeIn, HStore.holesIn, raised_holes, raised_spaceHoles]

theorem markIn_of_marks {s t : HStore} (h : t.marks = s.marks) (sp : Space) : t.markIn sp = s.markIn sp := by
  obtain ⟨a, b⟩ := sp
  cases a <;> cases b <;> simp [HStore.markIn, HStore.markOf, h]

/-- The derived anchor passes no main hole above the anchor it rose from. -/
theorem raised_noHole (s : HStore) {i : Nat} (ha : s.anchor < i) (hle : i ≤ s.raised.anchor) : ¬ s.hole i := by
  intro hh
  unfold HStore.raised at hle
  split at hle
  · rename_i a n hsy hn
    have ha' : a < i := by simpa [HStore.anchor, hsy] using ha
    dsimp only at hle
    split at hle
    · simp only [HStore.anchor, Option.getD_some] at hle
      obtain ⟨l, hl, hli⟩ := lowest_le ha' hh
      rw [hl] at hle
      simp only [Option.map_some, Option.getD_some] at hle
      omega
    · omega
  · omega

/-- Where a store's anchor rose above `a`, every main hole it passed over an unstored id of `S` is a hole of `sp`. -/
def RiseCover (S : List Nat) (a : Nat) (X : HStore) (sp : Space) : Prop :=
  ∀ i ∈ S, a < i → i ≤ X.anchor → i ∉ X.stored → X.hole i → X.holeIn sp i

theorem riseCover_same {S : List Nat} {a : Nat} {X : HStore} {sp : Space} (h : X.anchor ≤ a) : RiseCover S a X sp :=
  fun _ _ ha hle _ _ => absurd (Nat.lt_of_lt_of_le ha hle) (by omega)

theorem RiseCover.raised {S : List Nat} {a : Nat} {X : HStore} {sp : Space} (h : RiseCover S a X sp) :
    RiseCover S a X.raised sp := by
  intro i hiS ha hle hs hh
  rw [raised_stored] at hs
  rw [hole_raised] at hh
  rw [holeIn_raised]
  by_cases hx : i ≤ X.anchor
  · exact h i hiS ha hx hs hh
  · exact absurd hh (raised_noHole X (by omega) hle)

/-- The anchor's part of P after a step: an id above the old anchor, neither stored nor held in `sp`, is above the new
one (R1 after the step, and the rise covered). -/
theorem anchor_lt_of {S : List Nat} {a : Nat} {F : HStore} {sp : Space} {i : Nat}
    (hr1 : ∀ i ∈ S, i ≤ F.anchor → i ∈ F.stored ∨ F.hole i) (hrc : RiseCover S a F sp)
    (hiS : i ∈ S) (hs : i ∉ F.stored) (hh : ¬ F.holeIn sp i) (ha : a < i) : F.anchor < i := by
  refine Nat.lt_of_not_le fun hle => ?_
  rcases hr1 i hiS hle with h' | h'
  · exact hs h'
  · exact hh (hrc i hiS ha hle hs h')

/-! ### Steps that store nothing new in a space -/

/-- A step that stores no new id, keeps the spaces' holes and the marks, and moves the anchor only by the derived raise
(a deletion; the store's other fields). -/
theorem POther.keep {m : Nat → List Space} {S S' : List Nat} {s X : HStore} (h : POther m S s)
    (hpos : ∀ i ∈ S', 0 < i) (hS : ∀ i ∈ S', i ∈ S) (hst : ∀ i ∈ S', i ∉ X.stored → i ∉ s.stored)
    (hsub : ∀ j ∈ X.stored, j ∈ s.stored) (hsh : X.spaceHoles = s.spaceHoles) (hmk : X.marks = s.marks)
    (ha : X.anchor = s.anchor)
    (hr1 : ∀ i ∈ S', i ≤ X.raised.anchor → i ∈ X.raised.stored ∨ X.raised.hole i) : POther m S' X.raised := by
  intro sp hsp i hiS hspi hs hh
  have hs0 : i ∉ X.stored := by rwa [raised_stored] at hs
  have hhs : ¬ s.holeIn sp i := by
    rwa [holeIn_raised, holeIn_of_spaceHoles hsp hsh] at hh
  have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i (hS i hiS) hspi (hst i hiS hs0) hhs)
  refine (provenIn_lt_iff (hpos i hiS)).mpr ⟨fun j hj hjs => ?_, ?_, ?_⟩
  · rw [raised_stored] at hj; exact hp.1 j (hsub j hj) hjs
  · exact anchor_lt_of hr1 (RiseCover.raised (riseCover_same (Nat.le_of_eq ha))) hiS hs hh (ha ▸ hp.2.1)
  · rw [markIn_of_marks (s := s) (t := X.raised) (by rw [raised_marks, hmk]) sp]; exact hp.2.2

/-- An owed id added (`missed`, a new message while the channel owes): the store but its `behind` unchanged, the new
id above what every space proves. -/
theorem POther.owe {m : Nat → List Space} {S : List Nat} {s : HStore} (h : POther m S s) {id : Nat}
    (hid : ∀ sp, s.provenIn m sp < id) (b : List Nat) :
    POther m (S ++ [id]) ({ s with behind := b } : HStore) := by
  intro sp hsp i hiS hspi hs hh
  rcases List.mem_append.mp hiS with hiS | hiS
  · exact h sp hsp i hiS hspi hs hh
  · rw [List.mem_singleton.mp hiS]; exact hid sp


/-! ### Through the derived raise -/

/-- A step's store `X` before the derived raise, with P's three parts at every id of a space neither stored nor held
there: P holds after the raise (R1 after it, and the raise passes no main hole). -/
theorem POther.raisedOf {m : Nat → List Space} {S : List Nat} {X : HStore} (hpos : ∀ i ∈ S, 0 < i)
    (hr1 : ∀ i ∈ S, i ≤ X.raised.anchor → i ∈ X.raised.stored ∨ X.raised.hole i)
    (hparts : ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ X.stored → ¬ X.holeIn sp i →
      (∀ j ∈ X.stored, sp ∈ m j → j < i) ∧ X.anchor < i ∧ X.markIn sp < i) : POther m S X.raised := by
  intro sp hsp i hiS hspi hs hh
  have hs0 : i ∉ X.stored := by rwa [raised_stored] at hs
  have hh0 : ¬ X.holeIn sp i := by rwa [holeIn_raised] at hh
  obtain ⟨h1, h2, h3⟩ := hparts sp hsp i hiS hspi hs0 hh0
  refine (provenIn_lt_iff (hpos i hiS)).mpr ⟨fun j hj hjs => ?_, ?_, ?_⟩
  · rw [raised_stored] at hj; exact h1 j hj hjs
  · exact anchor_lt_of hr1 (RiseCover.raised (riseCover_same (Nat.le_refl _))) hiS hs hh h2
  · rw [markIn_of_marks (s := X) (t := X.raised) (raised_marks X) sp]; exact h3

/-- A step after which every id of a space neither stored nor held there is gone: P's parts hold vacuously. -/
theorem parts_of_cover {m : Nat → List Space} {S : List Nat} {X : HStore}
    (hcov : ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ X.stored → X.holeIn sp i) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ X.stored → ¬ X.holeIn sp i →
      (∀ j ∈ X.stored, sp ∈ m j → j < i) ∧ X.anchor < i ∧ X.markIn sp < i :=
  fun sp hsp i hiS hspi hs hh => absurd (hcov sp hsp i hiS hspi hs) hh

theorem holeIn_foldl_addAllIn (l : List Nat) (f : Nat → List Space) (lo : Nat) (g : Nat → Nat) (s : HStore)
    (sp : Space) (i : Nat) :
    (l.foldl (fun t id => t.addAllIn (f id) lo (g id)) s).holeIn sp i ↔
      s.holeIn sp i ∨ ∃ id ∈ l, sp ∈ f id ∧ lo ≤ i ∧ i ≤ g id := by
  induction l generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_addAllIn]
    constructor
    · rintro ((h | h) | ⟨id, hid, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨x, by simp, h⟩
      · exact Or.inr ⟨id, by simp [hid], h⟩
    · rintro (h | ⟨id, hid, h⟩)
      · exact Or.inl (Or.inl h)
      · rcases List.mem_cons.mp hid with rfl | hid
        · exact Or.inl (Or.inr h)
        · exact Or.inr ⟨id, hid, h⟩

/-- A fold of fan-out additions (R2 below each new id in its spaces): each of `l`'s ranges in its spaces the fan-out
reaches (whether it reaches a space no fan-out changes). -/
theorem holeIn_foldl_addFanAllIn (l : List Nat) (f : Nat → List Space) (lo : Nat) (g : Nat → Nat) (s : HStore)
    (sp : Space) (i : Nat) :
    (l.foldl (fun t id => t.addFanAllIn (f id) lo (g id)) s).holeIn sp i ↔
      s.holeIn sp i ∨ (s.reaches sp = true ∧ ∃ id ∈ l, sp ∈ f id ∧ lo ≤ i ∧ i ≤ g id) := by
  induction l generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_addFanAllIn, reaches_addFanAllIn]
    constructor
    · rintro ((h | ⟨hm, hr, h⟩) | ⟨hr, id, hid, h⟩)
      · exact Or.inl h
      · exact Or.inr ⟨hr, x, by simp, hm, h⟩
      · exact Or.inr ⟨hr, id, by simp [hid], h⟩
    · rintro (h | ⟨hr, id, hid, hm, h⟩)
      · exact Or.inl (Or.inl h)
      · rcases List.mem_cons.mp hid with rfl | hid
        · exact Or.inl (Or.inr ⟨hm, hr, h⟩)
        · exact Or.inr ⟨hr, id, hid, hm, h⟩

/-- Over the real ids, `holeIn_foldl_addAllIn`'s: a space the fan-outs do not reach is one hole over them already. -/
theorem holeIn_foldl_addFanAllIn_b (l : List Nat) (f : Nat → List Space) (lo : Nat) (g : Nat → Nat) (s : HStore)
    (sp : Space) {i : Nat} (h1 : 1 ≤ i) (h2 : i ≤ topId) :
    (l.foldl (fun t id => t.addFanAllIn (f id) lo (g id)) s).holeIn sp i ↔
      s.holeIn sp i ∨ ∃ id ∈ l, sp ∈ f id ∧ lo ≤ i ∧ i ≤ g id := by
  rw [holeIn_foldl_addFanAllIn]
  constructor
  · rintro (h | ⟨_, h⟩)
    · exact Or.inl h
    · exact Or.inr h
  · rintro (h | h)
    · exact Or.inl h
    · by_cases hre : s.reaches sp = true
      · exact Or.inr ⟨hre, h⟩
      · exact Or.inl (holeIn_of_not_reaches hre h1 h2)

/-! ### Ids stored with R2's hole below them -/

/-- P's parts after a step that stores new ids each with R2's hole below it in its spaces, from just above the anchor
(a message stored out of order; a revalidation), and keeps the other holes, the marks and the anchor. -/
theorem parts_r2 {m : Nat → List Space} {S S' : List Nat} {s X : HStore} (h : POther m S s)
    (hpos : ∀ i ∈ S', 0 < i) (htop : ∀ i ∈ S', i ≤ topId) (hS : ∀ i ∈ S', i ∈ S)
    (hst : ∀ i ∈ S', i ∉ X.stored → i ∉ s.stored)
    (hnew : ∀ j ∈ X.stored, j ∉ s.stored → ∀ sp, sp ≠ Space.main → sp ∈ m j → ∀ i, s.anchor < i → i < j →
      i ≤ topId → X.holeIn sp i)
    (hmono : ∀ sp, sp ≠ Space.main → ∀ i, s.holeIn sp i → X.holeIn sp i) (hmk : X.marks = s.marks)
    (ha : X.anchor = s.anchor) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S', sp ∈ m i → i ∉ X.stored → ¬ X.holeIn sp i →
      (∀ j ∈ X.stored, sp ∈ m j → j < i) ∧ X.anchor < i ∧ X.markIn sp < i := by
  intro sp hsp i hiS hspi hs hh
  have hhs : ¬ s.holeIn sp i := fun h' => hh (hmono sp hsp i h')
  have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i (hS i hiS) hspi (hst i hiS hs) hhs)
  refine ⟨fun j hj hjs => ?_, ha ▸ hp.2.1, by rw [markIn_of_marks hmk sp]; exact hp.2.2⟩
  by_cases hjo : j ∈ s.stored
  · exact hp.1 j hjo hjs
  · refine Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun hij => hh (hnew j hj hjo sp hsp hjs i hp.2.1 hij (htop i hiS))) ?_
    rintro rfl; exact hs hj

/-- A message stored out of order (`foreignWrite`: `storeOutAllFresh`, R2 in each of its spaces). -/
theorem POther.storeOutAllFresh {m : Nat → List Space} {S : List Nat} {s : HStore} (h : POther m S s)
    (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (id : Nat)
    (hr1 : ∀ i ∈ S, i ≤ (s.storeOutAllFresh m id).raised.anchor →
      i ∈ (s.storeOutAllFresh m id).raised.stored ∨ (s.storeOutAllFresh m id).raised.hole i) :
    POther m S (s.storeOutAllFresh m id).raised := by
  have hme := storeOutAllFresh_mainEq s m id
  have hstX : ∀ j, j ∈ (s.storeOutAllFresh m id).stored ↔ j ∈ s.stored ∨ j = id := fun j => by
    rw [hme.stored]; simp [HStore.storeOutFresh]
  refine POther.raisedOf hpos hr1 (parts_r2 h hpos htop (fun i hi => hi)
    (fun i _ hs h' => hs ((hstX i).mpr (Or.inl h'))) ?_ ?_ (storeOutAllFresh_marks s m id) (by rw [hme.anchor]; rfl))
  · intro j hj hjo sp hsp hspj i hai hij hit
    have hjid : j = id := ((hstX j).mp hj).resolve_left hjo
    subst hjid
    unfold HStore.storeOutAllFresh
    exact (holeIn_addFanAllIn_b _ _ _ _ _ (by omega) hit).mpr
      (Or.inr ⟨List.mem_filter.mpr ⟨hspj, by simpa using hsp⟩, by omega, by omega⟩)
  · intro sp hsp i h'
    unfold HStore.storeOutAllFresh
    exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := s.storeOutFresh id) (s := s) hsp rfl i).mpr h')

/-- What a space proves reads its stored ids' spaces only. -/
theorem provenIn_congr {s : HStore} {m m' : Nat → List Space} (h : ∀ j ∈ s.stored, m' j = m j) (sp : Space) :
    s.provenIn m' sp = s.provenIn m sp := by
  have hf : s.stored.filter (fun i => (m' i).contains sp) = s.stored.filter (fun i => (m i).contains sp) :=
    List.filter_congr fun j hj => by rw [h j hj]
  unfold HStore.provenIn HStore.newestIn; rw [hf]

/-- A retag (`joinSpaces`): stored message `id` takes the spaces `m'` gives it, every other id keeps `m`'s; R2's hole
below it in each space it joins (P5 of the C4a.2 plan). -/
theorem POther.retag {m m' : Nat → List Space} {S : List Nat} {s : HStore} (h : POther m S s)
    (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) {id : Nat} (hid : id ∈ s.stored)
    (hm : ∀ i, i ≠ id → m' i = m i) {joined : List Space} (hjoin : ∀ sp ∈ m' id, sp ∉ m id → sp ∈ joined)
    (hme : MainEq (s.joinSpaces id joined) s)
    (hr1 : ∀ i ∈ S, i ≤ (s.joinSpaces id joined).raised.anchor →
      i ∈ (s.joinSpaces id joined).raised.stored ∨ (s.joinSpaces id joined).raised.hole i) :
    POther m' S (s.joinSpaces id joined).raised := by
  refine POther.raisedOf hpos hr1 fun sp hsp i hiS hspi hs hh => ?_
  have hs0 : i ∉ s.stored := by rwa [hme.stored] at hs
  have hne : i ≠ id := fun he => hs0 (he ▸ hid)
  have hspi0 : sp ∈ m i := hm i hne ▸ hspi
  have hh0 : ¬ s.holeIn sp i := fun h' => hh (by unfold HStore.joinSpaces; exact holeIn_addFanAllIn_of _ _ _ h')
  have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi0 hs0 hh0)
  refine ⟨fun j hj hjs => ?_, by rw [hme.anchor]; exact hp.2.1,
    by rw [markIn_of_marks (s := s) (t := s.joinSpaces id joined) (by simp [HStore.joinSpaces]) sp]; exact hp.2.2⟩
  rw [hme.stored] at hj
  by_cases hjid : j = id
  · subst hjid
    by_cases hold : sp ∈ m j
    · exact hp.1 j hj hold
    · rcases Nat.lt_or_ge j i with hlt | hge
      · exact hlt
      · exfalso
        have hij : i < j := Nat.lt_of_le_of_ne hge (fun he => hs0 (he ▸ hj))
        have h1 : 1 ≤ i := hpos i hiS
        apply hh
        unfold HStore.joinSpaces
        exact (holeIn_addFanAllIn_b _ _ _ _ _ h1 (htop i hiS)).mpr
          (Or.inr ⟨hjoin sp hjs hold, by have := hp.2.1; omega, by omega⟩)
  · exact hp.1 j hj (hm j hjid ▸ hjs)

/-- A revalidation's store (`validateStoreAll`: its page's new ids with R2 in their spaces, its gone deleted). -/
theorem POther.validate {m : Nat → List Space} {S : List Nat} {s : HStore} (h : POther m S s)
    (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (page gone found : List Nat) (hgone : ∀ i ∈ S, i ∉ gone)
    (hr1 : ∀ i ∈ S, i ≤ (validateStoreAll m s page gone found).raised.anchor →
      i ∈ (validateStoreAll m s page gone found).raised.stored ∨ (validateStoreAll m s page gone found).raised.hole i) :
    POther m S (validateStoreAll m s page gone found).raised := by
  have hme := validateStoreAll_mainEq m s page gone found
  have hstX : ∀ j, j ∈ (validateStoreAll m s page gone found).stored ↔
      (j ∈ s.stored ∧ j ∉ gone) ∨ (j ∈ page ∧ j ∉ s.stored) := fun j => by
    rw [hme.stored]; simp [validateStore]
  refine POther.raisedOf hpos hr1 (parts_r2 h hpos htop (fun i hi => hi)
    (fun i hi hs h' => hs ((hstX i).mpr (Or.inl ⟨h', hgone i hi⟩))) ?_ ?_ (validateStoreAll_marks m s page gone found)
    (by rw [hme.anchor]; rfl))
  · intro j hj hjo sp hsp hspj i hai hij hit
    have hjp : j ∈ page ∧ j ∉ s.stored := ((hstX j).mp hj).resolve_left fun h' => hjo h'.1
    unfold validateStoreAll
    exact (holeIn_foldl_addFanAllIn_b _ _ _ _ _ _ (by omega) hit).mpr
      (Or.inr ⟨j, List.mem_filter.mpr ⟨hjp.1, by simpa using hjp.2⟩, List.mem_filter.mpr ⟨hspj, by simpa using hsp⟩,
        by omega, by omega⟩)
  · intro sp hsp i h'
    unfold validateStoreAll
    exact (holeIn_foldl_addFanAllIn _ _ _ _ _ _ _).mpr
      (Or.inl ((holeIn_of_spaceHoles (t := validateStore s page gone found) (s := s) hsp rfl i).mpr h'))

/-! ### A gap -/

theorem gapped_spaceHoles (s : HStore) (lo hi next : Nat) : (s.gapped lo hi next).spaceHoles = s.spaceHoles := by
  unfold HStore.gapped; split
  · split <;> rfl
  · rfl

/-- A gap's anchor: raised over its hole, which every space shares from just above the old anchor, so an id above the
old anchor that `sp` does not hold after it is above the new one. -/
theorem gappedAll_anchor_lt {t : HStore} {lo hi next i : Nat} {sp : Space} (hpos : 1 ≤ i) (htop : i ≤ topId)
    (hsp : sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0) ∧ t.markOf th < i) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th) (ha : t.anchor < i)
    (hh : ¬ (t.gappedAll lo hi next).holeIn sp i) : (t.gappedAll lo hi next).anchor < i := by
  rw [(gappedAll_mainEq t lo hi next).anchor]
  have hsp' : sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0) ∧ (t.gapped lo hi next).markOf th < i) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th := by
    rcases hsp with h | ⟨th, rfl, h⟩ | h
    · exact Or.inl h
    · exact Or.inr (Or.inl ⟨th, rfl, by unfold HStore.markOf; rw [gapped_marks]; exact h⟩)
    · exact Or.inr (Or.inr h)
  unfold HStore.gappedAll at hh
  dsimp only at hh
  unfold HStore.gapped at hh hsp' ⊢
  cases hsy : t.synced with
  | none =>
    simp only [hsy] at ha ⊢
    simpa [HStore.anchor, hsy] using ha
  | some a =>
    have ha' : a < i := by simpa [HStore.anchor, hsy] using ha
    simp only [hsy] at hh hsp' ⊢
    by_cases hha : hi ≤ a
    · simp only [hha, ite_true]
      simpa [HStore.anchor] using ha'
    · simp only [hha, ite_false] at hh hsp' ⊢
      simp only [HStore.anchor, Option.getD_some]
      refine Nat.lt_of_not_le fun hle => hh ?_
      have h1 : i ≤ min hi (next - 1) := by
        rcases Nat.le_total a (min hi (next - 1)) with hc | hc
        · rw [Nat.max_eq_right hc] at hle; exact hle
        · rw [Nat.max_eq_left hc] at hle; omega
      have h2 : i ≤ hi := Nat.le_trans h1 (Nat.min_le_left _ _)
      exact holeIn_addOthersEvery_cover _ hsp' (Nat.le_trans (Nat.min_le_right _ _) ha') h2 hpos htop

/-- A gap (`gappedAll`): its hole in every space, the anchor raised over it. -/
theorem POther.gap {m : Nat → List Space} {S S' : List Nat} {s : HStore} (hshape : SpacesShape m)
    (h : POther m S s) (hpos : ∀ i ∈ S', 0 < i) (htop : ∀ i ∈ S', i ≤ topId) (hS : ∀ i ∈ S', i ∈ S)
    (u b : List Nat) (lo hi next : Nat)
    (hr1 : ∀ i ∈ S', i ≤ (({ s with unverified := u, behind := b } : HStore).gappedAll lo hi next).raised.anchor →
      i ∈ (({ s with unverified := u, behind := b } : HStore).gappedAll lo hi next).raised.stored ∨
        (({ s with unverified := u, behind := b } : HStore).gappedAll lo hi next).raised.hole i) :
    POther m S' (({ s with unverified := u, behind := b } : HStore).gappedAll lo hi next).raised := by
  refine POther.raisedOf hpos hr1 ?_
  intro sp hsp i hiS hspi hs hh
  have hme := gappedAll_mainEq ({ s with unverified := u, behind := b } : HStore) lo hi next
  have hstX : (({ s with unverified := u, behind := b } : HStore).gappedAll lo hi next).stored = s.stored := by
    rw [hme.stored, gapped_stored]
  have hmkX : (({ s with unverified := u, behind := b } : HStore).gappedAll lo hi next).marks = s.marks := by simp
  have hhs : ¬ s.holeIn sp i := fun h' => hh (by
    unfold HStore.gappedAll; dsimp only
    exact holeIn_addOthersEvery_of _ _ _
      ((holeIn_of_spaceHoles (t := ({ s with unverified := u, behind := b } : HStore).gapped lo hi next) (s := s) hsp
        (gapped_spaceHoles _ _ _ _) i).mpr h'))
  rw [hstX] at hs
  have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i (hS i hiS) hspi hs hhs)
  refine ⟨fun j hj hjs => hp.1 j (hstX ▸ hj) hjs, ?_, by rw [markIn_of_marks hmkX sp]; exact hp.2.2⟩
  refine gappedAll_anchor_lt (hpos i hiS) (htop i hiS) ?_ hp.2.1 hh
  rcases hshape i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
  · exact absurd h0 hsp
  · exact Or.inl h0
  · exact Or.inr (Or.inl ⟨th, rfl, by have := hp.2.2; rw [markIn_thread] at this; exact this⟩)

  · exact Or.inr (Or.inr ⟨th, hth⟩)
/-! ### A too-long answer -/

theorem lookup_of_not_reaches {s : HStore} {sp : Space} (h : ¬ s.reaches sp = true) : s.spaceHoles.lookup sp = none := by
  cases hl : s.spaceHoles.lookup sp with
  | none => rfl
  | some v => exact absurd (by unfold HStore.reaches HStore.seeded; rw [hl]; simp) h

/-- A read seeding a thread's tag space writes the one hole over every id it was already: every space's holes stay. -/
theorem holesIn_seedIn (s : HStore) (sp sp' : Space) : (s.seedIn sp).holesIn sp' = s.holesIn sp' := by
  unfold HStore.seedIn; split
  · rfl
  · rename_i h
    by_cases he : sp' = sp
    · subst he
      rw [holesIn_withHolesIn_same]
      simp [HStore.holesIn, ne_main_of_not_reaches h, lookup_of_not_reaches h]
    · exact holesIn_withHolesIn_other s _ he

theorem holeIn_seedIn (s : HStore) (sp sp' : Space) (i : Nat) : (s.seedIn sp).holeIn sp' i ↔ s.holeIn sp' i := by
  simp only [HStore.holeIn, holesIn_seedIn]

/-- What a store proves outside the main history carries to one alike in the main history, with its marks and at least
its holes. -/
theorem parts_of_more_holes {m : Nat → List Space} {S : List Nat} {X T : HStore} (hme : MainEq X T)
    (hmk : X.marks = T.marks) (hh : ∀ sp i, T.holeIn sp i → X.holeIn sp i)
    (hp : ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ T.stored → ¬ T.holeIn sp i →
      (∀ j ∈ T.stored, sp ∈ m j → j < i) ∧ T.anchor < i ∧ T.markIn sp < i) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ X.stored → ¬ X.holeIn sp i →
      (∀ j ∈ X.stored, sp ∈ m j → j < i) ∧ X.anchor < i ∧ X.markIn sp < i := by
  intro sp hsp i hi hspi hs hh'
  rw [hme.stored] at hs ⊢
  have hA : X.anchor = T.anchor := by unfold HStore.anchor; rw [hme.synced]
  have hM : X.markIn sp = T.markIn sp := by unfold HStore.markIn HStore.markOf; rw [hmk]
  rw [hA, hM]
  exact hp sp hsp i hi hspi hs fun h => hh' (hh sp i h)

/-- Seeding each of `l` and adding `[lo, hi]` there keeps every hole. -/
theorem holeIn_foldl_seedIn_addIn {sp : Space} {i : Nat} (l : List Space) (lo hi : Nat) :
    ∀ (u : HStore), u.holeIn sp i → (l.foldl (fun u sp' => (u.seedIn sp').addIn sp' lo hi) u).holeIn sp i := by
  induction l with
  | nil => intro u h; exact h
  | cons x rest ih =>
    intro u h
    simp only [List.foldl_cons]
    exact ih _ ((holeIn_addIn _ _ _ _ _ _).mpr (Or.inl ((holeIn_seedIn _ _ _ _).mpr h)))

/-- A forum's topic list reset (C4b.2a) keeps every hole: it adds holes, and a seed writes the one hole over every id
an unseeded space was already. -/
theorem holeIn_topicListReset_of {s : HStore} {m : Nat → List Space} {topics : List Nat} {sp : Space} {i : Nat}
    (h : s.holeIn sp i) : (s.topicListReset m topics).holeIn sp i := by
  unfold HStore.topicListReset
  induction topics generalizing s with
  | nil => exact h
  | cons th rest ih =>
    simp only [List.foldl_cons]
    exact ih (holeIn_foldl_seedIn_addIn _ _ _ _ ((holeIn_addIn _ _ _ _ _ _).mpr (Or.inl h)))

theorem tooLongStore_spaceHoles (s : HStore) (server : List Nat) : (tooLongStore s server).spaceHoles = s.spaceHoles := by
  rw [tooLongStore_spaceHoles']; rfl

/-- A tag's clear from `x` up keeps every hole below `x`. -/
theorem holeIn_clearTagsAboveIf_of {s : HStore} {c : Bool} {x : Nat} {sp : Space} {i : Nat} (h : s.holeIn sp i)
    (hi : i < x) : (s.clearTagsAboveIf c x).holeIn sp i := by
  unfold HStore.clearTagsAboveIf; split
  · unfold HStore.clearTagsAbove; split
    · exact (holeIn_removeTags _ _ _ _ _).mpr ⟨h, fun ⟨_, h1, _⟩ => by omega⟩
    · exact h
  · exact h

/-- A too-long answer (`tooLongStoreAll`): every server id above the old anchor is stored or under its hole in every
space, and below it P held already; so no id of a space is left neither stored nor held there. -/
theorem cover_tooLong {m : Nat → List Space} {S : List Nat} {s : HStore} (hshape : SpacesShape m)
    (h : POther m S s) (hsorted : S.Pairwise (· < ·)) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ (tooLongStoreAll m s S).stored →
      (tooLongStoreAll m s S).holeIn sp i := by
  intro sp hsp i hiS hspi hs
  have hme := tooLongStoreAll_mainEq m s S
  have hstX : ∀ j, j ∈ (tooLongStoreAll m s S).stored ↔ j ∈ s.stored ∨ (j ∈ S.reverse.take hCount ∧ j ∉ s.stored) :=
    fun j => by rw [hme.stored]; simp [tooLongBase]
  -- the answer stores its top, so an id it leaves unstored lies below it, under the tags' clear (H1)
  have hlt : ∀ t, listMax S = some t → i < t := fun t ht => by
    refine Nat.lt_of_le_of_ne (listMax_ge ht i hiS) fun he => hs ((hstX i).mpr ?_)
    subst he
    by_cases hts : i ∈ s.stored
    · exact Or.inl hts
    · exact Or.inr ⟨listMax_mem_reverse_take hsorted ht (by decide), hts⟩
  have hmono : s.holeIn sp i → (tooLongStoreAll m s S).holeIn sp i := fun h' => by
    have h0 := (holeIn_of_spaceHoles (t := tooLongStore s S) (s := s) hsp (tooLongStore_spaceHoles s S) i).mpr h'
    have hf := (holeIn_foldl_addFanAllIn ((S.reverse.take hCount).filter fun i => !s.stored.contains i)
      (fun id => (m id).filter (· != Space.main)) (s.anchor + 1) (fun id => id - 1) (tooLongStore s S) sp i).mpr
      (Or.inl h0)
    unfold tooLongStoreAll; dsimp only
    split
    · refine (holeIn_addIn _ _ _ _ _ _).mpr (Or.inl (holeIn_addOthersEvery_of _ _ _ ?_))
      split
      · rename_i top htop; exact holeIn_clearTagsAboveIf_of hf (hlt top htop)
      · exact hf
    · split
      · rename_i top htop; exact holeIn_clearTagsAboveIf_of hf (hlt top htop)
      · exact hf
  by_cases h0 : s.holeIn sp i
  · exact hmono h0
  have hs0 : i ∉ s.stored := fun h' => hs ((hstX i).mpr (Or.inl h'))
  have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 h0)
  rcases tooLong_covers hsorted ⟨by simpa [HStore.anchor] using hp.2.1, htop i hiS⟩ hiS with hn | ⟨hr, hhr, h1, h2⟩
  · exact absurd ((hstX i).mpr (Or.inr ⟨hn, hs0⟩)) hs
  · unfold tooLongStoreAll; dsimp only
    cases ht : tooLongHole s.synced S with
    | none => rw [ht] at hhr; cases hhr
    | some hr' =>
      rw [ht] at hhr
      simp only [Option.toList_some, List.mem_singleton] at hhr
      subst hhr
      refine (holeIn_addIn _ _ _ _ _ _).mpr (Or.inl (holeIn_addOthersEvery_cover _ ?_ h1 h2 (hpos i hiS) (htop i hiS)))
      rcases hshape i sp hspi with h0' | h0' | ⟨th, rfl⟩ | ⟨th, hth⟩
      · exact absurd h0' hsp
      · exact Or.inl h0'
      · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
        have := hp.2.2; rw [markIn_thread] at this
        have hm := foldl_field (·.marks)
          (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
          (fun t _ => addFanAllIn_marks t _ _ _) ((S.reverse.take hCount).filter (fun i => !s.stored.contains i))
          (tooLongStore s S)
        unfold HStore.markOf
        split <;> (try rw [clearTagsAboveIf_marks]) <;> rw [hm, tooLongStore_marks] <;> exact this


      · exact Or.inr (Or.inr ⟨th, hth⟩)
/-- A confirming chat's account reset (`accountResetStoreAll`): every space holed from 1 (a thread's above its mark,
which P puts below every id it does not hold), the top stored, and only tags' holes from the top up gone; so every
server id of a space the store lacks is held there. -/
theorem cover_accountReset {m : Nat → List Space} {S0 S : List Nat} {s : HStore} (hshape : SpacesShape m)
    (h : POther m S0 s) (hsub : ∀ i ∈ S, i ∈ S0) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ (accountResetStoreAll m s S).stored →
      (accountResetStoreAll m s S).holeIn sp i := by
  intro sp hsp i hiS hspi hs
  have hlt : ∀ t, listMax S = some t → i < t := fun t ht => by
    have hle := listMax_ge ht i hiS
    refine Nat.lt_of_le_of_ne hle fun he => hs ?_
    exact ((accountReset_some m s ht).1 i).mpr ⟨Or.inr he, hle⟩
  have hs0 : i ∉ s.stored := fun h' => hs (by
    cases ht : listMax S with
    | none => rw [(accountReset_none m s ht).1]; exact h'
    | some t => exact ((accountReset_some m s ht).1 i).mpr ⟨Or.inl h', listMax_ge ht i hiS⟩)
  unfold accountResetStoreAll
  dsimp only
  generalize hA0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } :
    HStore).addOthersEvery 1 topId = A0
  have hcov0 : A0.holeIn sp i := by
    rw [← hA0]
    by_cases h0 : s.holeIn sp i
    · exact holeIn_addOthersEvery_of _ _ _ ((holeIn_of_spaceHoles (s := s) hsp (by rfl) i).mpr h0)
    · have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i (hsub i hiS) hspi hs0 h0)
      refine holeIn_addOthersEvery_cover _ ?_ (hpos i hiS) (htop i hiS) (hpos i hiS) (htop i hiS)
      rcases hshape i sp hspi with h0' | h0' | ⟨th, rfl⟩ | ⟨th, hth⟩
      · exact absurd h0' hsp
      · exact Or.inl h0'
      · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
        have := hp.2.2; rw [markIn_thread] at this
        exact this
      · exact Or.inr (Or.inr ⟨th, hth⟩)
  split
  · rename_i t ht
    generalize hA1 : (if A0.stored.contains t = true then A0 else A0.storeOutAllFresh m t) = A1
    have h1 : A1.holeIn sp i := by
      rw [← hA1]; split
      · exact hcov0
      · unfold HStore.storeOutAllFresh
        exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh t) (s := A0) hsp rfl i).mpr hcov0)
    rw [holeIn_removeTags]
    refine ⟨(holeIn_of_spaceHoles (s := A1) hsp (by rfl) i).mpr h1, fun ⟨_, h2, _⟩ => ?_⟩
    have := hlt t ht
    omega
  · exact hcov0

/-- The stale-answer reset's write (`accountResetPastStoreAll`) outside the main history: every space is holed from 1 (a
thread's above its mark, which P puts below every id it does not hold), so an unstored server id of a space is under a
hole of it afterwards (nothing is cleared above the top; the last premise is its users'). -/
theorem accountResetPast_holeIn {m : Nat → List Space} (hshape : SpacesShape m) {S : List Nat} {s : HStore}
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (top : Nat) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ s.stored →
      (i < top ∨ (∃ j ∈ s.stored, top < j) ∨ sp ∉ tagSpaces) → (accountResetPastStoreAll m s top).holeIn sp i := by
  intro sp hsp i hiS hspi hs0 _
  unfold accountResetPastStoreAll
  dsimp only
  generalize hA0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } :
    HStore).addOthersEvery 1 topId = A0
  have hcov0 : A0.holeIn sp i := by
    rw [← hA0]
    by_cases h0 : s.holeIn sp i
    · exact holeIn_addOthersEvery_of _ _ _ ((holeIn_of_spaceHoles (s := s) hsp (by rfl) i).mpr h0)
    · have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 h0)
      refine holeIn_addOthersEvery_cover _ ?_ (hpos i hiS) (htop i hiS) (hpos i hiS) (htop i hiS)
      rcases hshape i sp hspi with h0' | h0' | ⟨th, rfl⟩ | ⟨th, hth⟩
      · exact absurd h0' hsp
      · exact Or.inl h0'
      · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
        have := hp.2.2; rw [markIn_thread] at this
        exact this
      · exact Or.inr (Or.inr ⟨th, hth⟩)
  generalize hA1 : (if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top) = A1
  have h1 : A1.holeIn sp i := by
    rw [← hA1]; split
    · exact hcov0
    · unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh top) (s := A0) hsp rfl i).mpr hcov0)
  exact (holeIn_of_spaceHoles (s := A1) hsp rfl i).mpr h1

/-- The no-top stale-answer reset's write (`accountResetPastNoTopAll`) outside the main history: every space is holed
from 1 (a thread's above its mark, which P puts below every id it does not hold), so an unstored server id of a space is
under a hole of it afterwards. -/
theorem accountResetPastNoTop_holeIn {m : Nat → List Space} (hshape : SpacesShape m) {S : List Nat} {s : HStore}
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ s.stored → (accountResetPastNoTopAll s).holeIn sp i := by
  intro sp hsp i hiS hspi hs0
  unfold accountResetPastNoTopAll
  dsimp only
  generalize hA0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } :
    HStore).addOthersEvery 1 topId = A0
  have hcov0 : A0.holeIn sp i := by
    rw [← hA0]
    by_cases h0 : s.holeIn sp i
    · exact holeIn_addOthersEvery_of _ _ _ ((holeIn_of_spaceHoles (s := s) hsp (by rfl) i).mpr h0)
    · have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 h0)
      refine holeIn_addOthersEvery_cover _ ?_ (hpos i hiS) (htop i hiS) (hpos i hiS) (htop i hiS)
      rcases hshape i sp hspi with h0' | h0' | ⟨th, rfl⟩ | ⟨th, hth⟩
      · exact absurd h0' hsp
      · exact Or.inl h0'
      · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
        have := hp.2.2; rw [markIn_thread] at this
        exact this
      · exact Or.inr (Or.inr ⟨th, hth⟩)
  exact (holeIn_of_spaceHoles (s := A0) hsp rfl i).mpr hcov0

/-- A channel's account reset's hole (`channelResetHoles`) outside the main history: every space is holed from 1 (a
thread's above its mark, which P puts below every id it does not hold), so an unstored server id of a space is under a
hole of it. -/
theorem channelResetHoles_holeIn {m : Nat → List Space} (hshape : SpacesShape m) {S : List Nat} {s : HStore}
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ s.stored → (channelResetHoles s).holeIn sp i := by
  intro sp hsp i hiS hspi hs0
  unfold channelResetHoles
  by_cases h0 : s.holeIn sp i
  · exact holeIn_addOthersEvery_of _ _ _ ((holeIn_of_spaceHoles (s := s) hsp (by rfl) i).mpr h0)
  · have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 h0)
    refine holeIn_addOthersEvery_cover _ ?_ (hpos i hiS) (htop i hiS) (hpos i hiS) (htop i hiS)
    rcases hshape i sp hspi with h0' | h0' | ⟨th, rfl⟩ | ⟨th, hth⟩
    · exact absurd h0' hsp
    · exact Or.inl h0'
    · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
      have := hp.2.2; rw [markIn_thread] at this
      exact this

    · exact Or.inr (Or.inr ⟨th, hth⟩)
/-- The answer's top stored onto a store and the holes from it up cleared when `c` (`chTopClear`), outside the main
history: a hole of a space stays, but a tag's from the top up when the clear ran and nothing is stored above the top. -/
theorem chTopClear_holeIn (m : Nat → List Space) (s0 : HStore) (c : Bool) (top : Nat) {sp : Space}
    (hsp : sp ≠ Space.main) {i : Nat} (h0 : s0.holeIn sp i)
    (hk : i < top ∨ (∃ j ∈ s0.stored, top < j) ∨ sp ∉ tagSpaces ∨ c = false) :
    (chTopClear m s0 c top).holeIn sp i := by
  unfold chTopClear
  generalize hA1 : channelResetTop m s0 top = A1
  have h1 : A1.holeIn sp i := by
    rw [← hA1]; unfold channelResetTop; split
    · exact h0
    · unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := s0.storeOutFresh top) (s := s0) hsp rfl i).mpr h0)
  have hA1s : ∀ j ∈ s0.stored, j ∈ A1.stored := fun j hj => by
    rw [← hA1]; unfold channelResetTop; split
    · exact hj
    · rw [(storeOutAllFresh_mainEq _ _ _).stored]; simp [HStore.storeOutFresh, hj]
  obtain ⟨hh, hce⟩ := clearAboveIf_eq A1 c top
  rw [hce]
  have h1' : ({ A1 with holes := hh } : HStore).holeIn sp i :=
    (holeIn_of_spaceHoles (t := ({ A1 with holes := hh } : HStore)) (s := A1) hsp rfl i).mpr h1
  unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
  split
  · rename_i hc
    split
    · rename_i hall
      rw [holeIn_removeTags]
      refine ⟨h1', fun ⟨htag, hle, _⟩ => ?_⟩
      rcases hk with hk | ⟨j, hj, hjt⟩ | hk | hk
      · omega
      · have := List.all_eq_true.mp hall j (hA1s j hj)
        simp at this; omega
      · exact hk htag
      · rw [hk] at hc; cases hc
    · exact h1'
  · exact h1'

/-- A write of the answer's top onto a channel's reset hole (`chTopClear`), then anything that keeps what is stored and
the other spaces' holes, its anchor at most the top when the clear ran over a store holding nothing above the top: an
unstored server id of a space outside its holes there is a tag's above the top, so above everything stored, the anchor
and the tag's mark (0). -/
theorem chTopClear_parts {m : Nat → List Space} (hshape : SpacesShape m) {S : List Nat} {s : HStore}
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (c : Bool) (top : Nat) {X : HStore}
    (hXs : X.stored = (chTopClear m (channelResetHoles s) c top).stored)
    (hXh : X.spaceHoles = (chTopClear m (channelResetHoles s) c top).spaceHoles)
    (hXa : c = true → (∀ j ∈ s.stored, j ≤ top) → X.anchor ≤ top) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ X.stored → ¬ X.holeIn sp i →
      (∀ j ∈ X.stored, sp ∈ m j → j < i) ∧ X.anchor < i ∧ X.markIn sp < i := by
  intro sp hsp i hiS hspi hs hh
  obtain ⟨h0s, _, _, _, _⟩ := channelResetHoles_facts s
  obtain ⟨bs, _, _, _, _⟩ := chTopClear_facts m (channelResetHoles s) c top
  rw [h0s] at bs
  rw [hXs] at hs
  have hs0 : i ∉ s.stored := fun h' => hs ((bs i).mpr (Or.inl h'))
  have hit : i ≠ top := fun e => hs ((bs i).mpr (Or.inr e))
  have hhB : ¬ (chTopClear m (channelResetHoles s) c top).holeIn sp i := fun h' =>
    hh ((holeIn_of_spaceHoles (t := X) (s := chTopClear m (channelResetHoles s) c top) hsp hXh i).mpr h')
  have hcov0 := channelResetHoles_holeIn hshape h hpos htop sp hsp i hiS hspi hs0
  by_cases hk : i < top ∨ (∃ j ∈ (channelResetHoles s).stored, top < j) ∨ sp ∉ tagSpaces ∨ c = false
  · exact absurd (chTopClear_holeIn m _ c top hsp hcov0 hk) hhB
  · have hgt : top < i := Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun h' => hk (Or.inl h')) (Ne.symm hit)
    have hnk : ∀ j ∈ s.stored, j ≤ top := fun j hj =>
      Nat.le_of_not_lt fun h' => hk (Or.inr (Or.inl ⟨j, by rw [h0s]; exact hj, h'⟩))
    have hspt : sp ∈ tagSpaces := Decidable.byContradiction fun h' => hk (Or.inr (Or.inr (Or.inl h')))
    have hc : c = true := by
      cases hcc : c
      · exact absurd (Or.inr (Or.inr (Or.inr hcc))) hk
      · rfl
    refine ⟨fun j hj _ => ?_, Nat.lt_of_le_of_lt (hXa hc hnk) hgt, ?_⟩
    · rw [hXs] at hj
      rcases (bs j).mp hj with hj | rfl
      · exact Nat.lt_of_le_of_lt (hnk j hj) hgt
      · exact hgt
    · obtain ⟨t, _, rfl⟩ := List.mem_map.mp hspt
      simp only [HStore.markIn]
      exact hpos i hiS

/-- `chTopClear`'s write, a top's store and the clear above it over the reset's holes, holes every unstored id of a
space that is not owed, when every server id above the top is stored or owed (the reset's condition): below the top or
where no clear ran its hole stays, and above it the id is stored or owed (phase C4i). -/
theorem chTopClear_conf {m : Nat → List Space} (hshape : SpacesShape m) {S : List Nat} {s : HStore}
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (c : Bool) (top : Nat) {X : HStore}
    (hXs : X.stored = (chTopClear m (channelResetHoles s) c top).stored)
    (hXh : X.spaceHoles = (chTopClear m (channelResetHoles s) c top).spaceHoles)
    (hXb : ∀ b ∈ s.behind, top < b → b ∈ X.behind)
    (hcond : ∀ i ∈ S, top < i → i ∈ s.stored ∨ i ∈ s.behind) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ X.stored → i ∉ X.behind → X.holeIn sp i := by
  intro sp hsp i hiS hspi hs hb
  refine Classical.byContradiction fun hh => ?_
  obtain ⟨h0s, _, _, _, _⟩ := channelResetHoles_facts s
  obtain ⟨bs, _, _, _, _⟩ := chTopClear_facts m (channelResetHoles s) c top
  rw [h0s] at bs
  rw [hXs] at hs
  have hs0 : i ∉ s.stored := fun h' => hs ((bs i).mpr (Or.inl h'))
  have hit : i ≠ top := fun e => hs ((bs i).mpr (Or.inr e))
  have hhB : ¬ (chTopClear m (channelResetHoles s) c top).holeIn sp i := fun h' =>
    hh ((holeIn_of_spaceHoles (t := X) (s := chTopClear m (channelResetHoles s) c top) hsp hXh i).mpr h')
  have hcov0 := channelResetHoles_holeIn hshape h hpos htop sp hsp i hiS hspi hs0
  by_cases hk : i < top ∨ (∃ j ∈ (channelResetHoles s).stored, top < j) ∨ sp ∉ tagSpaces ∨ c = false
  · exact hhB (chTopClear_holeIn m _ c top hsp hcov0 hk)
  · have hgt : top < i := Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun h' => hk (Or.inl h')) (Ne.symm hit)
    rcases hcond i hiS hgt with h' | h'
    · exact hs0 h'
    · exact hb (hXb i h' hgt)

/-- A channel's account reset holes every unstored server id of a space that it leaves not owed (phase C4i: a
channel's `ConfOk`). -/
theorem channelReset_conf {m : Nat → List Space} (hshape : SpacesShape m) {S : List Nat} {s : HStore}
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (how : ChannelResetHow)
    (hcond : ChannelResetCond S s how) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ (channelResetStoreAll m s how).stored →
      i ∉ (channelResetStoreAll m s how).behind → (channelResetStoreAll m s how).holeIn sp i := by
  obtain ⟨h0s, _, h0b, _, _⟩ := channelResetHoles_facts s
  have hcov := channelResetHoles_holeIn hshape h hpos htop
  cases how with
  | unlisted =>
    intro sp hsp i hiS hspi hs _
    rw [channelResetStoreAll_unlisted] at hs ⊢
    exact hcov sp hsp i hiS hspi (by rw [h0s] at hs; exact hs)
  | dropAnchor =>
    intro sp hsp i hiS hspi hs _
    rw [channelResetStoreAll_dropAnchor] at hs ⊢
    exact (holeIn_of_spaceHoles (s := channelResetHoles s) hsp rfl i).mpr
      (hcov sp hsp i hiS hspi (by change i ∉ (channelResetHoles s).stored at hs; rw [h0s] at hs; exact hs))
  | past top =>
    obtain ⟨_, _, cb, _, _⟩ :=
      chTopClear_facts m (channelResetHoles s) ((channelResetHoles s).clearsAbove top) top
    rw [channelResetStoreAll_past]
    exact chTopClear_conf hshape h hpos htop _ top rfl rfl (fun b hb _ => by rw [cb, h0b]; exact hb) hcond.2
  | atAnswer top =>
    obtain ⟨_, _, cb, _, _⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [channelResetStoreAll_atAnswer]
    split
    · exact chTopClear_conf hshape h hpos htop true top rfl rfl
        (fun b hb _ => by show b ∈ (chTopClear m (channelResetHoles s) true top).behind; rw [cb, h0b]; exact hb)
        (fun i hi hlt => Or.inr (hcond.2 i hi hlt))
    · exact chTopClear_conf hshape h hpos htop true top rfl rfl (fun b hb _ => by rw [cb, h0b]; exact hb)
        (fun i hi hlt => Or.inr (hcond.2 i hi hlt))
  | ahead top =>
    obtain ⟨_, _, cb, _, _⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [channelResetStoreAll_ahead]
    exact chTopClear_conf hshape h hpos htop true top rfl rfl
      (fun b hb hlt => List.mem_filter.mpr ⟨by rw [cb, h0b]; exact hb, decide_eq_true hlt⟩)
      (fun i hi hlt => Or.inr (hcond.2 i hi hlt))
  | fresh top =>
    obtain ⟨_, _, cb, _, _⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [channelResetStoreAll_fresh]
    exact chTopClear_conf hshape h hpos htop true top rfl rfl
      (fun b hb hlt => List.mem_filter.mpr ⟨by rw [cb, h0b]; exact hb, decide_eq_true hlt⟩)
      (fun i hi hlt => Or.inr (hcond.2 i hi hlt))

/-- A channel's account reset (`channelResetStoreAll`) outside the main history: an unstored server id of a space is
under a hole of it, but a tag's above the answer's top where the clear ran, which lies above everything stored, the
anchor and the tag's mark. -/
theorem channelReset_parts {m : Nat → List Space} (hshape : SpacesShape m) {S : List Nat} {s : HStore}
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) (how : ChannelResetHow) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ (channelResetStoreAll m s how).stored →
      ¬ (channelResetStoreAll m s how).holeIn sp i →
      (∀ j ∈ (channelResetStoreAll m s how).stored, sp ∈ m j → j < i) ∧ (channelResetStoreAll m s how).anchor < i ∧
        (channelResetStoreAll m s how).markIn sp < i := by
  obtain ⟨h0s, _, _, h0y, _⟩ := channelResetHoles_facts s
  have hcov := channelResetHoles_holeIn hshape h hpos htop
  cases how with
  | unlisted =>
    rw [channelResetStoreAll_unlisted]
    exact parts_of_cover fun sp hsp i hiS hspi hs => hcov sp hsp i hiS hspi (by rw [h0s] at hs; exact hs)
  | dropAnchor =>
    rw [channelResetStoreAll_dropAnchor]
    exact parts_of_cover fun sp hsp i hiS hspi hs =>
      (holeIn_of_spaceHoles (s := channelResetHoles s) hsp rfl i).mpr
        (hcov sp hsp i hiS hspi (by change i ∉ (channelResetHoles s).stored at hs; rw [h0s] at hs; exact hs))
  | past top =>
    rw [channelResetStoreAll_past]
    obtain ⟨_, _, _, by', _⟩ :=
      chTopClear_facts m (channelResetHoles s) ((channelResetHoles s).clearsAbove top) top
    refine chTopClear_parts hshape h hpos htop _ top rfl rfl fun hc _ => ?_
    unfold HStore.anchor; rw [by', h0y]
    unfold HStore.clearsAbove at hc; rw [h0y] at hc
    cases hsy : s.synced with
    | none => simp
    | some a => rw [hsy] at hc; simp at hc ⊢; omega
  | atAnswer top =>
    rw [channelResetStoreAll_atAnswer]
    obtain ⟨bs, _, _, by', _⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0s] at bs
    have hTs : ∀ i, i ∈ (channelResetTop m (channelResetHoles s) top).stored ↔ i ∈ s.stored ∨ i = top := fun i => by
      have e : (chTopClear m (channelResetHoles s) true top).stored = (channelResetTop m (channelResetHoles s) top).stored := by
        unfold chTopClear; rw [(clearTagsAboveIf_mainEq _ _ _).stored, clearAboveIf_stored]
      rw [← e]; exact bs i
    split
    · refine chTopClear_parts hshape h hpos htop true top rfl rfl fun _ _ => ?_
      show ((chTopClear m (channelResetHoles s) true top).synced.map (min · top)).getD 0 ≤ top
      rw [by', h0y]; cases s.synced <;> simp [Nat.min_le_right]
    · rename_i hA
      refine chTopClear_parts hshape h hpos htop true top rfl rfl fun _ hnk => absurd ?_ hA
      exact List.all_eq_true.mpr fun j hj => by
        rcases (hTs j).mp hj with hj' | rfl
        · simpa using hnk j hj'
        · simp
  | ahead top =>
    rw [channelResetStoreAll_ahead]
    exact chTopClear_parts hshape h hpos htop true top rfl rfl fun _ _ => Nat.le_refl _
  | fresh top =>
    rw [channelResetStoreAll_fresh]
    exact chTopClear_parts hshape h hpos htop true top rfl rfl fun _ _ => Nat.le_refl _

/-! ### In-order delivery -/

theorem deliverInOrder_spaceHoles (s : HStore) (xs : List Nat) : (s.deliverInOrder xs).spaceHoles = s.spaceHoles := by
  unfold HStore.deliverInOrder HStore.clearAboveIf HStore.clearAbove
  split
  · dsimp only; split
    · split <;> rfl
    · rfl
  · rfl

theorem clearAbove_stored' (t : HStore) (x : Nat) : (t.clearAbove x).stored = t.stored := by
  unfold HStore.clearAbove; split <;> rfl

theorem clearAbove_noHole {t : HStore} {x i : Nat} (hall : ∀ j ∈ t.stored, j ≤ x) (h1 : x ≤ i) (h2 : i ≤ topId) :
    ¬ (t.clearAbove x).hole i := by
  unfold HStore.clearAbove
  have hc : t.stored.all (· ≤ x) = true := List.all_eq_true.mpr fun j hj => decide_eq_true (hall j hj)
  rw [if_pos hc]
  simp only [HStore.hole]
  rw [inHole_subtract]
  exact fun ⟨_, h⟩ => h ⟨h1, h2⟩

/-- With nothing stored above the batch's newest `hi`, in-order delivery leaves no main hole from `hi` up. -/
theorem deliverInOrder_noHole_above {s : HStore} {xs : List Nat} {lo hi i : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi) (hc : s.clearsAbove hi = true) (hall : ∀ j ∈ (s.deliverInOrder xs).stored, j ≤ hi)
    (h1 : hi ≤ i) (h2 : i ≤ topId) : ¬ (s.deliverInOrder xs).hole i := by
  rw [deliverInOrder_of hlo hhi] at hall ⊢
  rw [clearAboveIf_stored] at hall
  unfold HStore.clearAboveIf; rw [if_pos hc]
  exact clearAbove_noHole hall h1 h2

/-- R3 outside the main history with an anchor `a` keeps every space's holes at or below `a`. -/
theorem holeIn_deliverOthers_le {main : HStore} {m : Nat → List Space} {xs : List Nat} {a lo hi : Nat} {sp : Space}
    {i : Nat} (hia : i ≤ a) (h : main.holeIn sp i) : (main.deliverOthers m xs (some a) lo hi).holeIn sp i := by
  unfold HStore.deliverOthers
  dsimp only
  split
  · have h0 : (main.removeTags (a + 1) hi).holeIn sp i :=
      (holeIn_removeTags _ _ _ _ _).mpr ⟨h, fun ⟨_, h1, _⟩ => by omega⟩
    generalize ((xs.flatMap m).filterMap (·.1)) = ths
    generalize main.removeTags (a + 1) hi = t at h0
    induction ths generalizing t with
    | nil => exact h0
    | cons x rest ih =>
      simp only [List.foldl_cons]
      exact ih _ ((holeIn_removeFanAllIn _ _ _ _ _ _).mpr ⟨h0, fun ⟨_, _, h1, _⟩ => by omega⟩)
  · exact h

/-- In-order delivery (a new message while the channel owes nothing; the channel's difference delivering what it owed):
every server id it leaves unstored lies at or below the old anchor, held there already, or below the batch on a chat
without an anchor, held by the batch's hole in every space; so none is left neither stored nor held. -/
theorem cover_deliverAllOwing {m : Nat → List Space} {S R : List Nat} {s s₀ : HStore} (hshape : SpacesShape m)
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId)
    (hst0 : s₀.stored = s.stored) (hsy0 : s₀.synced = s.synced) (hsh0 : s₀.spaceHoles = s.spaceHoles)
    (hmk0 : s₀.marks = s.marks) {xs : List Nat} {lo hi : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi)
    (hbelow : ∀ i ∈ S, i ∉ R → i ∉ (s₀.deliverAll m xs).stored →
      (∃ a, s.synced = some a ∧ i ≤ a) ∨ (s.synced = none ∧ i < lo))
    (hr1 : ∀ i ∈ S, i ≤ (s₀.deliverAll m xs).anchor → i ∈ (s₀.deliverAll m xs).stored ∨ (s₀.deliverAll m xs).hole i) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ R → i ∉ (s₀.deliverAll m xs).stored →
      (s₀.deliverAll m xs).holeIn sp i := by
  intro sp hsp i hiS hspi hR hs
  have hX : s₀.deliverAll m xs =
      ((s₀.deliverInOrder xs).deliverOthers m xs s₀.synced lo hi).clearTagsAboveIf (s₀.clearsAbove hi) hi := by
    unfold HStore.deliverAll; rw [hlo, hhi]
  have hmeX := deliverAll_mainEq s₀ m xs
  have hmeE := deliverOthers_mainEq (s₀.deliverInOrder xs) m xs s₀.synced lo hi
  have hlohi : lo ≤ hi := listMin_le hlo hi (listMax_mem hhi)
  have hs0 : i ∉ s.stored := fun h' => hs (by
    rw [hmeX.stored, deliverInOrder_stored, hst0]; exact Or.inl h')
  have hD : (s₀.deliverInOrder xs).holeIn sp i ↔ s.holeIn sp i := by
    rw [holeIn_of_spaceHoles hsp (deliverInOrder_spaceHoles s₀ xs), holeIn_of_spaceHoles hsp hsh0]
  rw [hX] at hs ⊢
  rcases hbelow i hiS hR (by rw [hX]; exact hs) with ⟨a, hsy, hia⟩ | ⟨hsy, hil⟩
  · -- at or below the old anchor: held before, and R3 clears only above it
    have hs1 : s.holeIn sp i := by
      refine Classical.byContradiction fun h0 => ?_
      have := ((provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 h0)).2.1
      simp [HStore.anchor, hsy] at this; omega
    have hE : ((s₀.deliverInOrder xs).deliverOthers m xs s₀.synced lo hi).holeIn sp i := by
      rw [hsy0, hsy]; exact holeIn_deliverOthers_le hia (hD.mpr hs1)
    unfold HStore.clearTagsAboveIf
    split
    · rename_i hcl
      unfold HStore.clearTagsAbove
      split
      · rename_i hc
        refine (holeIn_removeTags _ _ _ _ _).mpr ⟨hE, fun ⟨_, h1, h2⟩ => ?_⟩
        -- nothing stored above `hi`: R1 after the delivery puts `i` (at most the anchor) under a main hole there
        have hall : ∀ j ∈ (s₀.deliverInOrder xs).stored, j ≤ hi := fun j hj => by
          have := List.all_eq_true.mp hc j (by rw [hmeE.stored]; exact hj); simpa using this
        have hanc : i ≤ (s₀.deliverAll m xs).anchor := by
          rw [hmeX.anchor]
          simp only [HStore.anchor, deliverInOrder_synced hlo hhi, Option.getD_some]
          have : s₀.synced.getD 0 = a := by simp [hsy0, hsy]
          omega
        rcases hr1 i hiS hanc with h' | h'
        · rw [hX] at h'; exact hs h'
        · rw [(MainEq.hole hmeX i)] at h'
          exact deliverInOrder_noHole_above hlo hhi hcl hall h1 h2 h'
      · exact hE
    · exact hE
  · -- below the batch on a chat without an anchor: the batch holes `[1, lo − 1]` in every space
    have hE : ((s₀.deliverInOrder xs).deliverOthers m xs s₀.synced lo hi).holeIn sp i := by
      rw [hsy0, hsy]
      unfold HStore.deliverOthers; dsimp only
      by_cases h0 : s.holeIn sp i
      · exact holeIn_addOthersEvery_of _ _ _ (hD.mpr h0)
      · have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 h0)
        refine holeIn_addOthersEvery_cover _ ?_ (hpos i hiS) (by omega) (hpos i hiS) (htop i hiS)
        rcases hshape i sp hspi with h1 | h1 | ⟨th, rfl⟩ | ⟨th, hth⟩
        · exact absurd h1 hsp
        · exact Or.inl h1
        · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
          have := hp.2.2; rw [markIn_thread] at this
          unfold HStore.markOf; rw [deliverInOrder_marks, hmk0]; exact this
        · exact Or.inr (Or.inr ⟨th, hth⟩)
    unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
    split
    · split
      · exact (holeIn_removeTags _ _ _ _ _).mpr ⟨hE, fun ⟨_, h1, _⟩ => by omega⟩
      · exact hE
    · exact hE


/-- `cover_deliverAllOwing` owing nothing afterwards. -/
theorem cover_deliverAll {m : Nat → List Space} {S : List Nat} {s s₀ : HStore} (hshape : SpacesShape m)
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId)
    (hst0 : s₀.stored = s.stored) (hsy0 : s₀.synced = s.synced) (hsh0 : s₀.spaceHoles = s.spaceHoles)
    (hmk0 : s₀.marks = s.marks) {xs : List Nat} {lo hi : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi)
    (hbelow : ∀ i ∈ S, i ∉ (s₀.deliverAll m xs).stored →
      (∃ a, s.synced = some a ∧ i ≤ a) ∨ (s.synced = none ∧ i < lo))
    (hr1 : ∀ i ∈ S, i ≤ (s₀.deliverAll m xs).anchor → i ∈ (s₀.deliverAll m xs).stored ∨ (s₀.deliverAll m xs).hole i) :
    ∀ sp, sp ≠ Space.main → ∀ i ∈ S, sp ∈ m i → i ∉ (s₀.deliverAll m xs).stored → (s₀.deliverAll m xs).holeIn sp i :=
  fun sp hsp i hiS hspi hs => cover_deliverAllOwing (R := []) hshape h hpos htop hst0 hsy0 hsh0 hmk0 hlo hhi
    (fun i hi _ hs' => hbelow i hi hs') hr1 sp hsp i hiS hspi (by simp) hs

/-- R3 outside the main history keeps every space's holes above the batch's newest. -/
theorem holeIn_deliverOthers_gt {main : HStore} {m : Nat → List Space} {xs : List Nat} {sy : Option Nat} {lo hi : Nat}
    {sp : Space} {i : Nat} (hih : hi < i) (h : main.holeIn sp i) : (main.deliverOthers m xs sy lo hi).holeIn sp i := by
  unfold HStore.deliverOthers
  split
  · rename_i a
    split
    · have h0 : (main.removeTags (a + 1) hi).holeIn sp i :=
        (holeIn_removeTags _ _ _ _ _).mpr ⟨h, fun ⟨_, _, h2⟩ => by omega⟩
      generalize ((xs.flatMap m).filterMap (·.1)) = ths
      generalize main.removeTags (a + 1) hi = t at h0
      induction ths generalizing t with
      | nil => exact h0
      | cons x rest ih =>
        simp only [List.foldl_cons]
        exact ih _ ((holeIn_removeFanAllIn _ _ _ _ _ _).mpr ⟨h0, fun ⟨_, _, _, h2⟩ => by omega⟩)
    · exact h
  · exact holeIn_addOthersEvery_of _ _ _ h

/-! ### A fill's commit: the stages -/

theorem inHole_clipTo (holes : List (Nat × Nat)) (lo hi i : Nat) :
    (∃ h ∈ clipTo holes (some (lo, hi)), h.1 ≤ i ∧ i ≤ h.2) ↔ (∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2) ∧ lo ≤ i ∧ i ≤ hi := by
  simp only [clipTo, List.mem_filterMap]
  constructor
  · rintro ⟨x, ⟨h, hh, hx⟩, h1, h2⟩
    split at hx
    · cases hx
      dsimp only at h1 h2
      exact ⟨⟨h, hh, by omega, by omega⟩, by omega, by omega⟩
    · cases hx
  · rintro ⟨⟨h, hh, h1, h2⟩, h3, h4⟩
    refine ⟨(max h.1 lo, min h.2 hi), ⟨h, hh, ?_⟩, by dsimp only; omega, by dsimp only; omega⟩
    rw [if_pos (by omega)]

theorem holeIn_foldl_removeTags (l : List (Nat × Nat)) (s : HStore) (sp : Space) (i : Nat) :
    (l.foldl (fun t p => t.removeTags p.1 p.2) s).holeIn sp i ↔
      s.holeIn sp i ∧ ¬ (sp ∈ tagSpaces ∧ ∃ p ∈ l, p.1 ≤ i ∧ i ≤ p.2) := by
  induction l generalizing s with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih, holeIn_removeTags]
    constructor
    · rintro ⟨⟨h, h1⟩, h2⟩
      refine ⟨h, fun ⟨ht, p, hp, hr⟩ => ?_⟩
      rcases List.mem_cons.mp hp with rfl | hp
      · exact h1 ⟨ht, hr⟩
      · exact h2 ⟨ht, p, hp, hr⟩
    · rintro ⟨h, h1⟩
      exact ⟨⟨h, fun ⟨ht, hr⟩ => h1 ⟨ht, x, by simp, hr⟩⟩, fun ⟨ht, p, hp, hr⟩ => h1 ⟨ht, p, by simp [hp], hr⟩⟩

theorem foldl_removeTags_mainEq (l : List (Nat × Nat)) (s : HStore) :
    MainEq (l.foldl (fun t p => t.removeTags p.1 p.2) s) s :=
  foldl_mainEq _ _ (fun t p _ => removeTags_mainEq t p.1 p.2) s

theorem holeIn_fillOthers (s : HStore) (m : Nat → List Space) (spf : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) (sp : Space) (i : Nat) :
    (s.fillOthers m spf fresh a closed).holeIn sp i ↔ s.holeIn sp i ∨
      (s.reaches sp = true ∧ ∃ j ∈ fresh.filter (a + 1 < ·), sp ∈ (m j).filter (· != spf) ∧ a + 1 ≤ i ∧
        i ≤ (if spf = Space.main then closed.1 - 1 else j - 1)) := by
  unfold HStore.fillOthers
  exact holeIn_foldl_addFanAllIn _ (fun j => (m j).filter (· != spf)) (a + 1)
    (fun j => if spf = Space.main then closed.1 - 1 else j - 1) s sp i

theorem reaches_of_spaceHoles {s t : HStore} (h : t.spaceHoles = s.spaceHoles) (sp : Space) :
    t.reaches sp = s.reaches sp := by
  simp [HStore.reaches, HStore.seeded, h]

theorem reaches_storePage (s : HStore) (page : List Nat) (closed : Nat × Nat) (sp : Space) :
    (s.storePage page closed).reaches sp = s.reaches sp :=
  reaches_of_spaceHoles (by unfold HStore.storePage; rw [raised_spaceHoles]) sp

theorem holeIn_foldl_addOthersEvery_of (l : List (Nat × Nat)) (s : HStore) {sp : Space} {i : Nat}
    (h : s.holeIn sp i) : (l.foldl (fun t h => t.addOthersEvery h.1 h.2) s).holeIn sp i := by
  induction l generalizing s with
  | nil => exact h
  | cons x rest ih => exact ih _ (holeIn_addOthersEvery_of _ _ _ h)

theorem holeIn_copyMainHoles_of (s : HStore) (lo hi : Nat) {sp : Space} {i : Nat} (h : s.holeIn sp i) :
    (s.copyMainHoles lo hi).holeIn sp i := holeIn_foldl_addOthersEvery_of _ _ h

/-- A fill to the top's copy holes every other space wherever the main history has a hole in its range (a thread above its
mark). -/
theorem holeIn_copyMainHoles_cover (s : HStore) {lo hi : Nat} {sp : Space} {i : Nat}
    (hsp : sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0) ∧ s.markOf th < i) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th) (hh : s.hole i) (h1 : lo ≤ i) (h2 : i ≤ hi)
    (hpos : 1 ≤ i) (htop : i ≤ topId) : (s.copyMainHoles lo hi).holeIn sp i := by
  unfold HStore.copyMainHoles
  obtain ⟨x, hx, hx1, hx2⟩ := hh
  have hmem : (max x.1 lo, min x.2 hi) ∈ clipTo s.holes (some (lo, hi)) := by
    simp only [clipTo, List.mem_filterMap]; exact ⟨x, hx, by rw [if_pos (by omega)]⟩
  have hmk : ∀ t : HStore, t.marks = s.marks →
      (sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0) ∧ t.markOf th < i) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th) := fun t ht => by
    rcases hsp with h | ⟨th, rfl, h⟩ | h
    · exact Or.inl h
    · exact Or.inr (Or.inl ⟨th, rfl, by unfold HStore.markOf; rw [ht]; exact h⟩)
    · exact Or.inr (Or.inr h)
  suffices key : ∀ (l : List (Nat × Nat)) (t : HStore), t.marks = s.marks → (max x.1 lo, min x.2 hi) ∈ l →
      (l.foldl (fun t h => t.addOthersEvery h.1 h.2) t).holeIn sp i from key _ s rfl hmem
  intro l
  induction l with
  | nil => intro t _ h; cases h
  | cons y rest ih =>
    intro t ht hy
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp hy with rfl | hy
    · exact holeIn_foldl_addOthersEvery_of _ _
        (holeIn_addOthersEvery_cover _ (hmk t ht) (by dsimp only; omega) (by dsimp only; omega) hpos htop)
    · exact ih _ (by rw [addOthersEvery_marks, ht]) hy

theorem raiseTo_anchor (s : HStore) {page : List Nat} {n : Nat} (hn : listMax page = some n) :
    (s.raiseTo page).anchor = max s.anchor n := by
  unfold HStore.raiseTo; rw [hn]; simp [HStore.anchor]

theorem holeIn_raiseTo (s : HStore) (page : List Nat) (sp : Space) (i : Nat) :
    (s.raiseTo page).holeIn sp i ↔ s.holeIn sp i := by
  obtain ⟨a, h⟩ := raiseTo_eq s page; rw [h]; rfl

theorem markAfter_main (s' s : HStore) (m : Nat → List Space) (ch : Bool) (answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) : s'.markAfter s m Space.main ch answer closed n₀ = s' := by
  unfold HStore.markAfter; simp [Space.main]

theorem holeIn_storePage (s : HStore) (page : List Nat) (closed : Nat × Nat) {sp : Space} (hsp : sp ≠ Space.main)
    (i : Nat) : (s.storePage page closed).holeIn sp i ↔ s.holeIn sp i :=
  holeIn_of_spaceHoles hsp (by unfold HStore.storePage; rw [raised_spaceHoles]) i

theorem holeIn_closeFill (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) {sp : Space}
    (hsp : sp ≠ Space.main) (i : Nat) : (s.closeFill answer closed n₀).holeIn sp i ↔ s.holeIn sp i :=
  holeIn_of_spaceHoles hsp (by unfold HStore.closeFill; rw [raised_spaceHoles]) i

/-- A close's main holes: the store's, but the closed range outside I-2's kept window. -/
theorem hole_closeFill (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ i : Nat) :
    (s.closeFill answer closed n₀).hole i ↔ s.hole i ∧ (¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨
      ∃ lo hi, keptBelowNewer s answer closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.closeFill
  rw [hole_raised]
  simp only [HStore.hole]
  exact inHole_closeSkipping _ _ _ (fun lo hi h => keptBelowNewer_window h) i

/-- The derived raise of a store's own stage passes no main hole above the anchor it started from. -/
theorem storePage_noHole (s : HStore) (page : List Nat) (closed : Nat × Nat) {i : Nat} (ha : s.anchor < i)
    (hle : i ≤ (s.storePage page closed).anchor) : ¬ (s.storePage page closed).hole i := by
  unfold HStore.storePage at hle ⊢
  rw [hole_raised]
  exact raised_noHole _ ha hle

theorem closeFill_noHole (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) {i : Nat}
    (ha : s.anchor < i) (hle : i ≤ (s.closeFill answer closed n₀).anchor) : ¬ (s.closeFill answer closed n₀).hole i := by
  unfold HStore.closeFill at hle ⊢
  rw [hole_raised]
  exact raised_noHole _ ha hle

/-- A main fill's commit, its stages named: the page stored with the hole below it (`storePage`), the other spaces of
its new ids holed below the closed range (`fillOthers`), its gone deleted (`s2`), the close (`closeFill`), every tag
losing what the main history's close took. -/
theorem commitMain_shape (m : Nat → List Space) (ch : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : ∃ s2 : HStore,
    (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
    s2.anchor = (s.storePage page closed).anchor ∧ (∀ i, s2.hole i ↔ (s.storePage page closed).hole i) ∧
    (∀ sp, sp ≠ Space.main → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
      ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧
        i ≤ closed.1 - 1)) ∧
    commitStoreIn m Space.main ch s page gone answer closed n₀ =
      (uncovered (clipTo s2.holes (keptBelowNewer s2 answer closed n₀)) closed.1 closed.2).foldl
        (fun t p => t.removeTags p.1 p.2) (s2.closeFill answer closed n₀) := by
  let s1 := (s.storePage page closed).fillOthers m Space.main (page.filter fun i => !s.stored.contains i) s.anchor closed
  let s2 : HStore := { s1 with stored := s1.stored.filter fun i => !gone.contains i,
                                unverified := s1.unverified.filter fun i => !gone.contains i }
  have hme := fillOthers_main_mainEq (s.storePage page closed) m (page.filter fun i => !s.stored.contains i) s.anchor
    closed
  refine ⟨s2, fun j => ?_, ?_, ?_, fun i => ?_, fun sp hsp i => ?_, ?_⟩
  · show j ∈ s1.stored.filter _ ↔ _
    rw [List.mem_filter, hme.stored]
    unfold HStore.storePage
    simp only [raised_stored, List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not, Bool.not_eq_true]
    constructor
    · rintro ⟨h1 | ⟨h1, _⟩, h2⟩
      · exact ⟨Or.inl h1, by simpa using h2⟩
      · exact ⟨Or.inr h1, by simpa using h2⟩
    · rintro ⟨h1, h2⟩
      refine ⟨?_, by simpa using h2⟩
      by_cases hs : j ∈ s.stored
      · exact Or.inl hs
      · exact Or.inr ⟨h1.resolve_left hs, hs⟩
  · show s1.marks = s.marks
    simp [s1]
  · show s1.anchor = _
    exact hme.anchor
  · show (∃ h ∈ s1.holes, _) ↔ _
    rw [hme.holes]; rfl
  · show s1.holeIn sp i ↔ _
    rw [holeIn_fillOthers, holeIn_storePage s page closed hsp, reaches_storePage]
    simp only [ite_true]
  · unfold commitStoreIn HStore.storePageIn HStore.closeFillIn
    simp only [ite_true, markAfter_main]
    rfl


theorem not_mem_tagSpaces_thread (th : Nat) : ((some th, 0) : Space) ∉ tagSpaces := fun h => by
  have := tagSpaces_fst h; simp at this

/-- The closed range's parts every tag loses in a main fill's close (`closeFillIn`): where the close took the main
history's hole, or where it had none. -/
theorem mem_closeParts (s2 : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ i : Nat) :
    (∃ p ∈ uncovered (clipTo s2.holes (keptBelowNewer s2 answer closed n₀)) closed.1 closed.2, p.1 ≤ i ∧ i ≤ p.2) ↔
      closed.1 ≤ i ∧ i ≤ closed.2 ∧ ¬ (s2.closeFill answer closed n₀).hole i := by
  rw [inHole_uncovered, hole_closeFill]
  cases hk : keptBelowNewer s2 answer closed n₀ with
  | none =>
    simp [clipTo]
    exact fun h1 h2 _ => ⟨h1, h2⟩
  | some k =>
    obtain ⟨lo, hi⟩ := k
    rw [inHole_clipTo]
    simp only [HStore.hole]
    constructor
    · rintro ⟨⟨h1, h2⟩, h3⟩
      refine ⟨h1, h2, fun ⟨h4, h5⟩ => h3 ⟨h4, ?_⟩⟩
      rcases h5 with h5 | ⟨lo', hi', he, h6, h7⟩
      · exact absurd ⟨h1, h2⟩ h5
      · cases he; exact ⟨h6, h7⟩
    · rintro ⟨h1, h2, h3⟩
      exact ⟨⟨h1, h2⟩, fun ⟨h4, h5, h6⟩ => h3 ⟨h4, Or.inr ⟨lo, hi, rfl, h5, h6⟩⟩⟩

/-- A main fill's commit (a fresh one): P outside the main history after it, its fill-to-top raise (with its copy of
the main holes it passes) and the derived raise included. `page` is its answer's ids not deleted since; an unstored
server id in the closed range below a page id is in the page (the window); R1 and G hold in the main history after it.
-/
theorem POther.commitMain {m : Nat → List Space} {S : List Nat} {s X4 X5 : HStore} (hshape : SpacesShape m)
    (h : POther m S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId)
    {page gone answer : List Nat} {closed : Nat × Nat} {n₀ : Nat}
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      s2.anchor = (s.storePage page closed).anchor ∧ (∀ i, s2.hole i ↔ (s.storePage page closed).hole i) ∧
      (∀ sp, sp ≠ Space.main → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧
          i ≤ closed.1 - 1)) ∧
      X4 = (uncovered (clipTo s2.holes (keptBelowNewer s2 answer closed n₀)) closed.1 closed.2).foldl
          (fun t p => t.removeTags p.1 p.2) (s2.closeFill answer closed n₀))
    (hX5 : X5 = X4 ∨ ∃ n, listMax page = some n ∧ X5 = (X4.copyMainHoles (X4.anchor + 1) n).raiseTo page)
    (hgone : ∀ i ∈ S, i ∉ gone)
    (hpage : ∀ i ∈ S, i ∉ s.stored → ∀ j ∈ page, closed.1 ≤ i → i < j → i ∈ page)
    (hr1 : ∀ i ∈ S, i ≤ X5.raised.anchor → i ∈ X5.raised.stored ∨ X5.raised.hole i)
    (hg : ∀ i ∈ S, i ∉ X5.raised.stored → ¬ X5.raised.hole i → ∀ j ∈ X5.raised.stored, j < i) :
    POther m S X5.raised := by
  obtain ⟨s2, hs2st, hs2mk, hs2a, hs2h, hs2in, hX4⟩ := hsh
  have hme4 : MainEq X4 (s2.closeFill answer closed n₀) := by rw [hX4]; exact foldl_removeTags_mainEq _ _
  have hX4st : ∀ j, j ∈ X4.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone := fun j => by
    rw [hme4.stored]; unfold HStore.closeFill; rw [raised_stored]; exact hs2st j
  have hX4mk : X4.marks = s.marks := by
    rw [hX4, ← hs2mk]
    exact (foldl_field (·.marks) _ (fun t (p : Nat × Nat) => removeTags_marks t p.1 p.2) _ _).trans
      (closeFill_marks _ _ _ _)
  have hX4hole : ∀ i, X4.hole i ↔ (s2.closeFill answer closed n₀).hole i := fun i => MainEq.hole hme4 i
  have hX4in : ∀ sp, sp ≠ Space.main → ∀ i, X4.holeIn sp i ↔
      (s.holeIn sp i ∨ (s.reaches sp = true ∧ ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·),
        sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧ i ≤ closed.1 - 1)) ∧
      ¬ (sp ∈ tagSpaces ∧ closed.1 ≤ i ∧ i ≤ closed.2 ∧ ¬ X4.hole i) := fun sp hsp i => by
    rw [hX4, holeIn_foldl_removeTags, holeIn_closeFill _ _ _ _ hsp, hs2in sp hsp, mem_closeParts,
      ← hX4, hX4hole]
  -- the anchor's rise in the commit passes no main hole above the old anchor
  have hX4a : ∀ i, s.anchor < i → X4.hole i → X4.anchor < i := fun i ha hh => by
    rw [hX4hole] at hh
    rw [hme4.anchor]
    have hh2 := ((hole_closeFill _ _ _ _ _).mp hh).1
    have hh1 := (hs2h i).mp hh2
    have h1 : (s.storePage page closed).anchor < i :=
      Nat.lt_of_not_le fun hle => storePage_noHole s page closed ha hle hh1
    exact Nat.lt_of_not_le fun hle => closeFill_noHole s2 answer closed n₀ (by rw [hs2a]; exact h1) hle hh
  -- the fill-to-top raise and its copy of the main holes
  have hX5st : X5.stored = X4.stored := by
    rcases hX5 with rfl | ⟨n, _, rfl⟩
    · rfl
    · obtain ⟨a, ha⟩ := raiseTo_eq (X4.copyMainHoles (X4.anchor + 1) n) page
      rw [ha]; exact (copyMainHoles_mainEq _ _ _).stored
  have hX5hole : ∀ i, X5.hole i ↔ X4.hole i := fun i => by
    rcases hX5 with rfl | ⟨n, _, rfl⟩
    · rfl
    · obtain ⟨a, ha⟩ := raiseTo_eq (X4.copyMainHoles (X4.anchor + 1) n) page
      rw [ha]; exact MainEq.hole (copyMainHoles_mainEq _ _ _) i
  have hX5mk : X5.marks = s.marks := by
    rcases hX5 with rfl | ⟨n, _, rfl⟩
    · exact hX4mk
    · rw [raiseTo_marks, copyMainHoles_marks]; exact hX4mk
  have hX5in : ∀ sp i, X4.holeIn sp i → X5.holeIn sp i := fun sp i h' => by
    rcases hX5 with rfl | ⟨n, _, rfl⟩
    · exact h'
    · rw [holeIn_raiseTo]; exact holeIn_copyMainHoles_of _ _ _ h'
  intro sp hsp i hiS hspi hs hh
  rw [raised_stored, hX5st] at hs
  rw [holeIn_raised] at hh
  have hh4 : ¬ X4.holeIn sp i := fun h' => hh (hX5in sp i h')
  have hs0 : i ∉ s.stored := fun h' => hs ((hX4st i).mpr ⟨Or.inl h', hgone i hiS⟩)
  have hFst : ∀ j, j ∈ X5.raised.stored ↔ j ∈ X4.stored := fun j => by rw [raised_stored, hX5st]
  have hFmk : ∀ sp, X5.raised.markIn sp = s.markIn sp := fun sp =>
    markIn_of_marks (s := s) (t := X5.raised) (by rw [raised_marks, hX5mk]) sp
  refine (provenIn_lt_iff (hpos i hiS)).mpr ?_
  by_cases hmain : X4.hole i
  · -- under a main hole after the close: its hole in `sp` stayed, so it held none before
    have hin := (not_congr (hX4in sp hsp i)).mp hh4
    have hs1 : ¬ s.holeIn sp i ∧ ¬ ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·),
        sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧ i ≤ closed.1 - 1 := by
      refine ⟨fun h' => hin ⟨Or.inl h', fun ⟨_, _, _, h4⟩ => h4 hmain⟩, fun h' => ?_⟩
      by_cases hre : s.reaches sp = true
      · exact hin ⟨Or.inr ⟨hre, h'⟩, fun ⟨_, _, _, h4⟩ => h4 hmain⟩
      · exact hin ⟨Or.inl (holeIn_of_not_reaches hre (hpos i hiS) (htop i hiS)), fun ⟨_, _, _, h4⟩ => h4 hmain⟩
    have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 hs1.1)
    refine ⟨fun j hj hjs => ?_, ?_, by rw [hFmk]; exact hp.2.2⟩
    · rw [hFst, hX4st] at hj
      rcases hj.1 with hjo | hjp
      · exact hp.1 j hjo hjs
      · by_cases hjo : j ∈ s.stored
        · exact hp.1 j hjo hjs
        refine Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun hij => ?_) (fun he => hs (he ▸ (hX4st j).mpr hj))
        have hc1 : closed.1 ≤ i := by
          refine Nat.le_of_not_lt fun hlt => hs1.2 ⟨j, List.mem_filter.mpr ⟨List.mem_filter.mpr ⟨hjp, by simpa using hjo⟩,
            decide_eq_true (by have := hp.2.1; omega)⟩,
            List.mem_filter.mpr ⟨hjs, by simpa using hsp⟩, by have := hp.2.1; omega, by omega⟩
        exact hs ((hX4st i).mpr ⟨Or.inr (hpage i hiS hs0 j hjp hc1 hij), hgone i hiS⟩)
    · have h4 := hX4a i hp.2.1 hmain
      have h5 : X5.anchor < i := by
        rcases hX5 with rfl | ⟨n, hn, rfl⟩
        · exact h4
        · rw [raiseTo_anchor _ hn]
          refine Nat.max_lt.mpr ⟨by rw [(copyMainHoles_mainEq _ _ _).anchor]; exact h4, Nat.lt_of_not_le fun hle => ?_⟩
          refine hh ?_
          rw [holeIn_raiseTo]
          refine holeIn_copyMainHoles_cover _ ?_ hmain (by omega) hle (hpos i hiS) (htop i hiS)
          rcases hshape i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
          · exact absurd h0 hsp
          · exact Or.inl h0
          · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
            have := hp.2.2; rw [markIn_thread] at this
            unfold HStore.markOf; rw [hX4mk]; exact this
          · exact Or.inr (Or.inr ⟨th, hth⟩)
      exact Nat.lt_of_not_le fun hle => raised_noHole X5 h5 hle ((hX5hole i).mpr hmain)
  · -- no main hole: the main history's G and R1 after the commit, and a thread's mark from before
    have hFh : ¬ X5.raised.hole i := by rw [hole_raised, hX5hole]; exact hmain
    have hFs : i ∉ X5.raised.stored := by rw [hFst]; exact hs
    refine ⟨fun j hj _ => hg i hiS hFs hFh j hj, Nat.lt_of_not_le fun hle => ?_, ?_⟩
    · rcases hr1 i hiS hle with h' | h'
      · exact hFs h'
      · exact hFh h'
    · rw [hFmk]
      rcases hshape i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
      · exact absurd h0 hsp
      · rw [markIn_tag s h0]; exact hpos i hiS
      · have hs1 : ¬ s.holeIn (some th, 0) i := fun h' =>
          hh4 ((hX4in _ hsp i).mpr ⟨Or.inl h', fun ⟨ht, _⟩ => not_mem_tagSpaces_thread th ht⟩)
        exact ((provenIn_lt_iff (hpos i hiS)).mp (h _ hsp i hiS hspi hs0 hs1)).2.2


      · rw [markIn_threadTag s hth]; exact hpos i hiS
/-! ### A thread's or a tag's fill -/

/-- Every thread's fill mark is 0, stored, or not a server id (a fill raises it to its answer's newest id, which it
stores unless the server deleted it). -/
def MarkOk (S : List Nat) (s : HStore) : Prop := ∀ th, s.markOf th = 0 ∨ s.markOf th ∈ s.stored ∨ s.markOf th ∉ S

theorem anchor_le_raised (s : HStore) : s.anchor ≤ s.raised.anchor := by
  unfold HStore.raised
  split
  · rename_i a n hsy hn
    dsimp only
    split
    · simp only [HStore.anchor, hsy, Option.getD_some]; omega
    · exact Nat.le_refl _
  · exact Nat.le_refl _

@[simp] theorem addIn_st (s : HStore) (sp : Space) (lo hi : Nat) : (s.addIn sp lo hi).stored = s.stored :=
  withHolesIn_stored _ _ _
@[simp] theorem addIn_sy (s : HStore) (sp : Space) (lo hi : Nat) : (s.addIn sp lo hi).synced = s.synced :=
  withHolesIn_synced _ _ _
@[simp] theorem addAllIn_st (s : HStore) (sps : List Space) (lo hi : Nat) : (s.addAllIn sps lo hi).stored = s.stored :=
  foldl_field (·.stored) _ (fun t sp => addIn_st t sp lo hi) sps s
@[simp] theorem addAllIn_sy (s : HStore) (sps : List Space) (lo hi : Nat) : (s.addAllIn sps lo hi).synced = s.synced :=
  foldl_field (·.synced) _ (fun t sp => addIn_sy t sp lo hi) sps s
@[simp] theorem fillOthers_st (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m sp fresh a closed).stored = s.stored :=
  fillOthers_stored s m sp fresh a closed
@[simp] theorem fillOthers_sy (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m sp fresh a closed).synced = s.synced :=
  fillOthers_synced s m sp fresh a closed

theorem markAfter_shape (s' s : HStore) (m : Nat → List Space) (sp : Space) (ch : Bool) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : ∃ mk, s'.markAfter s m sp ch answer closed n₀ = { s' with marks := mk } := by
  unfold HStore.markAfter
  split
  · split
    · unfold HStore.raiseMark; dsimp only; split
      · exact ⟨_, rfl⟩
      · exact ⟨s'.marks, rfl⟩
    · exact ⟨s'.marks, rfl⟩
  · exact ⟨s'.marks, rfl⟩

theorem uncovered_nil_cover {L : List (Nat × Nat)} {lo hi i : Nat} (h : uncovered L lo hi = []) (h1 : lo ≤ i)
    (h2 : i ≤ hi) : ∃ x ∈ L, x.1 ≤ i ∧ i ≤ x.2 := by
  refine Classical.byContradiction fun hn => ?_
  have := (inHole_uncovered L lo hi i).mpr ⟨⟨h1, h2⟩, hn⟩
  rw [h] at this; simp at this

theorem lookup_filter_ne_nat : ∀ (l : List (Nat × Nat)) {a b : Nat}, b ≠ a →
    (l.filter (·.1 != a)).lookup b = l.lookup b
  | [], _, _, _ => rfl
  | (k, v) :: rest, a, b, hba => by
    by_cases hk : k = a
    · subst hk
      have : (b == k) = false := by simpa using hba
      simp [List.filter, List.lookup, this, lookup_filter_ne_nat rest hba]
    · have hk' : (k != a) = true := by simpa using hk
      simp only [List.filter, hk', List.lookup]
      split <;> simp_all [lookup_filter_ne_nat rest hba]

/-- A fill's mark after it: the one before, or (a thread's own fill, its mark raised) its answer's newest id `t`, with
every id above the floor up to `t` in the closed range's parts or under a hole of the thread. -/
theorem markAfter_markOf (s' s : HStore) (m : Nat → List Space) (sp : Space) (ch : Bool) (answer : List Nat)
    (closed : Nat × Nat) (n₀ th' : Nat) :
    (s'.markAfter s m sp ch answer closed n₀).markOf th' = s'.markOf th' ∨
      (sp = (some th', 0) ∧ ∃ t, listMax answer = some t ∧ (s'.markAfter s m sp ch answer closed n₀).markOf th' = t ∧
        ∀ i, max (s'.markOf th') s'.anchor < i → i ≤ t →
          (∃ p ∈ uncovered (clipTo (s.holesIn sp) (keptBelowNewerIn s m sp answer closed n₀)) closed.1 closed.2,
            p.1 ≤ i ∧ i ≤ p.2) ∨ s'.holeIn sp i) := by
  obtain ⟨a, b⟩ := sp
  cases a with
  | none => left; simp [HStore.markAfter]
  | some th =>
    cases b with
    | succ k => left; simp [HStore.markAfter]
    | zero =>
      cases ht : listMax answer with
      | none => left; simp [HStore.markAfter, ht]
      | some t =>
        cases ch with
        | false => left; simp [HStore.markAfter, ht]
        | true =>
          simp only [HStore.markAfter, ht, ite_true]
          unfold HStore.raiseMark
          dsimp only
          split
          · rename_i hc
            by_cases hth : th' = th
            · subst hth
              right
              refine ⟨rfl, t, rfl, by simp [HStore.markOf, List.lookup], fun i h1 h2 => ?_⟩
              simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hc
              obtain ⟨⟨_, _⟩, hu⟩ := hc
              obtain ⟨x, hx, hx1, hx2⟩ := uncovered_nil_cover hu (by omega) h2
              rcases List.mem_append.mp hx with hx | hx
              · exact Or.inl ⟨x, hx, hx1, hx2⟩
              · exact Or.inr ⟨x, hx, hx1, hx2⟩
            · left
              have : (th' == th) = false := by simpa using hth
              simp only [HStore.markOf, List.lookup, this]
              rw [lookup_filter_ne_nat _ hth]
          · left; rfl

theorem keptBelowNewerIn_window {s : HStore} {m : Nat → List Space} {sp : Space} {answer : List Nat}
    {closed : Nat × Nat} {n₀ lo hi : Nat} (h : keptBelowNewerIn s m sp answer closed n₀ = some (lo, hi)) :
    closed.1 ≤ lo ∧ lo ≤ hi ∧ hi ≤ closed.2 ∧ (listMax answer).getD (closed.1 - 1) < lo := by
  unfold keptBelowNewerIn at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  split at h
  · cases h; omega
  · cases h

/-- Outside I-2's kept window, an id of the closed range above the answer's newest and above what the space proved at
the send is at or above what the space proves at the commit. -/
theorem keptBelowNewerIn_spec (s : HStore) (m : Nat → List Space) (sp : Space) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) {i : Nat} (h2 : i ≤ closed.2) (h1 : closed.1 ≤ i)
    (ht : (listMax answer).getD (closed.1 - 1) < i) (hn0 : n₀ < i)
    (hk : ¬ ∃ lo hi, keptBelowNewerIn s m sp answer closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) :
    s.provenIn m sp ≤ i := by
  refine Nat.le_of_not_lt fun hlt => hk ?_
  unfold keptBelowNewerIn
  simp only [Bool.and_eq_true, decide_eq_true_eq]
  refine ⟨_, _, if_pos ⟨⟨by omega, by omega⟩, by omega⟩, by omega, by omega⟩

/-- A thread's or a tag's fill, its stages named: the page stored (its new ids holed below in their other spaces, the
main history included, from just above the anchor; its own space below the page, from just above the floor), the
derived raise, its gone deleted (`s2`); then the close of its own space and the mark. -/
theorem commitOther_shape (m : Nat → List Space) {spf : Space} (hspf : spf ≠ Space.main) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : ∃ s2 : HStore,
    (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
    (∀ i, s.anchor < i → i ≤ s2.anchor → ¬ s2.hole i) ∧ s.anchor ≤ s2.anchor ∧
    (∀ sp, sp ≠ Space.main → sp ≠ spf → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
      ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != spf) ∧ s.anchor + 1 ≤ i ∧
        i ≤ j - 1)) ∧
    (∀ i, s2.holeIn spf i ↔ s.holeIn spf i ∨
      ∃ h, listMax page = some h ∧ s.fillFloor m spf + 1 ≤ i ∧ i ≤ provenFrom page closed h - 1) ∧
    commitStoreIn m spf ch s page gone answer closed n₀ =
      ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags
        spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)).markAfter
        s2 m spf ch answer closed n₀ := by
  let fresh := page.filter fun i => !s.stored.contains i
  let B := ({ s with stored := s.stored ++ fresh } : HStore).fillOthers m spf fresh s.anchor closed
  let below : List (Nat × Nat) := match listMax page with
    | some h => uncovered (s.holesIn spf) (s.fillFloor m spf + 1) (provenFrom page closed h - 1)
    | none => []
  let W := B.withHolesIn spf (B.holesIn spf ++ below)
  let s2 : HStore := { W.raised with stored := W.raised.stored.filter fun i => !gone.contains i,
                                     unverified := W.raised.unverified.filter fun i => !gone.contains i }
  have hWst : W.stored = s.stored ++ fresh := by simp [W, B]
  have hWa : W.anchor = s.anchor := by simp [W, B, HStore.anchor]
  have hBf : ∀ i, B.holeIn spf i ↔ s.holeIn spf i := fun i => by
    rw [holeIn_fillOthers]
    constructor
    · rintro (h | ⟨_, j, _, hj, _⟩)
      · exact h
      · simp at hj
    · exact Or.inl
  refine ⟨s2, fun j => ?_, ?_, fun i ha hle => ?_, ?_, fun sp hsp hne i => ?_, fun i => ?_, ?_⟩
  · show j ∈ W.raised.stored.filter _ ↔ _
    rw [List.mem_filter, raised_stored, hWst]
    simp only [List.mem_append, List.mem_filter, fresh, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not, Bool.not_eq_true]
    constructor
    · rintro ⟨h1 | ⟨h1, _⟩, h2⟩
      · exact ⟨Or.inl h1, by simpa using h2⟩
      · exact ⟨Or.inr h1, by simpa using h2⟩
    · rintro ⟨h1, h2⟩
      refine ⟨?_, by simpa using h2⟩
      by_cases hs : j ∈ s.stored
      · exact Or.inl hs
      · exact Or.inr ⟨h1.resolve_left hs, hs⟩
  · show W.raised.marks = s.marks
    simp [W, B]
  · show ¬ (∃ h ∈ W.raised.holes, _)
    rw [raised_holes]
    exact raised_noHole W (by rw [hWa]; exact ha) hle
  · show s.anchor ≤ W.raised.anchor
    rw [← hWa]; exact anchor_le_raised W
  · show W.raised.holeIn sp i ↔ _
    rw [holeIn_raised, holeIn_withHolesIn_other _ _ hne, holeIn_fillOthers]
    simp only [if_neg hspf]
    rfl
  · show W.raised.holeIn spf i ↔ _
    rw [holeIn_raised, holeIn_withHolesIn_same]
    have hBh : (∃ x ∈ B.holesIn spf, x.1 ≤ i ∧ i ≤ x.2) ↔ s.holeIn spf i := hBf i
    simp only [List.mem_append]
    constructor
    · rintro ⟨x, hx | hx, h1, h2⟩
      · exact Or.inl (hBh.mp ⟨x, hx, h1, h2⟩)
      · right
        cases hlm : listMax page with
        | none => simp [below, hlm] at hx
        | some hm =>
          simp only [below, hlm] at hx
          have := (inHole_uncovered _ _ _ i).mp ⟨x, hx, h1, h2⟩
          exact ⟨hm, rfl, this.1.1, this.1.2⟩
    · rintro (h | ⟨hm, hlm, h1, h2⟩)
      · obtain ⟨x, hx, hx1, hx2⟩ := hBh.mpr h
        exact ⟨x, Or.inl hx, hx1, hx2⟩
      · by_cases hs : s.holeIn spf i
        · obtain ⟨x, hx, hx1, hx2⟩ := hBh.mpr hs
          exact ⟨x, Or.inl hx, hx1, hx2⟩
        · have hu : ∃ x ∈ uncovered (s.holesIn spf) (s.fillFloor m spf + 1) (provenFrom page closed hm - 1),
              x.1 ≤ i ∧ i ≤ x.2 := (inHole_uncovered _ _ _ i).mpr ⟨⟨h1, h2⟩, hs⟩
          obtain ⟨x, hx, hx1, hx2⟩ := hu
          refine ⟨x, Or.inr ?_, hx1, hx2⟩
          simp only [below, hlm]
          exact hx
  · unfold commitStoreIn HStore.storePageIn HStore.closeFillIn
    simp only [if_neg hspf]
    rfl


theorem le_newestIn {s : HStore} {m : Nat → List Space} {sp : Space} {j : Nat} (hj : j ∈ s.stored) (hjs : sp ∈ m j) :
    j ≤ s.newestIn m sp := by
  unfold HStore.newestIn
  have hmem : j ∈ s.stored.filter fun i => (m i).contains sp := List.mem_filter.mpr ⟨hj, by simpa using hjs⟩
  cases hl : listMax (s.stored.filter fun i => (m i).contains sp) with
  | none => rw [listMax_none hl] at hmem; cases hmem
  | some n => simp only [Option.getD_some]; exact listMax_ge hl j hmem

theorem markOf_raised (s : HStore) (th : Nat) : s.raised.markOf th = s.markOf th := by
  unfold HStore.markOf; rw [raised_marks]

/-- A thread's or a tag's fill commit (a fresh one): P outside the main history after it. Its own space: an id under
no hole of it after the close is one the close left alone (the kept window, or outside the range: held before, and the
page's hole below it), or one made after the answer and owed, at or above all its space proves (I-2). -/
theorem POther.commitOther {m : Nat → List Space} {S : List Nat} {s X : HStore} {B : Nat → Prop} (hshape : SpacesShape m)
    (htag : ThreadTagSub m)
    (h : POther m S s) (hmk : MarkOk S s) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId)
    {spf : Space} (hspf : spf ≠ Space.main) {ch : Bool} {page gone answer : List Nat} {closed : Nat × Nat}
    {n₀ next : Nat}
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      (∀ i, s.anchor < i → i ≤ s2.anchor → ¬ s2.hole i) ∧ s.anchor ≤ s2.anchor ∧
      (∀ sp, sp ≠ Space.main → sp ≠ spf → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != spf) ∧ s.anchor + 1 ≤ i ∧
          i ≤ j - 1)) ∧
      (∀ i, s2.holeIn spf i ↔ s.holeIn spf i ∨
        ∃ h, listMax page = some h ∧ s.fillFloor m spf + 1 ≤ i ∧ i ≤ provenFrom page closed h - 1) ∧
      X = ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed
        (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf
          (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)).markAfter
            s2 m spf ch answer closed n₀)
    (hgone : ∀ i ∈ S, i ∉ gone) (hsub : ∀ j ∈ page, j ∈ answer)
    {J : Nat × Nat} (hJc : J.1 ≤ closed.1) (hpJ : ∀ j ∈ page, J.1 ≤ j)
    (hpage : ∀ i ∈ S, spf ∈ m i → i ∉ s.stored → ∀ j ∈ page, J.1 ≤ i → i < j → i ∈ page)
    (hclosed : ∀ i ∈ S, spf ∈ m i → i ∉ s.stored → closed.1 ≤ i → i ≤ closed.2 →
      i ∈ page ∨ (next ≤ i ∧ B i))
    (hans : ∀ j ∈ answer, j < next) (hn0 : n₀ < next)
    (hatop : ∀ a, s.synced = some a → a ∈ S → B a → a ∈ s.stored)
    (hr1 : ∀ i ∈ S, i ≤ X.raised.anchor → i ∈ X.raised.stored ∨ X.raised.hole i) : POther m S X.raised := by
  obtain ⟨s2, hs2st, hs2mk, hs2nh, hs2le, hs2o, hs2f, hX⟩ := hsh
  obtain ⟨mk, hmkX⟩ := markAfter_shape ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)) s2 m spf ch answer closed n₀
  have hXe : X = { ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)) with marks := mk } := by rw [hX, hmkX]
  have hme := closeThreadTags_mainEq (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))) spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)
  have hXst : ∀ j, j ∈ X.stored ↔ j ∈ s2.stored := fun j => by
    rw [hXe]; show j ∈ (HStore.closeThreadTags _ _ _).stored ↔ _; rw [hme.stored]; simp
  have hXhole : ∀ i, X.hole i ↔ s2.hole i := fun i => by
    rw [hXe]; show (HStore.closeThreadTags _ _ _).hole i ↔ _
    unfold HStore.hole; rw [hme.holes]; simp [HStore.withHolesIn, hspf]
  have hXa : X.anchor = s2.anchor := by
    rw [hXe]; show (HStore.closeThreadTags _ _ _).anchor = _; rw [hme.anchor]; simp [HStore.anchor]
  have hXin : ∀ sp, sp ≠ spf → ∀ i, X.holeIn sp i ↔ s2.holeIn sp i ∧
      ¬ ((∃ th, spf = ((some th, 0) : Space) ∧ th < customBase ∧ sp ∈ HStore.threadTagSpaces th) ∧ s2.reaches sp = true ∧
        ∃ q ∈ (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2), q.1 ≤ i ∧ i ≤ q.2) :=
    fun sp hne i => by
      rw [hXe]; show (HStore.closeThreadTags _ _ _).holeIn sp i ↔ _
      rw [holeIn_closeThreadTags, holeIn_withHolesIn_other s2 _ hne i, reaches_withHolesIn_other s2 _ hne]
  have hXinf : ∀ i, X.holeIn spf i ↔ s2.holeIn spf i ∧ (¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨
      ∃ lo hi, keptBelowNewerIn s2 m spf answer closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) := fun i => by
    rw [hXe]
    show (HStore.closeThreadTags _ _ _).holeIn spf i ↔ _
    have hns : ¬ ((∃ th, spf = ((some th, 0) : Space) ∧ th < customBase ∧ spf ∈ HStore.threadTagSpaces th) ∧
        (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).reaches spf = true ∧
        ∃ q ∈ (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2), q.1 ≤ i ∧ i ≤ q.2) := fun ⟨⟨th, he, _, hm⟩, _⟩ => by
      rw [he] at hm; exact own_not_threadTag th th hm
    rw [holeIn_closeThreadTags, and_iff_left hns, holeIn_withHolesIn_same]
    exact inHole_closeSkipping _ _ _
      (fun lo hi hk => let w := keptBelowNewerIn_window hk; ⟨w.1, w.2.1, w.2.2.1⟩) i
  have hanc : ∀ i ∈ S, i ∉ X.raised.stored → s.anchor < i → X.raised.anchor < i := fun i hiS hs ha => by
    refine Nat.lt_of_not_le fun hle => ?_
    rcases hr1 i hiS hle with h' | h'
    · exact hs h'
    · rw [hole_raised] at h'
      by_cases h2 : i ≤ s2.anchor
      · exact hs2nh i ha h2 ((hXhole i).mp h')
      · exact raised_noHole X (by rw [hXa]; omega) hle h'
  have hFst : ∀ j, j ∈ X.raised.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone := fun j => by
    rw [raised_stored, hXst, hs2st]
  have hmark : ∀ th, X.raised.markOf th = s.markOf th ∨ (spf = (some th, 0) ∧ ∃ t, listMax answer = some t ∧
      X.raised.markOf th = t ∧ ∀ i, max (s.markOf th) s2.anchor < i → i ≤ t →
        (∃ p ∈ uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2,
          p.1 ≤ i ∧ i ≤ p.2) ∨ X.holeIn spf i) := fun th => by
    have hm3 : ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)).markOf th = s.markOf th := by
      unfold HStore.markOf; rw [closeThreadTags_marks, withHolesIn_marks, hs2mk]
    have ha3 : ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)).anchor = s2.anchor := by rw [hme.anchor]; simp [HStore.anchor]
    rw [markOf_raised, hX]
    rcases markAfter_markOf ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)) s2 m spf ch answer closed n₀ th with h' | ⟨he, t, ht, h1, h2⟩
    · exact Or.inl (h'.trans hm3)
    · refine Or.inr ⟨he, t, ht, h1, fun i hi1 hi2 => ?_⟩
      rw [hm3, ha3] at h2
      rcases h2 i hi1 hi2 with h3 | h3
      · exact Or.inl h3
      · right; rw [← hX, hXe]; exact h3
  have hspfP : ∀ i ∈ S, spf ∈ m i → i ∉ X.raised.stored → ¬ X.raised.holeIn spf i →
      ((∀ j ∈ X.raised.stored, spf ∈ m j → j < i) ∧ X.raised.anchor < i ∧ X.raised.markIn spf < i) := by
    intro i hiS hspi hs hh
    have hs0 : i ∉ s.stored := fun h' => hs ((hFst i).mpr ⟨Or.inl h', hgone i hiS⟩)
    have hip : i ∉ page := fun h' => hs ((hFst i).mpr ⟨Or.inr h', hgone i hiS⟩)
    rw [holeIn_raised] at hh
    have hFm : ∀ th, spf = (some th, 0) → X.raised.markIn spf = X.raised.markOf th := fun th he => by
      rw [he, markIn_thread]
    by_cases hB : (closed.1 ≤ i ∧ i ≤ closed.2) ∧
        ¬ ∃ lo hi, keptBelowNewerIn s2 m spf answer closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi
    · -- in the closed range, outside the kept window: made after the answer, owed, at or above all `spf` proves
      obtain ⟨hn, hbeh⟩ := (hclosed i hiS hspi hs0 hB.1.1 hB.1.2).resolve_left hip
      have ht : (listMax answer).getD (closed.1 - 1) < i := by
        cases hla : listMax answer with
        | none => simp only [Option.getD_none]; have := hpos i hiS; omega
        | some t => simp only [Option.getD_some]; exact Nat.lt_of_lt_of_le (hans t (listMax_mem hla)) hn
      have hprov := keptBelowNewerIn_spec s2 m spf answer closed n₀ hB.1.2 hB.1.1 ht (by omega) hB.2
      unfold HStore.provenIn at hprov
      have hnew : s2.newestIn m spf ≤ i := by omega
      have hmk2 : s2.markIn spf ≤ i := by omega
      have ha2 : s2.anchor ≤ i := by omega
      have hsa : s.anchor < i := by
        refine Nat.lt_of_le_of_ne (Nat.le_trans hs2le ha2) fun he => hs0 ?_
        have hsy : s.synced = some i := by
          cases hsy : s.synced with
          | none => simp [HStore.anchor, hsy] at he; have := hpos i hiS; omega
          | some a => simp [HStore.anchor, hsy] at he; rw [he]
        exact hatop i hsy hiS hbeh
      refine ⟨fun j hj hjs => ?_, hanc i hiS hs hsa, ?_⟩
      · rw [raised_stored, hXst] at hj
        exact Nat.lt_of_le_of_ne (Nat.le_trans (le_newestIn hj hjs) hnew) fun he => hs (by
          rw [raised_stored, hXst]; exact he ▸ hj)
      · rcases hshape i spf hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
        · exact absurd h0 hspf
        · rw [markIn_tag _ h0]; exact hpos i hiS
        · rw [hFm th rfl]
          rcases hmark th with h' | ⟨_, t, hlt, h1, _⟩
          · rw [h']
            have h2 : s.markOf th ≤ i := by
              have := hmk2; rw [markIn_thread] at this; unfold HStore.markOf at this ⊢; rw [hs2mk] at this
              exact this
            refine Nat.lt_of_le_of_ne h2 fun he => ?_
            rcases hmk th with h3 | h3 | h3
            · rw [h3] at he; have := hpos i hiS; omega
            · exact hs0 (he ▸ h3)
            · exact h3 (he ▸ hiS)
          · rw [h1]; exact Nat.lt_of_lt_of_le (hans t (listMax_mem hlt)) hn
        · rw [markIn_threadTag _ hth]; exact hpos i hiS
    · -- the close left `i` alone: no hole of `spf` held it before either, nor the page's hole below it
      have hA : ¬ s2.holeIn spf i := fun h' => hh ((hXinf i).mpr ⟨h', by
        by_cases hc : closed.1 ≤ i ∧ i ≤ closed.2
        · exact Or.inr (Classical.byContradiction fun hk => hB ⟨hc, hk⟩)
        · exact Or.inl hc⟩)
      rw [hs2f] at hA
      have hs1 : ¬ s.holeIn spf i := fun h' => hA (Or.inl h')
      have hp := (provenIn_lt_iff (hpos i hiS)).mp (h spf hspf i hiS hspi hs0 hs1)
      have hfl : s.fillFloor m spf < i := by
        unfold HStore.fillFloor
        have := (newestIn_lt_iff (hpos i hiS)).mpr hp.1
        exact Nat.max_lt.mpr ⟨Nat.max_lt.mpr ⟨hp.2.1, this⟩, hp.2.2⟩
      -- inside the closed range the kept window holds it, above the answer's newest
      have hkept : closed.1 ≤ i → i ≤ closed.2 → ∀ t, listMax answer = some t → t < i := fun h1 h2 t ht => by
        have hk : ∃ lo hi, keptBelowNewerIn s2 m spf answer closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi :=
          Classical.byContradiction fun hk => hB ⟨⟨h1, h2⟩, hk⟩
        obtain ⟨lo, hi, hk, hl, _⟩ := hk
        have := (keptBelowNewerIn_window hk).2.2.2
        rw [ht] at this; simp only [Option.getD_some] at this; omega
      refine ⟨fun j hj hjs => ?_, hanc i hiS hs hp.2.1, ?_⟩
      · rw [hFst] at hj
        rcases hj.1 with hjo | hjp
        · exact hp.1 j hjo hjs
        by_cases hjo : j ∈ s.stored
        · exact hp.1 j hjo hjs
        refine Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun hij => ?_) (fun he => hip (he ▸ hjp))
        by_cases hJi : J.1 ≤ i
        · exact hip (hpage i hiS hspi hs0 j hjp hJi hij)
        · -- below the justified range: under the fill's own-space hole, below the page or the closed range
          obtain ⟨hm, hlm⟩ : ∃ hm, listMax page = some hm := by
            cases hl : listMax page with
            | none => rw [listMax_none hl] at hjp; cases hjp
            | some hm => exact ⟨hm, rfl⟩
          have hpf : J.1 ≤ provenFrom page closed hm := by
            unfold provenFrom
            split
            · exact hJc
            · cases hl : listMin page with
              | none => exact hpJ hm (listMax_mem hlm)
              | some lo => exact hpJ lo (listMin_mem hl)
          exact hA (Or.inr ⟨hm, hlm, by omega, by omega⟩)
      · rcases hshape i spf hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
        · exact absurd h0 hspf
        · rw [markIn_tag _ h0]; exact hpos i hiS
        · rw [hFm th rfl]
          have hmi := hp.2.2; rw [markIn_thread] at hmi
          rcases hmark th with h' | ⟨_, t, hlt, h1, h2⟩
          · rw [h']; exact hmi
          · rw [h1]
            refine Nat.lt_of_not_le fun hle => ?_
            have hsa2 : s2.anchor < i := by
              have := hanc i hiS hs hp.2.1
              have := anchor_le_raised X
              rw [hXa] at this; omega
            rcases h2 i (Nat.max_lt.mpr ⟨hmi, hsa2⟩) hle with h3 | h3
            · rw [inHole_uncovered] at h3
              exact absurd (hkept h3.1.1 h3.1.2 t hlt) (by omega)
            · exact hh h3
        · rw [markIn_threadTag _ hth]; exact hpos i hiS
  intro sp hsp i hiS hspi hs hh
  by_cases hsf : sp = spf
  · subst hsf; exact (provenIn_lt_iff (hpos i hiS)).mpr (hspfP i hiS hspi hs hh)
  have hs0 : i ∉ s.stored := fun h' => hs ((hFst i).mpr ⟨Or.inl h', hgone i hiS⟩)
  have hip : i ∉ page := fun h' => hs ((hFst i).mpr ⟨Or.inr h', hgone i hiS⟩)
  rw [holeIn_raised] at hh
  have hFm : ∀ th, sp = (some th, 0) → X.raised.markIn sp = X.raised.markOf th := fun th he => by
    rw [he, markIn_thread]
  refine (provenIn_lt_iff (hpos i hiS)).mpr ?_
  by_cases htg : (∃ th, spf = ((some th, 0) : Space) ∧ th < customBase ∧ sp ∈ HStore.threadTagSpaces th) ∧ ∃ q ∈ (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2), q.1 ≤ i ∧ i ≤ q.2
  · -- a thread's own fill took `i` from one of its tag spaces: `i` lies in the thread's own space, closed there too
    obtain ⟨⟨th, hth, _, hmem⟩, q, hq, hq1, hq2⟩ := htg
    have hspi' : spf ∈ m i := by rw [hth]; exact htag i th sp hmem hspi
    have hiq := (inHole_uncovered _ _ _ i).mp ⟨q, hq, hq1, hq2⟩
    have hnf : ¬ X.raised.holeIn spf i := by
      rw [holeIn_raised, hXinf]
      rintro ⟨h2, hc | ⟨lo, hi, hk, hl1, hl2⟩⟩
      · exact hc hiq.1
      · exact hiq.2 ((inHole_clipTo _ _ _ i).mpr ⟨h2, hl1, hl2⟩ |> fun h => by rw [hk]; exact h)
    obtain ⟨hj, ha, _⟩ := hspfP i hiS hspi' hs hnf
    refine ⟨fun j hj' hjs => hj j hj' (by rw [hth]; exact htag j th sp hmem hjs), ha, ?_⟩
    rw [markIn_threadTag _ hmem]; exact hpos i hiS
  · -- another space: holes only added, its new ids' from just above the anchor
    have hs1 : ¬ s2.holeIn sp i := fun h' => hh ((hXin sp hsf i).mpr ⟨h', fun ⟨a, _, b⟩ => htg ⟨a, b⟩⟩)
    rw [hs2o sp hsp hsf] at hs1
    have hp := (provenIn_lt_iff (hpos i hiS)).mp (h sp hsp i hiS hspi hs0 fun h' => hs1 (Or.inl h'))
    refine ⟨fun j hj hjs => ?_, hanc i hiS hs hp.2.1, ?_⟩
    · rw [hFst] at hj
      by_cases hjo : j ∈ s.stored
      · exact hp.1 j hjo hjs
      have hjp : j ∈ page := hj.1.resolve_left hjo
      refine Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun hij => ?_) (fun he => hip (he ▸ hjp))
      by_cases hre : s.reaches sp = true
      · exact hs1 (Or.inr ⟨hre, j,
          List.mem_filter.mpr ⟨List.mem_filter.mpr ⟨hjp, by simpa using hjo⟩, decide_eq_true (by have := hp.2.1; omega)⟩,
          List.mem_filter.mpr ⟨hjs, by simpa using hsf⟩,
          by have := hp.2.1; omega, by omega⟩)
      · exact hs1 (Or.inl (holeIn_of_not_reaches hre (hpos i hiS) (htop i hiS)))
    · rcases hshape i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
      · exact absurd h0 hsp
      · rw [markIn_tag _ h0]; exact hpos i hiS
      · rw [hFm th rfl]
        have hmi := hp.2.2; rw [markIn_thread] at hmi
        rcases hmark th with h' | ⟨he, _⟩
        · rw [h']; exact hmi
        · exact absurd he.symm hsf
      · rw [markIn_threadTag _ hth]; exact hpos i hiS

/-! ### A stale page's commit: the fresh commit's stages, its ids unverified instead of its gone deleted -/

theorem staleMain_shape (m : Nat → List Space) (ch : Bool) (s : HStore) (page ids answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : ∃ s2 : HStore,
    (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ ([] : List Nat)) ∧ s2.marks = s.marks ∧
    s2.anchor = (s.storePage page closed).anchor ∧ (∀ i, s2.hole i ↔ (s.storePage page closed).hole i) ∧
    (∀ sp, sp ≠ Space.main → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
      ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧
        i ≤ closed.1 - 1)) ∧
    staleStoreIn m Space.main ch s page ids answer closed n₀ =
      (uncovered (clipTo s2.holes (keptBelowNewer s2 answer closed n₀)) closed.1 closed.2).foldl
        (fun t p => t.removeTags p.1 p.2) (s2.closeFill answer closed n₀) := by
  let s1 := (s.storePage page closed).fillOthers m Space.main (page.filter fun i => !s.stored.contains i) s.anchor closed
  let s2 : HStore := { s1 with unverified := s1.unverified ++ ids }
  have hme := fillOthers_main_mainEq (s.storePage page closed) m (page.filter fun i => !s.stored.contains i) s.anchor
    closed
  refine ⟨s2, fun j => ?_, ?_, ?_, fun i => ?_, fun sp hsp i => ?_, ?_⟩
  · show j ∈ s1.stored ↔ _
    rw [hme.stored]
    unfold HStore.storePage
    simp only [raised_stored, List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not, List.not_mem_nil, not_false_eq_true, and_true]
    constructor
    · rintro (h1 | ⟨h1, _⟩)
      · exact Or.inl h1
      · exact Or.inr h1
    · rintro h1
      by_cases hs : j ∈ s.stored
      · exact Or.inl hs
      · exact Or.inr ⟨h1.resolve_left hs, hs⟩
  · show s1.marks = s.marks
    simp [s1]
  · show s1.anchor = _
    exact hme.anchor
  · show (∃ h ∈ s1.holes, _) ↔ _
    rw [hme.holes]; rfl
  · show s1.holeIn sp i ↔ _
    rw [holeIn_fillOthers, holeIn_storePage s page closed hsp, reaches_storePage]
    simp only [ite_true]
  · unfold staleStoreIn HStore.storePageIn HStore.closeFillIn
    simp only [ite_true, markAfter_main]
    rfl

theorem staleOther_shape (m : Nat → List Space) {spf : Space} (hspf : spf ≠ Space.main) (ch : Bool) (s : HStore)
    (page ids answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : ∃ s2 : HStore,
    (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ ([] : List Nat)) ∧ s2.marks = s.marks ∧
    (∀ i, s.anchor < i → i ≤ s2.anchor → ¬ s2.hole i) ∧ s.anchor ≤ s2.anchor ∧
    (∀ sp, sp ≠ Space.main → sp ≠ spf → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
      ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != spf) ∧ s.anchor + 1 ≤ i ∧
        i ≤ j - 1)) ∧
    (∀ i, s2.holeIn spf i ↔ s.holeIn spf i ∨
      ∃ h, listMax page = some h ∧ s.fillFloor m spf + 1 ≤ i ∧ i ≤ provenFrom page closed h - 1) ∧
    staleStoreIn m spf ch s page ids answer closed n₀ =
      ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags
        spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)).markAfter
        s2 m spf ch answer closed n₀ := by
  let fresh := page.filter fun i => !s.stored.contains i
  let B := ({ s with stored := s.stored ++ fresh } : HStore).fillOthers m spf fresh s.anchor closed
  let below : List (Nat × Nat) := match listMax page with
    | some h => uncovered (s.holesIn spf) (s.fillFloor m spf + 1) (provenFrom page closed h - 1)
    | none => []
  let W := B.withHolesIn spf (B.holesIn spf ++ below)
  let s2 : HStore := { W.raised with unverified := W.raised.unverified ++ ids }
  have hWst : W.stored = s.stored ++ fresh := by simp [W, B]
  have hWa : W.anchor = s.anchor := by simp [W, B, HStore.anchor]
  have hBf : ∀ i, B.holeIn spf i ↔ s.holeIn spf i := fun i => by
    rw [holeIn_fillOthers]
    constructor
    · rintro (h | ⟨_, j, _, hj, _⟩)
      · exact h
      · simp at hj
    · exact Or.inl
  refine ⟨s2, fun j => ?_, ?_, fun i ha hle => ?_, ?_, fun sp hsp hne i => ?_, fun i => ?_, ?_⟩
  · show j ∈ W.raised.stored ↔ _
    rw [raised_stored, hWst]
    simp only [List.mem_append, List.mem_filter, fresh, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not, List.not_mem_nil, not_false_eq_true, and_true]
    constructor
    · rintro (h1 | ⟨h1, _⟩)
      · exact Or.inl h1
      · exact Or.inr h1
    · rintro h1
      by_cases hs : j ∈ s.stored
      · exact Or.inl hs
      · exact Or.inr ⟨h1.resolve_left hs, hs⟩
  · show W.raised.marks = s.marks
    simp [W, B]
  · show ¬ (∃ h ∈ W.raised.holes, _)
    rw [raised_holes]
    exact raised_noHole W (by rw [hWa]; exact ha) hle
  · show s.anchor ≤ W.raised.anchor
    rw [← hWa]; exact anchor_le_raised W
  · show W.raised.holeIn sp i ↔ _
    rw [holeIn_raised, holeIn_withHolesIn_other _ _ hne, holeIn_fillOthers]
    simp only [if_neg hspf]
    rfl
  · show W.raised.holeIn spf i ↔ _
    rw [holeIn_raised, holeIn_withHolesIn_same]
    have hBh : (∃ x ∈ B.holesIn spf, x.1 ≤ i ∧ i ≤ x.2) ↔ s.holeIn spf i := hBf i
    simp only [List.mem_append]
    constructor
    · rintro ⟨x, hx | hx, h1, h2⟩
      · exact Or.inl (hBh.mp ⟨x, hx, h1, h2⟩)
      · right
        cases hlm : listMax page with
        | none => simp [below, hlm] at hx
        | some hm =>
          simp only [below, hlm] at hx
          have := (inHole_uncovered _ _ _ i).mp ⟨x, hx, h1, h2⟩
          exact ⟨hm, rfl, this.1.1, this.1.2⟩
    · rintro (h | ⟨hm, hlm, h1, h2⟩)
      · obtain ⟨x, hx, hx1, hx2⟩ := hBh.mpr h
        exact ⟨x, Or.inl hx, hx1, hx2⟩
      · by_cases hs : s.holeIn spf i
        · obtain ⟨x, hx, hx1, hx2⟩ := hBh.mpr hs
          exact ⟨x, Or.inl hx, hx1, hx2⟩
        · have hu : ∃ x ∈ uncovered (s.holesIn spf) (s.fillFloor m spf + 1) (provenFrom page closed hm - 1),
              x.1 ≤ i ∧ i ≤ x.2 := (inHole_uncovered _ _ _ i).mpr ⟨⟨h1, h2⟩, hs⟩
          obtain ⟨x, hx, hx1, hx2⟩ := hu
          refine ⟨x, Or.inr ?_, hx1, hx2⟩
          simp only [below, hlm]
          exact hx
  · unfold staleStoreIn HStore.storePageIn HStore.closeFillIn
    simp only [if_neg hspf]
    rfl


/-! ### The invariant in every world -/

/-- A chat without an anchor holds every server id it lacks and is not owed under a hole in every space (a fill of such
a chat may close a range above its page and store the page with no hole below it). Phase C4i made it every chat's, not
only a confirming one's: exactness per space (`Proofs/History/Exact.lean`) reads it of channels too. -/
def ConfOk (m : Nat → List Space) (c : HChat) (s : HStore) : Prop :=
  s.synced = none → ∀ sp, sp ≠ Space.main → ∀ i ∈ c.server, sp ∈ m i → i ∉ s.stored →
    i ∉ s.behind → s.holeIn sp i

/-- What every chat keeps outside the main history: P, its marks, and its holes before an anchor. -/
structure ChatSpaces (m : Nat → List Space) (c : HChat) (s : HStore) : Prop where
  p : POther m c.server s
  marks : MarkOk c.server s
  conf : ConfOk m c s

def SpacesOk (w : HistoryWorld) : Prop := ∀ c ∈ w.chats, ChatSpaces w.spacesOf c (w.store c.peer)

theorem SpacesOk.write {w w' : HistoryWorld} (h : SpacesOk w) (hsp : w'.spaces = w.spaces) {peer : Nat} {F : HStore}
    (hst : ∀ q, w'.store q = if q = peer then F else w.store q)
    (hchats : ∀ c' ∈ w'.chats, c'.peer ≠ peer → c' ∈ w.chats)
    (hpeer : ∀ c' ∈ w'.chats, c'.peer = peer → ChatSpaces w.spacesOf c' F) : SpacesOk w' := by
  intro c' hc'
  rw [show w'.spacesOf = w.spacesOf from funext (spacesOf_congr hsp), hst]
  by_cases hp : c'.peer = peer
  · rw [if_pos hp]; exact hpeer c' hc' hp
  · rw [if_neg hp]; exact h c' (hchats c' hc' hp)

theorem SpacesOk.congr {w w' : HistoryWorld} (h : SpacesOk w) (hc : w'.chats = w.chats) (hs : w'.stores = w.stores)
    (hsp : w'.spaces = w.spaces := by first | rfl | simp) : SpacesOk w' := by
  intro c' hc'
  have hst : w'.store c'.peer = w.store c'.peer := by simp [HistoryWorld.store, hs]
  rw [show w'.spacesOf = w.spacesOf from funext (spacesOf_congr hsp), hst]
  exact h c' (hc ▸ hc')

theorem mem_mapPeer {chats : List HChat} {peer : Nat} {g : HChat → HChat} (hg : ∀ d, (g d).peer = d.peer)
    {c' : HChat} (hc' : c' ∈ chats.map (fun d => if d.peer == peer then g d else d)) :
    (c'.peer ≠ peer → c' ∈ chats) ∧ (c'.peer = peer → ∃ d ∈ chats, d.peer = peer ∧ c' = g d) := by
  obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
  by_cases hdp : d.peer = peer
  · simp only [hdp, beq_self_eq_true, ite_true]
    exact ⟨fun h => absurd ((hg d).trans hdp) h, fun _ => ⟨d, hd, hdp, rfl⟩⟩
  · have : (d.peer == peer) = false := by simpa using hdp
    simp only [this, Bool.false_eq_true, ite_false]
    exact ⟨fun _ => hd, fun h => absurd h hdp⟩

theorem chat_eq {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {peer : Nat} {c d : HChat}
    (hc : w.chat? peer = some c) (hd : d ∈ w.chats) (hp : d.peer = peer) : d = c := by
  have := chat?_of_mem hn hd; rw [hp, hc] at this; exact (Option.some.inj this).symm

theorem MarkOk.step {S S' : List Nat} {s X : HStore} (h : MarkOk S s) (hmk : X.marks = s.marks)
    (hkeep : ∀ i ∈ S', i ∈ s.stored → i ∈ X.stored) (hS : ∀ i ∈ S', i ∈ S ∨ ∀ th, s.markOf th < i) :
    MarkOk S' X := by
  intro th
  have he : X.markOf th = s.markOf th := by unfold HStore.markOf; rw [hmk]
  rw [he]
  rcases h th with h0 | h0 | h0
  · exact Or.inl h0
  · by_cases hS' : s.markOf th ∈ S'
    · exact Or.inr (Or.inl (hkeep _ hS' h0))
    · exact Or.inr (Or.inr hS')
  · refine Or.inr (Or.inr fun hS' => ?_)
    rcases hS _ hS' with h1 | h1
    · exact h0 h1
    · exact absurd (h1 th) (Nat.lt_irrefl _)

theorem ConfOk.step {m : Nat → List Space} {c c' : HChat} {s X : HStore} (h : ConfOk m c s)
    (hrec : c'.reconciles = c.reconciles) (hsy : X.synced = none → s.synced = none)
    (hS : ∀ i ∈ c'.server, i ∈ c.server) (hst : ∀ i ∈ c'.server, i ∉ X.stored → i ∉ s.stored)
    (hmono : ∀ sp, sp ≠ Space.main → ∀ i ∈ c'.server, i ∉ X.stored → s.holeIn sp i → X.holeIn sp i)
    (hbeh : X.synced = none → ∀ i ∈ c'.server, i ∉ X.behind → i ∉ s.behind := by intro _ _ _ h; exact h) :
    ConfOk m c' X := fun hn sp hsp i hiS hspi hs hb =>
  hmono sp hsp i hiS hs (h (hsy hn) sp hsp i (hS i hiS) hspi (hst i hiS hs) (hbeh hn i hiS hb))

/-- The main history's R1 and G of a world, at one chat. -/
theorem main_facts {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {c : HChat} (hc : c ∈ w.chats) :
    (∀ i ∈ c.server, i ≤ (w.store c.peer).anchor → i ∈ (w.store c.peer).stored ∨ (w.store c.peer).hole i) ∧
    (∀ i ∈ c.server, i ∉ (w.store c.peer).stored → ¬ (w.store c.peer).hole i →
      ∀ j ∈ (w.store c.peer).stored, j < i) := by
  refine ⟨(h.chat c hc).r1, fun i hiS hs hh j hj => ?_⟩
  have hg := hAgrees_server_of hi h.unverified (fun c hc b hb hbs => (h.chat c hc).owed b hb hbs) c hc i hiS
  rcases hg with hg | hg | hg
  · exact absurd hg hs
  · exact absurd hg hh
  · exact hg j hj

/-- The first world: every space of every chat one hole, no mark. -/
theorem spacesOk_initial (chats : List HChat) (nextId : Nat) (spaces : List (Nat × MsgSpaces))
    (hc : ∀ c ∈ chats, ∀ i ∈ c.server, 0 < i ∧ i ≤ topId) : SpacesOk { chats, nextId, stores := [], spaces } := by
  intro c hcm
  have hst : ({ chats, nextId, stores := [], spaces } : HistoryWorld).store c.peer = {} := rfl
  have hhole : ∀ sp, sp ≠ Space.main → ∀ i ∈ c.server, ({} : HStore).holeIn sp i := fun sp hsp i hi =>
    holeIn_unwritten hsp rfl (hc c hcm i hi).1 (hc c hcm i hi).2
  rw [hst]
  exact ⟨fun sp hsp i hi _ _ hh => absurd (hhole sp hsp i hi) hh,
    fun th => Or.inl (by simp [HStore.markOf]), fun _ sp hsp i hi _ _ _ => hhole sp hsp i hi⟩


/-! ### The moves that write a store -/

theorem POther.mono {m : Nat → List Space} {S S' : List Nat} {s : HStore} (h : POther m S s)
    (hS : ∀ i ∈ S', i ∈ S) : POther m S' s :=
  fun sp hsp i hi hspi hs hh => h sp hsp i (hS i hi) hspi hs hh

theorem gapped_synced_none {s : HStore} {lo hi next : Nat} (h : (s.gapped lo hi next).synced = none) :
    s.synced = none := by
  unfold HStore.gapped at h
  cases hs : s.synced with
  | none => rfl
  | some a => rw [hs] at h; dsimp only at h; split at h <;> cases h

theorem listMin_single (x : Nat) : listMin [x] = some x := by simp [listMin]
theorem listMax_single (x : Nat) : listMax [x] = some x := by simp [listMax]

/-- The post-step facts at the written chat: R1 of the written store, its ids real. -/
theorem post_r1 {w' : HistoryWorld} (ha' : AnchorOk w') {c' : HChat} (hc' : c' ∈ w'.chats) {peer : Nat} {F : HStore}
    (hp : c'.peer = peer) (hF : w'.store peer = F) :
    ∀ i ∈ c'.server, i ≤ F.anchor → i ∈ F.stored ∨ F.hole i := by
  have := (ha'.chat c' hc').r1; rw [hp, hF] at this; exact this

theorem SpacesOk.missed {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (h : SpacesOk w) {peer : Nat}
    (hn : w.next (.missed peer) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hcond
    cases hn
    refine SpacesOk.write h rfl (peer := peer)
      (F := { w.store peer with behind := (w.store peer).behind ++ [w.nextId] })
      (fun q => store_setStore _ _ _ _) (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hcs := h d hd
    rw [hdp] at hcs
    refine ⟨POther.owe hcs.p (fun sp => provenIn_lt hi ha peer (ha.marks peer) _ sp) _,
      MarkOk.step hcs.marks rfl (fun i _ h' => h') (fun i hi' => ?_), fun hn => ?_⟩
    · rcases List.mem_append.mp hi' with h' | h'
      · exact Or.inl h'
      · rw [List.mem_singleton.mp h']; exact Or.inr fun th => markOf_lt hi.nextPos (ha.marks peer) th
    · intro sp hsp i hiS hspi hs hb
      rcases List.mem_append.mp hiS with h' | h'
      · exact hcs.conf hn sp hsp i h' hspi hs (fun hb' => hb (List.mem_append_left _ hb'))
      · rw [List.mem_singleton.mp h'] at hb
        exact absurd (List.mem_append_right _ (List.mem_singleton_self _)) hb
  · cases hn

theorem SpacesOk.delete {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (hi' : HInv w') (h : SpacesOk w)
    {peer id : Nat} (hn : w.next (.delete peer id) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · cases hn
    let X : HStore := { w.store peer with stored := (w.store peer).stored.filter (· != id),
                                           unverified := (w.store peer).unverified.filter (· != id) }
    have hst : ∀ q, (({ w.writeStore peer X with
        chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (· != id) } else d),
        deleted := (peer, id) :: w.deleted } : HistoryWorld)).store q = if q = peer then X.raised else w.store q :=
      fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (· != id) }) (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (· != id) }) (fun d => rfl) hc').2 hp
    have hcs := h d hd
    rw [hdp] at hcs
    have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
    have hXst : ∀ i, i ∈ X.stored ↔ i ∈ (w.store peer).stored ∧ i ≠ id := fun i => by simp [X]
    have hS : ∀ i ∈ d.server.filter (· != id), i ∈ d.server ∧ i ≠ id := fun i h' => by
      simpa using List.mem_filter.mp h'
    refine ⟨POther.keep hcs.p (fun i h' => hi'.pos _ hc' i h') (fun i h' => (hS i h').1)
      (fun i h' hs h'' => hs ((hXst i).mpr ⟨h'', (hS i h').2⟩)) (fun j hj => ((hXst j).mp hj).1) rfl rfl rfl hFr1,
      MarkOk.step hcs.marks (by simp [X]) (fun i h' h'' => by rw [raised_stored]; exact (hXst i).mpr ⟨h'', (hS i h').2⟩)
        (fun i h' => Or.inl (hS i h').1),
      ConfOk.step hcs.conf rfl (fun hn => by have := raised_synced_none (s := X) hn; exact this) (fun i h' => (hS i h').1)
        (fun i h' hs h'' => hs (by rw [raised_stored]; exact (hXst i).mpr ⟨h'', (hS i h').2⟩))
        (fun sp hsp i _ _ h'' => (holeIn_raised _ _ _).mpr h'')
        (fun _ i _ h' => by rw [raised_behind] at h'; exact h')⟩
  · cases hn

/-- A chat's facts outside the main history read only its server's and stored ids' spaces. -/
theorem ChatSpaces.congr {m m' : Nat → List Space} {c : HChat} {s : HStore} (h : ChatSpaces m c s)
    (hm : ∀ i, i ∈ c.server ∨ i ∈ s.stored → m' i = m i) : ChatSpaces m' c s :=
  ⟨fun sp hsp i hiS hspi hs hh => by
      rw [provenIn_congr (fun j hj => hm j (Or.inr hj))]
      exact h.p sp hsp i hiS (hm i (Or.inl hiS) ▸ hspi) hs hh,
   h.marks,
   fun hn sp hsp i hiS hspi hs hb => h.conf hn sp hsp i hiS (hm i (Or.inl hiS) ▸ hspi) hs hb⟩

/-- A retag (`retag`): its chat's spaces by `POther.retag`, every other chat's as they were (the message lies in no other
chat's server or store). -/
theorem SpacesOk.retag {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (h : SpacesOk w)
    {peer id : Nat} {e : MsgSpaces} (hn : w.next (.retag peer id e) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · rename_i hcond
    cases hn
    have hf := retagOk_facts hcond
    have hme := joinSpaces_mainEq w (w.store peer) id e
    have hst : ∀ q, ({ w.writeStore peer ((w.store peer).joinSpaces id (w.joinedBy id e)) with
        spaces := (id, e) :: w.spaces } : HistoryWorld).store q =
        if q = peer then ((w.store peer).joinSpaces id (w.joinedBy id e)).raised else w.store q :=
      fun q => store_setStore _ _ _ _
    intro c' hc'
    have hcm : c' ∈ w.chats := hc'
    have hcs := h c' hcm
    by_cases hp : c'.peer = peer
    · rw [hp] at hcs
      have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
      rw [(hst c'.peer).trans (if_pos hp)]
      refine ⟨POther.retag hcs.p (fun i h' => hi.pos c' hcm i h') (fun i h' => (ha'.chat _ hc').top i h') hf.stored
          (fun i hne => spacesOf_retag_ne w e hne _ rfl) (fun sp hsp hnot => ?_) hme hFr1,
        MarkOk.step hcs.marks (by simp [HStore.joinSpaces]) (fun i _ h'' => by rw [raised_stored, hme.stored]; exact h'')
          (fun i h' => Or.inl h'),
        fun hsy sp hsp i hiS hspi hs hb => ?_⟩
      · rw [spacesOf_retag_eq w id e _ rfl] at hsp
        exact List.mem_filter.mpr ⟨hsp, by simpa using hnot⟩
      · rw [raised_stored, hme.stored] at hs
        have hne : i ≠ id := fun he => hs (he ▸ hf.stored)
        rw [spacesOf_retag_ne w e hne _ rfl] at hspi
        have hsy0 : (w.store peer).synced = none := by
          have := raised_synced_none hsy; rw [hme.synced] at this; exact this
        rw [raised_behind, hme.behind] at hb
        rw [holeIn_raised]; unfold HStore.joinSpaces
        exact holeIn_addFanAllIn_of _ _ _ (hcs.conf hsy0 sp hsp i hiS hspi hs hb)
    · rw [(hst c'.peer).trans (if_neg hp)]
      refine hcs.congr fun i hi' => ?_
      by_cases hid : i = id
      · subst hid
        rcases hi' with h' | h'
        · exact absurd h' (hf.otherChats c' hcm hp)
        · exact absurd h' (hf.otherStored c'.peer hp)
      · exact spacesOf_retag_ne w e hid _ rfl
  · cases hn

theorem SpacesOk.foreignWrite {w w' : HistoryWorld} (ha' : AnchorOk w') (hi' : HInv w') (h : SpacesOk w)
    {peer id : Nat} (hn : w.next (.foreignWrite peer id) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · cases hn
    have hst : ∀ q, (w.writeStore peer ((w.store peer).storeOutAllFresh w.spacesOf id)).store q =
        if q = peer then ((w.store peer).storeOutAllFresh w.spacesOf id).raised else w.store q :=
      fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hcs := h c' hc'
    rw [hp] at hcs
    have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
    have hme := storeOutAllFresh_mainEq (w.store peer) w.spacesOf id
    have hXst : ∀ j, j ∈ (((w.store peer).storeOutAllFresh w.spacesOf id).raised).stored ↔
        j ∈ (w.store peer).stored ∨ j = id := fun j => by
      rw [raised_stored, hme.stored]; simp [HStore.storeOutFresh]
    refine ⟨POther.storeOutAllFresh hcs.p (fun i h' => hi'.pos _ hc' i h') (fun i h' => (ha'.chat _ hc').top i h') id hFr1,
      MarkOk.step hcs.marks (by simp) (fun i _ h'' => (hXst i).mpr (Or.inl h'')) (fun i h' => Or.inl h'),
      ConfOk.step hcs.conf rfl (fun hn => by
        have := raised_synced_none hn; rw [hme.synced] at this; exact this) (fun i h' => h')
        (fun i _ hs h'' => hs ((hXst i).mpr (Or.inl h''))) (fun sp hsp i _ _ h'' => ?_)
        (fun _ i _ h' => by rw [raised_behind, hme.behind] at h'; exact h')⟩
    rw [holeIn_raised]
    unfold HStore.storeOutAllFresh
    exact holeIn_addFanAllIn_of _ _ _
      ((holeIn_of_spaceHoles (t := (w.store peer).storeOutFresh id) (s := w.store peer) hsp rfl i).mpr h'')
  · cases hn

theorem SpacesOk.gap {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (hi' : HInv w') (h : SpacesOk w)
    {peer lo hi'' : Nat} {drop : List Nat} (hn : w.next (.gap peer lo hi'' drop) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · cases hn
    refine SpacesOk.write h rfl (fun q => store_setStore _ _ _ _)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
        (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
      (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hcs := h d hd
    rw [hdp] at hcs
    have hFr1 := post_r1 ha' hc' hp (store_setStore_same _ _ _)
    have hS : ∀ i ∈ d.server.filter (!drop.contains ·), i ∈ d.server := fun i h' => (List.mem_filter.mp h').1
    refine ⟨POther.gap (spacesShape w) (hcs.p.mono hS) (fun i h' => hi'.pos _ hc' i h')
        (fun i h' => (ha'.chat _ hc').top i h') (fun i h' => h') _ _ _ hi'' w.nextId hFr1,
      MarkOk.step hcs.marks (by simp) (fun i _ h'' => ?_) (fun i h' => Or.inl (hS i h')), ?_⟩
    · rw [raised_stored, (gappedAll_mainEq _ _ _ _).stored, gapped_stored]; exact h''
    · by_cases hf : (d.reconciles && (w.store peer).synced.isNone) = true
      · -- a confirming chat's gap without an anchor: every space holed from 1, owed ids up to the top dropped
        have hf' := hf
        simp only [Bool.and_eq_true, Option.isNone_iff_eq_none] at hf'
        simp only [hf, ↓reduceIte]
        intro hn sp hsp i hiS hspi hs hb
        have hiS0 := hS i hiS
        have hpos := hi'.pos _ hc' i hiS
        have htop := (ha'.chat _ hc').top i hiS
        rw [raised_stored, (gappedAll_mainEq _ _ _ _).stored, gapped_stored] at hs
        by_cases hold : (w.store peer).holeIn sp i
        · rw [holeIn_raised]
          unfold HStore.gappedAll; dsimp only
          apply holeIn_addOthersEvery_of
          rw [holeIn_of_spaceHoles hsp (gapped_spaceHoles _ _ _ _)]
          exact hold
        · have hb0 : i ∈ (w.store peer).behind := Classical.byContradiction fun hb0 =>
            hold (hcs.conf hf'.2 sp hsp i hiS0 hspi hs hb0)
          have hle : i ≤ hi'' := by
            refine Nat.le_of_not_lt fun hgt => hb ?_
            rw [raised_behind, (gappedAll_mainEq _ _ _ _).behind]
            simp only [HStore.gapped, hf'.2]
            exact List.mem_filter.mpr ⟨hb0, by simpa using hgt⟩
          have hp := (provenIn_lt_iff hpos).mp (hcs.p sp hsp i hiS0 hspi hs hold)
          rw [holeIn_raised]
          unfold HStore.gappedAll; dsimp only
          simp only [hf'.2]
          refine holeIn_addOthersEvery_cover _ ?_ hpos hle hpos htop
          rcases spacesShape w i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
          · exact absurd h0 hsp
          · exact Or.inl h0
          · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
            have := hp.2.2; rw [markIn_thread] at this
            unfold HStore.markOf; rw [gapped_marks]; exact this
          · exact Or.inr (Or.inr ⟨th, hth⟩)
      · simp only [hf, Bool.false_eq_true, ↓reduceIte]
        refine ConfOk.step hcs.conf rfl (fun hn => ?_) hS (fun i _ hs h'' => hs ?_) (fun sp hsp i _ _ h'' => ?_)
          (fun hn i _ hb => ?_)
        · have h1 := raised_synced_none hn
          rw [(gappedAll_mainEq _ _ _ _).synced] at h1
          have h2 := gapped_synced_none h1
          exact h2
        · rw [raised_stored, (gappedAll_mainEq _ _ _ _).stored, gapped_stored]; exact h''
        · rw [holeIn_raised]
          unfold HStore.gappedAll; dsimp only
          apply holeIn_addOthersEvery_of
          rw [holeIn_of_spaceHoles hsp (gapped_spaceHoles _ _ _ _)]
          exact h''
        · have h1 := raised_synced_none hn
          rw [(gappedAll_mainEq _ _ _ _).synced] at h1
          have h2 := gapped_synced_none h1
          have h3 : (w.store peer).synced = none := h2
          rw [raised_behind, (gappedAll_mainEq _ _ _ _).behind] at hb
          simp only [HStore.gapped, h3] at hb
          exact hb
  · cases hn

theorem SpacesOk.tooLong {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (hi' : HInv w') (h : SpacesOk w)
    {peer : Nat} {drop : List Nat} (hn : w.next (.tooLong peer drop) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hrec
    cases hn
    let T := tooLongStoreAll w.spacesOf (w.store peer) (c.server.filter (!drop.contains ·))
    let X := tooLongWrite w.spacesOf (w.store peer) (c.server.filter (!drop.contains ·)) c.forum w.topics
    have hst : ∀ q, (({ w.writeStore peer X with
        chats := w.chats.map (fun d => if d.peer == peer then
          { d with server := d.server.filter (!drop.contains ·) } else d),
        gaps := w.gaps + 1 } : HistoryWorld)).store q = if q = peer then X.raised else w.store q :=
      fun q => store_setStore _ _ _ _
    have hXT : MainEq X T := by
      simp only [X, T, tooLongWrite]; split
      · exact topicListReset_mainEq _ _ _
      · exact MainEq.refl _
    have hXmk : X.marks = T.marks := by simp [X, T]
    have hXh : ∀ sp i, T.holeIn sp i → X.holeIn sp i := by
      intro sp i h'; simp only [X, T, tooLongWrite]; split
      · exact holeIn_topicListReset_of h'
      · exact h'
    refine SpacesOk.write h rfl hst (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) }) (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) }) (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hcs := h d hd
    rw [hdp] at hcs
    have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
    have hS : ∀ i ∈ d.server.filter (!drop.contains ·), i ∈ d.server := fun i h' => (List.mem_filter.mp h').1
    have hme := tooLongWrite_mainEq w.spacesOf (w.store peer) (d.server.filter (!drop.contains ·)) d.forum w.topics
    refine ⟨POther.raisedOf (fun i h' => hi'.pos _ hc' i h') hFr1 (parts_of_more_holes hXT hXmk hXh
        (parts_of_cover (cover_tooLong (spacesShape w)
        (hcs.p.mono hS) (hi'.sorted _ hc') (fun i h' => hi'.pos _ hc' i h') (fun i h' => (ha'.chat _ hc').top i h')))),
      MarkOk.step hcs.marks (by simp [X]) (fun i _ h'' => by
        rw [raised_stored]; show i ∈ X.stored; rw [hme.stored]; simp [tooLongBase, h''])
        (fun i h' => Or.inl (hS i h')), fun hn sp _ i hiS => ?_⟩
    -- the answer's top becomes the anchor: without one after it, the server has nothing
    have h1 := raised_synced_none hn
    have h2 : X.synced = (tooLongStore (w.store peer) (d.server.filter (!drop.contains ·))).synced := hme.synced
    rw [h1, tooLongStore_synced] at h2
    cases ht : listMax (d.server.filter (!drop.contains ·)) with
    | none => rw [listMax_none ht] at hiS; cases hiS
    | some t => simp only [tooLongBase] at h2; rw [ht] at h2; cases h2
  · -- a confirming chat's account reset
    cases hn
    let X := accountResetStoreAll w.spacesOf (w.store peer) (c.server.filter (!drop.contains ·))
    have hst : ∀ q, (({ w.writeStore peer X with
        chats := w.chats.map (fun d => if d.peer == peer then
          { d with server := d.server.filter (!drop.contains ·) } else d),
        gaps := w.gaps + 1 } : HistoryWorld)).store q = if q = peer then X.raised else w.store q :=
      fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) }) (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) }) (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hcs := h d hd
    rw [hdp] at hcs
    have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
    have hS : ∀ i ∈ d.server.filter (!drop.contains ·), i ∈ d.server := fun i h' => (List.mem_filter.mp h').1
    have hcov := cover_accountReset (spacesShape w) hcs.p hS (fun i h' => hi'.pos _ hc' i h')
      (fun i h' => (ha'.chat _ hc').top i h')
    have hkeep : ∀ i ∈ d.server.filter (!drop.contains ·), i ∈ (w.store peer).stored → i ∈ X.stored := by
      intro i hiS h''
      cases ht : listMax (d.server.filter (!drop.contains ·)) with
      | none => rw [(accountReset_none w.spacesOf (w.store peer) ht).1]; exact h''
      | some t => exact ((accountReset_some w.spacesOf (w.store peer) ht).1 i).mpr ⟨Or.inl h'', listMax_ge ht i hiS⟩
    refine ⟨POther.raisedOf (fun i h' => hi'.pos _ hc' i h') hFr1 (parts_of_cover hcov),
      MarkOk.step hcs.marks (by simp [X]) (fun i hiS h'' => by rw [raised_stored]; exact hkeep i hiS h'')
        (fun i h' => Or.inl (hS i h')),
      fun _ sp hsp i hiS hspi hs _ => by
        rw [holeIn_raised]; exact hcov sp hsp i hiS hspi (by rw [raised_stored] at hs; exact hs)⟩


theorem deliverAll_nil (s : HStore) (m : Nat → List Space) : s.deliverAll m [] = s := by
  simp [HStore.deliverAll, listMin]

/-- R1 at the store before the derived raise, from R1 after it (the raise keeps the stored ids and the holes). -/
theorem r1_unraised {S : List Nat} {X : HStore} (h : ∀ i ∈ S, i ≤ X.raised.anchor → i ∈ X.raised.stored ∨ X.raised.hole i) :
    ∀ i ∈ S, i ≤ X.anchor → i ∈ X.stored ∨ X.hole i := fun i hi hle => by
  rcases h i hi (Nat.le_trans hle (anchor_le_raised X)) with h1 | h1
  · rw [raised_stored] at h1; exact Or.inl h1
  · rw [hole_raised] at h1; exact Or.inr h1

theorem SpacesOk.newMessage {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (ha' : AnchorOk w')
    (hi' : HInv w') (h : SpacesOk w) {peer : Nat} (hn : w.next (.newMessage peer) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  split at hn
  · split at hn
    · rename_i hbe
      cases hn
      refine SpacesOk.write h rfl (fun q => store_setStore _ _ _ _)
        (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl)
          hc').1 hp) (fun c' hc' hp => ?_)
      obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] })
        (fun d => rfl) hc').2 hp
      have hdc := chat_eq hi.nodup hc hd hdp
      subst hdc
      have hcs := h d hd
      rw [hdp] at hcs
      have hFr1 := post_r1 ha' hc' hp (store_setStore_same _ _ _)
      have hbe' : (w.store peer).behind = [] := by simpa using hbe
      have hme := deliverAll_mainEq (w.store peer) w.spacesOf [w.nextId]
      have hXst : ∀ j, j ∈ ((w.store peer).deliverAll w.spacesOf [w.nextId]).stored ↔
          j ∈ (w.store peer).stored ∨ j = w.nextId := fun j => by
        rw [hme.stored, deliverInOrder_stored]; simp
      have hP' : POther w.spacesOf (d.server ++ [w.nextId]) (w.store peer) :=
        POther.owe hcs.p (fun sp => provenIn_lt hi ha peer (ha.marks peer) _ sp) (w.store peer).behind
      have hbelow : ∀ i ∈ d.server ++ [w.nextId], i ∉ ((w.store peer).deliverAll w.spacesOf [w.nextId]).stored →
          (∃ a, (w.store peer).synced = some a ∧ i ≤ a) ∨ ((w.store peer).synced = none ∧ i < w.nextId) :=
        fun i hi1 hs => by
        rcases List.mem_append.mp hi1 with hi1 | hi1
        · cases hsy : (w.store peer).synced with
          | none => exact Or.inr ⟨rfl, hi.fresh d hd i hi1⟩
          | some a =>
            refine Or.inl ⟨a, rfl, Nat.le_of_not_lt fun hlt => ?_⟩
            have hab := (ha.chat d hd).above a (by rw [hdp]; exact hsy) i hi1 hlt
            rw [hdp, hbe'] at hab
            rcases hab with hab | hab
            · exact hs ((hXst i).mpr (Or.inl hab))
            · cases hab
        · exact absurd ((hXst i).mpr (Or.inr (List.mem_singleton.mp hi1))) hs
      refine ⟨POther.raisedOf (fun i h' => hi'.pos _ hc' i h') hFr1 (parts_of_cover (cover_deliverAll (spacesShape w)
          hP' (fun i h' => hi'.pos _ hc' i h') (fun i h' => (ha'.chat _ hc').top i h') rfl rfl rfl rfl
          (listMin_single _) (listMax_single _) hbelow (r1_unraised hFr1))),
        MarkOk.step hcs.marks (by simp) (fun i _ h'' => by rw [raised_stored]; exact (hXst i).mpr (Or.inl h''))
          (fun i h' => ?_), fun hn => ?_⟩
      · rcases List.mem_append.mp h' with h' | h'
        · exact Or.inl h'
        · rw [List.mem_singleton.mp h']; exact Or.inr fun th => markOf_lt hi.nextPos (ha.marks peer) th
      · have h1 := raised_synced_none hn
        rw [hme.synced, deliverInOrder_synced (listMin_single _) (listMax_single _)] at h1
        cases h1
    · rename_i hbe
      cases hn
      refine SpacesOk.write h rfl (fun q => store_setStore _ _ _ _)
        (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl)
          hc').1 hp) (fun c' hc' hp => ?_)
      obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] })
        (fun d => rfl) hc').2 hp
      have hdc := chat_eq hi.nodup hc hd hdp
      subst hdc
      have hcs := h d hd
      rw [hdp] at hcs
      refine ⟨POther.owe hcs.p (fun sp => provenIn_lt hi ha peer (ha.marks peer) _ sp) _,
        MarkOk.step hcs.marks rfl (fun i _ h' => h') (fun i hi' => ?_), fun hn => ?_⟩
      · rcases List.mem_append.mp hi' with h' | h'
        · exact Or.inl h'
        · rw [List.mem_singleton.mp h']; exact Or.inr fun th => markOf_lt hi.nextPos (ha.marks peer) th
      · intro sp hsp i hiS hspi hs hb
        rcases List.mem_append.mp hiS with h' | h'
        · exact hcs.conf hn sp hsp i h' hspi hs (fun hb' => hb (List.mem_append_left _ hb'))
        · rw [List.mem_singleton.mp h'] at hb
          exact absurd (List.mem_append_right _ (List.mem_singleton_self _)) hb
  · cases hn

/-- The channel's difference delivers the lowest `more + 1` ids it owes as one batch (a page): P in every space, as
in-order delivery leaves it, with the ids still owed above the batch. -/
theorem SpacesOk.deliverOwed {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (ha' : AnchorOk w')
    (hi' : HInv w') (h : SpacesOk w) {peer more : Nat} (hn : w.next (.deliverOwed peer more) = some w') :
    SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · cases hn
  · rename_i b rest hbr
    cases hn
    generalize hPd : (b :: rest).take (more + 1) = P at ha' hi' ⊢
    generalize hRd : (b :: rest).drop (more + 1) = R at ha' hi' ⊢
    have hPR : (w.store peer).behind = P ++ R := by rw [hbr, ← hPd, ← hRd, List.take_append_drop]
    refine SpacesOk.write h rfl (fun q => store_setStore _ _ _ _) (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    have hcs := h c' hc'
    rw [hp] at hcs
    have hFr1 := post_r1 ha' hc' hp (store_setStore_same _ _ _)
    have hok := ha.chat c' hc'
    rw [hp] at hok
    have hmk0 := hcs.marks
    have hsorted := ha.sorted peer
    rw [hPR] at hsorted
    have hrest : ∀ x ∈ P, ∀ r ∈ R, x < r := fun x hx r hr => (List.pairwise_append.mp hsorted).2.2 x hx r hr
    have hsb : ∀ i, i ∈ (w.store peer).behind ↔ i ∈ P ∨ i ∈ R := fun i => by rw [hPR]; simp
    let t : HStore := { w.store peer with behind := R }
    by_cases hxs : P.filter c'.server.contains = []
    · have hX : t.deliverAll w.spacesOf (P.filter c'.server.contains) = t := by
        rw [hxs]; exact deliverAll_nil _ _
      rw [hX] at hFr1 ⊢
      have hbn : ∀ x ∈ P, x ∉ c'.server := fun x hx hb' => by
        have : x ∈ P.filter c'.server.contains := List.mem_filter.mpr ⟨hx, by simpa using hb'⟩
        rw [hxs] at this; cases this
      exact ⟨POther.keep hcs.p (fun i h' => hi'.pos _ hc' i h') (fun i h' => h') (fun i _ h' => h') (fun j h' => h')
          rfl rfl rfl hFr1, MarkOk.step hmk0 (by rw [raised_marks]) (fun i _ h' => by rw [raised_stored]; exact h')
          (fun i h' => Or.inl h'), fun hn sp hsp i hiS hspi hs hR => by
            rw [holeIn_raised]
            rw [raised_stored] at hs
            have hb0 : i ∉ (w.store peer).behind := fun hb' => by
              rcases (hsb i).mp hb' with he | hr'
              · exact hbn i he hiS
              · exact hR (by rw [raised_behind]; exact hr')
            exact hcs.conf (by have := raised_synced_none hn; exact this) sp hsp i hiS hspi hs hb0⟩
    · let xs := P.filter c'.server.contains
      have hxsm : ∀ i, i ∈ xs ↔ i ∈ P ∧ i ∈ c'.server := fun i => by simp [xs]
      obtain ⟨lo, hlo⟩ : ∃ lo, listMin xs = some lo := by
        cases hxl : xs with
        | nil => exact absurd hxl hxs
        | cons y ys => exact ⟨_, rfl⟩
      obtain ⟨hi'', hhi⟩ := listMax_some_of_min hlo
      have hloP : lo ∈ P := ((hxsm lo).mp (listMin_mem hlo)).1
      have hhiP : hi'' ∈ P := ((hxsm hi'').mp (listMax_mem hhi)).1
      have hme := deliverAll_mainEq t w.spacesOf xs
      have hXst : ∀ j, j ∈ (t.deliverAll w.spacesOf xs).stored ↔ j ∈ (w.store peer).stored ∨ j ∈ xs := fun j => by
        rw [hme.stored, deliverInOrder_stored]
      have hbelow : ∀ i ∈ c'.server, i ∉ R → i ∉ (t.deliverAll w.spacesOf xs).stored →
          (∃ a, (w.store peer).synced = some a ∧ i ≤ a) ∨ ((w.store peer).synced = none ∧ i < lo) :=
          fun i hi1 hR hs => by
        have howed : ∀ j ∈ c'.server, j ∈ (w.store peer).behind → j ∉ R →
            j ∉ (t.deliverAll w.spacesOf xs).stored → False := fun j hj hb' hjR hs' => by
          rcases (hsb j).mp hb' with he | hr'
          · exact hs' ((hXst j).mpr (Or.inr ((hxsm j).mpr ⟨he, hj⟩)))
          · exact hjR hr'
        cases hsy : (w.store peer).synced with
        | none =>
          refine Or.inr ⟨rfl, Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun hlt => ?_) fun he =>
            hs ((hXst i).mpr (Or.inr (he ▸ listMin_mem hlo)))⟩
          rcases hok.aboveOwed lo ((hsb lo).mpr (Or.inl hloP)) i hi1 hlt with h' | h'
          · exact hs ((hXst i).mpr (Or.inl h'))
          · exact howed i hi1 h' hR hs
        | some a =>
          refine Or.inl ⟨a, rfl, Nat.le_of_not_lt fun hlt => ?_⟩
          rcases hok.above a hsy i hi1 hlt with h' | h'
          · exact hs ((hXst i).mpr (Or.inl h'))
          · exact howed i hi1 h' hR hs
      have hcov := cover_deliverAllOwing (R := R) (s₀ := t) (spacesShape w)
          hcs.p (fun i h' => hi'.pos _ hc' i h') (fun i h' => (ha'.chat _ hc').top i h') rfl rfl rfl rfl hlo hhi
          hbelow (r1_unraised hFr1)
      have hXa : (t.deliverAll w.spacesOf xs).anchor = max (w.store peer).anchor hi'' := by
        rw [hme.anchor]; simp only [HStore.anchor, deliverInOrder_synced hlo hhi, Option.getD_some]; rfl
      have hXmk : (t.deliverAll w.spacesOf xs).marks = (w.store peer).marks := by simp [t]
      refine ⟨POther.raisedOf (fun i h' => hi'.pos _ hc' i h') hFr1 (fun sp hsp i hiS hspi hs hh => ?_),
        MarkOk.step hmk0 (by simp [t]) (fun i _ h'' => by rw [raised_stored]; exact (hXst i).mpr (Or.inl h''))
          (fun i h' => Or.inl h'), fun hn => by
            have h1 := raised_synced_none hn
            rw [hme.synced, deliverInOrder_synced hlo hhi] at h1
            cases h1⟩
      by_cases hR : i ∉ R
      · exact absurd (hcov sp hsp i hiS hspi hR hs) hh
      replace hR : i ∈ R := Classical.not_not.mp hR
      -- an id still owed: above the batch; its hole in `sp` stayed, or went with nothing stored above the batch
      have hbi : hi'' < i := hrest hi'' hhiP i hR
      have hs0 : i ∉ (w.store peer).stored := fun h' => hs ((hXst i).mpr (Or.inl h'))
      have hmkIn : (t.deliverAll w.spacesOf xs).markIn sp = (w.store peer).markIn sp :=
        markIn_of_marks (s := w.store peer) (t := t.deliverAll w.spacesOf xs) hXmk sp
      by_cases hh0 : (w.store peer).holeIn sp i
      · have hE : ((t.deliverInOrder xs).deliverOthers w.spacesOf xs t.synced lo hi'').holeIn sp i :=
          holeIn_deliverOthers_gt hbi ((holeIn_of_spaceHoles hsp (deliverInOrder_spaceHoles t xs) i).mpr hh0)
        have hXd : t.deliverAll w.spacesOf xs =
            ((t.deliverInOrder xs).deliverOthers w.spacesOf xs t.synced lo hi'').clearTagsAboveIf
              (t.clearsAbove hi'') hi'' := by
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
            have hall' : ∀ j ∈ (t.deliverAll w.spacesOf xs).stored, j ≤ hi'' := fun j hj => by
              rw [hXd] at hj
              have := List.all_eq_true.mp hall j (by
                unfold HStore.clearTagsAboveIf at hj; rw [if_pos hcl] at hj
                unfold HStore.clearTagsAbove at hj; rw [if_pos hall] at hj
                rwa [(removeTags_mainEq _ _ _).stored] at hj)
              simpa using this
            have hanc : (w.store peer).anchor ≤ hi'' := by
              unfold HStore.clearsAbove at hcl
              cases hsy : (w.store peer).synced with
              | none => simp [HStore.anchor, hsy]
              | some a =>
                have : t.synced = some a := hsy
                rw [this] at hcl; simp at hcl
                simp [HStore.anchor, hsy]; omega
            refine ⟨fun j hj _ => by have := hall' j hj; omega, by rw [hXa]; omega, ?_⟩
            rw [markIn_tag _ htag]; exact hi'.pos _ hc' i hiS
          · exact absurd hE hh
        · exact absurd hE hh
      · have hp := (provenIn_lt_iff (hi.pos c' hc' i (by simpa using hiS))).mp (hcs.p sp hsp i hiS hspi hs0 hh0)
        refine ⟨fun j hj hjs => ?_, ?_, by rw [hmkIn]; exact hp.2.2⟩
        · rcases (hXst j).mp hj with hj | hj
          · exact hp.1 j hj hjs
          · have := listMax_ge hhi j hj; omega
        · rw [hXa]; have := hp.2.1; omega


/-! ### A commit's stored ids, its holes outside the closed range, its marks -/

theorem fillToTop_cases (w : HistoryWorld) (r : PageRec) (page : List Nat) (X : HStore) :
    w.fillToTop r page X = X ∨ ∃ n, listMax page = some n ∧
      w.fillToTop r page X = (X.copyMainHoles (X.anchor + 1) n).raiseTo page := by
  unfold HistoryWorld.fillToTop
  split
  · cases hn : listMax page with
    | none => left; rfl
    | some n => right; exact ⟨n, rfl, rfl⟩
  · left; rfl

theorem commitMain_post {m : Nat → List Space} {s X4 X5 : HStore} {page gone answer : List Nat}
    {closed : Nat × Nat} {n₀ : Nat}
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      s2.anchor = (s.storePage page closed).anchor ∧ (∀ i, s2.hole i ↔ (s.storePage page closed).hole i) ∧
      (∀ sp, sp ≠ Space.main → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧
          i ≤ closed.1 - 1)) ∧
      X4 = (uncovered (clipTo s2.holes (keptBelowNewer s2 answer closed n₀)) closed.1 closed.2).foldl
          (fun t p => t.removeTags p.1 p.2) (s2.closeFill answer closed n₀))
    (hX5 : X5 = X4 ∨ ∃ n, listMax page = some n ∧ X5 = (X4.copyMainHoles (X4.anchor + 1) n).raiseTo page) :
    (∀ j, j ∈ X5.raised.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ X5.raised.marks = s.marks ∧
    (∀ sp, sp ≠ Space.main → ∀ i, ¬ (closed.1 ≤ i ∧ i ≤ closed.2) → s.holeIn sp i → X5.raised.holeIn sp i) := by
  obtain ⟨s2, hs2st, hs2mk, _, _, hs2in, hX4⟩ := hsh
  have hme4 : MainEq X4 (s2.closeFill answer closed n₀) := by rw [hX4]; exact foldl_removeTags_mainEq _ _
  have hX4st : ∀ j, j ∈ X4.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone := fun j => by
    rw [hme4.stored]; unfold HStore.closeFill; rw [raised_stored]; exact hs2st j
  have hX4mk : X4.marks = s.marks := by
    rw [hX4, ← hs2mk]
    exact (foldl_field (·.marks) _ (fun t (p : Nat × Nat) => removeTags_marks t p.1 p.2) _ _).trans
      (closeFill_marks _ _ _ _)
  have hX5st : X5.stored = X4.stored := by
    rcases hX5 with rfl | ⟨n, _, rfl⟩
    · rfl
    · obtain ⟨a, ha⟩ := raiseTo_eq (X4.copyMainHoles (X4.anchor + 1) n) page
      rw [ha]; exact (copyMainHoles_mainEq _ _ _).stored
  have hX5mk : X5.marks = s.marks := by
    rcases hX5 with rfl | ⟨n, _, rfl⟩
    · exact hX4mk
    · rw [raiseTo_marks, copyMainHoles_marks]; exact hX4mk
  have hX5in : ∀ sp i, X4.holeIn sp i → X5.holeIn sp i := fun sp i h' => by
    rcases hX5 with rfl | ⟨n, _, rfl⟩
    · exact h'
    · rw [holeIn_raiseTo]; exact holeIn_copyMainHoles_of _ _ _ h'
  refine ⟨fun j => by rw [raised_stored, hX5st]; exact hX4st j, by rw [raised_marks]; exact hX5mk,
    fun sp hsp i hcl h' => ?_⟩
  rw [holeIn_raised]
  apply hX5in
  rw [hX4, holeIn_foldl_removeTags, holeIn_closeFill _ _ _ _ hsp, hs2in sp hsp]
  refine ⟨Or.inl h', fun ⟨_, hex⟩ => ?_⟩
  obtain ⟨h1, h2, _⟩ := (mem_closeParts s2 answer closed n₀ i).mp hex
  exact hcl ⟨h1, h2⟩

theorem commitOther_post {m : Nat → List Space} {s X : HStore} {spf : Space} {ch : Bool}
    {page gone answer : List Nat} {closed : Nat × Nat} {n₀ : Nat}
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      (∀ i, s.anchor < i → i ≤ s2.anchor → ¬ s2.hole i) ∧ s.anchor ≤ s2.anchor ∧
      (∀ sp, sp ≠ Space.main → sp ≠ spf → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨ (s.reaches sp = true ∧
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != spf) ∧ s.anchor + 1 ≤ i ∧
          i ≤ j - 1)) ∧
      (∀ i, s2.holeIn spf i ↔ s.holeIn spf i ∨
        ∃ h, listMax page = some h ∧ s.fillFloor m spf + 1 ≤ i ∧ i ≤ provenFrom page closed h - 1) ∧
      X = ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed
        (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf
          (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)).markAfter
            s2 m spf ch answer closed n₀) :
    (∀ j, j ∈ X.raised.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧
    (∀ sp, sp ≠ Space.main → ∀ i, ¬ (closed.1 ≤ i ∧ i ≤ closed.2) → s.holeIn sp i → X.raised.holeIn sp i) ∧
    (∀ th, X.raised.markOf th = s.markOf th ∨ ∃ t, listMax answer = some t ∧ X.raised.markOf th = t) ∧
    (∀ sp, sp ≠ Space.main → sp ≠ spf → (¬ ∃ th, spf = ((some th, 0) : Space) ∧ sp ∈ HStore.threadTagSpaces th) →
      ∀ i, s.holeIn sp i → X.raised.holeIn sp i) := by
  obtain ⟨s2, hs2st, hs2mk, _, _, hs2o, hs2f, hX⟩ := hsh
  obtain ⟨mk, hmkX⟩ := markAfter_shape ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)) s2 m spf ch answer closed n₀
  have hXe : X = { ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)) with marks := mk } := by rw [hX, hmkX]
  have hme := closeThreadTags_mainEq (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))) spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)
  refine ⟨fun j => by
      rw [raised_stored, hXe]; show j ∈ (HStore.closeThreadTags _ _ _).stored ↔ _
      rw [hme.stored]; simp only [withHolesIn_stored]; exact hs2st j,
    fun sp hsp i hcl h' => ?_, fun th => ?_, fun sp hsp hsf htag i h' => ?_⟩
  · rw [holeIn_raised, hXe]
    show (HStore.closeThreadTags _ _ _).holeIn sp i
    rw [holeIn_closeThreadTags]
    refine ⟨?_, fun ⟨_, _, q, hq, hq1, hq2⟩ => hcl ((inHole_uncovered _ _ _ i).mp ⟨q, hq, hq1, hq2⟩).1⟩
    by_cases hsf : sp = spf
    · subst hsf
      rw [holeIn_withHolesIn_same, inHole_closeSkipping _ _ _
        (fun lo hi hk => let w := keptBelowNewerIn_window hk; ⟨w.1, w.2.1, w.2.2.1⟩) i]
      exact ⟨(hs2f i).mpr (Or.inl h'), Or.inl hcl⟩
    · rw [holeIn_withHolesIn_other _ _ hsf]
      exact (hs2o sp hsp hsf i).mpr (Or.inl h')
  · have hm3 : ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)).markOf th = s.markOf th := by
      unfold HStore.markOf; rw [closeThreadTags_marks, withHolesIn_marks, hs2mk]
    rw [markOf_raised, hX]
    rcases markAfter_markOf ((s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))).closeThreadTags spf (uncovered (clipTo (s2.holesIn spf) (keptBelowNewerIn s2 m spf answer closed n₀)) closed.1 closed.2)) s2 m spf ch answer closed n₀ th with h' | ⟨_, t, ht, h1, _⟩
    · exact Or.inl (h'.trans hm3)
    · exact Or.inr ⟨t, ht, h1⟩
  · rw [holeIn_raised, hXe]
    show (HStore.closeThreadTags _ _ _).holeIn sp i
    rw [holeIn_closeThreadTags]
    refine ⟨?_, fun ⟨⟨th, he, _, hm⟩, _⟩ => htag ⟨th, he, hm⟩⟩
    rw [holeIn_withHolesIn_other _ _ hsf]
    exact (hs2o sp hsp hsf i).mpr (Or.inl h')

/-- A commit's marks: each the one before, or its answer's newest id; ids the server has stay stored. -/
theorem MarkOk.commit {S : List Nat} {s F : HStore} {page gone answer : List Nat} (h : MarkOk S s)
    (hst : ∀ j, j ∈ F.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) (hgone : ∀ i ∈ S, i ∉ gone)
    (hans : ∀ t ∈ answer, t ∈ S → t ∈ page)
    (hmk : ∀ th, F.markOf th = s.markOf th ∨ ∃ t, listMax answer = some t ∧ F.markOf th = t) : MarkOk S F := by
  intro th
  rcases hmk th with h' | ⟨t, ht, h'⟩
  · rw [h']
    rcases h th with h0 | h0 | h0
    · exact Or.inl h0
    · by_cases hS : s.markOf th ∈ S
      · exact Or.inr (Or.inl ((hst _).mpr ⟨Or.inl h0, hgone _ hS⟩))
      · exact Or.inr (Or.inr hS)
    · exact Or.inr (Or.inr h0)
  · rw [h']
    by_cases hS : t ∈ S
    · exact Or.inr (Or.inl ((hst _).mpr ⟨Or.inr (hans t (listMax_mem ht) hS), hgone _ hS⟩))
    · exact Or.inr (Or.inr hS)

theorem commitStore_synced_none {s : HStore} {page gone answer : List Nat} {closed : Nat × Nat} {n₀ : Nat}
    (h : (commitStore s page gone answer closed n₀).synced = none) : s.synced = none := by
  unfold commitStore HStore.closeFill at h
  dsimp only at h
  have h1 := raised_synced_none h
  simp only at h1
  unfold HStore.storePage at h1
  have h2 := raised_synced_none h1
  exact h2

theorem staleStore_synced_none {s : HStore} {page ids answer : List Nat} {closed : Nat × Nat} {n₀ : Nat}
    (h : (staleStore s page ids answer closed n₀).synced = none) : s.synced = none := by
  unfold staleStore HStore.closeFill at h
  dsimp only at h
  have h1 := raised_synced_none h
  simp only at h1
  unfold HStore.storePage at h1
  have h2 := raised_synced_none h1
  exact h2


/-! ### A commit, in every space -/

theorem closeOk_facts {w : HistoryWorld} {r : PageRec} {closed : Nat × Nat} (h : w.closeOk r closed = true) :
    safeShape r.entry = true ∧ r.b = bounds r.entry.direction r.entry.count ∧ r.justified.1 ≤ closed.1 ∧
      closed.2 ≤ r.justified.2 ∧ closed.1 ≤ closed.2 ∧
      (w.reconciles r.entry.key.peer = false → ∀ i ∈ r.ids, closed.1 ≤ i) := by
  simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  obtain ⟨⟨⟨⟨⟨⟨⟨hsafe, hb⟩, hJ1⟩, hJ2⟩, _⟩, hcl⟩, hfp⟩, _⟩ := h
  refine ⟨hsafe, hb, hJ1, hJ2, hcl, fun hr i hi' => ?_⟩
  simp only [HistoryWorld.fromPage, hr, Bool.false_or, List.all_eq_true, decide_eq_true_eq] at hfp
  exact hfp i hi'

theorem staleCloseOk_facts {w : HistoryWorld} {r : PageRec} {closed : Nat × Nat}
    (h : w.staleCloseOk r closed = true) :
    w.reconciles r.entry.key.peer = false ∧ safeShape r.entry = true ∧ r.b = bounds r.entry.direction r.entry.count ∧
      r.justified.1 ≤ closed.1 ∧ closed.2 ≤ r.justified.2 ∧ closed.2 < r.next ∧ (∀ i ∈ r.ids, closed.1 ≤ i) := by
  simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq, beq_iff_eq] at h
  obtain ⟨⟨⟨⟨⟨⟨⟨hr, hsafe⟩, hb⟩, hJ1⟩, hJ2⟩, _⟩, hnx⟩, hfp⟩ := h
  refine ⟨hr, hsafe, hb, hJ1, hJ2, hnx, fun i hi' => ?_⟩
  simp only [HistoryWorld.fromPage, hr, Bool.false_or, List.all_eq_true, decide_eq_true_eq] at hfp
  exact hfp i hi'

@[simp] theorem commitStoreIn_behind (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    (commitStoreIn m sp ch s page gone answer closed n₀).behind = s.behind := by
  by_cases hsp : sp = Space.main
  · rw [(commitStoreIn_main' m hsp ch s page gone answer closed n₀).behind]
    simp [commitStore]
  · rw [(commitStoreIn_other m hsp ch s page gone answer closed n₀).behind]
    simp [HStore.dropGone, (storePageIn_other s m hsp page closed).2.2.1]

@[simp] theorem staleStoreIn_behind (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore)
    (page ids answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    (staleStoreIn m sp ch s page ids answer closed n₀).behind = s.behind := by
  by_cases hsp : sp = Space.main
  · rw [(staleStoreIn_main' m hsp ch s page ids answer closed n₀).behind]
    simp [staleStore]
  · rw [(staleStoreIn_other m hsp ch s page ids answer closed n₀).behind]
    simp [HStore.addUnverified, (storePageIn_other s m hsp page closed).2.2.1]

theorem SpacesOk.writeFresh {w W' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (h : SpacesOk w)
    (hi' : HInv W') (ha' : AnchorOk W') {r : PageRec} (hrm : r ∈ w.answered) (hg' : r.gaps = w.gaps)
    {closed : Nat × Nat} (hok : w.closeOk r closed = true) (hc : W'.chats = w.chats) (hsp : W'.spaces = w.spaces)
    (hst : ∀ q, W'.store q = if q = r.entry.key.peer then
      (w.fillToTop r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
          (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed
          r.newest)).raised else w.store q) : SpacesOk W' := by
  refine SpacesOk.write h hsp hst (fun c' hc' _ => hc ▸ hc') (fun c' hc' hp => ?_)
  have hc0 : c' ∈ w.chats := hc ▸ hc'
  obtain ⟨hsafe, hbnd, hJ1, hJ2, hc12, hfrom⟩ := closeOk_facts hok
  have hcs := h c' hc0
  rw [hp] at hcs
  have hok' := ha.chat c' hc0
  rw [hp] at hok'
  have okR := hi.records r hrm hg' (by rw [← hp, chat?_of_mem hi.nodup hc0]; rfl)
  have stR := hi.stale r hrm
  have hsrv : w.serverIds r.entry.key.peer = c'.server := by rw [← hp]; exact serverIds_of_mem hi.nodup hc0
  have hrec : w.reconciles r.entry.key.peer = c'.reconciles := by
    simp [HistoryWorld.reconciles, ← hp, chat?_of_mem hi.nodup hc0]
  have hdel : ∀ i ∈ c'.server, (r.entry.key.peer, i) ∉ w.deleted := fun i hi1 hd =>
    (hi.deletedOff _ i hd).1 (by rw [hsrv]; exact hi1)
  have hinpage : ∀ i ∈ c'.server, i ∈ r.ids →
      i ∈ r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)) :=
    fun i hi1 hid => List.mem_filter.mpr ⟨hid, by simpa using hdel i hi1⟩
  have hgone : ∀ i ∈ c'.server, i ∉ r.gone.getD [] := fun i hi1 hg => by
    cases hgo : r.gone with
    | none => simp [hgo] at hg
    | some g => rw [hgo] at hg; exact (okR.gone g hgo i hg).1 (by rw [hsrv]; exact hi1)
  have hwin : ∀ i ∈ c'.server, r.entry.sp ∈ w.spacesOf i → i ∉ (w.store r.entry.key.peer).stored → i < r.next →
      r.justified.1 ≤ i → i ≤ r.justified.2 → i ∈ r.ids := fun i hi1 hsp1 hs hlt h1 h2 =>
    (stR.window hsafe hbnd i (by rw [hsrv]; exact hi1) hsp1 hlt (by simp [inRange]; omega)).resolve_right hs
  have hinJ : ∀ j ∈ r.ids, r.justified.1 ≤ j ∧ j ≤ r.justified.2 := fun j hj => by
    have := stR.inJust hsafe hbnd j hj; simpa [inRange] using this
  have hpos : ∀ i ∈ c'.server, 0 < i := fun i h' => hi'.pos _ hc' i h'
  have htop : ∀ i ∈ c'.server, i ≤ topId := fun i h' => (ha'.chat _ hc').top i h'
  have hFr := main_facts hi' ha' hc'
  rw [hp, hst, if_pos rfl] at hFr
  -- a chat without an anchor lacks no id of the fill's space in the closed range
  have hnoClosed : (w.store r.entry.key.peer).synced = none → ∀ i ∈ c'.server,
      r.entry.sp ∈ w.spacesOf i → i ∉ (w.store r.entry.key.peer).stored → i ∉ (w.store r.entry.key.peer).behind →
        i ∉ r.ids → ¬ (closed.1 ≤ i ∧ i ≤ closed.2) := fun hn i hi1 hsp1 hs hb hid ⟨h1, h2⟩ => by
    by_cases hlt : i < r.next
    · exact hid (hwin i hi1 hsp1 hs hlt (by omega) (by omega))
    · rcases ha.after r hrm hg' i (by rw [hsrv]; exact hi1) (by omega) with h' | h'
      · exact hs h'
      · exact hb h'
  by_cases hspm : r.entry.sp = Space.main
  · have hX5 := fillToTop_cases w r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed r.newest)
    rw [hspm] at hX5 hFr hnoClosed ⊢
    have hsh := commitMain_shape w.spacesOf (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed r.newest
    have post := commitMain_post hsh hX5
    refine ⟨POther.commitMain (spacesShape w) hcs.p hpos htop hsh hX5 hgone (fun i hi1 hs j hj h1 h2 => ?_) hFr.1
        hFr.2,
      MarkOk.commit hcs.marks post.1 hgone (fun t ht htS => hinpage t htS ht)
        (fun th => Or.inl (by unfold HStore.markOf; rw [post.2.1])),
      fun hn sp hsp' i hi1 hspi hs hb => ?_⟩
    · have hjr := (List.mem_filter.mp hj).1
      exact hinpage i hi1 (hwin i hi1 (by rw [hspm]; exact spacesOf_main w i) hs
        (by have := stR.ids j hjr; omega) (by omega) (by have := (hinJ j hjr).2; omega))
    · have hs0 : i ∉ (w.store r.entry.key.peer).stored := fun h' => hs ((post.1 i).mpr ⟨Or.inl h', hgone i hi1⟩)
      have hid : i ∉ r.ids := fun h' => hs ((post.1 i).mpr ⟨Or.inr (hinpage i hi1 h'), hgone i hi1⟩)
      have hn0 : (w.store r.entry.key.peer).synced = none := by
        have h1 := raised_synced_none hn
        rcases hX5 with hx | ⟨n, hn', hx⟩
        · rw [hx, (commitStoreIn_main _ _ _ _ _ _ _ _).synced] at h1
          exact commitStore_synced_none h1
        · rw [hx] at h1; unfold HStore.raiseTo at h1; rw [hn'] at h1; cases h1
      have hb0 : i ∉ (w.store r.entry.key.peer).behind := fun h' => hb (by simpa using h')
      exact post.2.2 sp hsp' i (hnoClosed hn0 i hi1 (spacesOf_main w i) hs0 hb0 hid)
        (hcs.conf hn0 sp hsp' i hi1 hspi hs0 hb0)
  · rw [fillToTop_other w hspm] at hFr ⊢
    have hsh := commitOther_shape w.spacesOf hspm (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed r.newest
    have post := commitOther_post hsh
    refine ⟨POther.commitOther (spacesShape w) (threadTagSub w) hcs.p hcs.marks hpos htop hspm hsh hgone
        (fun j hj => (List.mem_filter.mp hj).1) (J := r.justified) hJ1
        (fun j hj => (hinJ j (List.mem_filter.mp hj).1).1) (fun i hi1 hspi hs j hj h1 h2 => ?_)
        (fun i hi1 hspi hs h1 h2 => ?_)
        stR.ids (ha.recNewest r hrm) hok'.anchorTop hFr.1,
      MarkOk.commit hcs.marks post.1 hgone (fun t ht htS => hinpage t htS ht) post.2.2.1,
      fun hn sp hsp' i hi1 hspi hs hb => ?_⟩
    · have hjr := (List.mem_filter.mp hj).1
      exact hinpage i hi1 (hwin i hi1 hspi hs (by have := stR.ids j hjr; omega) (by omega)
        (by have := (hinJ j hjr).2; omega))
    · by_cases hlt : i < r.next
      · exact Or.inl (hinpage i hi1 (hwin i hi1 hspi hs hlt (by omega) (by omega)))
      · rcases ha.after r hrm hg' i (by rw [hsrv]; exact hi1) (by omega) with h' | h'
        · exact absurd h' hs
        · exact Or.inr ⟨by omega, h'⟩
    · have hs0 : i ∉ (w.store r.entry.key.peer).stored := fun h' => hs ((post.1 i).mpr ⟨Or.inl h', hgone i hi1⟩)
      have hn0 : (w.store r.entry.key.peer).synced = none := by
        have h1 := raised_synced_none hn
        rw [(commitStoreIn_other _ hspm _ _ _ _ _ _ _).synced] at h1
        exact storePageIn_other_synced _ _ hspm _ _ h1
      have hb0 : i ∉ (w.store r.entry.key.peer).behind := fun h' => hb (by simpa using h')
      have hold := hcs.conf hn0 sp hsp' i hi1 hspi hs0 hb0
      by_cases hsf : sp = r.entry.sp ∨ ∃ th, r.entry.sp = ((some th, 0) : Space) ∧ sp ∈ HStore.threadTagSpaces th
      · have hspi' : r.entry.sp ∈ w.spacesOf i := by
          rcases hsf with hsf | ⟨th, he, hm⟩
          · exact hsf ▸ hspi
          · rw [he]; exact threadTagSub w i th sp hm hspi
        have hid : i ∉ r.ids := fun h' => hs ((post.1 i).mpr ⟨Or.inr (hinpage i hi1 h'), hgone i hi1⟩)
        exact post.2.1 sp hsp' i (hnoClosed hn0 i hi1 hspi' hs0 hb0 hid) hold
      · exact post.2.2.2 sp hsp' (fun h => hsf (Or.inl h)) (fun h => hsf (Or.inr h)) i hold

theorem SpacesOk.writeStale {w W' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (h : SpacesOk w)
    (hi' : HInv W') (ha' : AnchorOk W') {r : PageRec} (hrm : r ∈ w.answered)
    {closed : Nat × Nat} (hok : w.staleCloseOk r closed = true) (hc : W'.chats = w.chats)
    (hsp : W'.spaces = w.spaces)
    (hst : ∀ q, W'.store q = if q = r.entry.key.peer then
      (w.fillToTop r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (staleStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
          (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
          (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) r.ids closed r.newest)).raised
      else w.store q) : SpacesOk W' := by
  refine SpacesOk.write h hsp hst (fun c' hc' _ => hc ▸ hc') (fun c' hc' hp => ?_)
  have hc0 : c' ∈ w.chats := hc ▸ hc'
  obtain ⟨hrec0, hsafe, hbnd, hJ1, hJ2, hnx, hfrom⟩ := staleCloseOk_facts hok
  have hcs := h c' hc0
  rw [hp] at hcs
  have hok' := ha.chat c' hc0
  rw [hp] at hok'
  have stR := hi.stale r hrm
  have hsrv : w.serverIds r.entry.key.peer = c'.server := by rw [← hp]; exact serverIds_of_mem hi.nodup hc0
  have hrec : w.reconciles r.entry.key.peer = c'.reconciles := by
    simp [HistoryWorld.reconciles, ← hp, chat?_of_mem hi.nodup hc0]
  have hdel : ∀ i ∈ c'.server, (r.entry.key.peer, i) ∉ w.deleted := fun i hi1 hd =>
    (hi.deletedOff _ i hd).1 (by rw [hsrv]; exact hi1)
  have hinpage : ∀ i ∈ c'.server, i ∈ r.ids →
      i ∈ r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)) :=
    fun i hi1 hid => List.mem_filter.mpr ⟨hid, by simpa using hdel i hi1⟩
  have hgone : ∀ i ∈ c'.server, i ∉ ([] : List Nat) := fun i _ h' => by cases h'
  have hwin : ∀ i ∈ c'.server, r.entry.sp ∈ w.spacesOf i → i ∉ (w.store r.entry.key.peer).stored → i < r.next →
      r.justified.1 ≤ i → i ≤ r.justified.2 → i ∈ r.ids := fun i hi1 hsp1 hs hlt h1 h2 =>
    (stR.window hsafe hbnd i (by rw [hsrv]; exact hi1) hsp1 hlt (by simp [inRange]; omega)).resolve_right hs
  have hinJ : ∀ j ∈ r.ids, r.justified.1 ≤ j ∧ j ≤ r.justified.2 := fun j hj => by
    have := stR.inJust hsafe hbnd j hj; simpa [inRange] using this
  have hpos : ∀ i ∈ c'.server, 0 < i := fun i h' => hi'.pos _ hc' i h'
  have htop : ∀ i ∈ c'.server, i ≤ topId := fun i h' => (ha'.chat _ hc').top i h'
  have hFr := main_facts hi' ha' hc'
  rw [hp, hst, if_pos rfl] at hFr
  -- the closed range ends below the answer's next id, so the window puts every server id of it on the page
  have hnoClosed : ∀ i ∈ c'.server, r.entry.sp ∈ w.spacesOf i → i ∉ (w.store r.entry.key.peer).stored →
      i ∉ r.ids → ¬ (closed.1 ≤ i ∧ i ≤ closed.2) := fun i hi1 hsp1 hs hid ⟨h1, h2⟩ =>
    hid (hwin i hi1 hsp1 hs (by omega) (by omega) (by omega))
  by_cases hspm : r.entry.sp = Space.main
  · have hX5 := fillToTop_cases w r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (staleStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) r.ids closed r.newest)
    rw [hspm] at hX5 hFr ⊢
    have hsh := staleMain_shape w.spacesOf (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) r.ids closed r.newest
    have post := commitMain_post hsh hX5
    refine ⟨POther.commitMain (spacesShape w) hcs.p hpos htop hsh hX5 hgone (fun i hi1 hs j hj h1 h2 => ?_) hFr.1
        hFr.2,
      MarkOk.commit hcs.marks post.1 hgone (fun t ht htS => hinpage t htS ht)
        (fun th => Or.inl (by unfold HStore.markOf; rw [post.2.1])), fun hn sp hsp' i hi1 hspi hs hb => ?_⟩
    · have hjr := (List.mem_filter.mp hj).1
      exact hinpage i hi1 (hwin i hi1 (by rw [hspm]; exact spacesOf_main w i) hs
        (by have := stR.ids j hjr; omega) (by omega) (by have := (hinJ j hjr).2; omega))
    · have hs0 : i ∉ (w.store r.entry.key.peer).stored := fun h' => hs ((post.1 i).mpr ⟨Or.inl h', hgone i hi1⟩)
      have hid : i ∉ r.ids := fun h' => hs ((post.1 i).mpr ⟨Or.inr (hinpage i hi1 h'), hgone i hi1⟩)
      have hn0 : (w.store r.entry.key.peer).synced = none := by
        have h1 := raised_synced_none hn
        rcases hX5 with hx | ⟨n, hn', hx⟩
        · rw [hx, (staleStoreIn_main _ _ _ _ _ _ _ _).synced] at h1
          exact staleStore_synced_none h1
        · rw [hx] at h1; unfold HStore.raiseTo at h1; rw [hn'] at h1; cases h1
      have hb0 : i ∉ (w.store r.entry.key.peer).behind := fun h' => hb (by simpa using h')
      exact post.2.2 sp hsp' i (hnoClosed i hi1 (hspm ▸ spacesOf_main w i) hs0 hid)
        (hcs.conf hn0 sp hsp' i hi1 hspi hs0 hb0)
  · rw [fillToTop_other w hspm] at hFr ⊢
    have hsh := staleOther_shape w.spacesOf hspm (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) r.ids closed r.newest
    have post := commitOther_post hsh
    refine ⟨POther.commitOther (spacesShape w) (threadTagSub w) hcs.p hcs.marks hpos htop hspm hsh hgone
        (fun j hj => (List.mem_filter.mp hj).1) (J := r.justified) hJ1
        (fun j hj => (hinJ j (List.mem_filter.mp hj).1).1) (fun i hi1 hspi hs j hj h1 h2 => ?_)
        (fun i hi1 hspi hs h1 h2 => ?_)
        stR.ids (ha.recNewest r hrm) hok'.anchorTop hFr.1,
      MarkOk.commit hcs.marks post.1 hgone (fun t ht htS => hinpage t htS ht) post.2.2.1,
      fun hn sp hsp' i hi1 hspi hs hb => ?_⟩
    · have hjr := (List.mem_filter.mp hj).1
      exact hinpage i hi1 (hwin i hi1 hspi hs (by have := stR.ids j hjr; omega) (by omega)
        (by have := (hinJ j hjr).2; omega))
    · exact Or.inl (hinpage i hi1 (hwin i hi1 hspi hs (by omega) (by omega) (by omega)))
    · have hs0 : i ∉ (w.store r.entry.key.peer).stored := fun h' => hs ((post.1 i).mpr ⟨Or.inl h', hgone i hi1⟩)
      have hn0 : (w.store r.entry.key.peer).synced = none := by
        have h1 := raised_synced_none hn
        rw [(staleStoreIn_other _ hspm _ _ _ _ _ _ _).synced] at h1
        exact storePageIn_other_synced _ _ hspm _ _ h1
      have hb0 : i ∉ (w.store r.entry.key.peer).behind := fun h' => hb (by simpa using h')
      have hold := hcs.conf hn0 sp hsp' i hi1 hspi hs0 hb0
      by_cases hsf : sp = r.entry.sp ∨ ∃ th, r.entry.sp = ((some th, 0) : Space) ∧ sp ∈ HStore.threadTagSpaces th
      · have hspi' : r.entry.sp ∈ w.spacesOf i := by
          rcases hsf with hsf | ⟨th, he, hm⟩
          · exact hsf ▸ hspi
          · rw [he]; exact threadTagSub w i th sp hm hspi
        have hid : i ∉ r.ids := fun h' => hs ((post.1 i).mpr ⟨Or.inr (hinpage i hi1 h'), hgone i hi1⟩)
        exact post.2.1 sp hsp' i (hnoClosed i hi1 hspi' hs0 hid) hold
      · exact post.2.2.2 sp hsp' (fun h => hsf (Or.inl h)) (fun h => hsf (Or.inr h)) i hold

theorem SpacesOk.writeValidate {w W' : HistoryWorld} (hi : HInv w) (h : SpacesOk w)
    (hi' : HInv W') (ha' : AnchorOk W') {r : PageRec} (hrm : r ∈ w.answered) (hg' : r.gaps = w.gaps)
    (hc : W'.chats = w.chats) (hsp : W'.spaces = w.spaces) {page found : List Nat}
    (hst : ∀ q, W'.store q = if q = r.entry.key.peer then
      (validateStoreAll w.spacesOf (w.store r.entry.key.peer) page (r.gone.getD []) found).raised else w.store q) :
    SpacesOk W' := by
  refine SpacesOk.write h hsp hst (fun c' hc' _ => hc ▸ hc') (fun c' hc' hp => ?_)
  have hc0 : c' ∈ w.chats := hc ▸ hc'
  have hcs := h c' hc0
  rw [hp] at hcs
  have okR := hi.records r hrm hg' (by rw [← hp, chat?_of_mem hi.nodup hc0]; rfl)
  have hsrv : w.serverIds r.entry.key.peer = c'.server := by rw [← hp]; exact serverIds_of_mem hi.nodup hc0
  have hgone : ∀ i ∈ c'.server, i ∉ r.gone.getD [] := fun i hi1 hg => by
    cases hgo : r.gone with
    | none => simp [hgo] at hg
    | some g => rw [hgo] at hg; exact (okR.gone g hgo i hg).1 (by rw [hsrv]; exact hi1)
  have hFr1 := post_r1 ha' hc' hp ((hst _).trans (if_pos rfl))
  have hme := validateStoreAll_mainEq w.spacesOf (w.store r.entry.key.peer) page (r.gone.getD []) found
  have hXst : ∀ j, j ∈ (validateStoreAll w.spacesOf (w.store r.entry.key.peer) page (r.gone.getD []) found).raised.stored ↔
      (j ∈ (w.store r.entry.key.peer).stored ∧ j ∉ r.gone.getD []) ∨
        (j ∈ page ∧ j ∉ (w.store r.entry.key.peer).stored) := fun j => by
    rw [raised_stored, hme.stored]; simp [validateStore]
  refine ⟨POther.validate hcs.p (fun i h' => hi'.pos _ hc' i h') (fun i h' => (ha'.chat _ hc').top i h') page _ found
    hgone hFr1,
    MarkOk.step hcs.marks (by simp) (fun i hi1 h'' => (hXst i).mpr (Or.inl ⟨h'', hgone i hi1⟩))
      (fun i h' => Or.inl h'),
    ConfOk.step hcs.conf rfl (fun hn => ?_) (fun i h' => h')
      (fun i hi1 hs h'' => hs ((hXst i).mpr (Or.inl ⟨h'', hgone i hi1⟩))) (fun sp hsp i _ _ h'' => ?_)
      (fun _ i _ h' => fun h'' => h' (by rw [raised_behind, hme.behind]; simpa [validateStore] using h''))⟩
  · have h1 := raised_synced_none hn
    rw [hme.synced] at h1
    exact h1
  · rw [holeIn_raised]
    unfold validateStoreAll
    exact (holeIn_foldl_addFanAllIn _ _ _ _ _ _ _).mpr
      (Or.inl ((holeIn_of_spaceHoles (t := validateStore (w.store r.entry.key.peer) page (r.gone.getD []) found)
        (s := w.store r.entry.key.peer) hsp rfl i).mpr h''))


/-! ### A confirming fill's re-holes (P4a of the C4b.1 plan): more holes in a space claim less -/

theorem addHoleOf_holeIn {s : HStore} (sp : Space) (lo hi : Nat) {x : Space} {i : Nat} (h : s.holeIn x i) :
    (s.addHoleOf sp lo hi).holeIn x i := by
  unfold HStore.addHoleOf
  split
  · exact (holeIn_addAllIn _ _ _ _ _ _).mpr (Or.inl h)
  · split
    · split
      · exact holeIn_addFanAllIn_of _ _ _ h
      · exact (holeIn_addIn _ _ _ _ _ _).mpr (Or.inl h)
    · exact (holeIn_addIn _ _ _ _ _ _).mpr (Or.inl h)

theorem reholeAfter_holeIn {s : HStore} (sp : Space) (ch : Bool) (filled closed : Nat × Nat) (ro : List Nat) {x : Space}
    {i : Nat} (h : s.holeIn x i) : (s.reholeAfter sp ch filled closed ro).holeIn x i := by
  unfold HStore.reholeAfter
  have step : ∀ (l : List Nat) (t : HStore), t.holeIn x i → (l.foldl (fun t j => if closed.1 ≤ j ∧ j ≤ closed.2 ∧ 1 ≤ j ∧ j ≤ topId then
      t.addHoleOf sp j j else t) t).holeIn x i := by
    intro l
    induction l with
    | nil => intro t ht; exact ht
    | cons j rest ih =>
      intro t ht
      simp only [List.foldl_cons]
      refine ih _ ?_
      split
      · exact addHoleOf_holeIn sp j j ht
      · exact ht
  refine step ro _ ?_
  cases ch
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hl : (if filled.1 < closed.1 then s.addHoleOf sp (max 1 filled.1) (min topId (closed.1 - 1)) else s).holeIn x i := by
      split
      · exact addHoleOf_holeIn sp _ _ h
      · exact h
    split
    · exact addHoleOf_holeIn sp _ _ hl
    · exact hl
  · exact h

/-- More holes in a store alike in every other fact keep what a chat keeps outside the main history. -/
theorem ChatSpaces.wider {m : Nat → List Space} {c : HChat} {s t : HStore} (h : ChatSpaces m c t)
    (hst : s.stored = t.stored) (hsy : s.synced = t.synced) (hbe : s.behind = t.behind) (hmk : s.marks = t.marks)
    (hh : ∀ sp i, t.holeIn sp i → s.holeIn sp i) : ChatSpaces m c s := by
  have hpr : ∀ sp, s.provenIn m sp = t.provenIn m sp := fun sp => by
    simp only [HStore.provenIn, HStore.newestIn, HStore.anchor, hst, hsy, markIn_of_marks hmk]
  have hmo : ∀ th, s.markOf th = t.markOf th := fun th => by simp [HStore.markOf, hmk]
  refine ⟨fun sp hsp i hi hm hs hn => ?_, fun th => ?_, fun hn sp hsp i hi hm hs hb => ?_⟩
  · rw [hpr]; exact h.p sp hsp i hi hm (hst ▸ hs) (fun h' => hn (hh sp i h'))
  · rw [hmo, hst]; exact h.marks th
  · exact hh sp i (h.conf (hsy ▸ hn) sp hsp i hi hm (hst ▸ hs) (hbe ▸ hb))

/-- A world alike to one that keeps `SpacesOk` but for a store with more holes keeps it. -/
theorem SpacesOk.widerAt {w W W' : HistoryWorld} {p : Nat} {s s' : HStore} (h : SpacesOk W)
    (hW : W.stores = (w.setStore p s).stores) (hW' : W'.stores = (w.setStore p s').stores) (hc : W'.chats = W.chats)
    (hsp : W'.spaces = W.spaces) (hst : s'.stored = s.stored) (hsy : s'.synced = s.synced) (hbe : s'.behind = s.behind)
    (hmk : s'.marks = s.marks) (hh : ∀ sp i, s.holeIn sp i → s'.holeIn sp i) : SpacesOk W' := by
  intro c hc'
  have e1 : ∀ q, W.store q = if q = p then s else w.store q := fun q => by
    have : W.store q = (w.setStore p s).store q := by simp [HistoryWorld.store, hW]
    rw [this, store_setStore]
  have e2 : ∀ q, W'.store q = if q = p then s' else w.store q := fun q => by
    have : W'.store q = (w.setStore p s').store q := by simp [HistoryWorld.store, hW']
    rw [this, store_setStore]
  have h0 := h c (hc ▸ hc')
  rw [show W'.spacesOf = W.spacesOf from funext (spacesOf_congr hsp), e2]
  rw [e1] at h0
  by_cases hq : c.peer = p
  · simp only [hq, ite_true] at h0 ⊢; exact h0.wider hst hsy hbe hmk hh
  · simp only [hq, ite_false] at h0 ⊢; exact h0

/-- A commit's re-holes keep every hole of every space. -/
theorem commit_rehole_holeIn (w : HistoryWorld) (r : PageRec) (page : List Nat) (C : HStore) (sp : Space)
    (J cl : Nat × Nat) (x : Space) (i : Nat) (h : (w.fillToTop r page C).raised.holeIn x i) :
    (w.fillToTop r page (C.reholeAfter sp (!w.reconciles r.entry.key.peer) J cl [])).raised.holeIn x i := by
  rw [holeIn_raised] at h ⊢
  cases hrc : w.reconciles r.entry.key.peer
  · exact h
  · have e : ∀ X, w.fillToTop r page X = X := fun X => by unfold HistoryWorld.fillToTop; simp [hrc]
    rw [e] at h ⊢
    exact reholeAfter_holeIn _ _ _ _ _ h

theorem SpacesOk.commit {w : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (h : SpacesOk w) {t : Token}
    {plan : Plan Token} (hi' : HInv (w.commit t plan)) (ha' : AnchorOk (w.commit t plan)) :
    SpacesOk (w.commit t plan) := by
  simp only [HistoryWorld.commit] at hi' ha' ⊢
  rcases hr : plan.content.bind w.record? with _ | r
  · simp only [hr] at hi' ha' ⊢
    exact h.congr rfl rfl
  · simp only [hr] at hi' ha' ⊢
    obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
    cases hval : r.entry.shape.validates
    · simp only [hval, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
      cases hg : (r.gaps != w.gaps)
      · simp only [hg, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
        have hg' : r.gaps = w.gaps := by simpa using hg
        cases hok : w.closeOk r plan.closed
        · simp only [hok, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
          exact h.congr rfl rfl
        · simp only [hok, ↓reduceIte] at hi' ha' ⊢
          -- The commit's re-holes (P4a of the C4b.1 plan) only add holes to the commit without them.
          have hP := SpacesOk.writeFresh hi ha h (hi.commitApplied hrm hg' hok true r.justified [] [])
            (AnchorOk.commitPlain hi ha hrm hg' hok []) hrm hg' hok rfl rfl (fun q => store_setStore _ _ _ _)
          have hwd := commit_rehole_wider w r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
            w.spacesOf (w.store r.entry.key.peer) (r.gone.getD []) r.ids plan.closed r.newest
          exact hP.widerAt rfl rfl rfl rfl hwd.stored hwd.synced hwd.behind (by simp)
            (fun x i h' => commit_rehole_holeIn _ _ _ _ _ _ _ x i h')
      · simp only [hg, ↓reduceIte] at hi' ha' ⊢
        cases hok : w.staleCloseOk r plan.closed
        · simp only [hok, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
          exact h.congr rfl rfl
        · simp only [hok, ↓reduceIte] at hi' ha' ⊢
          exact SpacesOk.writeStale hi ha h hi' ha' hrm hok rfl rfl (fun q => store_setStore _ _ _ _)
    · simp only [hval, ↓reduceIte] at hi' ha' ⊢
      cases hg : (r.gaps != w.gaps)
      · simp only [hg, Bool.false_eq_true, ↓reduceIte] at hi' ha' ⊢
        have hg' : r.gaps = w.gaps := by simpa using hg
        exact SpacesOk.writeValidate hi h hi' ha' hrm hg' rfl rfl (fun q => store_setStore _ _ _ _)
      · simp only [hg, ↓reduceIte] at hi' ha' ⊢
        exact h.congr rfl rfl

/-- A dialog top's other spaces: every hole kept below the top; the new top's R2 below it in its spaces; an anchor it
gives, the hole from above the anchor it had (from 1 without one) in every space (a thread's above its mark). -/
theorem dialogTopAll_other (s : HStore) (m : Nat → List Space) (cf ns : Bool) (top : Nat) {sp : Space}
    (hsp : sp ≠ Space.main) :
    (∀ i, i < top → s.holeIn sp i → (s.dialogTopAll m cf ns top).holeIn sp i) ∧
    (top ∉ s.stored → sp ∈ m top → ∀ i, s.anchor + 1 ≤ i → i ≤ top - 1 → i ≤ topId →
      (s.dialogTopAll m cf ns top).holeIn sp i) ∧
    ((s.dialogTopAll m cf ns top).synced = some top → s.synced ≠ some top → ∀ i, s.anchor + 1 ≤ i → i ≤ top - 1 →
      i ≤ topId → 1 ≤ i →
      (sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0) ∧ s.markOf th < i) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th) →
      (s.dialogTopAll m cf ns top).holeIn sp i) := by
  unfold HStore.dialogTopAll
  dsimp only
  generalize hA1 : (if s.stored.contains top = true then s else s.storeOutAllFresh m top) = A1
  have a1h : ∀ i, s.holeIn sp i → A1.holeIn sp i := fun i h => by
    rw [← hA1]; split
    · exact h
    · unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (s := s) hsp (by rfl) i).mpr h)
  have a1r : top ∉ s.stored → sp ∈ m top → ∀ i, s.anchor + 1 ≤ i → i ≤ top - 1 → i ≤ topId → A1.holeIn sp i :=
    fun hn hm i h1 h2 h3 => by
      rw [← hA1, if_neg (by simpa using hn)]
      unfold HStore.storeOutAllFresh
      exact (holeIn_addFanAllIn_b _ _ _ _ _ (by omega) h3).mpr
        (Or.inr ⟨List.mem_filter.mpr ⟨hm, by simpa using hsp⟩, h1, h2⟩)
  have a1y : A1.synced = s.synced := by
    rw [← hA1]; split
    · rfl
    · rw [(storeOutAllFresh_mainEq _ _ _).synced]; rfl
  have a1mk : A1.marks = s.marks := by rw [← hA1]; split <;> simp
  generalize hA2 : (A1.clearAboveIf (s.clearsAbove top) top).clearTagsAboveIf (s.clearsAbove top) top = A2
  have a2h : ∀ i, i < top → A1.holeIn sp i → A2.holeIn sp i := fun i hlt h => by
    rw [← hA2]
    have hsh : (A1.clearAboveIf (s.clearsAbove top) top).spaceHoles = A1.spaceHoles := by
      unfold HStore.clearAboveIf; split
      · unfold HStore.clearAbove; split <;> rfl
      · rfl
    have h1 : (A1.clearAboveIf (s.clearsAbove top) top).holeIn sp i :=
      (holeIn_of_spaceHoles (s := A1) hsp hsh i).mpr h
    unfold HStore.clearTagsAboveIf
    split
    · unfold HStore.clearTagsAbove
      split
      · exact (holeIn_removeTags _ _ _ _ _).mpr ⟨h1, fun ⟨_, h2, _⟩ => by omega⟩
      · exact h1
    · exact h1
  have a2y : A2.synced = s.synced := by
    rw [← hA2, (clearTagsAboveIf_mainEq _ _ _).synced, clearAboveIf_synced, a1y]
  have a2mk : A2.marks = s.marks := by rw [← hA2]; simp [a1mk]
  generalize hA3 : (if cf = true then
      match listMin (A2.stored.filter (top < ·)) with
      | some lo => ({ A2 with holes := A2.holes ++ uncovered A2.holes lo topId } : HStore).addAllIn tagSpaces lo topId
      | none => A2
    else A2) = A3
  have a3h : ∀ i, A2.holeIn sp i → A3.holeIn sp i := fun i h => by
    rw [← hA3]; split
    · split
      · exact (holeIn_addAllIn _ _ _ _ _ _).mpr (Or.inl ((holeIn_of_spaceHoles (s := A2) hsp (by rfl) i).mpr h))
      · exact h
    · exact h
  have a3y : A3.synced = s.synced := by
    rw [← hA3]; split
    · split
      · rw [(addAllIn_mainEq _ tagSpaces_ne _ _).synced]; exact a2y
      · exact a2y
    · exact a2y
  have a3mk : A3.marks = s.marks := by
    rw [← hA3]; split
    · split
      · simp [a2mk]
      · exact a2mk
    · exact a2mk
  have a3a : A3.anchor = s.anchor := by simp only [HStore.anchor, a3y]
  refine ⟨fun i hlt h => ?_, fun hn hm i h1 h2 h2' => ?_, fun hX hne i h1 h2 h3 hpos hspc => ?_⟩
  · have hA := a3h i (a2h i hlt (a1h i h))
    split
    · exact (holeIn_of_spaceHoles hsp (by rfl) i).mpr
        (holeIn_addOthersEvery_of _ _ _ ((holeIn_of_spaceHoles (s := A3) hsp (by rfl) i).mpr hA))
    · exact hA
  · have hA := a3h i (a2h i (by omega) (a1r hn hm i h1 h2 h2'))
    split
    · exact (holeIn_of_spaceHoles hsp (by rfl) i).mpr
        (holeIn_addOthersEvery_of _ _ _ ((holeIn_of_spaceHoles (s := A3) hsp (by rfl) i).mpr hA))
    · exact hA
  · revert hX
    split
    · intro _
      refine (holeIn_of_spaceHoles hsp (by rfl) i).mpr
        (holeIn_addOthersEvery_cover _ ?_ (by rw [a3a]; exact h1) h2 hpos h3)
      rcases hspc with h0 | ⟨th, rfl, hth⟩ | h0
      · exact Or.inl h0
      · refine Or.inr (Or.inl ⟨th, rfl, ?_⟩)
        unfold HStore.markOf at hth ⊢
        rw [show ({ A3 with holes := A3.holes ++ uncovered A3.holes (A3.anchor + 1) (top - 1) } : HStore).marks = s.marks
          from a3mk]
        exact hth
      · exact Or.inr (Or.inr h0)
    · intro hX'; rw [a3y] at hX'; exact absurd hX' hne

/-- A dialog top keeps P in every space, the marks and a confirming chat's holes. -/
theorem SpacesOk.dialogTop {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (hi' : HInv w')
    (h : SpacesOk w) {peer : Nat} {ns : Bool} (hn : w.next (.dialogTop peer ns) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hn
  obtain ⟨c, hc, top, htop, rfl⟩ := hn
  have hst : ∀ q, (w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top)).store q =
      if q = peer then ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top).raised else w.store q :=
    fun q => store_setStore _ _ _ _
  refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
  have hdc := chat_eq hi.nodup hc hc' hp
  subst hdc
  have hcs := h c' hc'
  rw [hp] at hcs
  have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
  have hme := dialogTopAll_mainEq (w.store peer) w.spacesOf c'.reconciles ns top
  obtain ⟨hXs, hXu, hXb, _, _⟩ := dialogTopMain_facts (w.store peer) c'.reconciles ns top
  have hYs : ∀ j, j ∈ ((w.store peer).dialogTopAll w.spacesOf c'.reconciles ns top).stored ↔
      j ∈ (w.store peer).stored ∨ j = top := fun j => by rw [hme.stored]; exact hXs j
  have htm : top ∈ c'.server := listMax_mem htop
  have hge : ∀ i ∈ c'.server, i ≤ top := listMax_ge htop
  have hpos : ∀ i ∈ c'.server, 0 < i := fun i h' => hi'.pos _ hc' i h'
  have htopI : ∀ i ∈ c'.server, i ≤ topId := fun i h' => (ha'.chat _ hc').top i h'
  refine ⟨POther.raisedOf hpos hFr1 ?_, MarkOk.step hcs.marks (by simp)
      (fun i _ h'' => by rw [raised_stored]; exact (hYs i).mpr (Or.inl h'')) (fun i h' => Or.inl h'), ?_⟩
  · intro sp hsp i hiS hspi hs hh
    obtain ⟨o1, o2, o3⟩ := dialogTopAll_other (w.store peer) w.spacesOf c'.reconciles ns top hsp
    have hit : i ≠ top := fun e => hs ((hYs i).mpr (Or.inr e))
    have hlt : i < top := Nat.lt_of_le_of_ne (hge i hiS) hit
    have hs0 : i ∉ (w.store peer).stored := fun h' => hs ((hYs i).mpr (Or.inl h'))
    have hh0 : ¬ (w.store peer).holeIn sp i := fun h' => hh (o1 i hlt h')
    have hp := (provenIn_lt_iff (hpos i hiS)).mp (hcs.p sp hsp i hiS hspi hs0 hh0)
    refine ⟨fun j hj hjs => ?_, ?_, ?_⟩
    · rcases (hYs j).mp hj with hj | hj
      · exact hp.1 j hj hjs
      · subst hj
        by_cases htS : j ∈ (w.store peer).stored
        · exact hp.1 _ htS hjs
        · exact absurd (o2 htS hjs i (by have := hp.2.1; omega) (by omega) (htopI i hiS)) hh
    · rw [hme.anchor]
      rcases dialogTopMain_synced_cases (w.store peer) c'.reconciles ns top with hy | ⟨hy, hne⟩
      · have := hp.2.1
        simp only [HStore.anchor, hy] at this ⊢; exact this
      · exfalso
        apply hh
        refine o3 (by rw [hme.synced]; exact hy) hne i (by have := hp.2.1; omega) (by omega) (htopI i hiS)
          (hpos i hiS) ?_
        rcases spacesShape w i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
        · exact absurd h0 hsp
        · exact Or.inl h0
        · exact Or.inr (Or.inl ⟨th, rfl, by have := hp.2.2; rw [markIn_thread] at this; exact this⟩)
        · exact Or.inr (Or.inr ⟨th, hth⟩)
    · rw [markIn_of_marks (dialogTopAll_marks _ _ _ _ _) sp]; exact hp.2.2
  · intro hn sp hsp i hiS hspi hs hb
    obtain ⟨o1, _, _⟩ := dialogTopAll_other (w.store peer) w.spacesOf c'.reconciles ns top hsp
    rw [holeIn_raised]
    rw [raised_stored] at hs
    rw [raised_behind, hme.behind, hXb] at hb
    have hsn : (w.store peer).synced = none := by
      have h1 := raised_synced_none hn
      rw [hme.synced] at h1
      rcases dialogTopMain_synced_cases (w.store peer) c'.reconciles ns top with hy | ⟨hy, _⟩
      · rw [hy] at h1; exact h1
      · rw [hy] at h1; cases h1
    have hit : i ≠ top := fun e => hs ((hYs i).mpr (Or.inr e))
    have hlt : i < top := Nat.lt_of_le_of_ne (hge i hiS) hit
    have hs0 : i ∉ (w.store peer).stored := fun h' => hs ((hYs i).mpr (Or.inl h'))
    exact o1 i hlt (hcs.conf hsn sp hsp i hiS hspi hs0 hb)

theorem SpacesOk.feed {w : HistoryWorld} (h : SpacesOk w) (x : History.Input Token) : SpacesOk (w.feed x) := by
  unfold HistoryWorld.feed; split
  · exact h.congr rfl rfl
  · exact h

/-- The stale-answer account reset of a confirming chat (`.resetPast`) keeps P in every space, the marks and its holes
before an anchor (it leaves one): an unstored server id of a space is under a hole of it, but a tag's above the top when
nothing is stored above it, which lies above every stored id and the anchor, the top. -/
theorem SpacesOk.resetPast {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (hi' : HInv w')
    (h : SpacesOk w) {peer top : Nat} (hn : w.next (.resetPast peer top) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hcond
    cases hn
    let X := accountResetPastStoreAll w.spacesOf (w.store peer) top
    have hst : ∀ q, ({ w.writeStore peer X with gaps := w.gaps + 1 } : HistoryWorld).store q =
        if q = peer then X.raised else w.store q := fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    have hcs := h c' hc'
    rw [hp] at hcs
    have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
    obtain ⟨xs, _, _, xy, _⟩ := accountResetPast_facts w.spacesOf (w.store peer) top
    have hpos : ∀ i ∈ c'.server, 0 < i := fun i h' => hi'.pos _ hc' i h'
    have htopI : ∀ i ∈ c'.server, i ≤ topId := fun i h' => (ha'.chat _ hc').top i h'
    have hcov := accountResetPast_holeIn (spacesShape w) hcs.p hpos htopI top
    refine ⟨POther.raisedOf hpos hFr1 ?_, MarkOk.step hcs.marks (by simp [X])
        (fun i _ h'' => by rw [raised_stored]; exact (xs i).mpr (Or.inl h'')) (fun i h' => Or.inl h'),
      fun hsn => ?_⟩
    · intro sp hsp i hiS hspi hs hh
      have hs0 : i ∉ (w.store peer).stored := fun h' => hs ((xs i).mpr (Or.inl h'))
      have hit : i ≠ top := fun e => hs ((xs i).mpr (Or.inr e))
      by_cases hk : i < top ∨ (∃ j ∈ (w.store peer).stored, top < j) ∨ sp ∉ tagSpaces
      · exact absurd (hcov sp hsp i hiS hspi hs0 hk) hh
      · -- a tag's id above the top, nothing stored above the top
        have hgt : top < i := Nat.lt_of_le_of_ne (Nat.le_of_not_lt fun h' => hk (Or.inl h')) (Ne.symm hit)
        have hnk : ∀ j ∈ (w.store peer).stored, j ≤ top :=
          fun j hj => Nat.le_of_not_lt fun h' => hk (Or.inr (Or.inl ⟨j, hj, h'⟩))
        have htag : sp ∈ tagSpaces := Decidable.byContradiction fun h' => hk (Or.inr (Or.inr h'))
        have hall : ∀ j ∈ X.stored, j ≤ top := fun j hj => by
          rcases (xs j).mp hj with hj | rfl
          · exact hnk j hj
          · exact Nat.le_refl _
        refine ⟨fun j hj _ => Nat.lt_of_le_of_lt (hall j hj) hgt, ?_, ?_⟩
        · show X.synced.getD 0 < i
          rw [xy]
          simp only [Option.getD_some]
          cases hM : listMax X.stored with
          | none => simp only [Option.getD_none]; exact hgt
          | some M => simp only [Option.getD_some]; exact Nat.lt_of_le_of_lt (hall M (listMax_mem hM)) hgt
        · obtain ⟨t, _, rfl⟩ := List.mem_map.mp htag
          simp only [HStore.markIn]
          exact hpos i hiS
    · exact absurd (raised_synced_none hsn) (by rw [xy]; simp)
  · cases hn

/-- The no-top stale-answer account reset of a confirming chat (`.resetPastNoTop`) keeps P in every space, the marks
and its holes before an anchor: an unstored server id of a space is under a hole of it. -/
theorem SpacesOk.resetPastNoTop {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (hi' : HInv w')
    (h : SpacesOk w) {peer : Nat} (hn : w.next (.resetPastNoTop peer) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · cases hn
    let X := accountResetPastNoTopAll (w.store peer)
    have hst : ∀ q, ({ w.writeStore peer X with gaps := w.gaps + 1 } : HistoryWorld).store q =
        if q = peer then X.raised else w.store q := fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    have hcs := h c' hc'
    rw [hp] at hcs
    have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
    obtain ⟨xs, _, _, _, _⟩ := accountResetPastNoTop_facts (w.store peer)
    have hpos : ∀ i ∈ c'.server, 0 < i := fun i h' => hi'.pos _ hc' i h'
    have htopI : ∀ i ∈ c'.server, i ≤ topId := fun i h' => (ha'.chat _ hc').top i h'
    have hcov := accountResetPastNoTop_holeIn (spacesShape w) hcs.p hpos htopI
    refine ⟨POther.raisedOf hpos hFr1 (parts_of_cover fun sp hsp i hiS hspi hs =>
        hcov sp hsp i hiS hspi (by rw [xs] at hs; exact hs)),
      MarkOk.step hcs.marks (by simp [X]) (fun i _ h'' => by rw [raised_stored, xs]; exact h'') (fun i h' => Or.inl h'),
      fun _ sp hsp i hiS hspi hs _ => by
        rw [holeIn_raised]; exact hcov sp hsp i hiS hspi (by rw [raised_stored, xs] at hs; exact hs)⟩
  · cases hn

/-- A forum's topics holed from 1 (H4) keep every hole. -/
theorem holeIn_holeThreadsFromOne_of {s : HStore} {sp : Space} {i : Nat} (h : s.holeIn sp i) :
    s.holeThreadsFromOne.holeIn sp i := by
  unfold HStore.holeThreadsFromOne
  generalize (((s.spaceHoles.map (·.1)).filter fun sp => sp.1.isSome && sp.2 == 0).filterMap (·.1)) = l
  induction l generalizing s with
  | nil => exact h
  | cons x rest ih =>
    simp only [List.foldl_cons]
    exact ih (holeIn_addFanAllIn_of _ _ _ h)

/-- A channel's account reset (`.channelReset`) keeps P in every space (`channelReset_parts`) and the marks (it keeps
every stored id); without an anchor it holes every unstored server id it leaves not owed (`channelReset_conf`). -/
theorem SpacesOk.channelReset {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (hi' : HInv w')
    (h : SpacesOk w) {peer : Nat} {how : ChannelResetHow} (hn : w.next (.channelReset peer how) = some w') :
    SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hcond
    cases hn
    obtain ⟨hrc, hen⟩ : c.reconciles = false ∧ channelResetEnabled c.server (w.store peer) how = true := by
      simpa using hcond
    let X := channelResetWrite w.spacesOf (w.store peer) how c.forum
    have hst : ∀ q, ({ w.writeStore peer X with gaps := w.gaps + 1 } : HistoryWorld).store q =
        if q = peer then X.raised else w.store q := fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    have hcs := h c' hc'
    rw [hp] at hcs
    have hFr1 := post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl))
    have hpos : ∀ i ∈ c'.server, 0 < i := fun i h' => hi'.pos _ hc' i h'
    have htopI : ∀ i ∈ c'.server, i ≤ topId := fun i h' => (ha'.chat _ hc').top i h'
    obtain ⟨xk, _, _, _⟩ := channelResetStoreAll_keeps w.spacesOf (w.store peer) how c'.server
      (channelReset_cond hen) (fun i h' => ⟨hpos i h', htopI i h'⟩)
    have hXmk : X.marks = (channelResetStoreAll w.spacesOf (w.store peer) how).marks := by
      simp only [X, channelResetWrite]; split <;> simp
    have hXh : ∀ sp i, (channelResetStoreAll w.spacesOf (w.store peer) how).holeIn sp i → X.holeIn sp i := by
      intro sp i h'; simp only [X, channelResetWrite]; split
      · exact holeIn_holeThreadsFromOne_of h'
      · exact h'
    refine ⟨POther.raisedOf hpos hFr1 (parts_of_more_holes (channelResetWrite_mainEq _ _ _ _) hXmk hXh
        (channelReset_parts (spacesShape w) hcs.p hpos htopI how)),
      MarkOk.step hcs.marks (by rw [raised_marks, hXmk]; simp) (fun i _ h'' => by
        rw [raised_stored, (channelResetWrite_mainEq _ _ _ _).stored]; exact xk i h'') (fun i h' => Or.inl h'),
      fun _ sp hsp i hiS hspi hs hb => by
        rw [holeIn_raised]
        exact hXh sp i (channelReset_conf (spacesShape w) hcs.p hpos htopI how (channelReset_cond hen) sp hsp i hiS hspi
          (by rw [raised_stored, (channelResetWrite_mainEq _ _ _ _).stored] at hs; exact hs)
          (by rw [raised_behind, (channelResetWrite_mainEq _ _ _ _).behind] at hb; exact hb))⟩
  · cases hn

/-- A read seeding a thread's tag space keeps what a chat's spaces prove: the store is the same but for how a space that
was one hole over every id is written down. -/
theorem ChatSpaces.seedIn {m : Nat → List Space} {c : HChat} {s : HStore} (h : ChatSpaces m c s) (sp : Space) :
    ChatSpaces m c (s.seedIn sp) := by
  have hme := seedIn_mainEq s sp
  have hmk := seedIn_marks s sp
  have hpv : ∀ sp', (s.seedIn sp).provenIn m sp' = s.provenIn m sp' := fun sp' => by
    simp only [HStore.provenIn, HStore.newestIn, HStore.anchor, hme.stored, hme.synced, markIn_of_marks hmk sp']
  refine ⟨fun sp' hsp' i hi hspi hs hh => by
      rw [hpv]
      exact h.p sp' hsp' i hi hspi (by rwa [hme.stored] at hs) (fun h' => hh ((holeIn_seedIn s sp sp' i).mpr h')),
    MarkOk.step h.marks hmk (fun i _ h' => by rw [hme.stored]; exact h') (fun i h' => Or.inl h'),
    ConfOk.step h.conf rfl (fun hn => by rwa [hme.synced] at hn) (fun i h' => h')
      (fun i _ h' => by rwa [hme.stored] at h') (fun sp' _ i _ _ h' => (holeIn_seedIn s sp sp' i).mpr h')
      (fun _ i _ h' => by rwa [hme.behind] at h')⟩

/-! ### The clears (P3 of the C4a.2 plan) outside the main history -/

/-- `clearTo`'s spaces: each written one but a custom tag's without `[1, top]`, looked up. -/
theorem lookup_clearTo_spaceHoles (l : List (Space × List (Nat × Nat))) (top : Nat) (k : Space) :
    (l.map (fun e => (e.1, if e.1.isCustom then e.2 else subtractRange e.2 1 top))).lookup k =
      (l.lookup k).map (fun v => if k.isCustom then v else subtractRange v 1 top) := by
  induction l with
  | nil => rfl
  | cons e rest ih =>
    obtain ⟨a, b⟩ := e
    simp only [List.map_cons, List.lookup]
    by_cases h : k = a
    · subst h; simp
    · have : (k == a) = false := by simpa using h
      simp [this, ih]

theorem holeIn_deleteIds (s : HStore) (ids : List Nat) (sp : Space) (i : Nat) :
    (s.deleteIds ids).holeIn sp i ↔ s.holeIn sp i := by
  simp only [HStore.holeIn, HStore.holesIn, deleteIds_holes, deleteIds_spaceHoles]

theorem holeIn_clearTo (s : HStore) (top : Nat) (sp : Space) {i : Nat} (hi : top < i) :
    (s.clearTo top).holeIn sp i ↔ s.holeIn sp i := by
  have h1 : ∀ sp', (((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top).holeIn sp' i ↔ s.holeIn sp' i := by
    intro sp'
    rw [holeIn_removeTags, holeIn_removeIn, holeIn_deleteIds]
    constructor
    · intro h; exact h.1.1
    · intro h; exact ⟨⟨h, fun h' => by omega⟩, fun h' => by omega⟩
  by_cases hm : sp = Space.main
  · subst hm
    have : (s.clearTo top).holeIn Space.main i ↔
        (((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top).holeIn Space.main i := by
      simp only [HStore.holeIn, HStore.holesIn, if_true]; rfl
    rw [this]; exact h1 _
  · have e1 : (s.clearTo top).holesIn sp =
        (((((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top).spaceHoles.lookup sp).map
          (fun v => if sp.isCustom then v else subtractRange v 1 top)).getD [(1, topId)] := by
      simp only [HStore.holesIn, hm, if_false, HStore.clearTo]
      rw [lookup_clearTo_spaceHoles]
    have e2 : (((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top).holesIn sp =
        ((((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top).spaceHoles.lookup sp).getD [(1, topId)] := by
      simp only [HStore.holesIn, hm, if_false]
    rw [← h1 sp]
    simp only [HStore.holeIn, e1, e2]
    cases (((s.deleteIds s.stored).removeIn Space.main 1 top).removeTags 1 top).spaceHoles.lookup sp with
    | none => rfl
    | some l =>
      simp only [Option.map_some, Option.getD_some]
      by_cases hc : sp.isCustom
      · simp only [hc, ite_true]
      · simp only [hc, Bool.false_eq_true, ite_false]
        rw [inHole_subtract]
        constructor
        · intro h; exact h.1
        · intro h; exact ⟨h, fun h' => by omega⟩

theorem holeIn_foldl_addFanAllIn_of (m : Nat → List Space) (lo hi : Nat) {sp : Space} {i : Nat} :
    ∀ (l : List Nat) (t : HStore), t.holeIn sp i → (l.foldl (fun t j => t.addFanAllIn (m j) lo hi) t).holeIn sp i
  | [], _, h => h
  | x :: xs, t, h => holeIn_foldl_addFanAllIn_of m lo hi xs _ (holeIn_addFanAllIn_of _ _ _ h)

theorem holeIn_clearIn_of (s : HStore) (m : Nat → List Space) (th : Option Nat) {sp : Space} {i : Nat}
    (h : s.holeIn sp i) : (s.clearIn m th).holeIn sp i := by
  cases th with
  | none =>
    simp only [HStore.clearIn]
    rw [clearChat_eq, holeIn_deleteIds]
    apply holeIn_addOthersEvery_of
    rw [holeIn_addIn]; exact Or.inl h
  | some t =>
    simp only [HStore.clearIn]
    rcases clearThread_cases s m t with ⟨_, he⟩ | ⟨lo, hi, -, -, he⟩
    · rw [he]; exact h
    · rw [he, holeIn_deleteIds]; exact holeIn_foldl_addFanAllIn_of m lo hi _ _ h

theorem lookup_filter_self_nat : ∀ (l : List (Nat × Nat)) (a : Nat), (l.filter (·.1 != a)).lookup a = none
  | [], _ => rfl
  | (k, v) :: rest, a => by
    by_cases hk : k = a
    · subst hk; simp [List.filter, lookup_filter_self_nat rest k]
    · have h1 : (k != a) = true := by simpa using hk
      have h2 : (a == k) = false := by simpa using Ne.symm hk
      simp [List.filter, h1, List.lookup, h2, lookup_filter_self_nat rest a]

theorem clearIn_markOf (s : HStore) (m : Nat → List Space) (th : Option Nat) (t : Nat) :
    (s.clearIn m th).markOf t = 0 ∨ (s.clearIn m th).markOf t = s.markOf t := by
  cases th with
  | none => left; simp [HStore.clearIn, HStore.markOf, clearChat_marks]
  | some x =>
    simp only [HStore.clearIn, HStore.markOf, clearThread_marks]
    by_cases h : t = x
    · left; subst h; simp [lookup_filter_self_nat]
    · right; rw [lookup_filter_ne_nat _ h]

theorem clearIn_markIn_le (s : HStore) (m : Nat → List Space) (th : Option Nat) (sp : Space) :
    (s.clearIn m th).markIn sp ≤ s.markIn sp := by
  rcases sp with ⟨_ | t, _ | k⟩
  · exact Nat.le_refl _
  · exact Nat.le_refl _
  · show (s.clearIn m th).markOf t ≤ s.markOf t
    rcases clearIn_markOf s m th t with h | h <;> omega
  · exact Nat.le_refl _


/-- The interactive clear's store keeps its chat's facts outside the main history: every server id lies above the top,
where its holes are as they were, and what the store proves is the anchor or the top. -/
theorem ChatSpaces.clearTo {m : Nat → List Space} {c : HChat} {s : HStore} (h : ChatSpaces m c s) {top : Nat}
    (hpos : ∀ i ∈ c.server, 0 < i) (hsrv : ∀ i ∈ c.server, top < i) (hst : ∀ j ∈ s.stored, j ≤ top)
    (hr1 : ∀ i ∈ c.server, i ≤ (s.clearTo top).raised.anchor →
      i ∈ (s.clearTo top).raised.stored ∨ (s.clearTo top).raised.hole i) :
    ChatSpaces m c (s.clearTo top).raised := by
  refine ⟨POther.raisedOf hpos hr1 (fun sp hsp i hiS hspi _ hh => ?_), fun th => Or.inl ?_, fun hn => ?_⟩
  · have hhs : ¬ s.holeIn sp i := fun h' => hh ((holeIn_clearTo s top sp (hsrv i hiS)).mpr h')
    have hs0 : i ∉ s.stored := fun h' => absurd (hst i h') (Nat.not_le.mpr (hsrv i hiS))
    have hp := (provenIn_lt_iff (hpos i hiS)).mp (h.p sp hsp i hiS hspi hs0 hhs)
    refine ⟨fun j hj _ => by rw [clearTo_stored] at hj; exact absurd hj List.not_mem_nil, ?_, ?_⟩
    · rw [clearTo_anchor]; exact Nat.max_lt.mpr ⟨hp.2.1, hsrv i hiS⟩
    · have : (s.clearTo top).markIn sp = 0 := by
        unfold HStore.markIn; split
        · simp [HStore.markOf, clearTo_marks]
        · rfl
      rw [this]; exact hpos i hiS
  · simp [HStore.markOf, raised_marks, clearTo_marks]
  · have := raised_synced_none hn; rw [clearTo_synced] at this; cases this

/-- A claim-less clear's store keeps its chat's facts outside the main history: it deletes only ids the server does not
have, its holes only grow, and what it proves only drops. -/
theorem ChatSpaces.clearIn {m : Nat → List Space} {c : HChat} {s : HStore} (h : ChatSpaces m c s) {th : Option Nat}
    (hpos : ∀ i ∈ c.server, 0 < i)
    (hoff : ∀ i, i ∈ (match th with | none => s.stored | some t => s.threadIds m t) → i ∉ c.server)
    (hr1 : ∀ i ∈ c.server, i ≤ (s.clearIn m th).raised.anchor →
      i ∈ (s.clearIn m th).raised.stored ∨ (s.clearIn m th).raised.hole i) :
    ChatSpaces m c (s.clearIn m th).raised := by
  have hkeep : ∀ i ∈ c.server, i ∉ (s.clearIn m th).stored → i ∉ s.stored := fun i hi hs hs' =>
    hs ((mem_clearIn_stored s m th i).mpr ⟨hs', fun hd => hoff i hd hi⟩)
  have hy := clearIn_synced s m th
  have hanc : (s.clearIn m th).anchor = s.anchor := by simp [HStore.anchor, hy]
  refine ⟨POther.raisedOf hpos hr1 (fun sp hsp i hiS hspi hs hh => ?_), ?_, ?_⟩
  · have hhs : ¬ s.holeIn sp i := fun h' => hh (holeIn_clearIn_of s m th h')
    have hp := (provenIn_lt_iff (hpos i hiS)).mp (h.p sp hsp i hiS hspi (hkeep i hiS hs) hhs)
    refine ⟨fun j hj hjs => hp.1 j ((mem_clearIn_stored s m th j).mp hj).1 hjs, by rw [hanc]; exact hp.2.1,
      Nat.lt_of_le_of_lt (clearIn_markIn_le s m th sp) hp.2.2⟩
  · intro t
    have he : (s.clearIn m th).raised.markOf t = (s.clearIn m th).markOf t := by simp [HStore.markOf, raised_marks]
    rw [he]
    rcases clearIn_markOf s m th t with h0 | h0
    · exact Or.inl h0
    · rw [h0]
      rcases h.marks t with h1 | h1 | h1
      · exact Or.inl h1
      · by_cases hsv : s.markOf t ∈ c.server
        · exact Or.inr (Or.inl (by rw [raised_stored]; exact (mem_clearIn_stored s m th _).mpr ⟨h1, fun hd => hoff _ hd hsv⟩))
        · exact Or.inr (Or.inr hsv)
      · exact Or.inr (Or.inr h1)
  · exact ConfOk.step h.conf rfl (fun hn => by have := raised_synced_none hn; rw [hy] at this; exact this)
      (fun i hi => hi) (fun i hi hs => hkeep i hi (by rwa [raised_stored] at hs))
      (fun sp _ i _ _ h' => (holeIn_raised _ _ _).mpr (holeIn_clearIn_of s m th h'))
      (fun _ i _ h' => by rw [raised_behind, clearIn_behind] at h'; exact h')

theorem SpacesOk.clearedTo {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (h : SpacesOk w) {peer top : Nat}
    (hn : w.next (.clearedTo peer top) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · rename_i hcond; cases hn
    have hf := clearedToOk_facts hcond
    have hst : ∀ q, (w.writeStore peer ((w.store peer).clearTo top)).store q =
        if q = peer then ((w.store peer).clearTo top).raised else w.store q := fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hcs := h c' hc'
    rw [hp] at hcs
    have hcsv := serverIds_of_mem hi.nodup hc'
    rw [hp] at hcsv
    exact hcs.clearTo (fun i h' => hi.pos c' hc' i h') (fun i h' => (hf.server i (by rw [hcsv]; exact h')).1) hf.stored
      (post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl)))
  · cases hn

theorem SpacesOk.clear {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (h : SpacesOk w) {peer : Nat}
    {th : Option Nat} (hn : w.next (.clear peer th) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · rename_i hcond; cases hn
    have hf := clearOk_facts hcond
    have hst : ∀ q, (w.writeStore peer ((w.store peer).clearIn w.spacesOf th)).store q =
        if q = peer then ((w.store peer).clearIn w.spacesOf th).raised else w.store q := fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hcs := h c' hc'
    rw [hp] at hcs
    have hcsv := serverIds_of_mem hi.nodup hc'
    rw [hp] at hcsv
    exact hcs.clearIn (fun i h' => hi.pos c' hc' i h')
      (fun i hd hs => hf.off i (by rw [clearIds_eq]; exact hd) (by rw [hcsv]; exact hs))
      (post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl)))
  · cases hn

/-- A message lying in a space of thread `t` lies in `t`'s own space. -/
theorem own_of_mem_spaces (e : MsgSpaces) {t x : Nat} (h : ((some t, x) : Space) ∈ e.spaces) :
    ((some t, 0) : Space) ∈ e.spaces := by
  simp only [MsgSpaces.spaces, List.mem_cons, List.mem_append, List.mem_flatMap, List.mem_map] at h ⊢
  rcases h with h | h | h
  · simp [Space.main] at h
  · obtain ⟨th, hth, h⟩ := h
    rcases h with h | ⟨b, _, hb⟩
    · simp only [Prod.mk.injEq, Option.some.injEq] at h
      exact Or.inr (Or.inl ⟨th, hth, Or.inl (by rw [h.1])⟩)
    · simp only [Prod.mk.injEq, Option.some.injEq] at hb
      exact Or.inr (Or.inl ⟨th, hth, Or.inl (by rw [hb.1])⟩)
  · obtain ⟨b, _, hb⟩ := h
    simp at hb

/-- A space a history's start clears, holding message `i`, is the start's: `i` lies in the topic, or it is the chat's. -/
theorem inStartSpace_of_mem (w : HistoryWorld) {s : HStore} {th : Option Nat} {sp : Space} {i : Nat}
    (hsps : sp ∈ s.startSpaces th) (hspi : sp ∈ w.spacesOf i) : w.inStartSpace i th = true := by
  cases th with
  | none => rfl
  | some t =>
    simp only [HStore.startSpaces, HStore.threadSpaces, HStore.threadTagSpaces, List.mem_cons, List.mem_map] at hsps
    simp only [HistoryWorld.inStartSpace, List.contains_eq_mem, decide_eq_true_eq]
    have : ∃ x, sp = ((some t, x) : Space) := by
      rcases hsps with h | ⟨b, _, h⟩
      · exact ⟨0, h⟩
      · exact ⟨b, h.symm⟩
    obtain ⟨x, rfl⟩ := this
    exact own_of_mem_spaces _ hspi

theorem SpacesOk.historyStart {w w' : HistoryWorld} (hi : HInv w) (ha' : AnchorOk w') (h : SpacesOk w) {peer : Nat}
    {th : Option Nat} {id : Nat} (hn : w.next (.historyStart peer th id) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · rename_i hcond; cases hn
    have hf := historyStartOk_facts hcond
    have hst : ∀ q, (w.writeStore peer ((w.store peer).startAt ((w.store peer).startSpaces th) id)).store q =
        if q = peer then ((w.store peer).startAt ((w.store peer).startSpaces th) id).raised else w.store q :=
      fun q => store_setStore _ _ _ _
    refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
    have hcs := h c' hc'
    rw [hp] at hcs
    have hcsv := serverIds_of_mem hi.nodup hc'
    rw [hp] at hcsv
    have hsame : ∀ sp i, i ∈ c'.server → sp ∈ w.spacesOf i → (w.store peer).holeIn sp i →
        ((w.store peer).startAt ((w.store peer).startSpaces th) id).holeIn sp i := by
      intro sp i hiS hspi hh
      unfold HStore.startAt
      rw [holeIn_removeFanAllIn]
      refine ⟨hh, fun ⟨hsps, _, _, h2⟩ => ?_⟩
      have := hf.law i (by rw [hcsv]; exact hiS) (inStartSpace_of_mem w hsps hspi)
      omega
    refine ⟨POther.raisedOf (fun i h' => hi.pos c' hc' i h') (post_r1 ha' hc' hp ((hst peer).trans (if_pos rfl)))
      (fun sp hsp i hiS hspi hs hh => ?_),
      MarkOk.step hcs.marks (by rw [raised_marks, startAt_marks])
        (fun i _ h' => by rw [raised_stored, startAt_stored]; exact h') (fun i h' => Or.inl h'), ?_⟩
    · have hs0 : i ∉ (w.store peer).stored := by rwa [startAt_stored] at hs
      have hhs : ¬ (w.store peer).holeIn sp i := fun h' => hh (hsame sp i hiS hspi h')
      have hp' := (provenIn_lt_iff (hi.pos c' hc' i hiS)).mp (hcs.p sp hsp i hiS hspi hs0 hhs)
      refine ⟨fun j hj hjs => hp'.1 j (by rwa [startAt_stored] at hj) hjs, ?_, ?_⟩
      · simp only [HStore.anchor, startAt_synced]; exact hp'.2.1
      · rw [markIn_of_marks (s := w.store peer) (startAt_marks _ _ _) sp]; exact hp'.2.2
    · intro hn sp hsp i hiS hspi hs hb
      rw [holeIn_raised]
      have hn0 : (w.store peer).synced = none := by
        have := raised_synced_none hn; rwa [startAt_synced] at this
      exact hsame sp i hiS hspi (hcs.conf hn0 sp hsp i hiS hspi (by rwa [raised_stored, startAt_stored] at hs)
        (by rwa [raised_behind, startAt_behind] at hb))
  · cases hn

/-- A sent message taking its id in place (P2 of the C4a.2 plan): stored with no hole of its own. The chat owes nothing
and has an anchor or confirms, so every server id it lacks lies under a hole of each of its other spaces: with an anchor,
every server id above it is stored (`ChatOk.above`), and P puts one at or below it, which every space proves, under the
space's holes; without one, `ConfOk` does. The new id is stored, so P's premises never hold. -/
theorem SpacesOk.sentInPlace {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (ha' : AnchorOk w')
    (hi' : HInv w') (h : SpacesOk w) {peer : Nat} (hn : w.next (.sentInPlace peer) = some w') : SpacesOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hcond
    cases hn
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
    obtain ⟨⟨_, hbe⟩, hrec⟩ := hcond
    have hbe' : (w.store peer).behind = [] := by simpa using hbe
    refine SpacesOk.write h rfl (fun q => store_setStore _ _ _ _)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl)
        hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] })
      (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hcs := h d hd
    rw [hdp] at hcs
    have hok := ha.chat d hd
    rw [hdp] at hok
    have hXs : ∀ j, j ∈ ((w.store peer).storeSentInPlace w.nextId).stored ↔
        j ∈ (w.store peer).stored ∨ j = w.nextId := fun j => by simp [HStore.storeSentInPlace]
    have hFr1 := post_r1 ha' hc' hp (store_setStore_same _ _ _)
    have hcov : ∀ sp, sp ≠ Space.main → ∀ i ∈ d.server ++ [w.nextId], sp ∈ w.spacesOf i →
        i ∉ ((w.store peer).storeSentInPlace w.nextId).stored →
        ((w.store peer).storeSentInPlace w.nextId).holeIn sp i := by
      intro sp hsp i hiS hspi hs
      have hs0 : i ∉ (w.store peer).stored := fun h' => hs ((hXs i).mpr (Or.inl h'))
      rcases List.mem_append.mp hiS with hiS | hiS
      · show (w.store peer).holeIn sp i
        cases hsy : (w.store peer).synced with
        | none =>
          have hr : d.reconciles = true := by rw [hsy] at hrec; simpa using hrec
          exact hcs.conf hsy sp hsp i hiS hspi hs0 (by rw [hbe']; simp)
        | some a =>
          refine Classical.byContradiction fun hh => ?_
          have hlt := hcs.p sp hsp i hiS hspi hs0 hh
          have hle : i ≤ a := Nat.le_of_not_lt fun hgt => by
            rcases hok.above a hsy i hiS hgt with h' | h'
            · exact hs0 h'
            · rw [hbe'] at h'; cases h'
          have hA : (w.store peer).anchor = a := by simp [HStore.anchor, hsy]
          have h1 : (w.store peer).anchor ≤ (w.store peer).provenIn w.spacesOf sp := by
            unfold HStore.provenIn; exact Nat.le_trans (Nat.le_max_right _ _) (Nat.le_max_left _ _)
          omega
      · exact absurd ((hXs i).mpr (Or.inr (List.mem_singleton.mp hiS))) hs
    refine ⟨POther.raisedOf (fun i h' => hi'.pos _ hc' i h') hFr1 (parts_of_cover hcov),
      MarkOk.step hcs.marks (by simp [HStore.storeSentInPlace])
        (fun i _ h'' => by rw [raised_stored]; exact (hXs i).mpr (Or.inl h'')) (fun i h' => ?_),
      fun _ sp hsp i hiS hspi hs _ => ?_⟩
    · rcases List.mem_append.mp h' with h' | h'
      · exact Or.inl h'
      · rw [List.mem_singleton.mp h']; exact Or.inr fun th => markOf_lt hi.nextPos (ha.marks peer) th
    · rw [holeIn_raised]
      rw [raised_stored] at hs
      exact hcov sp hsp i hiS hspi hs
  · cases hn

/-- Every step keeps P in every space, its marks and a confirming chat's holes, given the main history's invariants
of the worlds before and after it. -/
theorem SpacesOk.next {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (hi' : HInv w') (ha' : AnchorOk w')
    (h : SpacesOk w) {c : HChoice} (hp : c.isPushBatch = false) (hn : w.next c = some w') : SpacesOk w' := by
  cases c with
  | newMessages => simp [HChoice.isPushBatch] at hp
  | perform i =>
    have hn0 := hn
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    have h0 : SpacesOk { w with effects := w.effects.eraseIdx i } := h.congr rfl rfl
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
      exact SpacesOk.commit (w := { w with effects := w.effects.eraseIdx i }) (hi.congr rfl rfl rfl rfl rfl rfl)
        (ha.keep rfl rfl rfl ha.sent (fun r hr => ⟨r, hr, rfl, rfl, rfl, rfl⟩) rfl) h0 hi' ha'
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
      exact (h.congr rfl rfl : SpacesOk { w with inbox := w.inbox.eraseIdx i }).feed x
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
  | newMessage peer => exact SpacesOk.newMessage hi ha ha' hi' h hn
  | delete peer id => exact SpacesOk.delete hi ha' hi' h hn
  | gap peer lo hi'' drop => exact SpacesOk.gap hi ha' hi' h hn
  | missed peer => exact SpacesOk.missed hi ha h hn
  | foreignWrite peer id => exact SpacesOk.foreignWrite ha' hi' h hn
  | tooLong peer drop => exact SpacesOk.tooLong hi ha' hi' h hn
  | resetPastNoTop peer => exact SpacesOk.resetPastNoTop hi ha' hi' h hn
  | resetPast peer top => exact SpacesOk.resetPast hi ha' hi' h hn
  | channelReset peer how => exact SpacesOk.channelReset hi ha' hi' h hn
  | dialogTop peer ns => exact SpacesOk.dialogTop hi ha' hi' h hn
  | seed peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn
      have hst : ∀ q, (w.setStore peer ((w.store peer).seedIn sp)).store q =
          if q = peer then (w.store peer).seedIn sp else w.store q := fun q => store_setStore _ _ _ _
      refine SpacesOk.write h rfl hst (fun c' hc' _ => hc') (fun c' hc' hp => ?_)
      have hcs := h c' hc'
      rw [hp] at hcs
      exact hcs.seedIn sp
  | deliverOwed peer more => exact SpacesOk.deliverOwed hi ha ha' hi' h hn
  | retag peer id e => exact SpacesOk.retag hi ha' h hn
  | clearedTo peer top => exact SpacesOk.clearedTo hi ha' h hn
  | clear peer th => exact SpacesOk.clear hi ha' h hn
  | historyStart peer th id => exact SpacesOk.historyStart hi ha' h hn
  | sentInPlace peer => exact SpacesOk.sentInPlace hi ha ha' hi' h hn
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

theorem spacesOk_chain {w w' : HistoryWorld} (hc : HChain w w') (hr : HReachable w) (h : SpacesOk w) :
    SpacesOk w' := by
  induction hc with
  | refl => exact h
  | step c hp hs _ ih =>
    have a := hInvAll_always hr
    have b := hInvAll_always (HReachable.step hr hs)
    exact ih (HReachable.step hr hs) (SpacesOk.next a.1 a.2.2 b.1 b.2.2 h hp hs)

/-- Every step of a reachable world keeps `SpacesOk`; a push of several messages as the moves it equals. -/
theorem spacesOk_step {w w' : HistoryWorld} (hr : HReachable w) (h : SpacesOk w) {c : HChoice}
    (hs : w.next c = some w') : SpacesOk w' := by
  cases hp : c.isPushBatch
  · have a := hInvAll_always hr
    have b := hInvAll_always (HReachable.step hr hs)
    exact SpacesOk.next a.1 a.2.2 b.1 b.2.2 h hp hs
  · cases c <;> simp [HChoice.isPushBatch] at hp
    exact spacesOk_chain (newMessages_chain hs) hr h

theorem spacesOk_always {w : HistoryWorld} (h : HReachable w) : SpacesOk w := by
  induction h with
  | initial chats nextId spaces hn hpos hc =>
    exact spacesOk_initial chats nextId spaces fun c hc' i hi => ⟨((hc c hc').2 i hi).1, ((hc c hc').2 i hi).2.2⟩
  | step hw hs ih => exact spacesOk_step hw ih hs
  | kill _ ih => exact ih.congr rfl rfl
  | launch _ _ ih => exact ih.congr rfl rfl

/-- G in every space (the no-hidden-gap plan's Task 3, the design's Goal 2 in every space): in every reachable world,
a server id of a space that a chat's store neither stores nor holes there is above every id the store keeps in that
space, whatever the machine plans. -/
theorem history_agrees_in_always {w : HistoryWorld} (h : HReachable w) :
    ∀ c ∈ w.chats, ∀ sp, ∀ i ∈ c.server, sp ∈ w.spacesOf i →
      i ∈ (w.store c.peer).stored ∨ (w.store c.peer).holeIn sp i ∨
        ∀ j ∈ (w.store c.peer).stored, sp ∈ w.spacesOf j → j < i := by
  intro c hc sp i hi hsp
  have all := hInvAll_always h
  have hP := PIn.of_other all.1 all.2.2 hc (spacesOk_always h c hc).p
  by_cases hs : i ∈ (w.store c.peer).stored
  · exact Or.inl hs
  by_cases hh : (w.store c.peer).holeIn sp i
  · exact Or.inr (Or.inl hh)
  exact Or.inr (Or.inr (hP.g (all.1.pos c hc) hi hsp hs hh))

/-- The model's own statement of G (`HistoryAgrees.b`, every space the world knows), true in every reachable world. -/
theorem historyAgrees_b_always {w : HistoryWorld} (h : HReachable w) : HistoryAgrees.b w = true := by
  have all := hInvAll_always h
  have hg := history_agrees_in_always h
  have hm := history_agrees_always h
  unfold HistoryAgrees.b
  simp only [List.all_eq_true, Bool.and_eq_true, Bool.or_eq_true, List.contains_iff_mem]
  intro c hc
  refine ⟨fun sp _ i hi => ?_, fun i hi => ?_⟩
  · simp only [HistoryWorld.serverIn, serverIds_of_mem all.1.nodup hc, List.mem_filter, List.contains_iff_mem]
      at hi
    rcases hg c hc sp i hi.1 hi.2 with h1 | h1 | h1
    · exact Or.inl (Or.inl h1)
    · exact Or.inl (Or.inr ((inHoleIn_iff _ _ _).mpr h1))
    · refine Or.inr fun j hj => ?_
      simp only [List.mem_filter, List.contains_iff_mem] at hj
      simpa using h1 j hj.1 hj.2
  · rcases (hm c hc).2 i hi with h1 | h1 | h1
    · exact Or.inl (Or.inl ((inHole_iff _ _).mpr h1))
    · exact Or.inl (Or.inr h1)
    · exact Or.inr h1

end Model
