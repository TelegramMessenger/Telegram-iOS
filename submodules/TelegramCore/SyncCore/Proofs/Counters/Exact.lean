import Proofs.Counters.Agree

/-!
Exactness (unread counters plan 4, Task 8): a confirmed key without a stored read-all, nothing exempt, counts what the
server counts (`counters_confirmed_exact`). Its invariant is D5 (`CounterWorld.CountOk`): a confirmed key's count is its
known members, a ghost `U` of candidates (ids unknown to the index, or excused; none a member, none read locally) and
`e` ids counted twice; the ids where `U` and the server disagree, not exempt, the ones counted twice and `U`'s known ids
(each excused, whose push may count it again) are paid for by distinct excused ids. With nothing excused, `U` is the
server's unknown ids, and agreement (`Agree.lean`) gives the rest.

What keeps a confirmed key's holes simple: a key has at most one hole (a reset makes `[1, top]`, a write drops them all),
and a fill that commits covers it whole, since it asks the key's hole as it was at the send (`fillRange`, plan 4's
Stage 0 finding: a fill of part of the hole took the server's count, which counts a push in flight on an id the index
knows again). A key with no hole counts its known members (`CounterIndex.Inv`), so it holds D5 with `U` empty.
-/

namespace Model

open SyncCore SyncCore.Counters

/-- D5's candidates: ids the count may carry beyond the known members, unknown to the index or excused, none a member. -/
def CtChat.Cand (c : CtChat) (i : CounterIndex) (x : Nat) : Prop :=
  (i.known x = false ∨ x ∈ c.excused) ∧ x ∉ i.members

/-- The ids where `U` and the server disagree, not exempt: in `U` and not the server's, or the server's, unknown to the
index and not in `U`. -/
def CtChat.errs (w : CounterWorld) (c : CtChat) (i : CounterIndex) (U : List Nat) : Nat :=
  (U.filter fun x => !w.exemptB c x && !c.server.contains x).length +
    (c.server.filter fun x => !i.known x && !w.exemptB c x && !U.contains x).length

/-- D5's witness at index `i` of chat `c`: the count is the known members, the candidates `U` (none read locally) and
`e` ids counted twice; the errors, the ones counted twice and `U`'s known ids are paid for by the excused ids. -/
abbrev CtChat.Wit (w : CounterWorld) (c : CtChat) (i : CounterIndex) (U : List Nat) (e : Nat) : Prop :=
  U.Nodup ∧ (∀ x ∈ U, c.Cand i x ∧ x ∉ c.pendingReads) ∧ i.count = i.members.length + U.length + e ∧
    c.errs w i U + e + (U.filter i.known).length ≤ c.excused.length

/-- D5 for one chat: a confirmed key without a stored read-all has a witness. -/
def CtChat.CountOk (w : CounterWorld) (c : CtChat) : Prop :=
  ∀ i, c.index = some i → i.confirmed = true → c.readAll = none → ∃ U e, c.Wit w i U e

/-- D5: every chat's. -/
def CounterWorld.CountOk (w : CounterWorld) : Prop := ∀ c ∈ w.chats, c.CountOk w

/-- The range a fill of key `k` asks while the key's version is the one sent (`CounterWorld.fillRange`): its lowest
hole, `(1, 0)` (nothing) without one. -/
def CounterWorld.holeAt (w : CounterWorld) (k : Key) : Nat × Nat :=
  (((w.chatOf k).bind (·.index)).bind (·.holes.head?)).getD (1, 0)

theorem fillRange_eq (w : CounterWorld) (k : Key) (lo hi : Nat) (V : Option Nat) :
    w.fillRange k lo hi V = if w.versionOf k == V then w.holeAt k else (lo, hi) := rfl

/-! ### Lists -/

theorem ex_length_le_of_subset {l m : List Nat} (hl : l.Nodup) (h : ∀ x ∈ l, x ∈ m) : l.length ≤ m.length := by
  induction l generalizing m with
  | nil => exact Nat.zero_le _
  | cons a t ih =>
    have ha : a ∈ m := h a List.mem_cons_self
    have hnd := List.nodup_cons.mp hl
    have ht : ∀ x ∈ t, x ∈ m.erase a := fun x hx =>
      (List.mem_erase_of_ne (fun he => hnd.1 (by rw [← he]; exact hx))).mpr (h x (List.mem_cons_of_mem a hx))
    have := ih hnd.2 ht
    rw [List.length_erase_of_mem ha] at this
    have hpos : 0 < m.length := List.length_pos_of_mem ha
    simp only [List.length_cons]; omega

theorem ex_filter_length_le {l : List Nat} {p q : Nat → Bool} (h : ∀ x ∈ l, p x = true → q x = true) :
    (l.filter p).length ≤ (l.filter q).length := by
  induction l with
  | nil => exact Nat.le_refl _
  | cons a t ih =>
    have ih' := ih (fun x hx => h x (List.mem_cons_of_mem a hx))
    simp only [List.filter_cons]
    cases hp : p a <;> cases hq : q a
    · exact ih'
    · simp only [Bool.false_eq_true, ite_false, ite_true, List.length_cons]; omega
    · exact absurd (h a (List.mem_cons_self) hp) (by rw [hq]; decide)
    · simp only [ite_true, List.length_cons]; omega

theorem ex_filter_eq_nil {l : List Nat} {p : Nat → Bool} (h : ∀ x ∈ l, p x = false) : l.filter p = [] := by
  rw [List.filter_eq_nil_iff]; intro x hx; simp [h x hx]

/-! ### Exactness from D5 -/

/-- With nothing exempt and D5's errors, doubles and known candidates none, a confirmed key's count is the server's:
the server's ids are its known members (agreement) and `U` (no error), once each. -/
theorem count_exact_of_no_errors {w : CounterWorld} {c : CtChat} {i : CounterIndex} (hinv : i.Inv) (hso : c.ServerOk)
    (hag : ∀ id, i.known id = true → ¬ w.exempt c id → (id ∈ i.members ↔ id ∈ c.server))
    (hex : w.Exact c) {U : List Nat} {e : Nat} (hU : U.Nodup) (hcand : ∀ x ∈ U, c.Cand i x ∧ x ∉ c.pendingReads)
    (hcount : i.count = i.members.length + U.length + e) (herr : c.errs w i U + e + (U.filter i.known).length ≤ 0) :
    i.count = c.server.length := by
  obtain ⟨hex1, hex2, hex3, _⟩ := hex
  have hne : ∀ id, ¬ w.exempt c id := by
    intro id h
    rcases h with h | h | h
    · rw [hex1] at h; cases h
    · rw [hex2] at h; cases h
    · rw [hex3] at h; cases h
  have hneB : ∀ id, w.exemptB c id = false := by
    intro id
    unfold CounterWorld.exemptB
    rw [hex1, hex2, hex3]; rfl
  have he0 : e = 0 := by omega
  have herrs : c.errs w i U = 0 := by omega
  unfold CtChat.errs at herrs
  have hU1 : U.filter (fun x => !w.exemptB c x && !c.server.contains x) = [] :=
    List.eq_nil_of_length_eq_zero (by omega)
  have hS1 : c.server.filter (fun x => !i.known x && !w.exemptB c x && !U.contains x) = [] :=
    List.eq_nil_of_length_eq_zero (by omega)
  -- `U` is the server's ids the index does not know
  have hUS : ∀ x ∈ U, x ∈ c.server := by
    intro x hx
    have := List.filter_eq_nil_iff.mp hU1 x hx
    rw [hneB x] at this
    simpa using this
  have hUunk : ∀ x ∈ U, i.known x = false := by
    intro x hx
    rcases (hcand x hx).1.1 with h | h
    · exact h
    · rw [hex1] at h; cases h
  have hSU : ∀ x ∈ c.server, i.known x = false → x ∈ U := by
    intro x hx hk
    have := List.filter_eq_nil_iff.mp hS1 x hx
    rw [hneB x, hk] at this
    simpa using this
  have hmemS : ∀ x ∈ i.members, x ∈ c.server := fun x hx => (hag x (CounterIndex.known_of_mem hx) (hne x)).mp hx
  have hdisj : ∀ x ∈ i.members, x ∉ U := fun x hx hu => (hcand x hu).1.2 hx
  have hnd : (i.members ++ U).Nodup := by
    rw [List.nodup_append]
    exact ⟨hinv.2.2.1.imp Nat.ne_of_lt, hU, fun x hx y hy hxy => by subst hxy; exact hdisj x hx hy⟩
  have hperm : (i.members ++ U).Perm c.server := by
    rw [List.perm_ext_iff_of_nodup hnd hso.1]
    intro x
    simp only [List.mem_append]
    constructor
    · rintro (h | h)
      · exact hmemS x h
      · exact hUS x h
    · intro hx
      cases hk : i.known x
      · exact Or.inr (hSU x hx hk)
      · exact Or.inl ((hag x hk (hne x)).mpr hx)
  rw [hcount, he0, ← hperm.length_eq, List.length_append]; omega

/-! ### One chat -/

theorem known_of_noHoles {i : CounterIndex} (hh : i.holes = []) (x : Nat) : i.known x = true := by
  unfold CounterIndex.known CounterIndex.inHole; rw [hh]; rfl

/-- A key with no hole holds D5 with `U` empty: its count is its known members, and it knows every id. -/
theorem CtChat.countOk_noHoles {w : CounterWorld} {c : CtChat} (hok : c.Ok)
    (hh : ∀ i, c.index = some i → i.confirmed = true → c.readAll = none → i.holes = []) : c.CountOk w := by
  intro i hi hc hr
  have hh' := hh i hi hc hr
  refine ⟨[], 0, List.nodup_nil, ?_, ?_, ?_⟩
  · intro x hx; simp at hx
  · simp only [List.length_nil, Nat.add_zero]; exact (hok i hi).2.1 hh'
  · unfold CtChat.errs
    rw [ex_filter_eq_nil (l := c.server) (fun x _ => by rw [known_of_noHoles hh' x]; rfl)]
    simp

/-- D5 kept by a change of a chat that keeps its index, adds excuses, keeps or removes local reads, and changes the
server or the exemptions only at ids exempt after, or read locally before and gone from the server. -/
theorem CtChat.CountOk.keep {w w' : CounterWorld} {c c' : CtChat} (h : c.CountOk w)
    (hidx : c'.index = c.index) (hra : c'.readAll = none → c.readAll = none) (hnd : c'.server.Nodup)
    (hS1 : ∀ x ∈ c'.server, x ∈ c.server ∨ w'.exemptB c' x = true)
    (hS2 : ∀ x ∈ c.server, x ∉ c'.server → w'.exemptB c' x = true ∨ x ∈ c.pendingReads)
    (hexm : ∀ x, w.exemptB c x = true → w'.exemptB c' x = true ∨ (x ∈ c.pendingReads ∧ x ∉ c'.server))
    (hex : ∀ x ∈ c.excused, x ∈ c'.excused) (hexl : c.excused.length ≤ c'.excused.length)
    (hpend : ∀ x ∈ c'.pendingReads, x ∈ c.pendingReads) : c'.CountOk w' := by
  intro i hi hc hr
  rw [hidx] at hi
  obtain ⟨U, e, hU, hcand, hcount, hbud⟩ := h i hi hc (hra hr)
  have hnotPend : ∀ x ∈ U, x ∉ c.pendingReads := fun x hx => (hcand x hx).2
  -- an id of `U` not exempt after was not exempt before
  have hne : ∀ x ∈ U, w'.exemptB c' x = false → w.exemptB c x = false := by
    intro x hx he
    cases hb : w.exemptB c x
    · rfl
    · rcases hexm x hb with h1 | ⟨h1, _⟩
      · rw [he] at h1; cases h1
      · exact absurd h1 (hnotPend x hx)
  refine ⟨U, e, hU, fun x hx => ⟨⟨?_, (hcand x hx).1.2⟩, fun hp => hnotPend x hx (hpend x hp)⟩, hcount, ?_⟩
  · rcases (hcand x hx).1.1 with h1 | h1
    · exact Or.inl h1
    · exact Or.inr (hex x h1)
  · have hU' : (U.filter fun x => !w'.exemptB c' x && !c'.server.contains x).length ≤
        (U.filter fun x => !w.exemptB c x && !c.server.contains x).length := by
      apply ex_filter_length_le
      intro x hx hp
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hp ⊢
      obtain ⟨he, hs⟩ := hp
      refine ⟨hne x hx he, ?_⟩
      cases hcs : c.server.contains x
      · rfl
      · rcases hS2 x (List.contains_iff_mem.mp hcs) (fun hm => by
            rw [List.contains_iff_mem.mpr hm] at hs; cases hs) with h1 | h1
        · rw [he] at h1; cases h1
        · exact absurd h1 (hnotPend x hx)
    have hS' : (c'.server.filter fun x => !i.known x && !w'.exemptB c' x && !U.contains x).length ≤
        (c.server.filter fun x => !i.known x && !w.exemptB c x && !U.contains x).length := by
      apply ex_length_le_of_subset ((List.filter_sublist).nodup hnd)
      intro x hx
      rw [List.mem_filter] at hx ⊢
      obtain ⟨hxs, hp⟩ := hx
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hp ⊢
      obtain ⟨⟨hk, he⟩, hu⟩ := hp
      have hxs0 : x ∈ c.server := by
        rcases hS1 x hxs with h1 | h1
        · exact h1
        · rw [he] at h1; cases h1
      refine ⟨hxs0, ⟨hk, ?_⟩, hu⟩
      cases hb : w.exemptB c x
      · rfl
      · rcases hexm x hb with h1 | ⟨_, h1⟩
        · rw [he] at h1; cases h1
        · exact absurd hxs h1
    unfold CtChat.errs at hbud ⊢
    omega

/-! ### Excuses, errors, writes -/

theorem excuseAll_nodup : ∀ {ids acc : List Nat}, acc.Nodup → (excuseAll acc ids).Nodup
  | [], _, h => h
  | a :: t, acc, h => by
    unfold excuseAll; simp only [List.foldl_cons]
    have : (if acc.contains a then acc else acc ++ [a]).Nodup := by
      split
      · exact h
      · rename_i ha
        rw [List.nodup_append]
        refine ⟨h, List.nodup_cons.mpr ⟨by simp, List.nodup_nil⟩, fun x hx y hy hxy => ?_⟩
        rw [List.mem_singleton] at hy; subst hy; subst hxy
        exact ha (List.contains_iff_mem.mpr hx)
    exact excuseAll_nodup (ids := t) this

theorem excuseAll_length : ∀ {ids acc : List Nat}, acc.length ≤ (excuseAll acc ids).length
  | [], _ => Nat.le_refl _
  | a :: t, acc => by
    unfold excuseAll; simp only [List.foldl_cons]
    have : acc.length ≤ (if acc.contains a then acc else acc ++ [a]).length := by
      split
      · exact Nat.le_refl _
      · simp
    exact Nat.le_trans this (excuseAll_length (ids := t))

theorem mem_excuseAll_iff : ∀ {ids acc : List Nat} {x : Nat}, x ∈ excuseAll acc ids ↔ x ∈ acc ∨ x ∈ ids
  | [], acc, x => by simp [excuseAll]
  | a :: t, acc, x => by
    unfold excuseAll; simp only [List.foldl_cons]
    rw [show List.foldl (fun l id => if l.contains id then l else l ++ [id]) (if acc.contains a then acc else acc ++ [a]) t
      = excuseAll (if acc.contains a then acc else acc ++ [a]) t from rfl, mem_excuseAll_iff]
    split
    · rename_i ha
      have := List.contains_iff_mem.mp ha
      simp only [List.mem_cons]
      constructor
      · rintro (h | h)
        · exact Or.inl h
        · exact Or.inr (Or.inr h)
      · rintro (h | h | h)
        · exact Or.inl h
        · subst h; exact Or.inl this
        · exact Or.inr h
    · simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false]
      constructor
      · rintro ((h | h) | h)
        · exact Or.inl h
        · exact Or.inr (Or.inl h)
        · exact Or.inr (Or.inr h)
      · rintro (h | h | h)
        · exact Or.inl (Or.inl h)
        · exact Or.inl (Or.inr h)
        · exact Or.inr h

/-- The errors of `U'` at `c'` are errors of `U` at `c`, each mapped to itself. -/
theorem errs_le {w w' : CounterWorld} {c c' : CtChat} {i i' : CounterIndex} {U U' : List Nat}
    (hU' : U'.Nodup) (hS' : c'.server.Nodup)
    (ha : ∀ x ∈ U', w'.exemptB c' x = false → x ∉ c'.server → x ∈ U ∧ w.exemptB c x = false ∧ x ∉ c.server)
    (hb : ∀ x ∈ c'.server, i'.known x = false → w'.exemptB c' x = false → x ∉ U' →
      x ∈ c.server ∧ i.known x = false ∧ w.exemptB c x = false ∧ x ∉ U) :
    c'.errs w' i' U' ≤ c.errs w i U := by
  unfold CtChat.errs
  have h1 : (U'.filter fun x => !w'.exemptB c' x && !c'.server.contains x).length ≤
      (U.filter fun x => !w.exemptB c x && !c.server.contains x).length := by
    apply ex_length_le_of_subset ((List.filter_sublist).nodup hU')
    intro x hx
    rw [List.mem_filter] at hx ⊢
    obtain ⟨hxu, hp⟩ := hx
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hp ⊢
    have := ha x hxu hp.1 (by
      intro hm; have := hp.2; rw [List.contains_iff_mem.mpr hm] at this; cases this)
    exact ⟨this.1, this.2.1, by
      cases hcs : c.server.contains x
      · rfl
      · exact absurd (List.contains_iff_mem.mp hcs) this.2.2⟩
  have h2 : (c'.server.filter fun x => !i'.known x && !w'.exemptB c' x && !U'.contains x).length ≤
      (c.server.filter fun x => !i.known x && !w.exemptB c x && !U.contains x).length := by
    apply ex_length_le_of_subset ((List.filter_sublist).nodup hS')
    intro x hx
    rw [List.mem_filter] at hx ⊢
    obtain ⟨hxs, hp⟩ := hx
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hp ⊢
    obtain ⟨⟨hk, he⟩, hu⟩ := hp
    have hu' : x ∉ U' := fun hm => by rw [List.contains_iff_mem.mpr hm] at hu; cases hu
    obtain ⟨h1, h2, h3, h4⟩ := hb x hxs hk he hu'
    refine ⟨h1, ⟨h2, h3⟩, ?_⟩
    cases hcu : U.contains x
    · rfl
    · exact absurd (List.contains_iff_mem.mp hcu) h4
  omega

namespace CounterIndex

/-- What a write keeps: the members; its confirmation is the one asked; and its holes, records and the count at least
the members, unless it drops the holes. -/
theorem write_facts (i : CounterIndex) (count : Nat) (b cm rp : Bool) :
    (i.write count b cm rp).members = i.members ∧ (i.write count b cm rp).confirmed = b ∧
    ((i.write count b cm rp).holes = [] ∨ ((i.write count b cm rp).holes = i.holes ∧
      (i.write count b cm rp).nonMembers = i.nonMembers ∧
      (i.write count b cm rp).count = max count i.members.length)) := by
  unfold write; dsimp only
  split
  · rename_i hh; exact ⟨rfl, rfl, Or.inl (List.isEmpty_iff.mp hh)⟩
  · split
    · exact ⟨rfl, rfl, Or.inl rfl⟩
    · exact ⟨rfl, rfl, Or.inr ⟨rfl, rfl, rfl⟩⟩

theorem known_of_ne {i j : CounterIndex} {x : Nat} (hh : j.holes = i.holes)
    (hm : ∀ y, y ≠ x → (y ∈ j.members ↔ y ∈ i.members)) (hn : ∀ y, y ≠ x → (y ∈ j.nonMembers ↔ y ∈ i.nonMembers))
    {y : Nat} (hy : y ≠ x) : j.known y = i.known y := by
  unfold known inHole
  rw [hh]
  have h1 : j.members.contains y = i.members.contains y := by
    cases h : i.members.contains y
    · cases h' : j.members.contains y
      · rfl
      · exact absurd ((hm y hy).mp (List.contains_iff_mem.mp h')) (by simpa using h)
    · exact List.contains_iff_mem.mpr ((hm y hy).mpr (List.contains_iff_mem.mp h))
  have h2 : j.nonMembers.contains y = i.nonMembers.contains y := by
    cases h : i.nonMembers.contains y
    · cases h' : j.nonMembers.contains y
      · rfl
      · exact absurd ((hn y hy).mp (List.contains_iff_mem.mp h')) (by simpa using h)
    · exact List.contains_iff_mem.mpr ((hn y hy).mpr (List.contains_iff_mem.mp h))
  rw [h1, h2]

theorem length_insertSorted {a : Nat} : ∀ {l : List Nat}, a ∉ l → (insertSorted a l).length = l.length + 1
  | [], _ => rfl
  | x :: xs, h => by
    unfold insertSorted
    have hne : a ≠ x := fun he => h (he ▸ List.mem_cons_self)
    split
    · simp
    · split
      · rename_i hx; exact absurd (by simpa using hx) hne
      · simp only [List.length_cons]
        rw [length_insertSorted (fun hm => h (List.mem_cons_of_mem x hm))]

end CounterIndex

/-! ### A push -/

theorem exemptB_of_excused {w : CounterWorld} {c : CtChat} {x : Nat} (h : x ∈ c.excused) : w.exemptB c x = true := by
  unfold CounterWorld.exemptB; rw [List.contains_iff_mem.mpr h]; rfl

theorem length_filter_erase {l : List Nat} {x : Nat} (hx : x ∈ l) (p : Nat → Bool) :
    (l.filter p).length = ((l.erase x).filter p).length + (if p x then 1 else 0) := by
  have hperm := (List.perm_cons_erase hx).filter p
  rw [hperm.length_eq, List.filter_cons]
  split <;> simp_all

theorem CounterIndex.known_false_of_prior {i : CounterIndex} {x : Nat} (h : i.prior x = .unknown) :
    i.known x = false := by
  have hh := CounterIndex.prior_unknown h
  unfold CounterIndex.prior at h
  split at h
  · cases h
  · rename_i hm
    split at h
    · cases h
    · rename_i hn
      unfold CounterIndex.known
      simp only [Bool.not_eq_true] at hm hn
      rw [hh, hm, hn]; rfl

/-- D5 kept at a chat whose index, server and local reads stay, more excused, an exemption lost only at an id the index
knows. -/
theorem CtChat.CountOk.keepKnown {w w' : CounterWorld} {c c' : CtChat} (h : c.CountOk w) (hnd : c.server.Nodup)
    (hidx : c'.index = c.index) (hra : c'.readAll = c.readAll) (hsrv : c'.server = c.server)
    (hpend : c'.pendingReads = c.pendingReads) (hex : ∀ y ∈ c.excused, y ∈ c'.excused)
    (hexl : c.excused.length ≤ c'.excused.length) {x : Nat}
    (hxk : ∀ i, c.index = some i → i.known x = true)
    (hexm : ∀ y, y ≠ x → w.exemptB c y = true → w'.exemptB c' y = true) : c'.CountOk w' := by
  intro i hi hc hr
  rw [hidx] at hi
  obtain ⟨U, e, hU, hcand, hcount, hbud⟩ := h i hi hc (by rw [← hra]; exact hr)
  have hne : ∀ y, i.known y = false ∨ y ∈ U → w'.exemptB c' y = false → w.exemptB c y = false := by
    intro y hy he
    cases hb : w.exemptB c y
    · rfl
    · by_cases hyx : y = x
      · subst hyx
        rcases hy with hy | hy
        · rw [hxk i hi] at hy; cases hy
        · rcases (hcand y hy).1.1 with h1 | h1
          · rw [hxk i hi] at h1; cases h1
          · rw [exemptB_of_excused (hex y h1)] at he; cases he
      · rw [hexm y hyx hb] at he; cases he
  refine ⟨U, e, hU, fun y hy => ⟨⟨?_, (hcand y hy).1.2⟩, by rw [hpend]; exact (hcand y hy).2⟩, hcount, ?_⟩
  · rcases (hcand y hy).1.1 with h1 | h1
    · exact Or.inl h1
    · exact Or.inr (hex y h1)
  · have herr : c'.errs w' i U ≤ c.errs w i U := by
      refine errs_le hU (by rw [hsrv]; exact hnd) (fun y hy he hs => ⟨hy, hne y (Or.inr hy) he, by rw [← hsrv]; exact hs⟩)
        (fun y hy hk he hu => ⟨by rw [← hsrv]; exact hy, hk, hne y (Or.inl hk) he, hu⟩)
    omega

/-- A push's index step (`pushIdx`) never confirms. -/
theorem pushIdx_confirmed {p : CtPush} {i : CounterIndex} (h : (pushIdx p i).confirmed = true) :
    i.confirmed = true := by
  obtain ⟨k, x, kind, seq⟩ := p
  cases kind with
  | member =>
    simp only [pushIdx, CounterIndex.setMember, CounterIndex.setMemberWith] at h
    split at h <;> (try simp only [List.contains_nil, Bool.false_eq_true, ite_false] at h) <;>
      (try rw [(CounterIndex.write_facts ..).2.1] at h) <;> simp_all
  | seen =>
    simp only [pushIdx, CounterIndex.setMember, CounterIndex.setMemberWith] at h
    split at h <;> (try simp only [List.contains_nil, Bool.false_eq_true, ite_false] at h) <;>
      (try rw [(CounterIndex.write_facts ..).2.1] at h) <;> simp_all
  | deleted =>
    simp only [pushIdx, CounterIndex.delete] at h
    split at h
    · rw [(CounterIndex.write_facts ..).2.1] at h; exact h
    · split at h
      · exact h
      · split at h
        · exact h
        · split at h
          · rw [(CounterIndex.write_facts ..).2.1] at h; cases h
          · rw [(CounterIndex.write_facts ..).2.1] at h; exact h

/-! ### Witnesses across one id's step -/

theorem wit_noHoles {w : CounterWorld} {c : CtChat} {i : CounterIndex} (hinv : i.Inv) (hh : i.holes = []) :
    c.Wit w i [] 0 := by
  refine ⟨List.nodup_nil, ?_, ?_, ?_⟩
  · intro x hx; simp at hx
  · simp only [List.length_nil, Nat.add_zero]; exact hinv.2.1 hh
  · unfold CtChat.errs
    rw [ex_filter_eq_nil (l := c.server) (fun x _ => by rw [known_of_noHoles hh x]; rfl)]
    simp

/-- The step's frame at one id `x`: the server kept, the local reads kept but `x`'s, more excused, an exemption lost
only at `x`. -/
structure StepFrame (w w' : CounterWorld) (c c' : CtChat) (x : Nat) : Prop where
  nd : c.server.Nodup
  srv : c'.server = c.server
  pend : ∀ y ∈ c'.pendingReads, y ∈ c.pendingReads ∨ y = x
  ex : ∀ y ∈ c.excused, y ∈ c'.excused
  exl : c.excused.length ≤ c'.excused.length
  exm : ∀ y, y ≠ x → w.exemptB c y = true → w'.exemptB c' y = true

/-- An id `y ≠ x` not exempt after was not exempt before. -/
theorem StepFrame.ne {w w' : CounterWorld} {c c' : CtChat} {x : Nat} (f : StepFrame w w' c c' x) {y : Nat}
    (hy : y ≠ x) (he : w'.exemptB c' y = false) : w.exemptB c y = false := by
  cases hb : w.exemptB c y
  · rfl
  · rw [f.exm y hy hb] at he; cases he

/-- The index kept, `x` known: the same witness. -/
theorem wit_keepKnown {w w' : CounterWorld} {c c' : CtChat} {i : CounterIndex} {x : Nat}
    (f : StepFrame w w' c c' x) (hpx : x ∈ c'.pendingReads → x ∈ c.pendingReads) (hxk : i.known x = true)
    {U : List Nat} {e : Nat} (hw : c.Wit w i U e) : c'.Wit w' i U e := by
  obtain ⟨hU, hcand, hcount, hbud⟩ := hw
  have hne : ∀ y, i.known y = false ∨ y ∈ U → w'.exemptB c' y = false → w.exemptB c y = false := by
    intro y hy he
    by_cases hyx : y = x
    · subst hyx
      rcases hy with hy | hy
      · rw [hxk] at hy; cases hy
      · rcases (hcand y hy).1.1 with h1 | h1
        · rw [hxk] at h1; cases h1
        · rw [exemptB_of_excused (f.ex y h1)] at he; cases he
    · exact f.ne hyx he
  refine ⟨hU, fun y hy => ⟨⟨?_, (hcand y hy).1.2⟩, fun hp => ?_⟩, hcount, ?_⟩
  · rcases (hcand y hy).1.1 with h1 | h1
    · exact Or.inl h1
    · exact Or.inr (f.ex y h1)
  · rcases f.pend y hp with h1 | h1
    · exact (hcand y hy).2 h1
    · subst h1; exact (hcand y hy).2 (hpx hp)
  · have herr : c'.errs w' i U ≤ c.errs w i U :=
      errs_le hU (by rw [f.srv]; exact f.nd) (fun y hy he hs => ⟨hy, hne y (Or.inr hy) he, by rw [← f.srv]; exact hs⟩)
        (fun y hy hk he hu => ⟨by rw [← f.srv]; exact hy, hk, hne y (Or.inl hk) he, hu⟩)
    have := f.exl
    omega

/-- A member `x` leaves the members (the count one less, the holes and records kept): the same witness, provided the
server does not count `x` unless it is excused after. -/
theorem wit_removeMember {w w' : CounterWorld} {c c' : CtChat} {i j : CounterIndex} {x : Nat}
    (f : StepFrame w w' c c' x) (hx : x ∈ i.members) (hinv : i.Inv)
    (hm : j.members = i.members.erase x) (hh : j.holes = i.holes) (hn : j.nonMembers = i.nonMembers)
    (hcnt : j.count = i.count - 1) (htruth : x ∈ c.server → w'.exemptB c' x = true)
    {U : List Nat} {e : Nat} (hw : c.Wit w i U e) : c'.Wit w' j U e := by
  obtain ⟨hU, hcand, hcount, hbud⟩ := hw
  have hsorted := hinv.2.2.1
  have hxU : x ∉ U := fun h => (hcand x h).1.2 hx
  have hmem : ∀ y, y ≠ x → (y ∈ j.members ↔ y ∈ i.members) := by
    intro y hy; rw [hm]; exact ⟨List.mem_of_mem_erase, fun h => (List.mem_erase_of_ne hy).mpr h⟩
  have hkn : ∀ y, y ≠ x → j.known y = i.known y := fun y hy =>
    CounterIndex.known_of_ne hh hmem (fun z _ => by rw [hn]) hy
  have hlen : j.members.length = i.members.length - 1 := by rw [hm, List.length_erase_of_mem hx]
  have hpos : 0 < i.members.length := List.length_pos_of_mem hx
  refine ⟨hU, fun y hy => ⟨⟨?_, ?_⟩, fun hp => ?_⟩, ?_, ?_⟩
  · have hyx : y ≠ x := fun h => hxU (h ▸ hy)
    rcases (hcand y hy).1.1 with h1 | h1
    · exact Or.inl (by rw [hkn y hyx]; exact h1)
    · exact Or.inr (f.ex y h1)
  · intro hj; exact (hcand y hy).1.2 (by rw [hm] at hj; exact List.mem_of_mem_erase hj)
  · rcases f.pend y hp with h1 | h1
    · exact (hcand y hy).2 h1
    · exact hxU (h1 ▸ hy)
  · rw [hcnt, hlen]; omega
  · have herr : c'.errs w' j U ≤ c.errs w i U := by
      refine errs_le hU (by rw [f.srv]; exact f.nd) (fun y hy he hs => ?_) (fun y hy hk he hu => ?_)
      · have hyx : y ≠ x := fun h => hxU (h ▸ hy)
        exact ⟨hy, f.ne hyx he, by rw [← f.srv]; exact hs⟩
      · rw [f.srv] at hy
        by_cases hyx : y = x
        · subst hyx
          rw [htruth hy] at he; cases he
        · exact ⟨hy, by rw [← hkn y hyx]; exact hk, f.ne hyx he, hu⟩
    have hfl : (U.filter j.known).length = (U.filter i.known).length := by
      congr 1
      apply List.filter_congr
      intro y hy
      exact hkn y (fun h => hxU (h ▸ hy))
    have := f.exl
    omega

/-- A known non-member `x` joins the members (the count one more, the holes kept, the records but `x`'s kept): `x`
leaves `U` if there, counted twice. -/
theorem wit_addMember {w w' : CounterWorld} {c c' : CtChat} {i j : CounterIndex} {x : Nat}
    (f : StepFrame w w' c c' x) (hxk : i.known x = true) (hxm : x ∉ i.members)
    (hm : ∀ y, y ∈ j.members ↔ y = x ∨ y ∈ i.members) (hmlen : j.members.length = i.members.length + 1)
    (hh : j.holes = i.holes) (hn : ∀ y, y ≠ x → (y ∈ j.nonMembers ↔ y ∈ i.nonMembers))
    (hcnt : j.count = i.count + 1)
    {U : List Nat} {e : Nat} (hw : c.Wit w i U e) : ∃ U' e', c'.Wit w' j U' e' := by
  obtain ⟨hU, hcand, hcount, hbud⟩ := hw
  have hmem : ∀ y, y ≠ x → (y ∈ j.members ↔ y ∈ i.members) := by
    intro y hy; rw [hm]; exact ⟨fun h => h.resolve_left hy, Or.inr⟩
  have hkn : ∀ y, y ≠ x → j.known y = i.known y := fun y hy => CounterIndex.known_of_ne hh hmem hn hy
  have hxj : j.known x = true := CounterIndex.known_of_mem ((hm x).mpr (Or.inl rfl))
  -- `U` without `x`
  have hcand' : ∀ y ∈ U.erase x, c'.Cand j y ∧ y ∉ c'.pendingReads := by
    intro y hy
    have hyU := List.mem_of_mem_erase hy
    have hyx : y ≠ x := fun h => by subst h; exact (List.Nodup.not_mem_erase hU) hy
    refine ⟨⟨?_, fun hj => (hcand y hyU).1.2 ((hmem y hyx).mp hj)⟩, fun hp => ?_⟩
    · rcases (hcand y hyU).1.1 with h1 | h1
      · exact Or.inl (by rw [hkn y hyx]; exact h1)
      · exact Or.inr (f.ex y h1)
    · rcases f.pend y hp with h1 | h1
      · exact (hcand y hyU).2 h1
      · exact hyx h1
  have herr : c'.errs w' j (U.erase x) ≤ c.errs w i U := by
    refine errs_le (hU.erase x) (by rw [f.srv]; exact f.nd) (fun y hy he hs => ?_) (fun y hy hk he hu => ?_)
    · have hyU := List.mem_of_mem_erase hy
      have hyx : y ≠ x := fun h => by subst h; exact (List.Nodup.not_mem_erase hU) hy
      exact ⟨hyU, f.ne hyx he, by rw [← f.srv]; exact hs⟩
    · rw [f.srv] at hy
      have hyx : y ≠ x := fun h => by subst h; rw [hxj] at hk; cases hk
      exact ⟨hy, by rw [← hkn y hyx]; exact hk, f.ne hyx he, fun hu' => hu ((List.mem_erase_of_ne hyx).mpr hu')⟩
  have hfl : ((U.erase x).filter j.known).length = ((U.erase x).filter i.known).length := by
    congr 1
    apply List.filter_congr
    intro y hy
    exact hkn y (fun h => by subst h; exact (List.Nodup.not_mem_erase hU) hy)
  by_cases hxU : x ∈ U
  · refine ⟨U.erase x, e + 1, hU.erase x, hcand', ?_, ?_⟩
    · rw [hcnt, hmlen, List.length_erase_of_mem hxU, hcount]
      have := List.length_pos_of_mem hxU
      omega
    · have hsplit := length_filter_erase hxU i.known
      rw [hxk] at hsplit
      simp only [ite_true] at hsplit
      have := f.exl
      omega
  · rw [List.erase_of_not_mem hxU] at hcand' herr hfl
    refine ⟨U, e, hU, hcand', ?_, ?_⟩
    · rw [hcnt, hmlen, hcount]; omega
    · have := f.exl
      omega

/-- A count that is its known members (nothing uncounted, `U` empty) kept by a step that keeps the members and learns
ids: still `U` empty, `x` excused after if the server counts it and it stays unknown. -/
theorem wit_zero {w w' : CounterWorld} {c c' : CtChat} {i j : CounterIndex} {x : Nat}
    (f : StepFrame w w' c c' x) (hm : j.members = i.members) (hcnt : j.count = i.members.length)
    (hkn : ∀ y, j.known y = false → i.known y = false)
    (htruth : x ∈ c.server → j.known x = false → w'.exemptB c' x = true)
    {U : List Nat} {e : Nat} (hw : c.Wit w i U e) (hz : i.count = i.members.length) : c'.Wit w' j [] 0 := by
  obtain ⟨_, _, hcount, hbud⟩ := hw
  have hU0 : U = [] := List.eq_nil_of_length_eq_zero (by omega)
  have he0 : e = 0 := by omega
  subst hU0; subst he0
  refine ⟨List.nodup_nil, fun y hy => by simp at hy, by rw [hcnt, hm]; rfl, ?_⟩
  have herr : c'.errs w' j [] ≤ c.errs w i [] := by
    refine errs_le List.nodup_nil (by rw [f.srv]; exact f.nd) (fun y hy => by simp at hy) (fun y hy hk he _ => ?_)
    rw [f.srv] at hy
    by_cases hyx : y = x
    · subst hyx
      rw [htruth hy hk] at he; cases he
    · exact ⟨hy, hkn y hk, f.ne hyx he, by simp⟩
  have := f.exl
  simp only [List.filter_nil, List.length_nil, Nat.add_zero] at hbud ⊢
  omega

/-- A recorded non-member `x` forgotten (members, holes and count kept): the same witness, `x` excused after if the
server counts it. -/
theorem wit_forget {w w' : CounterWorld} {c c' : CtChat} {i j : CounterIndex} {x : Nat}
    (f : StepFrame w w' c c' x) (hxk : i.known x = true)
    (hm : j.members = i.members) (hh : j.holes = i.holes) (hn : ∀ y, y ≠ x → (y ∈ j.nonMembers ↔ y ∈ i.nonMembers))
    (hnsub : ∀ y ∈ j.nonMembers, y ∈ i.nonMembers) (hcnt : j.count = i.count)
    (htruth : x ∈ c.server → w'.exemptB c' x = true) (hpx : x ∈ c'.pendingReads → x ∈ c.pendingReads)
    {U : List Nat} {e : Nat} (hw : c.Wit w i U e) : c'.Wit w' j U e := by
  obtain ⟨hU, hcand, hcount, hbud⟩ := hw
  have hkn : ∀ y, y ≠ x → j.known y = i.known y := fun y hy =>
    CounterIndex.known_of_ne hh (fun z _ => by rw [hm]) hn hy
  have hmono : ∀ y, j.known y = true → i.known y = true := fun y hk => CounterIndex.known_mono hm hh hnsub hk
  refine ⟨hU, fun y hy => ⟨⟨?_, by rw [hm]; exact (hcand y hy).1.2⟩, fun hp => ?_⟩,
    by rw [hcnt, hm]; exact hcount, ?_⟩
  · rcases (hcand y hy).1.1 with h1 | h1
    · left
      cases hj : j.known y
      · rfl
      · rw [hmono y hj] at h1; cases h1
    · exact Or.inr (f.ex y h1)
  · rcases f.pend y hp with h1 | h1
    · exact (hcand y hy).2 h1
    · subst h1; exact (hcand y hy).2 (hpx hp)
  · have herr : c'.errs w' j U ≤ c.errs w i U := by
      refine errs_le hU (by rw [f.srv]; exact f.nd) (fun y hy he hs => ?_) (fun y hy hk he hu => ?_)
      · by_cases hyx : y = x
        · subst hyx
          rcases (hcand y hy).1.1 with h1 | h1
          · rw [hxk] at h1; cases h1
          · rw [exemptB_of_excused (f.ex y h1)] at he; cases he
        · exact ⟨hy, f.ne hyx he, by rw [← f.srv]; exact hs⟩
      · rw [f.srv] at hy
        by_cases hyx : y = x
        · subst hyx
          rw [htruth hy] at he; cases he
        · exact ⟨hy, by rw [← hkn y hyx]; exact hk, f.ne hyx he, hu⟩
    have hfl : (U.filter j.known).length ≤ (U.filter i.known).length :=
      ex_filter_length_le (fun y _ hk => hmono y hk)
    have := f.exl
    omega

theorem CounterIndex.not_mem_nonMembers_of_prior {i : CounterIndex} {x : Nat} (h : i.prior x = .unknown) :
    x ∉ i.nonMembers := by
  intro hn
  unfold CounterIndex.prior at h
  split at h
  · cases h
  · rw [if_pos (List.contains_iff_mem.mpr hn)] at h; cases h

/-- A push's index step, at its key's chat (`StepFrame`, the push's id losing its exemption by this push): a witness
after, given one before. A member push needs nothing of the server (its id becomes a known member); a push that
removes or forgets the id needs the server not to count it, or the id excused after. -/
theorem wit_pushIdx {w w' : CounterWorld} {c c' : CtChat} {i : CounterIndex} (p : CtPush)
    (f : StepFrame w w' c c' p.id) (hpend : c'.pendingReads = c.pendingReads) (hinv : i.Inv) (hinv' : (pushIdx p i).Inv)
    (hc' : (pushIdx p i).confirmed = true)
    (htruth : p.id ∈ c.server → p.kind = .member ∨ p.id ∈ c'.excused)
    {U : List Nat} {e : Nat} (hw : c.Wit w i U e) : ∃ U' e', c'.Wit w' (pushIdx p i) U' e' := by
  by_cases hh : (pushIdx p i).holes = []
  · exact ⟨[], 0, wit_noHoles hinv' hh⟩
  obtain ⟨k, x, kind, seq⟩ := p
  have hcm : i.members.length ≤ i.count := hinv.1
  cases kind with
  | member =>
    simp only [pushIdx] at hc' hinv' hh ⊢
    cases hp : i.prior x with
    | member =>
      have he : i.setMember x true = i := by
        simp only [CounterIndex.setMember, CounterIndex.setMemberWith, hp]
      rw [he]
      exact ⟨U, e, wit_keepKnown f (fun h => by rw [← hpend]; exact h) (CounterIndex.known_of_mem (CounterIndex.mem_of_prior_member hp)) hw⟩
    | knownNonMember =>
      have he : i.setMember x true = (i.addMember x).write (i.count + 1) i.confirmed true false := by
        simp only [CounterIndex.setMember, CounterIndex.setMemberWith, hp, List.contains_nil, Bool.false_eq_true,
          ite_false]
      rw [he] at hh ⊢
      have hxm : x ∉ i.members := CounterIndex.not_mem_of_prior (by rw [hp]; simp)
      obtain ⟨hm, _, hrest⟩ := CounterIndex.write_facts (i.addMember x) (i.count + 1) i.confirmed true false
      rcases hrest with h0 | ⟨hh', hn', hcnt⟩
      · exact absurd h0 hh
      · have hmlen : ((i.addMember x).write (i.count + 1) i.confirmed true false).members.length =
            i.members.length + 1 := by
          rw [hm]; exact CounterIndex.length_insertSorted hxm
        refine wit_addMember f (CounterIndex.known_of_prior_nonMember hp) hxm (fun y => ?_) hmlen hh'
          (fun y hy => ?_) ?_ hw
        · rw [hm]; exact CounterIndex.mem_insertSorted
        · rw [hn']; exact ⟨List.mem_of_mem_erase, fun h => (List.mem_erase_of_ne hy).mpr h⟩
        · rw [hcnt]
          show max (i.count + 1) (CounterIndex.insertSorted x i.members).length = i.count + 1
          rw [CounterIndex.length_insertSorted hxm]; omega
    | unknown =>
      have he : i.setMember x true = (i.addMember x).write (max i.count (i.members.length + 1))
          (i.confirmed && [].contains x) true false := by
        simp only [CounterIndex.setMember, CounterIndex.setMemberWith, hp]
      rw [he, (CounterIndex.write_facts ..).2.1] at hc'
      simp at hc'
  | seen =>
    simp only [pushIdx] at hc' hinv' hh ⊢
    have htr : x ∈ c.server → w'.exemptB c' x = true := fun hs => exemptB_of_excused ((htruth hs).resolve_left (by simp))
    cases hp : i.prior x with
    | member =>
      have hxm := CounterIndex.mem_of_prior_member hp
      have he : i.setMember x false = (i.removeMember x).write (i.count - 1) i.confirmed true false := by
        simp only [CounterIndex.setMember, CounterIndex.setMemberWith, hp, List.contains_nil, Bool.false_eq_true,
          ite_false]
      rw [he] at hh ⊢
      obtain ⟨hm, _, hrest⟩ := CounterIndex.write_facts (i.removeMember x) (i.count - 1) i.confirmed true false
      rcases hrest with h0 | ⟨hh', hn', hcnt⟩
      · exact absurd h0 hh
      · refine ⟨U, e, wit_removeMember f hxm hinv hm hh' hn' ?_ htr hw⟩
        rw [hcnt]
        show max (i.count - 1) (i.members.erase x).length = i.count - 1
        rw [List.length_erase_of_mem hxm]; omega
    | knownNonMember =>
      have he : i.setMember x false = i := by
        simp only [CounterIndex.setMember, CounterIndex.setMemberWith, hp]
      rw [he]
      exact ⟨U, e, wit_keepKnown f (fun h => by rw [← hpend]; exact h) (CounterIndex.known_of_prior_nonMember hp) hw⟩
    | unknown =>
      have hxm : x ∉ i.members := CounterIndex.not_mem_of_prior (by rw [hp]; simp)
      have he : i.setMember x false = (i.addNonMember x).write i.count
          (i.confirmed && !(decide (i.members.length < i.count) && ![].contains x)) true false := by
        simp only [CounterIndex.setMember, CounterIndex.setMemberWith, hp]
      rw [he] at hh hc' ⊢
      obtain ⟨hm, hcf, hrest⟩ := CounterIndex.write_facts (i.addNonMember x) i.count
        (i.confirmed && !(decide (i.members.length < i.count) && ![].contains x)) true false
      rw [hcf] at hc'
      have hz : i.count = i.members.length := by simp at hc'; omega
      rcases hrest with h0 | ⟨hh', hn', hcnt⟩
      · exact absurd h0 hh
      · have hm' : ((i.addNonMember x).write i.count
            (i.confirmed && !(decide (i.members.length < i.count) && ![].contains x)) true false).members =
            i.members := by rw [hm]; exact List.erase_of_not_mem hxm
        refine ⟨[], 0, wit_zero f hm' ?_ (fun y hk => ?_) (fun _ hk => ?_) hw hz⟩
        · rw [hcnt]; show max i.count (i.members.erase x).length = i.members.length
          rw [List.erase_of_not_mem hxm]; omega
        · by_cases hyx : y = x
          · subst hyx
            have : ((i.addNonMember y).write i.count
                (i.confirmed && !(decide (i.members.length < i.count) && ![].contains y)) true false).known y = true := by
              unfold CounterIndex.known
              rw [hn']
              show (_ || _ || (CounterIndex.insertSorted y i.nonMembers).contains y) = true
              rw [List.contains_iff_mem.mpr (CounterIndex.mem_insertSorted.mpr (Or.inl rfl))]; simp
            rw [this] at hk; cases hk
          · rw [CounterIndex.known_of_ne (i := i) hh' (fun z hz' => by rw [hm']) (fun z hz' => by
                rw [hn']; show z ∈ CounterIndex.insertSorted x i.nonMembers ↔ z ∈ i.nonMembers
                rw [CounterIndex.mem_insertSorted]; exact ⟨fun h => h.resolve_left hz', Or.inr⟩) hyx] at hk
            exact hk
        · exfalso
          have : ((i.addNonMember x).write i.count
              (i.confirmed && !(decide (i.members.length < i.count) && ![].contains x)) true false).known x = true := by
            unfold CounterIndex.known
            rw [hn']
            show (_ || _ || (CounterIndex.insertSorted x i.nonMembers).contains x) = true
            rw [List.contains_iff_mem.mpr (CounterIndex.mem_insertSorted.mpr (Or.inl rfl))]; simp
          rw [this] at hk; cases hk
  | deleted =>
    simp only [pushIdx] at hc' hinv' hh ⊢
    have htr : x ∈ c.server → w'.exemptB c' x = true := fun hs => exemptB_of_excused ((htruth hs).resolve_left (by simp))
    unfold CounterIndex.delete at hc' hinv' hh ⊢
    split
    · rename_i hmc
      have hxm := List.contains_iff_mem.mp hmc
      rw [if_pos hmc] at hh
      obtain ⟨hm, _, hrest⟩ := CounterIndex.write_facts (i.removeMember x) (i.count - 1) i.confirmed true false
      rcases hrest with h0 | ⟨hh', hn', hcnt⟩
      · exact absurd h0 hh
      · refine ⟨U, e, wit_removeMember f hxm hinv hm hh' hn' ?_ htr hw⟩
        rw [hcnt]
        show max (i.count - 1) (i.members.erase x).length = i.count - 1
        rw [List.length_erase_of_mem hxm]; omega
    · rename_i hmc
      split
      · rename_i hnc
        have hxk : i.known x = true := by unfold CounterIndex.known; rw [hnc]; simp
        refine ⟨U, e, wit_forget (i := i) (j := { i with nonMembers := i.nonMembers.erase x }) f hxk rfl rfl (fun y hy => ⟨List.mem_of_mem_erase,
          fun h => (List.mem_erase_of_ne hy).mpr h⟩) (fun y hy => List.mem_of_mem_erase hy) rfl htr
          (fun h => by rw [← hpend]; exact h) hw⟩
      · rename_i hnc
        split
        · rename_i hih
          have hxk : i.known x = true := by unfold CounterIndex.known; simp only [Bool.not_eq_true'] at hih; rw [hih]; rfl
          exact ⟨U, e, wit_keepKnown f (fun h => by rw [← hpend]; exact h) hxk hw⟩
        · rename_i hih
          rw [if_neg hmc, if_neg hnc, if_neg hih] at hc' hh
          split at hc'
          · rw [(CounterIndex.write_facts ..).2.1] at hc'; cases hc'
          · rename_i hlt
            rw [if_neg hlt] at hh
            have hz : i.count = i.members.length := by omega
            obtain ⟨hm, _, hrest⟩ := CounterIndex.write_facts i i.count i.confirmed true false
            rcases hrest with h0 | ⟨hh', hn', _⟩
            · exact absurd h0 hh
            · refine ⟨[], 0, ?_⟩
              rw [if_neg hlt]
              refine wit_zero f hm ?_ (fun y hk => by rw [CounterIndex.known_eq hm hn' hh' y] at hk; exact hk)
                (fun hs _ => htr hs) hw hz
              rw [(CounterIndex.write_facts i i.count i.confirmed true false).2.2.resolve_left hh |>.2.2]; omega

/-! ### A reset -/

theorem exemptB_iff {w : CounterWorld} {c : CtChat} {x : Nat} : w.exemptB c x = true ↔ w.exempt c x := by
  unfold CounterWorld.exemptB CounterWorld.exempt
  simp only [Bool.or_eq_true, List.contains_iff_mem, or_assoc]

theorem not_exempt_of_exemptB {w : CounterWorld} {c : CtChat} {x : Nat} (h : w.exemptB c x = false) :
    ¬ w.exempt c x := fun he => by rw [exemptB_iff.mpr he] at h; cases h

namespace CounterIndex

theorem resetFrom_count_top (v top count : Nat) (htop : 1 ≤ top) (hc : 1 ≤ count)
    (hh : (resetFrom v top count true [top]).holes ≠ []) : (resetFrom v top count true [top]).count = count := by
  have he : [top].eraseDups = [top] := by simp [List.eraseDups, List.eraseDupsBy, List.eraseDupsBy.loop]
  revert hh
  unfold resetFrom
  dsimp only
  rw [he]
  simp only [List.foldl_cons, List.foldl_nil]
  unfold finish write bump setMemberWith prior addMember inHole inRange
  simp [htop, insertSorted, write, bump]
  split <;> simp_all <;> omega

theorem resetFrom_count_none (v top count : Nat) (hh : (resetFrom v top count true []).holes ≠ []) :
    (resetFrom v top count true []).count = count := by
  revert hh
  unfold resetFrom finish write bump
  by_cases ht : 1 ≤ top
  · simp [ht]
    split <;> simp_all
  · simp [ht]

end CounterIndex

/-- A reset from snapshot `S` (`resetTo`): `U` is the snapshot without its top, every id of it unknown to the new index,
and agreeing with the server wherever not exempt after: no error. -/
theorem countOk_resetTo {w w' : CounterWorld} {c c' : CtChat} {a : Nat} {S : List Nat} (hS : Snap w c a S) {top : Nat}
    (htopS : ∀ id ∈ S, id ≤ top) (hserver : c'.server = c.server) (hnd : c.server.Nodup)
    (hidx : c'.index = some (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top S.length true
      (if S.contains top then [top] else [])))
    (hz : top = 0 → S.length = 0)
    (hlost : ∀ id, ¬ w'.exempt c' id → c.seenBy id a = false → ¬ w.exempt c id)
    (hpend : c'.pendingReads = []) (hok' : c'.Ok) : c'.CountOk w' := by
  intro j hj _ _
  have hinv' := hok' j hj
  by_cases hjh : j.holes = []
  · exact ⟨[], 0, wit_noHoles hinv' hjh⟩
  have hag : ∀ id, w'.exemptB c' id = false → (id ∈ S ↔ id ∈ c'.server) := fun id hne => by
    rw [hserver]; exact hS.agree_of (hlost id (not_exempt_of_exemptB hne))
  have hjeq : CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top S.length true
      (if S.contains top then [top] else []) = j := by rw [hidx] at hj; exact Option.some.inj hj
  -- the reset's structure
  have hst : ((j.members = [top] ∧ top ∈ S) ∨ (j.members = [] ∧ top ∉ S)) ∧ j.nonMembers = [] ∧
      j.holes = [(1, top)] ∧ j.count = S.length := by
    rw [← hjeq] at hjh ⊢
    by_cases htc : S.contains top = true
    · have htS : top ∈ S := List.contains_iff_mem.mp htc
      have h1 : 1 ≤ top := (hS.pos top htS)
      simp only [htc, ite_true] at hjh ⊢
      obtain ⟨hm, hn, _, hh⟩ := CounterIndex.resetFrom_top ((c.index.map (·.version)).getD 0) top S.length h1
      exact ⟨Or.inl ⟨hm, htS⟩, hn, hh.resolve_left hjh,
        CounterIndex.resetFrom_count_top _ _ _ h1 (List.length_pos_of_mem htS) hjh⟩
    · have htc' : S.contains top = false := by simpa using htc
      simp only [htc', Bool.false_eq_true, ite_false] at hjh ⊢
      obtain ⟨hm, hn, _, hh⟩ := CounterIndex.resetFrom_none ((c.index.map (·.version)).getD 0) top S.length hz
      exact ⟨Or.inr ⟨hm, fun htS => by rw [List.contains_iff_mem.mpr htS] at htc'; cases htc'⟩, hn,
        hh.resolve_left hjh, CounterIndex.resetFrom_count_none _ _ _ hjh⟩
  obtain ⟨hm, hn, hh, hcnt⟩ := hst
  have hmemTop : ∀ y, y ∈ j.members → y = top := by
    intro y hy
    rcases hm with ⟨hm, _⟩ | ⟨hm, _⟩
    · rw [hm, List.mem_singleton] at hy; exact hy
    · rw [hm] at hy; cases hy
  have hunk : ∀ y ∈ S.erase top, j.known y = false := by
    intro y hy
    have hyt : y ≠ top := fun he => by subst he; exact (List.Nodup.not_mem_erase hS.nodup) hy
    have hyS := List.mem_of_mem_erase hy
    unfold CounterIndex.known CounterIndex.inHole
    rw [hh, hn]
    have hnm : y ∉ j.members := fun hmj => hyt (hmemTop y hmj)
    simp [CounterIndex.inRange, hnm, (hS.pos y hyS), htopS y hyS]
  refine ⟨S.erase top, 0, hS.nodup.erase top, fun y hy => ⟨⟨Or.inl (hunk y hy), fun hmj => ?_⟩, by rw [hpend]; simp⟩,
    ?_, ?_⟩
  · have hyt : y ≠ top := fun he => by subst he; exact (List.Nodup.not_mem_erase hS.nodup) hy
    exact hyt (hmemTop y hmj)
  · rw [hcnt]
    rcases hm with ⟨hm, htS⟩ | ⟨hm, htS⟩
    · rw [hm, List.length_erase_of_mem htS]
      have := List.length_pos_of_mem htS
      simp; omega
    · rw [hm, List.erase_of_not_mem htS]; simp
  · have hU0 : ((S.erase top).filter fun x => !w'.exemptB c' x && !c'.server.contains x) = [] := by
      apply ex_filter_eq_nil
      intro y hy
      cases he : w'.exemptB c' y
      · have : y ∈ c'.server := (hag y he).mp (List.mem_of_mem_erase hy)
        simp [this]
      · rfl
    have hS0 : (c'.server.filter fun x => !j.known x && !w'.exemptB c' x && !(S.erase top).contains x) = [] := by
      apply ex_filter_eq_nil
      intro y hy
      cases hk : j.known y
      · cases he : w'.exemptB c' y
        · have hyS : y ∈ S := (hag y he).mpr hy
          have hyt : y ≠ top := by
            intro hyt; subst hyt
            rcases hm with ⟨hm, _⟩ | ⟨_, htS⟩
            · rw [CounterIndex.known_of_mem (by rw [hm]; exact List.mem_singleton_self _)] at hk; cases hk
            · exact htS hyS
          have hmem := (List.mem_erase_of_ne hyt).mpr hyS
          simp [hmem]
        · simp
      · simp
    have hfk : ((S.erase top).filter j.known) = [] := ex_filter_eq_nil (fun y hy => hunk y hy)
    unfold CtChat.errs
    rw [hU0, hS0, hfk]
    simp

/-! ### An equal count confirms -/

theorem len_filter_split (l : List Nat) (p : Nat → Bool) :
    l.length = (l.filter p).length + (l.filter fun x => !p x).length := by
  induction l with
  | nil => rfl
  | cons a t ih =>
    simp only [List.filter_cons, List.length_cons]
    cases p a <;> simp <;> omega

theorem len_filter_mem_comm {l m : List Nat} (hl : l.Nodup) (hm : m.Nodup) :
    (l.filter fun x => m.contains x).length = (m.filter fun x => l.contains x).length := by
  apply List.Perm.length_eq
  rw [List.perm_ext_iff_of_nodup ((List.filter_sublist).nodup hl) ((List.filter_sublist).nodup hm)]
  intro x
  simp only [List.mem_filter, List.contains_iff_mem]
  exact ⟨fun h => ⟨h.2, h.1⟩, fun h => ⟨h.2, h.1⟩⟩

/-- An equal count from snapshot `S` confirms (`setConfirmed true`): `U` is re-chosen as `S`'s known non-members and its
unknown ids, less as many as there are members the snapshot leaves out; every known id where the members and `S`
differ is excused after (no local read pending), and pays for one error or one known id of `U`. -/
theorem countOk_confirm {w w' : CounterWorld} {c c' : CtChat} {i : CounterIndex} {a : Nat} {S : List Nat}
    (hS : Snap w c a S) (hnd : c.server.Nodup) (hinv : i.Inv) (hcount : i.count = S.length)
    (hidx : c'.index = some (i.setConfirmed true)) (hserver : c'.server = c.server) (hpend : c'.pendingReads = [])
    (hexn' : c'.excused.Nodup) (hok' : c'.Ok)
    (hdis : i.holes ≠ [] → ∀ x, i.known x = true → (x ∈ i.members ↔ x ∈ S) ∨ x ∈ c'.excused)
    (hlost : ∀ id, ¬ w'.exempt c' id → c.seenBy id a = false → ¬ w.exempt c id) : c'.CountOk w' := by
  intro j hj _ _
  rw [hidx] at hj; cases hj
  have hinv' := hok' _ hidx
  by_cases hih : i.holes = []
  · refine ⟨[], 0, wit_noHoles hinv' ?_⟩
    rcases (CounterIndex.write_facts i i.count true false false).2.2 with h0 | ⟨h0, _⟩
    · exact h0
    · exact h0.trans hih
  have hdis := hdis hih
  have hwf := CounterIndex.write_facts i i.count true false false
  change (i.setConfirmed true).members = i.members ∧ (i.setConfirmed true).confirmed = true ∧
    ((i.setConfirmed true).holes = [] ∨ ((i.setConfirmed true).holes = i.holes ∧
      (i.setConfirmed true).nonMembers = i.nonMembers ∧
      (i.setConfirmed true).count = max i.count i.members.length)) at hwf
  obtain ⟨hm, _, hrest⟩ := hwf
  rcases hrest with hjh | ⟨hh, hn, hcnt⟩
  · exact ⟨[], 0, wit_noHoles hinv' hjh⟩
  have hkn : ∀ y, (i.setConfirmed true).known y = i.known y := CounterIndex.known_eq hm hn hh
  have hag : ∀ id, w'.exemptB c' id = false → (id ∈ S ↔ id ∈ c'.server) := fun id hne => by
    rw [hserver]; exact hS.agree_of (hlost id (not_exempt_of_exemptB hne))
  have hMnd : i.members.Nodup := hinv.2.2.1.imp Nat.ne_of_lt
  -- the snapshot's parts
  let Dp := S.filter fun x => i.known x && !i.members.contains x
  let Dm := i.members.filter fun x => !S.contains x
  let B := S.filter fun x => !i.known x
  let base := Dp ++ B
  have hDpnd : Dp.Nodup := (List.filter_sublist).nodup hS.nodup
  have hBnd : B.Nodup := (List.filter_sublist).nodup hS.nodup
  have hbase : base.Nodup := by
    rw [List.nodup_append]
    refine ⟨hDpnd, hBnd, fun x hx y hy hxy => ?_⟩
    subst hxy
    have h1 := (List.mem_filter.mp hx).2
    have h2 := (List.mem_filter.mp hy).2
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at h1 h2
    rw [h1.1] at h2; cases h2
  -- every known disagreement is excused after
  have hDpEx : ∀ x ∈ Dp, x ∈ c'.excused := by
    intro x hx
    obtain ⟨hxS, hp⟩ := List.mem_filter.mp hx
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hp
    rcases hdis x hp.1 with h1 | h1
    · exact absurd (List.contains_iff_mem.mpr (h1.mpr hxS)) (by rw [hp.2]; simp)
    · exact h1
  have hDmEx : ∀ x ∈ Dm, x ∈ c'.excused := by
    intro x hx
    obtain ⟨hxM, hp⟩ := List.mem_filter.mp hx
    rcases hdis x (CounterIndex.known_of_mem hxM) with h1 | h1
    · exact absurd (h1.mp hxM) (by simpa using hp)
    · exact h1
  -- the counts
  have hsplitS : S.length = (S.filter fun x => i.members.contains x).length + Dp.length + B.length := by
    show S.length = (S.filter fun x => i.members.contains x).length +
      (S.filter fun x => i.known x && !i.members.contains x).length + (S.filter fun x => !i.known x).length
    have h1 := len_filter_split S i.known
    have h2 := len_filter_split (S.filter i.known) fun x => i.members.contains x
    rw [List.filter_filter, List.filter_filter] at h2
    have e1 : (S.filter fun x => i.members.contains x && i.known x) = S.filter fun x => i.members.contains x := by
      apply List.filter_congr; intro x _
      cases hc : i.members.contains x
      · rfl
      · simp [CounterIndex.known_of_mem (List.contains_iff_mem.mp hc)]
    have e2 : (S.filter fun x => !i.members.contains x && i.known x) =
        S.filter fun x => i.known x && !i.members.contains x := by
      apply List.filter_congr; intro x _; exact Bool.and_comm _ _
    rw [e1, e2] at h2
    omega
  have hsplitM : i.members.length = (i.members.filter fun x => S.contains x).length + Dm.length :=
    len_filter_split i.members fun x => S.contains x
  have hcomm := len_filter_mem_comm hS.nodup hMnd
  have hle : Dm.length ≤ base.length := by
    have := hinv.1
    simp only [base, List.length_append]; omega
  -- the witness
  refine ⟨base.drop Dm.length, 0, (List.drop_sublist _ _).nodup hbase, fun y hy => ⟨⟨?_, ?_⟩, by rw [hpend]; simp⟩,
    ?_, ?_⟩
  · rw [hkn]
    rcases List.mem_append.mp (List.mem_of_mem_drop hy) with h1 | h1
    · exact Or.inr (hDpEx y h1)
    · exact Or.inl (by simpa using (List.mem_filter.mp h1).2)
  · rw [hm]
    rcases List.mem_append.mp (List.mem_of_mem_drop hy) with h1 | h1
    · have := (List.mem_filter.mp h1).2
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at this
      intro hmem; rw [List.contains_iff_mem.mpr hmem] at this; exact absurd this.2 (by simp)
    · intro hmem
      have := (List.mem_filter.mp h1).2
      rw [CounterIndex.known_of_mem hmem] at this; cases this
  · rw [hcnt, hm, List.length_drop]
    simp only [base, List.length_append] at hle ⊢
    have := hinv.1
    omega
  · -- no error in the kept part; the dropped part's unknown ids at most `Dm`'s length
    have hU0 : ((base.drop Dm.length).filter fun x => !w'.exemptB c' x && !c'.server.contains x) = [] := by
      apply ex_filter_eq_nil
      intro y hy
      cases he : w'.exemptB c' y
      · rcases List.mem_append.mp (List.mem_of_mem_drop hy) with h1 | h1
        · rw [exemptB_of_excused (hDpEx y h1)] at he; cases he
        · have : y ∈ c'.server := (hag y he).mp (List.mem_filter.mp h1).1
          simp [this]
      · rfl
    have hSnd : c'.server.Nodup := by rw [hserver]; exact hnd
    have hS1 : (c'.server.filter fun x => !(i.setConfirmed true).known x && !w'.exemptB c' x &&
        !(base.drop Dm.length).contains x).length ≤ (base.take Dm.length).length := by
      apply ex_length_le_of_subset ((List.filter_sublist).nodup hSnd)
      intro y hy
      obtain ⟨hys, hp⟩ := List.mem_filter.mp hy
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hp
      obtain ⟨⟨hk, he⟩, hu⟩ := hp
      rw [hkn] at hk
      have hyS : y ∈ S := (hag y he).mpr hys
      have hyB : y ∈ base := List.mem_append_right _ (List.mem_filter.mpr ⟨hyS, by simp [hk]⟩)
      rw [← List.take_append_drop Dm.length base] at hyB
      rcases List.mem_append.mp hyB with h1 | h1
      · exact h1
      · rw [List.contains_iff_mem.mpr h1] at hu; cases hu
    have hfk : ((base.drop Dm.length).filter (i.setConfirmed true).known).length ≤ Dp.length := by
      have h1 : ((base.drop Dm.length).filter (i.setConfirmed true).known).length ≤
          (base.filter (i.setConfirmed true).known).length := ((List.drop_sublist _ _).filter _).length_le
      have h2 : (B.filter (i.setConfirmed true).known) = [] :=
        ex_filter_eq_nil (fun y hy => by rw [hkn]; simpa using (List.mem_filter.mp hy).2)
      have h3 : (base.filter (i.setConfirmed true).known).length ≤ Dp.length := by
        simp only [base, List.filter_append, h2, List.append_nil]
        exact (List.filter_sublist).length_le
      omega
    have hdisj : (Dp ++ Dm).Nodup := by
      rw [List.nodup_append]
      refine ⟨hDpnd, (List.filter_sublist).nodup hMnd, fun x hx y hy hxy => ?_⟩
      subst hxy
      have h1 := (List.mem_filter.mp hx).2
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at h1
      rw [List.contains_iff_mem.mpr (List.mem_filter.mp hy).1] at h1; exact absurd h1.2 (by simp)
    have hbud : (Dp ++ Dm).length ≤ c'.excused.length := ex_length_le_of_subset hdisj (fun x hx => by
      rcases List.mem_append.mp hx with h | h
      · exact hDpEx x h
      · exact hDmEx x h)
    have htake : (base.take Dm.length).length ≤ Dm.length := by simp only [List.length_take]; exact Nat.min_le_left _ _
    unfold CtChat.errs
    rw [hU0]
    simp only [List.length_append, List.length_nil] at hbud ⊢
    omega

/-! ### The invariant -/

/-- A chat's lowest hole, `(1, 0)` (nothing) without one. -/
def CtChat.hole (c : CtChat) : Nat × Nat := (c.index.bind (·.holes.head?)).getD (1, 0)

theorem holeAt_eq {w : CounterWorld} {k : Key} {c : CtChat} (h : w.chatOf k = some c) : w.holeAt k = c.hole := by
  unfold CounterWorld.holeAt CtChat.hole; rw [h]; rfl

/-- What keeps D5 at a chat besides its witness: its excused ids once; a stored read-all leaves its key unconfirmed,
and with no hole while the index is the zero it stored; at most one hole. -/
structure CtChat.Shape (c : CtChat) : Prop where
  exNodup : c.excused.Nodup
  raConf : ∀ i, c.index = some i → c.readAll ≠ none → i.confirmed = false
  raHoles : ∀ i, c.index = some i → c.readAll = some i.version → i.holes = []
  oneHole : ∀ i, c.index = some i → i.holes.length ≤ 1

/-- What a record claims of its key's lowest hole while the key's version is the one it carries: a fill's, its range
(`fillRange`); a read-all's, none (its index the zero it stored, `(1, 0)`). -/
def CtAnswer.claim : CtAnswer → Option (Key × Option Nat × (Nat × Nat))
  | .fill k lo hi _ _ _ V _ => some (k, V, (lo, hi))
  | .read k v => some (k, some v, (1, 0))
  | .confirm _ => none

/-- Every record's claim holds while its key's version is the one it carries. -/
def CounterWorld.FillsOk (w : CounterWorld) : Prop :=
  ∀ a ∈ w.answered, ∀ k V hl, a.2.claim = some (k, V, hl) → w.versionOf k = V → w.holeAt k = hl

/-- Every claiming record's version at most its key's (the rows' `CtRecOk.ver`, a read-all's `ReadRec`). -/
def CounterWorld.VerOk (w : CounterWorld) : Prop :=
  ∀ a ∈ w.answered, ∀ k V hl, a.2.claim = some (k, V, hl) → VerLe (w.versionOf k) V

/-- Exactness's invariant: D5, every chat's shape, the fills' ranges. -/
structure CountInv (w : CounterWorld) : Prop where
  count : w.CountOk
  shape : ∀ c ∈ w.chats, c.Shape
  fills : w.FillsOk

/-- A chat step that keeps the version and the lowest hole, or moves the version. -/
def HoleStep (c c' : CtChat) : Prop := (c'.version = c.version ∧ c'.hole = c.hole) ∨ VerGt c.version c'.version

theorem HoleStep.refl (c : CtChat) : HoleStep c c := Or.inl ⟨rfl, rfl⟩


/-- The fills' ranges across a move that changes the chats at `k0` by `F` (each chat a `HoleStep`), adding only fill
records whose clause holds. -/
theorem fillsOk_update {w w' : CounterWorld} (h : w.FillsOk) (hverOk : w.VerOk) (k0 : Key) {F : CtChat → CtChat}
    (hF : ∀ c, (F c).key = c.key) (hch : w'.chats = (w.update k0 F).chats)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ ∀ k V hl, a.2.claim = some (k, V, hl) →
      w'.versionOf k = V → w'.holeAt k = hl)
    (hstep : ∀ c ∈ w.chats, c.key = k0 → HoleStep c (F c)) : w'.FillsOk := by
  intro a ha k V hl he hv
  rcases hans a ha with ha' | hnew
  · have hverk := hverOk a ha' k V hl he
    have hc' : w'.chatOf k = (w.update k0 F).chatOf k := chatOf_of_chats hch k
    by_cases hk : k = k0
    · subst hk
      rw [chatOf_update_self w k hF] at hc'
      cases hco : w.chatOf k with
      | none =>
        rw [hco] at hc'
        simp only [Option.map_none] at hc'
        have hv0 : w.versionOf k = V := by
          unfold CounterWorld.versionOf at hv ⊢; rw [hc'] at hv; rw [hco]; exact hv
        exact (by unfold CounterWorld.holeAt; rw [hco, hc'] : w'.holeAt k = w.holeAt k).trans
          (h a ha' k V hl he hv0)
      | some c =>
        rw [hco] at hc'
        have hmem := CounterWorld.chatOf_mem hco
        rcases hstep c hmem.1 hmem.2 with ⟨hve, hho⟩ | hgt
        · have hv0 : w.versionOf k = V := by
            unfold CounterWorld.versionOf at hv ⊢; rw [hc'] at hv; rw [hco]
            simp only [Option.map_some, Option.bind_some] at hv ⊢
            rw [← hve]; exact hv
          rw [← h a ha' k V hl he hv0, holeAt_eq hco, holeAt_eq hc', hho]
        · exfalso
          have hver := hverk
          have hv0 : w.versionOf k = c.version := by unfold CounterWorld.versionOf; rw [hco]; rfl
          have hv1 : w'.versionOf k = (F c).version := by unfold CounterWorld.versionOf; rw [hc']; rfl
          rw [hv0] at hver
          exact VerGt.ne hver hgt (by rw [← hv1]; exact hv)
    · have hsame : w'.chatOf k = w.chatOf k := by rw [hc']; exact chatOf_update_other w hF hk
      have hv0 : w.versionOf k = V := by unfold CounterWorld.versionOf at hv ⊢; rw [hsame] at hv; exact hv
      rw [← h a ha' k V hl he hv0]
      unfold CounterWorld.holeAt; rw [hsame]
  · exact hnew k V hl he hv

/-- The fills' ranges across a move that keeps the chats, adding no record. -/
theorem fillsOk_of_chats {w w' : CounterWorld} (h : w.FillsOk) (hch : w'.chats = w.chats)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered) : w'.FillsOk := by
  intro a ha k V hl he hv
  have hc := chatOf_of_chats hch k
  have hv0 : w.versionOf k = V := by unfold CounterWorld.versionOf at hv ⊢; rw [hc] at hv; exact hv
  rw [← h a (hans a ha) k V hl he hv0]
  unfold CounterWorld.holeAt; rw [hc]

/-- D5 at a chat the move leaves, its pushes kept. -/
theorem CtChat.CountOk.same {w w' : CounterWorld} {c : CtChat} (h : c.CountOk w) (hnd : c.server.Nodup)
    (hpu : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) : c.CountOk w' := by
  refine h.keep rfl id hnd (fun x hx => Or.inl hx) (fun x hx hn => absurd hx hn) (fun x hx => Or.inl ?_)
    (fun x hx => hx) (Nat.le_refl _) (fun x hx => hx)
  unfold CounterWorld.exemptB at hx ⊢
  simp only [Bool.or_eq_true] at hx ⊢
  rcases hx with (h1 | h1) | h1
  · exact Or.inl (Or.inl h1)
  · left; right
    unfold CounterWorld.inFlight at h1 ⊢
    rw [List.contains_iff_mem] at h1 ⊢
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp h1
    have hq' := List.mem_filter.mp hq
    exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨hpu q hq'.1 (by simpa using hq'.2), hq'.2⟩, rfl⟩
  · exact Or.inr h1

/-- A move that keeps the chats and every push, and adds no record. -/
theorem CountInv.of_chats {w w' : CounterWorld} (h : CountInv w) (hnd : ∀ c ∈ w.chats, c.server.Nodup)
    (hch : w'.chats = w.chats)
    (hpu : ∀ q ∈ w.pushes, q ∈ w'.pushes) (hans : ∀ a ∈ w'.answered, a ∈ w.answered) : CountInv w' := by
  refine ⟨fun c hc => ?_, fun c hc => ?_, fillsOk_of_chats h.fills hch hans⟩
  · rw [hch] at hc
    exact (h.count c hc).same (hnd c hc) (fun q hq _ => hpu q hq)
  · rw [hch] at hc; exact h.shape c hc

/-- A move that changes the chats at key `k0` by `F`, keeps every push of another key, and adds only fill records
whose clause holds: `k0`'s chat stepped by `F` (its witness, its shape, a hole step). -/
theorem CountInv.update {w w' : CounterWorld} (h : CountInv w) (hnd : ∀ c ∈ w.chats, c.server.Nodup) (hverOk : w.VerOk)
    (k0 : Key)
    {F : CtChat → CtChat} (hF : ∀ c, (F c).key = c.key) (hch : w'.chats = (w.update k0 F).chats)
    (hpu : ∀ q ∈ w.pushes, q.key ≠ k0 → q ∈ w'.pushes)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ ∀ k V hl, a.2.claim = some (k, V, hl) →
      w'.versionOf k = V → w'.holeAt k = hl)
    (hstep : ∀ c ∈ w.chats, c.key = k0 → (F c).CountOk w' ∧ (F c).Shape ∧ HoleStep c (F c)) : CountInv w' := by
  have hcases : ∀ c' ∈ w'.chats, ∃ c ∈ w.chats, (c.key = k0 ∧ c' = F c) ∨ (c.key ≠ k0 ∧ c' = c) := by
    intro c' hc'
    rw [hch] at hc'
    unfold CounterWorld.update at hc'
    obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
    refine ⟨c, hc, ?_⟩
    split
    · rename_i hk; exact Or.inl ⟨by simpa using hk, rfl⟩
    · rename_i hk; exact Or.inr ⟨by simpa using hk, rfl⟩
  refine ⟨fun c' hc' => ?_, fun c' hc' => ?_,
    fillsOk_update h.fills hverOk k0 hF hch hans (fun c hc hk => (hstep c hc hk).2.2)⟩
  · obtain ⟨c, hc, hcase⟩ := hcases c' hc'
    rcases hcase with ⟨hk, he⟩ | ⟨hk, he⟩
    · rw [he]; exact (hstep c hc hk).1
    · rw [he]; exact (h.count c hc).same (hnd c hc) (fun q hq hqk => hpu q hq (by rw [hqk]; exact hk))
  · obtain ⟨c, hc, hcase⟩ := hcases c' hc'
    rcases hcase with ⟨hk, he⟩ | ⟨hk, he⟩
    · rw [he]; exact (hstep c hc hk).2.1
    · rw [he]; exact h.shape c hc

/-! ### A chat's writes: shapes and hole steps -/

theorem inFlight_eq {w W : CounterWorld} (hW : W.pushes = w.pushes) (k : Key) : W.inFlight k = w.inFlight k := by
  unfold CounterWorld.inFlight; rw [hW]

theorem exemptB_mono {w W : CounterWorld} {c c' : CtChat} (hW : W.pushes = w.pushes) (hk : c'.key = c.key)
    (hex : ∀ x ∈ c.excused, x ∈ c'.excused) (hp : ∀ x ∈ c.pendingReads, x ∈ c'.pendingReads) {x : Nat}
    (h : w.exemptB c x = true) : W.exemptB c' x = true := by
  rw [exemptB_iff] at h ⊢
  rcases h with h | h | h
  · exact Or.inl (hex x h)
  · right; left; rw [hk, inFlight_eq hW]; exact h
  · right; right; exact hp x h

theorem shape_setConfirmed {c c' : CtChat} (hsh : c.Shape) (b : Bool)
    (hidx : c'.index = c.index.map (·.setConfirmed b)) (hra : c'.readAll = c.readAll) (hexn : c'.excused.Nodup)
    (hb : b = true → c.readAll = none) (hraV : ∀ v i, c.readAll = some v → c.index = some i → v ≤ i.version) :
    c'.Shape := by
  refine ⟨hexn, fun j hj hr => ?_, fun j hj hr => ?_, fun j hj => ?_⟩
  · rw [hidx] at hj
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
    have hcf : (i.setConfirmed b).confirmed = b := (CounterIndex.write_facts i i.count b false false).2.1
    rw [hcf]
    cases b
    · rfl
    · exact absurd (hb rfl) (by rw [← hra]; exact hr)
  · rw [hidx] at hj
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
    rw [hra] at hr
    rcases CounterIndex.setConfirmed_cases i b with ⟨hv, _, _, hh⟩ | hv
    · rw [hh]; exact hsh.raHoles i hi (by rw [hr, hv])
    · have := hraV _ i hr hi
      rw [hv] at this; omega
  · rw [hidx] at hj
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
    rcases (CounterIndex.write_facts i i.count b false false).2.2 with h0 | ⟨hh, _⟩
    · show (i.setConfirmed b).holes.length ≤ 1
      have : (i.setConfirmed b).holes = [] := h0
      rw [this]; exact Nat.zero_le _
    · show (i.setConfirmed b).holes.length ≤ 1
      have : (i.setConfirmed b).holes = i.holes := hh
      rw [this]; exact hsh.oneHole i hi

theorem holeStep_setConfirmed {c c' : CtChat} (b : Bool) (hidx : c'.index = c.index.map (·.setConfirmed b)) :
    HoleStep c c' := by
  unfold HoleStep CtChat.version CtChat.hole
  rw [hidx]
  cases hi : c.index with
  | none => exact Or.inl ⟨rfl, rfl⟩
  | some i =>
    simp only [Option.map_some, Option.bind_some]
    rcases CounterIndex.setConfirmed_cases i b with ⟨hv, _, _, hh⟩ | hv
    · left; rw [hv, hh]; exact ⟨rfl, rfl⟩
    · right; exact ⟨_, rfl, fun a ha => by simp at ha; rw [← ha, hv]; omega⟩

theorem shape_resetTo {c' : CtChat} {v top count : Nat} {ids : List Nat}
    (hidx : c'.index = some (CounterIndex.resetFrom v top count true ids)) (hra : c'.readAll = none)
    (hexn : c'.excused.Nodup)
    (hshape : (CounterIndex.resetFrom v top count true ids).holes = [] ∨
      (CounterIndex.resetFrom v top count true ids).holes = [(1, top)]) : c'.Shape := by
  refine ⟨hexn, fun j _ hr => absurd hra hr, fun j _ hr => (by rw [hra] at hr; cases hr), fun j hj => ?_⟩
  rw [hidx] at hj; cases hj
  rcases hshape with h | h <;> rw [h] <;> simp

theorem holeStep_resetFrom {c c' : CtChat} {top count : Nat} {ids : List Nat}
    (hidx : c'.index = some (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top count true ids)) :
    HoleStep c c' := by
  right
  refine ⟨_, by unfold CtChat.version; rw [hidx]; rfl, fun a ha => ?_⟩
  unfold CtChat.version at ha
  cases hi : c.index with
  | none => rw [hi] at ha; cases ha
  | some i =>
    rw [hi] at ha; simp at ha
    show a < (CounterIndex.resetFrom i.version top count true ids).version
    rw [← ha]; exact CounterIndex.resetFrom_ver_gt _ _ _ _ _

/-! ### A page's write -/

/-- `writePage`'s write at its key's chat, before `changeChat`'s excuses. -/
def wpG (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) (c : CtChat) : CtChat :=
  match c.index with
  | some i =>
    if !(top == 0 && 0 < count) && !c.pending && i.count == count then
      { c.writeAnswer .page count top tc a with
        excused := excuseAll (c.writeAnswer .page count top tc a).excused ((w.inFlight k).filter i.known) }
    else c.writeAnswer .page count top tc a
  | none => c.writeAnswer .page count top tc a

/-- `writePage`'s write at its key's chat, `changeChat`'s excuses included. -/
def wpF (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) (c : CtChat) : CtChat :=
  { wpG w k count top tc a c with
    excused := excuseAll (wpG w k count top tc a c).excused (w.uncovered c (wpG w k count top tc a c)) }

theorem writePage_chats (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) :
    (w.writePage k count top tc a).chats = (w.update k (wpF w k count top tc a)).chats := rfl

theorem writePage_pushes (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) :
    (w.writePage k count top tc a).pushes = w.pushes := rfl

theorem writePage_answered (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) :
    (w.writePage k count top tc a).answered = w.answered := rfl

theorem wpF_key (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) (c : CtChat) :
    (wpF w k count top tc a c).key = c.key := by
  unfold wpF wpG; split <;> (try split) <;> exact (keeps_writeAnswer c .page count top tc a).key

/-- A page's write: nothing (a count with no top), an unconfirm (something pending), an equal count's confirmation
with the known ids in flight excused, or a reset. -/
theorem wpG_cases (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) (c : CtChat) :
    wpG w k count top tc a c = c ∨
    (c.pending = true ∧ wpG w k count top tc a c = c.withIndex (·.setConfirmed false)) ∨
    (c.pending = false ∧ ¬(top = 0 ∧ 0 < count) ∧ ∃ i, c.index = some i ∧ i.count = count ∧
      wpG w k count top tc a c = { c.withIndex (·.setConfirmed true) with
        excused := excuseAll c.excused ((w.inFlight k).filter i.known) }) ∨
    (c.pending = false ∧ ¬(top = 0 ∧ 0 < count) ∧ wpG w k count top tc a c = c.resetTo count top tc a) := by
  by_cases hz : (top == 0 && 0 < count) = true
  · left
    unfold wpG CtChat.writeAnswer
    split <;> simp [hz]
  · have hz' : ¬(top = 0 ∧ 0 < count) := fun ⟨h1, h2⟩ => hz (by simp [h1, h2])
    have hzf : (top == 0 && 0 < count) = false := by simpa using hz
    by_cases hp : c.pending = true
    · right; left
      refine ⟨hp, ?_⟩
      unfold wpG CtChat.writeAnswer
      split <;> simp [hzf, hp]
    · have hp' : c.pending = false := by simpa using hp
      cases hi : c.index with
      | none =>
        right; right; right
        refine ⟨hp', hz', ?_⟩
        unfold wpG CtChat.writeAnswer
        simp [hi, hzf, hp']
      | some i =>
        by_cases hc : i.count = count
        · right; right; left
          refine ⟨hp', hz', i, rfl, hc, ?_⟩
          unfold wpG CtChat.writeAnswer
          simp [hi, hzf, hp', hc, CtChat.withIndex]
        · right; right; right
          refine ⟨hp', hz', ?_⟩
          unfold wpG CtChat.writeAnswer
          simp [hi, hzf, hp', hc]

theorem ex_pending_false {c : CtChat} (hp : c.pending = false) : c.pendingReads = [] ∧ c.readAll = none := by
  unfold CtChat.pending at hp
  simp only [Bool.or_eq_false_iff, Bool.not_eq_false', List.isEmpty_iff, Option.isSome_eq_false_iff,
    Option.isNone_iff_eq_none] at hp
  exact hp

theorem wpG_parts (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) (c : CtChat) :
    (wpG w k count top tc a c).key = c.key ∧ (wpG w k count top tc a c).server = c.server ∧
    (wpG w k count top tc a c).pendingReads = c.pendingReads ∧ (wpG w k count top tc a c).readAll = c.readAll := by
  have hk := keeps_writeAnswer c .page count top tc a
  unfold wpG
  split
  · split
    · exact ⟨hk.key, hk.server, hk.reads, hk.readAll⟩
    · exact ⟨hk.key, hk.server, hk.reads, hk.readAll⟩
  · exact ⟨hk.key, hk.server, hk.reads, hk.readAll⟩

/-- A page's write at its key's chat from snapshot `S` answered at `a` (its count, its top, the top counted as `S` has
it), the snapshot the server's and its known ids the index's (but the exempt ones) where nothing is pending: D5, the
chat's shape and a hole step. -/
theorem wpF_step {w W : CounterWorld} {c : CtChat} {k : Key} {S : List Nat} {top a : Nat}
    (h : c.CountOk w) (hsh : c.Shape) (hok : c.Ok) (hso : c.ServerOk)
    (hsnap : c.pending = false → Snap w c a S) (htopS : ∀ id ∈ S, id ≤ top)
    (hdis : c.pending = false → ∀ i, c.index = some i → i.holes ≠ [] → ∀ x, i.known x = true →
      (x ∈ i.members ↔ x ∈ S) ∨ x ∈ c.excused ∨ x ∈ c.pendingReads ∨ x ∈ w.inFlight c.key)
    (hraV : ∀ v i, c.readAll = some v → c.index = some i → v ≤ i.version) (hW : W.pushes = w.pushes)
    (hck : c.key = k) :
    (wpF w k S.length top (S.contains top) a c).CountOk W ∧ (wpF w k S.length top (S.contains top) a c).Shape ∧
      HoleStep c (wpF w k S.length top (S.contains top) a c) := by
  obtain ⟨hgk, hgs, hgp, hgr⟩ := wpG_parts w k S.length top (S.contains top) a c
  have hkey : (wpF w k S.length top (S.contains top) a c).key = c.key := hgk
  have hsrv : (wpF w k S.length top (S.contains top) a c).server = c.server := hgs
  have hpr0 : (wpF w k S.length top (S.contains top) a c).pendingReads = c.pendingReads := hgp
  have hra0 : (wpF w k S.length top (S.contains top) a c).readAll = c.readAll := hgr
  have hidxG : (wpF w k S.length top (S.contains top) a c).index = (wpG w k S.length top (S.contains top) a c).index :=
    rfl
  have hexG : ∀ x ∈ (wpG w k S.length top (S.contains top) a c).excused,
      x ∈ (wpF w k S.length top (S.contains top) a c).excused := fun x hx => mem_excuseAll hx
  have hndG : (wpG w k S.length top (S.contains top) a c).excused.Nodup →
      (wpF w k S.length top (S.contains top) a c).excused.Nodup := excuseAll_nodup
  rcases wpG_cases w k S.length top (S.contains top) a c with he | ⟨hp, he⟩ | ⟨hp, hz, i, hi, hcnt, he⟩ | ⟨hp, hz, he⟩
  · -- nothing written: more excused
    rw [he] at hidxG hexG hndG
    refine ⟨h.keep hidxG (fun hr => by rw [← hra0]; exact hr) (by rw [hsrv]; exact hso.1)
        (fun x hx => Or.inl (by rw [hsrv] at hx; exact hx)) (fun x hx hn => absurd (by rw [hsrv]; exact hx) hn)
        (fun x hx => Or.inl (exemptB_mono (c := c) hW hkey hexG (fun y hy => by rw [hpr0]; exact hy) hx))
        hexG (ex_length_le_of_subset hsh.exNodup hexG) (fun x hx => by rw [hpr0] at hx; exact hx),
      ⟨hndG hsh.exNodup, fun j hj hr => hsh.raConf j (by rw [← hidxG]; exact hj) (by rw [← hra0]; exact hr),
        fun j hj hr => hsh.raHoles j (by rw [← hidxG]; exact hj) (by rw [← hra0]; exact hr),
        fun j hj => hsh.oneHole j (by rw [← hidxG]; exact hj)⟩,
      Or.inl ⟨by unfold CtChat.version; rw [hidxG], by unfold CtChat.hole; rw [hidxG]⟩⟩
  · -- something pending: unconfirmed
    rw [he] at hidxG hexG hndG
    have hidx : (wpF w k S.length top (S.contains top) a c).index = c.index.map (·.setConfirmed false) := hidxG
    refine ⟨fun j hj hc _ => ?_, shape_setConfirmed hsh false hidx hra0 (hndG hsh.exNodup)
      (fun h => by cases h) hraV, holeStep_setConfirmed false hidx⟩
    rw [hidx] at hj
    obtain ⟨i, _, rfl⟩ := Option.map_eq_some_iff.mp hj
    have hcf : (i.setConfirmed false).confirmed = false := (CounterIndex.write_facts i i.count false false false).2.1
    rw [hcf] at hc; cases hc
  · -- an equal count: confirmed
    rw [he] at hidxG hexG hndG
    obtain ⟨hpr, hra⟩ := ex_pending_false hp
    have hinv := hok i hi
    have hidx : (wpF w k S.length top (S.contains top) a c).index = c.index.map (·.setConfirmed true) := hidxG
    have hidx' : (wpF w k S.length top (S.contains top) a c).index = some (i.setConfirmed true) := by
      rw [hidx, hi]; rfl
    have hexs : ∀ x ∈ c.excused, x ∈ (wpF w k S.length top (S.contains top) a c).excused :=
      fun x hx => hexG x (mem_excuseAll hx)
    have hnd' := hndG (excuseAll_nodup hsh.exNodup)
    refine ⟨countOk_confirm (hsnap hp) hso.1 hinv (by rw [hcnt]) hidx' hsrv (by rw [hpr0]; exact hpr) hnd'
      (CtChat.ok_of_index_map hidx (fun j hj => CounterIndex.setConfirmed_inv hj true) hok)
      (fun hih x hk => ?_) (fun id hne hs hex => ?_),
      shape_setConfirmed hsh true hidx hra0 hnd' (fun _ => hra) hraV, holeStep_setConfirmed true hidx⟩
    · rcases hdis hp i hi hih x hk with h1 | h1 | h1 | h1
      · exact Or.inl h1
      · exact Or.inr (hexs x h1)
      · rw [hpr] at h1; cases h1
      · right; apply hexG; apply mem_excuseAll_ids
        rw [hck] at h1
        exact List.mem_filter.mpr ⟨h1, hk⟩
    · apply hne
      rw [← exemptB_iff] at hex ⊢
      exact exemptB_mono (c := c) hW hkey hexs (fun y hy => by rw [hpr] at hy; cases hy) hex
  · -- a reset
    rw [he] at hidxG hexG hndG
    obtain ⟨hpr, hra⟩ := ex_pending_false hp
    have hidx : (wpF w k S.length top (S.contains top) a c).index =
        some (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top S.length true
          (if S.contains top then [top] else [])) := hidxG
    have hS := hsnap hp
    have hz0 : top = 0 → S.length = 0 := fun h0 => by
      rcases Nat.eq_zero_or_pos S.length with h1 | h1
      · exact h1
      · exact absurd ⟨h0, h1⟩ hz
    have hshape : (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top S.length true
        (if S.contains top then [top] else [])).holes = [] ∨
        (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top S.length true
          (if S.contains top then [top] else [])).holes = [(1, top)] := by
      by_cases htc : S.contains top = true
      · simp only [htc, ite_true]
        exact (CounterIndex.resetFrom_top _ top S.length (hS.pos top (List.contains_iff_mem.mp htc))).2.2.2
      · have htc' : S.contains top = false := by simpa using htc
        simp only [htc', Bool.false_eq_true, ite_false]
        exact (CounterIndex.resetFrom_none _ top S.length hz0).2.2.2
    have hnd' := hndG ((List.filter_sublist).nodup hsh.exNodup)
    refine ⟨countOk_resetTo hS htopS hsrv hso.1 hidx hz0 (fun id hne hs hex => ?_) (by rw [hpr0]; exact hpr)
        (CtChat.ok_of_index (c := c.resetTo S.length top (S.contains top) a) hidx (CtChat.resetTo_ok c _ _ _ _)),
      shape_resetTo hidx (by rw [hra0]; exact hra) hnd' hshape, holeStep_resetFrom hidx⟩
    apply hne
    rcases hex with h1 | h1 | h1
    · left; apply hexG; exact List.mem_filter.mpr ⟨h1, by simp [hs]⟩
    · right; left; rw [hkey, inFlight_eq hW]; exact h1
    · rw [hpr] at h1; cases h1

/-! ### A confirmation's commit -/

/-- `c`'s known ids agree with snapshot `S` but for the exempt ones, while its index has a hole. -/
def DisH (w : CounterWorld) (c : CtChat) (S : List Nat) : Prop :=
  ∀ i, c.index = some i → i.holes ≠ [] → ∀ x, i.known x = true →
    (x ∈ i.members ↔ x ∈ S) ∨ x ∈ c.excused ∨ x ∈ c.pendingReads ∨ x ∈ w.inFlight c.key

/-- Every stored read-all at most its key's index version (`CtRA`'s). -/
def RAVer (w : CounterWorld) : Prop :=
  ∀ c ∈ w.chats, ∀ v, c.readAll = some v → ∃ i, c.index = some i ∧ v ≤ i.version

theorem RAVer.at {w : CounterWorld} (h : RAVer w) {c : CtChat} (hc : c ∈ w.chats) :
    ∀ v i, c.readAll = some v → c.index = some i → v ≤ i.version := by
  intro v i hr hi
  obtain ⟨j, hj, hle⟩ := h c hc v hr
  rw [hi] at hj; cases hj; exact hle

theorem wpF_more (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (a : Nat) (c : CtChat) :
    (wpF w k count top tc a c).top = c.top ∧ (wpF w k count top tc a c).lastEvent = c.lastEvent ∧
    c.IdxGrow (wpF w k count top tc a c) ∧
    (∀ x ∈ c.excused, x ∉ (wpF w k count top tc a c).excused → x ∉ (c.writeAnswer .page count top tc a).excused) := by
  have hk := keeps_writeAnswer c .page count top tc a
  have hev : (c.writeAnswer .page count top tc a).lastEvent = c.lastEvent := by
    unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
    split
    · rfl
    · split
      · rfl
      · split
        · split <;> rfl
        · rfl
  have hg := CtChat.IdxGrow.writeAnswer c .page count top tc a
  unfold wpF wpG
  split
  · split
    · exact ⟨hk.top, hev, fun i hi => hg i hi, fun x _ hn hm => hn (mem_excuseAll (mem_excuseAll hm))⟩
    · exact ⟨hk.top, hev, fun i hi => hg i hi, fun x _ hn hm => hn (mem_excuseAll hm)⟩
  · exact ⟨hk.top, hev, fun i hi => hg i hi, fun x _ hn hm => hn (mem_excuseAll hm)⟩

/-- The agreement of known ids with `S` carried across the key's own write from `S`. -/
theorem disH_wpF {w W : CounterWorld} {c : CtChat} {k : Key} {S : List Nat} {top a : Nat} (hd : DisH w c S)
    (hp : c.pending = false) (hS : Snap w c a S) (htopS : ∀ id ∈ S, id ≤ top) (hW : W.pushes = w.pushes) :
    DisH W (wpF w k S.length top (S.contains top) a c) S := by
  obtain ⟨hgk, _, hgp, _⟩ := wpG_parts w k S.length top (S.contains top) a c
  have hkey : (wpF w k S.length top (S.contains top) a c).key = c.key := hgk
  have hpr0 : (wpF w k S.length top (S.contains top) a c).pendingReads = c.pendingReads := hgp
  have hidxG : (wpF w k S.length top (S.contains top) a c).index = (wpG w k S.length top (S.contains top) a c).index :=
    rfl
  have hexG : ∀ x ∈ (wpG w k S.length top (S.contains top) a c).excused,
      x ∈ (wpF w k S.length top (S.contains top) a c).excused := fun x hx => mem_excuseAll hx
  have hcarry : ∀ x, ((x ∈ c.excused → x ∈ (wpF w k S.length top (S.contains top) a c).excused)) →
      (x ∈ c.excused ∨ x ∈ c.pendingReads ∨ x ∈ w.inFlight c.key) →
      x ∈ (wpF w k S.length top (S.contains top) a c).excused ∨
        x ∈ (wpF w k S.length top (S.contains top) a c).pendingReads ∨
        x ∈ W.inFlight (wpF w k S.length top (S.contains top) a c).key := by
    intro x hx h
    rcases h with h | h | h
    · exact Or.inl (hx h)
    · exact Or.inr (Or.inl (by rw [hpr0]; exact h))
    · exact Or.inr (Or.inr (by rw [hkey, inFlight_eq hW]; exact h))
  rcases wpG_cases w k S.length top (S.contains top) a c with he | ⟨hp', _⟩ | ⟨_, _, i, hi, _, he⟩ | ⟨_, hz, he⟩
  · rw [he] at hidxG hexG
    intro j hj hh x hk
    rw [hidxG] at hj
    rcases hd j hj hh x hk with h1 | h1
    · exact Or.inl h1
    · exact Or.inr (hcarry x (hexG x) h1)
  · rw [hp] at hp'; cases hp'
  · rw [he] at hidxG hexG
    intro j hj hh x hk
    have hj' : j = i.setConfirmed true := by rw [hidxG] at hj; simp [CtChat.withIndex, hi] at hj; exact hj.symm
    subst hj'
    obtain ⟨hm, _, hrest⟩ := CounterIndex.write_facts i i.count true false false
    rcases hrest with h0 | ⟨hh', hn', _⟩
    · exact absurd h0 hh
    · have hkn := CounterIndex.known_eq hm hn' hh' x
      rcases hd i hi (by rw [← hh']; exact hh) x (by rw [← hkn]; exact hk) with h1 | h1
      · left; have : (i.setConfirmed true).members = i.members := hm
        rw [this]; exact h1
      · exact Or.inr (hcarry x (fun hx => hexG x (mem_excuseAll hx)) h1)
  · rw [he] at hidxG
    intro j hj hh x hk
    rw [hidxG] at hj
    have hj' : CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top S.length true
        (if S.contains top then [top] else []) = j := Option.some.inj hj
    have hz0 : top = 0 → S.length = 0 := fun h0 => by
      rcases Nat.eq_zero_or_pos S.length with h1 | h1
      · exact h1
      · exact absurd ⟨h0, h1⟩ hz
    have hst : ((j.members = [top] ∧ top ∈ S) ∨ (j.members = [] ∧ top ∉ S)) ∧ j.nonMembers = [] ∧
        (j.holes = [] ∨ j.holes = [(1, top)]) := by
      rw [← hj']
      by_cases htc : S.contains top = true
      · have htS : top ∈ S := List.contains_iff_mem.mp htc
        simp only [htc, ite_true]
        obtain ⟨hm, hn, _, hh⟩ := CounterIndex.resetFrom_top _ top S.length (hS.pos top htS)
        exact ⟨Or.inl ⟨hm, htS⟩, hn, hh⟩
      · have htc' : S.contains top = false := by simpa using htc
        simp only [htc', Bool.false_eq_true, ite_false]
        obtain ⟨hm, hn, _, hh⟩ := CounterIndex.resetFrom_none _ top S.length hz0
        exact ⟨Or.inr ⟨hm, fun htS => by rw [List.contains_iff_mem.mpr htS] at htc'; cases htc'⟩, hn, hh⟩
    obtain ⟨hm, hn, hh2⟩ := hst
    have hh1 : j.holes = [(1, top)] := hh2.resolve_left hh
    left
    rcases hm with ⟨hm, htS⟩ | ⟨hm, htS⟩
    · rw [hm, List.mem_singleton]
      constructor
      · intro hx; rw [hx]; exact htS
      · intro hxS
        refine Classical.byContradiction fun hxt => ?_
        unfold CounterIndex.known CounterIndex.inHole at hk
        rw [hh1, hn, hm] at hk
        have h1 := hS.pos x hxS
        have h2 := htopS x hxS
        simp [CounterIndex.inRange, h1, h2, hxt] at hk
    · rw [hm]
      constructor
      · intro hx; cases hx
      · intro hxS
        unfold CounterIndex.known CounterIndex.inHole at hk
        rw [hh1, hn, hm] at hk
        have h1 := hS.pos x hxS
        have h2 := htopS x hxS
        simp [CounterIndex.inRange, h1, h2] at hk

theorem CountInv.committed {w : CounterWorld} (h : CountInv w) (t : Token) (r : CommitResult) :
    CountInv (w.committed t r) :=
  ⟨fun c hc => h.count c hc, fun c hc => h.shape c hc, fun a ha => h.fills a ha⟩

/-- Every fill record's version at most its key's, across a move that changes the chats at `k0` by `F`, growing its
index version, and adds no fill record. -/
theorem verOk_update {w w' : CounterWorld} (h : w.VerOk) (k0 : Key) {F : CtChat → CtChat}
    (hF : ∀ c, (F c).key = c.key) (hch : w'.chats = (w.update k0 F).chats) (hg : ∀ c : CtChat, c.IdxGrow (F c))
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ ∀ k V hl, a.2.claim = some (k, V, hl) →
      VerLe (w'.versionOf k) V) : w'.VerOk := by
  intro a ha k V hl he
  rcases hans a ha with ha' | hnew
  · have hv := h a ha' k V hl he
    have hc' : w'.chatOf k = (w.update k0 F).chatOf k := chatOf_of_chats hch k
    by_cases hk : k = k0
    · subst hk
      rw [chatOf_update_self w k hF] at hc'
      refine hv.grow ?_
      unfold CounterWorld.versionOf
      rw [hc']
      cases hco : w.chatOf k with
      | none => exact Or.inl rfl
      | some c =>
        simp only [Option.map_some, Option.bind_some, CtChat.version]
        cases hci : c.index with
        | none => exact Or.inl rfl
        | some i =>
          obtain ⟨i', hi', hle⟩ := hg c i hci
          right; exact ⟨i.version, i'.version, rfl, by rw [hi']; rfl, hle⟩
    · have hsame : w'.chatOf k = w.chatOf k := by rw [hc']; exact chatOf_update_other w hF hk
      unfold CounterWorld.versionOf; rw [hsame]; exact hv
  · exact hnew k V hl he

/-- A confirmation's commit: its unraced rows written in turn as pages from their snapshots (a key's rows one row), each
row's snapshot and known ids' agreement carried across the writes before it. -/
theorem CountInv.commitConfirm {w : CounterWorld} (h : CountInv w) (hkeys : (w.chats.map (·.key)).Nodup)
    (hsrv : ∀ c ∈ w.chats, c.ServerOk) (hok : CtChatsOk w.chats) (hverOk : w.VerOk) (hra : RAVer w)
    (t : Token) (rows : List CtRow) (hstat : (CtAnswer.confirm rows).Static)
    (hsnap : ∀ r ∈ rows, w.versionOf r.key = r.version → ∀ c, w.chatOf r.key = some c → c.pending = false →
      Snap w c r.answeredAt r.seen ∧ DisH w c r.seen) :
    CountInv (w.commitConfirm t rows) := by
  obtain ⟨hst, huniq⟩ := hstat
  unfold CounterWorld.commitConfirm
  dsimp only
  apply CountInv.committed
  refine (foldl_inv (fun acc : CounterWorld => CountInv acc ∧ acc.pushes = w.pushes ∧ acc.answered = w.answered ∧
      (acc.chats.map (·.key)).Nodup ∧ (∀ c ∈ acc.chats, c.ServerOk) ∧ CtChatsOk acc.chats ∧ acc.VerOk ∧ RAVer acc ∧
      ∀ r ∈ rows, w.versionOf r.key = r.version → ∀ c, acc.chatOf r.key = some c → c.pending = false →
        Snap acc c r.answeredAt r.seen ∧ DisH acc c r.seen) _ rows (fun acc r0 hr0 hacc => ?_) w
      ⟨h, rfl, rfl, hkeys, hsrv, hok, hverOk, hra, hsnap⟩).1
  obtain ⟨hci, hpu, hans, hka, hso, hoka, hvo, hrav, hsn⟩ := hacc
  split
  · exact ⟨hci, hpu, hans, hka, hso, hoka, hvo, hrav, hsn⟩
  · rename_i hnr
    have hv0 : w.versionOf r0.key = r0.version := by
      refine Classical.byContradiction fun hne => hnr ?_
      refine List.contains_iff_mem.mpr (List.mem_map.mpr ⟨r0, List.mem_filter.mpr ⟨hr0, ?_⟩, rfl⟩)
      simpa using hne
    obtain ⟨hc0, htc0, htop0⟩ := hst r0 hr0
    rw [hc0, htc0]
    have hch := writePage_chats acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt
    have hFk := wpF_key acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt
    have hW := writePage_pushes acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt
    have hA := writePage_answered acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt
    -- every chat of the result: the write of `r0`'s, or kept
    have hcases : ∀ c' ∈ (acc.writePage r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt).chats,
        ∃ c ∈ acc.chats, (c.key = r0.key ∧
          c' = wpF acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c) ∨
          (c.key ≠ r0.key ∧ c' = c) := by
      intro c' hc'
      rw [hch] at hc'
      unfold CounterWorld.update at hc'
      obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
      refine ⟨c, hc, ?_⟩
      split
      · rename_i hk; exact Or.inl ⟨by simpa using hk, rfl⟩
      · rename_i hk; exact Or.inr ⟨by simpa using hk, rfl⟩
    refine ⟨CountInv.update hci (fun c hc => (hso c hc).1) hvo r0.key hFk hch (fun q hq _ => by rw [hW]; exact hq)
        (fun a ha => Or.inl (by rw [hA] at ha; rw [hans] at ha ⊢; exact ha)) (fun c hc hck => ?_),
      by rw [hW, hpu], by rw [hA, hans], ?_, fun c' hc' => ?_,
      CounterWorld.writePage_ok hoka _ _ _ _ _, verOk_update hvo r0.key hFk hch (fun c => (wpF_more _ _ _ _ _ _ c).2.2.1)
        (fun a ha => Or.inl (by rw [hA] at ha; exact ha)), fun c' hc' v hr => ?_, fun r hr hv c' hc' hp' => ?_⟩
    · -- the write's step
      have h0 : acc.chatOf r0.key = some c := by rw [← hck]; exact CounterWorld.chatOf_of_mem hka hc
      exact wpF_step (hci.count c hc) (hci.shape c hc) (hoka c hc) (hso c hc)
        (fun hp => (hsn r0 hr0 hv0 c h0 hp).1) htop0 (fun hp => (hsn r0 hr0 hv0 c h0 hp).2)
        (RAVer.at hrav hc) hW hck
    · -- keys
      rw [hch]; unfold CounterWorld.update; rw [List.map_map]
      have : ((·.key) ∘ fun c => if c.key == r0.key then
          wpF acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c else c) =
          (·.key : CtChat → Key) := by
        funext c; simp only [Function.comp]; split
        · exact hFk c
        · rfl
      rw [this]; exact hka
    · -- the servers within their tops
      obtain ⟨c, hc, hcase⟩ := hcases c' hc'
      rcases hcase with ⟨_, he⟩ | ⟨_, he⟩
      · rw [he]
        obtain ⟨_, hgs, _, _⟩ := wpG_parts acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c
        have htop := (wpF_more acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c).1
        unfold CtChat.ServerOk
        refine ⟨?_, ?_⟩
        · show (wpG acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c).server.Nodup
          rw [hgs]; exact (hso c hc).1
        · intro id hid
          have hid' : id ∈ c.server := by
            have : (wpF acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c).server =
              c.server := hgs
            rw [this] at hid; exact hid
          rw [htop]; exact (hso c hc).2 id hid'
      · rw [he]; exact hso c hc
    · -- the stored read-alls at most their index versions
      obtain ⟨c, hc, hcase⟩ := hcases c' hc'
      rcases hcase with ⟨_, he⟩ | ⟨_, he⟩
      · rw [he] at hr ⊢
        obtain ⟨_, _, _, hgr⟩ := wpG_parts acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c
        have hr' : c.readAll = some v := by
          have : (wpF acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c).readAll =
            c.readAll := hgr
          rw [this] at hr; exact hr
        obtain ⟨i, hci0, hle⟩ := hrav c hc v hr'
        obtain ⟨j', hj', hle'⟩ :=
          (wpF_more acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt c).2.2.1 i hci0
        exact ⟨j', hj', Nat.le_trans hle hle'⟩
      · rw [he] at hr ⊢; exact hrav c hc v hr
    · -- the rows' snapshots and agreement carried
      rw [chatOf_of_chats hch] at hc'
      by_cases hkr : r.key = r0.key
      · have hrr : r = r0 := huniq r hr r0 hr0 hkr
        subst hrr
        rw [chatOf_update_self acc r.key hFk] at hc'
        cases hco : acc.chatOf r.key with
        | none => rw [hco] at hc'; cases hc'
        | some c =>
          rw [hco] at hc'; cases hc'
          obtain ⟨hgk, hgs, hgp, _⟩ := wpG_parts acc r.key r.seen.length r.top (r.seen.contains r.top) r.answeredAt c
          obtain ⟨_, hge, _, hgx⟩ := wpF_more acc r.key r.seen.length r.top (r.seen.contains r.top) r.answeredAt c
          have hpc : c.pending = false := by
            unfold CtChat.pending at hp' ⊢
            have h1 : (wpF acc r.key r.seen.length r.top (r.seen.contains r.top) r.answeredAt c).pendingReads =
              c.pendingReads := hgp
            have h2 := (wpG_parts acc r.key r.seen.length r.top (r.seen.contains r.top) r.answeredAt c).2.2.2
            have h2' : (wpF acc r.key r.seen.length r.top (r.seen.contains r.top) r.answeredAt c).readAll =
              c.readAll := h2
            rw [h1, h2'] at hp'; exact hp'
          obtain ⟨hS, hD⟩ := hsn r hr hv c hco hpc
          exact ⟨hS.carry hgk hgs hge hgp (fun x hx hn => writeAnswer_excused c .page _ _ _ _ x hx (hgx x hx hn))
              (fun q hq _ => by rw [hW]; exact hq),
            disH_wpF hD hpc hS htop0 hW⟩
      · rw [chatOf_update_other acc hFk hkr] at hc'
        obtain ⟨hS, hD⟩ := hsn r hr hv c' hc' hp'
        refine ⟨hS.carry rfl rfl rfl rfl (fun x hx hn => absurd hx hn) (fun q hq _ => by rw [hW]; exact hq),
          fun i hi hh x hk => ?_⟩
        rcases hD i hi hh x hk with h1 | h1 | h1 | h1
        · exact Or.inl h1
        · exact Or.inr (Or.inl h1)
        · exact Or.inr (Or.inr (Or.inl h1))
        · exact Or.inr (Or.inr (Or.inr (by rw [inFlight_eq hW]; exact h1)))

/-! ### Index maps: shapes and hole steps -/

/-- An index map that never confirms, keeps or drops the holes, and keeps the version with the holes or moves it. -/
structure IdxMap (g : CounterIndex → CounterIndex) : Prop where
  conf : ∀ i, (g i).confirmed = true → i.confirmed = true
  holes : ∀ i, (g i).holes = i.holes ∨ (g i).holes = []
  ver : ∀ i, ((g i).version = i.version ∧ (g i).holes = i.holes) ∨ i.version < (g i).version

theorem shape_map {c c' : CtChat} {g : CounterIndex → CounterIndex} (hsh : c.Shape) (hg : IdxMap g)
    (hidx : c'.index = c.index.map g) (hra : c'.readAll = c.readAll) (hexn : c'.excused.Nodup)
    (hraV : ∀ v i, c.readAll = some v → c.index = some i → v ≤ i.version) : c'.Shape := by
  refine ⟨hexn, fun j hj hr => ?_, fun j hj hr => ?_, fun j hj => ?_⟩
  · rw [hidx] at hj
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
    cases hc : (g i).confirmed
    · rfl
    · have := hg.conf i hc
      rw [hsh.raConf i hi (by rw [← hra]; exact hr)] at this
      cases this
  · rw [hidx] at hj
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
    rw [hra] at hr
    rcases hg.ver i with ⟨hv, hh⟩ | hv
    · rw [hh]; exact hsh.raHoles i hi (by rw [hr, hv])
    · have := hraV _ i hr hi; omega
  · rw [hidx] at hj
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
    rcases hg.holes i with h | h <;> rw [h]
    · exact hsh.oneHole i hi
    · exact Nat.zero_le _

theorem holeStep_map {c c' : CtChat} {g : CounterIndex → CounterIndex} (hg : IdxMap g)
    (hidx : c'.index = c.index.map g) : HoleStep c c' := by
  unfold HoleStep CtChat.version CtChat.hole
  rw [hidx]
  cases hi : c.index with
  | none => exact Or.inl ⟨rfl, rfl⟩
  | some i =>
    simp only [Option.map_some, Option.bind_some]
    rcases hg.ver i with ⟨hv, hh⟩ | hv
    · left; rw [hv, hh]; exact ⟨rfl, rfl⟩
    · right; exact ⟨_, rfl, fun a ha => by simp at ha; rw [← ha]; exact hv⟩

theorem idxMap_pushIdx (p : CtPush) : IdxMap (pushIdx p) := by
  refine ⟨fun i h => pushIdx_confirmed h, fun i => ?_, fun i => ?_⟩
  · obtain ⟨k, x, kind, seq⟩ := p
    cases kind with
    | member => exact CounterIndex.setMemberWith_holes _ _ _ _ _ _
    | seen => exact CounterIndex.setMemberWith_holes _ _ _ _ _ _
    | deleted =>
      simp only [pushIdx]
      unfold CounterIndex.delete
      split
      · exact CounterIndex.write_holes _ _ _ _ _
      · split
        · exact Or.inl rfl
        · split
          · exact Or.inl rfl
          · split <;> exact CounterIndex.write_holes _ _ _ _ _
  · rcases pushIdx_cases p i with hv | ⟨_, hh, _, hv, _, _⟩
    · right; rw [hv]; omega
    · left; exact ⟨hv, hh⟩

theorem idxMap_setConfirmedFalse : IdxMap (·.setConfirmed false) := by
  refine ⟨fun i h => ?_, fun i => CounterIndex.write_holes _ _ _ _ _, fun i => ?_⟩
  · have : (i.setConfirmed false).confirmed = false := (CounterIndex.write_facts i i.count false false false).2.1
    rw [this] at h; cases h
  · rcases CounterIndex.setConfirmed_cases i false with ⟨hv, _, _, hh⟩ | hv
    · left; exact ⟨hv, hh⟩
    · right; rw [hv]; omega

theorem idxMap_touch : IdxMap CounterIndex.touch :=
  ⟨fun _ h => h, fun _ => Or.inl rfl, fun i => Or.inr (Nat.lt_succ_self _)⟩

theorem IdxMap.comp {f g : CounterIndex → CounterIndex} (hf : IdxMap f) (hg : IdxMap g) : IdxMap (fun i => g (f i)) := by
  refine ⟨fun i h => hf.conf i (hg.conf (f i) h), fun i => ?_, fun i => ?_⟩
  · rcases hg.holes (f i) with h1 | h1
    · rcases hf.holes i with h2 | h2
      · left; rw [h1, h2]
      · right; rw [h1, h2]
    · right; exact h1
  · rcases hf.ver i with ⟨h1, h2⟩ | h1 <;> rcases hg.ver (f i) with ⟨h3, h4⟩ | h3
    · left; exact ⟨by rw [h3, h1], by rw [h4, h2]⟩
    · right; omega
    · right; omega
    · right; omega

/-- A kept-out push's step (`CtChat.keptStep`): unconfirmed, the version moved, then a `seen` push's. -/
theorem idxMap_keptStep (p : CtPush) : IdxMap (CtChat.keptStep p) :=
  (idxMap_setConfirmedFalse.comp idxMap_touch).comp (idxMap_pushIdx { p with kind := .seen })

/-- A membership taken by an unconfirmed index leaves it unconfirmed. -/
theorem setMember_unconfirmed {i : CounterIndex} (h : i.confirmed = false) (id : Nat) (b : Bool) :
    (i.setMember id b).confirmed = false := by
  unfold CounterIndex.setMember CounterIndex.setMemberWith
  split <;> (try split) <;> first | exact h | (rw [(CounterIndex.write_facts _ _ _ _ _).2.1]; simp [h])

theorem keptStep_confirmed (p : CtPush) (i : CounterIndex) : (CtChat.keptStep p i).confirmed = false :=
  setMember_unconfirmed (by unfold CounterIndex.touch; exact (CounterIndex.write_facts _ _ false false false).2.1) _ _

/-- A push's index step at `c`: a kept-out push's (`CtChat.keptStep`), otherwise its kind's (`pushIdx`). -/
def pStep (c : CtChat) (p : CtPush) : CounterIndex → CounterIndex :=
  if CounterWorld.keptOut c p then CtChat.keptStep p else pushIdx p

theorem applyPush_pStep (c : CtChat) (p : CtPush) :
    CounterWorld.applyPush c p = (CtChat.applyPushPre c p).withIndex (pStep c p) := by
  unfold pStep
  cases hk : CounterWorld.keptOut c p
  · simp only [Bool.false_eq_true, if_false]; exact applyPush_pushIdx c p hk
  · simp only [if_true]; exact applyPush_kept c p hk

theorem idxMap_pStep (c : CtChat) (p : CtPush) : IdxMap (pStep c p) := by
  unfold pStep; split
  · exact idxMap_keptStep p
  · exact idxMap_pushIdx p

/-! ### Moves at one chat -/

/-- A push applied at its key's chat, `changeChat`'s excuses included (`W` the world it is applied in). -/
def pF (W : CounterWorld) (p : CtPush) (c : CtChat) : CtChat :=
  { CounterWorld.applyPush c p with
    excused := excuseAll (CounterWorld.applyPush c p).excused (W.uncovered c (CounterWorld.applyPush c p)) }

theorem push_chats (W : CounterWorld) (p : CtPush) :
    (W.changeChat p.key (CounterWorld.applyPush · p)).chats = (W.update p.key (pF W p)).chats := rfl

theorem applyPushPre_nodup {c : CtChat} (h : c.excused.Nodup) (p : CtPush) : (CtChat.applyPushPre c p).excused.Nodup := by
  unfold CtChat.applyPushPre; split
  · exact excuseAll_nodup h
  · exact h

theorem pF_parts (W : CounterWorld) (p : CtPush) (c : CtChat) :
    (pF W p c).key = c.key ∧ (pF W p c).server = c.server ∧ (pF W p c).pendingReads = c.pendingReads ∧
    (pF W p c).readAll = c.readAll ∧ (pF W p c).index = c.index.map (pStep c p) ∧
    (∀ x ∈ (CtChat.applyPushPre c p).excused, x ∈ (pF W p c).excused) ∧
    (c.excused.Nodup → (pF W p c).excused.Nodup) := by
  obtain ⟨hk1, hs1, _, _, hi1, hr1, _⟩ := CtChat.applyPushPre_parts c p
  have he := applyPush_pStep c p
  unfold pF
  rw [he]
  exact ⟨hk1, hs1, hr1, applyPushPre_readAll c p, by show ((CtChat.applyPushPre c p).index.map (pStep c p)) = _; rw [hi1],
    fun x hx => mem_excuseAll hx, fun h => excuseAll_nodup (applyPushPre_nodup h p)⟩

theorem pushIdx_inv {i : CounterIndex} (h : i.Inv) (p : CtPush) : (pushIdx p i).Inv := by
  obtain ⟨k0, x0, kind0, seq0⟩ := p
  cases kind0 with
  | member => exact CounterIndex.setMember_inv h _ _
  | seen => exact CounterIndex.setMember_inv h _ _
  | deleted => exact CounterIndex.delete_inv h _

/-- A push applied at its key's chat (the push gone from flight, true of the chat): D5, the shape, a hole step. -/
theorem pF_step {w w' W : CounterWorld} {i0 : Nat} {p : CtPush} (hp : w.pushes[i0]? = some p)
    (hw' : w'.pushes = w.pushes.eraseIdx i0) {c : CtChat} (hck : c.key = p.key) (h : c.CountOk w) (hsh : c.Shape)
    (hok : c.Ok) (hso : c.ServerOk) (htr : c.PushTruthAt p) (hev : (c.lastEvent.map (·.1)).Nodup)
    (hraV : ∀ v i, c.readAll = some v → c.index = some i → v ≤ i.version) :
    (pF W p c).CountOk w' ∧ (pF W p c).Shape ∧ HoleStep c (pF W p c) := by
  obtain ⟨hk, hs, hpr, hra, hidx, hpre, hnd⟩ := pF_parts W p c
  obtain ⟨_, _, _, _, _, _, hx1⟩ := CtChat.applyPushPre_parts c p
  have hex : ∀ x ∈ c.excused, x ∈ (pF W p c).excused := fun x hx => hpre x (hx1 x hx)
  refine ⟨fun j hj hcj hrj => ?_, shape_map hsh (idxMap_pStep c p) hidx hra (hnd hsh.exNodup) hraV,
    holeStep_map (idxMap_pStep c p) hidx⟩
  rw [hidx] at hj
  obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
  cases hkept : CounterWorld.keptOut c p
  case true =>
    -- A kept-out push unconfirms: nothing to witness.
    simp only [pStep, hkept, if_true, keptStep_confirmed] at hcj
    cases hcj
  simp only [pStep, hkept, Bool.false_eq_true, if_false] at hcj ⊢
  obtain ⟨U, e, hw⟩ := h i hi (pushIdx_confirmed hcj) (by rw [← hra]; exact hrj)
  have f : StepFrame w w' c (pF W p c) p.id := by
    refine ⟨hso.1, hs, fun y hy => Or.inl (by rw [hpr] at hy; exact hy), hex,
      ex_length_le_of_subset hsh.exNodup hex, fun y hy he => ?_⟩
    rw [exemptB_iff] at he ⊢
    rcases he with h1 | h1 | h1
    · exact Or.inl (hex y h1)
    · right; left
      unfold CounterWorld.inFlight at h1 ⊢
      obtain ⟨q, hq, rfl⟩ := List.mem_map.mp h1
      have hq' := List.mem_filter.mp hq
      have hqp : q ≠ p := fun he => hy (by rw [he])
      exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨by rw [hw']; exact ct_mem_eraseIdx_of_ne hq'.1 hp hqp,
        by rw [hk]; exact hq'.2⟩, rfl⟩
    · right; right; rw [hpr]; exact h1
  have htruth : p.id ∈ c.server → p.kind = .member ∨ p.id ∈ (pF W p c).excused := by
    intro hsrv
    by_cases hpre' : (c.index.isNone || CounterWorld.staleFor c p) = true
    · right; apply hpre
      unfold CtChat.applyPushPre; rw [if_pos hpre']
      exact mem_excuseAll_ids (List.mem_singleton_self _)
    · have hns : CounterWorld.staleFor c p = false := by
        cases hst : CounterWorld.staleFor c p
        · rfl
        · exact absurd (by simp [hst]) hpre'
      exact Or.inl ((push_truth_now htr hev hns).mp hsrv)
  exact wit_pushIdx p f hpr (hok i hi) (pushIdx_inv (hok i hi) p) hcj htruth hw

/-! ### Facts the invariant reads from the others -/

theorem verOk_of {w : CounterWorld} (hrows : RowsInv w) (hag : AgreeInv w) : w.VerOk := by
  intro a ha k V hl he
  rcases hans : a.2 with rows | ⟨k', lo, hi, page, n, at', V', seen⟩ | ⟨k', v⟩
  · rw [hans] at he; cases he
  · rw [hans] at he
    simp only [CtAnswer.claim, Option.some.injEq, Prod.mk.injEq] at he
    obtain ⟨rfl, rfl, _⟩ := he
    exact (hrows.recs a ha (k', V', at', seen) (by rw [hans]; simp [CtAnswer.snaps])).ver
  · rw [hans] at he
    simp only [CtAnswer.claim, Option.some.injEq, Prod.mk.injEq] at he
    obtain ⟨rfl, rfl, _⟩ := he
    obtain ⟨⟨i, hi, hle⟩, _⟩ := hag.reads a ha k' v hans
    right; exact ⟨v, i, rfl, by rw [versionOf_eq_idxVer]; exact hi, hle⟩

theorem raVer_of {w : CounterWorld} (hra : CtRA w) (hk : (w.chats.map (·.key)).Nodup) : RAVer w := by
  intro c hc v hr
  have h0 : w.chatOf c.key = some c := CounterWorld.chatOf_of_mem hk hc
  obtain ⟨i', hi', hle⟩ := hra.stored c.key v (by unfold CounterWorld.readAllOf; rw [h0]; exact hr)
  unfold CounterWorld.idxVer at hi'
  rw [h0] at hi'
  simp only [Option.bind_some] at hi'
  cases hci : c.index with
  | none => rw [hci] at hi'; cases hi'
  | some i =>
    rw [hci] at hi'; simp at hi'
    exact ⟨i, rfl, by rw [hi']; exact hle⟩

theorem hole_noHoles {c : CtChat} {i : CounterIndex} (hi : c.index = some i) (hinv : i.Inv) (h : c.hole = (1, 0)) :
    i.holes = [] := by
  unfold CtChat.hole at h
  rw [hi] at h
  simp only [Option.bind_some] at h
  cases hh : i.holes with
  | nil => rfl
  | cons x t =>
    rw [hh] at h
    simp at h
    have := hinv.2.2.2.2.2.1 x (by rw [hh]; exact List.mem_cons_self)
    rw [h] at this; omega

/-! ### Keeping D5 across a touch -/

/-- D5 kept by a change of a chat that keeps its index or touches it, as `keep`. -/
theorem CtChat.CountOk.keepT {w w' : CounterWorld} {c c' : CtChat} (h : c.CountOk w)
    (hidx : c'.index = c.index ∨ c'.index = c.index.map CounterIndex.touch)
    (hra : c'.readAll = none → c.readAll = none) (hnd : c'.server.Nodup)
    (hS1 : ∀ x ∈ c'.server, x ∈ c.server ∨ w'.exemptB c' x = true)
    (hS2 : ∀ x ∈ c.server, x ∉ c'.server → w'.exemptB c' x = true ∨ x ∈ c.pendingReads)
    (hexm : ∀ x, w.exemptB c x = true → w'.exemptB c' x = true ∨ (x ∈ c.pendingReads ∧ x ∉ c'.server))
    (hex : ∀ x ∈ c.excused, x ∈ c'.excused) (hexl : c.excused.length ≤ c'.excused.length)
    (hpend : ∀ x ∈ c'.pendingReads, x ∈ c.pendingReads) : c'.CountOk w' := by
  have h0 : ({ c' with index := c.index } : CtChat).CountOk w' :=
    h.keep rfl hra hnd hS1 hS2 hexm hex hexl hpend
  rcases hidx with he | he
  · intro j hj hc hr
    exact h0 j (by rw [← he]; exact hj) hc hr
  · intro j hj hc hr
    rw [he] at hj
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hj
    exact h0 i hi hc hr

/-! ### Moves -/

/-- A local read acknowledged: the read's id leaves the local reads and the server, the index touched. -/
theorem CountInv.ack {w : CounterWorld} (h : CountInv w) (hb : CtBase w) (hraV : RAVer w) (hverOk : w.VerOk)
    {k : Key} {id : Nat} {c0 : CtChat} (h0 : w.chatOf k = some c0) (hid : id ∈ c0.pendingReads) :
    CountInv { (w.update k fun c => { (c.touch [id] w.seq).withIndex CounterIndex.touch with
      pendingReads := c.pendingReads.erase id, server := c.server.erase id }) with seq := w.seq + 1 } := by
  refine CountInv.update (F := fun c => { (c.touch [id] w.seq).withIndex CounterIndex.touch with
      pendingReads := c.pendingReads.erase id, server := c.server.erase id })
    h (fun c hc => (hb.server c hc).1) hverOk k (fun c => rfl) rfl (fun q hq _ => hq)
    (fun a ha => Or.inl ha) (fun c hc hck => ?_)
  have hc0 : c = c0 := CounterWorld.chatOf_unique hb.keys hc hck h0
  subst hc0
  have hso := hb.server c hc
  have hidx : ({ (c.touch [id] w.seq).withIndex CounterIndex.touch with
      pendingReads := c.pendingReads.erase id, server := c.server.erase id } : CtChat).index =
      c.index.map CounterIndex.touch := rfl
  refine ⟨(h.count c hc).keepT (Or.inr hidx) (fun h => h) (hso.1.erase id) (fun x hx => Or.inl (List.mem_of_mem_erase hx))
      (fun x hx hn => ?_) (fun x hx => ?_) (fun x hx => hx) (Nat.le_refl _) (fun x hx => List.mem_of_mem_erase hx),
    shape_map (h.shape c hc) idxMap_touch hidx rfl (h.shape c hc).exNodup (RAVer.at hraV hc),
    holeStep_map idxMap_touch hidx⟩
  · right
    by_cases hxi : x = id
    · rw [hxi]; exact hid
    · exact absurd ((List.mem_erase_of_ne hxi).mpr hx) hn
  · rw [exemptB_iff] at hx
    rcases hx with h1 | h1 | h1
    · left; rw [exemptB_iff]; exact Or.inl h1
    · left; rw [exemptB_iff]; exact Or.inr (Or.inl h1)
    · by_cases hxi : x = id
      · subst hxi; right; exact ⟨h1, List.Nodup.not_mem_erase hso.1⟩
      · left; rw [exemptB_iff]; exact Or.inr (Or.inr ((List.mem_erase_of_ne hxi).mpr h1))

/-- An event's change of its key's chat. -/
def evF (w : CounterWorld) (x : Nat) (d : Bool) (srv : List Nat → List Nat) (c : CtChat) : CtChat :=
  { (c.touch [x] w.seq) with
    server := srv c.server
    top := max c.top x
    excused := if d then c.excused else excuseAll c.excused [x] }

theorem event_chats (w : CounterWorld) (k : Key) (x : Nat) (kind : PushKind) (d : Bool) (srv : List Nat → List Nat) :
    (w.event k x kind d srv).chats = (w.update k (evF w x d srv)).chats := by
  cases d <;> rfl

theorem event_answered (w : CounterWorld) (k : Key) (x : Nat) (kind : PushKind) (d : Bool) (srv : List Nat → List Nat) :
    (w.event k x kind d srv).answered = w.answered := by
  unfold CounterWorld.event; dsimp only; split <;> rfl

theorem event_pushes (w : CounterWorld) (k : Key) (x : Nat) (kind : PushKind) (d : Bool) (srv : List Nat → List Nat) :
    ∀ q ∈ w.pushes, q ∈ (w.event k x kind d srv).pushes := by
  intro q hq
  unfold CounterWorld.event; dsimp only; split
  · exact List.mem_append_left _ hq
  · exact hq

theorem event_exempt_x (w : CounterWorld) (k : Key) (x : Nat) (kind : PushKind) (d : Bool) (srv : List Nat → List Nat)
    {c : CtChat} (hck : c.key = k) : (w.event k x kind d srv).exemptB (evF w x d srv c) x = true := by
  rw [exemptB_iff]
  cases d
  · left; show x ∈ (if false = true then c.excused else excuseAll c.excused [x])
    simp only [Bool.false_eq_true, ite_false]; exact mem_excuseAll_ids (List.mem_singleton_self _)
  · right; left
    show x ∈ (w.event k x kind true srv).inFlight c.key
    unfold CounterWorld.event CounterWorld.inFlight; dsimp only
    rw [if_pos rfl]
    exact List.mem_map.mpr ⟨_, List.mem_filter.mpr ⟨List.mem_append_right _ (List.mem_singleton_self _),
      by simp [hck]⟩, rfl⟩

theorem evF_excused (w : CounterWorld) (x : Nat) (d : Bool) (srv : List Nat → List Nat) (c : CtChat) :
    ∀ y ∈ c.excused, y ∈ (evF w x d srv c).excused := by
  intro y hy; unfold evF; cases d
  · exact mem_excuseAll hy
  · exact hy

theorem evF_nodup (w : CounterWorld) (x : Nat) (d : Bool) (srv : List Nat → List Nat) {c : CtChat}
    (h : c.excused.Nodup) : (evF w x d srv c).excused.Nodup := by
  unfold evF; cases d
  · exact excuseAll_nodup h
  · exact h

/-- A server event on id `x` of key `k`, delivered as a push or lost: D5 kept (the id exempt after). -/
theorem CountInv.event {w : CounterWorld} {k : Key} {x : Nat} {kind : PushKind} {d : Bool}
    {srv : List Nat → List Nat} (h : CountInv w) (hb : CtBase w) (hb' : CtBase (w.event k x kind d srv))
    (hverOk : w.VerOk) (hsrv : ∀ s y, y ≠ x → (y ∈ srv s ↔ y ∈ s)) : CountInv (w.event k x kind d srv) := by
  refine CountInv.update (F := evF w x d srv) h (fun c hc => (hb.server c hc).1) hverOk k (fun c => rfl)
    (event_chats w k x kind d srv)
    (fun q hq _ => event_pushes w k x kind d srv q hq) (fun a ha => Or.inl (by rw [event_answered] at ha; exact ha))
    (fun c hc hck => ?_)
  have hmem : evF w x d srv c ∈ (w.event k x kind d srv).chats := by
    rw [event_chats]; unfold CounterWorld.update
    exact List.mem_map.mpr ⟨c, hc, by simp [hck]⟩
  have hnd' := (hb'.server _ hmem).1
  have hxe := event_exempt_x w k x kind d srv hck
  have hex := evF_excused w x d srv c
  refine ⟨(h.count c hc).keep rfl (fun h => h) hnd' (fun y hy => ?_) (fun y hy hn => ?_) (fun y hy => Or.inl ?_)
      hex (ex_length_le_of_subset (h.shape c hc).exNodup hex) (fun y hy => hy),
    ⟨evF_nodup w x d srv (h.shape c hc).exNodup, (h.shape c hc).raConf, (h.shape c hc).raHoles,
      (h.shape c hc).oneHole⟩, HoleStep.refl _⟩
  · by_cases hyx : y = x
    · subst hyx; exact Or.inr hxe
    · exact Or.inl ((hsrv _ y hyx).mp hy)
  · by_cases hyx : y = x
    · subst hyx; exact Or.inl hxe
    · exact absurd ((hsrv _ y hyx).mpr hy) hn
  · rw [exemptB_iff] at hy ⊢
    rcases hy with h1 | h1 | h1
    · exact Or.inl (hex y h1)
    · right; left
      unfold CounterWorld.inFlight at h1 ⊢
      obtain ⟨q, hq, rfl⟩ := List.mem_map.mp h1
      exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨event_pushes w k x kind d srv q (List.mem_filter.mp hq).1,
        (List.mem_filter.mp hq).2⟩, rfl⟩
    · exact Or.inr (Or.inr h1)

/-- A push lost: its id excused. -/
theorem CountInv.lose {w : CounterWorld} {i0 : Nat} {p : CtPush} (h : CountInv w) (hb : CtBase w) (hverOk : w.VerOk)
    (hp : w.pushes[i0]? = some p) :
    CountInv (({ w with pushes := w.pushes.eraseIdx i0 } : CounterWorld).update p.key
      fun c => { c with excused := excuseAll c.excused [p.id] }) := by
  refine CountInv.update (F := fun c => { c with excused := excuseAll c.excused [p.id] }) h
    (fun c hc => (hb.server c hc).1) hverOk p.key (fun c => rfl) rfl
    (fun q hq hqk => ct_mem_eraseIdx_of_ne hq hp (fun he => hqk (by rw [he]))) (fun a ha => Or.inl ha)
    (fun c hc hck => ?_)
  have hex : ∀ y ∈ c.excused, y ∈ ({ c with excused := excuseAll c.excused [p.id] } : CtChat).excused :=
    fun y hy => mem_excuseAll hy
  refine ⟨(h.count c hc).keep rfl (fun h => h) (hb.server c hc).1 (fun y hy => Or.inl hy)
      (fun y hy hn => absurd hy hn) (fun y hy => Or.inl ?_) hex (ex_length_le_of_subset (h.shape c hc).exNodup hex)
      (fun y hy => hy),
    ⟨excuseAll_nodup (h.shape c hc).exNodup, (h.shape c hc).raConf, (h.shape c hc).raHoles,
      (h.shape c hc).oneHole⟩, HoleStep.refl _⟩
  rw [exemptB_iff] at hy ⊢
  rcases hy with h1 | h1 | h1
  · exact Or.inl (hex y h1)
  · unfold CounterWorld.inFlight at h1
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp h1
    by_cases hqp : q = p
    · left; subst hqp; exact mem_excuseAll_ids (List.mem_singleton_self _)
    · right; left
      unfold CounterWorld.inFlight
      exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨ct_mem_eraseIdx_of_ne (List.mem_filter.mp hq).1 hp hqp,
        (List.mem_filter.mp hq).2⟩, rfl⟩
  · exact Or.inr (Or.inr h1)

/-- A push applied at its key. -/
theorem CountInv.push {w : CounterWorld} {i0 : Nat} {p : CtPush} (h : CountInv w) (hb : CtBase w) (hok : CtChatsOk w.chats)
    (hraV : RAVer w) (hverOk : w.VerOk) (hp : w.pushes[i0]? = some p) :
    CountInv (({ w with pushes := w.pushes.eraseIdx i0 } : CounterWorld).changeChat p.key (CounterWorld.applyPush · p)) := by
  have hpm : p ∈ w.pushes := List.mem_of_getElem? hp
  obtain ⟨c0, h0, htr⟩ := hb.pushes p hpm
  refine CountInv.update h (fun c hc => (hb.server c hc).1) hverOk p.key (F := pF ({ w with pushes := w.pushes.eraseIdx i0 } : CounterWorld) p)
    (fun c => (pF_parts _ p c).1) (push_chats _ p)
    (fun q hq hqk => ct_mem_eraseIdx_of_ne hq hp (fun he => hqk (by rw [he]))) (fun a ha => Or.inl ha)
    (fun c hc hck => ?_)
  have hc0 : c = c0 := CounterWorld.chatOf_unique hb.keys hc hck h0
  subst hc0
  exact pF_step hp rfl hck (h.count c hc) (h.shape c hc) (hok c hc) (hb.server c hc) htr (hb.events c hc).1
    (RAVer.at hraV hc)

/-- A local read's change of its key's chat, before `changeChat`'s excuses. -/
def rlG (id : Nat) (c : CtChat) : CtChat :=
  { (c.withIndex (·.setMember id false)) with pendingReads := c.pendingReads ++ [id] }

def rlF (w : CounterWorld) (id : Nat) (c : CtChat) : CtChat :=
  { (rlG id c) with excused := excuseAll (rlG id c).excused (w.uncovered c (rlG id c)) }

theorem readLocal_chats (w : CounterWorld) (k : Key) (id : Nat) :
    (w.changeChat k (rlG id)).chats = (w.update k (rlF w id)).chats := rfl

/-- A local read of a member: it leaves the members, read locally. -/
theorem CountInv.readLocal {w : CounterWorld} {k : Key} {id : Nat} {c0 : CtChat} {i0 : CounterIndex}
    (h : CountInv w) (hb : CtBase w) (hok : CtChatsOk w.chats) (hraV : RAVer w) (hverOk : w.VerOk)
    (h0 : w.chatOf k = some c0) (hi0 : c0.index = some i0) (hm0 : id ∈ i0.members) :
    CountInv (w.changeChat k (rlG id)) := by
  refine CountInv.update (F := rlF w id) h (fun c hc => (hb.server c hc).1) hverOk k (fun c => rfl)
    (readLocal_chats w k id) (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_)
  have hc0 : c = c0 := CounterWorld.chatOf_unique hb.keys hc hck h0
  subst hc0
  have hidx : (rlF w id c).index = c.index.map (pushIdx ⟨k, id, .seen, 0⟩) := rfl
  have hex : ∀ y ∈ c.excused, y ∈ (rlF w id c).excused := fun y hy => mem_excuseAll hy
  have hsh := h.shape c hc
  refine ⟨fun j hj hcj hrj => ?_, shape_map hsh (idxMap_pushIdx _) hidx rfl (excuseAll_nodup hsh.exNodup) (RAVer.at hraV hc),
    holeStep_map (idxMap_pushIdx _) hidx⟩
  rw [hidx, hi0] at hj
  simp only [Option.map_some, Option.some.injEq] at hj
  subst hj
  have hinv := hok c hc i0 hi0
  have hinv' : (i0.setMember id false).Inv := CounterIndex.setMember_inv hinv _ _
  have hp : i0.prior id = .member := by
    unfold CounterIndex.prior; rw [if_pos (List.contains_iff_mem.mpr hm0)]
  have he : i0.setMember id false = (i0.removeMember id).write (i0.count - 1) i0.confirmed true false := by
    simp only [CounterIndex.setMember, CounterIndex.setMemberWith, hp, List.contains_nil, Bool.false_eq_true, ite_false]
  show ∃ U e, (rlF w id c).Wit (w.changeChat k (rlG id)) (pushIdx ⟨k, id, .seen, 0⟩ i0) U e
  show ∃ U e, (rlF w id c).Wit (w.changeChat k (rlG id)) (i0.setMember id false) U e
  change (i0.setMember id false).confirmed = true at hcj
  rw [he] at hcj hinv' ⊢
  obtain ⟨hm, hcf, hrest⟩ := CounterIndex.write_facts (i0.removeMember id) (i0.count - 1) i0.confirmed true false
  rcases hrest with hh | ⟨hh', hn', hcnt⟩
  · exact ⟨[], 0, wit_noHoles hinv' hh⟩
  · obtain ⟨U, e, hw⟩ := h.count c hc i0 hi0 (by rw [hcf] at hcj; exact hcj) hrj
    have f : StepFrame w (w.changeChat k (rlG id)) c (rlF w id c) id := by
      refine ⟨(hb.server c hc).1, rfl, fun y hy => ?_, hex, ex_length_le_of_subset hsh.exNodup hex, fun y _ he' => ?_⟩
      · have : y ∈ c.pendingReads ++ [id] := hy
        rcases List.mem_append.mp this with h1 | h1
        · exact Or.inl h1
        · exact Or.inr (List.mem_singleton.mp h1)
      · rw [exemptB_iff] at he' ⊢
        rcases he' with h1 | h1 | h1
        · exact Or.inl (hex y h1)
        · exact Or.inr (Or.inl h1)
        · exact Or.inr (Or.inr (show y ∈ c.pendingReads ++ [id] from List.mem_append_left _ h1))
    refine ⟨U, e, wit_removeMember f hm0 hinv hm hh' hn' ?_ (fun _ => ?_) hw⟩
    · rw [hcnt]
      show max (i0.count - 1) (i0.members.erase id).length = i0.count - 1
      rw [List.length_erase_of_mem hm0]; have := hinv.1; omega
    · rw [exemptB_iff]; right; right
      show id ∈ c.pendingReads ++ [id]
      exact List.mem_append_right _ (List.mem_singleton_self _)

/-- A local read-all's zero of its key's index. -/
def raZ (c : CtChat) : CounterIndex :=
  match c.index with
  | some i => i.zeroed
  | none => CounterIndex.resetFrom 0 0 0 false []

def raF (c : CtChat) : CtChat :=
  { c with index := some (raZ c), readAll := some (raZ c).version, cleared := c.cleared && c.index == some (raZ c) }

theorem readAllLocal_chats (w : CounterWorld) (k : Key) :
    (w.update k fun c =>
      let zero := match c.index with
        | some i => i.zeroed
        | none => CounterIndex.resetFrom 0 0 0 false []
      { c with index := some zero, readAll := some zero.version, cleared := c.cleared && c.index == some zero }).chats =
    (w.update k raF).chats := rfl

theorem CounterIndex.resetFrom_zero (v : Nat) :
    (CounterIndex.resetFrom v 0 0 false []).confirmed = false ∧ (CounterIndex.resetFrom v 0 0 false []).holes = [] := by
  unfold CounterIndex.resetFrom CounterIndex.finish CounterIndex.write CounterIndex.bump
  simp

theorem raZ_facts (c : CtChat) : (raZ c).confirmed = false ∧ (raZ c).holes = [] := by
  unfold raZ
  split
  · rename_i i _
    unfold CounterIndex.zeroed
    split
    · rename_i hz
      simp only [Bool.and_eq_true, beq_iff_eq, List.isEmpty_iff, Bool.not_eq_true'] at hz
      exact ⟨hz.2, hz.1.2⟩
    · exact CounterIndex.resetFrom_zero _
  · exact CounterIndex.resetFrom_zero _

/-- A local read-all: its key zeroed with the read-all stored. -/
theorem CountInv.readAllLocal {w : CounterWorld} (h : CountInv w) (hb : CtBase w) (hverOk : w.VerOk) (k : Key) :
    CountInv (w.update k raF) := by
  refine CountInv.update (F := raF) h (fun c hc => (hb.server c hc).1) hverOk k (fun c => rfl) rfl
    (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc _ => ?_)
  obtain ⟨hcf, hh⟩ := raZ_facts c
  refine ⟨fun j hj _ hr => (by cases hr), ⟨(h.shape c hc).exNodup, fun j hj _ => ?_, fun j hj _ => ?_,
    fun j hj => ?_⟩, ?_⟩
  · simp only [raF, Option.some.injEq] at hj; subst hj; exact hcf
  · simp only [raF, Option.some.injEq] at hj; subst hj; exact hh
  · simp only [raF, Option.some.injEq] at hj; subst hj; rw [hh]; exact Nat.zero_le _
  · unfold HoleStep
    cases hci : c.index with
    | none => right; exact ⟨_, rfl, fun a ha => by unfold CtChat.version at ha; rw [hci] at ha; cases ha⟩
    | some i =>
      have hz : raZ c = i.zeroed := by unfold raZ; rw [hci]
      unfold CounterIndex.zeroed at hz
      split at hz
      · left
        refine ⟨by unfold CtChat.version; simp [raF, hz, hci], ?_⟩
        unfold CtChat.hole; simp [raF, hz, hci]
      · right
        refine ⟨_, rfl, fun a ha => ?_⟩
        unfold CtChat.version at ha; rw [hci] at ha; simp at ha
        show a < (raZ c).version
        rw [hz, ← ha]; exact CounterIndex.resetFrom_ver_gt _ _ _ _ _

/-- A move that keeps the chats and the pushes and adds only records whose claims hold. -/
theorem CountInv.addRecord {w w' : CounterWorld} (h : CountInv w) (hnd : ∀ c ∈ w.chats, c.server.Nodup)
    (hch : w'.chats = w.chats) (hpu : w'.pushes = w.pushes)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ ∀ k V hl, a.2.claim = some (k, V, hl) → w'.versionOf k = V →
      w'.holeAt k = hl) : CountInv w' := by
  refine ⟨fun c hc => ?_, fun c hc => ?_, fun a ha k V hl he hv => ?_⟩
  · rw [hch] at hc; exact (h.count c hc).same (hnd c hc) (fun q hq _ => by rw [hpu]; exact hq)
  · rw [hch] at hc; exact h.shape c hc
  · rcases hans a ha with ha' | hnew
    · have hc := chatOf_of_chats hch k
      have hv0 : w.versionOf k = V := by unfold CounterWorld.versionOf at hv ⊢; rw [hc] at hv; exact hv
      rw [← h.fills a ha' k V hl he hv0]
      unfold CounterWorld.holeAt; rw [hc]
    · exact hnew k V hl he hv

/-- A read-all's answer at its key's chat: the server cleared, the members and member pushes excused. -/
def arF (w : CounterWorld) (k : Key) (c : CtChat) : CtChat :=
  { (c.touch c.server w.seq) with
    server := []
    excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ w.memberPushes k)
    cleared := true }

/-- The server answers a request: a confirmation's or a fill's record joins (a fill's range the key's hole at the
send); a read-all's clears its key's server (a read-all stored there) and its record claims the zero's no hole. -/
theorem CountInv.answer {w : CounterWorld} (h : CountInv w) (hkeys : (w.chats.map (·.key)).Nodup)
    (hsrv : ∀ c ∈ w.chats, c.ServerOk) (hverOk : w.VerOk) (hraV : RAVer w)
    (r : Token × Request × List (Key × Option Nat))
    (hraq : ∀ k v, r.2.1 = .readAll k v → ∃ v', w.readAllOf k = some v' ∧ v ≤ v') : CountInv (w.answerRequest r) := by
  have hnd : ∀ c ∈ w.chats, c.server.Nodup := fun c hc => (hsrv c hc).1
  obtain ⟨t, req, vs⟩ := r
  cases req with
  | confirm keys =>
    refine h.addRecord hnd rfl rfl (fun a ha => ?_)
    rcases List.mem_append.mp ha with ha | ha
    · exact Or.inl ha
    · right; intro k V hl he; rw [List.mem_singleton.mp ha] at he; cases he
  | fill k lo hi =>
    refine h.addRecord hnd rfl rfl (fun a ha => ?_)
    rcases List.mem_append.mp ha with ha | ha
    · exact Or.inl ha
    · right; intro k' V hl he hv
      rw [List.mem_singleton.mp ha] at he
      simp only [CtAnswer.claim, Option.some.injEq, Prod.mk.injEq] at he
      obtain ⟨rfl, rfl, rfl⟩ := he
      have hv' : w.versionOf k = CounterWorld.sentVersion vs k := hv
      show w.holeAt k = ((w.fillRange k lo hi (CounterWorld.sentVersion vs k)).1,
        (w.fillRange k lo hi (CounterWorld.sentVersion vs k)).2)
      rw [fillRange_eq, hv']; simp
  | readAll k v =>
    obtain ⟨v', hv', hle⟩ := hraq k v rfl
    refine CountInv.update (F := arF w k) h hnd hverOk k (fun c => rfl) rfl (fun q hq _ => hq) (fun a ha => ?_)
      (fun c hc hck => ?_)
    · rcases List.mem_append.mp ha with ha | ha
      · exact Or.inl ha
      · right; intro k' V hl he hv
        rw [List.mem_singleton.mp ha] at he
        simp only [CtAnswer.claim, Option.some.injEq, Prod.mk.injEq] at he
        obtain ⟨rfl, rfl, rfl⟩ := he
        -- the index is the one the stored read-all zeroed: no hole
        have hc' : (w.answerRequest (t, .readAll k v, vs)).chatOf k = (w.chatOf k).map (arF w k) :=
          chatOf_update_self w k (f := arF w k) (fun c => rfl)
        cases hco : w.chatOf k with
        | none =>
          unfold CounterWorld.readAllOf at hv'; rw [hco] at hv'; cases hv'
        | some c =>
          rw [hco] at hc'
          simp only [Option.map_some] at hc'
          unfold CounterWorld.versionOf at hv; rw [hc'] at hv
          simp only [Option.bind_some, CtChat.version, arF, CtChat.touch] at hv
          rw [holeAt_eq hc']
          cases hci : c.index with
          | none => rw [hci] at hv; cases hv
          | some i =>
            rw [hci] at hv; simp only [Option.map_some, Option.some.injEq] at hv
            have hra : c.readAll = some v' := by unfold CounterWorld.readAllOf at hv'; rw [hco] at hv'; exact hv'
            have hmem := CounterWorld.chatOf_mem hco
            have hle' := RAVer.at hraV hmem.1 v' i hra hci
            have hvv : v' = i.version := by omega
            have hh := (h.shape c hmem.1).raHoles i hci (by rw [hra, hvv])
            unfold CtChat.hole; simp [arF, CtChat.touch, hci, hh]
    · have h0 : w.chatOf k = some c := by rw [← hck]; exact CounterWorld.chatOf_of_mem hkeys hc
      have hra : c.readAll = some v' := by unfold CounterWorld.readAllOf at hv'; rw [h0] at hv'; exact hv'
      refine ⟨fun j hj _ hr => ?_, ⟨excuseAll_nodup (h.shape c hc).exNodup, (h.shape c hc).raConf,
        (h.shape c hc).raHoles, (h.shape c hc).oneHole⟩, HoleStep.refl _⟩
      have : (arF w k c).readAll = c.readAll := rfl
      rw [this, hra] at hr; cases hr

/-- The stored read-alls at most their index versions, across a move that changes the chats at `k0` by `F`, keeping the
read-alls and growing the index versions. -/
theorem raVer_update {w w' : CounterWorld} (h : RAVer w) (k0 : Key) {F : CtChat → CtChat}
    (hch : w'.chats = (w.update k0 F).chats) (hra : ∀ c : CtChat, (F c).readAll = c.readAll)
    (hg : ∀ c : CtChat, c.IdxGrow (F c)) : RAVer w' := by
  intro c' hc' v hr
  rw [hch] at hc'
  unfold CounterWorld.update at hc'
  obtain ⟨c, hc, he⟩ := List.mem_map.mp hc'
  split at he
  · subst he
    rw [hra] at hr
    obtain ⟨i, hi, hle⟩ := h c hc v hr
    obtain ⟨j, hj, hle'⟩ := hg c i hi
    exact ⟨j, hj, Nat.le_trans hle hle'⟩
  · subst he; exact h c hc v hr

/-- A page's write of key `k` from the server now: D5 kept. -/
theorem CountInv.page {w : CounterWorld} {k : Key} {c0 : CtChat} (h : CountInv w) (hb : CtBase w)
    (hok : CtChatsOk w.chats) (hraV : RAVer w) (hverOk : w.VerOk) (hag : w.AgreeOk) (h0 : w.chatOf k = some c0) :
    CountInv (w.writePage k c0.server.length c0.top (c0.server.contains c0.top) w.seq) := by
  refine CountInv.update (F := wpF w k c0.server.length c0.top (c0.server.contains c0.top) w.seq) h
    (fun c hc => (hb.server c hc).1) hverOk k (wpF_key _ _ _ _ _ _) (writePage_chats _ _ _ _ _ _)
    (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_)
  have hc0 : c = c0 := CounterWorld.chatOf_unique hb.keys hc hck h0
  subst hc0
  have hso := hb.server c hc
  refine wpF_step (h.count c hc) (h.shape c hc) (hok c hc) hso (fun _ => snap_now w hso w.seq)
    (fun id hid => (hso.2 id hid).2) (fun hp i hi _ x hk => ?_) (RAVer.at hraV hc) rfl hck
  have hra : c.readAll = none := (ex_pending_false hp).2
  by_cases hex : w.exempt c x
  · right
    rcases hex with h1 | h1 | h1
    · exact Or.inl h1
    · exact Or.inr (Or.inr h1)
    · exact Or.inr (Or.inl h1)
  · exact Or.inl (hag c hc i hi hra x hk hex)

/-! ### A chat's own reset -/

def rkG (a : Nat) (c : CtChat) : CtChat := c.writeAnswer .reset c.server.length c.top (c.server.contains c.top) a

def rkF (w : CounterWorld) (a : Nat) (c : CtChat) : CtChat :=
  { (rkG a c) with excused := excuseAll (rkG a c).excused (w.uncovered c (rkG a c)) }

theorem resetKey_chats (w : CounterWorld) (k : Key) : (w.resetKey k).chats = (w.update k (rkF w w.seq)).chats := rfl

theorem rkG_cases (a : Nat) (c : CtChat) :
    rkG a c = c ∨ (c.pending = true ∧ rkG a c = c.withIndex (·.setConfirmed false)) ∨
    (c.pending = false ∧ ¬(c.top = 0 ∧ 0 < c.server.length) ∧
      rkG a c = c.resetTo c.server.length c.top (c.server.contains c.top) a) := by
  unfold rkG CtChat.writeAnswer
  by_cases hz : (c.top == 0 && 0 < c.server.length) = true
  · left; simp [hz]
  · have hz' : ¬(c.top = 0 ∧ 0 < c.server.length) := fun ⟨h1, h2⟩ => hz (by simp [h1, h2])
    have hzf : (c.top == 0 && 0 < c.server.length) = false := by simpa using hz
    by_cases hp : c.pending = true
    · right; left; exact ⟨hp, by simp [hzf, hp]⟩
    · have hp' : c.pending = false := by simpa using hp
      right; right; refine ⟨hp', hz', ?_⟩
      simp only [hzf, hp', Bool.false_eq_true, ite_false]

/-- A chat's own reset from the server now (`resetKey`): D5, the shape, a hole step. -/
theorem rkF_step {w W : CounterWorld} {c : CtChat} (a : Nat) (h : c.CountOk w) (hsh : c.Shape) (hok : c.Ok)
    (hso : c.ServerOk) (hraV : ∀ v i, c.readAll = some v → c.index = some i → v ≤ i.version)
    (hW : W.pushes = w.pushes) : (rkF w a c).CountOk W ∧ (rkF w a c).Shape ∧ HoleStep c (rkF w a c) := by
  have hk := keeps_writeAnswer c .reset c.server.length c.top (c.server.contains c.top) a
  have hkey : (rkF w a c).key = c.key := hk.key
  have hsrv : (rkF w a c).server = c.server := hk.server
  have hpr0 : (rkF w a c).pendingReads = c.pendingReads := hk.reads
  have hra0 : (rkF w a c).readAll = c.readAll := hk.readAll
  have hidxG : (rkF w a c).index = (rkG a c).index := rfl
  have hexG : ∀ x ∈ (rkG a c).excused, x ∈ (rkF w a c).excused := fun x hx => mem_excuseAll hx
  have hndG : (rkG a c).excused.Nodup → (rkF w a c).excused.Nodup := excuseAll_nodup
  rcases rkG_cases a c with he | ⟨hp, he⟩ | ⟨hp, hz, he⟩
  · rw [he] at hidxG hexG hndG
    refine ⟨h.keep hidxG (fun hr => by rw [← hra0]; exact hr) (by rw [hsrv]; exact hso.1)
        (fun x hx => Or.inl (by rw [hsrv] at hx; exact hx)) (fun x hx hn => absurd (by rw [hsrv]; exact hx) hn)
        (fun x hx => Or.inl (exemptB_mono (c := c) hW hkey hexG (fun y hy => by rw [hpr0]; exact hy) hx))
        hexG (ex_length_le_of_subset hsh.exNodup hexG) (fun x hx => by rw [hpr0] at hx; exact hx),
      ⟨hndG hsh.exNodup, fun j hj hr => hsh.raConf j (by rw [← hidxG]; exact hj) (by rw [← hra0]; exact hr),
        fun j hj hr => hsh.raHoles j (by rw [← hidxG]; exact hj) (by rw [← hra0]; exact hr),
        fun j hj => hsh.oneHole j (by rw [← hidxG]; exact hj)⟩,
      Or.inl ⟨by unfold CtChat.version; rw [hidxG], by unfold CtChat.hole; rw [hidxG]⟩⟩
  · rw [he] at hidxG hexG hndG
    have hidx : (rkF w a c).index = c.index.map (·.setConfirmed false) := hidxG
    refine ⟨fun j hj hc _ => ?_, shape_setConfirmed hsh false hidx hra0 (hndG hsh.exNodup)
      (fun h => by cases h) hraV, holeStep_setConfirmed false hidx⟩
    rw [hidx] at hj
    obtain ⟨i, _, rfl⟩ := Option.map_eq_some_iff.mp hj
    have hcf : (i.setConfirmed false).confirmed = false := (CounterIndex.write_facts i i.count false false false).2.1
    rw [hcf] at hc; cases hc
  · rw [he] at hidxG hexG hndG
    obtain ⟨hpr, hra⟩ := ex_pending_false hp
    have hidx : (rkF w a c).index =
        some (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) c.top c.server.length true
          (if c.server.contains c.top then [c.top] else [])) := hidxG
    have hS := snap_now w hso a
    have hz0 : c.top = 0 → c.server.length = 0 := fun h0 => by
      rcases Nat.eq_zero_or_pos c.server.length with h1 | h1
      · exact h1
      · exact absurd ⟨h0, h1⟩ hz
    have hshape : (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) c.top c.server.length true
        (if c.server.contains c.top then [c.top] else [])).holes = [] ∨
        (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) c.top c.server.length true
          (if c.server.contains c.top then [c.top] else [])).holes = [(1, c.top)] := by
      by_cases htc : c.server.contains c.top = true
      · simp only [htc, ite_true]
        exact (CounterIndex.resetFrom_top _ c.top c.server.length (hS.pos c.top (List.contains_iff_mem.mp htc))).2.2.2
      · have htc' : c.server.contains c.top = false := by simpa using htc
        simp only [htc', Bool.false_eq_true, ite_false]
        exact (CounterIndex.resetFrom_none _ c.top c.server.length hz0).2.2.2
    have hnd' := hndG ((List.filter_sublist).nodup hsh.exNodup)
    refine ⟨countOk_resetTo hS (fun id hid => (hso.2 id hid).2) hsrv hso.1 hidx hz0 (fun id hne hs hex => ?_)
        (by rw [hpr0]; exact hpr)
        (CtChat.ok_of_index (c := c.resetTo c.server.length c.top (c.server.contains c.top) a) hidx
          (CtChat.resetTo_ok c _ _ _ _)),
      shape_resetTo hidx (by rw [hra0]; exact hra) hnd' hshape, holeStep_resetFrom hidx⟩
    apply hne
    rcases hex with h1 | h1 | h1
    · left; apply hexG; exact List.mem_filter.mpr ⟨h1, by simp [hs]⟩
    · right; left; rw [hkey, inFlight_eq hW]; exact h1
    · rw [hpr] at h1; cases h1

theorem rkF_grow (w : CounterWorld) (a : Nat) (c : CtChat) : c.IdxGrow (rkF w a c) :=
  CtChat.IdxGrow.writeAnswer c .reset _ _ _ _

theorem rkF_readAll (w : CounterWorld) (a : Nat) (c : CtChat) : (rkF w a c).readAll = c.readAll :=
  (keeps_writeAnswer c .reset _ _ _ _).readAll

theorem rkF_key (w : CounterWorld) (a : Nat) (c : CtChat) : (rkF w a c).key = c.key :=
  (keeps_writeAnswer c .reset _ _ _ _).key

/-- A chat's own reset from the server now. -/
theorem CountInv.resetKey {w : CounterWorld} (h : CountInv w) (hb : CtBase w) (hok : CtChatsOk w.chats)
    (hraV : RAVer w) (hverOk : w.VerOk) (k : Key) : CountInv (w.resetKey k) := by
  refine CountInv.update (F := rkF w w.seq) h (fun c hc => (hb.server c hc).1) hverOk k (rkF_key w w.seq)
    (resetKey_chats w k) (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc _ => ?_)
  exact rkF_step w.seq (h.count c hc) (h.shape c hc) (hok c hc) (hb.server c hc) (RAVer.at hraV hc) rfl

/-- A key unconfirmed (`CounterWorld.unconfirmKey`: the account reset's write of a key it does not list), as
`changeChat` writes it: the confirmation dropped, more excused only by what the write uncovers. -/
def ucF (w : CounterWorld) (c : CtChat) : CtChat :=
  { c.withIndex (·.setConfirmed false) with
    excused := excuseAll (c.withIndex (·.setConfirmed false)).excused (w.uncovered c (c.withIndex (·.setConfirmed false))) }

theorem unconfirmKey_chats (w : CounterWorld) (k : Key) : (w.unconfirmKey k).chats = (w.update k (ucF w)).chats := rfl

theorem ucF_grow (w : CounterWorld) (c : CtChat) : c.IdxGrow (ucF w c) :=
  fun i hi => CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_setConfirmed i _) i hi

theorem CountInv.unconfirmKey {w : CounterWorld} (h : CountInv w) (hb : CtBase w) (hraV : RAVer w) (hverOk : w.VerOk)
    (k : Key) : CountInv (w.unconfirmKey k) := by
  refine CountInv.update (F := ucF w) h (fun c hc => (hb.server c hc).1) hverOk k (fun _ => rfl)
    (unconfirmKey_chats w k) (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc _ => ?_)
  have hidx : (ucF w c).index = c.index.map (·.setConfirmed false) := rfl
  refine ⟨fun j hj hc' _ => ?_, shape_setConfirmed (h.shape c hc) false hidx rfl
    (excuseAll_nodup (h.shape c hc).exNodup) (fun h => by cases h) (RAVer.at hraV hc), holeStep_setConfirmed false hidx⟩
  rw [hidx] at hj
  obtain ⟨i, _, rfl⟩ := Option.map_eq_some_iff.mp hj
  have hcf : (i.setConfirmed false).confirmed = false := (CounterIndex.write_facts i i.count false false false).2.1
  rw [hcf] at hc'; cases hc'

/-- The account reset's or a first launch's write: each listed chat key reset, every other unconfirmed. -/
theorem CountInv.resetListed {w : CounterWorld} (h : CountInv w) (hb : CtBase w) (hok : CtChatsOk w.chats)
    (hraV : RAVer w) (hverOk : w.VerOk) (peers : List PeerId) : CountInv (w.resetListed peers) := by
  unfold CounterWorld.resetListed
  refine (foldl_inv (fun acc : CounterWorld => CountInv acc ∧ CtBase acc ∧ CtChatsOk acc.chats ∧ RAVer acc ∧
      acc.VerOk) _ w.chats (fun acc c _ hacc => ?_) w ⟨h, hb, hok, hraV, hverOk⟩).1
  obtain ⟨ha, hba, hoka, hra, hvo⟩ := hacc
  split
  · exact ⟨ha.resetKey hba hoka hra hvo _, hba.resetKey _, CounterWorld.resetKey_ok hoka _,
      raVer_update hra _ (resetKey_chats acc _) (rkF_readAll acc acc.seq) (rkF_grow acc acc.seq),
      verOk_update hvo _ (rkF_key acc acc.seq) (resetKey_chats acc _) (rkF_grow acc acc.seq)
        (fun a ha => Or.inl ha)⟩
  · exact ⟨ha.unconfirmKey hba hra hvo _, hba.unconfirmKey _, CounterWorld.unconfirmKey_ok hoka _,
      raVer_update hra _ (unconfirmKey_chats acc _) (fun _ => rfl) (ucF_grow acc),
      verOk_update (F := ucF acc) hvo _ (fun _ => rfl) (unconfirmKey_chats acc _) (ucF_grow acc) (fun a ha => Or.inl ha)⟩

/-! ### Commits of a fill and a read-all -/

theorem CounterIndex.foldl_setMemberWith_holes (a r : List Nat) (rp b : Bool) :
    ∀ (l : List Nat) (i : CounterIndex),
      (l.foldl (fun j id => CounterIndex.setMemberWith a r rp j id b) i).holes = i.holes ∨
      (l.foldl (fun j id => CounterIndex.setMemberWith a r rp j id b) i).holes = []
  | [], _ => Or.inl rfl
  | x :: t, i => by
    simp only [List.foldl_cons]
    rcases CounterIndex.setMemberWith_holes a r rp i x b with h | h
    · rcases CounterIndex.foldl_setMemberWith_holes a r rp b t (CounterIndex.setMemberWith a r rp i x b) with h' | h'
      · exact Or.inl (h'.trans h)
      · exact Or.inr h'
    · rcases CounterIndex.foldl_setMemberWith_holes a r rp b t (CounterIndex.setMemberWith a r rp i x b) with h' | h'
      · exact Or.inr (h'.trans h)
      · exact Or.inr h'

/-- A fill of the index's one hole whole leaves no hole. -/
theorem CounterIndex.fill_whole {i : CounterIndex} {lo hi : Nat} (hh : i.holes = [(lo, hi)]) (hle : lo ≤ hi)
    (ids : List Nat) (sc : Option Nat) : (i.fill lo hi ids sc).holes = [] := by
  unfold CounterIndex.fill
  rw [if_neg (by omega)]
  dsimp only
  have hsub : ∀ hs : List (Nat × Nat), hs = [(lo, hi)] ∨ hs = [] → CounterIndex.subtractRange lo hi hs = [] := by
    intro hs h
    rcases h with h | h <;> subst h <;> simp [CounterIndex.subtractRange] <;> omega
  have h2 : ∀ j : CounterIndex, j.holes = [] →  (j.fillStats sc).holes = [] := by
    intro j hj
    unfold CounterIndex.fillStats
    split
    · rcases (CounterIndex.write_facts j j.count j.confirmed true false).2.2 with h | ⟨h, _⟩
      · exact h
      · rw [h, hj]
    · split
      · rcases (CounterIndex.write_facts j j.count _ true false).2.2 with h | ⟨h, _⟩
        · exact h
        · rw [h, hj]
      · split
        · rcases (CounterIndex.write_facts j _ true true false).2.2 with h | ⟨h, _⟩
          · exact h
          · rw [h, hj]
        · rcases (CounterIndex.write_facts j j.count false true false).2.2 with h | ⟨h, _⟩
          · exact h
          · rw [h, hj]
  apply h2
  show CounterIndex.subtractRange lo hi _ = []
  apply hsub
  rcases CounterIndex.foldl_setMemberWith_holes _ [] false true _ _ with h | h
  · rw [h]
    rcases CounterIndex.foldl_setMemberWith_holes _ [] false false _ _ with h' | h'
    · rw [h', hh]; exact Or.inl rfl
    · rw [h']; exact Or.inr rfl
  · rw [h]; exact Or.inr rfl

/-- A fill's commit at its key's chat, before `changeChat`'s excuses. -/
def cfG (lo hi : Nat) (page : List Nat) (count at' : Nat) (c : CtChat) : CtChat :=
  { (c.withIndex (·.fill lo hi (page.filter (!c.pendingReads.contains ·)) (if c.pending then none else some count)))
    with excused := if c.index.isNone then c.excused
      else c.excused.filter fun id => !(CounterIndex.inRange lo hi id && c.seenBy id at') }

def cfF (w : CounterWorld) (lo hi : Nat) (page : List Nat) (count at' : Nat) (c : CtChat) : CtChat :=
  { (cfG lo hi page count at' c) with
    excused := excuseAll (cfG lo hi page count at' c).excused (w.uncovered c (cfG lo hi page count at' c)) }

theorem commitFill_chats (w : CounterWorld) (k : Key) (lo hi : Nat) (page : List Nat) (count at' : Nat) :
    (w.changeChat k (cfG lo hi page count at')).chats = (w.update k (cfF w lo hi page count at')).chats := rfl

theorem cfF_excused_nodup (w : CounterWorld) (lo hi : Nat) (page : List Nat) (count at' : Nat) {c : CtChat}
    (h : c.excused.Nodup) : (cfF w lo hi page count at' c).excused.Nodup := by
  apply excuseAll_nodup
  show (if c.index.isNone then c.excused else c.excused.filter _).Nodup
  split
  · exact h
  · exact (List.filter_sublist).nodup h

/-- A fill's commit: unraced and under no stored read-all, its range is the key's one hole (`FillsOk`), so the key has
no hole after; or no hole before, and the fill changes nothing. -/
theorem CountInv.commitFill {w : CounterWorld} (h : CountInv w) (hkeys : (w.chats.map (·.key)).Nodup)
    (hsrv : ∀ c ∈ w.chats, c.ServerOk) (hok : CtChatsOk w.chats)
    (hverOk : w.VerOk) (t : Token) (k : Key) (lo hi : Nat) (page : List Nat) (count at' : Nat)
    (version : Option Nat) (hclaim : w.versionOf k = version → w.holeAt k = (lo, hi)) :
    CountInv (w.commitFill t k lo hi page count at' version) := by
  unfold CounterWorld.commitFill
  split
  · exact h.committed t _
  · split
    · exact h.committed t _
    · rename_i hv hr
      apply CountInv.committed
      have hv' : w.versionOf k = version := by simpa using hv
      refine CountInv.update (F := cfF w lo hi page count at') h (fun c hc => (hsrv c hc).1) hverOk k
        (fun c => rfl) (commitFill_chats w k lo hi page count at') (fun q hq _ => hq) (fun a ha => Or.inl ha)
        (fun c hc hck => ?_)
      have h0 : w.chatOf k = some c := by rw [← hck]; exact CounterWorld.chatOf_of_mem hkeys hc
      have hra : c.readAll = none := by
        rw [h0] at hr; simpa using hr
      have hhole : c.hole = (lo, hi) := by rw [← holeAt_eq h0]; exact hclaim hv'
      have hsh := h.shape c hc
      have hnd' := cfF_excused_nodup w lo hi page count at' hsh.exNodup
      have hra' : (cfF w lo hi page count at' c).readAll = none := hra
      have hshape : ∀ j, (cfF w lo hi page count at' c).index = some j → j.holes.length ≤ 1 →
          (cfF w lo hi page count at' c).Shape := fun j hj hl =>
        ⟨hnd', fun j' _ hr' => absurd hra' hr', fun j' _ hr' => (by simp [hra'] at hr'),
          fun j' hj' => by rw [hj] at hj'; cases hj'; exact hl⟩
      cases hci : c.index with
      | none =>
        have hidx : (cfF w lo hi page count at' c).index = none := by
          show c.index.map _ = none; rw [hci]; rfl
        refine ⟨fun j hj => (by rw [hidx] at hj; cases hj),
          ⟨hnd', fun j hj => (by rw [hidx] at hj; cases hj), fun j hj => (by rw [hidx] at hj; cases hj),
            fun j hj => by rw [hidx] at hj; cases hj⟩,
          Or.inl ⟨by unfold CtChat.version; rw [hidx, hci], by unfold CtChat.hole; rw [hidx, hci]⟩⟩
      | some i =>
        have hinv := hok c hc i hci
        have hone := hsh.oneHole i hci
        have hidx : (cfF w lo hi page count at' c).index =
            some (i.fill lo hi (page.filter (!c.pendingReads.contains ·)) (if c.pending then none else some count)) := by
          show c.index.map _ = _; rw [hci]; rfl
        cases hhs : i.holes with
        | nil =>
          -- no hole: the range is `(1, 0)`, the fill changes nothing
          have hl : (lo, hi) = (1, 0) := by
            rw [← hhole]; unfold CtChat.hole; rw [hci]; simp [hhs]
          simp only [Prod.mk.injEq] at hl
          obtain ⟨rfl, rfl⟩ := hl
          have hfill : ∀ ids sc, i.fill 1 0 ids sc = i := fun ids sc => by unfold CounterIndex.fill; simp
          have hidx' : (cfF w 1 0 page count at' c).index = c.index := by rw [hidx, hfill, hci]
          have hexs : ∀ x ∈ c.excused, x ∈ (cfF w 1 0 page count at' c).excused := by
            intro x hx; apply mem_excuseAll
            show x ∈ (if c.index.isNone then c.excused else c.excused.filter _)
            rw [hci]; simp only [Option.isNone_some, Bool.false_eq_true, ite_false]
            have hir : CounterIndex.inRange 1 0 x = false := by
              unfold CounterIndex.inRange; cases x <;> simp
            exact List.mem_filter.mpr ⟨hx, by rw [hir]; rfl⟩
          refine ⟨(h.count c hc).keep hidx' (fun _ => hra) (hsrv c hc).1 (fun x hx => Or.inl hx)
              (fun x hx hn => absurd hx hn)
              (fun x hx => Or.inl (exemptB_mono (c := c) (c' := cfF w 1 0 page count at' c) rfl rfl hexs
                (fun y hy => hy) hx)) hexs
              (ex_length_le_of_subset hsh.exNodup hexs) (fun x hx => hx),
            ⟨hnd', fun j _ hr' => absurd hra' hr', fun j _ hr' => (by simp [hra'] at hr'),
              fun j hj => by rw [hidx'] at hj; exact hsh.oneHole j hj⟩,
            Or.inl ⟨by unfold CtChat.version; rw [hidx'], by unfold CtChat.hole; rw [hidx']⟩⟩
        | cons h1 t =>
          have ht : t = [] := by
            rw [hhs] at hone; cases t
            · rfl
            · simp at hone
          subst ht
          have hl : (lo, hi) = h1 := by
            rw [← hhole]; unfold CtChat.hole; rw [hci]; simp [hhs]
          have hle : lo ≤ hi := by
            have := hinv.2.2.2.2.2.1 h1 (by rw [hhs]; exact List.mem_singleton_self _)
            rw [← hl] at this; exact this
          have hwhole := CounterIndex.fill_whole (i := i) (by rw [hhs, ← hl]) hle
            (page.filter (!c.pendingReads.contains ·)) (if c.pending then none else some count)
          have hinv' := CounterIndex.fill_inv hinv lo hi (page.filter (!c.pendingReads.contains ·))
            (if c.pending then none else some count)
          refine ⟨fun j hj _ _ => ?_, hshape _ hidx (by rw [hwhole]; exact Nat.zero_le _), Or.inr ⟨_, by
            unfold CtChat.version; rw [hidx]; rfl, fun a ha => ?_⟩⟩
          · rw [hidx] at hj; cases hj
            exact ⟨[], 0, wit_noHoles hinv' hwhole⟩
          · unfold CtChat.version at ha; rw [hci] at ha; simp at ha
            rw [← ha]
            rcases CounterIndex.fill_cases i lo hi (page.filter (!c.pendingReads.contains ·))
              (if c.pending then none else some count) with ⟨hlt, _⟩ | hlt
            · omega
            · exact hlt

/-- A read-all's commit at its key's chat, before `changeChat`'s excuses. -/
def crG (v : Nat) (c : CtChat) : CtChat :=
  { ((if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex CounterIndex.touch) with
    readAll := none }

def crF (w : CounterWorld) (v : Nat) (c : CtChat) : CtChat :=
  { (crG v c) with excused := excuseAll (crG v c).excused (w.uncovered c (crG v c)) }

theorem commitRead_chats (w : CounterWorld) (k : Key) (v : Nat) :
    (w.changeChat k (crG v)).chats = (w.update k (crF w v)).chats := rfl

theorem crF_parts (w : CounterWorld) (v : Nat) (c : CtChat) :
    (crF w v c).key = c.key ∧ (crF w v c).server = c.server ∧ (crF w v c).pendingReads = c.pendingReads := by
  unfold crF crG; split <;> exact ⟨rfl, rfl, rfl⟩

/-- A read-all's commit: where it confirms, its key's index is the zero its read-all stored (no hole, the read-all
record's claim); elsewhere the key was unconfirmed under the stored read-all, or keeps its witness. -/
theorem CountInv.commitRead {w : CounterWorld} (h : CountInv w) (hkeys : (w.chats.map (·.key)).Nodup)
    (hsrv : ∀ c ∈ w.chats, c.ServerOk) (hok : CtChatsOk w.chats)
    (hverOk : w.VerOk) (t : Token) (k : Key) (v : Nat) (hclaim : w.versionOf k = some v → w.holeAt k = (1, 0)) :
    CountInv (w.commitRead t k v) := by
  unfold CounterWorld.commitRead
  split
  · exact h.committed t _
  · apply CountInv.committed
    refine CountInv.update (F := crF w v) h (fun c hc => (hsrv c hc).1) hverOk k
      (fun c => by unfold crF crG; split <;> rfl) (commitRead_chats w k v) (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_)
    have h0 : w.chatOf k = some c := by rw [← hck]; exact CounterWorld.chatOf_of_mem hkeys hc
    have hsh := h.shape c hc
    have hexs : ∀ x ∈ c.excused, x ∈ (crF w v c).excused := fun x hx => mem_excuseAll (by
      show x ∈ ((if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex
        CounterIndex.touch).excused
      split <;> exact hx)
    have hnd' : (crF w v c).excused.Nodup := excuseAll_nodup (by
      show ((if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex
        CounterIndex.touch).excused.Nodup
      split <;> exact hsh.exNodup)
    have hra' : (crF w v c).readAll = none := rfl
    cases hci : c.index with
    | none =>
      have hidx : (crF w v c).index = none := by
        show ((if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex
          CounterIndex.touch).index = none
        split <;> simp [CtChat.withIndex, hci]
      refine ⟨fun j hj => (by rw [hidx] at hj; cases hj),
        ⟨hnd', fun j hj => (by rw [hidx] at hj; cases hj), fun j hj => (by rw [hidx] at hj; cases hj),
          fun j hj => by rw [hidx] at hj; cases hj⟩,
        Or.inl ⟨by unfold CtChat.version; rw [hidx, hci], by unfold CtChat.hole; rw [hidx, hci]⟩⟩
    | some i =>
      have hinv := hok c hc i hci
      by_cases hv : c.version = some v
      · have hcv : (c.version == some v) = true := by simp [hv]
        have hidx : (crF w v c).index = some (i.setConfirmed true).touch := by
          show ((if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex
            CounterIndex.touch).index = _
          rw [if_pos hcv]; simp [CtChat.withIndex, hci]
        have hnh : i.holes = [] := hole_noHoles hci hinv (by
          rw [← holeAt_eq h0]; exact hclaim (by unfold CounterWorld.versionOf; rw [h0]; exact hv))
        have hsh' : (i.setConfirmed true).touch.holes = [] := by
          show (i.setConfirmed true).holes = []
          rcases (CounterIndex.write_facts i i.count true false false).2.2 with h1 | ⟨h1, _⟩
          · exact h1
          · rw [show (i.setConfirmed true).holes = i.holes from h1, hnh]
        have hinv' : (i.setConfirmed true).touch.Inv :=
          CounterIndex.touch_inv (CounterIndex.setConfirmed_inv hinv true)
        refine ⟨fun j hj _ _ => ?_, ⟨hnd', fun j _ hr' => absurd hra' hr', fun j _ hr' => (by simp [hra'] at hr'),
            fun j hj => by rw [hidx] at hj; cases hj; rw [hsh']; exact Nat.zero_le _⟩,
          Or.inr ⟨_, by unfold CtChat.version; rw [hidx]; rfl, fun a ha => ?_⟩⟩
        · rw [hidx] at hj; cases hj; exact ⟨[], 0, wit_noHoles hinv' hsh'⟩
        · unfold CtChat.version at ha; rw [hci] at ha; simp at ha
          rw [← ha]
          show i.version < (i.setConfirmed true).version + 1
          have := CounterIndex.ver_setConfirmed i true; omega
      · have hcv : (c.version == some v) = false := by simpa using hv
        have hidx : (crF w v c).index = c.index.map CounterIndex.touch := by
          show ((if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex
            CounterIndex.touch).index = _
          rw [if_neg (by simp [hcv])]; rfl
        refine ⟨fun j hj hc' hr' => ?_, ⟨hnd', fun j _ hr' => absurd hra' hr', fun j _ hr' => (by simp [hra'] at hr'),
          fun j hj => by
            rw [hidx, hci] at hj; simp only [Option.map_some, Option.some.injEq] at hj; subst hj
            exact hsh.oneHole i hci⟩, holeStep_map idxMap_touch hidx⟩
        · rw [hidx, hci] at hj; simp only [Option.map_some, Option.some.injEq] at hj; subst hj
          cases hrc : c.readAll with
          | some s =>
            have := hsh.raConf i hci (by rw [hrc]; simp)
            have hc'' : i.touch.confirmed = i.confirmed := rfl
            rw [hc'', this] at hc'; cases hc'
          | none =>
            obtain ⟨hk1, hs1, hp1⟩ := crF_parts w v c
            exact (h.count c hc).keepT (Or.inr hidx) (fun _ => hrc) (by rw [hs1]; exact (hsrv c hc).1)
              (fun x hx => Or.inl (by rw [hs1] at hx; exact hx)) (fun x hx hn => absurd (by rw [hs1]; exact hx) hn)
              (fun x hx => Or.inl (exemptB_mono (c := c) (c' := crF w v c) rfl hk1 hexs
                (fun y hy => by rw [hp1]; exact hy) hx)) hexs
              (ex_length_le_of_subset hsh.exNodup hexs) (fun x hx => by rw [hp1] at hx; exact hx) i.touch
              (by rw [hidx, hci]; rfl) hc' hr'

/-! ### Commits, effects, inputs -/

theorem verOk_sub {w w' : CounterWorld} (h : w.VerOk) (hch : w'.chats = w.chats)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered) : w'.VerOk := by
  intro a ha k V hl he
  have hv := h a (hans a ha) k V hl he
  unfold CounterWorld.versionOf; rw [chatOf_of_chats hch]; exact hv

/-- A commit carrying an answer: its record's write (confirmation, fill, read-all), the record gone. -/
theorem CountInv.commitAnswer {w : CounterWorld} (h : CountInv w) (hkeys : (w.chats.map (·.key)).Nodup)
    (hsrv : ∀ c ∈ w.chats, c.ServerOk) (hok : CtChatsOk w.chats) (hrows : RowsInv w) (hverOk : w.VerOk)
    (hraV : RAVer w) (t content : Token) : CountInv (w.commitAnswer t content) := by
  have hnd : ∀ c ∈ w.chats, c.server.Nodup := fun c hc => (hsrv c hc).1
  have h0 : CountInv { w with answered := w.answered.filter (·.1 != content) } :=
    h.of_chats hnd rfl (fun q hq => hq) (fun a ha => (List.mem_filter.mp ha).1)
  have hverOk0 : ({ w with answered := w.answered.filter (·.1 != content) } : CounterWorld).VerOk :=
    verOk_sub hverOk rfl (fun a ha => (List.mem_filter.mp ha).1)
  unfold CounterWorld.commitAnswer
  dsimp only
  split
  · rename_i c' rows hf
    have hmem := List.mem_of_find?_eq_some hf
    refine h0.commitConfirm hkeys hsrv hok hverOk0 hraV t rows (hrows.stat _ hmem) (fun r hr hv c hc hp => ?_)
    have hrec := hrows.recs _ hmem (r.key, r.version, r.answeredAt, r.seen) (List.mem_map.mpr ⟨r, hr, rfl⟩)
    have hra : w.readAllOf r.key = none := by
      unfold CounterWorld.readAllOf; rw [show w.chatOf r.key = some c from hc]
      exact (ex_pending_false hp).2
    have hlive := hrec.live hv hra c hc
    refine ⟨(hrec.snapAt hv hc hp).carry rfl rfl rfl rfl (fun x hx hn => absurd hx hn) (fun q hq _ => hq),
      fun i hi _ x hk => ?_⟩
    rcases hlive.index i hi x hk with h1 | h1 | h1 | ⟨p, hp', hpk, hpx, _⟩
    · exact Or.inl h1
    · exact Or.inr (Or.inl h1)
    · exact Or.inr (Or.inr (Or.inl h1))
    · right; right; right
      unfold CounterWorld.inFlight
      exact List.mem_map.mpr ⟨p, List.mem_filter.mpr ⟨hp', by simp [hpk]⟩, hpx⟩
  · rename_i c' k lo hi page count at' version seen hf
    have hmem := List.mem_of_find?_eq_some hf
    exact h0.commitFill hkeys hsrv hok hverOk0 t k lo hi page count at' version
      (fun hv => h.fills _ hmem k version (lo, hi) rfl hv)
  · rename_i c' k v hf
    have hmem := List.mem_of_find?_eq_some hf
    exact h0.commitRead hkeys hsrv hok hverOk0 t k v (fun hv => h.fills _ hmem k (some v) (1, 0) rfl hv)
  · exact h0.committed t _

theorem CountInv.performEffect {w : CounterWorld} (h : CountInv w) (hkeys : (w.chats.map (·.key)).Nodup)
    (hsrv : ∀ c ∈ w.chats, c.ServerOk) (hok : CtChatsOk w.chats) (hrows : RowsInv w) (hverOk : w.VerOk)
    (hraV : RAVer w) (e : Effect Token) : CountInv (w.performEffect e) := by
  have hnd : ∀ c ∈ w.chats, c.server.Nodup := fun c hc => (hsrv c hc).1
  cases e with
  | send t r => exact h.of_chats hnd rfl (fun q hq => hq) (fun a ha => ha)
  | commit t p =>
    simp only [CounterWorld.performEffect]
    split
    · exact h.commitAnswer hkeys hsrv hok hrows hverOk hraV t _
    · exact h.commitAnswer hkeys hsrv hok hrows hverOk hraV t _
    · exact h.commitAnswer hkeys hsrv hok hrows hverOk hraV t _
    · exact h.committed t _
  | startTimer t d => exact h.of_chats hnd rfl (fun q hq => hq) (fun a ha => ha)
  | cancel t => exact h.of_chats hnd rfl (fun q hq => hq) (fun a ha => ha)

theorem CountInv.feed {w : CounterWorld} (h : CountInv w) (hnd : ∀ c ∈ w.chats, c.server.Nodup) (x : Input Token) :
    CountInv (w.feed x) := by
  unfold CounterWorld.feed
  split
  · exact h.of_chats hnd rfl (fun q hq => hq) (fun a ha => ha)
  · exact h

/-! ### Every move -/

theorem CountInv.next {w w' : CounterWorld} (h : CountInv w) (hrows : RowsInv w) (hagi : AgreeInv w) (hb : CtBase w)
    (hra : CtRA w) (hL : CtLInv w) (hok : CtChatsOk w.chats) {c : CtChoice} (hn : w.next c = some w') :
    CountInv w' := by
  have hnd : ∀ c ∈ w.chats, c.server.Nodup := fun c hc => (hb.server c hc).1
  have hverOk := verOk_of hrows hagi
  have hraV := raVer_of hra hb.keys
  have hb' := hb.next hok hn
  have hsame : ∀ W : CounterWorld, W.chats = w.chats → W.pushes = w.pushes → W.answered = w.answered →
      CountInv W := fun W h1 h2 h3 =>
    h.of_chats hnd h1 (fun q hq => by rw [h2]; exact hq) (fun a ha => by rw [h3] at ha; exact ha)
  cases c with
  | perform i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact CountInv.performEffect (w := { w with effects := w.effects.eraseIdx i }) (hsame _ rfl rfl rfl) hb.keys
      hb.server hok (hrows.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)) hverOk hraV e
  | answer i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, hr, rfl⟩ := hn
    have hrm : r ∈ w.requests := List.mem_of_getElem? hr
    exact CountInv.answer (w := { w with requests := w.requests.eraseIdx i }) (hsame _ rfl rfl rfl) hb.keys hb.server
      hverOk hraV r (fun k v hkv => ra_request_held hra hL r hrm k v hkv)
  | fail i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, _, rfl⟩ := hn
    exact hsame _ rfl rfl rfl
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      refine CountInv.feed ?_ ?_ x
      · exact hsame _ rfl rfl rfl
      · exact hnd
    · cases hn
  | fire i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨t, _, rfl⟩ := hn
    exact hsame _ rfl rfl rfl
  | push i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, hp, rfl⟩ := hn
    exact CountInv.push h hb hok hraV hverOk hp
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · rename_i hid
        cases hn
        exact CountInv.ack h hb hraV hverOk h0 (List.contains_iff_mem.mp hid)
      · cases hn
    · cases hn
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
        · cases hn; exact h.feed hnd _
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
          refine CountInv.feed ?_ ?_ _
          · exact hsame _ rfl rfl rfl
          · exact hnd
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        exact CountInv.event h hb hb' hverOk (fun s y hy => by simp [hy])
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        exact CountInv.event h hb hb' hverOk (fun s y hy => List.mem_erase_of_ne hy)
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        exact CountInv.event h hb hb' hverOk (fun s y hy => List.mem_erase_of_ne hy)
      · cases hn
    · cases hn
  | readLocal k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · rename_i i hi
        split at hn
        · rename_i hcond
          cases hn
          have hm : id ∈ i.members := by
            simp only [Bool.and_eq_true, Bool.not_eq_true'] at hcond
            exact List.contains_iff_mem.mp hcond.1
          exact CountInv.readLocal h hb hok hraV hverOk h0 hi hm
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c0, h0, rfl⟩ := hn
    exact CountInv.readAllLocal h hb hverOk k
  | «show» keys =>
    simp only [CounterWorld.next] at hn
    split at hn
    · cases hn
      refine CountInv.feed ?_ ?_ _
      · exact hsame _ rfl rfl rfl
      · exact hnd
    · cases hn
  | jump k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.feed hnd _
      · cases hn
    · cases hn
  | page k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c0, h0, rfl⟩ := hn
    exact CountInv.page h hb hok hraV hverOk hagi.agreeOk h0
  | reset k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact CountInv.resetKey h hb hok hraV hverOk k
  | lose i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, hp, rfl⟩ := hn
    exact CountInv.lose h hb hverOk hp

theorem CountInv.afterMain {w : CounterWorld} (h : CountInv w) (hb : CtBase w) (hok : CtChatsOk w.chats)
    (hraV : RAVer w) (hverOk : w.VerOk) (main : World) (c : Choice) : CountInv (w.afterMain main c) := by
  have hnd : ∀ c ∈ w.chats, c.server.Nodup := fun c hc => (hb.server c hc).1
  have hkill : CountInv w.killed := h.of_chats hnd rfl (fun q hq => hq) (fun a ha => by cases ha)
  have hlaunch : ∀ W : CounterWorld, CountInv W → (∀ c ∈ W.chats, c.server.Nodup) → CountInv W.launched :=
    fun W hW hWn => by
      unfold CounterWorld.launched; dsimp only
      have h0 : CountInv { W with core := some Counters.initial } :=
        hW.of_chats hWn rfl (fun q hq => hq) (fun a ha => ha)
      split
      · exact h0
      · exact h0.feed hWn _
  unfold CounterWorld.afterMain
  split
  · exact hkill
  · split
    · exact hlaunch w h hnd
    · exact h
  · split
    · split
      · exact h.resetListed hb hok hraV hverOk _
      · exact h
    · exact h
  · split
    · split
      · exact hlaunch _ (h.resetListed hb hok hraV hverOk _) (fun c hc => ((hb.resetListed _).server c hc).1)
      · exact h
    · exact h
  · exact h

/-- Exactness's invariant's step: every move of the combined world keeps it, the other invariants before it given. -/
theorem count_step {w w' : UWorld} (hr : UReachable w) (h : CountInv w.ct) (hs : UStep w w') : CountInv w'.ct := by
  have hb := ctBase_always hr
  obtain ⟨hrows, hagi⟩ := ct_rows_agree_always hr
  have hra := ctRA_always hr
  have hok := (uInv_always hr).chats
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, _, rfl⟩ := hc
    exact (h.afterMain hb hok (raVer_of hra hb.keys) (verOk_of hrows hagi) _ _).of_chats
      (fun c hc => ((hb.afterMain _ _).server c hc).1) rfl (fun q hq => hq) (fun a ha => ha)
  | ct c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ct, hct, rfl⟩ := hc
    simp only [CounterWorld.move, Option.map_eq_some_iff] at hct
    obtain ⟨ct0, hct0, rfl⟩ := hct
    exact (h.next hrows hagi hb hra (ctLInv_always hr) hok hct0).of_chats
      (fun c hc => ((hb.next hok hct0).server c hc).1) rfl (fun q hq => hq) (fun a ha => ha)

theorem initial_count {chats : List CtChat} (hc : ∀ c ∈ chats, c.Initial) : CountInv { chats } := by
  refine ⟨fun c h i hi => ?_, fun c h => ⟨by rw [(hc c h).2.2.2.2.2.1]; exact List.nodup_nil, fun i hi => ?_,
    fun i hi => ?_, fun i hi => ?_⟩, fun a ha => by cases ha⟩ <;> (rw [(hc c h).2.2.1] at hi; cases hi)

/-- Exactness's invariant in every reachable world. -/
theorem ctCountInv_always {w : UWorld} (h : UReachable w) : CountInv w.ct := by
  induction h with
  | initial _ _ _ _ _ chats _ _ _ _ hc => exact initial_count hc
  | fresh _ _ _ _ _ _ chats _ _ _ _ hc => exact initial_count hc
  | step hr hs ih => exact count_step hr ih hs

/-- D5 in every reachable world: a confirmed key without a stored read-all counts its known members, a ghost `U` of
candidates and ids counted twice, its errors, doubles and `U`'s known ids paid for by its excused ids. -/
theorem ctCount_always {w : UWorld} (h : UReachable w) : w.ct.CountOk := (ctCountInv_always h).count

/-- A confirmed exact counter is the server's count: in every reachable world, a key whose index is confirmed, with
nothing excused, in flight, read locally or stored as a read-all, counts exactly the server's ids. -/
theorem counters_confirmed_exact {w : UWorld} (h : UReachable w) : ∀ c ∈ w.ct.chats, ∀ i, c.index = some i →
    i.confirmed = true → w.ct.Exact c → i.count = c.server.length := by
  intro c hc i hi hconf hex
  obtain ⟨U, e, hU, hcand, hcount, hbud⟩ := ctCount_always h c hc i hi hconf hex.2.2.2
  have hb := ctBase_always h
  have hag := ctAgree_always h
  have hok := (uInv_always h).chats
  refine count_exact_of_no_errors (hok c hc i hi) (hb.server c hc)
    (fun id hk hne => hag c hc i hi hex.2.2.2 id hk hne) hex hU hcand hcount ?_
  rw [hex.1] at hbud; simpa using hbud

/-! ### The budget (unread counters batch 7) -/

theorem ex_len_split (l : List Nat) (p : Nat → Bool) :
    l.length = (l.filter p).length + (l.filter (fun x => !p x)).length := by
  induction l with
  | nil => rfl
  | cons a t ih =>
    simp only [List.filter_cons]
    cases h : p a <;> simp [h] <;> omega

/-- D5 bounds a confirmed key's count by its excused ids: with nothing in flight and nothing read locally, the count
and the server's differ by at most twice the excused ids (each pays for one error of another id in D5, and may be off
itself). -/
theorem count_within_budget {w : CounterWorld} {c : CtChat} {i : CounterIndex} (hinv : i.Inv) (hso : c.ServerOk)
    (hag : ∀ id, i.known id = true → ¬ w.exempt c id → (id ∈ i.members ↔ id ∈ c.server))
    (hfl : w.inFlight c.key = []) (hpr : c.pendingReads = []) (hexn : c.excused.Nodup)
    {U : List Nat} {e : Nat} (hU : U.Nodup) (hcand : ∀ x ∈ U, c.Cand i x ∧ x ∉ c.pendingReads)
    (hcount : i.count = i.members.length + U.length + e)
    (herr : c.errs w i U + e + (U.filter i.known).length ≤ c.excused.length) :
    i.count ≤ c.server.length + 2 * c.excused.length ∧ c.server.length ≤ i.count + 2 * c.excused.length := by
  have hexB : ∀ x, w.exemptB c x = c.excused.contains x := by
    intro x; unfold CounterWorld.exemptB; rw [hfl, hpr]; simp
  have hexP : ∀ x, w.exempt c x → x ∈ c.excused := by
    intro x h
    rcases h with h | h | h
    · exact h
    · rw [hfl] at h; cases h
    · rw [hpr] at h; cases h
  have hMnd : i.members.Nodup := hinv.2.2.1.imp Nat.ne_of_lt
  have hSnd : c.server.Nodup := hso.1
  have hdisj : ∀ x ∈ i.members, x ∉ U := fun x hx hu => (hcand x hu).1.2 hx
  -- errs, split
  have herrs : c.errs w i U =
      (U.filter fun x => !w.exemptB c x && !c.server.contains x).length +
        (c.server.filter fun x => !i.known x && !w.exemptB c x && !U.contains x).length := rfl
  constructor
  · -- the count above the server's
    let A := i.members.filter (fun x => c.server.contains x)
    let B := i.members.filter (fun x => !c.server.contains x)
    let C := U.filter (fun x => c.server.contains x)
    let D1 := U.filter (fun x => !c.server.contains x && c.excused.contains x)
    let D2 := U.filter (fun x => !c.server.contains x && !c.excused.contains x)
    have hM : i.members.length = A.length + B.length := ex_len_split _ _
    have hU2 : U.length = C.length + (U.filter (fun x => !c.server.contains x)).length := ex_len_split _ _
    have hD : (U.filter (fun x => !c.server.contains x)).length = D1.length + D2.length := by
      rw [ex_len_split (U.filter (fun x => !c.server.contains x)) (fun x => c.excused.contains x),
        List.filter_filter, List.filter_filter]
      simp only [D1, D2, Bool.and_comm]
    have hAC : A.length + C.length ≤ c.server.length := by
      have hnd : (A ++ C).Nodup := by
        rw [List.nodup_append]
        refine ⟨hMnd.filter _, hU.filter _, fun x hx y hy hxy => ?_⟩
        subst hxy
        exact hdisj x (List.mem_filter.mp hx).1 (List.mem_filter.mp hy).1
      have := ex_length_le_of_subset hnd (m := c.server) (fun x hx => by
        rcases List.mem_append.mp hx with h | h <;> simpa using (List.mem_filter.mp h).2)
      simpa using this
    have hBD : B.length + D1.length ≤ c.excused.length := by
      have hnd : (B ++ D1).Nodup := by
        rw [List.nodup_append]
        refine ⟨hMnd.filter _, hU.filter _, fun x hx y hy hxy => ?_⟩
        subst hxy
        exact hdisj x (List.mem_filter.mp hx).1 (List.mem_filter.mp hy).1
      have := ex_length_le_of_subset hnd (m := c.excused) (fun x hx => by
        rcases List.mem_append.mp hx with h | h
        · obtain ⟨hm, hs⟩ := List.mem_filter.mp h
          by_cases hE : x ∈ c.excused
          · exact hE
          · have hns : x ∉ c.server := by simpa using hs
            exact absurd ((hag x (CounterIndex.known_of_mem hm) (fun hx' => hE (hexP x hx'))).mp hm) hns
        · obtain ⟨_, hs⟩ := List.mem_filter.mp h
          simp only [Bool.and_eq_true] at hs
          simpa using hs.2)
      simpa using this
    have hD2 : D2.length ≤ (U.filter fun x => !w.exemptB c x && !c.server.contains x).length :=
      ex_filter_length_le (fun x _ hx => by
        have h' : x ∉ c.server ∧ x ∉ c.excused := by simpa using hx
        rw [hexB x]
        simp [h'.1, h'.2])
    omega
  · -- the server's above the count
    let S1 := c.server.filter (fun x => i.members.contains x || U.contains x)
    let S2 := c.server.filter (fun x => !(i.members.contains x || U.contains x))
    have hS : c.server.length = S1.length + S2.length := ex_len_split _ _
    have hS1 : S1.length ≤ i.members.length + U.length := by
      have := ex_length_le_of_subset (l := S1) (hSnd.filter _) (m := i.members ++ U) (fun x hx => by
        obtain ⟨_, h⟩ := List.mem_filter.mp hx
        have h' : x ∈ i.members ∨ x ∈ U := by simpa using h
        rcases h' with h' | h'
        · exact List.mem_append_left _ h'
        · exact List.mem_append_right _ h')
      simpa using this
    have hS2 : S2.length = (S2.filter (fun x => c.excused.contains x)).length +
        (S2.filter (fun x => !c.excused.contains x)).length := ex_len_split _ _
    have hS2a : (S2.filter (fun x => c.excused.contains x)).length ≤ c.excused.length :=
      ex_length_le_of_subset ((hSnd.filter _).filter _) (fun x hx => by
        simpa using (List.mem_filter.mp hx).2)
    have hS2b : (S2.filter (fun x => !c.excused.contains x)).length ≤
        (c.server.filter fun x => !i.known x && !w.exemptB c x && !U.contains x).length := by
      rw [List.filter_filter]
      refine ex_filter_length_le (fun x hx h => ?_)
      have h' : x ∉ c.excused ∧ x ∉ i.members ∧ x ∉ U := by simpa using h
      have hk : i.known x = false := by
        cases hk : i.known x
        · rfl
        · exact absurd ((hag x hk (fun hx' => h'.1 (hexP x hx'))).mpr hx) h'.2.1
      rw [hexB x]
      simp [hk, h'.1, h'.2.2]
    omega

/-- The budget: in every reachable world, a confirmed key with no read-all stored, nothing in flight and nothing read
locally counts within twice its excused ids of the server's count. The seeded sessions see it within once (batch 7's
measure); the tight bound needs D5 to charge an excused id's own disagreement as well. -/
theorem counters_budget {w : UWorld} (h : UReachable w) : ∀ c ∈ w.ct.chats, ∀ i, c.index = some i →
    i.confirmed = true → c.readAll = none → w.ct.inFlight c.key = [] → c.pendingReads = [] →
    i.count ≤ c.server.length + 2 * c.excused.length ∧ c.server.length ≤ i.count + 2 * c.excused.length := by
  intro c hc i hi hconf hra hfl hpr
  obtain ⟨U, e, hU, hcand, hcount, hbud⟩ := ctCount_always h c hc i hi hconf hra
  have hb := ctBase_always h
  have hag := ctAgree_always h
  have hok := (uInv_always h).chats
  exact count_within_budget (hok c hc i hi) (hb.server c hc)
    (fun id hk hne => hag c hc i hi hra id hk hne) hfl hpr ((ctCountInv_always h).shape c hc).exNodup
    hU hcand hcount hbud

end Model
