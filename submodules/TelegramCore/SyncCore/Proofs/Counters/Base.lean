import Proofs.Counters.Safety

/-!
The unread counters' base invariant (unread counters plan 4, Task 3): the layer every later safety layer reads, the
Props of the Boolean clauses the seeded sessions check (`CounterWorld.ctInvB`):

- `CtChat.ServerOk`: the server's ids each once, within `[1, top]`;
- `CtChat.HolesOk`: every hole of the key's index within `[1, top]`;
- `CtChat.PendingOk`: a pending local read once, and not a member unless excused;
- `CtChat.EventsOk` and `CounterWorld.Fresh`: the ghost order: each id's latest event once, every event, push and
  recorded answer placed below the next event;
- `CounterWorld.PushTruth`: a push in flight is not newer than its id's latest event, and when it is that event the
  server counts the id exactly as the push says;
- `CounterWorld.RowTops`: a recorded confirmation's top is within its key's (a confirmation's reset writes the hole
  `[1, top]`).

`ctBase_always`: every reachable world has them.
-/

namespace Model

open SyncCore SyncCore.Counters

theorem nodup_single (a : Nat) : [a].Nodup := List.pairwise_singleton _ a

theorem not_mem_of_contains_false {l : List Nat} {a : Nat} (h : l.contains a = false) : a ∉ l := fun hm => by
  rw [List.contains_iff_mem.mpr hm] at h; cases h

theorem contains_false_of_not_mem {l : List Nat} {a : Nat} (h : a ∉ l) : l.contains a = false := by
  cases hc : l.contains a
  · rfl
  · exact absurd (List.contains_iff_mem.mp hc) h

/-- The server's ids, each once, within `[1, top]`. -/
def CtChat.ServerOk (c : CtChat) : Prop := c.server.Nodup ∧ ∀ id ∈ c.server, 1 ≤ id ∧ id ≤ c.top

/-- Every hole within `[1, top]`. -/
def CounterIndex.HolesWithin (i : CounterIndex) (top : Nat) : Prop := ∀ h ∈ i.holes, 1 ≤ h.1 ∧ h.2 ≤ top

/-- The key's index's holes within its top. -/
def CtChat.HolesOk (c : CtChat) : Prop := ∀ i, c.index = some i → i.HolesWithin c.top

/-- A pending local read: once, and not a member unless excused. -/
def CtChat.PendingOk (c : CtChat) : Prop :=
  c.pendingReads.Nodup ∧ ∀ id ∈ c.pendingReads, ∀ i, c.index = some i → id ∈ i.members → id ∈ c.excused

/-- Each id's latest event once, placed below `seq`. -/
def CtChat.EventsOk (c : CtChat) (seq : Nat) : Prop := (c.lastEvent.map (·.1)).Nodup ∧ ∀ e ∈ c.lastEvent, e.2 < seq

/-- Every push placed below the next event, every recorded answer at most it. -/
def CounterWorld.Fresh (w : CounterWorld) : Prop := (∀ p ∈ w.pushes, p.seq < w.seq) ∧ ∀ a ∈ w.answeredAts, a ≤ w.seq

/-- A push of `c`'s key is not newer than its id's latest event, and when it is that event the server counts the id
exactly as the push says. -/
def CtChat.PushTruthAt (c : CtChat) (p : CtPush) : Prop :=
  ∃ s, (p.id, s) ∈ c.lastEvent ∧ p.seq ≤ s ∧ (s = p.seq → (p.id ∈ c.server ↔ p.kind = .member))

/-- Every push in flight is its key's and true of it. -/
def CounterWorld.PushTruth (w : CounterWorld) : Prop :=
  ∀ p ∈ w.pushes, ∃ c, w.chatOf p.key = some c ∧ c.PushTruthAt p

/-- A recorded confirmation's top is within its key's. -/
def CounterWorld.RowTops (w : CounterWorld) : Prop :=
  ∀ a ∈ w.answered, ∀ rows, a.2 = .confirm rows → ∀ r ∈ rows, ∀ c, w.chatOf r.key = some c → r.top ≤ c.top

structure CtBase (w : CounterWorld) : Prop where
  keys : (w.chats.map (·.key)).Nodup
  server : ∀ c ∈ w.chats, c.ServerOk
  holes : ∀ c ∈ w.chats, c.HolesOk
  pending : ∀ c ∈ w.chats, c.PendingOk
  events : ∀ c ∈ w.chats, c.EventsOk w.seq
  fresh : w.Fresh
  pushes : w.PushTruth
  rows : w.RowTops

/-! ### The index: holes stay within a top, members come only from where they are put -/

namespace CounterIndex

theorem write_holes (i : CounterIndex) (count : Nat) (confirmed cm rp : Bool) :
    (i.write count confirmed cm rp).holes = i.holes ∨ (i.write count confirmed cm rp).holes = [] := by
  unfold write; dsimp only
  split
  · exact Or.inl rfl
  · split
    · exact Or.inr rfl
    · exact Or.inl rfl

theorem write_members (i : CounterIndex) (count : Nat) (confirmed cm rp : Bool) :
    (i.write count confirmed cm rp).members = i.members := by
  unfold write; dsimp only
  split
  · rfl
  · split <;> rfl

theorem HolesWithin.of_sub {i j : CounterIndex} {t : Nat} (h : i.HolesWithin t) (hs : j.holes = i.holes ∨ j.holes = []) :
    j.HolesWithin t := by
  rcases hs with hs | hs <;> intro x hx <;> rw [hs] at hx
  · exact h x hx
  · cases hx

theorem write_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (count : Nat) (confirmed cm rp : Bool) :
    (i.write count confirmed cm rp).HolesWithin t := h.of_sub (write_holes ..)

theorem setMemberWith_holes (answerIds resetIds : List Nat) (rp : Bool) (i : CounterIndex) (id : Nat) (b : Bool) :
    (setMemberWith answerIds resetIds rp i id b).holes = i.holes ∨
      (setMemberWith answerIds resetIds rp i id b).holes = [] := by
  unfold setMemberWith
  split
  · exact Or.inl rfl
  · exact Or.inl rfl
  · split
    · exact write_holes _ _ _ _ _
    · exact write_holes _ _ _ _ _
  · split
    · exact write_holes _ _ _ _ _
    · exact write_holes _ _ _ _ _
  · exact write_holes _ _ _ _ _
  · exact write_holes _ _ _ _ _

theorem setMemberWith_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (answerIds resetIds : List Nat)
    (rp : Bool) (id : Nat) (b : Bool) : (setMemberWith answerIds resetIds rp i id b).HolesWithin t :=
  h.of_sub (setMemberWith_holes ..)

theorem foldl_setMemberWith_within (answerIds resetIds : List Nat) (rp b : Bool) {t : Nat} :
    ∀ (ids : List Nat) {i : CounterIndex}, i.HolesWithin t →
      (ids.foldl (fun j id => setMemberWith answerIds resetIds rp j id b) i).HolesWithin t
  | [], _, h => h
  | id :: ids, _, h => by
    simp only [List.foldl_cons]
    exact foldl_setMemberWith_within answerIds resetIds rp b ids (setMemberWith_within h _ _ _ _ _)

theorem delete_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (id : Nat) : (i.delete id).HolesWithin t := by
  unfold delete
  split
  · exact write_within (i := i.removeMember id) h _ _ _ _
  · split
    · exact h
    · split
      · exact h
      · split
        · exact write_within h _ _ _ _
        · exact write_within h _ _ _ _

theorem fillStats_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (sc : Option Nat) :
    (i.fillStats sc).HolesWithin t := by
  unfold fillStats
  split
  · exact write_within h _ _ _ _
  · split
    · exact write_within h _ _ _ _
    · split
      · exact write_within h _ _ _ _
      · exact write_within h _ _ _ _

theorem fill_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (lo hi : Nat) (ids : List Nat)
    (sc : Option Nat) : (i.fill lo hi ids sc).HolesWithin t := by
  unfold fill
  split
  · exact h
  · dsimp only
    apply fillStats_within
    intro p hp
    obtain ⟨q, hq, h1, h2', _, _⟩ := mem_subtractRange hp
    have hq' : 1 ≤ q.1 ∧ q.2 ≤ t :=
      foldl_setMemberWith_within _ _ _ _ _ (foldl_setMemberWith_within _ _ _ _ _ h) q hq
    exact ⟨Nat.le_trans hq'.1 h1, Nat.le_trans h2' hq'.2⟩

theorem setConfirmed_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (b : Bool) :
    (i.setConfirmed b).HolesWithin t := write_within h _ _ _ _

theorem touch_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) : i.touch.HolesWithin t := h

theorem finish_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) : i.finish.HolesWithin t := by
  unfold finish
  split
  · intro x hx; cases hx
  · exact h

theorem resetFrom_within (version top count : Nat) (confirmed : Bool) (ms : List Nat) {t : Nat} (ht : top ≤ t) :
    (resetFrom version top count confirmed ms).HolesWithin t := by
  unfold resetFrom
  dsimp only
  apply finish_within; apply foldl_setMemberWith_within; apply write_within
  intro p hp
  dsimp only at hp
  split at hp
  · simp only [List.mem_singleton] at hp; subst hp; exact ⟨Nat.le_refl 1, ht⟩
  · cases hp

theorem zeroed_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) : i.zeroed.HolesWithin t := by
  unfold zeroed
  split
  · exact h
  · exact resetFrom_within _ _ _ _ _ (Nat.zero_le _)

theorem setMember_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (id : Nat) (b : Bool) :
    (i.setMember id b).HolesWithin t := setMemberWith_within h _ _ _ _ _

theorem mem_setMemberWith {answerIds resetIds : List Nat} {rp : Bool} {i : CounterIndex} {id : Nat} {b : Bool}
    {x : Nat} (hx : x ∈ (setMemberWith answerIds resetIds rp i id b).members) : x ∈ i.members ∨ (b = true ∧ x = id) := by
  unfold setMemberWith at hx
  split at hx
  · exact Or.inl hx
  · exact Or.inl hx
  · split at hx
    · rw [write_members] at hx; exact Or.inl (List.mem_of_mem_erase hx)
    · rw [write_members] at hx; exact Or.inl (List.mem_of_mem_erase hx)
  · split at hx
    · rw [write_members] at hx
      rcases mem_insertSorted.mp hx with rfl | hx
      · exact Or.inr ⟨rfl, rfl⟩
      · exact Or.inl hx
    · rw [write_members] at hx
      rcases mem_insertSorted.mp hx with rfl | hx
      · exact Or.inr ⟨rfl, rfl⟩
      · exact Or.inl hx
  · rw [write_members] at hx
    rcases mem_insertSorted.mp hx with rfl | hx
    · exact Or.inr ⟨rfl, rfl⟩
    · exact Or.inl hx
  · rw [write_members] at hx; exact Or.inl (List.mem_of_mem_erase hx)

theorem not_mem_of_prior {i : CounterIndex} {id : Nat} (hp : i.prior id ≠ .member) : id ∉ i.members := by
  intro hm
  apply hp
  have : i.members.contains id = true := List.contains_iff_mem.mpr hm
  unfold prior; rw [if_pos this]

theorem not_mem_setMemberWith {answerIds resetIds : List Nat} {rp : Bool} {i : CounterIndex} {id : Nat} {b : Bool}
    (hb : b = false) (hs : i.members.Pairwise (· < ·)) : id ∉ (setMemberWith answerIds resetIds rp i id b).members := by
  intro hx
  unfold setMemberWith at hx
  split at hx
  · cases hb
  · rename_i hp; exact not_mem_of_prior (by rw [hp]; decide) hx
  · split at hx
    · rw [write_members] at hx; exact ((mem_erase_sorted hs).mp hx).1 rfl
    · rw [write_members] at hx; exact ((mem_erase_sorted hs).mp hx).1 rfl
  · cases hb
  · cases hb
  · rw [write_members] at hx; exact ((mem_erase_sorted hs).mp hx).1 rfl

theorem not_mem_setMemberWith_false {answerIds resetIds : List Nat} {rp : Bool} {i : CounterIndex} {id : Nat}
    (hs : i.members.Pairwise (· < ·)) : id ∉ (setMemberWith answerIds resetIds rp i id false).members :=
  not_mem_setMemberWith rfl hs

theorem mem_delete {i : CounterIndex} {id x : Nat} (hx : x ∈ (i.delete id).members) : x ∈ i.members := by
  unfold delete at hx
  split at hx
  · rw [write_members] at hx; exact List.mem_of_mem_erase hx
  · split at hx
    · exact hx
    · split at hx
      · exact hx
      · split at hx
        · rw [write_members] at hx; exact hx
        · rw [write_members] at hx; exact hx

theorem fillStats_members (i : CounterIndex) (sc : Option Nat) : (i.fillStats sc).members = i.members := by
  unfold fillStats
  split
  · exact write_members ..
  · split
    · exact write_members ..
    · split
      · exact write_members ..
      · exact write_members ..

theorem foldl_false_members {answerIds resetIds : List Nat} {rp : Bool} (hr : resetIds = []) :
    ∀ (L : List Nat) {i : CounterIndex}, i.Inv → ∀ x ∈ (L.foldl (fun j id => setMemberWith answerIds resetIds rp j id
      false) i).members, x ∈ i.members ∧ x ∉ L
  | [], _, _ => fun _ hx => ⟨hx, List.not_mem_nil⟩
  | y :: ys, i, h => fun x hx => by
    simp only [List.foldl_cons] at hx
    have hy := setMemberWith_inv h answerIds resetIds rp y false (fun _ => hr)
    obtain ⟨hx1, hx2⟩ := foldl_false_members hr ys hy x hx
    refine ⟨?_, ?_⟩
    · rcases mem_setMemberWith hx1 with h1 | ⟨h1, _⟩
      · exact h1
      · cases h1
    · intro hmem
      rcases List.mem_cons.mp hmem with rfl | hmem
      · exact not_mem_setMemberWith_false h.2.2.1 hx1
      · exact hx2 hmem

theorem foldl_true_members {answerIds resetIds : List Nat} {rp : Bool} :
    ∀ (L : List Nat) {i : CounterIndex} {x : Nat},
      x ∈ (L.foldl (fun j id => setMemberWith answerIds resetIds rp j id true) i).members → x ∈ i.members ∨ x ∈ L
  | [], _, _, hx => Or.inl hx
  | y :: ys, i, x, hx => by
    simp only [List.foldl_cons] at hx
    rcases foldl_true_members ys hx with hx | hx
    · rcases mem_setMemberWith hx with hx | ⟨_, rfl⟩
      · exact Or.inl hx
      · exact Or.inr (List.mem_cons_self ..)
    · exact Or.inr (List.mem_cons_of_mem _ hx)

theorem mem_foldl_insertSorted {x : Nat} : ∀ (l acc : List Nat), x ∈ l.foldl (fun l id => insertSorted id l) acc ↔
    x ∈ l ∨ x ∈ acc
  | [], acc => by simp
  | y :: ys, acc => by
    simp only [List.foldl_cons]
    rw [mem_foldl_insertSorted ys, mem_insertSorted]
    simp only [List.mem_cons]
    constructor
    · rintro (h | h | h) <;> simp_all
    · rintro ((h | h) | h) <;> simp_all

/-- A fill's members: the page's ids in its range, or a member before outside its range. -/
theorem fill_members {i : CounterIndex} (h : i.Inv) {lo hi : Nat} {ids : List Nat} {sc : Option Nat} {x : Nat}
    (hx : x ∈ (i.fill lo hi ids sc).members) :
    (x ∈ ids ∧ inRange lo hi x = true) ∨ (x ∈ i.members ∧ inRange lo hi x = false) := by
  unfold fill at hx
  split at hx
  · rename_i hlo
    refine Or.inr ⟨hx, ?_⟩
    unfold inRange; simp only [Bool.and_eq_false_iff, decide_eq_false_iff_not, Nat.not_le]
    by_cases hl : lo ≤ x
    · exact Or.inr (Nat.lt_of_lt_of_le hlo hl)
    · exact Or.inl (Nat.lt_of_not_le hl)
  · dsimp only at hx
    rw [fillStats_members] at hx
    rcases foldl_true_members _ hx with hx | hx
    · obtain ⟨hm, hl⟩ := foldl_false_members rfl _ h x hx
      cases hr : inRange lo hi x
      · exact Or.inr ⟨hm, rfl⟩
      · left
        cases hc : (List.foldl (fun l id => insertSorted id l) [] (List.filter (inRange lo hi) ids)).contains x
        · exfalso
          apply hl
          exact List.mem_filter.mpr ⟨hm, by simp only [hr, hc, Bool.not_false, Bool.and_self]⟩
        · have := (mem_foldl_insertSorted _ _).mp (List.contains_iff_mem.mp hc)
          simp only [List.not_mem_nil, or_false, List.mem_filter] at this
          exact ⟨this.1, rfl⟩
    · left
      have := (mem_foldl_insertSorted _ _).mp hx
      simp only [List.not_mem_nil, or_false, List.mem_filter] at this
      exact this

end CounterIndex

/-! ### Finding a key, and a change of a key that keeps its server side -/

namespace CounterWorld

theorem chatOf_update (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hf : ∀ c, (f c).key = c.key) (k' : Key) :
    (w.update k f).chatOf k' = (w.chatOf k').map fun c => if k' == k then f c else c := by
  unfold chatOf update
  rw [List.find?_map]
  have hp : ((fun c : CtChat => c.key == k') ∘ fun c => if c.key == k then f c else c) = fun c => c.key == k' := by
    funext c; simp only [Function.comp]; split <;> simp [hf]
  rw [hp]
  cases hfind : w.chats.find? (·.key == k') with
  | none => rfl
  | some c =>
    have := List.find?_some hfind
    simp only [beq_iff_eq] at this
    simp [this]

theorem chatOf_mem {w : CounterWorld} {k : Key} {c : CtChat} (h : w.chatOf k = some c) : c ∈ w.chats ∧ c.key = k :=
  ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem eq_of_nodup_map {α β : Type} {g : α → β} : ∀ {l : List α}, (l.map g).Nodup → ∀ {a b : α}, a ∈ l → b ∈ l →
    g a = g b → a = b
  | [], _, _, _, ha, _, _ => absurd ha (List.not_mem_nil)
  | x :: xs, h, a, b, ha, hb, hab => by
    rw [List.map_cons, List.nodup_cons] at h
    rcases List.mem_cons.mp ha with rfl | ha'
    · rcases List.mem_cons.mp hb with rfl | hb'
      · rfl
      · exact absurd (hab ▸ List.mem_map_of_mem hb') h.1
    · rcases List.mem_cons.mp hb with rfl | hb'
      · exact absurd (hab.symm ▸ List.mem_map_of_mem ha') h.1
      · exact eq_of_nodup_map h.2 ha' hb' hab

/-- With distinct keys, the key `k` is one chat. -/
theorem chatOf_unique {w : CounterWorld} (hk : (w.chats.map (·.key)).Nodup) {k : Key} {c c0 : CtChat}
    (hc : c ∈ w.chats) (hck : c.key = k) (h0 : w.chatOf k = some c0) : c = c0 := by
  obtain ⟨hm0, hk0⟩ := chatOf_mem h0
  exact eq_of_nodup_map hk hc hm0 (hck.trans hk0.symm)

theorem update_chats_mem {w : CounterWorld} {k : Key} {f : CtChat → CtChat} {c : CtChat}
    (h : c ∈ (w.update k f).chats) : ∃ c0 ∈ w.chats, c = if c0.key == k then f c0 else c0 := by
  unfold update at h
  obtain ⟨c0, hc0, rfl⟩ := List.mem_map.mp h
  exact ⟨c0, hc0, rfl⟩

end CounterWorld

/-- A change of a key that keeps its server side and its ghost order: only the store's side moves. -/
structure CtChat.Frame (f : CtChat → CtChat) : Prop where
  key : ∀ c, (f c).key = c.key
  server : ∀ c, (f c).server = c.server
  top : ∀ c, (f c).top = c.top
  lastEvent : ∀ c, (f c).lastEvent = c.lastEvent

theorem CtChat.PushTruthAt.frame {c d : CtChat} {p : CtPush} (h : c.PushTruthAt p) (hs : d.server = c.server)
    (hl : d.lastEvent = c.lastEvent) : d.PushTruthAt p := by
  unfold CtChat.PushTruthAt; rw [hs, hl]; exact h

theorem CounterIndex.HolesWithin.mono {i : CounterIndex} {t t' : Nat} (h : i.HolesWithin t) (ht : t ≤ t') :
    i.HolesWithin t' := fun x hx => ⟨(h x hx).1, Nat.le_trans (h x hx).2 ht⟩

theorem CtChat.PendingOk.excused {c d : CtChat} (h : c.PendingOk) (hr : d.pendingReads = c.pendingReads)
    (hi : d.index = c.index) (he : ∀ x ∈ c.excused, x ∈ d.excused) : d.PendingOk := by
  refine ⟨hr ▸ h.1, fun id hid i hi' hm => he _ (h.2 id (hr ▸ hid) i (hi ▸ hi') hm)⟩

theorem mem_excuseAll_of {x : Nat} : ∀ {ids acc : List Nat}, x ∈ ids ∨ x ∈ acc → x ∈ excuseAll acc ids
  | [], _, h => by
    unfold excuseAll; rcases h with h | h
    · cases h
    · exact h
  | y :: ys, acc, h => by
    unfold excuseAll
    simp only [List.foldl_cons]
    apply mem_excuseAll_of (ids := ys)
    rcases h with h | h
    · rcases List.mem_cons.mp h with rfl | h
      · right
        split
        · rename_i hc; exact List.contains_iff_mem.mp hc
        · exact List.mem_append_right _ (List.mem_singleton_self _)
      · exact Or.inl h
    · right
      split
      · exact h
      · exact List.mem_append_left _ h

theorem mem_excuseAll {l ids : List Nat} {x : Nat} (h : x ∈ l) : x ∈ excuseAll l ids := mem_excuseAll_of (Or.inr h)

theorem mem_excuseAll_ids {l ids : List Nat} {x : Nat} (h : x ∈ ids) : x ∈ excuseAll l ids :=
  mem_excuseAll_of (Or.inl h)

/-! ### Each change of a key: its server side kept, its holes within its top, its pending reads' rule -/

namespace CtChat

theorem pendingOk_of_nil {c : CtChat} (h : c.pendingReads = []) : c.PendingOk :=
  ⟨by rw [h]; exact List.nodup_nil, fun id hid => by rw [h] at hid; cases hid⟩

theorem frame_withIndex (g : CounterIndex → CounterIndex) : Frame (fun c => c.withIndex g) :=
  ⟨fun _ => rfl, fun _ => rfl, fun _ => rfl, fun _ => rfl⟩

theorem withIndex_holesOk {c : CtChat} (h : c.HolesOk) {g : CounterIndex → CounterIndex}
    (hg : ∀ i, i.HolesWithin c.top → (g i).HolesWithin c.top) : (c.withIndex g).HolesOk := by
  intro i hi
  simp only [withIndex, Option.map_eq_some_iff] at hi
  obtain ⟨j, hj, rfl⟩ := hi
  exact hg j (h j hj)

theorem withIndex_pendingOk {c : CtChat} (h : c.PendingOk) {g : CounterIndex → CounterIndex}
    (hg : ∀ i x, x ∈ (g i).members → x ∈ i.members) : (c.withIndex g).PendingOk := by
  refine ⟨h.1, fun id hid i hi hm => ?_⟩
  simp only [withIndex, Option.map_eq_some_iff] at hi
  obtain ⟨j, hj, rfl⟩ := hi
  exact h.2 id hid j hj (hg j id hm)

theorem setConfirmed_members (i : CounterIndex) (b : Bool) (x : Nat) (hx : x ∈ (i.setConfirmed b).members) :
    x ∈ i.members := by
  unfold CounterIndex.setConfirmed at hx; rwa [CounterIndex.write_members] at hx

theorem resetTo_holesOk {c : CtChat} {count top : Nat} (ht : top ≤ c.top) (tc : Bool) (at' : Nat) :
    (c.resetTo count top tc at').HolesOk := by
  intro i hi
  simp only [resetTo, Option.some.injEq] at hi
  subst hi
  exact CounterIndex.resetFrom_within _ _ _ _ _ ht

theorem writeAnswer_holesOk {c : CtChat} (h : c.HolesOk) {top : Nat} (ht : top ≤ c.top) (kind : WriteKind)
    (count : Nat) (tc : Bool) (at' : Nat) : (c.writeAnswer kind count top tc at').HolesOk := by
  unfold writeAnswer
  split
  · exact h
  · split
    · exact withIndex_holesOk h (fun i hi => CounterIndex.setConfirmed_within hi _)
    · split
      · split
        · exact withIndex_holesOk h (fun i hi => CounterIndex.setConfirmed_within hi _)
        · exact resetTo_holesOk ht _ _
      · exact resetTo_holesOk ht _ _

theorem writeAnswer_pendingOk {c : CtChat} (h : c.PendingOk) (kind : WriteKind) (count top : Nat) (tc : Bool)
    (at' : Nat) : (c.writeAnswer kind count top tc at').PendingOk := by
  unfold writeAnswer
  split
  · exact h
  · split
    · exact withIndex_pendingOk h (setConfirmed_members · _)
    · rename_i hnp
      have hnil : c.pendingReads = [] := by
        cases hr : c.pendingReads with
        | nil => rfl
        | cons a l => exfalso; apply hnp; simp [pending, hr]
      apply pendingOk_of_nil
      split
      · split <;> exact hnil
      · exact hnil

theorem frame_writeAnswer (kind : WriteKind) (count top : Nat) (tc : Bool) (at' : Nat) :
    Frame (fun c => c.writeAnswer kind count top tc at') := by
  refine ⟨fun c => ?_, fun c => ?_, fun c => ?_, fun c => ?_⟩ <;>
    (unfold writeAnswer; split; rfl; split; rfl; split; split <;> rfl; rfl)

/-- `applyPush`'s first step: what it excuses. -/
def applyPushPre (c : CtChat) (p : CtPush) : CtChat :=
  if c.index.isNone || CounterWorld.staleFor c p then
    { c with excused := excuseAll c.excused [p.id] } else c

/-- A kept-out push's index step (`CounterWorld.keptOut`): `seen`, the version moved (a server change the index did not
take), then unconfirmed. -/
def keptStep (p : CtPush) (i : CounterIndex) : CounterIndex := (i.setMember p.id false).touch.setConfirmed false

theorem applyPush_eq (c : CtChat) (p : CtPush) : CounterWorld.applyPush c p =
    if CounterWorld.keptOut c p then (applyPushPre c p).withIndex (keptStep p) else match p.kind with
    | .member => (applyPushPre c p).withIndex (·.setMember p.id true)
    | .seen => (applyPushPre c p).withIndex (·.setMember p.id false)
    | .deleted => (applyPushPre c p).withIndex (·.delete p.id) := by
  unfold CounterWorld.applyPush applyPushPre keptStep
  by_cases hk : CounterWorld.keptOut c p
  · simp only [hk, if_true]
    split <;> simp [withIndex, Option.map_map, Function.comp_def]
  · simp only [hk, Bool.false_eq_true, if_false]
    rfl

theorem applyPushPre_parts (c : CtChat) (p : CtPush) :
    (applyPushPre c p).key = c.key ∧ (applyPushPre c p).server = c.server ∧ (applyPushPre c p).top = c.top ∧
      (applyPushPre c p).lastEvent = c.lastEvent ∧ (applyPushPre c p).index = c.index ∧
      (applyPushPre c p).pendingReads = c.pendingReads ∧ (∀ x ∈ c.excused, x ∈ (applyPushPre c p).excused) := by
  unfold applyPushPre
  split
  · exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, fun x hx => mem_excuseAll hx⟩
  · exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, fun x hx => hx⟩

theorem keptStep_members (p : CtPush) (i : CounterIndex) (x : Nat) (hx : x ∈ (keptStep p i).members) :
    x ∈ i.members := by
  unfold keptStep at hx
  have hx' : x ∈ (i.setMember p.id false).members := setConfirmed_members (i.setMember p.id false).touch _ _ hx
  rcases CounterIndex.mem_setMemberWith hx' with hx'' | ⟨hb, _⟩
  · exact hx''
  · cases hb

theorem frame_applyPush (p : CtPush) : Frame (fun c => CounterWorld.applyPush c p) := by
  refine ⟨fun c => ?_, fun c => ?_, fun c => ?_, fun c => ?_⟩ <;> rw [applyPush_eq] <;>
    (have := applyPushPre_parts c p; split; simp [withIndex, this]; split <;> simp [withIndex, this])

theorem keptStep_within {i : CounterIndex} {t : Nat} (h : i.HolesWithin t) (p : CtPush) :
    (keptStep p i).HolesWithin t :=
  CounterIndex.setConfirmed_within (CounterIndex.touch_within (CounterIndex.setMember_within h _ _)) _

theorem applyPush_holesOk {c : CtChat} (h : c.HolesOk) (p : CtPush) : (CounterWorld.applyPush c p).HolesOk := by
  obtain ⟨_, _, ht, _, hi, _, _⟩ := applyPushPre_parts c p
  have h1 : (applyPushPre c p).HolesOk := by unfold HolesOk; rw [hi, ht]; exact h
  rw [applyPush_eq]
  split
  · exact withIndex_holesOk h1 (fun i hi => keptStep_within hi p)
  split
  · exact withIndex_holesOk h1 (fun i hi => CounterIndex.setMember_within hi _ _)
  · exact withIndex_holesOk h1 (fun i hi => CounterIndex.setMember_within hi _ _)
  · exact withIndex_holesOk h1 (fun i hi => CounterIndex.delete_within hi _)

theorem applyPush_pendingOk {c : CtChat} (h : c.PendingOk) (p : CtPush) : (CounterWorld.applyPush c p).PendingOk := by
  obtain ⟨_, _, _, _, hi, hr, he⟩ := applyPushPre_parts c p
  have h1 : (applyPushPre c p).PendingOk := h.excused hr hi he
  rw [applyPush_eq]
  split
  · exact withIndex_pendingOk h1 (fun i x hx => keptStep_members p i x hx)
  rename_i hkept
  split
  · rename_i hk
    refine ⟨h1.1, fun id hid i hi' hm => ?_⟩
    simp only [withIndex, Option.map_eq_some_iff] at hi'
    obtain ⟨j, hj, rfl⟩ := hi'
    rcases CounterIndex.mem_setMemberWith hm with hm | ⟨_, rfl⟩
    · exact h1.2 id hid j hj hm
    · have hid' : p.id ∈ (c.applyPushPre p).pendingReads := hid
      rw [hr] at hid'
      exfalso; apply hkept
      unfold CounterWorld.keptOut
      simp [hk]; exact hid'
  · exact withIndex_pendingOk h1 (fun i x hx => by
      rcases CounterIndex.mem_setMemberWith hx with hx | ⟨hb, _⟩
      · exact hx
      · cases hb)
  · exact withIndex_pendingOk h1 (fun i x hx => CounterIndex.mem_delete hx)

end CtChat

/-- `CtBase` reads the chats, the next event's place, the pushes and the recorded answers only. -/
theorem CtBase.of {w w' : CounterWorld} (hb : CtBase w) (hc : w'.chats = w.chats) (hs : w'.seq = w.seq)
    (hp : ∀ p ∈ w'.pushes, p ∈ w.pushes) (ha : ∀ a ∈ w'.answered, a ∈ w.answered) : CtBase w' := by
  have hchat : ∀ k, w'.chatOf k = w.chatOf k := fun k => by unfold CounterWorld.chatOf; rw [hc]
  refine ⟨hc ▸ hb.keys, hc ▸ hb.server, hc ▸ hb.holes, hc ▸ hb.pending, ?_, ⟨?_, ?_⟩, ?_, ?_⟩
  · rw [hc, hs]; exact hb.events
  · intro p hp'; rw [hs]; exact hb.fresh.1 p (hp p hp')
  · intro a hat
    unfold CounterWorld.answeredAts at hat
    obtain ⟨x, hx, hax⟩ := List.mem_flatMap.mp hat
    rw [hs]
    exact hb.fresh.2 a (List.mem_flatMap.mpr ⟨x, ha x hx, hax⟩)
  · intro p hp'
    obtain ⟨c, hc', ht⟩ := hb.pushes p (hp p hp')
    exact ⟨c, (hchat _).trans hc', ht⟩
  · intro a ha' rows hr r hrr c hc'
    exact hb.rows a (ha a ha') rows hr r hrr c ((hchat _).symm.trans hc')

/-- A change of key `k` that keeps its server side, its holes within its top and its pending reads' rule keeps the base
invariant. -/
theorem CtBase.update {w : CounterWorld} (hb : CtBase w) (k : Key) {f : CtChat → CtChat} (hf : CtChat.Frame f)
    (hh : ∀ c ∈ w.chats, c.key = k → c.HolesOk → (f c).HolesOk)
    (hp : ∀ c ∈ w.chats, c.key = k → c.PendingOk → (f c).PendingOk) : CtBase (w.update k f) := by
  have hg : ∀ c, (if c.key == k then f c else c).key = c.key := fun c => by split <;> simp [hf.key]
  have hchat := CounterWorld.chatOf_update w k hf.key
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · unfold CounterWorld.update; rw [List.map_map]
    have : ((·.key) ∘ fun c => if c.key == k then f c else c) = (·.key) := funext hg
    rw [this]; exact hb.keys
  · intro c hc
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem hc
    have := hb.server c0 hc0
    split
    · unfold CtChat.ServerOk; rw [hf.server, hf.top]; exact this
    · exact this
  · intro c hc
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem hc
    split
    · rename_i hk; exact hh c0 hc0 (by simpa using hk) (hb.holes c0 hc0)
    · exact hb.holes c0 hc0
  · intro c hc
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem hc
    split
    · rename_i hk; exact hp c0 hc0 (by simpa using hk) (hb.pending c0 hc0)
    · exact hb.pending c0 hc0
  · intro c hc
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem hc
    have := hb.events c0 hc0
    split
    · unfold CtChat.EventsOk; rw [hf.lastEvent]; exact this
    · exact this
  · exact hb.fresh
  · intro p hp'
    obtain ⟨c, hc, ht⟩ := hb.pushes p hp'
    refine ⟨if p.key == k then f c else c, by rw [hchat, hc]; rfl, ?_⟩
    split
    · exact ht.frame (hf.server c) (hf.lastEvent c)
    · exact ht
  · intro a ha rows hr r hrr c hc
    rw [hchat] at hc
    obtain ⟨c0, hc0, rfl⟩ := Option.map_eq_some_iff.mp hc
    have := hb.rows a ha rows hr r hrr c0 hc0
    split
    · rw [hf.top]; exact this
    · exact this

/-- `changeChat`: the change, and the ids it made known wrongly excused. -/
theorem CtBase.changeChat {w : CounterWorld} (hb : CtBase w) (k : Key) {f : CtChat → CtChat} (hf : CtChat.Frame f)
    (hh : ∀ c ∈ w.chats, c.key = k → c.HolesOk → (f c).HolesOk)
    (hp : ∀ c ∈ w.chats, c.key = k → c.PendingOk → (f c).PendingOk) : CtBase (w.changeChat k f) := by
  have hu := hb.update k (f := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) })
    ⟨fun c => hf.key c, fun c => hf.server c, fun c => hf.top c, fun c => hf.lastEvent c⟩
    (fun c hc hck hho => hh c hc hck hho)
    (fun c hc hck hpo => (hp c hc hck hpo).excused rfl rfl (fun x hx => mem_excuseAll hx))
  exact hu.of (CounterWorld.changeChat_parts w k f).2.1 rfl (fun _ h => h) (fun _ h => h)

/-! ### The moves -/

namespace CounterWorld

theorem feed_parts (w : CounterWorld) (x : Input Token) :
    (w.feed x).chats = w.chats ∧ (w.feed x).seq = w.seq ∧ (w.feed x).pushes = w.pushes ∧
      (w.feed x).answered = w.answered := by
  unfold feed; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem changeChat_mem {w : CounterWorld} {k : Key} {f : CtChat → CtChat} (hf : CtChat.Frame f) {c : CtChat}
    (h : c ∈ (w.changeChat k f).chats) : ∃ c0 ∈ w.chats, c.key = c0.key ∧ c.top = c0.top := by
  rw [(changeChat_parts w k f).2.1] at h
  obtain ⟨c0, hc0, rfl⟩ := update_chats_mem h
  refine ⟨c0, hc0, ?_⟩
  split
  · exact ⟨hf.key c0, hf.top c0⟩
  · exact ⟨rfl, rfl⟩

theorem chatOf_of_mem {w : CounterWorld} (hk : (w.chats.map (·.key)).Nodup) {c : CtChat} (hc : c ∈ w.chats) :
    w.chatOf c.key = some c := by
  have hs : (w.chats.find? (·.key == c.key)).isSome := List.find?_isSome.mpr ⟨c, hc, by simp⟩
  obtain ⟨c0, h0⟩ := Option.isSome_iff_exists.mp hs
  have := chatOf_unique hk hc rfl h0
  rw [← this] at h0; exact h0

end CounterWorld

theorem CtBase.foldl {α : Type} (g : CounterWorld → α → CounterWorld) (hg : ∀ acc x, CtBase acc → CtBase (g acc x)) :
    ∀ (l : List α) (acc : CounterWorld), CtBase acc → CtBase (l.foldl g acc)
  | [], _, h => h
  | x :: xs, acc, h => by simp only [List.foldl_cons]; exact CtBase.foldl g hg xs _ (hg acc x h)

theorem foldl_inv {α β : Type} (P : β → Prop) (g : β → α → β) :
    ∀ (l : List α), (∀ acc x, x ∈ l → P acc → P (g acc x)) → ∀ acc, P acc → P (l.foldl g acc)
  | [], _, _, h => h
  | x :: xs, hg, acc, h => by
    simp only [List.foldl_cons]
    exact foldl_inv P g xs (fun a y hy ha => hg a y (List.mem_cons_of_mem _ hy) ha) _ (hg acc x (List.mem_cons_self ..) h)

theorem frame_writePage (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) :
    ∃ f : CtChat → CtChat, CtChat.Frame f ∧ w.writePage k count top tc at' = w.changeChat k f ∧
      (∀ c, c.HolesOk → top ≤ c.top → (f c).HolesOk) ∧ (∀ c, c.PendingOk → (f c).PendingOk) := by
  unfold CounterWorld.writePage
  refine ⟨_, ?_, rfl, ?_, ?_⟩
  · refine ⟨fun c => ?_, fun c => ?_, fun c => ?_, fun c => ?_⟩ <;> dsimp only <;> split <;> (try split) <;>
      first
        | exact (CtChat.frame_writeAnswer .page count top tc at').key c
        | exact (CtChat.frame_writeAnswer .page count top tc at').server c
        | exact (CtChat.frame_writeAnswer .page count top tc at').top c
        | exact (CtChat.frame_writeAnswer .page count top tc at').lastEvent c
  · intro c hh ht
    have := CtChat.writeAnswer_holesOk hh ht .page count tc at'
    dsimp only; split <;> (try split) <;> exact this
  · intro c hp
    have := CtChat.writeAnswer_pendingOk hp .page count top tc at'
    dsimp only
    split
    · split
      · exact this.excused rfl rfl (fun x hx => mem_excuseAll hx)
      · exact this
    · exact this

theorem CtBase.writePage {w : CounterWorld} (hb : CtBase w) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat)
    (htop : ∀ c ∈ w.chats, c.key = k → top ≤ c.top) : CtBase (w.writePage k count top tc at') := by
  obtain ⟨f, hf, heq, hh, hp⟩ := frame_writePage w k count top tc at'
  rw [heq]
  exact hb.changeChat k hf (fun c hc hck hho => hh c hho (htop c hc hck)) (fun c _ _ hpo => hp c hpo)

theorem writePage_tops {w : CounterWorld} {k : Key} {count top : Nat} {tc : Bool} {at' : Nat} {c : CtChat}
    (h : c ∈ (w.writePage k count top tc at').chats) : ∃ c0 ∈ w.chats, c.key = c0.key ∧ c.top = c0.top := by
  obtain ⟨f, hf, heq, _, _⟩ := frame_writePage w k count top tc at'
  rw [heq] at h
  exact CounterWorld.changeChat_mem hf h

theorem CtBase.resetKey {w : CounterWorld} (hb : CtBase w) (k : Key) : CtBase (w.resetKey k) := by
  unfold CounterWorld.resetKey
  refine hb.changeChat k ⟨fun c => (CtChat.frame_writeAnswer _ _ _ _ _).key c,
    fun c => (CtChat.frame_writeAnswer _ _ _ _ _).server c, fun c => (CtChat.frame_writeAnswer _ _ _ _ _).top c,
    fun c => (CtChat.frame_writeAnswer _ _ _ _ _).lastEvent c⟩ ?_ ?_
  · intro c _ _ hh; exact CtChat.writeAnswer_holesOk hh (Nat.le_refl _) _ _ _ _
  · intro c _ _ hp; exact CtChat.writeAnswer_pendingOk hp _ _ _ _ _

theorem CtBase.unconfirmKey {w : CounterWorld} (hb : CtBase w) (k : Key) : CtBase (w.unconfirmKey k) := by
  unfold CounterWorld.unconfirmKey
  refine hb.changeChat k (CtChat.frame_withIndex _) ?_ ?_
  · intro c _ _ hh; exact CtChat.withIndex_holesOk hh (fun i hi => CounterIndex.setConfirmed_within hi _)
  · intro c _ _ hp; exact CtChat.withIndex_pendingOk hp (CtChat.setConfirmed_members · _)

theorem CtBase.resetListed {w : CounterWorld} (hb : CtBase w) (peers : List PeerId) : CtBase (w.resetListed peers) := by
  unfold CounterWorld.resetListed
  refine CtBase.foldl _ (fun acc c h => ?_) _ _ hb
  split
  · exact h.resetKey _
  · exact h.unconfirmKey _

theorem CtBase.commitConfirm {w : CounterWorld} (hb : CtBase w) (t : Token) (rows : List CtRow)
    (htop : ∀ r ∈ rows, ∀ c ∈ w.chats, c.key = r.key → r.top ≤ c.top) : CtBase (w.commitConfirm t rows) := by
  unfold CounterWorld.commitConfirm
  dsimp only
  have key := foldl_inv (fun acc : CounterWorld => CtBase acc ∧ ∀ r ∈ rows, ∀ c ∈ acc.chats, c.key = r.key → r.top ≤ c.top)
    (fun acc r => if (List.map (fun x => x.key)
        (List.filter (fun r => w.versionOf r.key != r.version) rows)).contains r.key then acc
      else acc.writePage r.key r.count r.top r.topCounted r.answeredAt) rows
    (fun acc r hr hacc => by
      split
      · exact hacc
      · refine ⟨hacc.1.writePage _ _ _ _ _ (fun c hc hck => hacc.2 r hr c hc hck), fun r' hr' c hc hck => ?_⟩
        obtain ⟨c0, hc0, hk0, ht0⟩ := writePage_tops hc
        rw [ht0]; exact hacc.2 r' hr' c0 hc0 (hk0 ▸ hck)) w ⟨hb, htop⟩
  exact key.1.of rfl rfl (fun _ h => h) (fun _ h => h)

theorem CtBase.commitFill {w : CounterWorld} (hb : CtBase w) (hok : CtChatsOk w.chats) (t : Token) (k : Key)
    (lo hi : Nat) (page : List Nat) (count at' : Nat) (version : Option Nat) :
    CtBase (w.commitFill t k lo hi page count at' version) := by
  unfold CounterWorld.commitFill
  split
  · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  · split
    · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
    · refine CtBase.of (w := w.changeChat k _) ?_ rfl rfl (fun _ h => h) (fun _ h => h)
      apply hb.changeChat
      · exact ⟨fun _ => rfl, fun _ => rfl, fun _ => rfl, fun _ => rfl⟩
      · intro c _ _ hh
        exact CtChat.withIndex_holesOk hh (fun i hi => CounterIndex.fill_within hi _ _ _ _)
      · intro c hc _ hp
        refine ⟨hp.1, fun id hid i hi hm => ?_⟩
        simp only [CtChat.withIndex, Option.map_eq_some_iff] at hi
        obtain ⟨j, hj, rfl⟩ := hi
        rcases CounterIndex.fill_members (hok c hc j hj) hm with ⟨hpage, _⟩ | ⟨hm', hr⟩
        · simp only [List.mem_filter, Bool.not_eq_true'] at hpage
          have hid' : id ∈ c.pendingReads := hid
          have := List.contains_iff_mem.mpr hid'
          rw [hpage.2] at this; cases this
        · show id ∈ (if c.index.isNone then c.excused else _)
          rw [hj]
          exact List.mem_filter.mpr ⟨hp.2 id hid j hj hm', by simp [hr]⟩

theorem CtBase.commitRead {w : CounterWorld} (hb : CtBase w) (t : Token) (k : Key) (version : Nat) :
    CtBase (w.commitRead t k version) := by
  unfold CounterWorld.commitRead
  split
  · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  · refine CtBase.of (w := w.changeChat k _) ?_ rfl rfl (fun _ h => h) (fun _ h => h)
    apply hb.changeChat
    · refine ⟨fun c => ?_, fun c => ?_, fun c => ?_, fun c => ?_⟩ <;> dsimp only <;> split <;> rfl
    · intro c _ _ hh
      dsimp only
      split
      · exact CtChat.withIndex_holesOk (CtChat.withIndex_holesOk hh (fun i hi => CounterIndex.setConfirmed_within hi _))
          (fun i hi => hi)
      · exact CtChat.withIndex_holesOk hh (fun i hi => hi)
    · intro c _ _ hp
      dsimp only
      split
      · exact CtChat.withIndex_pendingOk (CtChat.withIndex_pendingOk hp (CtChat.setConfirmed_members · _))
          (fun i x hx => hx)
      · exact CtChat.withIndex_pendingOk hp (fun i x hx => hx)

theorem CtBase.commitAnswer {w : CounterWorld} (hb : CtBase w) (hok : CtChatsOk w.chats) (t content : Token) :
    CtBase (w.commitAnswer t content) := by
  unfold CounterWorld.commitAnswer
  dsimp only
  have hw' : CtBase { w with answered := w.answered.filter (·.1 != content) } :=
    hb.of rfl rfl (fun _ h => h) (fun a ha => (List.mem_filter.mp ha).1)
  split
  · rename_i x rows ha
    apply hw'.commitConfirm
    intro r hr c hc hck
    have hmem := List.mem_of_find?_eq_some ha
    have hc' := CounterWorld.chatOf_of_mem hb.keys hc
    rw [hck] at hc'
    exact hb.rows _ hmem rows rfl r hr c hc'
  · exact hw'.commitFill hok _ _ _ _ _ _ _ _
  · exact hw'.commitRead _ _ _
  · exact hw'.of rfl rfl (fun _ h => h) (fun _ h => h)

theorem CtBase.performEffect {w : CounterWorld} (hb : CtBase w) (hok : CtChatsOk w.chats) (e : Effect Token) :
    CtBase (w.performEffect e) := by
  unfold CounterWorld.performEffect
  split
  · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  · split
    · exact hb.commitAnswer hok _ _
    · exact hb.commitAnswer hok _ _
    · exact hb.commitAnswer hok _ _
    · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)

theorem CtChat.eventsOk_touch {c : CtChat} {s : Nat} (h : c.EventsOk s) {ids : List Nat} (hids : ids.Nodup) :
    (c.touch ids s).EventsOk (s + 1) := by
  unfold CtChat.EventsOk CtChat.touch
  dsimp only
  refine ⟨?_, ?_⟩
  · rw [List.map_append, List.map_map]
    have hm : ((·.1) ∘ fun x : Nat => (x, s)) = id := funext fun _ => rfl
    rw [hm, List.map_id]
    refine List.nodup_append.mpr ⟨hids, (h.1.sublist (List.filter_sublist.map _)), ?_⟩
    intro a ha b hb hab
    subst hab
    obtain ⟨e, he, rfl⟩ := List.mem_map.mp hb
    have := (List.mem_filter.mp he).2
    simp only [Bool.not_eq_true'] at this
    exact not_mem_of_contains_false this ha
  · intro e he
    rcases List.mem_append.mp he with he | he
    · obtain ⟨x, _, rfl⟩ := List.mem_map.mp he; exact Nat.lt_succ_self s
    · exact Nat.lt_succ_of_lt (h.2 e (List.mem_filter.mp he).1)

/-- Moving key `k` by a server event, a read-all's answer or an acknowledgement: its ids `ids` touched at the current
place, whose server membership alone may change, its top kept or raised; then the next place moves on. -/
theorem CtBase.bump {w : CounterWorld} (hb : CtBase w) (k : Key) {f : CtChat → CtChat}
    (hkey : ∀ c, (f c).key = c.key)
    (hc : ∀ c ∈ w.chats, c.key = k → (f c).ServerOk ∧ (f c).HolesOk ∧ (f c).PendingOk ∧ c.top ≤ (f c).top ∧
      ∃ ids : List Nat, ids.Nodup ∧ (f c).lastEvent = (c.touch ids w.seq).lastEvent ∧
        ∀ x, x ∉ ids → (x ∈ (f c).server ↔ x ∈ c.server)) :
    CtBase { w.update k f with seq := w.seq + 1 } := by
  have hchat := CounterWorld.chatOf_update w k hkey
  have hg : ∀ c, (if c.key == k then f c else c).key = c.key := fun c => by split <;> simp [hkey]
  refine ⟨?_, ?_, ?_, ?_, ?_, ⟨?_, ?_⟩, ?_, ?_⟩
  · show ((w.update k f).chats.map (·.key)).Nodup
    unfold CounterWorld.update; rw [List.map_map]
    have : ((·.key) ∘ fun c => if c.key == k then f c else c) = (·.key) := funext hg
    rw [this]; exact hb.keys
  · intro c hc'
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem (k := k) (f := f) hc'
    split
    · rename_i hk; exact (hc c0 hc0 (by simpa using hk)).1
    · exact hb.server c0 hc0
  · intro c hc'
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem (k := k) (f := f) hc'
    split
    · rename_i hk; exact (hc c0 hc0 (by simpa using hk)).2.1
    · exact hb.holes c0 hc0
  · intro c hc'
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem (k := k) (f := f) hc'
    split
    · rename_i hk; exact (hc c0 hc0 (by simpa using hk)).2.2.1
    · exact hb.pending c0 hc0
  · intro c hc'
    obtain ⟨c0, hc0, rfl⟩ := CounterWorld.update_chats_mem (k := k) (f := f) hc'
    split
    · rename_i hk
      obtain ⟨_, _, _, _, ids, hids, hl, _⟩ := hc c0 hc0 (by simpa using hk)
      have := CtChat.eventsOk_touch (hb.events c0 hc0) hids
      unfold CtChat.EventsOk at this ⊢; rw [hl]; exact this
    · exact ⟨(hb.events c0 hc0).1, fun e he => Nat.lt_succ_of_lt ((hb.events c0 hc0).2 e he)⟩
  · intro p hp; exact Nat.lt_succ_of_lt (hb.fresh.1 p hp)
  · intro a ha; exact Nat.le_succ_of_le (hb.fresh.2 a ha)
  · intro p hp
    obtain ⟨c0, h0, ht⟩ := hb.pushes p hp
    refine ⟨if p.key == k then f c0 else c0, by show (w.update k f).chatOf p.key = _; rw [hchat, h0]; rfl, ?_⟩
    split
    · rename_i hk
      obtain ⟨hm0, hk0⟩ := CounterWorld.chatOf_mem h0
      obtain ⟨_, _, _, _, ids, _, hl, hiff⟩ := hc c0 hm0 (hk0.trans (by simpa using hk))
      obtain ⟨s, hs, hle, himp⟩ := ht
      have hlt := hb.fresh.1 p hp
      by_cases hid : p.id ∈ ids
      · refine ⟨w.seq, ?_, Nat.le_of_lt hlt, fun h => absurd h (Nat.ne_of_gt hlt)⟩
        rw [hl]; exact List.mem_append_left _ (List.mem_map.mpr ⟨p.id, hid, rfl⟩)
      · refine ⟨s, ?_, hle, fun h => (hiff p.id hid).trans (himp h)⟩
        rw [hl]
        refine List.mem_append_right _ (List.mem_filter.mpr ⟨hs, ?_⟩)
        simp only [Bool.not_eq_true']; exact contains_false_of_not_mem hid
    · exact ht
  · intro a ha rows hr r hrr c hc'
    have hc'' : (w.update k f).chatOf r.key = some c := hc'
    rw [hchat] at hc''
    obtain ⟨c0, h0, rfl⟩ := Option.map_eq_some_iff.mp hc''
    have := hb.rows a ha rows hr r hrr c0 h0
    split
    · rename_i hk
      obtain ⟨hm0, hk0⟩ := CounterWorld.chatOf_mem h0
      exact Nat.le_trans this (hc c0 hm0 (hk0.trans (by simpa using hk))).2.2.2.1
    · exact this

theorem CtBase.addPush {w : CounterWorld} (hb : CtBase w) (p : CtPush) (hs : p.seq < w.seq)
    (ht : ∃ c, w.chatOf p.key = some c ∧ c.PushTruthAt p) : CtBase { w with pushes := w.pushes ++ [p] } := by
  refine ⟨hb.keys, hb.server, hb.holes, hb.pending, hb.events, ⟨?_, hb.fresh.2⟩, ?_, hb.rows⟩
  · intro q hq
    rcases List.mem_append.mp hq with hq | hq
    · exact hb.fresh.1 q hq
    · rw [List.mem_singleton.mp hq]; exact hs
  · intro q hq
    rcases List.mem_append.mp hq with hq | hq
    · exact hb.pushes q hq
    · rw [List.mem_singleton.mp hq]; exact ht

theorem CtBase.addAnswer {w w' : CounterWorld} (hb : CtBase w) (a : Token × CtAnswer) (hc : w'.chats = w.chats)
    (hs : w'.seq = w.seq) (hp : w'.pushes = w.pushes) (ha : w'.answered = w.answered ++ [a])
    (hat : ∀ x, x ∈ CounterWorld.answeredAts { w with answered := [a] } → x ≤ w.seq)
    (hrows : ∀ rows, a.2 = .confirm rows → ∀ r ∈ rows, ∀ c, w.chatOf r.key = some c → r.top ≤ c.top) : CtBase w' := by
  have hchat : ∀ k, w'.chatOf k = w.chatOf k := fun k => by unfold CounterWorld.chatOf; rw [hc]
  refine ⟨hc ▸ hb.keys, hc ▸ hb.server, hc ▸ hb.holes, hc ▸ hb.pending, ?_, ⟨?_, ?_⟩, ?_, ?_⟩
  · rw [hc, hs]; exact hb.events
  · intro p hp'; rw [hs]; rw [hp] at hp'; exact hb.fresh.1 p hp'
  · intro x hx
    unfold CounterWorld.answeredAts at hx
    rw [ha, List.flatMap_append] at hx
    rw [hs]
    rcases List.mem_append.mp hx with hx | hx
    · exact hb.fresh.2 x hx
    · exact hat x hx
  · intro p hp'; rw [hp] at hp'
    obtain ⟨c, hc', ht⟩ := hb.pushes p hp'
    exact ⟨c, (hchat _).trans hc', ht⟩
  · intro a' ha' rows hr r hrr c hc'
    rw [ha] at ha'
    rw [hchat] at hc'
    rcases List.mem_append.mp ha' with ha' | ha'
    · exact hb.rows a' ha' rows hr r hrr c hc'
    · rw [List.mem_singleton.mp ha'] at hr; exact hrows rows hr r hrr c hc'

theorem CtBase.answerRequest {w : CounterWorld} (hb : CtBase w) (r : Token × Request × List (Key × Option Nat)) :
    CtBase (w.answerRequest r) := by
  unfold CounterWorld.answerRequest
  split
  · refine hb.addAnswer _ rfl rfl rfl rfl ?_ ?_
    · intro x hx
      simp only [CounterWorld.answeredAts, List.flatMap_cons, List.flatMap_nil, List.append_nil, List.map_map,
        List.mem_map] at hx
      obtain ⟨k, _, rfl⟩ := hx
      exact Nat.le_refl _
    · intro rows hr r hrr c hc
      simp only [CtAnswer.confirm.injEq] at hr
      subst hr
      obtain ⟨k, _, rfl⟩ := List.mem_map.mp hrr
      have hk : (w.row r.snd.snd k).key = k := rfl
      rw [hk] at hc
      simp only [CounterWorld.row, hc, Option.getD_some]
      exact Nat.le_refl _
  · refine hb.addAnswer _ rfl rfl rfl rfl ?_ ?_
    · intro x hx
      simp only [CounterWorld.answeredAts, List.flatMap_cons, List.flatMap_nil, List.append_nil,
        List.mem_singleton] at hx
      rw [hx]; exact Nat.le_refl _
    · intro rows hr; cases hr
  · rename_i k version _
    have hbump := hb.bump k
      (f := fun c =>
        { (c.touch c.server w.seq) with
          server := [], cleared := true,
          excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ w.memberPushes k) })
      (fun _ => rfl) (fun c hc _ => by
        refine ⟨⟨List.nodup_nil, fun x hx => by cases hx⟩, hb.holes c hc,
          (hb.pending c hc).excused rfl rfl (fun x hx => mem_excuseAll hx), Nat.le_refl _, c.server,
          (hb.server c hc).1, rfl, fun x hx => ?_⟩
        exact ⟨(fun h => by cases h), (fun h => absurd h hx)⟩)
    refine hbump.addAnswer (r.1, .read k version) rfl rfl rfl rfl ?_ ?_
    · intro x hx
      simp [CounterWorld.answeredAts] at hx
    · intro rows hr; cases hr

/-- An event's move of its key: `id` touched, the server changed by `server`, the top raised to `id`, the excuses grown
by `ex`; then the next place moves on. -/
theorem CtBase.eventBump {w : CounterWorld} (hb : CtBase w) (k : Key) (id : Nat) (server : List Nat → List Nat)
    (ex : List Nat → List Nat) (hex : ∀ l x, x ∈ l → x ∈ ex l) {c0 : CtChat} (h0 : w.chatOf k = some c0)
    (hs : (server c0.server).Nodup ∧ ∀ x ∈ server c0.server, 1 ≤ x ∧ x ≤ max c0.top id)
    (hm : ∀ x, x ≠ id → (x ∈ server c0.server ↔ x ∈ c0.server)) :
    CtBase { w.update k (fun c =>
      { (c.touch [id] w.seq) with
        server := server c.server, top := max c.top id, excused := ex c.excused }) with seq := w.seq + 1 } :=
  hb.bump k (fun _ => rfl) (fun c hc hck => by
    have hc0 := CounterWorld.chatOf_unique hb.keys hc hck h0
    subst hc0
    exact ⟨hs, fun i hi => ((hb.holes c hc) i hi).mono (Nat.le_max_left _ _),
      (hb.pending c hc).excused rfl rfl (fun x hx => hex _ x hx), Nat.le_max_left _ _, [id],
      nodup_single id, rfl, fun x hx => hm x (fun h => hx (h ▸ List.mem_singleton_self _))⟩)

theorem CtBase.event {w : CounterWorld} (hb : CtBase w) (k : Key) (id : Nat) (kind : PushKind) (delivered : Bool)
    (server : List Nat → List Nat) {c0 : CtChat} (h0 : w.chatOf k = some c0)
    (hs : (server c0.server).Nodup ∧ ∀ x ∈ server c0.server, 1 ≤ x ∧ x ≤ max c0.top id)
    (hm : ∀ x, x ≠ id → (x ∈ server c0.server ↔ x ∈ c0.server))
    (ht : id ∈ server c0.server ↔ kind = .member) :
    CtBase (w.event k id kind delivered server) := by
  unfold CounterWorld.event
  cases delivered with
  | false =>
    exact hb.eventBump k id server (fun l => excuseAll l [id]) (fun _ _ hx => mem_excuseAll hx) h0 hs hm
  | true =>
    have hbump := hb.eventBump k id server (fun l => l) (fun _ _ hx => hx) h0 hs hm
    have hch : (w.update k (fun c =>
        { (c.touch [id] w.seq) with
          server := server c.server, top := max c.top id, excused := (fun l => l) c.excused })).chatOf k =
        some { (c0.touch [id] w.seq) with
          server := server c0.server, top := max c0.top id, excused := (fun l => l) c0.excused } := by
      have hkey : ∀ c : CtChat, ({ (c.touch [id] w.seq) with
          server := server c.server, top := max c.top id, excused := (fun l => l) c.excused } : CtChat).key = c.key :=
        fun _ => rfl
      rw [CounterWorld.chatOf_update w k hkey, h0]
      simp only [beq_self_eq_true, ite_true, Option.map_some]
    exact hbump.addPush { key := k, id, kind, seq := w.seq } (Nat.lt_succ_self _)
      ⟨_, hch, w.seq, List.mem_append_left _ (List.mem_singleton_self _), Nat.le_refl _, fun _ => ht⟩

theorem CounterIndex.finish_members (i : CounterIndex) : i.finish.members = i.members := by
  unfold finish
  split
  · rfl
  · rfl

theorem CounterIndex.resetFrom_members_nil (v top count : Nat) (b : Bool) : (resetFrom v top count b []).members = [] := by
  unfold resetFrom
  simp only [List.eraseDups_nil, List.foldl_nil]
  rw [finish_members, write_members]

theorem CounterIndex.zeroed_members (i : CounterIndex) : i.zeroed.members = [] := by
  unfold zeroed
  split
  · rename_i h
    cases hm : i.members with
    | nil => rfl
    | cons a l => simp [hm] at h
  · exact resetFrom_members_nil ..

theorem CtBase.launched {w : CounterWorld} (hb : CtBase w) : CtBase w.launched := by
  unfold CounterWorld.launched
  dsimp only
  split
  · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  · obtain ⟨h1, h2, h3, h4⟩ := CounterWorld.feed_parts { w with core := some Counters.initial } (.visible w.visible)
    exact hb.of h1 h2 (fun _ h => h3 ▸ h) (fun _ h => h4 ▸ h)

theorem CtBase.feed {w : CounterWorld} (hb : CtBase w) (x : Input Token) : CtBase (w.feed x) := by
  obtain ⟨h1, h2, h3, h4⟩ := CounterWorld.feed_parts w x
  exact hb.of h1 h2 (fun _ h => h3 ▸ h) (fun _ h => h4 ▸ h)

theorem CtBase.next {w w' : CounterWorld} (hb : CtBase w) (hok : CtChatsOk w.chats) {c : CtChoice}
    (hn : w.next c = some w') : CtBase w' := by
  have hsame : ∀ w'' : CounterWorld, w''.chats = w.chats → w''.seq = w.seq → w''.pushes = w.pushes →
      w''.answered = w.answered → CtBase w'' := fun w'' h1 h2 h3 h4 =>
    hb.of h1 h2 (fun _ h => h3 ▸ h) (fun _ h => h4 ▸ h)
  cases c with
  | perform i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    refine CtBase.performEffect ?_ ?_ e
    · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
    · exact hok
  | answer i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, _, rfl⟩ := hn
    refine CtBase.answerRequest ?_ r
    exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  | fail i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, _, rfl⟩ := hn
    exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      refine CtBase.feed ?_ x
      exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
    · cases hn
  | fire i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨t, _, rfl⟩ := hn
    exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
  | push i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, _, rfl⟩ := hn
    have he : CtBase { w with pushes := w.pushes.eraseIdx i } :=
      hb.of rfl rfl (fun _ h => List.mem_of_mem_eraseIdx h) (fun _ h => h)
    exact he.changeChat p.key (CtChat.frame_applyPush p) (fun c _ _ hh => CtChat.applyPush_holesOk hh p)
      (fun c _ _ hp => CtChat.applyPush_pendingOk hp p)
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        refine hb.bump k (fun _ => rfl) (fun c hc _ => ?_)
        refine ⟨⟨(hb.server c hc).1.erase id, fun x hx => (hb.server c hc).2 x (List.mem_of_mem_erase hx)⟩,
          fun i hi => ?_, ⟨(hb.pending c hc).1.erase id, fun x hx j hj hm => ?_⟩, Nat.le_refl _, [id],
          nodup_single id, rfl, fun x hx => List.mem_erase_of_ne (fun h => hx (h ▸ List.mem_singleton_self _))⟩
        · simp only [CtChat.withIndex, CtChat.touch, Option.map_eq_some_iff] at hi
          obtain ⟨j, hj, rfl⟩ := hi
          exact (hb.holes c hc) j hj
        · simp only [CtChat.withIndex, CtChat.touch, Option.map_eq_some_iff] at hj
          obtain ⟨j', hj', rfl⟩ := hj
          exact (hb.pending c hc).2 x (List.mem_of_mem_erase hx) j' hj' hm
      · cases hn
    · cases hn
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
        · cases hn; exact hb.feed _
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn; refine CtBase.feed ?_ _; exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · rename_i hcond
        cases hn
        simp only [Bool.and_eq_true, decide_eq_true_eq, Bool.not_eq_true'] at hcond
        obtain ⟨⟨h1, h2⟩, h3'⟩ := hcond
        have h3 := not_mem_of_contains_false h3'
        refine hb.event k id .member d _ h0 ⟨?_, ?_⟩ ?_ ?_
        · exact List.nodup_append.mpr ⟨(hb.server c0 (CounterWorld.chatOf_mem h0).1).1, nodup_single id,
            fun a ha b hb' hab => by rw [List.mem_singleton.mp hb'] at hab; exact h3 (hab ▸ ha)⟩
        · intro x hx
          rcases List.mem_append.mp hx with hx | hx
          · have := (hb.server c0 (CounterWorld.chatOf_mem h0).1).2 x hx
            exact ⟨this.1, Nat.le_trans this.2 (Nat.le_max_left _ _)⟩
          · rw [List.mem_singleton.mp hx]; exact ⟨h1, Nat.le_max_right _ _⟩
        · intro x hx
          simp only [List.mem_append, List.mem_singleton, hx, or_false]
        · simp
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · cases hn
        have hso := hb.server c0 (CounterWorld.chatOf_mem h0).1
        refine hb.event k id .seen d _ h0 ⟨hso.1.erase id, fun x hx => ?_⟩ ?_ ?_
        · have := hso.2 x (List.mem_of_mem_erase hx)
          exact ⟨this.1, Nat.le_trans this.2 (Nat.le_max_left _ _)⟩
        · intro x hx; exact List.mem_erase_of_ne hx
        · simp only [reduceCtorEq, iff_false]
          exact fun h => ((hso.1.mem_erase_iff).mp h).1 rfl
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · cases hn
        have hso := hb.server c0 (CounterWorld.chatOf_mem h0).1
        refine hb.event k id .deleted d _ h0 ⟨hso.1.erase id, fun x hx => ?_⟩ ?_ ?_
        · have := hso.2 x (List.mem_of_mem_erase hx)
          exact ⟨this.1, Nat.le_trans this.2 (Nat.le_max_left _ _)⟩
        · intro x hx; exact List.mem_erase_of_ne hx
        · simp only [reduceCtorEq, iff_false]
          exact fun h => ((hso.1.mem_erase_iff).mp h).1 rfl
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
          simp only [Bool.and_eq_true, Bool.not_eq_true'] at hcond
          obtain ⟨hmem, hnp'⟩ := hcond
          have hnp := not_mem_of_contains_false hnp'
          refine hb.changeChat k ⟨fun _ => rfl, fun _ => rfl, fun _ => rfl, fun _ => rfl⟩
            (fun c _ _ hh => CtChat.withIndex_holesOk hh (fun j hj => CounterIndex.setMember_within hj _ _)) ?_
          intro c hc hck hp
          have hc0 := CounterWorld.chatOf_unique hb.keys hc hck h0
          subst hc0
          refine ⟨List.nodup_append.mpr ⟨hp.1, nodup_single id,
            fun a ha b hb' hab => by rw [List.mem_singleton.mp hb'] at hab; exact hnp (hab ▸ ha)⟩, ?_⟩
          intro x hx j hj hm
          simp only [CtChat.withIndex, hi, Option.map_some, Option.some.injEq] at hj
          subst hj
          have hinv := hok c hc i hi
          rcases CounterIndex.mem_setMemberWith hm with hm' | ⟨hb', _⟩
          · rcases List.mem_append.mp hx with hx | hx
            · exact hp.2 x hx i hi hm'
            · rw [List.mem_singleton.mp hx] at hm
              exact absurd hm (CounterIndex.not_mem_setMemberWith_false hinv.2.2.1)
          · cases hb'
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    refine hb.update k ⟨fun _ => rfl, fun _ => rfl, fun _ => rfl, fun _ => rfl⟩ (fun c _ _ hh => ?_) (fun c _ _ hp => ?_)
    · intro i hi
      simp only [Option.some.injEq] at hi
      subst hi
      split
      · rename_i j hj; exact CounterIndex.zeroed_within (hh j hj)
      · exact CounterIndex.resetFrom_within _ _ _ _ _ (Nat.zero_le _)
    · refine ⟨hp.1, fun id _ i hi hm => ?_⟩
      simp only [Option.some.injEq] at hi
      subst hi
      split at hm
      · rw [CounterIndex.zeroed_members] at hm; cases hm
      · rw [CounterIndex.resetFrom_members_nil] at hm; cases hm
  | «show» keys =>
    simp only [CounterWorld.next] at hn
    split at hn
    · cases hn; refine CtBase.feed ?_ _; exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
    · cases hn
  | jump k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact hb.feed _
      · cases hn
    · cases hn
  | page k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c0, h0, rfl⟩ := hn
    exact hb.writePage k _ _ _ _ (fun c hc hck => by rw [CounterWorld.chatOf_unique hb.keys hc hck h0]; exact Nat.le_refl _)
  | reset k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hb.resetKey k
  | lose i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, _, rfl⟩ := hn
    have he : CtBase { w with pushes := w.pushes.eraseIdx i } :=
      hb.of rfl rfl (fun _ h => List.mem_of_mem_eraseIdx h) (fun _ h => h)
    exact he.update p.key ⟨fun _ => rfl, fun _ => rfl, fun _ => rfl, fun _ => rfl⟩ (fun c _ _ hh => hh)
      (fun c _ _ hp => hp.excused rfl rfl (fun x hx => mem_excuseAll hx))

theorem CtBase.afterMain {w : CounterWorld} (hb : CtBase w) (main : World) (c : Choice) :
    CtBase (w.afterMain main c) := by
  unfold CounterWorld.afterMain
  split
  · exact hb.of rfl rfl (fun _ h => h) (fun _ h => by cases h)
  · split
    · exact hb.launched
    · exact hb
  · split
    · split
      · exact hb.resetListed _
      · exact hb
    · exact hb
  · split
    · split
      · exact (hb.resetListed _).launched
      · exact hb
    · exact hb
  · exact hb

theorem ctBase_step {w w' : UWorld} (ti : UInv w) (hb : CtBase w.ct) (hs : UStep w w') : CtBase w'.ct := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, _, rfl⟩ := hc
    exact (hb.afterMain _ _).of rfl rfl (fun _ h => h) (fun _ h => h)
  | ct c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ct, hct, rfl⟩ := hc
    simp only [CounterWorld.move, Option.map_eq_some_iff] at hct
    obtain ⟨ct0, hct0, rfl⟩ := hct
    exact (hb.next ti.chats hct0).of rfl rfl (fun _ h => h) (fun _ h => h)

theorem initial_base {chats : List CtChat} (hk : (chats.map (·.key)).Nodup) (hc : ∀ c ∈ chats, c.Initial) :
    CtBase { chats } := by
  refine ⟨hk, fun c h => ⟨(hc c h).1, (hc c h).2.1⟩, fun c h i hi => ?_, fun c h => ?_, fun c h => ?_,
    ⟨(fun p hp => by cases hp), (fun a ha => by simp [CounterWorld.answeredAts] at ha)⟩, (fun p hp => by cases hp),
    (fun a ha => by cases ha)⟩
  · rw [(hc c h).2.2.1] at hi; cases hi
  · exact CtChat.pendingOk_of_nil (hc c h).2.2.2.1
  · rw [CtChat.EventsOk, (hc c h).2.2.2.2.2.2]; exact ⟨List.nodup_nil, fun e he => by cases he⟩

theorem ctBase_always {w : UWorld} (h : UReachable w) : CtBase w.ct := by
  induction h with
  | initial _ _ _ _ _ chats _ _ _ hk hc => exact initial_base hk hc
  | fresh _ _ _ _ _ _ chats _ _ _ hk hc => exact initial_base hk hc
  | step hr hs ih => exact ctBase_step (uInv_always hr) ih hs

end Model
