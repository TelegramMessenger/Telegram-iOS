import Proofs.History.Confirm

/-!
History's safety (M5 Task 3, Review Focus 1 and 2): every reachable world agrees with the server outside its holes and
unverified ids (`history_agrees_always`). The host's commit is guarded by what it observed itself (its page records:
`closeOk`), so the theorem holds whatever the machine plans: a page sent before a gap writes nothing (H-d), unless on a
chat that does not confirm its range ends below the store's next id when it was answered (`staleCloseOk`: its ids are
then unverified, every record's `StaleOk` justifying the close); a close is justified by its page (`window_down`,
`window_up`, `window_around`) and, on a confirming chat, by its confirmation.
-/

namespace Model

open SyncCore SyncCore.History

/-! ### Lookups -/

/-! Every step keeps the messages' spaces (Task 3: fixed with the world). -/

@[simp] theorem feed_spaces (w : HistoryWorld) (x : History.Input Token) : (w.feed x).spaces = w.spaces := by
  unfold HistoryWorld.feed; split <;> rfl
@[simp] theorem setStore_spaces (w : HistoryWorld) (p : Nat) (s : HStore) : (w.setStore p s).spaces = w.spaces := rfl
@[simp] theorem writeStore_spaces (w : HistoryWorld) (p : Nat) (s : HStore) : (w.writeStore p s).spaces = w.spaces := rfl
@[simp] theorem setRecord_spaces (w : HistoryWorld) (r : PageRec) : (w.setRecord r).spaces = w.spaces := rfl
@[simp] theorem commit_spaces (w : HistoryWorld) (t : Token) (plan : Plan Token) : (w.commit t plan).spaces = w.spaces := by
  unfold HistoryWorld.commit; split <;> (repeat' split) <;> rfl
@[simp] theorem performEffect_spaces (w : HistoryWorld) (e : History.Effect Token) :
    (w.performEffect e).spaces = w.spaces := by
  cases e <;> simp only [HistoryWorld.performEffect] <;> (repeat' split) <;> simp
@[simp] theorem killed_spaces (w : HistoryWorld) : w.killed.spaces = w.spaces := rfl
@[simp] theorem launched_spaces (w : HistoryWorld) : w.launched.spaces = w.spaces := rfl


theorem store_setStore_same (w : HistoryWorld) (p : Nat) (s : HStore) : (w.setStore p s).store p = s := by
  simp [HistoryWorld.store, HistoryWorld.setStore]

theorem find_filter_ne : ∀ (l : List (Nat × HStore)) {p q : Nat}, q ≠ p →
    (l.filter (·.1 != p)).find? (·.1 == q) = l.find? (·.1 == q)
  | [], _, _, _ => rfl
  | x :: rest, p, q, h => by
    by_cases hx : x.1 = p
    · have hq : (x.1 == q) = false := by simp; omega
      simp [hx, find_filter_ne rest h, show (p == q) = false by simp; omega]
    · simp only [List.filter_cons, show (x.1 != p) = true by simpa using hx, ite_true, List.find?_cons]
      split <;> simp [find_filter_ne rest h]

theorem store_setStore_other (w : HistoryWorld) {p q : Nat} (s : HStore) (h : q ≠ p) :
    (w.setStore p s).store q = w.store q := by
  simp only [HistoryWorld.store, HistoryWorld.setStore, List.find?_cons]
  have : (p == q) = false := by simpa using Ne.symm h
  rw [this]
  rw [find_filter_ne w.stores h]

theorem store_setStore (w : HistoryWorld) (p q : Nat) (s : HStore) :
    (w.setStore p s).store q = if q = p then s else w.store q := by
  by_cases h : q = p
  · subst h; simp [store_setStore_same]
  · simp [h, store_setStore_other w s h]

theorem serverIds_setStore (w : HistoryWorld) (p q : Nat) (s : HStore) :
    (w.setStore p s).serverIds q = w.serverIds q := rfl

theorem filter_some {α : Type} {p : α → Bool} {o : Option α} {a : α} (h : o.filter p = some a) :
    o = some a ∧ p a = true := by
  cases o <;> simp_all [Option.filter]
  obtain ⟨h1, rfl⟩ := h; exact h1

theorem chat?_mem {w : HistoryWorld} {p : Nat} {c : HChat} (h : w.chat? p = some c) : c ∈ w.chats ∧ c.peer = p := by
  simp only [HistoryWorld.chat?] at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem find_peer_isSome (l : List HChat) (p : Nat) : (l.find? (·.peer == p)).isSome = (l.map (·.peer)).contains p := by
  rw [Bool.eq_iff_iff, List.find?_isSome, List.contains_iff_mem, List.mem_map]
  simp

/-- Whether a world knows a chat reads only its chats' peers (C4f: a left channel is a chat the world does not know). -/
theorem chat?_isSome (w : HistoryWorld) (p : Nat) : (w.chat? p).isSome = (w.chats.map (·.peer)).contains p :=
  find_peer_isSome w.chats p

theorem known_of_peers {w w' : HistoryWorld} (h : w'.chats.map (·.peer) = w.chats.map (·.peer)) {p : Nat}
    (hk : (w'.chat? p).isSome = true) : (w.chat? p).isSome = true := by
  rw [chat?_isSome] at hk ⊢; rwa [← h]

theorem known_of_chats {w w' : HistoryWorld} (h : w'.chats = w.chats) {p : Nat}
    (hk : (w'.chat? p).isSome = true) : (w.chat? p).isSome = true := known_of_peers (by rw [h]) hk

theorem find_peer : ∀ {l : List HChat}, (l.map (·.peer)).Nodup → ∀ {c : HChat}, c ∈ l →
    l.find? (·.peer == c.peer) = some c
  | [], _, _, hc => by cases hc
  | d :: rest, hn, c, hc => by
    simp only [List.map_cons, List.nodup_cons] at hn
    rcases List.mem_cons.mp hc with rfl | hc
    · simp
    · have hne : d.peer ≠ c.peer := fun h => hn.1 (h ▸ List.mem_map_of_mem hc)
      simp only [List.find?_cons, show (d.peer == c.peer) = false by simpa using hne]
      exact find_peer hn.2 hc

theorem chat?_of_mem {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {c : HChat} (hc : c ∈ w.chats) :
    w.chat? c.peer = some c := find_peer hn hc

theorem serverIds_of_mem {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {c : HChat} (hc : c ∈ w.chats) :
    w.serverIds c.peer = c.server := by
  simp [HistoryWorld.serverIds, chat?_of_mem hn hc]

theorem inHole_subtract (holes : List (Nat × Nat)) (a b i : Nat) :
    (∃ h ∈ subtractRange holes a b, h.1 ≤ i ∧ i ≤ h.2) ↔ (∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2) ∧ ¬ (a ≤ i ∧ i ≤ b) := by
  simp only [subtractRange, List.mem_flatMap]
  constructor
  · rintro ⟨h, ⟨g, hg, hh⟩, hi1, hi2⟩
    split at hh
    · rename_i hd
      simp at hh; subst hh
      refine ⟨⟨h, hg, hi1, hi2⟩, ?_⟩
      simp only [Bool.or_eq_true, decide_eq_true_eq] at hd
      omega
    · rename_i hd
      simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hd
      simp only [List.mem_append] at hh
      rcases hh with hh | hh
      · split at hh
        · simp at hh; subst hh; simp at hi1 hi2; exact ⟨⟨g, hg, hi1, by omega⟩, by omega⟩
        · cases hh
      · split at hh
        · simp at hh; subst hh; simp at hi1 hi2; exact ⟨⟨g, hg, by omega, hi2⟩, by omega⟩
        · cases hh
  · rintro ⟨⟨g, hg, hi1, hi2⟩, hn⟩
    by_cases hd : g.2 < a ∨ b < g.1
    · exact ⟨g, ⟨g, hg, by simp [hd]⟩, hi1, hi2⟩
    · have hd' : (decide (g.2 < a) || decide (b < g.1)) = false := by simp; omega
      by_cases hia : i < a
      · exact ⟨(g.1, a - 1), ⟨g, hg, by simp [hd', show g.1 < a by omega]⟩, by simp; omega, by simp; omega⟩
      · exact ⟨(b + 1, g.2), ⟨g, hg, by simp [hd', show b < g.2 by omega]⟩, by simp; omega, by simp; omega⟩

/-- What a hole list adds by `uncovered`: exactly the ids of `[lo, hi]` no hole of `holes` covers. -/
theorem inHole_foldl_subtract : ∀ (holes acc : List (Nat × Nat)) (i : Nat),
    (∃ h ∈ holes.foldl (fun acc h => subtractRange acc h.1 h.2) acc, h.1 ≤ i ∧ i ≤ h.2) ↔
      (∃ h ∈ acc, h.1 ≤ i ∧ i ≤ h.2) ∧ ¬ ∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2
  | [], acc, i => by simp
  | g :: rest, acc, i => by
    rw [List.foldl_cons, inHole_foldl_subtract rest _ i, inHole_subtract]
    simp only [List.mem_cons, exists_eq_or_imp, not_or]
    exact and_assoc

theorem inHole_uncovered (holes : List (Nat × Nat)) (lo hi i : Nat) :
    (∃ h ∈ uncovered holes lo hi, h.1 ≤ i ∧ i ≤ h.2) ↔ (lo ≤ i ∧ i ≤ hi) ∧ ¬ ∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2 := by
  unfold uncovered
  rw [inHole_foldl_subtract]
  by_cases hlo : lo ≤ hi
  · simp [hlo]
  · simp only [hlo, ↓reduceIte, List.not_mem_nil, false_and, exists_false, false_iff, not_and]
    intro h1 h2; omega

/-- A hole list with what `uncovered` adds covers what it did and `[lo, hi]`. -/
theorem inHole_append_uncovered (holes : List (Nat × Nat)) (lo hi i : Nat) :
    (∃ h ∈ holes ++ uncovered holes lo hi, h.1 ≤ i ∧ i ≤ h.2) ↔
      (∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2) ∨ (lo ≤ i ∧ i ≤ hi) := by
  have hu := inHole_uncovered holes lo hi i
  constructor
  · rintro ⟨h, hm, hi1, hi2⟩
    rcases List.mem_append.mp hm with hm | hm
    · exact Or.inl ⟨h, hm, hi1, hi2⟩
    · exact Or.inr (hu.mp ⟨h, hm, hi1, hi2⟩).1
  · rintro (⟨h, hm, hi1, hi2⟩ | hr)
    · exact ⟨h, List.mem_append_left _ hm, hi1, hi2⟩
    · by_cases hc : ∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2
      · obtain ⟨h, hm, hi1, hi2⟩ := hc
        exact ⟨h, List.mem_append_left _ hm, hi1, hi2⟩
      · obtain ⟨h, hm, hi1, hi2⟩ := hu.mpr ⟨hr, hc⟩
        exact ⟨h, List.mem_append_right _ hm, hi1, hi2⟩

/-! ### The derived anchor touches the anchor only -/

theorem raised_eq (s : HStore) : ∃ a, s.raised = { s with synced := a } := by
  unfold HStore.raised
  split
  · dsimp only
    split
    · exact ⟨_, rfl⟩
    · exact ⟨s.synced, rfl⟩
  · exact ⟨s.synced, rfl⟩

@[simp] theorem raised_stored (s : HStore) : s.raised.stored = s.stored := by
  obtain ⟨a, h⟩ := raised_eq s; rw [h]
@[simp] theorem raised_holes (s : HStore) : s.raised.holes = s.holes := by
  obtain ⟨a, h⟩ := raised_eq s; rw [h]
@[simp] theorem raised_unverified (s : HStore) : s.raised.unverified = s.unverified := by
  obtain ⟨a, h⟩ := raised_eq s; rw [h]
@[simp] theorem raised_behind (s : HStore) : s.raised.behind = s.behind := by
  obtain ⟨a, h⟩ := raised_eq s; rw [h]
@[simp] theorem raised_spaceHoles (s : HStore) : s.raised.spaceHoles = s.spaceHoles := by
  obtain ⟨a, h⟩ := raised_eq s; rw [h]

/-! ### M5's stores

The commit's, the stale commit's and the too-long answer's stores as M5 had them: the agreement's lemmas per move are
proved over these, and the stores the moves write now (`commitStore`, `staleStore`, `tooLongStore`, with the writers'
holes and the derived anchor) hold the same ids and at least these holes (`HInv.widen`). -/

def closedStore (s : HStore) (page gone : List Nat) (ok : Bool) (closed : Nat × Nat) : HStore := { s with stored := (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i, holes := if ok then subtractRange s.holes closed.1 closed.2 else s.holes, unverified := s.unverified.filter fun i => !gone.contains i }

/-- A revalidation's store without R2's holes below its new ids (`validateStore`'s ids, unverified and owed ids). -/
def validClosed (s : HStore) (page gone found : List Nat) : HStore := { s with stored := (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i, unverified := s.unverified.filter fun i => !page.contains i && !found.contains i && !gone.contains i }

def staleClosed (s : HStore) (page ids : List Nat) (cl : Bool) (closed : Nat × Nat) : HStore := { s with stored := s.stored ++ page.filter fun i => !s.stored.contains i, holes := if cl then subtractRange s.holes closed.1 closed.2 else s.holes, unverified := s.unverified ++ ids }

def tooLongClosed0 (s : HStore) (server : List Nat) : HStore :=
  { s with stored := s.stored ++ (server.reverse.take hCount).filter fun i => !s.stored.contains i,
           holes := s.holes ++ (tooLongHole s.synced server).toList,
           unverified := s.unverified ++ s.stored,
           synced := match listMax server with
             | some top => some (max s.anchor top)
             | none => s.synced,
           behind := [] }

/-- `tooLongClosed0` with its top's clear (`tooLongStore`'s, phase C2's H1). -/
def tooLongClosed (s : HStore) (server : List Nat) : HStore :=
  match listMax server with
  | some top => (tooLongClosed0 s server).clearAboveIf (s.clearsAbove top) top
  | none => tooLongClosed0 s server

/-- The close skipping I-2's window takes the holes outside the closed range, and those inside it within the window. -/
theorem inHole_closeSkipping (holes : List (Nat × Nat)) (closed : Nat × Nat) (kept : Option (Nat × Nat))
    (hk : ∀ lo hi, kept = some (lo, hi) → closed.1 ≤ lo ∧ lo ≤ hi ∧ hi ≤ closed.2) (i : Nat) :
    (∃ h ∈ closeSkipping holes closed kept, h.1 ≤ i ∧ i ≤ h.2) ↔ (∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2) ∧
      (¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨ ∃ lo hi, kept = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) := by
  cases kept with
  | none =>
    simp only [closeSkipping, inHole_subtract]
    constructor
    · rintro ⟨h1, h2⟩; exact ⟨h1, Or.inl h2⟩
    · rintro ⟨h1, h2 | ⟨lo, hi, h, _⟩⟩
      · exact ⟨h1, h2⟩
      · cases h
  | some w =>
    obtain ⟨lo, hi⟩ := w
    obtain ⟨h1, h2, h3⟩ := hk lo hi rfl
    simp only [closeSkipping]
    have key : ∀ (l : List (Nat × Nat)), (∃ h ∈ (if closed.1 < lo then subtractRange l closed.1 (lo - 1) else l),
        h.1 ≤ i ∧ i ≤ h.2) ↔ (∃ h ∈ l, h.1 ≤ i ∧ i ≤ h.2) ∧ ¬ (closed.1 ≤ i ∧ i < lo) := by
      intro l
      split
      · rw [inHole_subtract]; constructor <;> rintro ⟨a, b⟩ <;> exact ⟨a, by omega⟩
      · constructor
        · intro h; exact ⟨h, by omega⟩
        · intro h; exact h.1
    split
    · rw [inHole_subtract, key]
      constructor
      · rintro ⟨⟨hh, hb⟩, ha⟩
        refine ⟨hh, ?_⟩
        by_cases hc : closed.1 ≤ i ∧ i ≤ closed.2
        · exact Or.inr ⟨lo, hi, rfl, by omega, by omega⟩
        · exact Or.inl hc
      · rintro ⟨hh, hc | ⟨lo', hi', he, hl, hu⟩⟩
        · exact ⟨⟨hh, by omega⟩, by omega⟩
        · simp only [Option.some.injEq, Prod.mk.injEq] at he
          obtain ⟨rfl, rfl⟩ := he
          exact ⟨⟨hh, by omega⟩, by omega⟩
    · rw [key]
      constructor
      · rintro ⟨hh, hb⟩
        refine ⟨hh, ?_⟩
        by_cases hc : closed.1 ≤ i ∧ i ≤ closed.2
        · exact Or.inr ⟨lo, hi, rfl, by omega, by omega⟩
        · exact Or.inl hc
      · rintro ⟨hh, hc | ⟨lo', hi', he, hl, hu⟩⟩
        · exact ⟨hh, by omega⟩
        · simp only [Option.some.injEq, Prod.mk.injEq] at he
          obtain ⟨rfl, rfl⟩ := he
          exact ⟨hh, by omega⟩

/-- I-2's window lies inside the close. -/
theorem keptBelowNewer_window {s : HStore} {answer : List Nat} {closed : Nat × Nat} {n₀ lo hi : Nat}
    (h : keptBelowNewer s answer closed n₀ = some (lo, hi)) : closed.1 ≤ lo ∧ lo ≤ hi ∧ hi ≤ closed.2 := by
  unfold keptBelowNewer at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  split at h
  · rename_i hc
    simp only [Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    omega
  · cases h

@[simp] theorem storePage_stored (s : HStore) (page : List Nat) (closed : Nat × Nat) :
    (s.storePage page closed).stored = s.stored ++ page.filter fun i => !s.stored.contains i := by
  simp [HStore.storePage]
@[simp] theorem storePage_unverified (s : HStore) (page : List Nat) (closed : Nat × Nat) :
    (s.storePage page closed).unverified = s.unverified := by simp [HStore.storePage]
@[simp] theorem storePage_behind (s : HStore) (page : List Nat) (closed : Nat × Nat) :
    (s.storePage page closed).behind = s.behind := by simp [HStore.storePage]
theorem storePage_holes (s : HStore) (page : List Nat) (closed : Nat × Nat) :
    (s.storePage page closed).holes = s.holes ++ fillHoleBelowPage s page closed := by simp [HStore.storePage]
@[simp] theorem closeFill_stored (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    (s.closeFill answer closed n₀).stored = s.stored := by simp [HStore.closeFill]
@[simp] theorem closeFill_unverified (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    (s.closeFill answer closed n₀).unverified = s.unverified := by simp [HStore.closeFill]
@[simp] theorem closeFill_behind (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    (s.closeFill answer closed n₀).behind = s.behind := by simp [HStore.closeFill]

theorem raiseTo_eq (s : HStore) (answer : List Nat) : ∃ a, s.raiseTo answer = { s with synced := a } := by
  unfold HStore.raiseTo
  split
  · exact ⟨_, rfl⟩
  · exact ⟨s.synced, rfl⟩

theorem subtract_hole_mono {l l' : List (Nat × Nat)} (hl : ∀ x ∈ l, x ∈ l') {a b i : Nat}
    (h : ∃ x ∈ subtractRange l a b, x.1 ≤ i ∧ i ≤ x.2) : ∃ x ∈ subtractRange l' a b, x.1 ≤ i ∧ i ≤ x.2 := by
  rw [inHole_subtract] at h ⊢
  obtain ⟨⟨x, hx, h1⟩, h2⟩ := h
  exact ⟨⟨x, hl x hx, h1⟩, h2⟩

/-- The close keeps every hole M5's close kept. -/
theorem closeFill_hole_of {s : HStore} {answer : List Nat} {closed : Nat × Nat} {n₀ i : Nat}
    (h : ∃ x ∈ subtractRange s.holes closed.1 closed.2, x.1 ≤ i ∧ i ≤ x.2) :
    ∃ x ∈ (s.closeFill answer closed n₀).holes, x.1 ≤ i ∧ i ≤ x.2 := by
  simp only [HStore.closeFill, raised_holes]
  rw [inHole_closeSkipping _ _ _ (fun lo hi hk => keptBelowNewer_window hk)]
  rw [inHole_subtract] at h
  exact ⟨h.1, Or.inl h.2⟩

/-! ### The other spaces (Task 3): their writes leave the main history as it was -/

/-- Two stores alike in the main history: stored, holes, unverified, anchor and owed ids (the other spaces' holes and
the threads' marks may differ). Every main-history invariant reads only these. -/
structure MainEq (s t : HStore) : Prop where
  stored : s.stored = t.stored
  holes : s.holes = t.holes
  unverified : s.unverified = t.unverified
  synced : s.synced = t.synced
  behind : s.behind = t.behind

theorem MainEq.refl (s : HStore) : MainEq s s := ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem MainEq.trans {s t u : HStore} (a : MainEq s t) (b : MainEq t u) : MainEq s u :=
  ⟨a.stored.trans b.stored, a.holes.trans b.holes, a.unverified.trans b.unverified, a.synced.trans b.synced,
   a.behind.trans b.behind⟩

theorem MainEq.symm {s t : HStore} (a : MainEq s t) : MainEq t s :=
  ⟨a.stored.symm, a.holes.symm, a.unverified.symm, a.synced.symm, a.behind.symm⟩

theorem MainEq.anchor {s t : HStore} (a : MainEq s t) : s.anchor = t.anchor := by
  simp [HStore.anchor, a.synced]

theorem MainEq.raised {s t : HStore} (a : MainEq s t) : MainEq s.raised t.raised := by
  obtain ⟨x, hx⟩ := raised_eq s
  obtain ⟨y, hy⟩ := raised_eq t
  have hxy : x = y := by
    have h1 : s.raised.synced = t.raised.synced := by
      unfold HStore.raised
      rw [a.synced, a.stored, a.holes]
      have hs := a.synced
      split
      · dsimp only
        split <;> simp_all
      · simp_all
    rw [hx, hy] at h1; exact h1
  rw [hx, hy, hxy]
  exact ⟨a.stored, a.holes, a.unverified, rfl, a.behind⟩

/-- A fold of steps each keeping the main history keeps it. -/
theorem foldl_mainEq {α : Type} (f : HStore → α → HStore) :
    ∀ (l : List α), (∀ t, ∀ x ∈ l, MainEq (f t x) t) → ∀ s, MainEq (l.foldl f s) s
  | [], _, s => MainEq.refl s
  | x :: rest, h, s => by
    simp only [List.foldl_cons]
    exact (foldl_mainEq f rest (fun t y hy => h t y (List.mem_cons_of_mem _ hy)) _).trans (h s x (List.mem_cons_self ..))

theorem withHolesIn_mainEq (s : HStore) {sp : Space} (h : sp ≠ Space.main) (l : List (Nat × Nat)) :
    MainEq (s.withHolesIn sp l) s := by
  unfold HStore.withHolesIn; rw [if_neg h]; exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem addIn_mainEq (s : HStore) {sp : Space} (h : sp ≠ Space.main) (lo hi : Nat) : MainEq (s.addIn sp lo hi) s :=
  withHolesIn_mainEq s h _

theorem removeIn_mainEq (s : HStore) {sp : Space} (h : sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.removeIn sp lo hi) s :=
  withHolesIn_mainEq s h _

theorem addAllIn_mainEq (s : HStore) {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.addAllIn sps lo hi) s :=
  foldl_mainEq _ sps (fun t sp hsp => addIn_mainEq t (h sp hsp) lo hi) s

/-- No tag is 0 (the main history's). -/
theorem hTags_ne_zero : ∀ t ∈ hTags, t ≠ 0 := by decide

theorem pinnedSpace_ne : pinnedSpace ≠ Space.main := by decide

theorem tagSpaces_ne : ∀ sp ∈ tagSpaces, sp ≠ Space.main := by
  intro sp h he
  simp only [tagSpaces, List.mem_map] at h
  obtain ⟨t, ht, rfl⟩ := h
  exact hTags_ne_zero t ht (congrArg Prod.snd he)

theorem filter_ne_main (l : List Space) : ∀ sp ∈ l.filter (· != Space.main), sp ≠ Space.main := by
  intro sp h; simpa using (List.mem_filter.mp h).2

/-- No space of a thread is the main history. -/
theorem threadSpaces_ne (th : Nat) : ∀ sp ∈ HStore.threadSpaces th, sp ≠ Space.main := by
  intro sp h he
  simp only [HStore.threadSpaces, HStore.threadTagSpaces, List.mem_cons, List.mem_map] at h
  rcases h with rfl | ⟨t, _, rfl⟩ <;> simp [Space.main] at he

theorem removeAllIn_mainEq (s : HStore) {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.removeAllIn sps lo hi) s :=
  foldl_mainEq _ sps (fun t sp hsp => removeIn_mainEq t (h sp hsp) lo hi) s

/-! A fan-out's writes (lazy seeding: a thread's tag space not seeded is skipped) are `addIn`/`removeIn` or nothing. -/

theorem addFanIn_mainEq (s : HStore) {sp : Space} (h : sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.addFanIn sp lo hi) s := by
  unfold HStore.addFanIn; split
  · exact addIn_mainEq s h lo hi
  · exact MainEq.refl _

theorem removeFanIn_mainEq (s : HStore) {sp : Space} (h : sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.removeFanIn sp lo hi) s := by
  unfold HStore.removeFanIn; split
  · exact removeIn_mainEq s h lo hi
  · exact MainEq.refl _

theorem addFanAllIn_mainEq (s : HStore) {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.addFanAllIn sps lo hi) s :=
  foldl_mainEq _ sps (fun t sp hsp => addFanIn_mainEq t (h sp hsp) lo hi) s

theorem removeFanAllIn_mainEq (s : HStore) {sps : List Space} (h : ∀ sp ∈ sps, sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.removeFanAllIn sps lo hi) s :=
  foldl_mainEq _ sps (fun t sp hsp => removeFanIn_mainEq t (h sp hsp) lo hi) s

/-- A forum's topics holed from 1 (H4) touch only the topics' spaces. -/
theorem holeThreadsFromOne_mainEq (s : HStore) : MainEq s.holeThreadsFromOne s := by
  unfold HStore.holeThreadsFromOne
  exact foldl_mainEq _ _ (fun t th _ => addFanAllIn_mainEq t (threadSpaces_ne th) 1 topId) s

theorem channelResetWrite_mainEq (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) (forum : Bool) :
    MainEq (channelResetWrite m s how forum) (channelResetStoreAll m s how) := by
  unfold channelResetWrite; split
  · exact holeThreadsFromOne_mainEq _
  · exact MainEq.refl _

theorem addOthersEvery_mainEq (s : HStore) (lo hi : Nat) : MainEq (s.addOthersEvery lo hi) s := by
  unfold HStore.addOthersEvery
  refine (foldl_mainEq _ _ (fun t th _ => ?_) _).trans (addAllIn_mainEq s tagSpaces_ne lo hi)
  exact (addFanAllIn_mainEq _ (fun sp h => threadSpaces_ne th sp (List.mem_cons_of_mem _ h)) lo hi).trans
    (addIn_mainEq t (threadSpaces_ne th _ List.mem_cons_self) _ _)

theorem removeTags_mainEq (s : HStore) (lo hi : Nat) : MainEq (s.removeTags lo hi) s :=
  foldl_mainEq _ tagSpaces (fun t sp hsp => removeIn_mainEq t (tagSpaces_ne sp hsp) lo hi) s

theorem copyMainHoles_mainEq (s : HStore) (lo hi : Nat) : MainEq (s.copyMainHoles lo hi) s :=
  foldl_mainEq _ _ (fun t h _ => addOthersEvery_mainEq t h.1 h.2) s

theorem raiseMark_mainEq (s : HStore) (th : Nat) (parts : List (Nat × Nat)) (top : Nat) :
    MainEq (s.raiseMark th parts top) s := by
  unfold HStore.raiseMark; dsimp only; split
  · exact ⟨rfl, rfl, rfl, rfl, rfl⟩
  · exact MainEq.refl s

theorem markAfter_mainEq (s' s : HStore) (m : Nat → List Space) (sp : Space) (ch : Bool) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : MainEq (s'.markAfter s m sp ch answer closed n₀) s' := by
  unfold HStore.markAfter
  split
  · split
    · exact raiseMark_mainEq _ _ _ _
    · exact MainEq.refl _
  · exact MainEq.refl _

/-! Each per-space move against Task 2's main-history move. -/

/-- Postbox's `preexisting`: an out-of-order store of a stored message holes nothing. -/
theorem storeOut_of_stored {s : HStore} {id : Nat} (h : s.stored.contains id = true) : s.storeOut id = s := by
  unfold HStore.storeOut; rw [if_pos h]

theorem storeOutAll_of_stored {s : HStore} (m : Nat → List Space) {id : Nat} (h : s.stored.contains id = true) :
    s.storeOutAll m id = s := by
  unfold HStore.storeOutAll; rw [if_pos h]

/-- A message it does not have gets R2 below it in every space it lies in. -/
theorem storeOutAll_of_not_stored {s : HStore} (m : Nat → List Space) {id : Nat} (h : s.stored.contains id = false) :
    s.storeOutAll m id = s.storeOutAllFresh m id := by
  unfold HStore.storeOutAll; rw [if_neg (by rw [h]; decide)]

theorem storeOutAllFresh_mainEq (s : HStore) (m : Nat → List Space) (id : Nat) :
    MainEq (s.storeOutAllFresh m id) (s.storeOutFresh id) :=
  addFanAllIn_mainEq _ (filter_ne_main _) _ _

theorem deliverOthers_mainEq (main : HStore) (m : Nat → List Space) (xs : List Nat) (synced : Option Nat)
    (lo hi : Nat) : MainEq (main.deliverOthers m xs synced lo hi) main := by
  unfold HStore.deliverOthers
  split
  · split
    · exact (foldl_mainEq _ _ (fun t th _ => removeFanAllIn_mainEq t (threadSpaces_ne th) _ _) _).trans
        (removeTags_mainEq _ _ _)
    · exact MainEq.refl _
  · exact addOthersEvery_mainEq _ _ _

theorem clearTagsAbove_mainEq (s : HStore) (hi : Nat) : MainEq (s.clearTagsAbove hi) s := by
  unfold HStore.clearTagsAbove; split
  · exact removeTags_mainEq _ _ _
  · exact MainEq.refl _

theorem clearTagsAboveIf_mainEq (s : HStore) (c : Bool) (hi : Nat) : MainEq (s.clearTagsAboveIf c hi) s := by
  unfold HStore.clearTagsAboveIf; split
  · exact clearTagsAbove_mainEq _ _
  · exact MainEq.refl _

theorem deliverAll_mainEq (s : HStore) (m : Nat → List Space) (xs : List Nat) :
    MainEq (s.deliverAll m xs) (s.deliverInOrder xs) := by
  unfold HStore.deliverAll
  split
  · exact (clearTagsAboveIf_mainEq _ _ _).trans (deliverOthers_mainEq _ _ _ _ _ _)
  · next hne =>
    unfold HStore.deliverInOrder
    split
    · next lo hi h1 h2 => exact (hne lo hi h1 h2).elim
    · exact MainEq.refl _

/-- The fill-to-top raise: the anchor raised (or not), its copy of the main holes into the other spaces. -/
theorem fillToTop_mainEq (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    ∃ a, MainEq (w.fillToTop r page s) { s with synced := a } := by
  unfold HistoryWorld.fillToTop
  split
  · split
    · rename_i n _
      obtain ⟨a, ha⟩ := raiseTo_eq (s.copyMainHoles (s.anchor + 1) n) page
      refine ⟨a, ?_⟩
      rw [ha]
      have hc := copyMainHoles_mainEq s (s.anchor + 1) n
      exact ⟨hc.stored, hc.holes, hc.unverified, rfl, hc.behind⟩
    · exact ⟨s.synced, ⟨rfl, rfl, rfl, rfl, rfl⟩⟩
  · exact ⟨s.synced, ⟨rfl, rfl, rfl, rfl, rfl⟩⟩

@[simp] theorem fillToTop_stored (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) : (w.fillToTop r page s).stored = s.stored := by
  obtain ⟨a, h⟩ := fillToTop_mainEq w r page s; exact h.stored
@[simp] theorem fillToTop_holes (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) : (w.fillToTop r page s).holes = s.holes := by
  obtain ⟨a, h⟩ := fillToTop_mainEq w r page s; exact h.holes
@[simp] theorem fillToTop_unverified (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    (w.fillToTop r page s).unverified = s.unverified := by
  obtain ⟨a, h⟩ := fillToTop_mainEq w r page s; exact h.unverified
@[simp] theorem fillToTop_behind (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) : (w.fillToTop r page s).behind = s.behind := by
  obtain ⟨a, h⟩ := fillToTop_mainEq w r page s; exact h.behind

/-! ### The invariant -/

def HStore.hole (s : HStore) (i : Nat) : Prop := ∃ h ∈ s.holes, h.1 ≤ i ∧ i ≤ h.2

theorem MainEq.hole {s t : HStore} (a : MainEq s t) (i : Nat) : s.hole i ↔ t.hole i := by
  simp [HStore.hole, a.holes]

/-! The per-space stores (Task 3) against Task 2's: a main fill's, a stale page's, a revalidation's, a gap's and the
too-long answer's main history are Task 2's; a thread's or a tag's fill stores its page in the main history with R2's
hole below each new id. -/

/-- A fold of steps each keeping a field keeps it. -/
theorem foldl_field {α β : Type} (F : HStore → β) (f : HStore → α → HStore) (hf : ∀ t x, F (f t x) = F t) :
    ∀ (l : List α) (s : HStore), F (l.foldl f s) = F s
  | [], _ => rfl
  | x :: rest, s => by simp only [List.foldl_cons]; rw [foldl_field F f hf rest (f s x), hf]

/-- A fold of steps each keeping a main hole over `i` keeps it, and one that adds it there. -/
theorem foldl_hole_of {α : Type} (f : HStore → α → HStore) (i : Nat) (hmono : ∀ t x, t.hole i → (f t x).hole i) :
    ∀ (l : List α) (s : HStore), (s.hole i ∨ ∃ x ∈ l, ∀ t, (f t x).hole i) → (l.foldl f s).hole i
  | [], s, h => by
    rcases h with h | ⟨x, hx, _⟩
    · exact h
    · cases hx
  | x :: rest, s, h => by
    simp only [List.foldl_cons]
    refine foldl_hole_of f i hmono rest (f s x) ?_
    rcases h with h | ⟨y, hy, hy'⟩
    · exact Or.inl (hmono s x h)
    · rcases List.mem_cons.mp hy with rfl | hy
      · exact Or.inl (hy' s)
      · exact Or.inr ⟨y, hy, hy'⟩

@[simp] theorem withHolesIn_stored (s : HStore) (sp : Space) (l : List (Nat × Nat)) :
    (s.withHolesIn sp l).stored = s.stored := by unfold HStore.withHolesIn; split <;> rfl
@[simp] theorem withHolesIn_unverified (s : HStore) (sp : Space) (l : List (Nat × Nat)) :
    (s.withHolesIn sp l).unverified = s.unverified := by unfold HStore.withHolesIn; split <;> rfl
@[simp] theorem withHolesIn_synced (s : HStore) (sp : Space) (l : List (Nat × Nat)) :
    (s.withHolesIn sp l).synced = s.synced := by unfold HStore.withHolesIn; split <;> rfl
@[simp] theorem withHolesIn_behind (s : HStore) (sp : Space) (l : List (Nat × Nat)) :
    (s.withHolesIn sp l).behind = s.behind := by unfold HStore.withHolesIn; split <;> rfl

/-- A field every hole addition keeps, a fan-out's addition keeps. -/
theorem addFanIn_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.addIn sp lo hi) = F t) (t : HStore)
    (sp : Space) (lo hi : Nat) : F (t.addFanIn sp lo hi) = F t := by
  unfold HStore.addFanIn; split
  · exact hF t sp lo hi
  · rfl

/-- A field every hole removal keeps, a fan-out's removal keeps. -/
theorem removeFanIn_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.removeIn sp lo hi) = F t) (t : HStore)
    (sp : Space) (lo hi : Nat) : F (t.removeFanIn sp lo hi) = F t := by
  unfold HStore.removeFanIn; split
  · exact hF t sp lo hi
  · rfl

theorem addFanAllIn_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.addIn sp lo hi) = F t) (s : HStore)
    (sps : List Space) (lo hi : Nat) : F (s.addFanAllIn sps lo hi) = F s :=
  foldl_field F _ (fun t sp => addFanIn_field F hF t sp lo hi) sps s

theorem removeFanAllIn_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.removeIn sp lo hi) = F t)
    (s : HStore) (sps : List Space) (lo hi : Nat) : F (s.removeFanAllIn sps lo hi) = F s :=
  foldl_field F _ (fun t sp => removeFanIn_field F hF t sp lo hi) sps s

theorem addIn_hole (s : HStore) (sp : Space) (lo hi i : Nat) (h : s.hole i) : (s.addIn sp lo hi).hole i := by
  by_cases hm : sp = Space.main
  · subst hm
    simp only [HStore.hole, HStore.addIn, HStore.withHolesIn, HStore.holesIn, ite_true] at h ⊢
    obtain ⟨x, hx, hxi⟩ := h
    exact ⟨x, List.mem_append_left _ hx, hxi⟩
  · exact ((addIn_mainEq s hm lo hi).hole i).mpr h

theorem addIn_main_hole (s : HStore) {lo hi i : Nat} (h1 : lo ≤ i) (h2 : i ≤ hi) :
    (s.addIn Space.main lo hi).hole i := by
  simp only [HStore.hole, HStore.addIn, HStore.withHolesIn, HStore.holesIn, ite_true]
  exact (inHole_append_uncovered _ _ _ i).mpr (Or.inr ⟨h1, h2⟩)

theorem addAllIn_hole (s : HStore) (sps : List Space) (lo hi i : Nat) (h : s.hole i ∨ (Space.main ∈ sps ∧ lo ≤ i ∧ i ≤ hi)) :
    (s.addAllIn sps lo hi).hole i := by
  unfold HStore.addAllIn
  refine foldl_hole_of _ i (fun t sp h => addIn_hole t sp lo hi i h) sps s ?_
  rcases h with h | ⟨hm, h1, h2⟩
  · exact Or.inl h
  · exact Or.inr ⟨Space.main, hm, fun t => addIn_main_hole t h1 h2⟩

theorem addFanIn_hole (s : HStore) (sp : Space) (lo hi i : Nat) (h : s.hole i) : (s.addFanIn sp lo hi).hole i := by
  unfold HStore.addFanIn; split
  · exact addIn_hole s sp lo hi i h
  · exact h

theorem reaches_main (s : HStore) : s.reaches Space.main = true := by
  simp [HStore.reaches, Space.threadTag, Space.main]

theorem ne_main_of_not_reaches {s : HStore} {sp : Space} (h : ¬ s.reaches sp = true) : sp ≠ Space.main :=
  fun he => h (he ▸ reaches_main s)

/-- A read seeding a thread's tag space leaves the main history as it was. -/
theorem seedIn_mainEq (s : HStore) (sp : Space) : MainEq (s.seedIn sp) s := by
  unfold HStore.seedIn; split
  · exact MainEq.refl _
  · rename_i h; exact withHolesIn_mainEq s (ne_main_of_not_reaches h) _

theorem addFanAllIn_hole (s : HStore) (sps : List Space) (lo hi i : Nat)
    (h : s.hole i ∨ (Space.main ∈ sps ∧ lo ≤ i ∧ i ≤ hi)) : (s.addFanAllIn sps lo hi).hole i := by
  unfold HStore.addFanAllIn
  refine foldl_hole_of _ i (fun t sp h => addFanIn_hole t sp lo hi i h) sps s ?_
  rcases h with h | ⟨hm, h1, h2⟩
  · exact Or.inl h
  · refine Or.inr ⟨Space.main, hm, fun t => ?_⟩
    unfold HStore.addFanIn; rw [if_pos (reaches_main t)]; exact addIn_main_hole t h1 h2

theorem fillOthers_main_mainEq (s : HStore) (m : Nat → List Space) (fresh : List Nat) (a : Nat) (closed : Nat × Nat) :
    MainEq (s.fillOthers m Space.main fresh a closed) s :=
  foldl_mainEq _ _ (fun t _ _ => addFanAllIn_mainEq t (filter_ne_main _) _ _) s

theorem storePageIn_main (s : HStore) (m : Nat → List Space) (page : List Nat) (closed : Nat × Nat) :
    MainEq (s.storePageIn m Space.main page closed) (s.storePage page closed) := by
  unfold HStore.storePageIn; rw [if_pos rfl]; exact fillOthers_main_mainEq _ _ _ _ _

theorem MainEq.closeFill {s t : HStore} (a : MainEq s t) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (s.closeFill answer closed n₀) (t.closeFill answer closed n₀) := by
  unfold HStore.closeFill keptBelowNewer HStore.proven
  rw [a.holes, a.stored, MainEq.anchor a]
  exact MainEq.raised ⟨rfl, rfl, a.unverified, a.synced, a.behind⟩

theorem closeFillIn_main (s : HStore) (m : Nat → List Space) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (s.closeFillIn m Space.main answer closed n₀) (s.closeFill answer closed n₀) := by
  unfold HStore.closeFillIn; rw [if_pos rfl]
  exact foldl_mainEq _ _ (fun t p _ => removeTags_mainEq t p.1 p.2) _

theorem commitStoreIn_main (m : Nat → List Space) (ch : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (commitStoreIn m Space.main ch s page gone answer closed n₀) (commitStore s page gone answer closed n₀) := by
  unfold commitStoreIn commitStore; dsimp only
  have h1 := storePageIn_main s m page closed
  refine (markAfter_mainEq _ _ _ _ _ _ _ _).trans ((closeFillIn_main _ _ _ _ _).trans (MainEq.closeFill ?_ _ _ _))
  exact ⟨by rw [h1.stored], h1.holes, by rw [h1.unverified], h1.synced, h1.behind⟩

theorem staleStoreIn_main (m : Nat → List Space) (ch : Bool) (s : HStore) (page ids answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (staleStoreIn m Space.main ch s page ids answer closed n₀) (staleStore s page ids answer closed n₀) := by
  unfold staleStoreIn staleStore; dsimp only
  have h1 := storePageIn_main s m page closed
  refine (markAfter_mainEq _ _ _ _ _ _ _ _).trans ((closeFillIn_main _ _ _ _ _).trans (MainEq.closeFill ?_ _ _ _))
  exact ⟨h1.stored, h1.holes, by rw [h1.unverified], h1.synced, h1.behind⟩

theorem validateStoreAll_mainEq (m : Nat → List Space) (s : HStore) (page gone found : List Nat) :
    MainEq (validateStoreAll m s page gone found) (validateStore s page gone found) :=
  foldl_mainEq _ _ (fun t _ _ => addFanAllIn_mainEq t (filter_ne_main _) _ _) _

theorem gappedAll_mainEq (s : HStore) (lo hi next : Nat) : MainEq (s.gappedAll lo hi next) (s.gapped lo hi next) := by
  unfold HStore.gappedAll; exact addOthersEvery_mainEq _ _ _

theorem tooLongStoreAll_mainEq (m : Nat → List Space) (s : HStore) (server : List Nat) :
    MainEq (tooLongStoreAll m s server) (tooLongStore s server) := by
  unfold tooLongStoreAll; dsimp only
  have h1 := foldl_mainEq (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
    ((server.reverse.take hCount).filter fun i => !s.stored.contains i)
    (fun t _ _ => addFanAllIn_mainEq t (filter_ne_main _) _ _) (tooLongStore s server)
  have h2 : ∀ x : HStore, MainEq x (List.foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1)
      (id - 1)) (tooLongStore s server) ((server.reverse.take hCount).filter fun i => !s.stored.contains i)) →
      MainEq x (tooLongStore s server) := fun x hx => hx.trans h1
  split
  · refine (addIn_mainEq _ pinnedSpace_ne _ _).trans ((addOthersEvery_mainEq _ _ _).trans ?_)
    split
    · exact h2 _ (clearTagsAboveIf_mainEq _ _ _)
    · exact h1
  · split
    · exact h2 _ (clearTagsAboveIf_mainEq _ _ _)
    · exact h1

/-- A forum's topic list reset (C4b.2a) touches only its topics' spaces. -/
theorem topicListReset_mainEq (s : HStore) (m : Nat → List Space) (topics : List Nat) :
    MainEq (s.topicListReset m topics) s := by
  unfold HStore.topicListReset
  refine foldl_mainEq _ _ (fun t th _ => ?_) s
  dsimp only
  have hown : ((some th, 0) : Space) ≠ Space.main := threadSpaces_ne th _ (List.mem_cons_self ..)
  refine (foldl_mainEq _ _ (fun u sp hsp => ?_) _).trans (addIn_mainEq t hown _ _)
  have hne : sp ≠ Space.main := threadSpaces_ne th sp (List.mem_cons_of_mem _ hsp)
  exact (addIn_mainEq _ hne _ _).trans (seedIn_mainEq u sp)

theorem tooLongWrite_mainEq (m : Nat → List Space) (s : HStore) (server : List Nat) (forum : Bool) (topics : List Nat) :
    MainEq (tooLongWrite m s server forum topics) (tooLongStore s server) := by
  unfold tooLongWrite; split
  · exact (topicListReset_mainEq _ _ _).trans (tooLongStoreAll_mainEq m s server)
  · exact tooLongStoreAll_mainEq m s server

/-- A thread's or a tag's fill in the main history: its page's new ids stored, every hole kept, and R2's hole
`[a + 1, M − 1]` below each new id `M` (the main history is one of `M`'s other spaces). -/
theorem fillOthers_stored (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m sp fresh a closed).stored = s.stored :=
  foldl_field (·.stored) _ (fun t _ => addFanAllIn_field (·.stored) (fun t sp _ _ => withHolesIn_stored t sp _) t _ _ _) _ s
theorem fillOthers_unverified (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m sp fresh a closed).unverified = s.unverified :=
  foldl_field (·.unverified) _ (fun t _ => addFanAllIn_field (·.unverified) (fun t sp _ _ => withHolesIn_unverified t sp _) t _ _ _) _ s
theorem fillOthers_synced (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m sp fresh a closed).synced = s.synced :=
  foldl_field (·.synced) _ (fun t _ => addFanAllIn_field (·.synced) (fun t sp _ _ => withHolesIn_synced t sp _) t _ _ _) _ s
theorem fillOthers_behind (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m sp fresh a closed).behind = s.behind :=
  foldl_field (·.behind) _ (fun t _ => addFanAllIn_field (·.behind) (fun t sp _ _ => withHolesIn_behind t sp _) t _ _ _) _ s

theorem fillOthers_hole (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) (i : Nat)
    (h : s.hole i ∨ (sp ≠ Space.main ∧ ∃ M ∈ fresh, Space.main ∈ m M ∧ a + 1 ≤ i ∧ i ≤ M - 1)) :
    (s.fillOthers m sp fresh a closed).hole i := by
  unfold HStore.fillOthers
  refine foldl_hole_of _ i (fun t id h => addFanAllIn_hole t _ _ _ i (Or.inl h)) _ s ?_
  rcases h with h | ⟨hsp, M, hM, hmM, h1, h2⟩
  · exact Or.inl h
  · refine Or.inr ⟨M, List.mem_filter.mpr ⟨hM, decide_eq_true (by omega)⟩, fun t => addFanAllIn_hole t _ _ _ i (Or.inr ⟨?_, h1, ?_⟩)⟩
    · exact List.mem_filter.mpr ⟨hmM, by simpa using Ne.symm hsp⟩
    · rw [if_neg hsp]; exact h2

theorem storePageIn_other (s : HStore) (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main) (page : List Nat)
    (closed : Nat × Nat) :
    let X := s.storePageIn m sp page closed
    X.stored = s.stored ++ page.filter (fun i => !s.stored.contains i) ∧ X.unverified = s.unverified ∧
      X.behind = s.behind ∧
      ∀ i, (s.hole i ∨ ∃ M ∈ page.filter (fun i => !s.stored.contains i), Space.main ∈ m M ∧
        s.anchor + 1 ≤ i ∧ i ≤ M - 1) → X.hole i := by
  intro X
  simp only [X, HStore.storePageIn, if_neg hsp]
  refine ⟨?_, ?_, ?_, fun i hi => ?_⟩
  · rw [raised_stored, withHolesIn_stored, fillOthers_stored]
  · rw [raised_unverified, withHolesIn_unverified, fillOthers_unverified]
  · rw [raised_behind, withHolesIn_behind, fillOthers_behind]
  · simp only [HStore.hole, raised_holes]
    rw [show ∀ (t : HStore) l, (t.withHolesIn sp l).holes = t.holes from fun t l => (withHolesIn_mainEq t hsp l).holes]
    refine fillOthers_hole _ m sp _ s.anchor closed i ?_
    rcases hi with hi | ⟨M, hM, hmM, h1, h2⟩
    · exact Or.inl hi
    · exact Or.inr ⟨hsp, M, hM, hmM, h1, h2⟩

theorem inHole_iff (s : HStore) (i : Nat) : s.inHole i = true ↔ s.hole i := by
  simp [HStore.inHole, HStore.hole, List.any_eq_true]

/-! ### In-order delivery (R3) -/

theorem deliverInOrder_of {s : HStore} {xs : List Nat} {lo hi : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi) : s.deliverInOrder xs =
      ({ s with stored := s.stored ++ xs.filter (fun i => !s.stored.contains i),
                holes := (match s.synced with
                  | some a => if a < hi then subtractRange s.holes (a + 1) hi else s.holes
                  | none => s.holes ++ uncovered s.holes 1 (lo - 1)),
                synced := some (max s.anchor hi) } : HStore).clearAboveIf (s.clearsAbove hi) hi := by
  unfold HStore.deliverInOrder; rw [hlo, hhi]; rfl

theorem clearAbove_eq (s : HStore) (x : Nat) : ∃ h, s.clearAbove x = { s with holes := h } := by
  unfold HStore.clearAbove; split
  · exact ⟨_, rfl⟩
  · exact ⟨s.holes, rfl⟩

@[simp] theorem clearAbove_stored (s : HStore) (x : Nat) : (s.clearAbove x).stored = s.stored := by
  obtain ⟨h, e⟩ := clearAbove_eq s x; rw [e]
@[simp] theorem clearAbove_unverified (s : HStore) (x : Nat) : (s.clearAbove x).unverified = s.unverified := by
  obtain ⟨h, e⟩ := clearAbove_eq s x; rw [e]
@[simp] theorem clearAbove_behind (s : HStore) (x : Nat) : (s.clearAbove x).behind = s.behind := by
  obtain ⟨h, e⟩ := clearAbove_eq s x; rw [e]
@[simp] theorem clearAbove_synced (s : HStore) (x : Nat) : (s.clearAbove x).synced = s.synced := by
  obtain ⟨h, e⟩ := clearAbove_eq s x; rw [e]

theorem clearAboveIf_eq (s : HStore) (c : Bool) (x : Nat) : ∃ h, s.clearAboveIf c x = { s with holes := h } := by
  unfold HStore.clearAboveIf; split
  · exact clearAbove_eq s x
  · exact ⟨s.holes, rfl⟩
@[simp] theorem clearAboveIf_stored (s : HStore) (c : Bool) (x : Nat) : (s.clearAboveIf c x).stored = s.stored := by
  obtain ⟨h, e⟩ := clearAboveIf_eq s c x; rw [e]
@[simp] theorem clearAboveIf_unverified (s : HStore) (c : Bool) (x : Nat) :
    (s.clearAboveIf c x).unverified = s.unverified := by
  obtain ⟨h, e⟩ := clearAboveIf_eq s c x; rw [e]
@[simp] theorem clearAboveIf_behind (s : HStore) (c : Bool) (x : Nat) : (s.clearAboveIf c x).behind = s.behind := by
  obtain ⟨h, e⟩ := clearAboveIf_eq s c x; rw [e]
@[simp] theorem clearAboveIf_synced (s : HStore) (c : Bool) (x : Nat) : (s.clearAboveIf c x).synced = s.synced := by
  obtain ⟨h, e⟩ := clearAboveIf_eq s c x; rw [e]
@[simp] theorem clearAboveIf_spaceHoles (s : HStore) (c : Bool) (x : Nat) :
    (s.clearAboveIf c x).spaceHoles = s.spaceHoles := by
  obtain ⟨h, e⟩ := clearAboveIf_eq s c x; rw [e]

/-! The too-long store: `tooLongBase` and its top's clear (phase C2's H1), which writes nothing but holes. -/

theorem tooLongStore_eq (s : HStore) (server : List Nat) :
    ∃ h, tooLongStore s server = { tooLongBase s server with holes := h } := by
  unfold tooLongStore; split
  · exact clearAboveIf_eq _ _ _
  · exact ⟨_, rfl⟩
@[simp] theorem tooLongStore_stored (s : HStore) (server : List Nat) :
    (tooLongStore s server).stored = (tooLongBase s server).stored := by
  obtain ⟨h, e⟩ := tooLongStore_eq s server; rw [e]
@[simp] theorem tooLongStore_unverified (s : HStore) (server : List Nat) :
    (tooLongStore s server).unverified = (tooLongBase s server).unverified := by
  obtain ⟨h, e⟩ := tooLongStore_eq s server; rw [e]
@[simp] theorem tooLongStore_behind (s : HStore) (server : List Nat) :
    (tooLongStore s server).behind = (tooLongBase s server).behind := by
  obtain ⟨h, e⟩ := tooLongStore_eq s server; rw [e]
@[simp] theorem tooLongStore_synced (s : HStore) (server : List Nat) :
    (tooLongStore s server).synced = (tooLongBase s server).synced := by
  obtain ⟨h, e⟩ := tooLongStore_eq s server; rw [e]
theorem tooLongStore_spaceHoles' (s : HStore) (server : List Nat) :
    (tooLongStore s server).spaceHoles = (tooLongBase s server).spaceHoles := by
  obtain ⟨h, e⟩ := tooLongStore_eq s server; rw [e]
theorem tooLongStore_marks' (s : HStore) (server : List Nat) :
    (tooLongStore s server).marks = (tooLongBase s server).marks := by
  obtain ⟨h, e⟩ := tooLongStore_eq s server; rw [e]
@[simp] theorem tooLongBase_marks (s : HStore) (server : List Nat) : (tooLongBase s server).marks = s.marks := rfl
@[simp] theorem tooLongBase_spaceHoles (s : HStore) (server : List Nat) :
    (tooLongBase s server).spaceHoles = s.spaceHoles := rfl
theorem tooLongClosed_eq (s : HStore) (server : List Nat) :
    ∃ h, tooLongClosed s server = { tooLongClosed0 s server with holes := h } := by
  unfold tooLongClosed; split
  · exact clearAboveIf_eq _ _ _
  · exact ⟨_, rfl⟩
@[simp] theorem tooLongClosed_stored (s : HStore) (server : List Nat) :
    (tooLongClosed s server).stored = (tooLongClosed0 s server).stored := by
  obtain ⟨h, e⟩ := tooLongClosed_eq s server; rw [e]
@[simp] theorem tooLongClosed_unverified (s : HStore) (server : List Nat) :
    (tooLongClosed s server).unverified = (tooLongClosed0 s server).unverified := by
  obtain ⟨h, e⟩ := tooLongClosed_eq s server; rw [e]
@[simp] theorem tooLongClosed_behind (s : HStore) (server : List Nat) :
    (tooLongClosed s server).behind = (tooLongClosed0 s server).behind := by
  obtain ⟨h, e⟩ := tooLongClosed_eq s server; rw [e]

theorem deliverInOrder_stored {s : HStore} {xs : List Nat} (i : Nat) :
    i ∈ (s.deliverInOrder xs).stored ↔ i ∈ s.stored ∨ i ∈ xs := by
  cases hxs : xs with
  | nil => simp [HStore.deliverInOrder, listMin]
  | cons x t =>
    obtain ⟨lo, hlo⟩ : ∃ lo, listMin (x :: t) = some lo := ⟨_, rfl⟩
    obtain ⟨hi, hhi⟩ : ∃ hi, listMax (x :: t) = some hi := ⟨_, rfl⟩
    rw [deliverInOrder_of hlo hhi]
    simp only [clearAboveIf_stored, List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not]
    constructor
    · rintro (h | ⟨h, _⟩)
      · exact Or.inl h
      · exact Or.inr h
    · rintro (h | h)
      · exact Or.inl h
      · by_cases hs : i ∈ s.stored
        · exact Or.inl hs
        · exact Or.inr ⟨h, hs⟩

@[simp] theorem deliverInOrder_unverified (s : HStore) (xs : List Nat) :
    (s.deliverInOrder xs).unverified = s.unverified := by
  unfold HStore.deliverInOrder; split <;> simp
@[simp] theorem deliverInOrder_behind (s : HStore) (xs : List Nat) : (s.deliverInOrder xs).behind = s.behind := by
  unfold HStore.deliverInOrder; split <;> simp

/-- A hole in-order delivery clears lay over `(a, hi]` (above the anchor, to the batch's newest) or, with nothing stored
above the batch's newest, from it up. -/
theorem deliverInOrder_cleared {s : HStore} {xs : List Nat} {lo hi i : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi) (hh : s.hole i) (hn : ¬ (s.deliverInOrder xs).hole i) :
    (∃ a, s.synced = some a ∧ a < i ∧ i ≤ hi) ∨
      ((∀ j ∈ (s.deliverInOrder xs).stored, j ≤ hi) ∧ hi ≤ i) := by
  rw [deliverInOrder_of hlo hhi] at hn ⊢
  simp only [clearAboveIf_stored]
  unfold HStore.clearAboveIf at hn
  split at hn
  · unfold HStore.clearAbove at hn
    simp only [HStore.hole] at hh hn
    split at hn
    · rename_i hall
      simp only [List.all_eq_true, decide_eq_true_eq] at hall
      rw [inHole_subtract] at hn
      by_cases hlt : hi ≤ i
      · exact Or.inr ⟨hall, hlt⟩
      · cases hsy : s.synced with
        | none =>
          simp only [hsy] at hn
          exact absurd ⟨(inHole_append_uncovered _ _ _ i).mpr (Or.inl hh), by omega⟩ hn
        | some a =>
          simp only [hsy] at hn
          split at hn
          · rw [inHole_subtract] at hn
            have hr : a + 1 ≤ i ∧ i ≤ hi := Classical.byContradiction fun hc => hn ⟨⟨hh, hc⟩, by omega⟩
            exact Or.inl ⟨a, rfl, by omega, hr.2⟩
          · exact absurd ⟨hh, by omega⟩ hn
    · cases hsy : s.synced with
      | none =>
        simp only [hsy] at hn
        exact absurd ((inHole_append_uncovered _ _ _ i).mpr (Or.inl hh)) hn
      | some a =>
        simp only [hsy] at hn
        split at hn
        · rw [inHole_subtract] at hn
          have hr : a + 1 ≤ i ∧ i ≤ hi := Classical.byContradiction fun hc => hn ⟨hh, hc⟩
          exact Or.inl ⟨a, rfl, by omega, hr.2⟩
        · exact absurd hh hn
  · simp only [HStore.hole] at hh hn
    cases hsy : s.synced with
    | none =>
      simp only [hsy] at hn
      exact absurd ((inHole_append_uncovered _ _ _ i).mpr (Or.inl hh)) hn
    | some a =>
      simp only [hsy] at hn
      split at hn
      · rw [inHole_subtract] at hn
        have hr : a + 1 ≤ i ∧ i ≤ hi := Classical.byContradiction fun hc => hn ⟨hh, hc⟩
        exact Or.inl ⟨a, rfl, by omega, hr.2⟩
      · exact absurd hh hn

/-- One chat's agreement after in-order delivery (R3) of a batch `xs` to a store `t` that owes nothing any more: `B` the
ids it owed, `S` the chat's server before and `S'` after (the batch's new ids added). A hole the delivery clears lies
above the anchor up to the batch (every server id there is stored, owed and delivered, or in the batch; a stored id
there off the server is a ghost, unverified above the anchor) or above the batch with nothing stored above it (no server
id there but stored or owed ones, all delivered). An owed id loses its exemption: on the server it is delivered, off it
a stored one is unverified. -/
theorem match_inOrder {t : HStore} {B R S S' xs : List Nat} {ex : Nat → Prop}
    (hm : ∀ i, ¬ t.hole i → i ∉ t.unverified → i ∉ B → ¬ ex i → (i ∈ S ↔ i ∈ t.stored))
    (hS : ∀ i ∈ S, i ∈ S') (hS' : ∀ i ∈ S', i ∈ S ∨ i ∈ xs) (hxs : ∀ i ∈ xs, i ∈ S')
    (hown : ∀ b ∈ B, b ∈ S' → b ∈ xs ∨ b ∈ R)
    (hoff : ∀ b ∈ B, b ∉ S' → b ∈ t.stored → b ∈ t.unverified ∨ t.hole b)
    (habove : ∀ a, t.synced = some a → ∀ i ∈ S', a < i → i ∈ t.stored ∨ i ∈ B ∨ i ∈ xs)
    (htop : ∀ hi, listMax xs = some hi → ∀ i ∈ S', hi < i → i ∈ t.stored ∨ i ∈ B)
    (hghost : ∀ a, t.synced = some a → ∀ i ∈ t.stored, i ∉ S' → i ∈ t.unverified ∨ i ≤ a ∨ ex i)
    (i : Nat) (hh : ¬ (t.deliverInOrder xs).hole i) (hu : i ∉ t.unverified) (hiR : i ∉ R) (hex : ¬ ex i) :
    i ∈ S' ↔ i ∈ (t.deliverInOrder xs).stored := by
  rw [deliverInOrder_stored]
  by_cases hold : t.hole i
  · -- a hole the delivery cleared
    by_cases hne : xs = []
    · subst hne; simp [HStore.deliverInOrder, listMin] at hh; exact absurd hold hh
    · obtain ⟨lo, hlo⟩ : ∃ lo, listMin xs = some lo := by
        cases xs with
        | nil => exact absurd rfl hne
        | cons x rest => exact ⟨_, rfl⟩
      obtain ⟨hi, hhi⟩ : ∃ hi, listMax xs = some hi := by
        cases xs with
        | nil => exact absurd rfl hne
        | cons x rest => exact ⟨_, rfl⟩
      rcases deliverInOrder_cleared hlo hhi hold hh with ⟨a, ha, hai, hih⟩ | ⟨hall, hhii⟩
      · constructor
        · intro hiS
          rcases habove a ha i hiS hai with h | h | h
          · exact Or.inl h
          · exact Or.inr ((hown i h hiS).resolve_right hiR)
          · exact Or.inr h
        · rintro (h | h)
          · exact Classical.byContradiction fun hns => by
              rcases hghost a ha i h hns with h' | h' | h'
              · exact hu h'
              · omega
              · exact hex h'
          · exact hxs i h
      · have hmem := listMax_mem hhi
        have hge := listMax_ge hhi
        constructor
        · intro hiS
          by_cases hle : i ≤ hi
          · have : i = hi := by omega
            subst this; exact Or.inr hmem
          · rcases htop hi hhi i hiS (by omega) with h | h
            · exact absurd (hall i ((deliverInOrder_stored i).mpr (Or.inl h))) hle
            · exact absurd (hge i ((hown i h hiS).resolve_right hiR)) hle
        · intro h
          have hle := hall i ((deliverInOrder_stored i).mpr h)
          have : i = hi := by omega
          subst this; exact hxs _ hmem
  · by_cases hB : i ∈ B
    · constructor
      · intro hiS; exact Or.inr ((hown i hB hiS).resolve_right hiR)
      · rintro (h | h)
        · exact Classical.byContradiction fun hns => (hoff i hB hns h).elim hu hold
        · exact hxs i h
    · have := hm i hold hu hB hex
      constructor
      · intro hiS
        rcases hS' i hiS with h | h
        · exact Or.inl (this.mp h)
        · exact Or.inr h
      · rintro (h | h)
        · exact hS i (this.mpr h)
        · exact hxs i h


/-- `i` lies in a hole of space `sp`. -/
def HStore.holeIn (s : HStore) (sp : Space) (i : Nat) : Prop := ∃ h ∈ s.holesIn sp, h.1 ≤ i ∧ i ≤ h.2

theorem inHoleIn_iff (s : HStore) (sp : Space) (i : Nat) : s.inHoleIn sp i = true ↔ s.holeIn sp i := by
  simp [HStore.inHoleIn, HStore.holeIn, List.any_eq_true]

theorem holesIn_main (s : HStore) : s.holesIn Space.main = s.holes := by simp [HStore.holesIn]

@[simp] theorem holes_withHoles (s : HStore) (l : List (Nat × Nat)) : (s.withHoles l).holes = l := rfl

theorem lookup_filter_ne : ∀ (l : List (Space × List (Nat × Nat))) {sp sp' : Space}, sp' ≠ sp →
    (l.filter (·.1 != sp)).lookup sp' = l.lookup sp'
  | [], _, _, _ => rfl
  | (k, b) :: rest, sp, sp', h => by
    by_cases hk : k = sp
    · subst hk
      simp [List.lookup, show (sp' == k) = false by simpa using h, lookup_filter_ne rest h]
    · simp only [List.filter_cons, show (k != sp) = true by simpa using hk, ite_true, List.lookup]
      split <;> simp_all [lookup_filter_ne rest h]

@[simp] theorem holesIn_withHolesIn_same (s : HStore) (sp : Space) (l : List (Nat × Nat)) :
    (s.withHolesIn sp l).holesIn sp = l := by
  by_cases h : sp = Space.main
  · simp [HStore.withHolesIn, HStore.holesIn, h]
  · simp [HStore.withHolesIn, HStore.holesIn, h]

@[simp] theorem holesIn_withHolesIn_other (s : HStore) {sp sp' : Space} (l : List (Nat × Nat)) (hne : sp' ≠ sp) :
    (s.withHolesIn sp l).holesIn sp' = s.holesIn sp' := by
  by_cases h : sp = Space.main
  · subst h; simp [HStore.withHolesIn, HStore.holesIn, hne]
  · by_cases h' : sp' = Space.main
    · simp [HStore.withHolesIn, HStore.holesIn, h, h']
    · simp [HStore.withHolesIn, HStore.holesIn, h, h', List.lookup, show (sp' == sp) = false by simpa using hne,
        lookup_filter_ne s.spaceHoles hne]

/-- The agreement the invariant carries (what M5's `HAgrees` was): outside its holes, its unverified ids and the ids
its channel's difference still owes, a chat's store has exactly the server's. G (`HAgrees`) follows from it and
`AnchorOk`'s place of the owed ids (`hAgrees_of`). -/
def HMatch (w : HistoryWorld) : Prop :=
  ∀ c ∈ w.chats, ∀ i, ¬ (w.store c.peer).hole i → i ∉ (w.store c.peer).unverified → i ∉ (w.store c.peer).behind →
    (c.peer, i) ∉ w.cleared → (i ∈ c.server ↔ i ∈ (w.store c.peer).stored)

-- An agreement's excuse carried to the world before a move: as it is, or across the move's `hclw`.
set_option hygiene false in
macro "clr" : tactic => `(tactic| first | exact hclr | (rwa [hclw] at hclr) | (simpa [hclw] using hclr) | (simpa using hclr) | (simpa [hdp] using hclr) | (simpa [hpd] using hclr) | (simpa [hclw, hdp] using hclr) | (simpa [hclw, hpd] using hclr) | (simp_all))

/-- The `confGhosts` excuse carried back across a move: the cleared tops the same or fewer, the owed ids no more. -/
theorem excuse_of {p q r t : Prop} (h : ¬ p ∨ r) (hp : q → p) (hr : r → t) : ¬ q ∨ t :=
  h.imp (fun h1 h2 => h1 (hp h2)) hr

set_option hygiene false in
macro "xcl" : tactic => `(tactic| first | exact id | (intro h; rwa [hclw]) | (intro h; simpa [hclw] using h) | (intro h; simpa using h))

set_option hygiene false in
macro "bh" : tactic => `(tactic| first | exact hb | (rwa [hXb] at hb) | (rwa [← hXb] at hb) | (rwa [hbe] at hb) | (rwa [← hbe] at hb) | (rwa [hb'] at hb) | (rwa [xb] at hb) | (simpa using hb) | exact And.left hb | (rw [hdp]; exact And.left hb) | (rw [← hdp]; exact And.left hb) | (simp_all; done) | (simp_all; exact hb) | (simp_all; exact And.left hb))

/-! ### The history-clear tops (H6) are a ghost no move touches -/

@[simp] theorem HistoryWorld.setStore_cleared (w : HistoryWorld) (p : Nat) (s : HStore) :
    (w.setStore p s).cleared = w.cleared := rfl

@[simp] theorem HistoryWorld.writeStore_cleared (w : HistoryWorld) (p : Nat) (s : HStore) :
    (w.writeStore p s).cleared = w.cleared := rfl

@[simp] theorem HistoryWorld.setRecord_cleared (w : HistoryWorld) (r : PageRec) :
    (w.setRecord r).cleared = w.cleared := rfl

@[simp] theorem HistoryWorld.feed_cleared (w : HistoryWorld) (x : History.Input Token) :
    (w.feed x).cleared = w.cleared := by
  unfold HistoryWorld.feed; split <;> rfl

@[simp] theorem HistoryWorld.commit_cleared (w : HistoryWorld) (t : Token) (plan : Plan Token) :
    (w.commit t plan).cleared = w.cleared := by
  unfold HistoryWorld.commit; split
  · rfl
  · dsimp only; split
    · split <;> rfl
    · split
      · split <;> rfl
      · split <;> rfl

@[simp] theorem HistoryWorld.performEffect_cleared (w : HistoryWorld) (x : History.Effect Token) :
    (w.performEffect x).cleared = w.cleared := by
  cases x with
  | readCandidates t e c y content =>
    cases h : content.bind w.record? <;> simp [HistoryWorld.performEffect, h, HistoryWorld.setRecord]
  | confirm t e b content =>
    cases h : content.bind w.record? <;> simp [HistoryWorld.performEffect, h, HistoryWorld.setRecord]
  | commit t plan => exact HistoryWorld.commit_cleared w t plan
  | _ => rfl

@[simp] theorem HistoryWorld.killed_cleared (w : HistoryWorld) : w.killed.cleared = w.cleared := rfl

@[simp] theorem HistoryWorld.launched_cleared (w : HistoryWorld) : w.launched.cleared = w.cleared := rfl

/-- G, no hidden gap (`HistoryAgrees.b`, the no-hidden-gap design's Goal 2): every server id a chat's store neither
stores nor holes is above every id it stores; and, outside its holes and unverified ids, every id it stores is the
server's. Ids the channel's difference owes excuse nothing. -/
def HAgrees (w : HistoryWorld) : Prop :=
  ∀ c ∈ w.chats,
    (∀ i ∈ c.server, i ∈ (w.store c.peer).stored ∨ (w.store c.peer).hole i ∨ ∀ j ∈ (w.store c.peer).stored, j < i) ∧
    (∀ i ∈ (w.store c.peer).stored, (w.store c.peer).hole i ∨ i ∈ (w.store c.peer).unverified ∨ i ∈ c.server)

/-- Every message lies in the main history. -/
theorem spacesOf_main (w : HistoryWorld) (i : Nat) : Space.main ∈ w.spacesOf i := by
  simp [HistoryWorld.spacesOf, MsgSpaces.spaces]

theorem spacesOf_congr {w w' : HistoryWorld} (h : w'.spaces = w.spaces) (i : Nat) : w'.spacesOf i = w.spacesOf i := by
  simp [HistoryWorld.spacesOf, h]

theorem serverIn_sub {w : HistoryWorld} {p : Nat} {sp : Space} {i : Nat} (h : i ∈ w.serverIn p sp) :
    i ∈ w.serverIds p := (List.mem_filter.mp h).1

/-- What a page record (sent under the current gaps) keeps true of the world. -/
structure RecOk (w : HistoryWorld) (r : PageRec) : Prop where
  ids : ∀ i ∈ r.ids, i ∈ w.serverIds r.entry.key.peer ∨ (r.entry.key.peer, i) ∈ w.deleted
  /-- Its page holds every server id of its space that it justifies, unless stored or owed (Task 3: the space's ids). -/
  window : safeShape r.entry = true → r.b = bounds r.entry.direction r.entry.count →
    ∀ i ∈ w.serverIds r.entry.key.peer, r.entry.sp ∈ w.spacesOf i → inRange r.justified i = true →
      i ∈ r.ids ∨ i ∈ (w.store r.entry.key.peer).stored ∨ i ∈ (w.store r.entry.key.peer).behind
  /-- Its candidates are every stored id of its space it justifies that the server no longer has. -/
  cands : ∀ cs, r.cands = some cs → ∀ i ∈ (w.store r.entry.key.peer).stored, r.entry.sp ∈ w.spacesOf i →
    i ∉ w.serverIds r.entry.key.peer → i ∉ (w.store r.entry.key.peer).unverified → inRange r.justified i = true → i ∈ cs
  gone : ∀ g, r.gone = some g → ∀ i ∈ g, i ∉ w.serverIds r.entry.key.peer ∧ i < w.nextId
  batch : ∀ g, r.gone = some g → ∀ i ∈ r.batch, i ∉ w.serverIds r.entry.key.peer →
    i ∈ (w.store r.entry.key.peer).stored → i ∉ (w.store r.entry.key.peer).unverified → i ∈ g
  /-- What its confirmation found the server still has stays there unless deleted (M5b's revalidation settles it). -/
  found : ∀ f, r.found = some f → ∀ i ∈ f, i ∈ w.serverIds r.entry.key.peer ∨ (r.entry.key.peer, i) ∈ w.deleted

/-- What every page record keeps true, across gaps too (the stale commit's, `staleCloseOk`): its ids are below its `next`,
and every server id below its `next` that its page justifies is in the page or the store. An id the server dropped in a
gap since only leaves the server; an id made since is at or above `next`. -/
structure StaleOk (w : HistoryWorld) (r : PageRec) : Prop where
  ids : ∀ i ∈ r.ids, i < r.next
  /-- Its ids are real ones: it was answered from server ids (phase C4i). -/
  real : ∀ i ∈ r.ids, 0 < i ∧ i ≤ topId
  /-- A page of a shape the host can justify lies in the range it justifies (`pageOf_inJust`). -/
  inJust : safeShape r.entry = true → r.b = bounds r.entry.direction r.entry.count →
    ∀ i ∈ r.ids, inRange r.justified i = true
  next : r.next ≤ w.nextId
  window : safeShape r.entry = true → r.b = bounds r.entry.direction r.entry.count →
    ∀ i ∈ w.serverIds r.entry.key.peer, r.entry.sp ∈ w.spacesOf i → i < r.next → inRange r.justified i = true →
      i ∈ r.ids ∨ i ∈ (w.store r.entry.key.peer).stored

/-- A step that only adds ids at or above the next id, drops server ids, and keeps every stored id still on the server
keeps a record's `StaleOk`. -/
theorem StaleOk.mono {w w' : HistoryWorld} {r : PageRec} (h : StaleOk w r) (hn : w.nextId ≤ w'.nextId)
    (hsrv : ∀ i ∈ w'.serverIds r.entry.key.peer, i < r.next → i ∈ w.serverIds r.entry.key.peer)
    (hst : ∀ i ∈ w'.serverIds r.entry.key.peer, i ∈ (w.store r.entry.key.peer).stored →
      i ∈ (w'.store r.entry.key.peer).stored) (hsp : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : StaleOk w' r where
  ids := h.ids
  real := h.real
  inJust := h.inJust
  next := Nat.le_trans h.next hn
  window := fun h1 h2 i hi hsp' hlt hin =>
    (h.window h1 h2 i (hsrv i hi hlt) (spacesOf_congr hsp i ▸ hsp') hlt hin).imp id (hst i hi)

structure HInv (w : HistoryWorld) : Prop where
  nodup : (w.chats.map (·.peer)).Nodup
  nextPos : 0 < w.nextId
  sorted : ∀ c ∈ w.chats, c.server.Pairwise (· < ·)
  pos : ∀ c ∈ w.chats, ∀ i ∈ c.server, 0 < i
  fresh : ∀ c ∈ w.chats, ∀ i ∈ c.server, i < w.nextId
  storedFresh : ∀ p, ∀ i ∈ (w.store p).stored, i < w.nextId
  deletedOff : ∀ p i, (p, i) ∈ w.deleted → i ∉ w.serverIds p ∧ i ∉ (w.store p).stored ∧ i < w.nextId
  agrees : HMatch w
  ghosts : ∀ c ∈ w.chats, c.reconciles = false → ∀ i ∈ (w.store c.peer).stored, i ∉ c.server →
    i ∈ (w.store c.peer).unverified
  records : ∀ r ∈ w.answered, r.gaps = w.gaps → (w.chat? r.entry.key.peer).isSome → RecOk w r
  stale : ∀ r ∈ w.answered, StaleOk w r
  /-- A history-clear top is no server id of its chat, below the next id, a real id, and below every id its chat owes
  (H6: what it owes was made after it). -/
  clearedOff : ∀ q ∈ w.cleared, q.2 ∉ w.serverIds q.1 ∧ q.2 < w.nextId ∧ 0 < q.2 ∧ q.2 ≤ topId ∧
    ∀ b ∈ (w.store q.1).behind, q.2 < b

/-- The history-clear tops stay off the server and below the next id when every server id after a move was one before
or is new. -/
theorem HInv.clearedOff_of {w w' : HistoryWorld} (hi : HInv w) (hcl : w'.cleared = w.cleared)
    (hn : w.nextId ≤ w'.nextId) (hsv : ∀ p i, i ∈ w'.serverIds p → i ∈ w.serverIds p ∨ w.nextId ≤ i)
    (hbe : ∀ p b, b ∈ (w'.store p).behind → b ∈ (w.store p).behind ∨ w.nextId ≤ b) :
    ∀ q ∈ w'.cleared, q.2 ∉ w'.serverIds q.1 ∧ q.2 < w'.nextId ∧ 0 < q.2 ∧ q.2 ≤ topId ∧
      ∀ b ∈ (w'.store q.1).behind, q.2 < b := fun q hq => by
  rw [hcl] at hq
  obtain ⟨h1, h2, h3, h4, h5⟩ := hi.clearedOff q hq
  refine ⟨fun h => ?_, by omega, h3, h4, fun b hb => (hbe _ b hb).elim (h5 b) fun h => by omega⟩
  rcases hsv _ _ h with h | h
  · exact h1 h
  · omega

/-- So with the chats and the next id kept. -/
theorem HInv.clearedOff_same {w w' : HistoryWorld} (hi : HInv w) (hcl : w'.cleared = w.cleared)
    (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hbe : ∀ p b, b ∈ (w'.store p).behind → b ∈ (w.store p).behind) :
    ∀ q ∈ w'.cleared, q.2 ∉ w'.serverIds q.1 ∧ q.2 < w'.nextId ∧ 0 < q.2 ∧ q.2 ≤ topId ∧
      ∀ b ∈ (w'.store q.1).behind, q.2 < b :=
  hi.clearedOff_of hcl (by omega) (fun p i h => by
    left; simpa [HistoryWorld.serverIds, HistoryWorld.chat?, hc] using h) fun p b h => Or.inl (hbe p b h)

/-- A step that leaves the chats, the stores, the deletions, the gaps and the records keeps the invariant. -/
theorem HInv.congr {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hs : w'.stores = w.stores) (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps)
    (ha : w'.answered = w.answered) (hsp : w'.spaces = w.spaces := by first | rfl | simp)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  have hrec : ∀ r, RecOk w r → RecOk w' r := fun r h =>
    { ids := fun i hi' => by rw [hsv, hd]; exact h.ids i hi'
      window := fun h1 h2 i hi' hsp' hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hin
      cands := fun cs hcs i hi' hsp' hns hu hin => by
        rw [hst] at hi' hu; rw [hsv] at hns; exact h.cands cs hcs i hi' (spacesOf_congr hsp i ▸ hsp') hns hu hin
      gone := fun g hg' i hi' => by rw [hsv, hn]; exact h.gone g hg' i hi'
      batch := fun g hg' i hi' hns hsi hu => by
        rw [hsv] at hns; rw [hst] at hsi hu; exact h.batch g hg' i hi' hns hsi hu
      found := fun f hf i hi' => by rw [hsv, hd]; exact h.found f hf i hi' }
  have hstale : ∀ r, StaleOk w r → StaleOk w' r := fun r h =>
    { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next
      window := fun h1 h2 i hi' hsp' hlt hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hlt hin }
  exact { nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos, fresh := by rw [hc, hn]; exact hi.fresh,
          storedFresh := fun p i h => by rw [hst] at h; rw [hn]; exact hi.storedFresh p i h,
          deletedOff := fun p i h => by rw [hd] at h; rw [hsv, hst, hn]; exact hi.deletedOff p i h,
          agrees := fun c hcm i h1 h2 => by rw [hc] at hcm; rw [hst] at h1 h2 ⊢; rw [hclw]; exact hi.agrees c hcm i h1 h2,
          ghosts := fun c hcm hr i h1 h2 => by rw [hc] at hcm; rw [hst] at h1 ⊢; exact hi.ghosts c hcm hr i h1 h2,
          records := fun r hr hgr hk => by rw [ha] at hr; rw [hg] at hgr; exact hrec r (hi.records r hr hgr (known_of_chats hc hk))
          stale := fun r hr => by rw [ha] at hr; exact hstale r (hi.stale r hr)
          clearedOff := fun q hq => by rw [hclw] at hq; rw [hsv, hn, hst]; exact hi.clearedOff q hq }

/-- A step that changes some messages' spaces and nothing else keeps the invariant when each such message is, in every
chat, stored exactly where it is the server's (a retag: the message stored in its chat and in no other). The records'
windows ask only of server ids not stored, their candidates only of stored ids not the server's. -/
theorem HInv.respace {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hs : w'.stores = w.stores) (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps)
    (ha : w'.answered = w.answered)
    (hsrv : ∀ p i, w'.spacesOf i ≠ w.spacesOf i → i ∈ w.serverIds p → i ∈ (w.store p).stored)
    (hstd : ∀ p i, w'.spacesOf i ≠ w.spacesOf i → i ∈ (w.store p).stored → i ∈ w.serverIds p)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  have hrec : ∀ r, RecOk w r → RecOk w' r := fun r h =>
    { ids := fun i hi' => by rw [hsv, hd]; exact h.ids i hi'
      window := fun h1 h2 i hi' hsp' hin => by
        rw [hsv] at hi'; rw [hst]
        by_cases he : w'.spacesOf i = w.spacesOf i
        · exact h.window h1 h2 i hi' (he ▸ hsp') hin
        · exact Or.inr (Or.inl (hsrv _ i he hi'))
      cands := fun cs hcs i hi' hsp' hns hu hin => by
        rw [hst] at hi' hu; rw [hsv] at hns
        by_cases he : w'.spacesOf i = w.spacesOf i
        · exact h.cands cs hcs i hi' (he ▸ hsp') hns hu hin
        · exact absurd (hstd _ i he hi') hns
      gone := fun g hg' i hi' => by rw [hsv, hn]; exact h.gone g hg' i hi'
      batch := fun g hg' i hi' hns hsi hu => by
        rw [hsv] at hns; rw [hst] at hsi hu; exact h.batch g hg' i hi' hns hsi hu
      found := fun f hf i hi' => by rw [hsv, hd]; exact h.found f hf i hi' }
  have hstale : ∀ r, StaleOk w r → StaleOk w' r := fun r h =>
    { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next
      window := fun h1 h2 i hi' hsp' hlt hin => by
        rw [hsv] at hi'; rw [hst]
        by_cases he : w'.spacesOf i = w.spacesOf i
        · exact h.window h1 h2 i hi' (he ▸ hsp') hlt hin
        · exact Or.inr (hsrv _ i he hi') }
  exact { nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos, fresh := by rw [hc, hn]; exact hi.fresh,
          storedFresh := fun p i h => by rw [hst] at h; rw [hn]; exact hi.storedFresh p i h,
          deletedOff := fun p i h => by rw [hd] at h; rw [hsv, hst, hn]; exact hi.deletedOff p i h,
          agrees := fun c hcm i h1 h2 => by rw [hc] at hcm; rw [hst] at h1 h2 ⊢; rw [hclw]; exact hi.agrees c hcm i h1 h2,
          ghosts := fun c hcm hr i h1 h2 => by rw [hc] at hcm; rw [hst] at h1 ⊢; exact hi.ghosts c hcm hr i h1 h2,
          records := fun r hr hgr hk => by rw [ha] at hr; rw [hg] at hgr; exact hrec r (hi.records r hr hgr (known_of_chats hc hk))
          stale := fun r hr => by rw [ha] at hr; exact hstale r (hi.stale r hr)
          clearedOff := fun q hq => by rw [hclw] at hq; rw [hsv, hn, hst]; exact hi.clearedOff q hq }

/-- A world whose stores hold the ids, unverified ids and owed ids another's do, and at least its holes, keeps its
invariant, whatever their anchors: the agreement asks only of ids under no hole. The writers' rules (R2's hole below an
out-of-order store, a fill's hole below its page, I-2's kept holes, the derived anchor) change a store only so. -/
theorem HInv.widen {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps) (ha : w'.answered = w.answered)
    (hstored : ∀ p i, i ∈ (w'.store p).stored ↔ i ∈ (w.store p).stored)
    (hunv : ∀ p, (w'.store p).unverified = (w.store p).unverified)
    (hbeh : ∀ p, (w'.store p).behind = (w.store p).behind)
    (hhole : ∀ p i, (w.store p).hole i → (w'.store p).hole i) (hsp : w'.spaces = w.spaces := by first | rfl | simp)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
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
          agrees := fun c hcm i h1 h2 h3 hclr => by
            rw [hc] at hcm; rw [hunv] at h2; rw [hbeh] at h3; rw [hstored]; rw [hclw] at hclr
            exact hi.agrees c hcm i (fun hh => h1 (hhole _ i hh)) h2 h3 (by clr),
          ghosts := fun c hcm hr i h1 h2 => by
            rw [hc] at hcm; rw [hstored] at h1; rw [hunv]; exact hi.ghosts c hcm hr i h1 h2,
          records := fun r hr hgr hk => by rw [ha] at hr; rw [hg] at hgr; exact hrec r (hi.records r hr hgr (known_of_chats hc hk))
          stale := fun r hr => by rw [ha] at hr; exact hstale r (hi.stale r hr)
          clearedOff := fun q hq => by rw [hclw] at hq; rw [hsv, hn, hbeh]; exact hi.clearedOff q hq }

/-- A world whose stores hold at least another's ids (the new ones the server's), its unverified ids, and its owed
ids still owed, stored or off the server, keeps the invariant when it agrees (`HMatch`): in-order delivery (R3) clears
holes, so its agreement is proved apart. -/
theorem HInv.reshape {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps) (ha : w'.answered = w.answered)
    (hstored : ∀ p i, i ∈ (w.store p).stored → i ∈ (w'.store p).stored)
    (hnew : ∀ p i, i ∈ (w'.store p).stored → i ∈ (w.store p).stored ∨ i ∈ w.serverIds p)
    (hunv : ∀ p, (w'.store p).unverified = (w.store p).unverified)
    (hbeh : ∀ p i, i ∈ (w.store p).behind → i ∈ (w'.store p).behind ∨ i ∈ (w'.store p).stored ∨ i ∉ w.serverIds p)
    (hmatch : HMatch w') (hsp : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp)
    (hbsub : ∀ p b, b ∈ (w'.store p).behind → b ∈ (w.store p).behind) : HInv w' := by
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  -- a stored id the server does not have was stored before
  have hold : ∀ p i, i ∈ (w'.store p).stored → i ∉ w.serverIds p → i ∈ (w.store p).stored := fun p i h hns =>
    (hnew p i h).resolve_right hns
  have hrec : ∀ r, RecOk w r → RecOk w' r := fun r h =>
    { ids := fun i hi' => by rw [hsv, hd]; exact h.ids i hi'
      window := fun h1 h2 i hi' hsp' hin => by
        rw [hsv] at hi'
        rcases h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hin with h' | h' | h'
        · exact Or.inl h'
        · exact Or.inr (Or.inl (hstored _ i h'))
        · rcases hbeh _ i h' with h'' | h'' | h''
          · exact Or.inr (Or.inr h'')
          · exact Or.inr (Or.inl h'')
          · exact absurd hi' h''
      cands := fun cs hcs i hi' hsp' hns hu hin => by
        rw [hsv] at hns; rw [hunv] at hu
        exact h.cands cs hcs i (hold _ i hi' hns) (spacesOf_congr hsp i ▸ hsp') hns hu hin
      gone := fun g hg' i hi' => by rw [hsv, hn]; exact h.gone g hg' i hi'
      batch := fun g hg' i hi' hns hsi hu => by
        rw [hsv] at hns; rw [hunv] at hu
        exact h.batch g hg' i hi' hns (hold _ i hsi hns) hu
      found := fun f hf i hi' => by rw [hsv, hd]; exact h.found f hf i hi' }
  have hstale : ∀ r, StaleOk w r → StaleOk w' r := fun r h =>
    { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next
      window := fun h1 h2 i hi' hsp' hlt hin => by
        rw [hsv] at hi'
        exact (h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hlt hin).imp id (hstored _ i) }
  exact { nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos,
          fresh := by rw [hc, hn]; exact hi.fresh,
          storedFresh := fun p i h => by
            rw [hn]
            rcases hnew p i h with h' | h'
            · exact hi.storedFresh p i h'
            · unfold HistoryWorld.serverIds at h'
              cases hcp : w.chat? p with
              | none => simp [hcp] at h'
              | some c => simp only [hcp, Option.map_some, Option.getD_some] at h'; exact hi.fresh c (chat?_mem hcp).1 i h'
          deletedOff := fun p i h => by
            rw [hd] at h; rw [hsv, hn]
            obtain ⟨h1, h2, h3⟩ := hi.deletedOff p i h
            exact ⟨h1, fun hs => h2 (hold p i hs h1), h3⟩
          agrees := hmatch,
          ghosts := fun c hcm hr i h1 h2 => by
            rw [hc] at hcm; rw [hunv]
            have hcs := serverIds_of_mem hi.nodup hcm
            exact hi.ghosts c hcm hr i (hold _ i h1 (by rw [hcs]; exact h2)) h2,
          records := fun r hr hgr hk => by rw [ha] at hr; rw [hg] at hgr; exact hrec r (hi.records r hr hgr (known_of_chats hc hk))
          stale := fun r hr => by rw [ha] at hr; exact hstale r (hi.stale r hr)
          clearedOff := fun q hq => by rw [hclw] at hq; rw [hsv, hn]; exact (fun ⟨h1, h2, h3, h4, h5⟩ => ⟨h1, h2, h3, h4, fun b hb => h5 b (hbsub _ b hb)⟩) (hi.clearedOff q hq) }

/-- `widen` for a move that writes one store: the world with M5's store `s` in its place keeps the invariant, and the
store it writes, `s'`, holds the same ids and at least `s`'s holes. -/
theorem HInv.widenAt {w W' : HistoryWorld} {p : Nat} {s s' : HStore}
    (hi : HInv { W' with stores := (w.setStore p s).stores }) (hW' : W'.stores = (w.setStore p s').stores)
    (hstored : ∀ i, i ∈ s'.stored ↔ i ∈ s.stored) (hunv : s'.unverified = s.unverified) (hbeh : s'.behind = s.behind)
    (hhole : ∀ i, s.hole i → s'.hole i) : HInv W' := by
  have e1 : ∀ q, ({ W' with stores := (w.setStore p s).stores } : HistoryWorld).store q = if q = p then s else w.store q :=
    fun q => store_setStore w p q s
  have e2 : ∀ q, W'.store q = if q = p then s' else w.store q := fun q => by
    have : W'.store q = (w.setStore p s').store q := by simp [HistoryWorld.store, hW']
    rw [this, store_setStore]
  refine hi.widen rfl rfl rfl rfl rfl (fun q i => ?_) (fun q => ?_) (fun q => ?_) (fun q i => ?_)
  · rw [e1, e2]; by_cases hq : q = p
    · simp only [hq, ite_true]; exact hstored i
    · simp only [hq, ite_false]
  · rw [e1, e2]; by_cases hq : q = p
    · simp only [hq, ite_true]; exact hunv
    · simp only [hq, ite_false]
  · rw [e1, e2]; by_cases hq : q = p
    · simp only [hq, ite_true]; exact hbeh
    · simp only [hq, ite_false]
  · rw [e1, e2]; by_cases hq : q = p
    · simp only [hq, ite_true]; exact hhole i
    · simp only [hq, ite_false]; exact id

theorem hFeed_fields (w : HistoryWorld) (x : History.Input Token) :
    (w.feed x).chats = w.chats ∧ (w.feed x).nextId = w.nextId ∧ (w.feed x).stores = w.stores ∧
      (w.feed x).deleted = w.deleted ∧ (w.feed x).gaps = w.gaps ∧ (w.feed x).answered = w.answered := by
  unfold HistoryWorld.feed; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem HInv.feed {w : HistoryWorld} (hi : HInv w) (x : History.Input Token) : HInv (w.feed x) := by
  obtain ⟨h1, h2, h3, h4, h5, h6⟩ := hFeed_fields w x
  exact hi.congr h1 h2 h3 h4 h5 h6

/-- A chat's lookup after a peer-preserving update of the chats. -/
theorem chat?_map {w : HistoryWorld} {g : HChat → HChat} (hg : ∀ d, (g d).peer = d.peer) (q : Nat) :
    ({ w with chats := w.chats.map g } : HistoryWorld).chat? q = (w.chat? q).map g := by
  simp only [HistoryWorld.chat?, List.find?_map]
  congr 1
  congr 1
  funext d
  simp [hg]

/-- Whether a chat confirms, after an update of the chats that keeps each one's peer and kind. -/
theorem reconciles_map {w : HistoryWorld} {g : HChat → HChat} (hg : ∀ d, (g d).peer = d.peer)
    (hr : ∀ d, (g d).reconciles = d.reconciles) (q : Nat) :
    ({ w with chats := w.chats.map g } : HistoryWorld).reconciles q = w.reconciles q := by
  simp only [HistoryWorld.reconciles, chat?_map hg, Option.map_map]
  congr 2
  funext d
  simp [hr]

/-- Whether a chat confirms, after a step that leaves the chats. -/
theorem reconciles_congr {w w' : HistoryWorld} (hc : w'.chats = w.chats) (q : Nat) : w'.reconciles q = w.reconciles q := by
  simp [HistoryWorld.reconciles, HistoryWorld.chat?, hc]

/-- A chat's kind, read through the world. -/
theorem reconciles_of_mem {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {c : HChat} (hc : c ∈ w.chats) :
    w.reconciles c.peer = c.reconciles := by
  simp [HistoryWorld.reconciles, chat?_of_mem hn hc]

/-- A page sent before a gap writes only on a chat that does not confirm. -/
theorem staleCloseOk_reconciles {w : HistoryWorld} {r : PageRec} {closed : Nat × Nat}
    (h : w.staleCloseOk r closed = true) : w.reconciles r.entry.key.peer = false := by
  simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, Bool.not_eq_true'] at h
  exact h.1.1.1.1.1.1.1

/-- Whether a chat confirms, after a step whose chats are the old ones updated keeping each one's peer and kind. -/
theorem reconciles_of_map {w w' : HistoryWorld} {g : HChat → HChat} (hc : w'.chats = w.chats.map g)
    (hg : ∀ d, (g d).peer = d.peer) (hr : ∀ d, (g d).reconciles = d.reconciles) (q : Nat) :
    w'.reconciles q = w.reconciles q :=
  (reconciles_congr (w := { w with chats := w.chats.map g }) hc q).trans (reconciles_map hg hr q)

theorem nodup_map {l : List HChat} {g : HChat → HChat} (hg : ∀ d, (g d).peer = d.peer) (h : (l.map (·.peer)).Nodup) :
    ((l.map g).map (·.peer)).Nodup := by
  rw [List.map_map]
  have : ((·.peer) ∘ g) = (·.peer : HChat → Nat) := by funext d; simp [hg]
  rw [this]; exact h

/-! ### The steps that change the records or the stores -/

/-- A record's facts read only the chats, the stores, the deletions and the next id. -/
theorem RecOk.transfer {w w' : HistoryWorld} {r : PageRec} (h : RecOk w r) (hc : w'.chats = w.chats)
    (hn : w'.nextId = w.nextId) (hs : w'.stores = w.stores) (hd : w'.deleted = w.deleted)
    (hsp : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : RecOk w' r := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  exact { ids := fun i hi' => by rw [hsv, hd]; exact h.ids i hi'
          window := fun h1 h2 i hi' hsp' hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hin
          cands := fun cs hcs i hi' hsp' hns hu hin => by
            rw [hst] at hi' hu; rw [hsv] at hns; exact h.cands cs hcs i hi' (spacesOf_congr hsp i ▸ hsp') hns hu hin
          gone := fun g hg' i hi' => by rw [hsv, hn]; exact h.gone g hg' i hi'
          batch := fun g hg' i hi' hns hsi hu => by
            rw [hsv] at hns; rw [hst] at hsi hu; exact h.batch g hg' i hi' hns hsi hu
          found := fun f hf i hi' => by rw [hsv, hd]; exact h.found f hf i hi' }

theorem StaleOk.transfer {w w' : HistoryWorld} {r : PageRec} (h : StaleOk w r) (hc : w'.chats = w.chats)
    (hn : w'.nextId = w.nextId) (hs : w'.stores = w.stores) (hsp : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : StaleOk w' r := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  exact { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next
          window := fun h1 h2 i hi' hsp' hlt hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hlt hin }

set_option hygiene false in
/-- A record's chat known after a move that keeps the chats' peers was known before it. -/
macro "known" : tactic => `(tactic| first
  | exact hk
  | exact known_of_chats hchats hk | exact known_of_chats hc hk
  | exact known_of_chats (by assumption) hk
  | exact known_of_peers (by simp_all) hk
  | (simp_all [chat?_isSome]))

theorem serverIds_unknown {w : HistoryWorld} {p : Nat} (hk : w.chat? p = none) : w.serverIds p = [] := by
  simp [HistoryWorld.serverIds, hk]

theorem unknown_ne {w : HistoryWorld} {p q : Nat} (hk : w.chat? p = none) (hq : (w.chat? q).isSome = true) : q ≠ p := by
  rintro rfl; rw [hk] at hq; cases hq

/-- A step that writes only the store of a chat the world does not know (C4f: a left channel's), storing only ids below
the next id that are not deleted and owing nothing new, keeps the invariant: every clause that reads a chat's store reads
a chat the world knows, or that chat's server ids, which it has none of. -/
theorem HInv.unknownStore {w w' : HistoryWorld} (hi : HInv w) {p : Nat} (hk : w.chat? p = none)
    (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId) (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps)
    (ha : ∀ r ∈ w'.answered, r ∈ w.answered) (hother : ∀ q, q ≠ p → w'.store q = w.store q)
    (hstp : ∀ i ∈ (w'.store p).stored, i ∈ (w.store p).stored ∨ (i < w.nextId ∧ (p, i) ∉ w.deleted))
    (hbp : ∀ b ∈ (w'.store p).behind, b ∈ (w.store p).behind)
    (hsp : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    HInv w' := by
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  have hcq : ∀ q, w'.chat? q = w.chat? q := fun q => by simp [HistoryWorld.chat?, hc]
  have hsp0 := serverIds_unknown hk
  have hcne : ∀ c ∈ w.chats, c.peer ≠ p := fun c hcm => unknown_ne hk (by rw [chat?_of_mem hi.nodup hcm]; rfl)
  refine { nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos,
           fresh := by rw [hc, hn]; exact hi.fresh, storedFresh := ?_, deletedOff := ?_, agrees := ?_, ghosts := ?_,
           records := ?_, stale := ?_,
           clearedOff := hi.clearedOff_same hclw hc hn fun q b h => by
             by_cases hq : q = p
             · subst hq; exact hbp b h
             · rwa [hother q hq] at h }
  · intro q i h; rw [hn]
    by_cases hq : q = p
    · subst hq; rcases hstp i h with h | h
      · exact hi.storedFresh q i h
      · exact h.1
    · rw [hother q hq] at h; exact hi.storedFresh q i h
  · intro q i h
    rw [hd] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hn]; exact h3⟩
    by_cases hq : q = p
    · subst hq; rcases hstp i hm with hm | hm
      · exact h2 hm
      · exact hm.2 h
    · rw [hother q hq] at hm; exact h2 hm
  · intro c hcm i h1 h2 h3 hclr
    rw [hc] at hcm
    rw [hother _ (hcne c hcm)] at h1 h2 h3 ⊢
    exact hi.agrees c hcm i h1 h2 h3 (by clr)
  · intro c hcm hr i h1 h2
    rw [hc] at hcm
    rw [hother _ (hcne c hcm)] at h1 ⊢
    exact hi.ghosts c hcm hr i h1 h2
  · intro r hr hgr hkr
    rw [hcq] at hkr
    have hne := unknown_ne hk hkr
    have ok := hi.records r (ha r hr) (hg ▸ hgr) hkr
    have hst := hother _ hne
    exact { ids := fun i h => by rw [hsv, hd]; exact ok.ids i h
            window := fun h1 h2 i h hs' hin => by
              rw [hsv] at h; rw [hst]; exact ok.window h1 h2 i h (spacesOf_congr hsp i ▸ hs') hin
            cands := fun cs hcs i h hs' hns hu hin => by
              rw [hst] at h hu; rw [hsv] at hns; exact ok.cands cs hcs i h (spacesOf_congr hsp i ▸ hs') hns hu hin
            gone := fun g hg' i h => by rw [hsv, hn]; exact ok.gone g hg' i h
            batch := fun g hg' i hb hns hs hu => by
              rw [hsv] at hns; rw [hst] at hs hu; exact ok.batch g hg' i hb hns hs hu
            found := fun f hf i h => by rw [hsv, hd]; exact ok.found f hf i h }
  · intro r hr
    have h := hi.stale r (ha r hr)
    refine { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next, window := ?_ }
    intro h1 h2 i hi' hs' hlt hin
    rw [hsv] at hi'
    by_cases hq : r.entry.key.peer = p
    · rw [hq, hsp0] at hi'; cases hi'
    · rw [hother _ hq]; exact h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hs') hlt hin

theorem pageOf_sub {S : List Nat} {d : Direction} {b : Bounds} {i : Nat} (h : i ∈ pageOf S d b) : i ∈ S := by
  unfold pageOf at h
  split at h
  · split at h
    · exact (List.mem_filter.mp (List.mem_of_mem_take h)).1
    · exact (List.mem_filter.mp (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_reverse.mp h)))).1
  · rcases List.mem_append.mp h with h | h
    · exact (List.mem_filter.mp (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_reverse.mp h)))).1
    · exact (List.mem_filter.mp (List.mem_of_mem_take h)).1

theorem HistoryWorld.nextFor_le (w : HistoryWorld) (p f : Nat) : w.nextFor p f ≤ w.nextId := Nat.min_le_right _ _

theorem le_foldr_max {l : List Nat} {i : Nat} (h : i ∈ l) : i ≤ l.foldr max 0 := by
  induction l with
  | nil => cases h
  | cons x l ih =>
    simp only [List.foldr_cons]
    rcases List.mem_cons.mp h with rfl | h
    · exact Nat.le_max_left _ _
    · exact Nat.le_trans (ih h) (Nat.le_max_right _ _)

theorem HistoryWorld.nextFor_gt (w : HistoryWorld) (p f : Nat) {i : Nat} (hi : i < w.nextId)
    (h : i ∈ w.serverIds p ∨ i < f) : i < w.nextFor p f := by
  unfold HistoryWorld.nextFor
  refine Nat.lt_min.mpr ⟨?_, hi⟩
  rcases h with h | h
  · exact Nat.lt_of_lt_of_le (Nat.lt_succ_of_le (le_foldr_max h))
      (Nat.le_trans (Nat.le_max_right _ _) (Nat.le_max_left _ _))
  · exact Nat.lt_of_lt_of_le h (Nat.le_max_right _ _)

theorem HistoryWorld.nextFor_none (w : HistoryWorld) (p f : Nat) (h : ((w.chat? p).bind (·.next)) = none) :
    w.nextFor p f = w.nextId := by
  unfold HistoryWorld.nextFor; rw [h]; simp only [Option.getD_none]; omega

theorem HInv.serverIds {w : HistoryWorld} (hi : HInv w) (p : Nat) :
    (w.serverIds p).Pairwise (· < ·) ∧ ∀ i ∈ w.serverIds p, 0 < i ∧ i < w.nextId := by
  unfold HistoryWorld.serverIds
  cases hc : w.chat? p with
  | none => simp
  | some c =>
    have hm := (chat?_mem hc).1
    exact ⟨hi.sorted c hm, fun i h => ⟨hi.pos c hm i h, hi.fresh c hm i h⟩⟩

/-- A page of a shape the host can justify lies in the range it justifies: a downward page below its start, an upward
one at or above it, an around one inside its span (or the larger range it infers). -/
theorem pageOf_inJust {S : List Nat} (hpos : ∀ i ∈ S, 0 < i ∧ i ≤ topId) (e : Entry) (hs : safeShape e = true)
    (total offset : Option Nat) :
    ∀ i ∈ pageOf S e.direction (bounds e.direction e.count),
      inRange (closedBy e (bounds e.direction e.count) (pageOf S e.direction (bounds e.direction e.count))
        total offset false) i = true := by
  intro i hi
  have hiS : i ∈ S := pageOf_sub hi
  obtain ⟨hi0, hitop⟩ := hpos i hiS
  simp only [safeShape, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hs
  obtain ⟨⟨himp, _⟩, hdir⟩ := hs
  generalize hP : pageOf S e.direction (bounds e.direction e.count) = P at hi ⊢
  cases hmn : listMin P with
  | none => rw [listMin_none hmn] at hi; cases hi
  | some mn =>
    obtain ⟨mx, hmx⟩ := listMax_some_of_min hmn
    have h1 := listMin_le hmn i hi
    have h2 := listMax_ge hmx i hi
    unfold closedBy
    rw [hmn, hmx]
    simp only [himp, Bool.false_eq_true, ↓reduceIte]
    simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]
    generalize hd : e.direction = d at hdir hP ⊢
    cases d with
    | around a =>
      simp only
      split
      · simp only [bounds]; omega
      · split
        · unfold aroundRange
          rw [hmn, hmx]
          simp only [Bool.false_eq_true, ↓reduceIte]
          split
          · simp only [Option.getD_some]; omega
          · split
            · split
              · simp only [Option.getD_some]; omega
              · simp only [Option.getD_some]; omega
            · simp only [Option.getD_some]; omega
        · simp only [Option.getD_none]; omega
    | range start finish =>
      simp only at hdir ⊢
      split
      · rename_i hsf
        rw [← hP] at hi
        simp only [pageOf, hsf, ↓reduceIte, bounds] at hi
        have := (List.mem_filter.mp (List.mem_of_mem_take hi)).2
        simp only [Bool.and_eq_true, Nat.blt_eq] at this
        omega
      · rename_i hsf
        rw [← hP] at hi
        simp only [pageOf, hsf, ↓reduceIte, bounds] at hi
        have hm := List.mem_reverse.mp hi
        have := (List.mem_filter.mp (List.mem_reverse.mp (List.mem_of_mem_take hm))).2
        simp only [Bool.and_eq_true, Nat.blt_eq] at this
        simp only [hsf, ↓reduceIte, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hdir
        have htl := topId_lt
        have hne : start ≠ int32Max := by omega
        simp only [hne, ↓reduceIte] at this
        omega

/-- A fresh page holds every server id of what it justifies. -/
theorem HInv.freshWindow {w : HistoryWorld} (hi : HInv w) (r : PageRec)
    (hids : r.ids = pageOf (w.serverIn r.entry.key.peer r.entry.sp) r.entry.direction r.b)
    (htot : r.total = serverTotal (w.serverIn r.entry.key.peer r.entry.sp))
    (hoff : r.offset = serverOffset (w.serverIn r.entry.key.peer r.entry.sp) r.entry.direction) :
    safeShape r.entry = true → r.b = bounds r.entry.direction r.entry.count →
      ∀ i ∈ w.serverIds r.entry.key.peer, r.entry.sp ∈ w.spacesOf i → inRange r.justified i = true → i ∈ r.ids := by
    intro hs hb i hiS' hsp hin
    have hiS : i ∈ w.serverIn r.entry.key.peer r.entry.sp := List.mem_filter.mpr ⟨hiS', by simpa using hsp⟩
    obtain ⟨hsort0, hpos0⟩ := hi.serverIds r.entry.key.peer
    have hsort : (w.serverIn r.entry.key.peer r.entry.sp).Pairwise (· < ·) := hsort0.filter _
    have hpos : ∀ j ∈ w.serverIn r.entry.key.peer r.entry.sp, 0 < j ∧ j < w.nextId :=
      fun j hj => hpos0 j (List.mem_filter.mp hj).1
    simp only [safeShape, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hs
    obtain ⟨⟨himp, hcount⟩, hdir⟩ := hs
    unfold PageRec.justified at hin
    rw [hids, hb] at hin ⊢
    generalize hd : r.entry.direction = d at hdir hin hoff ⊢
    cases d with
    | around a =>
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hdir
      rw [htot, hoff] at hin
      simp only [serverTotal, serverOffset] at hin
      simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
      exact window_around hsort r.entry hd himp hdir.1 hdir.2 i hiS hin.1 hin.2
    | range start finish =>
      rw [closedBy_range_counts r.entry _ _ r.total r.offset none none hd] at hin
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hdir
      obtain ⟨h1, hdir⟩ := hdir
      simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
      split at hdir
      · rename_i hle
        exact window_up hsort h1 hle (by simpa using hdir) hcount r.entry hd himp i hiS hin.1 hin.2
      · rename_i hgt
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hdir
        obtain ⟨rfl, htop⟩ := hdir
        exact window_down hsort (fun j hj => (hpos j hj).1) (by omega) htop hcount r.entry hd himp i hiS hin.1 hin.2

/-- A fresh page: what it holds is the server's, and it holds every server id of what it justifies. -/
theorem HInv.freshRecord {w : HistoryWorld} (hi : HInv w) (r : PageRec)
    (hids : r.ids = pageOf (w.serverIn r.entry.key.peer r.entry.sp) r.entry.direction r.b)
    (htot : r.total = serverTotal (w.serverIn r.entry.key.peer r.entry.sp))
    (hoff : r.offset = serverOffset (w.serverIn r.entry.key.peer r.entry.sp) r.entry.direction)
    (hc : r.cands = none) (hg : r.gone = none) (hf : r.found = none) : RecOk w r where
  ids := fun i h => Or.inl (serverIn_sub (pageOf_sub (hids ▸ h)))
  window := fun hs hb i hiS hsp hin => Or.inl (hi.freshWindow r hids htot hoff hs hb i hiS hsp hin)
  cands := by intro cs h; rw [hc] at h; cases h
  gone := by intro g h; rw [hg] at h; cases h
  batch := by intro g h; rw [hg] at h; cases h
  found := by intro f h; rw [hf] at h; cases h

theorem record?_mem {w : HistoryWorld} {t : Token} {r : PageRec} (h : w.record? t = some r) :
    r ∈ w.answered ∧ r.token = t := by
  simp only [HistoryWorld.record?] at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem setRecord_mem {w : HistoryWorld} {r' q : PageRec} (h : q ∈ (w.setRecord r').answered) :
    q = r' ∨ q ∈ w.answered := by
  simp only [HistoryWorld.setRecord, List.mem_map] at h
  obtain ⟨q0, hq0, rfl⟩ := h
  split
  · exact Or.inl rfl
  · exact Or.inr hq0

/-- A record's `StaleOk` reads only its ids, its `next`, its entry, its bounds and what it justifies. -/
theorem StaleOk.same {w : HistoryWorld} {r r' : PageRec} (h : StaleOk w r) (hids : r'.ids = r.ids)
    (hn : r'.next = r.next) (he : r'.entry = r.entry) (hb : r'.b = r.b) (hj : r'.justified = r.justified) :
    StaleOk w r' where
  ids := by rw [hids, hn]; exact h.ids
  real := by rw [hids]; exact h.real
  inJust := by rw [hids, he, hb, hj]; exact h.inJust
  next := by rw [hn]; exact h.next
  window := by rw [hids, hn, he, hb, hj]; exact h.window

/-- Replacing a record keeps the invariant when the new one holds. -/
theorem HInv.setRecord {w : HistoryWorld} (hi : HInv w) (r' : PageRec) (hstale : StaleOk w r')
    (hok : r'.gaps = w.gaps → (w.chat? r'.entry.key.peer).isSome → RecOk w r') : HInv (w.setRecord r') := by
  have base : HInv { w with answered := w.answered } := hi.congr rfl rfl rfl rfl rfl rfl
  refine { base with records := fun q hq hg hk => ?_, stale := fun q hq => ?_ }
  · rcases setRecord_mem hq with rfl | hq
    · exact (hok hg hk).transfer rfl rfl rfl rfl
    · exact (hi.records q hq hg hk).transfer rfl rfl rfl rfl
  · rcases setRecord_mem hq with rfl | hq
    · exact hstale.transfer rfl rfl rfl
    · exact (hi.stale q hq).transfer rfl rfl rfl

/-- Dropping records keeps the invariant. -/
theorem HInv.dropRecords {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hs : w'.stores = w.stores) (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps)
    (ha : ∀ r ∈ w'.answered, r ∈ w.answered) (hsp : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  have base : HInv { w' with answered := w.answered } := hi.congr hc hn hs hd hg rfl hsp
  refine { base with records := fun r hr hgr hk => ?_, stale := fun r hr => ?_ }
  · exact (hi.records r (ha r hr) (hg ▸ hgr) (known_of_chats hc hk)).transfer hc hn hs hd hsp
  · exact (hi.stale r (ha r hr)).transfer hc hn hs hsp

/-- The commit of a page sent under the current gaps. -/
theorem HInv.commitNow {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered) (hgap : r.gaps = w.gaps)
    (closed : Nat × Nat) (cl : Bool) (hcl : cl = true → w.closeOk r closed = true ∧ r.entry.sp = Space.main)
    {w' : HistoryWorld}
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : ∀ q ∈ w'.answered, q ∈ w.answered ∧ q.token ≠ r.token)
    (hstores : w'.stores = (w.setStore r.entry.key.peer
      (closedStore (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.gone.getD []) cl closed)).stores) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    HInv w' := by
  generalize hp : r.entry.key.peer = p at hstores
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hst : ∀ q, w'.store q = if q = p then closedStore (w.store p)
      (r.ids.filter fun i => !w.deleted.contains (p, i)) (r.gone.getD []) cl closed
      else w.store q := by
    intro q
    have : w'.store q = (w.setStore p (closedStore (w.store p) (r.ids.filter fun i => !w.deleted.contains (p, i))
        (r.gone.getD []) cl closed)).store q := by simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w p q _
  have hother : ∀ q, q ≠ p → w'.store q = w.store q := fun q h => by rw [hst]; simp [h]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = p <;> simp [h, closedStore]
  have hstm : ∀ i, i ∈ (w'.store p).stored ↔
      (i ∈ (w.store p).stored ∧ i ∉ r.gone.getD []) ∨ (i ∈ r.ids ∧ i ∉ (w.store p).stored ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [closedStore, List.mem_filter]
  cases hkn : w.chat? p with
  | none =>
    refine HInv.unknownStore hi hkn hchats hnext hdel hgaps (fun q hq => (hans q hq).1) hother (fun i h => ?_)
      (fun b h => by rw [hbP] at h; exact h) hspW hclw
    rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
    · exact Or.inl h.1
    · have st := hi.stale r hrm
      exact Or.inr ⟨Nat.lt_of_lt_of_le (st.ids i h1) st.next, h2⟩
  | some _ =>
  have ok := hi.records r hrm hgap (by rw [hp, hkn]; rfl)
  have hgone : ∀ i ∈ r.gone.getD [], i ∉ w.serverIds p ∧ i < w.nextId := by
    intro i hi'
    cases hg : r.gone with
    | none => rw [hg] at hi'; simp at hi'
    | some g => rw [hg] at hi'; simp at hi'; rw [← hp]; exact ok.gone g hg i hi'
  have hpage : ∀ i ∈ r.ids, (p, i) ∉ w.deleted → i ∈ w.serverIds p := by
    intro i h hd; rcases ok.ids i h with h | h
    · rw [← hp]; exact h
    · rw [hp] at h; exact absurd h hd
  have hst_in : ∀ i, i ∈ (w.store p).stored → i ∉ r.gone.getD [] → i ∈ (w'.store p).stored :=
    fun i h1 h2 => (hstm i).mpr (Or.inl ⟨h1, h2⟩)
  have hst_page : ∀ i, i ∈ r.ids → (p, i) ∉ w.deleted → i ∉ r.gone.getD [] → i ∈ (w'.store p).stored := by
    intro i h1 h2 h3
    by_cases h : i ∈ (w.store p).stored
    · exact hst_in i h h3
    · exact (hstm i).mpr (Or.inr ⟨h1, h, h2⟩)
  have hst_out : ∀ i, i ∈ (w'.store p).stored → (i ∈ (w.store p).stored ∧ i ∉ r.gone.getD []) ∨ i ∈ w.serverIds p := by
    intro i h
    rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
    · exact Or.inl h
    · exact Or.inr (hpage i h1 h2)
  have hunvP : ∀ q i, i ∈ (w'.store q).unverified ↔ i ∈ (w.store q).unverified ∧ (q = p → i ∉ r.gone.getD []) := by
    intro q i; rw [hst]; by_cases hq : q = p
    · subst hq; simp [closedStore, List.mem_filter]
    · simp [hq]
  have hholeP : ∀ i, (w'.store p).hole i ↔ (w.store p).hole i ∧
      ¬ (cl = true ∧ closed.1 ≤ i ∧ i ≤ closed.2) := by
    intro i; rw [hst]; simp only [ite_true, closedStore, HStore.hole]
    split
    · rename_i hok; rw [inHole_subtract]; simp [hok]
    · rename_i hok; simp [hok]
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → (i ∈ (w.store q).stored ∧ (q = p → i ∉ r.gone.getD [])) ∨
      (q = p ∧ i ∈ w.serverIds p) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; rcases hst_out i h with h | h
      · exact Or.inl ⟨h.1, fun _ => h.2⟩
      · exact Or.inr ⟨rfl, h⟩
    · rw [hother q hq] at h; exact Or.inl ⟨h, fun h' => absurd h' hq⟩
  refine { clearedOff := hi.clearedOff_same hclw hchats hnext (fun p b h => by rwa [hbP] at h), nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with ⟨h, _⟩ | ⟨rfl, h⟩
    · exact hi.storedFresh q i h
    · exact ((hi.serverIds _).2 i h).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with ⟨hm, _⟩ | ⟨rfl, hm⟩
    · exact h2 hm
    · exact h1 hm
  · intro c hc i hh hu hbh hclr
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hbP] at hbh
    by_cases hgi : c.peer = p ∧ i ∈ r.gone.getD []
    · -- what its confirmation found gone: off the server, and no longer stored
      obtain ⟨hq, hg⟩ := hgi
      rw [← hcs, hq]
      have hns := (hgone i hg).1
      refine ⟨fun h => absurd h hns, fun hs => ?_⟩
      rcases hst_out i hs with h | h
      · exact absurd hg h.2
      · exact absurd h hns
    have hu : i ∉ (w.store c.peer).unverified := fun h => hu ((hunvP _ i).mpr ⟨h, fun hq hg => hgi ⟨hq, hg⟩⟩)
    by_cases hq : c.peer = p
    · rw [hq] at hh hu hbh ⊢
      rw [hholeP] at hh
      rw [← hcs, hq]
      have hagree : ¬ (w.store p).hole i → (i ∈ w.serverIds p ↔ i ∈ (w.store p).stored) := fun h0 => by
        have := hi.agrees c hc i (by rw [hq]; exact h0) (by rw [hq]; exact hu) (by rw [hq]; exact hbh) (by clr)
        rw [← hcs, hq] at this; exact this
      constructor
      · intro hs
        by_cases h0 : (w.store p).hole i
        · -- inside a hole the guarded close opened: the page justifies the range, so the page or the store has it
          have hok : cl = true ∧ closed.1 ≤ i ∧ i ≤ closed.2 := Classical.byContradiction fun hn =>
            hh ⟨h0, hn⟩
          obtain ⟨hk0, hc1, hc2⟩ := hok
          obtain ⟨hk, hsp0⟩ := hcl hk0
          simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hk
          obtain ⟨⟨⟨⟨⟨⟨⟨hsafe, hb⟩, hj1⟩, hj2⟩, _⟩, _⟩, _⟩, _⟩ := hk
          have hin : inRange r.justified i = true := by simp [inRange]; omega
          have hgo := fun h' => (hgone i h').1 hs
          rcases ok.window hsafe hb i (by rw [hp]; exact hs) (by rw [hsp0]; exact spacesOf_main w i) hin with h' | h' | h'
          · exact hst_page i h' (fun hd => (hi.deletedOff p i hd).1 hs) hgo
          · rw [hp] at h'; exact hst_in i h' hgo
          · rw [hp] at h'; exact absurd h' hbh
        · exact hst_in i ((hagree h0).mp hs) (fun h' => (hgone i h').1 hs)
      · intro hs
        rcases hst_out i hs with ⟨hs, hng⟩ | hs
        · by_cases h0 : (w.store p).hole i
          · have hok : cl = true ∧ closed.1 ≤ i ∧ i ≤ closed.2 := Classical.byContradiction fun hn =>
              hh ⟨h0, hn⟩
            obtain ⟨hk0, hc1, hc2⟩ := hok
            obtain ⟨hk, hsp0⟩ := hcl hk0
            refine Classical.byContradiction fun hns => ?_
            simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hk
            obtain ⟨⟨⟨⟨⟨⟨⟨hsafe, hb⟩, hj1⟩, hj2⟩, hrec⟩, _⟩, _⟩, _⟩ := hk
            have hin : inRange r.justified i = true := by simp [inRange]; omega
            have hcr : w.reconciles p = c.reconciles := by
              simp [HistoryWorld.reconciles, ← hq, chat?_of_mem hi.nodup hc]
            cases hrc : c.reconciles with
            | false =>
              exact hu (by have := hi.ghosts c hc hrc i (by rw [hq]; exact hs) (by rw [← hcs, hq]; exact hns)
                           rw [hq] at this; exact this)
            | true =>
              rw [hp, hcr, hrc] at hrec
              simp only [Bool.not_true, Bool.false_or] at hrec
              cases hcs' : r.cands with
              | none => rw [hcs'] at hrec; simp at hrec
              | some cs =>
                rw [hcs'] at hrec
                simp only [List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true', Bool.and_eq_true,
                  Option.isSome_iff_exists] at hrec
                have hic := ok.cands cs hcs' i (by rw [hp]; exact hs) (by rw [hsp0]; exact spacesOf_main w i)
                  (by rw [hp]; exact hns) (by rw [hp]; exact hu) hin
                rcases hrec i hic with h' | ⟨hb', g, hg⟩
                · simp [inRange] at h'; omega
                · have := ok.batch g hg i (by simpa using hb') (by rw [hp]; exact hns) (by rw [hp]; exact hs)
                    (by rw [hp]; exact hu)
                  rw [hg] at hng; exact hng this
          · exact (hagree h0).mpr hs
        · exact hs
    · rw [hother c.peer hq] at hh ⊢
      rw [← hcs]
      have := hi.agrees c hc i hh hu hbh (by clr)
      rw [← hcs] at this; exact this
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rcases hstoredQ c.peer i hs with ⟨hs, hng⟩ | ⟨hq, hs⟩
    · exact (hunvP _ i).mpr ⟨hi.ghosts c hc hr i hs hns, hng⟩
    · rw [← hq, hcs] at hs; exact absurd hs hns
  · intro q hq hgq hk
    obtain ⟨hqm, hqt⟩ := hans q hq
    rw [hgaps] at hgq
    have okq := hi.records q hqm hgq (by known)
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact okq.ids i h
    · intro h1 h2 i h hsp' hin
      rw [hsv] at h
      rcases okq.window h1 h2 i h (spacesOf_congr hspW i ▸ hsp') hin with h' | h' | h'
      · exact Or.inl h'
      · right; left
        by_cases hpq : q.entry.key.peer = p
        · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
        · rw [hother _ hpq]; exact h'
      · right; right; rw [hbP]; exact h'
    · intro cs hcs i h hsp' hns hu hin
      rw [hsv] at hns
      rcases hstoredQ _ i h with ⟨h, hng⟩ | ⟨hpq, h⟩
      · exact okq.cands cs hcs i h (spacesOf_congr hspW i ▸ hsp') hns (fun h' => hu ((hunvP _ i).mpr ⟨h', hng⟩)) hin
      · rw [← hpq] at h; exact absurd h hns
    · intro g hg i h; rw [hsv, hnext]; exact okq.gone g hg i h
    · intro g hg i hb hns hs hu
      rw [hsv] at hns
      rcases hstoredQ _ i hs with ⟨h, hng⟩ | ⟨hpq, h⟩
      · exact okq.batch g hg i hb hns h (fun h' => hu ((hunvP _ i).mpr ⟨h', hng⟩))
      · rw [← hpq] at h; exact absurd h hns
    · intro f hf i h; rw [hsv, hdel]; exact okq.found f hf i h
  · intro q hq
    obtain ⟨hqm, _⟩ := hans q hq
    refine (hi.stale q hqm).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h) ?_ hspW
    intro i h h'
    rw [hsv] at h
    by_cases hpq : q.entry.key.peer = p
    · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
    · rw [hother _ hpq]; exact h'

/-- The commit of a page sent before a gap, on a chat that does not confirm (`staleCloseOk`): its ids not deleted since
are stored and every id it holds is unverified, so a gap's ghost it carries is excused (the channel's `invalidatedPts`);
its range closes, which its `StaleOk` justifies for every server id below its `next`, and the range ends below that. -/
theorem HInv.commitStale {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered)
    (closed : Nat × Nat) (hok : w.staleCloseOk r closed = true) (cl : Bool) (hcl : cl = true → r.entry.sp = Space.main)
    {w' : HistoryWorld}
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : ∀ q ∈ w'.answered, q ∈ w.answered)
    (hstores : w'.stores = (w.setStore r.entry.key.peer
      (staleClosed (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) cl closed)).stores)
    (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  have ok := hi.stale r hrm
  simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq, beq_iff_eq] at hok
  obtain ⟨⟨⟨⟨⟨⟨⟨hrc, hsafe⟩, hb⟩, hj1⟩, hj2⟩, hc12⟩, hnx⟩, _⟩ := hok
  generalize hp : r.entry.key.peer = p at hstores hrc
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hst : ∀ q, w'.store q = if q = p then staleClosed (w.store p)
      (r.ids.filter fun i => !w.deleted.contains (p, i)) (r.ids.filter fun i => !w.deleted.contains (p, i)) cl closed
      else w.store q := by
    intro q
    have : w'.store q = (w.setStore p (staleClosed (w.store p) (r.ids.filter fun i => !w.deleted.contains (p, i))
        (r.ids.filter fun i => !w.deleted.contains (p, i)) cl closed)).store q := by simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w p q _
  have hother : ∀ q, q ≠ p → w'.store q = w.store q := fun q h => by rw [hst]; simp [h]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = p <;> simp [h, staleClosed]
  have hstm : ∀ i, i ∈ (w'.store p).stored ↔ i ∈ (w.store p).stored ∨
      (i ∈ r.ids ∧ i ∉ (w.store p).stored ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [staleClosed, List.mem_filter]
  have hunvP : ∀ i, i ∈ (w'.store p).unverified ↔ i ∈ (w.store p).unverified ∨ (i ∈ r.ids ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [staleClosed, List.mem_filter]
  have hholeP : ∀ i, (w'.store p).hole i ↔ (w.store p).hole i ∧ ¬ (cl = true ∧ closed.1 ≤ i ∧ i ≤ closed.2) := by
    intro i; rw [hst]; simp only [ite_true, staleClosed, HStore.hole]
    split
    · rename_i hk; rw [inHole_subtract]; simp [hk]
    · rename_i hk; simp [hk]
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → i ∈ (w.store q).stored ∨ (q = p ∧ i ∈ r.ids ∧ (p, i) ∉ w.deleted) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
      · exact Or.inl h
      · exact Or.inr ⟨rfl, h1, h2⟩
    · rw [hother q hq] at h; exact Or.inl h
  have hgrow : ∀ q i, i ∈ (w.store q).stored → i ∈ (w'.store q).stored := by
    intro q i h
    by_cases hq : q = p
    · subst hq; exact (hstm i).mpr (Or.inl h)
    · rw [hother q hq]; exact h
  have hunvQ : ∀ q i, i ∉ (w'.store q).unverified → i ∉ (w.store q).unverified ∧
      (q = p → ¬ (i ∈ r.ids ∧ (p, i) ∉ w.deleted)) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; exact ⟨fun h' => h ((hunvP i).mpr (Or.inl h')), fun _ h' => h ((hunvP i).mpr (Or.inr h'))⟩
    · rw [hother q hq] at h; exact ⟨h, fun h' => absurd h' hq⟩
  refine { clearedOff := hi.clearedOff_same hclw hchats hnext (fun p b h => by rwa [hbP] at h), nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with h | ⟨_, h, _⟩
    · exact hi.storedFresh q i h
    · exact Nat.lt_of_lt_of_le (ok.ids i h) ok.next
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with hm | ⟨rfl, _, hd⟩
    · exact h2 hm
    · exact hd h
  · intro c hc i hh hu hbh hclr
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hbP] at hbh
    by_cases hq : c.peer = p
    · rw [hq] at hh hu hbh ⊢
      rw [hholeP] at hh
      obtain ⟨hu0, hui⟩ := hunvQ p i hu
      have hui := hui rfl
      have hcr : c.reconciles = false := by
        have : w.reconciles p = c.reconciles := by simp [HistoryWorld.reconciles, ← hq, chat?_of_mem hi.nodup hc]
        rw [← this]; exact hrc
      rw [← hcs, hq]
      constructor
      · intro hs
        by_cases h0 : (w.store p).hole i
        · have hcl' : cl = true ∧ closed.1 ≤ i ∧ i ≤ closed.2 := Classical.byContradiction fun hn => hh ⟨h0, hn⟩
          obtain ⟨hk0, hcr⟩ := hcl'
          have hin : inRange r.justified i = true := by simp [inRange]; omega
          rcases ok.window hsafe hb i (by rw [hp]; exact hs) (by rw [hcl hk0]; exact spacesOf_main w i) (by omega) hin
            with h' | h'
          · exact absurd ⟨h', fun hd => (hi.deletedOff p i hd).1 hs⟩ hui
          · rw [hp] at h'; exact hgrow p i h'
        · have := hi.agrees c hc i (by rw [hq]; exact h0) (by rw [hq]; exact hu0) (by rw [hq]; exact hbh) (by clr)
          rw [← hcs, hq] at this
          exact hgrow p i (this.mp hs)
      · intro hs
        rcases (hstm i).mp hs with hs | ⟨h1, _, h3⟩
        · refine Classical.byContradiction fun hns => ?_
          have := hi.ghosts c hc hcr i (by rw [hq]; exact hs) (by rw [← hcs, hq]; exact hns)
          rw [hq] at this; exact hu0 this
        · exact absurd ⟨h1, h3⟩ hui
    · rw [hother c.peer hq] at hh hu ⊢
      rw [← hcs]
      have := hi.agrees c hc i hh hu hbh (by clr)
      rw [← hcs] at this; exact this
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    by_cases hq : c.peer = p
    · rw [hq] at hs ⊢
      rw [hunvP]
      rcases (hstm i).mp hs with hs | ⟨h1, _, h3⟩
      · left; have := hi.ghosts c hc hr i (by rw [hq]; exact hs) hns; rw [hq] at this; exact this
      · exact Or.inr ⟨h1, h3⟩
    · rw [hother c.peer hq] at hs ⊢; exact hi.ghosts c hc hr i hs hns
  · intro q hq hgq hk
    have hqm := hans q hq
    rw [hgaps] at hgq
    have okq := hi.records q hqm hgq (by known)
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact okq.ids i h
    · intro h1 h2 i h hsp' hin
      rw [hsv] at h
      exact (okq.window h1 h2 i h (spacesOf_congr hspW i ▸ hsp') hin).imp id
        (Or.imp (hgrow _ i) (fun h' => by rw [hbP]; exact h'))
    · intro cs hcs i h hsp' hns hu hin
      rw [hsv] at hns
      obtain ⟨hu0, hui⟩ := hunvQ _ i hu
      rcases hstoredQ _ i h with h | ⟨hpq, h, h3⟩
      · exact okq.cands cs hcs i h (spacesOf_congr hspW i ▸ hsp') hns hu0 hin
      · exact absurd ⟨h, h3⟩ (hui hpq)
    · intro g hg i h; rw [hsv, hnext]; exact okq.gone g hg i h
    · intro g hg i hb' hns hs hu
      rw [hsv] at hns
      obtain ⟨hu0, hui⟩ := hunvQ _ i hu
      rcases hstoredQ _ i hs with h | ⟨hpq, h, h3⟩
      · exact okq.batch g hg i hb' hns h hu0
      · exact absurd ⟨h, h3⟩ (hui hpq)
    · intro f hf i h; rw [hsv, hdel]; exact okq.found f hf i h
  · intro q hq
    exact (hi.stale q (hans q hq)).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h)
      (fun i _ h' => hgrow _ i h') hspW

/-- A revalidation's commit (M5b), sent under the current gaps: its page's ids not deleted since are stored, what its
confirmation found gone is deleted, and the ids it vouches for leave the unverified: the page's, the gone, and the ones its
confirmation found the server still has (not deleted since, still stored). No hole changes. -/
theorem HInv.commitValidate {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered)
    (hgap : r.gaps = w.gaps) {w' : HistoryWorld}
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : ∀ q ∈ w'.answered, q ∈ w.answered)
    (hstores : w'.stores = (w.setStore r.entry.key.peer
      (validClosed (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.gone.getD []) ((r.found.getD []).filter fun i => !w.deleted.contains (r.entry.key.peer, i) &&
          (w.store r.entry.key.peer).stored.contains i && !(r.gone.getD []).contains i))).stores) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    HInv w' := by
  generalize hp : r.entry.key.peer = p at hstores
  generalize hG : r.gone.getD [] = G at hstores
  generalize hF : r.found.getD [] = F at hstores
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hst : ∀ q, w'.store q = if q = p then validClosed (w.store p)
      (r.ids.filter fun i => !w.deleted.contains (p, i)) G
      (F.filter fun i => !w.deleted.contains (p, i) && (w.store p).stored.contains i && !G.contains i)
      else w.store q := by
    intro q
    have : w'.store q = (w.setStore p (validClosed (w.store p) (r.ids.filter fun i => !w.deleted.contains (p, i)) G
        (F.filter fun i => !w.deleted.contains (p, i) && (w.store p).stored.contains i && !G.contains i))).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w p q _
  have hother : ∀ q, q ≠ p → w'.store q = w.store q := fun q h => by rw [hst]; simp [h]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = p <;> simp [h, validClosed]
  have hstm : ∀ i, i ∈ (w'.store p).stored ↔
      (i ∈ (w.store p).stored ∧ i ∉ G) ∨ (i ∈ r.ids ∧ i ∉ (w.store p).stored ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [validClosed, List.mem_filter]
  cases hkn : w.chat? p with
  | none =>
    refine HInv.unknownStore hi hkn hchats hnext hdel hgaps (fun q hq => hans q hq) hother (fun i h => ?_)
      (fun b h => by rw [hbP] at h; exact h) hspW hclw
    rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
    · exact Or.inl h.1
    · have st := hi.stale r hrm
      exact Or.inr ⟨Nat.lt_of_lt_of_le (st.ids i h1) st.next, h2⟩
  | some _ =>
  have ok := hi.records r hrm hgap (by rw [hp, hkn]; rfl)
  have hgone : ∀ i ∈ G, i ∉ w.serverIds p ∧ i < w.nextId := by
    intro i hi'
    rw [← hG] at hi'
    cases hg : r.gone with
    | none => rw [hg] at hi'; simp at hi'
    | some g => rw [hg] at hi'; simp at hi'; rw [← hp]; exact ok.gone g hg i hi'
  have hfound : ∀ i ∈ F, (p, i) ∉ w.deleted → i ∈ w.serverIds p := by
    intro i hi' hd
    rw [← hF] at hi'
    cases hf : r.found with
    | none => rw [hf] at hi'; simp at hi'
    | some f =>
      rw [hf] at hi'; simp at hi'
      rcases ok.found f hf i hi' with h | h
      · rw [← hp]; exact h
      · rw [hp] at h; exact absurd h hd
  have hpage : ∀ i ∈ r.ids, (p, i) ∉ w.deleted → i ∈ w.serverIds p := by
    intro i h hd; rcases ok.ids i h with h | h
    · rw [← hp]; exact h
    · rw [hp] at h; exact absurd h hd
  have hunvP : ∀ i, i ∈ (w'.store p).unverified ↔ i ∈ (w.store p).unverified ∧
      ¬ (i ∈ r.ids ∧ (p, i) ∉ w.deleted) ∧ ¬ (i ∈ F ∧ (p, i) ∉ w.deleted ∧ i ∈ (w.store p).stored ∧ i ∉ G) ∧
      i ∉ G := by
    intro i; rw [hst]
    by_cases a : i ∈ r.ids <;> by_cases d : (p, i) ∈ w.deleted <;> by_cases f : i ∈ F <;>
      by_cases st : i ∈ (w.store p).stored <;> by_cases g : i ∈ G <;> simp [validClosed, List.mem_filter, a, d, f, st, g]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by
    intro q i; simp only [HStore.hole, hholes]
  have hst_in : ∀ i, i ∈ (w.store p).stored → i ∉ G → i ∈ (w'.store p).stored :=
    fun i h1 h2 => (hstm i).mpr (Or.inl ⟨h1, h2⟩)
  have hst_page : ∀ i, i ∈ r.ids → (p, i) ∉ w.deleted → i ∉ G → i ∈ (w'.store p).stored := by
    intro i h1 h2 h3
    by_cases h : i ∈ (w.store p).stored
    · exact hst_in i h h3
    · exact (hstm i).mpr (Or.inr ⟨h1, h, h2⟩)
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → (i ∈ (w.store q).stored ∧ (q = p → i ∉ G)) ∨
      (q = p ∧ i ∈ w.serverIds p) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
      · exact Or.inl ⟨h.1, fun _ => h.2⟩
      · exact Or.inr ⟨rfl, hpage i h1 h2⟩
    · rw [hother q hq] at h; exact Or.inl ⟨h, fun h' => absurd h' hq⟩
  -- A stored id off the server that is now verified was verified before.
  have hunvQ : ∀ q i, i ∈ (w'.store q).stored → i ∉ w.serverIds q → i ∉ (w'.store q).unverified →
      i ∈ (w.store q).stored ∧ i ∉ (w.store q).unverified := by
    intro q i hs hns hu
    by_cases hq : q = p
    · subst hq
      rcases hstoredQ q i hs with ⟨hs, hng⟩ | ⟨_, h⟩
      · refine ⟨hs, fun hu0 => hu ((hunvP i).mpr ⟨hu0, fun h => hns (hpage i h.1 h.2), fun h => hns (hfound i h.1 h.2.1),
          hng rfl⟩)⟩
      · exact absurd h hns
    · rw [hother q hq] at hs hu; exact ⟨hs, hu⟩
  refine { clearedOff := hi.clearedOff_same hclw hchats hnext (fun p b h => by rwa [hbP] at h), nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with ⟨h, _⟩ | ⟨rfl, h⟩
    · exact hi.storedFresh q i h
    · exact ((hi.serverIds _).2 i h).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with ⟨hm, _⟩ | ⟨rfl, hm⟩
    · exact h2 hm
    · exact h1 hm
  · intro c hc i hh hu hbh hclr
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hhole] at hh
    rw [hbP] at hbh
    by_cases hq : c.peer = p
    · rw [hq] at hh hu hbh ⊢
      rw [← hcs, hq]
      by_cases hu0 : i ∈ (w.store p).unverified
      · have hout := fun h1 h2 h3 => hu ((hunvP i).mpr ⟨hu0, h1, h2, h3⟩)
        by_cases hgi : i ∈ G
        · have hns := (hgone i hgi).1
          refine ⟨fun h => absurd h hns, fun hs => ?_⟩
          rcases (hstm i).mp hs with h | ⟨h1, _, h2⟩
          · exact absurd hgi h.2
          · exact hpage i h1 h2
        · by_cases hpi : i ∈ r.ids ∧ (p, i) ∉ w.deleted
          · exact ⟨fun _ => hst_page i hpi.1 hpi.2 hgi, fun _ => hpage i hpi.1 hpi.2⟩
          · have hfi : i ∈ F ∧ (p, i) ∉ w.deleted ∧ i ∈ (w.store p).stored ∧ i ∉ G :=
              Classical.byContradiction fun hn => hout hpi hn hgi
            exact ⟨fun _ => hst_in i hfi.2.2.1 hgi, fun _ => hfound i hfi.1 hfi.2.1⟩
      · have hagree := hi.agrees c hc i (by rw [hq]; exact hh) (by rw [hq]; exact hu0) (by rw [hq]; exact hbh) (by clr)
        rw [← hcs, hq] at hagree
        constructor
        · intro hs; exact hst_in i (hagree.mp hs) (fun hg => (hgone i hg).1 hs)
        · intro hs
          rcases (hstm i).mp hs with h | ⟨h1, _, h2⟩
          · exact hagree.mpr h.1
          · exact hpage i h1 h2
    · rw [hother c.peer hq] at hu ⊢
      rw [← hcs]
      have := hi.agrees c hc i hh hu hbh (by clr)
      rw [← hcs] at this; exact this
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    refine Classical.byContradiction fun hu => ?_
    obtain ⟨h1, h2⟩ := hunvQ c.peer i hs (by rw [hcs]; exact hns) hu
    exact h2 (hi.ghosts c hc hr i h1 hns)
  · intro q hq hgq hk
    have hqm := hans q hq
    rw [hgaps] at hgq
    have okq := hi.records q hqm hgq (by known)
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact okq.ids i h
    · intro h1 h2 i h hsp' hin
      rw [hsv] at h
      rcases okq.window h1 h2 i h (spacesOf_congr hspW i ▸ hsp') hin with h' | h' | h'
      · exact Or.inl h'
      · right; left
        by_cases hpq : q.entry.key.peer = p
        · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
        · rw [hother _ hpq]; exact h'
      · right; right; rw [hbP]; exact h'
    · intro cs hcs i h hsp' hns hu hin
      rw [hsv] at hns
      obtain ⟨h, hu⟩ := hunvQ _ i h hns hu
      exact okq.cands cs hcs i h (spacesOf_congr hspW i ▸ hsp') hns hu hin
    · intro g hg i h; rw [hsv, hnext]; exact okq.gone g hg i h
    · intro g hg i hb hns hs hu
      rw [hsv] at hns
      obtain ⟨h, hu⟩ := hunvQ _ i hs hns hu
      exact okq.batch g hg i hb hns h hu
    · intro f hf i h; rw [hsv, hdel]; exact okq.found f hf i h
  · intro q hq
    refine (hi.stale q (hans q hq)).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h) ?_ hspW
    intro i h h'
    rw [hsv] at h
    by_cases hpq : q.entry.key.peer = p
    · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
    · rw [hother _ hpq]; exact h'


/-! The threads' fill marks (Task 3): every store operation keeps them, but a thread's fill's commit (`markAfter`),
which sets one to its answer's newest id. -/

@[simp] theorem withHolesIn_marks (s : HStore) (sp : Space) (l : List (Nat × Nat)) :
    (s.withHolesIn sp l).marks = s.marks := by unfold HStore.withHolesIn; split <;> rfl
@[simp] theorem addIn_marks (s : HStore) (sp : Space) (lo hi : Nat) : (s.addIn sp lo hi).marks = s.marks :=
  withHolesIn_marks _ _ _
@[simp] theorem seedIn_marks (s : HStore) (sp : Space) : (s.seedIn sp).marks = s.marks := by
  unfold HStore.seedIn; split
  · rfl
  · exact withHolesIn_marks _ _ _
@[simp] theorem holeThreadsFromOne_marks (s : HStore) : s.holeThreadsFromOne.marks = s.marks := by
  unfold HStore.holeThreadsFromOne
  exact foldl_field (·.marks) _ (fun t th => addFanAllIn_field (·.marks) addIn_marks t _ _ _) _ _
@[simp] theorem channelResetWrite_marks (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) (forum : Bool) :
    (channelResetWrite m s how forum).marks = (channelResetStoreAll m s how).marks := by
  unfold channelResetWrite; split <;> simp
@[simp] theorem removeIn_marks (s : HStore) (sp : Space) (lo hi : Nat) : (s.removeIn sp lo hi).marks = s.marks :=
  withHolesIn_marks _ _ _
@[simp] theorem addAllIn_marks (s : HStore) (sps : List Space) (lo hi : Nat) : (s.addAllIn sps lo hi).marks = s.marks :=
  foldl_field (·.marks) _ (fun t sp => addIn_marks t sp lo hi) sps s
@[simp] theorem removeAllIn_marks (s : HStore) (sps : List Space) (lo hi : Nat) :
    (s.removeAllIn sps lo hi).marks = s.marks :=
  foldl_field (·.marks) _ (fun t sp => removeIn_marks t sp lo hi) sps s
@[simp] theorem addFanAllIn_marks (s : HStore) (sps : List Space) (lo hi : Nat) :
    (s.addFanAllIn sps lo hi).marks = s.marks :=
  addFanAllIn_field (·.marks) addIn_marks s sps lo hi
@[simp] theorem removeFanAllIn_marks (s : HStore) (sps : List Space) (lo hi : Nat) :
    (s.removeFanAllIn sps lo hi).marks = s.marks :=
  removeFanAllIn_field (·.marks) removeIn_marks s sps lo hi
/-- A field every hole removal keeps, `removeAllIn` keeps. -/
theorem removeAllIn_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.removeIn sp lo hi) = F t)
    (s : HStore) (sps : List Space) (lo hi : Nat) : F (s.removeAllIn sps lo hi) = F s := by
  unfold HStore.removeAllIn
  induction sps generalizing s with
  | nil => rfl
  | cons x rest ih => rw [List.foldl_cons, ih, hF]

/-- A field every hole removal keeps, a thread's close into its tag spaces keeps (one lemma for every field). -/
theorem closeThreadTags_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.removeIn sp lo hi) = F t)
    (s : HStore) (sp : Space) (parts : List (Nat × Nat)) : F (s.closeThreadTags sp parts) = F s := by
  unfold HStore.closeThreadTags
  obtain ⟨o, n⟩ := sp
  cases o with
  | none => rfl
  | some th =>
    dsimp only
    split
    · induction parts generalizing s with
      | nil => rfl
      | cons p rest ih => rw [List.foldl_cons, ih, removeFanAllIn_field F hF]
    · rfl

@[simp] theorem closeThreadTags_marks (s : HStore) (sp : Space) (parts : List (Nat × Nat)) :
    (s.closeThreadTags sp parts).marks = s.marks :=
  closeThreadTags_field (·.marks) removeIn_marks s sp parts
@[simp] theorem addOthersEvery_marks (s : HStore) (lo hi : Nat) : (s.addOthersEvery lo hi).marks = s.marks := by
  unfold HStore.addOthersEvery
  refine (foldl_field (·.marks) _ (fun t th => ?_) _ _).trans (addAllIn_marks s tagSpaces lo hi)
  rw [addFanAllIn_marks, addIn_marks]
@[simp] theorem removeTags_marks (s : HStore) (lo hi : Nat) : (s.removeTags lo hi).marks = s.marks :=
  foldl_field (·.marks) _ (fun t sp => removeIn_marks t sp lo hi) _ s
@[simp] theorem copyMainHoles_marks (s : HStore) (lo hi : Nat) : (s.copyMainHoles lo hi).marks = s.marks := by
  unfold HStore.copyMainHoles
  exact foldl_field (·.marks) _ (fun t (h : Nat × Nat) => addOthersEvery_marks t h.1 h.2) _ s
@[simp] theorem fillOthers_marks (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m sp fresh a closed).marks = s.marks :=
  foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ s
@[simp] theorem raised_marks (s : HStore) : s.raised.marks = s.marks := by
  obtain ⟨a, h⟩ := raised_eq s; rw [h]
@[simp] theorem storeOutFresh_marks (s : HStore) (id : Nat) : (s.storeOutFresh id).marks = s.marks := rfl
@[simp] theorem clearAbove_marks (s : HStore) (x : Nat) : (s.clearAbove x).marks = s.marks := by
  unfold HStore.clearAbove; split <;> rfl
@[simp] theorem clearAboveIf_marks (s : HStore) (c : Bool) (x : Nat) : (s.clearAboveIf c x).marks = s.marks := by
  unfold HStore.clearAboveIf; split
  · exact clearAbove_marks _ _
  · rfl
@[simp] theorem deliverInOrder_marks (s : HStore) (xs : List Nat) : (s.deliverInOrder xs).marks = s.marks := by
  unfold HStore.deliverInOrder; split
  · simp only [clearAboveIf_marks]
  · rfl
@[simp] theorem deliverOthers_marks (main : HStore) (m : Nat → List Space) (xs : List Nat) (synced : Option Nat)
    (lo hi : Nat) : (main.deliverOthers m xs synced lo hi).marks = main.marks := by
  unfold HStore.deliverOthers; split
  · split
    · rw [foldl_field (·.marks) _ (fun t th => removeFanAllIn_marks t _ _ _) _ _, removeTags_marks]
    · rfl
  · exact addOthersEvery_marks _ _ _
@[simp] theorem clearTagsAbove_marks (s : HStore) (hi : Nat) : (s.clearTagsAbove hi).marks = s.marks := by
  unfold HStore.clearTagsAbove; split
  · exact removeTags_marks _ _ _
  · rfl
@[simp] theorem clearTagsAboveIf_marks (s : HStore) (c : Bool) (hi : Nat) :
    (s.clearTagsAboveIf c hi).marks = s.marks := by
  unfold HStore.clearTagsAboveIf; split
  · exact clearTagsAbove_marks _ _
  · rfl
@[simp] theorem deliverAll_marks (s : HStore) (m : Nat → List Space) (xs : List Nat) :
    (s.deliverAll m xs).marks = s.marks := by
  unfold HStore.deliverAll; split
  · simp
  · rfl
@[simp] theorem gapped_marks (s : HStore) (lo hi next : Nat) : (s.gapped lo hi next).marks = s.marks := by
  unfold HStore.gapped; split
  · split <;> rfl
  · rfl
@[simp] theorem gappedAll_marks (s : HStore) (lo hi next : Nat) : (s.gappedAll lo hi next).marks = s.marks := by
  unfold HStore.gappedAll; simp
@[simp] theorem storeOutAllFresh_marks (s : HStore) (m : Nat → List Space) (id : Nat) :
    (s.storeOutAllFresh m id).marks = s.marks := by unfold HStore.storeOutAllFresh; simp
@[simp] theorem tooLongStore_marks (s : HStore) (server : List Nat) : (tooLongStore s server).marks = s.marks := by
  rw [tooLongStore_marks']; rfl
@[simp] theorem tooLongStoreAll_marks (m : Nat → List Space) (s : HStore) (server : List Nat) :
    (tooLongStoreAll m s server).marks = s.marks := by
  unfold tooLongStoreAll; dsimp only
  split
  · rw [addIn_marks, addOthersEvery_marks]
    split
    · rw [clearTagsAboveIf_marks, foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, tooLongStore_marks]
    · rw [foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, tooLongStore_marks]
  · split
    · rw [clearTagsAboveIf_marks, foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, tooLongStore_marks]
    · rw [foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, tooLongStore_marks]
@[simp] theorem topicListReset_marks (s : HStore) (m : Nat → List Space) (topics : List Nat) :
    (s.topicListReset m topics).marks = s.marks := by
  unfold HStore.topicListReset
  refine foldl_field (·.marks) _ (fun t th => ?_) _ s
  dsimp only
  rw [foldl_field (·.marks) _ (fun u sp => by simp) _ _, addIn_marks]
@[simp] theorem tooLongWrite_marks (m : Nat → List Space) (s : HStore) (server : List Nat) (forum : Bool)
    (topics : List Nat) : (tooLongWrite m s server forum topics).marks = s.marks := by
  unfold tooLongWrite; split <;> simp
@[simp] theorem validateStore_marks (s : HStore) (page gone found : List Nat) :
    (validateStore s page gone found).marks = s.marks := rfl
@[simp] theorem validateStoreAll_marks (m : Nat → List Space) (s : HStore) (page gone found : List Nat) :
    (validateStoreAll m s page gone found).marks = s.marks := by
  unfold validateStoreAll
  rw [foldl_field (·.marks) _ (fun t _ => addFanAllIn_marks t _ _ _) _ _, validateStore_marks]
@[simp] theorem storePage_marks (s : HStore) (page : List Nat) (closed : Nat × Nat) :
    (s.storePage page closed).marks = s.marks := by unfold HStore.storePage; simp
@[simp] theorem storePageIn_marks (s : HStore) (m : Nat → List Space) (sp : Space) (page : List Nat)
    (closed : Nat × Nat) : (s.storePageIn m sp page closed).marks = s.marks := by
  unfold HStore.storePageIn; split <;> simp
@[simp] theorem closeFill_marks (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    (s.closeFill answer closed n₀).marks = s.marks := by unfold HStore.closeFill; simp
@[simp] theorem closeFillIn_marks (s : HStore) (m : Nat → List Space) (sp : Space) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : (s.closeFillIn m sp answer closed n₀).marks = s.marks := by
  unfold HStore.closeFillIn; split
  · exact (foldl_field (·.marks) _ (fun t (p : Nat × Nat) => removeTags_marks t p.1 p.2) _ _).trans
      (closeFill_marks _ _ _ _)
  · simp
@[simp] theorem raiseTo_marks (s : HStore) (answer : List Nat) : (s.raiseTo answer).marks = s.marks := by
  obtain ⟨a, h⟩ := raiseTo_eq s answer; rw [h]
@[simp] theorem fillToTop_marks (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    (w.fillToTop r page s).marks = s.marks := by
  unfold HistoryWorld.fillToTop; split
  · split <;> simp
  · rfl

/-- A thread's fill commit sets at most one mark, to its answer's newest id. -/
theorem markAfter_marks (s' s : HStore) (m : Nat → List Space) (sp : Space) (ch : Bool) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    ∀ e ∈ (s'.markAfter s m sp ch answer closed n₀).marks, e ∈ s'.marks ∨ e.2 ∈ answer := by
  intro e he
  unfold HStore.markAfter at he
  split at he
  · rename_i th top _ htop
    split at he
    · unfold HStore.raiseMark at he
      dsimp only at he
      split at he
      · rcases List.mem_cons.mp he with rfl | he
        · exact Or.inr (listMax_mem htop)
        · exact Or.inl (List.mem_filter.mp he).1
      · exact Or.inl he
    · exact Or.inl he
  · exact Or.inl he

theorem commitStoreIn_marks (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    ∀ e ∈ (commitStoreIn m sp ch s page gone answer closed n₀).marks, e ∈ s.marks ∨ e.2 ∈ answer := by
  intro e he
  unfold commitStoreIn at he; dsimp only at he
  rcases markAfter_marks _ _ _ _ _ _ _ _ e he with h | h
  · rw [closeFillIn_marks] at h; exact Or.inl (by simpa using h)
  · exact Or.inr h

theorem staleStoreIn_marks (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore) (page ids answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    ∀ e ∈ (staleStoreIn m sp ch s page ids answer closed n₀).marks, e ∈ s.marks ∨ e.2 ∈ answer := by
  intro e he
  unfold staleStoreIn at he; dsimp only at he
  rcases markAfter_marks _ _ _ _ _ _ _ _ e he with h | h
  · rw [closeFillIn_marks] at h; exact Or.inl (by simpa using h)
  · exact Or.inr h

theorem mem_of_lookup_nat : ∀ {l : List (Nat × Nat)} {k v : Nat}, l.lookup k = some v → (k, v) ∈ l
  | [], _, _, h => by simp [List.lookup] at h
  | (k', v') :: rest, k, v, h => by
    simp only [List.lookup] at h
    split at h
    · rename_i hk
      simp only [Option.some.injEq] at h; subst h
      have : k = k' := by simpa using hk
      subst this; simp
    · exact List.mem_cons_of_mem _ (mem_of_lookup_nat h)

theorem markOf_lt {s : HStore} {N : Nat} (hpos : 0 < N) (h : ∀ e ∈ s.marks, e.2 < N) (th : Nat) :
    s.markOf th < N := by
  unfold HStore.markOf
  cases hl : s.marks.lookup th with
  | none => simpa using hpos
  | some v => simp only [Option.getD_some]; exact h (th, v) (mem_of_lookup_nat hl)

/-! The commit in every space (Task 3): a main fill's store is Task 2's in the main history; a thread's or a tag's
fill stores its page there with R2's holes and closes nothing there. -/

theorem MainEq.raiseTo {s t : HStore} (a : MainEq s t) (page : List Nat) : MainEq (s.raiseTo page) (t.raiseTo page) := by
  unfold HStore.raiseTo; split
  · rw [MainEq.anchor a]; exact ⟨a.stored, a.holes, a.unverified, rfl, a.behind⟩
  · exact a

theorem MainEq.fillToTop {s t : HStore} (a : MainEq s t) (w : HistoryWorld) (r : PageRec) (page : List Nat) :
    MainEq (w.fillToTop r page s) (w.fillToTop r page t) := by
  unfold HistoryWorld.fillToTop
  split
  · split
    · rw [MainEq.anchor a]
      exact MainEq.raiseTo (((copyMainHoles_mainEq s _ _).trans a).trans (copyMainHoles_mainEq t _ _).symm) page
    · exact a
  · exact a

theorem fillToTop_other (w : HistoryWorld) {r : PageRec} (h : r.entry.sp ≠ Space.main) (page : List Nat) (s : HStore) :
    w.fillToTop r page s = s := by
  unfold HistoryWorld.fillToTop; simp [h]

/-- A thread's tag spaces are none of them the main history. -/
theorem threadTagSpaces_ne (th : Nat) : ∀ sp ∈ HStore.threadTagSpaces th, sp ≠ Space.main := by
  intro sp h he
  simp only [HStore.threadTagSpaces, List.mem_map] at h
  obtain ⟨b, _, rfl⟩ := h
  simp [Space.main] at he

theorem closeThreadTags_mainEq (s : HStore) (sp : Space) (parts : List (Nat × Nat)) :
    MainEq (s.closeThreadTags sp parts) s := by
  unfold HStore.closeThreadTags
  obtain ⟨o, n⟩ := sp
  cases o with
  | none => exact MainEq.refl s
  | some th =>
    dsimp only
    split
    · induction parts generalizing s with
      | nil => exact MainEq.refl s
      | cons p rest ih =>
        rw [List.foldl_cons]
        exact (ih _).trans (removeFanAllIn_mainEq s (threadTagSpaces_ne th) p.1 p.2)
    · exact MainEq.refl s

theorem closeFillIn_other (s : HStore) (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : MainEq (s.closeFillIn m sp answer closed n₀) s := by
  unfold HStore.closeFillIn; rw [if_neg hsp]
  exact (closeThreadTags_mainEq _ _ _).trans (withHolesIn_mainEq _ hsp _)

theorem commitStoreIn_main' (m : Nat → List Space) {sp : Space} (hsp : sp = Space.main) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (commitStoreIn m sp ch s page gone answer closed n₀) (commitStore s page gone answer closed n₀) := by
  subst hsp; exact commitStoreIn_main m ch s page gone answer closed n₀

theorem staleStoreIn_main' (m : Nat → List Space) {sp : Space} (hsp : sp = Space.main) (ch : Bool) (s : HStore)
    (page ids answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (staleStoreIn m sp ch s page ids answer closed n₀) (staleStore s page ids answer closed n₀) := by
  subst hsp; exact staleStoreIn_main m ch s page ids answer closed n₀

/-- A store with the gone deleted (a deleted message's unverified tag goes with it). -/
def HStore.dropGone (s : HStore) (gone : List Nat) : HStore :=
  { s with stored := s.stored.filter fun i => !gone.contains i, unverified := s.unverified.filter fun i => !gone.contains i }

@[simp] theorem dropGone_marks (s : HStore) (gone : List Nat) : (s.dropGone gone).marks = s.marks := rfl

/-- A store with `ids` unverified too. -/
def HStore.addUnverified (s : HStore) (ids : List Nat) : HStore := { s with unverified := s.unverified ++ ids }

@[simp] theorem addUnverified_marks (s : HStore) (ids : List Nat) : (s.addUnverified ids).marks = s.marks := rfl

theorem commitStoreIn_other (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (commitStoreIn m sp ch s page gone answer closed n₀) ((s.storePageIn m sp page closed).dropGone gone) := by
  unfold commitStoreIn HStore.dropGone; dsimp only
  exact (markAfter_mainEq _ _ _ _ _ _ _ _).trans (closeFillIn_other _ _ hsp _ _ _)

theorem staleStoreIn_other (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main) (ch : Bool) (s : HStore)
    (page ids answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainEq (staleStoreIn m sp ch s page ids answer closed n₀) ((s.storePageIn m sp page closed).addUnverified ids) := by
  unfold staleStoreIn HStore.addUnverified; dsimp only
  exact (markAfter_mainEq _ _ _ _ _ _ _ _).trans (closeFillIn_other _ _ hsp _ _ _)

/-! ### A confirming fill's re-holes after its close (P4a of the C4b.1 plan)

`reholeAfter` only adds holes: it keeps every field but the holes, keeps every hole, and leaves the main history alone
but for a main fill's, which it changes alike in stores alike in the main history. -/

theorem addHoleOf_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.addIn sp lo hi) = F t) (s : HStore)
    (sp : Space) (lo hi : Nat) : F (s.addHoleOf sp lo hi) = F s := by
  unfold HStore.addHoleOf
  split
  · exact foldl_field F (fun t sp => t.addIn sp lo hi) (fun t x => hF t x lo hi) _ s
  · split
    · split
      · exact addFanAllIn_field F hF s _ lo hi
      · exact hF s _ lo hi
    · exact hF s _ lo hi

theorem reholeAfter_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.addIn sp lo hi) = F t) (s : HStore)
    (sp : Space) (ch : Bool) (filled closed : Nat × Nat) (ro : List Nat) :
    F (s.reholeAfter sp ch filled closed ro) = F s := by
  have h1 : ∀ t lo hi, F (t.addHoleOf sp lo hi) = F t := fun t lo hi => addHoleOf_field F hF t sp lo hi
  unfold HStore.reholeAfter
  try dsimp only
  rw [foldl_field F _ (fun t i => by (try dsimp only); split <;> simp [h1])]
  cases ch
  · simp only [Bool.false_eq_true, ↓reduceIte]
    by_cases ha : filled.1 < closed.1 <;> by_cases hb : closed.2 < filled.2 <;> simp [ha, hb, h1]
  · rfl

@[simp] theorem reholeAfter_stored (s : HStore) (sp : Space) (ch : Bool) (f c : Nat × Nat) (ro : List Nat) :
    (s.reholeAfter sp ch f c ro).stored = s.stored :=
  reholeAfter_field HStore.stored (fun t sp lo hi => by simp [HStore.addIn]) s sp ch f c ro
@[simp] theorem reholeAfter_unverified (s : HStore) (sp : Space) (ch : Bool) (f c : Nat × Nat) (ro : List Nat) :
    (s.reholeAfter sp ch f c ro).unverified = s.unverified :=
  reholeAfter_field HStore.unverified (fun t sp lo hi => by simp [HStore.addIn]) s sp ch f c ro
@[simp] theorem reholeAfter_synced (s : HStore) (sp : Space) (ch : Bool) (f c : Nat × Nat) (ro : List Nat) :
    (s.reholeAfter sp ch f c ro).synced = s.synced :=
  reholeAfter_field HStore.synced (fun t sp lo hi => by simp [HStore.addIn]) s sp ch f c ro
@[simp] theorem reholeAfter_behind (s : HStore) (sp : Space) (ch : Bool) (f c : Nat × Nat) (ro : List Nat) :
    (s.reholeAfter sp ch f c ro).behind = s.behind :=
  reholeAfter_field HStore.behind (fun t sp lo hi => by simp [HStore.addIn]) s sp ch f c ro
@[simp] theorem reholeAfter_marks (s : HStore) (sp : Space) (ch : Bool) (f c : Nat × Nat) (ro : List Nat) :
    (s.reholeAfter sp ch f c ro).marks = s.marks :=
  reholeAfter_field HStore.marks (fun t sp lo hi => by simp) s sp ch f c ro

theorem addHoleOf_hole (s : HStore) (sp : Space) (lo hi i : Nat) (h : s.hole i) : (s.addHoleOf sp lo hi).hole i := by
  unfold HStore.addHoleOf
  split
  · exact addAllIn_hole s _ lo hi i (Or.inl h)
  · split
    · split
      · exact addFanAllIn_hole s _ lo hi i (Or.inl h)
      · exact addIn_hole s _ lo hi i h
    · exact addIn_hole s _ lo hi i h

theorem reholeAfter_hole (s : HStore) (sp : Space) (ch : Bool) (filled closed : Nat × Nat) (ro : List Nat) (i : Nat)
    (h : s.hole i) : (s.reholeAfter sp ch filled closed ro).hole i := by
  unfold HStore.reholeAfter
  try dsimp only
  refine foldl_hole_of _ i (fun t x ht => by (try dsimp only); split; exact addHoleOf_hole t sp x x i ht; exact ht) ro _
    (Or.inl ?_)
  cases ch
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hl : (if filled.1 < closed.1 then s.addHoleOf sp (max 1 filled.1) (min topId (closed.1 - 1)) else s).hole i := by
      split
      · exact addHoleOf_hole s sp _ _ i h
      · exact h
    split
    · exact addHoleOf_hole _ sp _ _ i hl
    · exact hl
  · exact h

theorem addHoleOf_mainEq_of_ne (s : HStore) {sp : Space} (h : sp ≠ Space.main) (lo hi : Nat) :
    MainEq (s.addHoleOf sp lo hi) s := by
  unfold HStore.addHoleOf
  rw [if_neg h]
  split
  · split
    · exact addFanAllIn_mainEq s (threadSpaces_ne _) lo hi
    · exact addIn_mainEq s (by simp [Space.main]) lo hi
  · exact addIn_mainEq s h lo hi

theorem MainEq.addInMain {s t : HStore} (a : MainEq s t) (lo hi : Nat) :
    MainEq (s.addIn Space.main lo hi) (t.addIn Space.main lo hi) := by
  simp only [HStore.addIn, HStore.withHolesIn, HStore.holesIn, ite_true]
  rw [a.holes]
  exact ⟨a.stored, rfl, a.unverified, a.synced, a.behind⟩

theorem MainEq.addHoleOf {s t : HStore} (a : MainEq s t) (sp : Space) (lo hi : Nat) :
    MainEq (s.addHoleOf sp lo hi) (t.addHoleOf sp lo hi) := by
  by_cases h : sp = Space.main
  · subst h
    have e : ∀ u : HStore, u.addHoleOf Space.main lo hi = (u.addIn Space.main lo hi).addAllIn tagSpaces lo hi :=
      fun u => by simp [HStore.addHoleOf, HStore.addAllIn]
    rw [e, e]
    exact (addAllIn_mainEq _ tagSpaces_ne lo hi).trans
      ((a.addInMain lo hi).trans (addAllIn_mainEq _ tagSpaces_ne lo hi).symm)
  · exact (addHoleOf_mainEq_of_ne s h lo hi).trans (a.trans (addHoleOf_mainEq_of_ne t h lo hi).symm)

theorem MainEq.foldlCongr {α : Type} (f : HStore → α → HStore) (hf : ∀ s t x, MainEq s t → MainEq (f s x) (f t x)) :
    ∀ (l : List α) {s t : HStore}, MainEq s t → MainEq (l.foldl f s) (l.foldl f t)
  | [], _, _, a => a
  | x :: l, _, _, a => MainEq.foldlCongr f hf l (hf _ _ x a)

theorem MainEq.reholeAfter {s t : HStore} (a : MainEq s t) (sp : Space) (ch : Bool) (filled closed : Nat × Nat)
    (ro : List Nat) : MainEq (s.reholeAfter sp ch filled closed ro) (t.reholeAfter sp ch filled closed ro) := by
  unfold HStore.reholeAfter
  try dsimp only
  refine MainEq.foldlCongr _ (fun u v x h => by
    try dsimp only
    split
    · exact h.addHoleOf sp x x
    · exact h) ro ?_
  cases ch
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hl : MainEq (if filled.1 < closed.1 then s.addHoleOf sp (max 1 filled.1) (min topId (closed.1 - 1)) else s)
        (if filled.1 < closed.1 then t.addHoleOf sp (max 1 filled.1) (min topId (closed.1 - 1)) else t) := by
      by_cases h1 : filled.1 < closed.1 <;> simp only [h1, ↓reduceIte]
      · exact a.addHoleOf sp _ _
      · exact a
    by_cases h2 : closed.2 < filled.2 <;> simp only [h2, ↓reduceIte]
    · exact hl.addHoleOf sp _ _
    · exact hl
  · exact a

/-- A chat that does not confirm re-holes nothing but what was answered gone and written again meanwhile. -/
theorem reholeAfter_channel (s : HStore) (sp : Space) (filled closed : Nat × Nat) :
    s.reholeAfter sp true filled closed [] = s := rfl

theorem reholeAfter_mainEq_of_ne (s : HStore) {sp : Space} (h : sp ≠ Space.main) (ch : Bool) (filled closed : Nat × Nat)
    (ro : List Nat) : MainEq (s.reholeAfter sp ch filled closed ro) s := by
  unfold HStore.reholeAfter
  try dsimp only
  refine (foldl_mainEq _ ro (fun t x _ => by
    try dsimp only
    split
    · exact addHoleOf_mainEq_of_ne t h x x
    · exact MainEq.refl t) _).trans ?_
  cases ch
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hl : MainEq (if filled.1 < closed.1 then s.addHoleOf sp (max 1 filled.1) (min topId (closed.1 - 1)) else s) s := by
      split
      · exact addHoleOf_mainEq_of_ne s h _ _
      · exact MainEq.refl s
    split
    · exact (addHoleOf_mainEq_of_ne _ h _ _).trans hl
    · exact hl
  · exact MainEq.refl s

/-- `widenAt` for a store alike in the main history to one whose fields are known. -/
theorem HInv.widenAtMain {w W' : HistoryWorld} {p : Nat} {s s' s'' : HStore}
    (hi : HInv { W' with stores := (w.setStore p s).stores }) (hW' : W'.stores = (w.setStore p s').stores)
    (hme : MainEq s' s'') (hstored : ∀ i, i ∈ s''.stored ↔ i ∈ s.stored) (hunv : s''.unverified = s.unverified)
    (hbeh : s''.behind = s.behind) (hhole : ∀ i, s.hole i → s''.hole i) : HInv W' :=
  hi.widenAt hW' (fun i => by rw [hme.stored]; exact hstored i) (by rw [hme.unverified]; exact hunv)
    (by rw [hme.behind]; exact hbeh) (fun i h => (hme.hole i).mpr (hhole i h))

/-- A store alike in the main history to one that keeps the invariant keeps it. -/
theorem HInv.mainEqAt {w W' : HistoryWorld} {p : Nat} {s s' : HStore}
    (hi : HInv { W' with stores := (w.setStore p s).stores }) (hW' : W'.stores = (w.setStore p s').stores)
    (hme : MainEq s' s) : HInv W' :=
  hi.widenAt hW' (fun i => by rw [hme.stored]) hme.unverified hme.behind (fun i h => (hme.hole i).mpr h)

/-- A store swapped for one alike in the main history (a read seeding a thread's tag space) keeps the invariant. -/
theorem HInv.setStoreMainEq {w : HistoryWorld} (hi : HInv w) {p : Nat} {s : HStore} (hme : MainEq s (w.store p)) :
    HInv (w.setStore p s) := by
  refine hi.widen rfl rfl rfl rfl rfl (fun q i => ?_) (fun q => ?_) (fun q => ?_) (fun q i => ?_)
  · rw [store_setStore]; split
    · rename_i hq; subst hq; rw [hme.stored]
    · exact Iff.rfl
  · rw [store_setStore]; split
    · rename_i hq; subst hq; exact hme.unverified
    · rfl
  · rw [store_setStore]; split
    · rename_i hq; subst hq; exact hme.behind
    · rfl
  · rw [store_setStore]; split
    · rename_i hq; subst hq; exact (hme.hole i).mpr
    · exact id

/-! ### A retag (P5 of the C4a.2 plan) -/

/-- What a retag's precondition (`retagOk`) gives. -/
structure RetagFacts (w : HistoryWorld) (peer id : Nat) (e : MsgSpaces) : Prop where
  server : id ∈ w.serverIds peer
  stored : id ∈ (w.store peer).stored
  otherChats : ∀ c ∈ w.chats, c.peer ≠ peer → id ∉ c.server
  otherStored : ∀ p, p ≠ peer → id ∉ (w.store p).stored
  answered : ∀ r ∈ w.answered, id ∈ r.ids → r.entry.sp ∈ e.spaces

theorem retagOk_facts {w : HistoryWorld} {peer id : Nat} {e : MsgSpaces} (h : w.retagOk peer id e = true) :
    RetagFacts w peer id e := by
  simp only [HistoryWorld.retagOk, Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true, beq_iff_eq,
    Bool.not_eq_true', List.contains_eq_mem, decide_eq_true_eq, decide_eq_false_iff_not] at h
  obtain ⟨⟨⟨⟨⟨hsrv, hst⟩, _⟩, hch⟩, hsts⟩, hans⟩ := h
  refine ⟨hsrv, hst, fun c hc hne => ?_, fun p hne => ?_, fun r hr hid => ?_⟩
  · rcases hch c hc with h' | h'
    · exact absurd h' hne
    · exact h'
  · unfold HistoryWorld.store
    cases hf : w.stores.find? (·.1 == p) with
    | none => simp
    | some x =>
      have hx := List.mem_of_find?_eq_some hf
      have hxp : x.1 = p := by simpa using List.find?_some hf
      simp only [Option.map_some, Option.getD_some]
      rcases hsts x hx with h' | h'
      · exact absurd (hxp ▸ h') hne
      · exact h'
  · rcases hans r hr with h' | h'
    · exact absurd hid h'
    · exact h'

theorem RetagFacts.otherServer {w : HistoryWorld} {peer id : Nat} {e : MsgSpaces} (hf : RetagFacts w peer id e)
    (p : Nat) (hne : p ≠ peer) : id ∉ w.serverIds p := by
  unfold HistoryWorld.serverIds
  cases hc : w.chat? p with
  | none => simp
  | some c =>
    obtain ⟨hcm, hcp⟩ := chat?_mem hc
    simp only [Option.map_some, Option.getD_some]
    exact hf.otherChats c hcm (hcp ▸ hne)

/-- A retag changes the spaces of its message alone. -/
theorem spacesOf_retag_ne (w : HistoryWorld) {id i : Nat} (e : MsgSpaces) (h : i ≠ id) (W : HistoryWorld)
    (hW : W.spaces = (id, e) :: w.spaces) : W.spacesOf i = w.spacesOf i := by
  simp [HistoryWorld.spacesOf, hW, List.lookup, show (i == id) = false by simpa using h]

theorem spacesOf_retag_eq (w : HistoryWorld) (id : Nat) (e : MsgSpaces) (W : HistoryWorld)
    (hW : W.spaces = (id, e) :: w.spaces) : W.spacesOf id = e.spaces := by
  simp [HistoryWorld.spacesOf, hW, List.lookup]

theorem joinedBy_ne_main (w : HistoryWorld) (id : Nat) (e : MsgSpaces) : ∀ sp ∈ w.joinedBy id e, sp ≠ Space.main := by
  intro sp hsp he
  subst he
  have := (List.mem_filter.mp hsp).2
  simp [spacesOf_main] at this

theorem joinSpaces_mainEq (w : HistoryWorld) (s : HStore) (id : Nat) (e : MsgSpaces) :
    MainEq (s.joinSpaces id (w.joinedBy id e)) s :=
  addFanAllIn_mainEq _ (joinedBy_ne_main w id e) _ _

/-- A retag keeps the invariant: its store alike in the main history, its message's spaces changed, stored in its chat
and in no other's server or store. -/
theorem HInv.retagWith {w : HistoryWorld} (hi : HInv w) {peer id : Nat} {e : MsgSpaces} (hf : RetagFacts w peer id e)
    {X : HStore} (hme : MainEq X (w.store peer)) : HInv { w.writeStore peer X with spaces := (id, e) :: w.spaces } := by
  have h1 : HInv (w.writeStore peer X) := by
    unfold HistoryWorld.writeStore
    refine hi.widen rfl rfl rfl rfl rfl (fun q i => ?_) (fun q => ?_) (fun q => ?_) (fun q i => ?_)
    · rw [store_setStore]; split
      · rename_i hq; subst hq; rw [raised_stored, hme.stored]
      · exact Iff.rfl
    · rw [store_setStore]; split
      · rename_i hq; subst hq; rw [raised_unverified, hme.unverified]
      · rfl
    · rw [store_setStore]; split
      · rename_i hq; subst hq; rw [raised_behind, hme.behind]
      · rfl
    · rw [store_setStore]; split
      · rename_i hq; subst hq; intro h'; have := (hme.hole i).mpr h'; simpa [HStore.hole] using this
      · exact fun h' => h'
  have hst1 : ∀ q, (w.writeStore peer X).store q = if q = peer then X.raised else w.store q :=
    fun q => store_setStore _ _ _ _
  have hsv1 : ∀ q, (w.writeStore peer X).serverIds q = w.serverIds q := fun q => rfl
  refine h1.respace rfl rfl rfl rfl rfl rfl (fun q i hne hsi => ?_) (fun q i hne hsi => ?_)
  · have hid : i = id := Classical.byContradiction fun h' => hne (spacesOf_retag_ne _ e h' _ rfl)
    subst hid
    rw [hsv1] at hsi; rw [hst1]
    split
    · rw [raised_stored, hme.stored]; exact hf.stored
    · rename_i hq; exact absurd hsi (hf.otherServer q hq)
  · have hid : i = id := Classical.byContradiction fun h' => hne (spacesOf_retag_ne _ e h' _ rfl)
    subst hid
    rw [hsv1]; rw [hst1] at hsi
    split at hsi
    · rename_i hq; subst hq; exact hf.server
    · rename_i hq; exact absurd hsi (hf.otherStored q hq)

theorem HInv.retag {w : HistoryWorld} (hi : HInv w) {peer id : Nat} {e : MsgSpaces} (hf : RetagFacts w peer id e) :
    HInv { w.writeStore peer ((w.store peer).joinSpaces id (w.joinedBy id e)) with spaces := (id, e) :: w.spaces } :=
  hi.retagWith hf (joinSpaces_mainEq w (w.store peer) id e)

/-- A commit's store holds only what its store held or its page brought, and owes what its store owed (C4f: an
unknown chat's commit). -/
theorem commitStoreIn_sub (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) :
    (∀ i ∈ (commitStoreIn m sp ch s page gone answer closed n₀).stored, i ∈ s.stored ∨ i ∈ page) ∧
    (commitStoreIn m sp ch s page gone answer closed n₀).behind = s.behind := by
  by_cases hsp : sp = Space.main
  · have h := commitStoreIn_main' m hsp ch s page gone answer closed n₀
    rw [h.stored, h.behind]
    refine ⟨fun i hi => ?_, by simp [commitStore]⟩
    simp only [commitStore, closeFill_stored, storePage_stored, List.mem_filter, List.mem_append] at hi
    rcases hi.1 with h | h
    · exact Or.inl h
    · exact Or.inr h.1
  · have h := commitStoreIn_other m hsp ch s page gone answer closed n₀
    obtain ⟨hpS, _, hpB, _⟩ := storePageIn_other s m hsp page closed
    rw [h.stored, h.behind]
    refine ⟨fun i hi => ?_, by simp only [HStore.dropGone]; rw [hpB]⟩
    simp only [HStore.dropGone, List.mem_filter] at hi
    rw [hpS] at hi
    rcases List.mem_append.mp hi.1 with h | h
    · exact Or.inl h
    · exact Or.inr (List.mem_filter.mp h).1

/-- A guarded commit that applies (`HistoryWorld.commit`'s `closeOk` branch), with any re-holes after its close
(`reholeAfter`; P4a of the C4b.1 plan): it keeps the invariant. With `ch` true and no reopened id, it is the commit
without re-holes. -/
theorem HInv.commitApplied {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered) (hg : r.gaps = w.gaps)
    {closed : Nat × Nat} (hok : w.closeOk r closed = true) (ch : Bool) (filled : Nat × Nat) (ro : List Nat)
    (ib : List (History.Input Token)) :
    HInv { w.writeStore r.entry.key.peer (w.fillToTop r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      ((commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed r.newest).reholeAfter
          r.entry.sp ch filled closed ro)) with answered := w.answered.filter (·.token != r.token), inbox := ib } := by
  cases hkn : w.chat? r.entry.key.peer with
  | none =>
    obtain ⟨hsub, hbeh⟩ := commitStoreIn_sub w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer)
      (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids
      closed r.newest
    have hsame : ∀ X : HStore, (w.setStore r.entry.key.peer X).store r.entry.key.peer = X := fun X =>
      store_setStore_same w _ X
    refine HInv.unknownStore hi hkn rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1)
      (fun q hq => store_setStore_other w _ hq) (fun i h => ?_) (fun b h => ?_)
    · change i ∈ ((w.setStore _ _).store _).stored at h
      simp only [hsame, raised_stored, fillToTop_stored, reholeAfter_stored] at h
      rcases hsub i h with h | h
      · exact Or.inl h
      · obtain ⟨h1, h2⟩ := List.mem_filter.mp h
        have st := hi.stale r hrm
        exact Or.inr ⟨Nat.lt_of_lt_of_le (st.ids i h1) st.next, by simpa using h2⟩
    · change b ∈ ((w.setStore _ _).store _).behind at h
      simp only [hsame, raised_behind, fillToTop_behind, reholeAfter_behind, hbeh] at h
      exact h
  | some _ =>
  have ok := hi.records r hrm hg (by rw [hkn]; rfl)
  have hpg : ∀ i ∈ r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)), i ∉ r.gone.getD [] := by
    intro i hp hg'
    cases hgo : r.gone with
    | none => simp [hgo] at hg'
    | some g =>
      rw [hgo] at hg'
      have h1 := (ok.gone g hgo i hg').1
      obtain ⟨hid, hnd⟩ := List.mem_filter.mp hp
      rcases ok.ids i hid with h2 | h2
      · exact h1 h2
      · simp only [Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hnd
        exact hnd h2
  have hstoredE : ∀ (S : HStore) (P G : List Nat), (∀ i ∈ P.filter (fun i => !S.stored.contains i), i ∉ G) →
      ∀ i, i ∈ (S.stored ++ P.filter fun i => !S.stored.contains i).filter (fun i => !G.contains i) ↔
        i ∈ (S.stored.filter fun i => !G.contains i) ++ P.filter fun i => !S.stored.contains i := by
    intro S P G hPG i
    simp only [List.mem_filter, List.mem_append]
    constructor
    · rintro ⟨hm | hm, hng⟩
      · exact Or.inl ⟨hm, hng⟩
      · exact Or.inr hm
    · rintro (⟨hm, hng⟩ | hm)
      · exact ⟨Or.inl hm, hng⟩
      · exact ⟨Or.inr hm, by simpa using hPG i (List.mem_filter.mpr hm)⟩
  have hpg' : ∀ i ∈ (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)).filter
      (fun i => !(w.store r.entry.key.peer).stored.contains i), i ∉ r.gone.getD [] :=
    fun i h => hpg i (List.mem_filter.mp h).1
  by_cases hsp : r.entry.sp = Space.main
  · refine HInv.widenAtMain (hi.commitNow hrm hg closed (w.closeOk r closed)
      (fun h => ⟨h, hsp⟩) rfl rfl rfl rfl
      (fun q hq => ⟨(List.mem_filter.mp hq).1, by simpa using (List.mem_filter.mp hq).2⟩) rfl)
      rfl ((((commitStoreIn_main' _ hsp _ _ _ _ _ _ _).reholeAfter _ _ _ _ _).fillToTop w r _).raised)
      (fun i => ?_) (by simp [commitStore, closedStore]) (by simp [commitStore, closedStore]) (fun i h => ?_)
    · simp only [commitStore, raised_stored, fillToTop_stored, reholeAfter_stored, closeFill_stored,
        storePage_stored, closedStore]
      exact hstoredE _ _ _ hpg' i
    · simp only [HStore.hole, raised_holes, fillToTop_holes] at ⊢
      refine reholeAfter_hole _ _ _ _ _ _ i ?_
      simp only [HStore.hole, commitStore] at h ⊢
      simp only [closedStore, hok, ite_true] at h
      exact closeFill_hole_of (subtract_hole_mono (fun x hx => by
        simp only [storePage_holes]; exact List.mem_append_left _ hx) h)
  · obtain ⟨hpS, hpU, hpB, hpH⟩ := storePageIn_other (w.store r.entry.key.peer) w.spacesOf hsp
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) closed
    rw [fillToTop_other w hsp]
    refine HInv.widenAtMain (hi.commitNow hrm hg closed false (by simp) rfl rfl rfl rfl
      (fun q hq => ⟨(List.mem_filter.mp hq).1, by simpa using (List.mem_filter.mp hq).2⟩) rfl)
      rfl (((reholeAfter_mainEq_of_ne _ hsp _ _ _ _).trans (commitStoreIn_other _ hsp _ _ _ _ _ _ _)).raised)
      (fun i => ?_) ?_ ?_ (fun i h => ?_)
    · simp only [raised_stored, closedStore, HStore.dropGone]; rw [hpS]; exact hstoredE _ _ _ hpg' i
    · simp only [raised_unverified, closedStore, HStore.dropGone]; rw [hpU]
    · simp only [raised_behind, closedStore, HStore.dropGone]; rw [hpB]
    · have hx := hpH i (Or.inl (by simpa [HStore.hole, closedStore] using h))
      simpa [HStore.hole, HStore.dropGone] using hx

theorem HInv.perform {w : HistoryWorld} (hi : HInv w) (e : History.Effect Token) : HInv (w.performEffect e) := by
  cases e with
  | send t entry b => exact hi.congr rfl rfl rfl rfl rfl rfl
  | startTimer t ms => exact hi.congr rfl rfl rfl rfl rfl rfl
  | cancel t => exact hi.congr rfl rfl rfl rfl rfl rfl
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      have h1 := hi.setRecord { r with cands := some ((w.store r.entry.key.peer).stored.filter fun i =>
          (w.spacesOf i).contains r.entry.sp && inRange r.justified i && !r.ids.contains i) }
        ((hi.stale r hrm).same rfl rfl rfl rfl rfl) (by
        intro hg hk
        have ok := hi.records r hrm hg hk
        refine { ids := ok.ids, window := ok.window, cands := ?_, gone := ok.gone, batch := ok.batch, found := ok.found }
        intro cs hcs i his hsp hns hin
        simp only [Option.some.injEq] at hcs; subst hcs
        dsimp only at his hsp hns hin ⊢
        simp only [PageRec.justified] at hin ⊢
        have hnot : i ∉ r.ids := fun hm => (ok.ids i hm).elim hns (fun h => (hi.deletedOff _ _ h).2.1 his)
        simp [List.mem_filter, his, hsp, hin, hnot])
      exact h1.congr rfl rfl rfl rfl rfl rfl
    · exact hi.congr rfl rfl rfl rfl rfl rfl
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      have h1 := hi.setRecord { r with batch, gone := none } ((hi.stale r hrm).same rfl rfl rfl rfl rfl) (by
        intro hg hk
        have ok := hi.records r hrm hg hk
        exact { ids := ok.ids, window := ok.window, cands := ok.cands,
                gone := (fun g hg' => by cases hg'), batch := (fun g hg' => by cases hg'), found := ok.found })
      exact h1.congr rfl rfl rfl rfl rfl rfl
    · exact hi.congr rfl rfl rfl rfl rfl rfl
  | commit t plan =>
    simp only [HistoryWorld.performEffect, HistoryWorld.commit]
    split
    · exact hi.congr rfl rfl rfl rfl rfl rfl
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      split
      · split
        · exact hi.dropRecords rfl rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1)
        · rename_i hg
          exact HInv.widenAtMain (hi.commitValidate hrm (by simpa using hg) rfl rfl rfl rfl
            (fun q hq => (List.mem_filter.mp hq).1) rfl) rfl ((validateStoreAll_mainEq _ _ _ _ _).raised)
            (fun i => by simp [validateStore, validClosed])
            (by simp [validateStore, validClosed]) (by simp [validateStore, validClosed]) (fun i h => by
              simp only [HStore.hole, raised_holes, validateStore, validClosed] at h ⊢
              obtain ⟨x, hx, hxi⟩ := h
              exact ⟨x, List.mem_append_left _ hx, hxi⟩)
      split
      · split
        · rename_i hok
          by_cases hsp : r.entry.sp = Space.main
          · refine HInv.widenAtMain (hi.commitStale hrm plan.closed hok true (fun _ => hsp) rfl rfl rfl rfl
              (fun q hq => (List.mem_filter.mp hq).1) rfl) rfl
              (((staleStoreIn_main' _ hsp _ _ _ _ _ _ _).fillToTop w r _).raised)
              (fun i => by simp [staleStore, staleClosed]) (by simp [staleStore, staleClosed])
              (by simp [staleStore, staleClosed]) (fun i h => ?_)
            simp only [HStore.hole, raised_holes, fillToTop_holes, staleStore] at h ⊢
            exact closeFill_hole_of (subtract_hole_mono (fun x hx => by
              simp only [storePage_holes]; exact List.mem_append_left _ hx) (by simpa [staleClosed] using h))
          · obtain ⟨hpS, hpU, hpB, hpH⟩ := storePageIn_other (w.store r.entry.key.peer) w.spacesOf hsp
              (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) plan.closed
            rw [fillToTop_other w hsp]
            refine HInv.widenAtMain (hi.commitStale hrm plan.closed hok false (by simp) rfl rfl rfl rfl
              (fun q hq => (List.mem_filter.mp hq).1) rfl) rfl
              ((staleStoreIn_other _ hsp _ _ _ _ _ _ _).raised) (fun i => ?_) ?_ ?_ (fun i h => ?_)
            · simp only [raised_stored, staleClosed, HStore.addUnverified]; rw [hpS]
            · simp only [raised_unverified, staleClosed, HStore.addUnverified]; rw [hpU]
            · simp only [raised_behind, staleClosed, HStore.addUnverified]; rw [hpB]
            · have hx := hpH i (Or.inl (by simpa [HStore.hole, staleClosed] using h))
              simpa [HStore.hole, HStore.addUnverified] using hx
        · exact hi.dropRecords rfl rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1)
      · split
        · rename_i hg hok
          exact hi.commitApplied hrm (by simpa using hg) hok _ _ _ _
        · exact hi.dropRecords rfl rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1)

theorem chat_unique {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {p : Nat} {c d : HChat}
    (hc : w.chat? p = some c) (hd : d ∈ w.chats) (hdp : d.peer = p) : d = c := by
  have := chat?_of_mem hn hd
  rw [hdp, hc] at this
  exact (Option.some.inj this).symm

/-- The chats after a new message in `peer`'s chat (`c`, its chat). -/
def newMsgChat (c : HChat) (peer id : Nat) (d : HChat) : HChat :=
  if d.peer == peer then { d with server := c.server ++ [id] } else d

@[simp] theorem newMsgChat_peer (c : HChat) (peer id : Nat) (d : HChat) : (newMsgChat c peer id d).peer = d.peer := by
  unfold newMsgChat; split <;> rfl

/-- A new message: the chat's server and store gain the fresh id (and the anchor may move). -/
theorem HInv.newMessage {w w' : HistoryWorld} (hi : HInv w) {peer : Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1) {sy : Option Nat}
    (hstores : w'.stores = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [w.nextId], synced := sy }).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let g := newMsgChat c peer w.nextId
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, newMsgChat]; split <;> rfl
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∨ (q = peer ∧ i = w.nextId) := by
    intro q i
    have hg' : ∀ d, (newMsgChat c peer w.nextId d).peer = d.peer := hg
    have hch : w'.chat? q = (w.chat? q).map g := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg']
    simp only [HistoryWorld.serverIds, hch]
    by_cases hq : q = peer
    · subst hq; rw [hc]; simp [g, newMsgChat, hcp]
    · cases hcq : w.chat? q with
      | none => simp [hq]
      | some d =>
        have hdp := (chat?_mem hcq).2
        have : (d.peer == peer) = false := by simp; omega
        simp [g, newMsgChat, this, hq]
  have hst : ∀ q, w'.store q = if q = peer then { s with stored := s.stored ++ [w.nextId], synced := sy } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [w.nextId], synced := sy }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hstm : ∀ q i, i ∈ (w'.store q).stored ↔ i ∈ (w.store q).stored ∨ (q = peer ∧ i = w.nextId) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s]
    · simp [hq]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hunv : ∀ q, (w'.store q).unverified = (w.store q).unverified := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, newMsgChat]; split <;> rfl⟩
  have hfresh := fun p i (h : i ∈ w.serverIds p) => ((hi.serverIds p).2 i h).2
  refine { clearedOff := hi.clearedOff_of hclw (by omega) (fun q i h => ((hsrv q i).mp h).imp id fun h => Nat.le_of_eq h.2.symm) (fun q b h => Or.inl (by rwa [hbP] at h)), nodup := hnd, nextPos := by omega, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat]
    split
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      refine List.pairwise_append.mpr ⟨hi.sorted d hd, by simp, ?_⟩
      intro a ha b hb; simp at hb; subst hb; exact hi.fresh d hd a ha
    · exact hi.sorted d hd
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · exact hi.pos d hd i h'
      · simp at h'; subst h'; exact hi.nextPos
    · exact hi.pos d hd i hi'
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    rw [hnext]
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · have := hi.fresh d hd i h'; omega
      · simp at h'; omega
    · have := hi.fresh d hd i hi'; omega
  · intro q i h
    rw [hnext]
    rcases (hstm q i).mp h with h | ⟨_, rfl⟩
    · have := hi.storedFresh q i h; omega
    · omega
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨fun hm => ?_, fun hm => ?_, by rw [hnext]; omega⟩
    · rcases (hsrv q i).mp hm with hm | ⟨_, rfl⟩
      · exact h1 hm
      · omega
    · rcases (hstm q i).mp hm with hm | ⟨_, rfl⟩
      · exact h2 hm
      · omega
  · intro c' h i hh hu hbh hclr
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstm, hpd]
    rw [hpd] at hh hu hbh hclr
    rw [hhole] at hh; rw [hunv] at hu; rw [hbP] at hbh
    have := hi.agrees d hd i hh hu hbh (by clr)
    rw [← serverIds_of_mem hi.nodup hd] at this
    constructor
    · rintro (h' | h')
      · exact Or.inl (this.mp h')
      · exact Or.inr h'
    · rintro (h' | h')
      · exact Or.inl (this.mpr h')
      · exact Or.inr h'
  · intro c' h hr i hi' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstm] at hi'
    rw [hpd, hunv]
    rcases hi' with hi' | hi'
    · have := hi.ghosts d hd (hrd ▸ hr) i hi' (by rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns (Or.inl hm))
      exact this
    · exact absurd (Or.inr hi') hns
  · intro r hr hgr hk
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr (by known)
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    rotate_left 5
    · intro f hf i h
      rcases ok.found f hf i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
    · intro i h
      rcases ok.ids i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
    · intro h1 h2 i h hsp' hin
      rcases (hsrv _ i).mp h with h | h
      · rcases ok.window h1 h2 i h (spacesOf_congr hspW i ▸ hsp') hin with h | h | h
        · exact Or.inl h
        · exact Or.inr (Or.inl ((hstm _ i).mpr (Or.inl h)))
        · exact Or.inr (Or.inr (by rw [hbP]; exact h))
      · exact Or.inr (Or.inl ((hstm _ i).mpr (Or.inr h)))
    · intro cs hcs i h hsp' hns hu hin
      rw [hunv] at hu
      rcases (hstm _ i).mp h with h | h
      · exact ok.cands cs hcs i h (spacesOf_congr hspW i ▸ hsp') (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) hu hin
      · exact absurd ((hsrv _ i).mpr (Or.inr h)) hns
    · intro g' hg' i h
      obtain ⟨h1, h2⟩ := ok.gone g' hg' i h
      refine ⟨fun hm => ?_, by rw [hnext]; omega⟩
      rcases (hsrv _ i).mp hm with hm | ⟨_, rfl⟩
      · exact h1 hm
      · omega
    · intro g' hg' i hb hns hst' hu
      rw [hunv] at hu
      rcases (hstm _ i).mp hst' with h | h
      · exact ok.batch g' hg' i hb (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) h hu
      · exact absurd ((hsrv _ i).mpr (Or.inr h)) hns
  · intro r hr
    rw [hans] at hr
    have ok := hi.stale r hr
    refine ok.mono (by rw [hnext]; omega) (fun i h hlt => ?_) (fun i _ h => (hstm _ i).mpr (Or.inl h)) hspW
    rcases (hsrv _ i).mp h with h | ⟨_, rfl⟩
    · exact h
    · have := ok.next; omega

/-- The chats after a delivered deletion of `id` in `peer`'s chat. -/
def delChat (peer id : Nat) (d : HChat) : HChat :=
  if d.peer == peer then { d with server := d.server.filter (· != id) } else d

@[simp] theorem delChat_peer (peer id : Nat) (d : HChat) : (delChat peer id d).peer = d.peer := by
  unfold delChat; split <;> rfl

/-- A delivered deletion: the chat's server and store lose the id, and the store records it. -/
theorem HInv.delete {w w' : HistoryWorld} (hi : HInv w) {peer id : Nat} (hid : id ∈ w.serverIds peer)
    (hchats : w'.chats = w.chats.map (delChat peer id)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.setStore peer { w.store peer with stored := (w.store peer).stored.filter (· != id), unverified := (w.store peer).unverified.filter (· != id) }).stores)
    (hdel : w'.deleted = (peer, id) :: w.deleted) (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    HInv w' := by
  let g := delChat peer id
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, delChat]; split <;> rfl
  have hg' : ∀ d, (delChat peer id d).peer = d.peer := hg
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = peer ∧ i = id) := by
    intro q i
    have hch : w'.chat? q = (w.chat? q).map g := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg']
    simp only [HistoryWorld.serverIds, hch]
    cases hcq : w.chat? q with
    | none => simp
    | some d =>
      have hdp := (chat?_mem hcq).2
      by_cases hq : q = peer
      · subst hq
        have : (d.peer == q) = true := by simp [hdp]
        simp [g, delChat, this, List.mem_filter]
      · have : (d.peer == peer) = false := by simp; omega
        simp [g, delChat, this, hq]
  have hst : ∀ q, w'.store q = if q = peer then { s with stored := s.stored.filter (· != id), unverified := s.unverified.filter (· != id) } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with stored := (w.store peer).stored.filter (· != id), unverified := (w.store peer).unverified.filter (· != id) }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hstm : ∀ q i, i ∈ (w'.store q).stored ↔ i ∈ (w.store q).stored ∧ ¬ (q = peer ∧ i = id) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s, List.mem_filter]
    · simp [hq]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hunvM : ∀ q i, i ∈ (w'.store q).unverified ↔ i ∈ (w.store q).unverified ∧ ¬ (q = peer ∧ i = id) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s, List.mem_filter]
    · simp [hq]
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, delChat]; split <;> rfl⟩
  have hsub : ∀ c' ∈ w'.chats, ∀ i ∈ c'.server, ∃ d ∈ w.chats, i ∈ d.server := by
    intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [delChat] at hi'
    split at hi'
    · exact ⟨d, hd, (List.mem_filter.mp hi').1⟩
    · exact ⟨d, hd, hi'⟩
  refine { clearedOff := hi.clearedOff_of hclw (by omega) (fun q i h => Or.inl ((hsrv q i).mp h).1) (fun q b h => Or.inl (by rwa [hbP] at h)), nodup := hnd, nextPos := hnext ▸ hi.nextPos, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [delChat]
    split
    · exact (hi.sorted d hd).filter _
    · exact hi.sorted d hd
  · intro c' h i hi'; obtain ⟨d, hd, h'⟩ := hsub c' h i hi'; exact hi.pos d hd i h'
  · intro c' h i hi'; obtain ⟨d, hd, h'⟩ := hsub c' h i hi'; rw [hnext]; exact hi.fresh d hd i h'
  · intro q i h; rw [hnext]; exact hi.storedFresh q i ((hstm q i).mp h).1
  · intro q i h
    rw [hdel] at h
    rcases List.mem_cons.mp h with h | h
    · simp only [Prod.mk.injEq] at h; obtain ⟨rfl, rfl⟩ := h
      exact ⟨fun hm => ((hsrv q i).mp hm).2 ⟨rfl, rfl⟩, fun hm => ((hstm q i).mp hm).2 ⟨rfl, rfl⟩,
        by rw [hnext]; exact ((hi.serverIds q).2 i hid).2⟩
    · obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
      exact ⟨fun hm => h1 ((hsrv q i).mp hm).1, fun hm => h2 ((hstm q i).mp hm).1, by rw [hnext]; exact h3⟩
  · intro c' h i hh hu hbh hclr
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstm, hpd]
    rw [hpd] at hh hu hbh hclr
    rw [hhole] at hh; rw [hbP] at hbh
    by_cases hx : d.peer = peer ∧ i = id
    · exact ⟨fun h => absurd hx h.2, fun h => absurd hx h.2⟩
    have hu : i ∉ (w.store d.peer).unverified := fun h => hu ((hunvM _ i).mpr ⟨h, hx⟩)
    have := hi.agrees d hd i hh hu hbh (by clr)
    rw [← serverIds_of_mem hi.nodup hd] at this
    exact and_congr_left' this
  · intro c' h hr i hi' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstm] at hi'
    rw [hpd, hunvM]
    exact ⟨hi.ghosts d hd (hrd ▸ hr) i hi'.1 (by
      rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns ⟨hm, hi'.2⟩), hi'.2⟩
  · intro r hr hgr hk
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr (by known)
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    rotate_left 5
    · intro f hf i h
      rcases ok.found f hf i h with h | h
      · by_cases hx : r.entry.key.peer = peer ∧ i = id
        · obtain ⟨hp, rfl⟩ := hx; right; rw [hdel, hp]; exact List.mem_cons_self
        · exact Or.inl ((hsrv _ i).mpr ⟨h, hx⟩)
      · exact Or.inr (by rw [hdel]; exact List.mem_cons_of_mem _ h)
    · intro i h
      rcases ok.ids i h with h | h
      · by_cases hx : r.entry.key.peer = peer ∧ i = id
        · obtain ⟨hp, rfl⟩ := hx; right; rw [hdel, hp]; exact List.mem_cons_self
        · exact Or.inl ((hsrv _ i).mpr ⟨h, hx⟩)
      · exact Or.inr (by rw [hdel]; exact List.mem_cons_of_mem _ h)
    · intro h1 h2 i h hsp' hin
      obtain ⟨h, hx⟩ := (hsrv _ i).mp h
      rcases ok.window h1 h2 i h (spacesOf_congr hspW i ▸ hsp') hin with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl ((hstm _ i).mpr ⟨h, hx⟩))
      · exact Or.inr (Or.inr (by rw [hbP]; exact h))
    · intro cs hcs i h hsp' hns hu hin
      obtain ⟨h, hx⟩ := (hstm _ i).mp h
      have hu : i ∉ (w.store r.entry.key.peer).unverified := fun h' => hu ((hunvM _ i).mpr ⟨h', hx⟩)
      exact ok.cands cs hcs i h (spacesOf_congr hspW i ▸ hsp') (fun hm => hns ((hsrv _ i).mpr ⟨hm, hx⟩)) hu hin
    · intro g' hg' i h
      obtain ⟨h1, h2⟩ := ok.gone g' hg' i h
      exact ⟨fun hm => h1 ((hsrv _ i).mp hm).1, by rw [hnext]; exact h2⟩
    · intro g' hg' i hb hns hst' hu
      obtain ⟨h, hx⟩ := (hstm _ i).mp hst'
      have hu : i ∉ (w.store r.entry.key.peer).unverified := fun h' => hu ((hunvM _ i).mpr ⟨h', hx⟩)
      exact ok.batch g' hg' i hb (fun hm => hns ((hsrv _ i).mpr ⟨hm, hx⟩)) h hu
  · intro r hr
    rw [hans] at hr
    refine (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => ((hsrv _ i).mp h).1) ?_ hspW
    intro i h h'
    exact (hstm _ i).mpr ⟨h', ((hsrv _ i).mp h).2⟩

/-- Every page record and request carries the gaps when it was sent, never above the world's. -/
structure GapsOk (w : HistoryWorld) : Prop where
  records : ∀ r ∈ w.answered, r.gaps ≤ w.gaps
  requests : ∀ q ∈ w.requests, q.2.2.2 ≤ w.gaps

/-- The chats after a gap in `peer`'s chat that drops `drop`. -/
def gapChat (peer : Nat) (drop : List Nat) (d : HChat) : HChat :=
  if d.peer == peer then { d with server := d.server.filter (!drop.contains ·) } else d

@[simp] theorem gapChat_peer (peer : Nat) (drop : List Nat) (d : HChat) : (gapChat peer drop d).peer = d.peer := by
  unfold gapChat; split <;> rfl

theorem newMsgChat_reconciles {w w' : HistoryWorld} {c : HChat} {peer id : Nat}
    (hc : w'.chats = w.chats.map (newMsgChat c peer id)) (q : Nat) : w'.reconciles q = w.reconciles q :=
  reconciles_of_map hc (fun d => by unfold newMsgChat; split <;> rfl) (fun d => by unfold newMsgChat; split <;> rfl) q

theorem delChat_reconciles {w w' : HistoryWorld} {peer id : Nat}
    (hc : w'.chats = w.chats.map (delChat peer id)) (q : Nat) : w'.reconciles q = w.reconciles q :=
  reconciles_of_map hc (fun d => by unfold delChat; split <;> rfl) (fun d => by unfold delChat; split <;> rfl) q

theorem gapChat_reconciles {w w' : HistoryWorld} {peer : Nat} {drop : List Nat}
    (hc : w'.chats = w.chats.map (gapChat peer drop)) (q : Nat) : w'.reconciles q = w.reconciles q :=
  reconciles_of_map hc (fun d => by unfold gapChat; split <;> rfl) (fun d => by unfold gapChat; split <;> rfl) q

/-- The store after a gap over `[lo, hi]`: the hole, and on a chat that does not confirm its stored ids there unverified. -/
def gapStore (s : HStore) (reconciles : Bool) (lo hi : Nat) : HStore := { s with holes := s.holes ++ [(lo, hi)], unverified := if reconciles then s.unverified else s.unverified ++ s.stored.filter fun i => lo ≤ i && i ≤ hi }

/-- A gap: the server drops ids in `[lo, hi]` the store does not hear of; the store gets a hole over it and, on a chat
that does not confirm, its stored ids there become unverified. Every record is from before it. -/
theorem HInv.gap {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) {peer lo hi' : Nat} {drop : List Nat}
    {c : HChat} (hc : w.chat? peer = some c) (hdrop : ∀ x ∈ drop, lo ≤ x ∧ x ≤ hi')
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.setStore peer (gapStore (w.store peer) c.reconciles lo hi')).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let g := gapChat peer drop
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, gapChat]; split <;> rfl
  have hg' : ∀ d, (gapChat peer drop d).peer = d.peer := hg
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = peer ∧ i ∈ drop) := by
    intro q i
    have hch : w'.chat? q = (w.chat? q).map g := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg']
    simp only [HistoryWorld.serverIds, hch]
    cases hcq : w.chat? q with
    | none => simp
    | some d =>
      have hdp := (chat?_mem hcq).2
      by_cases hq : q = peer
      · subst hq
        have : (d.peer == q) = true := by simp [hdp]
        simp [g, gapChat, this, List.mem_filter]
      · have : (d.peer == peer) = false := by simp; omega
        simp [g, gapChat, this, hq]
  have hst' : ∀ q, w'.store q = (w.setStore peer (gapStore (w.store peer) c.reconciles lo hi')).store q := by
    intro q; simp [HistoryWorld.store, hstores]
  have hstored : ∀ q, (w'.store q).stored = (w.store q).stored := by
    intro q; rw [hst', store_setStore]; split
    · rename_i h; subst h; simp [gapStore]
    · rfl
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i ∨ (q = peer ∧ lo ≤ i ∧ i ≤ hi') := by
    intro q i; rw [hst', store_setStore]; split
    · rename_i h; subst h; simp [HStore.hole, gapStore]
    · rename_i h; simp [h]
  have hunv : ∀ q i, i ∈ (w.store q).unverified → i ∈ (w'.store q).unverified := by
    intro q i h; rw [hst', store_setStore]; split
    · rename_i hq; subst hq; simp only [gapStore]; split <;> simp [h]
    · exact h
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst', store_setStore]; split
    · rename_i hq; subst hq; simp [gapStore]
    · rfl
  have hunvGap : c.reconciles = false → ∀ i ∈ (w.store peer).stored, lo ≤ i → i ≤ hi' →
      i ∈ (w'.store peer).unverified := by
    intro hr i h1 h2 h3; rw [hst', store_setStore_same]; simp only [gapStore, hr, Bool.false_eq_true, ite_false]
    simp [List.mem_filter, h1, h2, h3]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, gapChat]; split <;> rfl⟩
  have hsub : ∀ c' ∈ w'.chats, ∀ i ∈ c'.server, ∃ d ∈ w.chats, i ∈ d.server := by
    intro c' h i hi''
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat] at hi''
    split at hi''
    · exact ⟨d, hd, (List.mem_filter.mp hi'').1⟩
    · exact ⟨d, hd, hi''⟩
  refine { clearedOff := hi.clearedOff_of hclw (by omega) (fun q i h => Or.inl ((hsrv q i).mp h).1) (fun q b h => Or.inl (by rwa [hbP] at h)), nodup := hnd, nextPos := hnext ▸ hi.nextPos, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat]
    split
    · exact (hi.sorted d hd).filter _
    · exact hi.sorted d hd
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; exact hi.pos d hd i h'
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; rw [hnext]; exact hi.fresh d hd i h'
  · intro q i h; rw [hnext]; rw [hstored] at h; exact hi.storedFresh q i h
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    exact ⟨fun hm => h1 ((hsrv q i).mp hm).1, by rw [hstored]; exact h2, by rw [hnext]; exact h3⟩
  · intro c' h i hh hu hbh hclr
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstored, hpd]
    rw [hpd, hhole] at hh
    rw [hpd] at hu hbh hclr
    rw [hbP] at hbh
    have hu0 : i ∉ (w.store d.peer).unverified := fun h' => hu (hunv _ i h')
    have := hi.agrees d hd i (fun h' => hh (Or.inl h')) hu0 hbh (by clr)
    rw [← serverIds_of_mem hi.nodup hd] at this
    rw [← this]
    constructor
    · exact fun h' => h'.1
    · intro h'; refine ⟨h', fun ⟨hq, hx⟩ => hh (Or.inr ⟨hq, hdrop i hx⟩)⟩
  · intro c' h hr i hi'' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstored] at hi''
    rw [hpd]
    by_cases hx : d.peer = peer ∧ i ∈ drop
    · obtain ⟨hq, hx⟩ := hx
      have hdc : d = c := chat_unique hi.nodup hc hd hq
      subst hdc
      rw [hq]
      exact hunvGap (hrd ▸ hr) i (hq ▸ hi'') (hdrop i hx).1 (hdrop i hx).2
    · exact hunv _ i (hi.ghosts d hd (hrd ▸ hr) i hi'' (by
        rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns ⟨hm, hx⟩))
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · intro r hr
    rw [hans] at hr
    refine (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => ((hsrv _ i).mp h).1) ?_ hspW
    intro i _ h'
    rw [hstored]; exact h'

/-! ### The anchor (F-1): a channel that fell behind, other fills, its too-long answer -/

/-- One chat's anchor facts (the no-hidden-gap design: R1 and the owed ids' place), `c` the chat, `s` its store. -/
structure ChatOk (c : HChat) (s : HStore) (cl : Nat → Prop) : Prop where
  /-- R1: a server id at or below the anchor is stored or under a hole. -/
  r1 : ∀ i ∈ c.server, i ≤ s.anchor → i ∈ s.stored ∨ s.hole i
  /-- With an anchor, a server id above it is stored or owed. -/
  above : ∀ a, s.synced = some a → ∀ i ∈ c.server, a < i → i ∈ s.stored ∨ i ∈ s.behind
  /-- An owed server id is stored, under a hole, or above every stored id. -/
  owed : ∀ b ∈ s.behind, b ∈ c.server → b ∈ s.stored ∨ s.hole b ∨ ∀ j ∈ s.stored, j < b
  /-- Every server id above an owed one is stored or owed (an id made while the channel is behind is owed). -/
  aboveOwed : ∀ b ∈ s.behind, ∀ i ∈ c.server, b < i → i ∈ s.stored ∨ i ∈ s.behind
  /-- The anchor is never an owed server id not stored yet. -/
  anchorTop : ∀ a, s.synced = some a → a ∈ c.server → a ∈ s.behind → a ∈ s.stored
  /-- With an anchor, a stored id the server does not have is unverified or at most the anchor. -/
  ghosts : ∀ a, s.synced = some a → ∀ i ∈ s.stored, i ∉ c.server → i ∈ s.unverified ∨ i ≤ a ∨ cl i
  /-- A confirming chat's stored id the server does not have is under a hole or unverified (G's extras clause), and,
  without an anchor, below every owed id: its fills confirm such ids gone, until then they wait under a hole (the account
  reset's, a gap's), and in-order delivery of what is owed anchors above them. -/
  confGhosts : c.reconciles = true → ∀ i ∈ s.stored, i ∉ c.server → (¬ cl i ∨ i ∈ s.behind) →
    (s.hole i ∨ i ∈ s.unverified) ∧ (s.synced = none → ∀ b ∈ s.behind, i < b)
  /-- Every server id is a real one (the host's `Int32`s). -/
  top : ∀ i ∈ c.server, i ≤ topId

/-- What the anchors keep true, beside `HInv`: G (`HAgrees`) follows from the two (`hAgrees_of`). -/
structure AnchorOk (w : HistoryWorld) : Prop where
  chat : ∀ c ∈ w.chats, ChatOk c (w.store c.peer) (fun i => (c.peer, i) ∈ w.cleared)
  sorted : ∀ p, (w.store p).behind.Pairwise (· < ·)
  bound : ∀ p, ∀ b ∈ (w.store p).behind, b < w.nextId ∧ b ≤ topId
  synced : ∀ p, (w.store p).anchor < w.nextId
  unverified : ∀ p, ∀ i ∈ (w.store p).unverified, i ∈ (w.store p).stored
  /-- What each request's store proved when it went out is below the next id, and so is each answered page's. -/
  sent : ∀ q ∈ w.sentNewest, q.2 < w.nextId
  recNewest : ∀ r ∈ w.answered, r.newest < r.next
  /-- A page sent under the current gaps: every server id made after its answer is stored or owed. -/
  after : ∀ r ∈ w.answered, r.gaps = w.gaps → ∀ i ∈ w.serverIds r.entry.key.peer, r.next ≤ i →
    i ∈ (w.store r.entry.key.peer).stored ∨ i ∈ (w.store r.entry.key.peer).behind
  /-- A chat that does not confirm, without an anchor, finds every server id made after any page's answer stored or owed:
  in-order delivery and the channel's difference give it an anchor, and so does a too-long answer that leaves the server
  anything. (A confirming chat's page sent before a gap writes nothing, `staleCloseOk`; one sent since has `after`.) -/
  afterNone : ∀ r ∈ w.answered, w.reconciles r.entry.key.peer = false → (w.store r.entry.key.peer).synced = none →
    ∀ i ∈ w.serverIds r.entry.key.peer,
    r.next ≤ i → i ∈ (w.store r.entry.key.peer).stored ∨ i ∈ (w.store r.entry.key.peer).behind
  /-- Every thread's fill mark is below the next id (Task 3: what a thread's fill proves, `provenIn`, counts it). -/
  marks : ∀ p, ∀ e ∈ (w.store p).marks, e.2 < w.nextId

/-- A step that leaves the stores, the chats, the next id and the records' facts keeps `AnchorOk`. -/
theorem AnchorOk.keep {w w' : HistoryWorld} (h : AnchorOk w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hs : w'.stores = w.stores) (hsent : ∀ q ∈ w'.sentNewest, q.2 < w'.nextId)
    (hrec : ∀ r ∈ w'.answered, ∃ q ∈ w.answered, q.gaps = r.gaps ∧ q.next = r.next ∧ q.newest = r.newest ∧
      q.entry.key.peer = r.entry.key.peer)
    (hg : w'.gaps = w.gaps) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : AnchorOk w' := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  refine { chat := ?_, sorted := ?_, bound := ?_, synced := ?_, unverified := ?_, sent := hsent, recNewest := ?_,
           after := ?_, afterNone := ?_, marks := fun p e he => by rw [hst] at he; rw [hn]; exact h.marks p e he }
  · intro c hcm; rw [hc] at hcm; rw [hst, hclw]; exact h.chat c hcm
  · intro p; rw [hst]; exact h.sorted p
  · intro p b hb; rw [hst] at hb; rw [hn]; exact h.bound p b hb
  · intro p; rw [hst, hn]; exact h.synced p
  · intro p i hi; rw [hst] at hi ⊢; exact h.unverified p i hi
  · intro r hr
    obtain ⟨q, hq, _, hnx, hnw, _⟩ := hrec r hr
    rw [← hnx, ← hnw]; exact h.recNewest q hq
  · intro r hr hgr i hi hle
    obtain ⟨q, hq, hgq, hnx, _, hpq⟩ := hrec r hr
    rw [hsv, ← hpq] at hi; rw [hst, ← hpq]; rw [← hnx] at hle
    exact h.after q hq (by rw [hgq, hgr, hg]) i hi hle
  · intro r hr hrc hsy i hi hle
    obtain ⟨q, hq, _, hnx, _, hpq⟩ := hrec r hr
    rw [hsv, ← hpq] at hi; rw [hst, ← hpq]; rw [hst, ← hpq] at hsy; rw [← hnx] at hle
    rw [reconciles_congr hc, ← hpq] at hrc
    exact h.afterNone q hq hrc hsy i hi hle

theorem listMax_none : ∀ {l : List Nat}, listMax l = none → l = []
  | [], _ => rfl
  | _ :: _, h => by simp [listMax] at h

/-- A sorted list's highest id is among the too-long answer's newest messages. -/
theorem max_mem_newest {l : List Nat} (hs : l.Pairwise (· < ·)) {t : Nat} (ht : listMax l = some t) :
    t ∈ l.reverse.take hCount := by
  have hne : l ≠ [] := by rintro rfl; simp [listMax] at ht
  obtain ⟨l', x, rfl⟩ : ∃ l' x, l = l' ++ [x] :=
    ⟨l.dropLast, l.getLast hne, (List.dropLast_concat_getLast hne).symm⟩
  have hx : ∀ a ∈ l', a < x := fun a ha => (List.pairwise_append.mp hs).2.2 a ha x (by simp)
  have h1 := listMax_mem ht
  have h2 := listMax_ge ht x (by simp)
  have htx : t = x := by
    rcases List.mem_append.mp h1 with h | h
    · have := hx t h; omega
    · simpa using h
  subst htx
  simp [hCount]

/-- The too-long answer's hole covers every id the channel still owed that the server still has, but its top, which
the answer's newest messages hold: each is above the anchor (`SyncOk`), a real id, and at most the server's top. -/
theorem tooLong_covers {s : HStore} {S : List Nat} (hsorted : S.Pairwise (· < ·))
    {b : Nat} (hb : s.synced.getD 0 < b ∧ b ≤ topId) (hbS : b ∈ S) :
    b ∈ S.reverse.take hCount ∨ ∃ h ∈ (tooLongHole s.synced S).toList, h.1 ≤ b ∧ b ≤ h.2 := by
  obtain ⟨hlo, htop⟩ := hb
  cases ht : listMax S with
  | none => rw [listMax_none ht] at hbS; simp at hbS
  | some t =>
    have hbt := listMax_ge ht b hbS
    by_cases heq : b = t
    · subst heq; exact Or.inl (max_mem_newest hsorted ht)
    · right
      have hlob : (s.synced.map (· + 1)).getD 1 ≤ b := by
        cases hsy : s.synced with
        | none => simp [hsy] at hlo; simp; omega
        | some k => simp [hsy] at hlo; simp; omega
      have hh : tooLongHole s.synced S = some ((s.synced.map (· + 1)).getD 1, min (t - 1) topId) := by
        unfold tooLongHole
        simp only [ht, Option.map_some, Option.getD_some]
        split
        · rfl
        · omega
      refine ⟨((s.synced.map (· + 1)).getD 1, min (t - 1) topId), by rw [hh]; simp, hlob, ?_⟩
      show b ≤ min (t - 1) topId
      omega

/-- The chats after a message the store does not hear of (`c`, its chat): the server gains the fresh id. -/
theorem HInv.missed {w w' : HistoryWorld} (hi : HInv w) {peer : Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1)
    (hstores : w'.stores = (w.setStore peer { w.store peer with behind := (w.store peer).behind ++ [w.nextId] }).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let g := newMsgChat c peer w.nextId
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, newMsgChat]; split <;> rfl
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∨ (q = peer ∧ i = w.nextId) := by
    intro q i
    have hg' : ∀ d, (newMsgChat c peer w.nextId d).peer = d.peer := hg
    have hch : w'.chat? q = (w.chat? q).map g := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg']
    simp only [HistoryWorld.serverIds, hch]
    by_cases hq : q = peer
    · subst hq; rw [hc]; simp [g, newMsgChat, hcp]
    · cases hcq : w.chat? q with
      | none => simp [hq]
      | some d =>
        have hdp := (chat?_mem hcq).2
        have : (d.peer == peer) = false := by simp; omega
        simp [g, newMsgChat, this, hq]
  have hst : ∀ q, w'.store q = if q = peer then { s with behind := s.behind ++ [w.nextId] } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with behind := (w.store peer).behind ++ [w.nextId] }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hstm : ∀ q, (w'.store q).stored = (w.store q).stored := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hunv : ∀ q, (w'.store q).unverified = (w.store q).unverified := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hbm : ∀ q i, i ∈ (w'.store q).behind ↔ i ∈ (w.store q).behind ∨ (q = peer ∧ i = w.nextId) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s]
    · simp [hq]
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, newMsgChat]; split <;> rfl⟩
  refine { clearedOff := hi.clearedOff_of hclw (by omega) (fun q i h => ((hsrv q i).mp h).imp id fun h => Nat.le_of_eq h.2.symm) (fun q b h => ((hbm q b).mp h).imp id fun h => Nat.le_of_eq h.2.symm), nodup := hnd, nextPos := by omega, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat]
    split
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      refine List.pairwise_append.mpr ⟨hi.sorted d hd, by simp, ?_⟩
      intro a ha b hb; simp at hb; subst hb; exact hi.fresh d hd a ha
    · exact hi.sorted d hd
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · exact hi.pos d hd i h'
      · simp at h'; subst h'; exact hi.nextPos
    · exact hi.pos d hd i hi'
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    rw [hnext]
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · have := hi.fresh d hd i h'; omega
      · simp at h'; omega
    · have := hi.fresh d hd i hi'; omega
  · intro q i h
    rw [hnext]; rw [hstm] at h
    have := hi.storedFresh q i h; omega
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨fun hm => ?_, by rw [hstm]; exact h2, by rw [hnext]; omega⟩
    rcases (hsrv q i).mp hm with hm | ⟨_, rfl⟩
    · exact h1 hm
    · omega
  · intro c' h i hh hu hbh hclr
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstm, hpd]
    rw [hpd] at hh hu hbh hclr
    rw [hhole] at hh; rw [hunv] at hu
    have hnew : ¬ (d.peer = peer ∧ i = w.nextId) := fun hx => hbh ((hbm _ i).mpr (Or.inr hx))
    have := hi.agrees d hd i hh hu (fun h' => hbh ((hbm _ i).mpr (Or.inl h'))) (by clr)
    rw [← serverIds_of_mem hi.nodup hd] at this
    constructor
    · rintro (h' | h')
      · exact this.mp h'
      · exact absurd h' hnew
    · intro h'; exact Or.inl (this.mpr h')
  · intro c' h hr i hi' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstm] at hi'
    rw [hpd, hunv]
    exact hi.ghosts d hd (hrd ▸ hr) i hi' (by rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns (Or.inl hm))
  · intro r hr hgr hk
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr (by known)
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h
      rcases ok.ids i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
    · intro h1 h2 i h hsp' hin
      rw [hstm]
      rcases (hsrv _ i).mp h with h | h
      · rcases ok.window h1 h2 i h (spacesOf_congr hspW i ▸ hsp') hin with h | h | h
        · exact Or.inl h
        · exact Or.inr (Or.inl h)
        · exact Or.inr (Or.inr ((hbm _ i).mpr (Or.inl h)))
      · exact Or.inr (Or.inr ((hbm _ i).mpr (Or.inr h)))
    · intro cs hcs i h hsp' hns hu hin
      rw [hstm] at h; rw [hunv] at hu
      exact ok.cands cs hcs i h (spacesOf_congr hspW i ▸ hsp') (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) hu hin
    · intro g' hg' i h
      obtain ⟨h1, h2⟩ := ok.gone g' hg' i h
      refine ⟨fun hm => ?_, by rw [hnext]; omega⟩
      rcases (hsrv _ i).mp hm with hm | ⟨_, rfl⟩
      · exact h1 hm
      · omega
    · intro g' hg' i hb hns hst' hu
      rw [hstm] at hst'; rw [hunv] at hu
      exact ok.batch g' hg' i hb (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) hst' hu
    · intro f hf i h
      rcases ok.found f hf i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
  · intro r hr
    rw [hans] at hr
    have ok := hi.stale r hr
    refine ok.mono (by rw [hnext]; omega) (fun i h hlt => ?_) (fun i _ h => by rw [hstm]; exact h) hspW
    rcases (hsrv _ i).mp h with h | ⟨_, rfl⟩
    · exact h
    · have := ok.next; omega

/-- Another fill (a thread's, the pinned list's, a reply target's) stores a server message. -/
theorem HInv.foreignWrite {w w' : HistoryWorld} (hi : HInv w) {peer id : Nat} (hid : id ∈ w.serverIds peer)
    (hstores : w'.stores = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [id] }).stores)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  let s := w.store peer
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hst : ∀ q, w'.store q = if q = peer then { s with stored := s.stored ++ [id] } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [id] }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hstm : ∀ q i, i ∈ (w'.store q).stored ↔ i ∈ (w.store q).stored ∨ (q = peer ∧ i = id) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s]
    · simp [hq]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hunv : ∀ q, (w'.store q).unverified = (w.store q).unverified := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  -- the id it writes is on the server
  have hon : ∀ q i, (q = peer ∧ i = id) → i ∈ w.serverIds q := by rintro q i ⟨rfl, rfl⟩; exact hid
  refine { clearedOff := hi.clearedOff_same hclw hchats hnext (fun p b h => by rwa [hbP] at h), nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases (hstm q i).mp h with h | h
    · exact hi.storedFresh q i h
    · exact ((hi.serverIds q).2 i (hon q i h)).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases (hstm q i).mp hm with hm | hm
    · exact h2 hm
    · exact h1 (hon q i hm)
  · intro c hc i hh hu hbh hclr
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hhole] at hh; rw [hunv] at hu; rw [hbP] at hbh
    have := hi.agrees c hc i hh hu hbh (by clr)
    rw [hstm]
    constructor
    · intro h'; exact Or.inl (this.mp h')
    · rintro (h' | h')
      · exact this.mpr h'
      · rw [← hcs]; exact hon _ i h'
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hunv]
    rcases (hstm _ i).mp hs with hs | hs
    · exact hi.ghosts c hc hr i hs hns
    · exact absurd (by rw [← hcs]; exact hon _ i hs) hns
  · intro r hr hgr hk
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr (by known)
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact ok.ids i h
    · intro h1 h2 i h hsp' hin
      rw [hsv] at h; rw [hbP]
      rcases ok.window h1 h2 i h (spacesOf_congr hspW i ▸ hsp') hin with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl ((hstm _ i).mpr (Or.inl h)))
      · exact Or.inr (Or.inr h)
    · intro cs hcs i h hsp' hns hu hin
      rw [hsv] at hns; rw [hunv] at hu
      rcases (hstm _ i).mp h with h | h
      · exact ok.cands cs hcs i h (spacesOf_congr hspW i ▸ hsp') hns hu hin
      · exact absurd (hon _ i h) hns
    · intro g hg i h; rw [hsv, hnext]; exact ok.gone g hg i h
    · intro g hg i hb hns hs hu
      rw [hsv] at hns; rw [hunv] at hu
      rcases (hstm _ i).mp hs with h | h
      · exact ok.batch g hg i hb hns h hu
      · exact absurd (hon _ i h) hns
    · intro f hf i h; rw [hsv, hdel]; exact ok.found f hf i h
  · intro r hr
    rw [hans] at hr
    exact (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h)
      (fun i _ h => (hstm _ i).mpr (Or.inl h)) hspW

/-- A channel's too-long answer (F-1): the server dropped `drop` meanwhile; the store gets the newest messages, the
hole from just above its anchor to just below the server's top, every stored message unverified, and owes nothing.
Every id it owed that the server still has is under the hole or among the newest (`tooLong_covers`), so the store
agrees. Every record is from before it. -/
theorem HInv.tooLong0 {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer : Nat}
    {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.setStore peer (tooLongClosed0 (w.store peer) (c.server.filter (!drop.contains ·)))).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  subst hcp
  let S := c.server.filter (!drop.contains ·)
  let s := w.store c.peer
  have hg : ∀ d, (gapChat c.peer drop d).peer = d.peer := fun d => by simp only [gapChat]; split <;> rfl
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = c.peer ∧ i ∈ drop) := by
    intro q i
    have hch : w'.chat? q = (w.chat? q).map (gapChat c.peer drop) := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg]
    simp only [HistoryWorld.serverIds, hch]
    cases hcq : w.chat? q with
    | none => simp
    | some d =>
      have hdp := (chat?_mem hcq).2
      by_cases hq : q = c.peer
      · subst hq
        have : (d.peer == c.peer) = true := by simp [hdp]
        simp [gapChat, this, List.mem_filter]
      · have : (d.peer == c.peer) = false := by simp; omega
        simp [gapChat, this, hq]
  have hcs : w.serverIds c.peer = c.server := serverIds_of_mem hi.nodup hcm
  have hst' : ∀ q, w'.store q = (w.setStore c.peer (tooLongClosed0 s S)).store q := by
    intro q; simp [HistoryWorld.store, hstores, s, S]
  have hother : ∀ q, q ≠ c.peer → w'.store q = w.store q := fun q h => by
    rw [hst', store_setStore_other _ _ h]
  have hself : w'.store c.peer = tooLongClosed0 s S := by rw [hst', store_setStore_same]
  have hSsub : ∀ i ∈ S, i ∈ c.server ∧ i ∉ drop := fun i h => by
    simp only [S, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at h; exact h
  have hnewS : ∀ i ∈ S.reverse.take hCount, i ∈ S := fun i h => List.mem_reverse.mp (List.mem_of_mem_take h)
  have hstP : ∀ i, i ∈ (w'.store c.peer).stored ↔ i ∈ s.stored ∨ (i ∈ S.reverse.take hCount ∧ i ∉ s.stored) := by
    intro i; rw [hself]; simp [tooLongClosed0, List.mem_filter]
  have hunvP : ∀ i, i ∈ (w'.store c.peer).unverified ↔ i ∈ s.unverified ∨ i ∈ s.stored := by
    intro i; rw [hself]; simp [tooLongClosed0]
  have hholeP : ∀ i, (w'.store c.peer).hole i ↔
      s.hole i ∨ ∃ h ∈ (tooLongHole s.synced S).toList, h.1 ≤ i ∧ i ≤ h.2 := by
    intro i; rw [hself]; simp only [tooLongClosed0, HStore.hole, List.mem_append]
    constructor
    · rintro ⟨h, hm | hm, h1⟩
      · exact Or.inl ⟨h, hm, h1⟩
      · exact Or.inr ⟨h, hm, h1⟩
    · rintro (⟨h, hm, h1⟩ | ⟨h, hm, h1⟩)
      · exact ⟨h, Or.inl hm, h1⟩
      · exact ⟨h, Or.inr hm, h1⟩
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → i ∈ (w.store q).stored ∨ (q = c.peer ∧ i ∈ S) := by
    intro q i h
    by_cases hq : q = c.peer
    · subst hq; rcases (hstP i).mp h with h | ⟨h, _⟩
      · exact Or.inl h
      · exact Or.inr ⟨rfl, hnewS i h⟩
    · rw [hother q hq] at h; exact Or.inl h
  have hgrow : ∀ q i, i ∈ (w.store q).stored → i ∈ (w'.store q).stored := by
    intro q i h
    by_cases hq : q = c.peer
    · subst hq; exact (hstP i).mpr (Or.inl h)
    · rw [hother q hq]; exact h
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [gapChat]; split <;> rfl⟩
  have hsub : ∀ c' ∈ w'.chats, ∀ i ∈ c'.server, ∃ d ∈ w.chats, i ∈ d.server := by
    intro c' h i hi''
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat] at hi''
    split at hi''
    · exact ⟨d, hd, (List.mem_filter.mp hi'').1⟩
    · exact ⟨d, hd, hi''⟩
  have hSon : ∀ i ∈ S, i ∈ w.serverIds c.peer := fun i h => by rw [hcs]; exact (hSsub i h).1
  refine { clearedOff := hi.clearedOff_of hclw (by omega) (fun q i h => Or.inl ((hsrv q i).mp h).1) (fun q b hb => by by_cases h : q = c.peer <;> first | (subst h; rw [hself] at hb; simp [tooLongClosed0] at hb) | (left; rwa [hst', store_setStore_other _ _ h] at hb)), nodup := hnd, nextPos := hnext ▸ hi.nextPos, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat]
    split
    · exact (hi.sorted d hd).filter _
    · exact hi.sorted d hd
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; exact hi.pos d hd i h'
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; rw [hnext]; exact hi.fresh d hd i h'
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with h | ⟨_, h'⟩
    · exact hi.storedFresh _ i h
    · exact ((hi.serverIds _).2 i (hSon i h')).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨fun hm => h1 ((hsrv q i).mp hm).1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with hm | ⟨hq, hm⟩
    · exact h2 hm
    · rw [hq] at h1; exact h1 (hSon i hm)
  · intro c' h i hh hu hbh hclr
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd]
    rw [hpd] at hh hu hbh hclr
    by_cases hq : d.peer = c.peer
    · have hdc : d = c := chat_unique hi.nodup hc hd hq
      subst hdc
      rw [hholeP] at hh; rw [hunvP] at hu
      have hns : i ∉ s.stored := fun h' => hu (Or.inr h')
      have hnu : i ∉ s.unverified := fun h' => hu (Or.inl h')
      rw [hstP]
      constructor
      · rintro ⟨hic, hid⟩
        have hiS : i ∈ S := by
          simp only [S, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
          exact ⟨by rw [← hcs]; exact hic, fun h' => hid ⟨rfl, h'⟩⟩
        by_cases hb : i ∈ s.behind
        · by_cases hlt : s.synced.getD 0 < i
          · rcases tooLong_covers ((hi.sorted d hd).filter _) ⟨hlt, (hao.bound d.peer i hb).2⟩ hiS with h' | h'
            · exact Or.inr ⟨h', hns⟩
            · exact absurd (Or.inr h') hh
          · -- An owed id at or below the anchor (a fill to the top passed it) is stored or holed already (R1).
            rcases (hao.chat d hd).r1 i (by rw [← hcs]; exact hic) (Nat.le_of_not_lt hlt) with h' | h'
            · exact absurd h' hns
            · exact absurd (Or.inl h') hh
        · have := hi.agrees d hd i (fun h' => hh (Or.inl h')) hnu hb (by clr)
          rw [← hcs] at this
          exact absurd (this.mp hic) hns
      · rintro (h' | ⟨h', _⟩)
        · exact absurd h' hns
        · have := hnewS i h'
          exact ⟨hSon i this, fun ⟨_, hx⟩ => (hSsub i this).2 hx⟩
    · rw [hother _ hq] at hh hu hbh ⊢
      have := hi.agrees d hd i hh hu hbh (by clr)
      rw [← serverIds_of_mem hi.nodup hd] at this
      rw [← this]
      exact ⟨fun h' => h'.1, fun h' => ⟨h', fun ⟨hq', _⟩ => hq hq'⟩⟩
  · intro c' h hr i hi'' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd]
    rw [hpd] at hi''
    by_cases hq : d.peer = c.peer
    · rw [hq] at hi'' hns ⊢
      rw [hunvP]
      rcases (hstP i).mp hi'' with h' | ⟨h', _⟩
      · exact Or.inr h'
      · have := hnewS i h'
        exact absurd ⟨hSon i this, fun ⟨_, hx⟩ => (hSsub i this).2 hx⟩ hns
    · rw [hother _ hq] at hi'' ⊢
      exact hi.ghosts d hd (hrd ▸ hr) i hi'' (by
        rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns ⟨hm, fun ⟨hq', _⟩ => hq hq'⟩)
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · intro r hr
    rw [hans] at hr
    exact (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => ((hsrv _ i).mp h).1)
      (fun i _ h' => hgrow _ i h') hspW

/-! ### A gap in R4's shape -/

theorem gapped_eq (s : HStore) (lo hi next : Nat) :
    ∃ h a b, s.gapped lo hi next = { s with holes := h, synced := a, behind := b } := by
  unfold HStore.gapped; split
  · split
    · exact ⟨_, s.synced, s.behind, rfl⟩
    · exact ⟨_, _, _, rfl⟩
  · exact ⟨_, s.synced, s.behind, rfl⟩

@[simp] theorem gapped_stored (s : HStore) (lo hi next : Nat) : (s.gapped lo hi next).stored = s.stored := by
  obtain ⟨h, a, b, e⟩ := gapped_eq s lo hi next; rw [e]
@[simp] theorem gapped_unverified (s : HStore) (lo hi next : Nat) :
    (s.gapped lo hi next).unverified = s.unverified := by
  obtain ⟨h, a, b, e⟩ := gapped_eq s lo hi next; rw [e]

/-- A gap keeps every hole and holes `[lo, hi]`. -/
theorem gapped_hole {s : HStore} {lo hi next i : Nat} (h : s.hole i ∨ (lo ≤ i ∧ i ≤ hi)) :
    (s.gapped lo hi next).hole i := by
  simp only [HStore.hole] at h ⊢
  unfold HStore.gapped
  split
  · split
    · rcases h with ⟨x, hx, h1⟩ | h
      · exact ⟨x, List.mem_append_left _ hx, h1⟩
      · exact ⟨(lo, hi), List.mem_append_right _ (by simp), h⟩
    · rcases h with ⟨x, hx, h1⟩ | h
      · exact ⟨x, List.mem_append_left _ hx, h1⟩
      · exact ⟨_, List.mem_append_right _ (List.mem_singleton_self _), by simp; omega, h.2⟩
  · rcases h with ⟨x, hx, h1⟩ | h
    · exact ⟨x, List.mem_append_left _ hx, h1⟩
    · exact ⟨(lo, hi), List.mem_append_right _ (by simp), h⟩

theorem gapped_behind_sub {s : HStore} {lo hi next b : Nat} (h : b ∈ (s.gapped lo hi next).behind) : b ∈ s.behind := by
  unfold HStore.gapped at h
  split at h
  · split at h
    · exact h
    · exact (List.mem_filter.mp h).1
  · exact h

/-- An owed id a gap drops lies under its hole or at or below the old anchor. -/
theorem gapped_dropped {s : HStore} {lo hi next b : Nat} (hb : b ∈ s.behind) (hn : b ∉ (s.gapped lo hi next).behind) :
    (s.gapped lo hi next).hole b ∨ b ≤ s.anchor := by
  cases ha : s.synced with
  | none =>
    have e : s.gapped lo hi next = { s with holes := s.holes ++ [(lo, hi)] } := by simp [HStore.gapped, ha]
    rw [e] at hn; exact absurd hb hn
  | some a =>
    by_cases hle' : hi ≤ a
    · have e : s.gapped lo hi next = { s with holes := s.holes ++ [(lo, hi)] } := by simp [HStore.gapped, ha, hle']
      rw [e] at hn; exact absurd hb hn
    · have e : s.gapped lo hi next = { s with holes := s.holes ++ [(min lo (a + 1), hi)], synced := some (max a (min hi (next - 1))), behind := s.behind.filter (max a (min hi (next - 1)) < ·) } := by
        simp [HStore.gapped, ha, hle']
      rw [e] at hn ⊢
      simp only [List.mem_filter, decide_eq_true_eq, not_and, Nat.not_lt] at hn
      have hle := hn hb
      by_cases hab : a < b
      · left; simp only [HStore.hole]
        exact ⟨(min lo (a + 1), hi), List.mem_append_right _ (List.mem_singleton_self _), by simp; omega, by omega⟩
      · right; simp only [HStore.anchor, ha, Option.getD_some]; omega

/-! ### In-order delivery's agreement (R3) -/

theorem hole_raised (s : HStore) (i : Nat) : s.raised.hole i ↔ s.hole i := by simp [HStore.hole]

/-- A new message delivered in order (R3; the channel owes nothing): the chat's server and store gain it, the store's
holes as in-order delivery leaves them. Over M5's new message (`HInv.newMessage`), the store holds the same ids, and
the delivery's agreement is `match_inOrder`'s. -/
theorem HInv.newInOrder {w w' : HistoryWorld} (hi : HInv w) (hao : AnchorOk w) {peer : Nat} {c : HChat}
    (hc : w.chat? peer = some c) (hbe : (w.store peer).behind = [])
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1)
    (hstores : w'.stores = (w.writeStore peer ((w.store peer).deliverInOrder [w.nextId])).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let x := w.nextId
  let W0 : HistoryWorld := { w' with stores := (w.setStore peer { s with stored := s.stored ++ [x], synced := none }).stores }
  have h0 : HInv W0 := hi.newMessage hc hchats hnext rfl hdel hgaps hans hspW
  have hst : ∀ q, w'.store q = if q = peer then (s.deliverInOrder [x]).raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer (s.deliverInOrder [x]).raised).stores := hstores
    have : w'.store q = (w.setStore peer (s.deliverInOrder [x]).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hst0 : ∀ q, W0.store q = if q = peer then { s with stored := s.stored ++ [x], synced := none } else w.store q :=
    fun q => store_setStore w peer q _
  have hdst : ∀ i, i ∈ (s.deliverInOrder [x]).stored ↔ i ∈ s.stored ∨ i = x := fun i => by
    rw [deliverInOrder_stored]; simp
  refine h0.reshape rfl rfl rfl rfl rfl (fun q i h => ?_) (fun q i h => ?_) (fun q => ?_) (fun q i h => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; rw [hst0]; split at hb <;> rename_i hq <;> simp only [hq, ite_true, ite_false] at hb ⊢ <;> simpa using hb)
  · rw [hst0] at h; rw [hst]
    by_cases hq : q = peer
    · simp only [hq, ite_true] at h ⊢; rw [raised_stored, hdst]
      simpa using h
    · simp only [hq, ite_false] at h ⊢; exact h
  · rw [hst] at h; rw [hst0]
    by_cases hq : q = peer
    · simp only [hq, ite_true] at h ⊢; rw [raised_stored, hdst] at h
      left; simpa using h
    · simp only [hq, ite_false] at h ⊢; exact Or.inl h
  · rw [hst, hst0]
    by_cases hq : q = peer
    · simp only [hq, ite_true]; simp
    · simp only [hq, ite_false]
  · rw [hst0] at h
    by_cases hq : q = peer
    · simp only [hq, ite_true] at h; simp [s, hbe] at h
    · rw [hst]; simp only [hq, ite_false] at h ⊢; exact Or.inl h
  · intro c' hc' i hh hu hb hclr
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      subst hdp
      have hsrv : (newMsgChat d d.peer x d).server = d.server ++ [x] := by simp [newMsgChat]
      have hpeer : (newMsgChat d d.peer x d).peer = d.peer := by simp [newMsgChat]
      rw [hpeer, hst] at hh hu ⊢
      rw [hpeer] at hclr
      simp only [ite_true] at hh hu ⊢
      rw [hsrv]
      rw [raised_unverified, deliverInOrder_unverified] at hu
      rw [raised_stored]
      refine match_inOrder (B := s.behind) (R := []) (S := d.server) (ex := fun i => (d.peer, i) ∈ w.cleared) (fun i hh' hu' hb' hx => hi.agrees d hd i hh' hu' hb' hx)
        (fun i h => List.mem_append_left _ h) (fun i h => by simp at h; simpa using h) (fun i h => by simp at h; simp [h])
        (fun b hb' _ => by simp [s, hbe] at hb') (fun b hb' _ _ => by simp [s, hbe] at hb')
        (fun a ha i hiS hlt => ?_) (fun hi' hhi i hiS hlt => ?_)
        (fun a ha i hst' hns => (hao.chat d hd).ghosts a ha i hst' (fun h' => hns (List.mem_append_left _ h'))) i
        (by rw [← hole_raised]; exact hh) hu (by simp) (by clr)
      · rcases List.mem_append.mp hiS with h' | h'
        · rcases (hao.chat d hd).above a ha i h' hlt with h'' | h''
          · exact Or.inl h''
          · exact Or.inr (Or.inl h'')
        · simp at h'; exact Or.inr (Or.inr (by simp [h']))
      · simp [listMax] at hhi; subst hhi
        rcases List.mem_append.mp hiS with h' | h'
        · exact absurd (hi.fresh d hd i h') (by omega)
        · simp at h'; omega
    · have hsrv : newMsgChat c peer x d = d := by simp [newMsgChat, hdp]
      rw [hsrv] at hh hu hb hclr ⊢
      rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      exact hi.agrees d hd i hh hu hb (by clr)

/-- The channel's difference delivers the lowest ids it owes, `P`, as one batch (R3; a page, Postbox's `.InOrder` of
the replay's merged adds): stored when the server still has them, the store's holes as in-order delivery leaves them,
the rest `R` still owed. -/
theorem HInv.deliverOwed {w w' : HistoryWorld} (hi : HInv w) (hao : AnchorOk w) {peer : Nat} {c : HChat}
    (hc : w.chat? peer = some c) {P R : List Nat} (hbr : (w.store peer).behind = P ++ R)
    (hstores : w'.stores = (w.writeStore peer (({ w.store peer with behind := R } : HStore).deliverInOrder
      (P.filter c.server.contains))).stores)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let xs := P.filter c.server.contains
  let t : HStore := { s with behind := R }
  have hcs : w.serverIds peer = c.server := by rw [← hcp]; exact serverIds_of_mem hi.nodup hcm
  have hst : ∀ q, w'.store q = if q = peer then (t.deliverInOrder xs).raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer (t.deliverInOrder xs).raised).stores := hstores
    have : w'.store q = (w.setStore peer (t.deliverInOrder xs).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hxs : ∀ i, i ∈ xs ↔ i ∈ P ∧ i ∈ c.server := fun i => by simp [xs]
  have hsb : ∀ i, i ∈ s.behind ↔ i ∈ P ∨ i ∈ R := fun i => by
    show i ∈ (w.store peer).behind ↔ _
    rw [hbr]; simp
  have hdst : ∀ i, i ∈ (t.deliverInOrder xs).stored ↔ i ∈ s.stored ∨ i ∈ xs := fun i => by
    rw [deliverInOrder_stored]
  refine hi.reshape hchats hnext hdel hgaps hans (fun q i h => ?_) (fun q i h => ?_) (fun q => ?_) (fun q i h => ?_) ?_ hspW (hbsub := fun q b hb => by rw [hst] at hb; split at hb <;> first | exact hb | (rename_i hq; subst hq; simp only [raised_behind, deliverInOrder_behind] at hb; exact (hsb b).mpr (Or.inr hb)))
  · rw [hst]; by_cases hq : q = peer
    · simp only [hq, ite_true] at h ⊢; rw [raised_stored, hdst]; exact Or.inl h
    · simp only [hq, ite_false]; exact h
  · rw [hst] at h; by_cases hq : q = peer
    · simp only [hq, ite_true] at h ⊢; rw [raised_stored, hdst] at h
      rcases h with h | h
      · exact Or.inl h
      · right; rw [hcs]; exact ((hxs i).mp h).2
    · simp only [hq, ite_false] at h; exact Or.inl h
  · rw [hst]; by_cases hq : q = peer
    · subst hq; simp [t, s]
    · simp only [hq, ite_false]
  · rw [hst]; by_cases hq : q = peer
    · subst hq; simp only [ite_true]
      rcases (hsb i).mp h with he | hr
      · right
        by_cases hon : i ∈ c.server
        · left; rw [raised_stored, hdst]; exact Or.inr ((hxs i).mpr ⟨he, hon⟩)
        · right; rw [hcs]; exact hon
      · left; rw [raised_behind, deliverInOrder_behind]; exact hr
    · simp only [hq, ite_false]; exact Or.inl h
  · intro d hd i hh hu hb hclr
    rw [hchats] at hd
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      subst hdp
      rw [hst] at hh hu hb ⊢
      simp only [ite_true] at hh hu hb ⊢
      rw [raised_unverified, deliverInOrder_unverified] at hu
      rw [raised_behind, deliverInOrder_behind] at hb
      rw [raised_stored]
      refine match_inOrder (t := t) (B := s.behind) (R := R) (S := d.server) (S' := d.server)
        (ex := fun i => (d.peer, i) ∈ w.cleared) (fun i hh' hu' hb' hx => hi.agrees d hd i hh' hu' hb' hx) (fun i h => h) (fun i h => Or.inl h)
        (fun i h => ((hxs i).mp h).2) (fun b' hb' hon => ?_) (fun b' hb' hns hst' => ?_)
        (fun a ha i hiS hlt => ?_) (fun hi' hhi i hiS hlt => ?_)
        (fun a ha i hst' hns => (hao.chat d hd).ghosts a ha i hst' hns) i
        (by rw [← hole_raised]; exact hh) hu hb (by clr)
      · rcases (hsb b').mp hb' with he | hr
        · exact Or.inl ((hxs b').mpr ⟨he, hon⟩)
        · exact Or.inr hr
      · cases hr : d.reconciles
        · exact Or.inl (hi.ghosts d hd hr b' hst' hns)
        · exact ((hao.chat d hd).confGhosts hr b' hst' hns (Or.inr hb')).1.symm
      · exact ((hao.chat d hd).above a ha i hiS hlt).imp id Or.inl
      · have hhm : hi' ∈ P := ((hxs hi').mp (listMax_mem hhi)).1
        exact (hao.chat d hd).aboveOwed hi' ((hsb hi').mpr (Or.inl hhm)) i hiS hlt
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      exact hi.agrees d hd i hh hu hb (by clr)

/-- `reshape` after a gap: no record is current (every one was sent before it), so the owed ids may go. -/
theorem HInv.reshapeStale {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps) (ha : w'.answered = w.answered)
    (hstored : ∀ p i, i ∈ (w'.store p).stored ↔ i ∈ (w.store p).stored)
    (hunv : ∀ p, (w'.store p).unverified = (w.store p).unverified)
    (hnorec : ∀ r ∈ w.answered, r.gaps ≠ w.gaps) (hmatch : HMatch w') (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp)
    (hbsub : ∀ p b, b ∈ (w'.store p).behind → b ∈ (w.store p).behind) : HInv w' := by
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  have hstale : ∀ r, StaleOk w r → StaleOk w' r := fun r h =>
    { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next
      window := fun h1 h2 i hi' hsp' hlt hin => by
        rw [hsv] at hi'; rw [hstored]; exact h.window h1 h2 i hi' (spacesOf_congr hspW i ▸ hsp') hlt hin }
  exact { clearedOff := hi.clearedOff_same hclw hc hn hbsub, nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos,
          fresh := by rw [hc, hn]; exact hi.fresh,
          storedFresh := fun p i h => by rw [hstored] at h; rw [hn]; exact hi.storedFresh p i h,
          deletedOff := fun p i h => by rw [hd] at h; rw [hsv, hstored, hn]; exact hi.deletedOff p i h,
          agrees := hmatch,
          ghosts := fun c hcm hr i h1 h2 => by
            rw [hc] at hcm; rw [hstored] at h1; rw [hunv]; exact hi.ghosts c hcm hr i h1 h2,
          records := fun r hr hgr => by rw [ha] at hr; rw [hg] at hgr; exact absurd hgr (hnorec r hr)
          stale := fun r hr => by rw [ha] at hr; exact hstale r (hi.stale r hr) }

/-- A gap in R4's shape: M5's gap (`HInv.gap`, the server drops ids the store does not hear of, a hole over them),
with the hole from just above the anchor and the owed ids it passes dropped. A dropped owed id is under the gap's hole,
at or below the old anchor (stored or holed: R1), or off the server (stored only as a channel's unverified ghost). -/
theorem HInv.gapR4 {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer lo hi' : Nat}
    {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c) (hdrop : ∀ x ∈ drop, lo ≤ x ∧ x ≤ hi')
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (({ w.store peer with
      unverified := (gapStore (w.store peer) c.reconciles lo hi').unverified } : HStore).gapped lo hi' w.nextId)).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered) (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let u : HStore := { s with unverified := (gapStore s c.reconciles lo hi').unverified }
  let W0 : HistoryWorld := { w' with stores := (w.setStore peer (gapStore s c.reconciles lo hi')).stores }
  have h0 : HInv W0 := hi.gap hgo hc hdrop hchats hnext rfl hdel hgaps hans hspW
  have hst : ∀ q, w'.store q = if q = peer then (u.gapped lo hi' w.nextId).raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer (u.gapped lo hi' w.nextId).raised).stores := hstores
    have : w'.store q = (w.setStore peer (u.gapped lo hi' w.nextId).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hst0 : ∀ q, W0.store q = if q = peer then gapStore s c.reconciles lo hi' else w.store q :=
    fun q => store_setStore w peer q _
  refine h0.reshapeStale rfl rfl rfl rfl rfl (fun q i => ?_) (fun q => ?_) (fun r hr hgr => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; rw [hst0]; split at hb <;> rename_i hq <;> simp only [hq, ite_true, ite_false] at hb ⊢ <;> first | exact hb | (simp only [raised_behind] at hb; simpa [gapStore, u] using gapped_behind_sub hb) | (simp only [raised_behind] at hb; have := gapped_behind_sub hb; simp only [u, List.mem_filter] at this; simpa [gapStore] using this.1) | (simp only [X, raised_behind] at hb; simp only [gapStore]; cases hm : listMax S <;> first | (rw [(accountReset_none w.spacesOf s hm).2.2.1] at hb; cases hb) | (rw [(accountReset_some w.spacesOf s hm).2.2.1] at hb; cases hb)) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPast_facts w.spacesOf s top).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPastNoTop_facts s).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; exact (channelResetStoreAll_more w.spacesOf s how c.server hcond).2.1 b hb) | (simp_all [gapStore]; done))
  · rw [hst, hst0]; by_cases hq : q = peer
    · simp only [hq, ite_true]; simp [u, gapStore]
    · simp only [hq, ite_false]
  · rw [hst, hst0]; by_cases hq : q = peer
    · simp only [hq, ite_true]; simp [u]
    · simp only [hq, ite_false]
  · have hr' : r ∈ w.answered := by rw [← hans]; exact hr
    have := hgo.records r hr'
    have : W0.gaps = w.gaps + 1 := hgaps
    omega
  · intro d hd i hh hu hb hclr
    have hd0 : d ∈ W0.chats := hd
    by_cases hdp : d.peer = peer
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_true] at hh hu hb ⊢
      rw [raised_stored, gapped_stored]
      have hh' : ¬ (u.gapped lo hi' w.nextId).hole i := by rw [← hole_raised]; exact hh
      rw [raised_unverified, gapped_unverified] at hu
      rw [raised_behind] at hb
      -- the gap chat as W0 holds it
      have hW0 := h0.agrees d hd0 i
      rw [hst0] at hW0; simp only [hdp, ite_true] at hW0
      have hhole0 : ¬ (gapStore s c.reconciles lo hi').hole i := fun h' => hh' (gapped_hole (by
        simp only [HStore.hole, gapStore, List.mem_append, List.mem_singleton] at h'
        rcases h' with ⟨x, hx | hx, h1⟩
        · exact Or.inl ⟨x, hx, h1⟩
        · subst hx; exact Or.inr h1))
      by_cases hbo : i ∈ s.behind
      · -- an owed id the gap dropped
        rcases gapped_dropped (s := u) hbo hb with h' | h'
        · exact absurd h' hh'
        · -- at or below the old anchor
          obtain ⟨d0, hd0m, rfl⟩ := List.mem_map.mp (by rw [← hchats]; exact hd)
          have hgp : (gapChat peer drop d0).peer = d0.peer := by simp only [gapChat]; split <;> rfl
          have hd0p : d0.peer = peer := by rw [← hgp]; exact hdp
          subst hd0p
          have hsrv : (gapChat d0.peer drop d0).server = d0.server.filter (!drop.contains ·) := by simp [gapChat]
          rw [hsrv]
          have hnd : i ∉ drop := fun hx => hh' (gapped_hole (Or.inr (hdrop i hx)))
          by_cases hon : i ∈ d0.server
          · rcases (hao.chat d0 hd0m).r1 i hon h' with h'' | h''
            · constructor
              · intro _; exact h''
              · intro _; simp [hon, hnd]
            · exact absurd (gapped_hole (s := u) (Or.inl (by simpa [u, s, HStore.hole] using h''))) hh'
          · constructor
            · intro h''; simp [hon] at h''
            · intro h''
              cases hr : d0.reconciles
              · have := hi.ghosts d0 hd0m hr i h'' hon
                have hrc : c.reconciles = false := by
                  rw [← chat_unique hi.nodup hc hd0m rfl]; exact hr
                have hmem : i ∈ u.unverified := by
                  simp only [u, gapStore, hrc, Bool.false_eq_true, ↓reduceIte]
                  exact List.mem_append_left _ this
                exact absurd hmem hu
              · rcases ((hao.chat d0 hd0m).confGhosts hr i h'' hon (Or.inl (by clr))).1 with h3 | h3
                · exact absurd (gapped_hole (s := u) (Or.inl (by simpa [u, s, HStore.hole] using h3))) hh'
                · have hmem : i ∈ u.unverified := by
                    simp only [u, gapStore]; split <;> simp [s, h3]
                  exact absurd hmem hu
      · exact hW0 hhole0 (by simpa [u] using hu) hbo (by clr)
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      have hW0 := h0.agrees d hd0 i
      rw [hst0] at hW0; simp only [hdp, ite_false] at hW0
      exact hW0 hh hu hb (by clr)

/-! ### The derived anchor keeps a chat's anchor facts -/

theorem lowest_fold : ∀ (holes : List (Nat × Nat)) (a : Nat) (acc : Option Nat),
    (∀ l0, acc = some l0 → ∃ l, holes.foldl (fun acc h =>
        if h.1 ≤ h.2 && a < h.2 then
          let l := max h.1 (a + 1)
          some ((acc.map (min l)).getD l)
        else acc) acc = some l ∧ l ≤ l0) ∧
    (∀ h ∈ holes, h.1 ≤ h.2 → a < h.2 → ∃ l, holes.foldl (fun acc h =>
        if h.1 ≤ h.2 && a < h.2 then
          let l := max h.1 (a + 1)
          some ((acc.map (min l)).getD l)
        else acc) acc = some l ∧ l ≤ max h.1 (a + 1))
  | [], a, acc => by
    refine ⟨fun l0 h => ⟨l0, by simpa using h, Nat.le_refl _⟩, fun h hm => by cases hm⟩
  | g :: rest, a, acc => by
    simp only [List.foldl_cons]
    have ih := lowest_fold rest a
    by_cases hg : g.1 ≤ g.2 ∧ a < g.2
    · have hc : (decide (g.1 ≤ g.2) && decide (a < g.2)) = true := by simp [hg.1, hg.2]
      simp only [hc, ite_true]
      let L := max g.1 (a + 1)
      have hnew : ∀ l0, acc = some l0 → ((acc.map (min L)).getD L) ≤ l0 := by
        intro l0 h; subst h; simp; omega
      refine ⟨fun l0 h => ?_, fun h hm h1 h2 => ?_⟩
      · obtain ⟨l, hl, hle⟩ := (ih _).1 _ rfl
        exact ⟨l, hl, Nat.le_trans hle (hnew l0 h)⟩
      · rcases List.mem_cons.mp hm with rfl | hm
        · obtain ⟨l, hl, hle⟩ := (ih _).1 _ rfl
          refine ⟨l, hl, Nat.le_trans hle ?_⟩
          cases acc <;> simp <;> omega
        · exact (ih _).2 h hm h1 h2
    · have hc : (decide (g.1 ≤ g.2) && decide (a < g.2)) = false := by
        simp only [Bool.and_eq_false_iff, decide_eq_false_iff_not]; omega
      simp only [hc, Bool.false_eq_true, ite_false]
      refine ⟨fun l0 h => (ih acc).1 l0 h, fun h hm h1 h2 => ?_⟩
      rcases List.mem_cons.mp hm with rfl | hm
      · exact absurd ⟨h1, h2⟩ hg
      · exact (ih acc).2 h hm h1 h2

/-- An id above `a` under a hole is at least the lowest holed id above `a`. -/
theorem lowest_le {holes : List (Nat × Nat)} {a i : Nat} (hai : a < i) (hh : ∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2) :
    ∃ l, lowestHoledAbove holes a = some l ∧ l ≤ i := by
  obtain ⟨h, hm, h1, h2⟩ := hh
  obtain ⟨l, hl, hle⟩ := (lowest_fold holes a none).2 h hm (by omega) (by omega)
  exact ⟨l, hl, by omega⟩

/-- The lowest holed id above `a` lies in a hole. -/
theorem lowest_attained {holes : List (Nat × Nat)} {a l : Nat} (hl : lowestHoledAbove holes a = some l) :
    ∃ h ∈ holes, h.1 ≤ l ∧ l ≤ h.2 := by
  unfold lowestHoledAbove at hl
  have key : ∀ (hs : List (Nat × Nat)), (∀ h ∈ hs, h ∈ holes) → ∀ acc : Option Nat,
      (∀ x, acc = some x → ∃ h ∈ holes, h.1 ≤ x ∧ x ≤ h.2) →
      ∀ x, hs.foldl (fun acc h => if h.1 ≤ h.2 && a < h.2 then
        some ((acc.map (min (max h.1 (a + 1)))).getD (max h.1 (a + 1))) else acc) acc = some x →
        ∃ h ∈ holes, h.1 ≤ x ∧ x ≤ h.2 := by
    intro hs
    induction hs with
    | nil => intro _ acc hacc x hx; exact hacc x hx
    | cons g rest ih =>
      intro hsub acc hacc x hx
      simp only [List.foldl_cons] at hx
      refine ih (fun h hm => hsub h (List.mem_cons_of_mem _ hm)) _ (fun y hy => ?_) x hx
      split at hy
      · rename_i hc
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hc
        cases acc with
        | none =>
          simp at hy
          exact ⟨g, hsub g List.mem_cons_self, by omega, by omega⟩
        | some z =>
          simp at hy
          by_cases hz : max g.1 (a + 1) ≤ z
          · exact ⟨g, hsub g List.mem_cons_self, by omega, by omega⟩
          · obtain ⟨h, hm, h1, h2⟩ := hacc z rfl
            exact ⟨h, hm, by omega, by omega⟩
      · exact hacc y hy
  exact key holes (fun h hm => hm) none (fun x hx => by cases hx) l hl

/-- The lowest holed id above `a` is above `a`. -/
theorem lowest_ge {holes : List (Nat × Nat)} {a l : Nat} (hl : lowestHoledAbove holes a = some l) : a + 1 ≤ l := by
  unfold lowestHoledAbove at hl
  have key : ∀ (hs : List (Nat × Nat)) (acc : Option Nat), (∀ x, acc = some x → a + 1 ≤ x) →
      ∀ x, hs.foldl (fun acc h => if h.1 ≤ h.2 && a < h.2 then
        some ((acc.map (min (max h.1 (a + 1)))).getD (max h.1 (a + 1))) else acc) acc = some x → a + 1 ≤ x := by
    intro hs
    induction hs with
    | nil => intro acc h x hx; exact h x hx
    | cons g rest ih =>
      intro acc h x hx
      simp only [List.foldl_cons] at hx
      refine ih _ (fun y hy => ?_) x hx
      split at hy
      · cases acc with
        | none => simp at hy; omega
        | some z => have := h z rfl; simp at hy; omega
      · exact h y hy
  exact key holes none (fun x hx => by cases hx) l hl

/-- Where the raise takes an anchor `a` of a store whose newest stored id is `n` (`HStore.raised`'s `r`). -/
def raiseTarget (holes : List (Nat × Nat)) (a n : Nat) : Nat := ((lowestHoledAbove holes a).map fun l => min n (l - 1)).getD n

theorem raised_synced_of (s : HStore) {a n : Nat} (ha : s.synced = some a) (hn : listMax s.stored = some n) :
    s.raised.synced = some (max a (raiseTarget s.holes a n)) := by
  unfold HStore.raised
  simp only [ha, hn]
  split
  · rename_i h; simp only [raiseTarget] at h ⊢; congr 1; omega
  · rename_i h; simp only [raiseTarget] at h ⊢; rw [ha]; congr 1; omega

theorem raised_synced_of_none (s : HStore) (h : s.synced = none ∨ listMax s.stored = none) :
    s.raised.synced = s.synced := by
  unfold HStore.raised
  split
  · rename_i a n ha hn
    rcases h with h | h <;> simp_all
  · rfl

theorem raiseTarget_mono {H1 H2 : List (Nat × Nat)} {a n : Nat}
    (hh : ∀ i, (∃ h ∈ H1, h.1 ≤ i ∧ i ≤ h.2) → ∃ h ∈ H2, h.1 ≤ i ∧ i ≤ h.2) : raiseTarget H2 a n ≤ raiseTarget H1 a n := by
  unfold raiseTarget
  cases h1 : lowestHoledAbove H1 a with
  | none =>
    cases lowestHoledAbove H2 a <;> simp only [Option.map_none, Option.getD_none, Option.map_some, Option.getD_some] <;>
      omega
  | some l1 =>
    obtain ⟨l2, hl2, hle⟩ := lowest_le (lowest_ge h1) (hh l1 (lowest_attained h1))
    rw [hl2]; simp only [Option.map_some, Option.getD_some]; omega

/-- A store whose raise leaves its anchor keeps it with holes added (`reholeAfter`, P4a of the C4b.1 plan): a lower
holed id above the anchor only lowers the raise's target. -/
theorem raised_synced_of_wider {s t : HStore} (hfix : s.raised.synced = s.synced) (hst : t.stored = s.stored)
    (hsy : t.synced = s.synced) (hh : ∀ i, s.hole i → t.hole i) : t.raised.synced = t.synced := by
  cases ha : s.synced with
  | none => exact raised_synced_of_none t (Or.inl (hsy.trans ha))
  | some a =>
    cases hn : listMax s.stored with
    | none => exact raised_synced_of_none t (Or.inr (by rw [hst]; exact hn))
    | some n =>
      rw [raised_synced_of s ha hn, ha] at hfix
      have hT : raiseTarget t.holes a n ≤ raiseTarget s.holes a n := raiseTarget_mono (fun i h => hh i h)
      have hs : raiseTarget s.holes a n ≤ a := by simp at hfix; omega
      rw [raised_synced_of t (hsy.trans ha) (by rw [hst]; exact hn), hsy, ha]
      congr 1; omega

/-- The raise raises no further. -/
theorem raised_raised_synced (s : HStore) : s.raised.raised.synced = s.raised.synced := by
  cases ha : s.synced with
  | none =>
    have h1 := raised_synced_of_none s (Or.inl ha)
    exact raised_synced_of_none s.raised (Or.inl (h1.trans ha))
  | some a =>
    cases hn : listMax s.stored with
    | none =>
      exact raised_synced_of_none s.raised (Or.inr (by rw [raised_stored]; exact hn))
    | some n =>
      have h1 := raised_synced_of s ha hn
      rw [raised_synced_of s.raised h1 (by rw [raised_stored]; exact hn), raised_holes, h1]
      congr 1
      have key : raiseTarget s.holes (max a (raiseTarget s.holes a n)) n ≤ max a (raiseTarget s.holes a n) := by
        by_cases hle : raiseTarget s.holes a n ≤ a
        · rw [Nat.max_eq_left hle]; exact hle
        · have hb : max a (raiseTarget s.holes a n) = raiseTarget s.holes a n := Nat.max_eq_right (by omega)
          rw [hb]
          unfold raiseTarget at hle ⊢
          cases hl : lowestHoledAbove s.holes a with
          | none =>
            simp only [Option.map_none, Option.getD_none]
            cases lowestHoledAbove s.holes n <;>
              simp only [Option.map_none, Option.getD_none, Option.map_some, Option.getD_some] <;> omega
          | some l =>
            rw [hl] at hle; simp only [Option.map_some, Option.getD_some] at hle
            simp only [Option.map_some, Option.getD_some]
            have hla := lowest_ge hl
            obtain ⟨l2, hl2, hle2⟩ := lowest_le (a := min n (l - 1)) (by omega) (lowest_attained hl)
            rw [hl2]; simp only [Option.map_some, Option.getD_some]; omega
      omega

/-- The derived anchor keeps a chat's anchor facts: it rises only over ids under no hole up to the newest stored id,
which the agreement makes stored (an unverified id is stored; an owed one is stored, held or above every stored id, and
the newest stored id is at or above it). -/
theorem ChatOk.raised {c : HChat} {s : HStore} (h : ChatOk c s cl)
    (hunv : ∀ i ∈ s.unverified, i ∈ s.stored) : ChatOk c s.raised cl := by
  unfold HStore.raised
  split
  · rename_i a n ha hn
    dsimp only
    split
    · rename_i hlt
      let r := ((lowestHoledAbove s.holes a).map fun l => min n (l - 1)).getD n
      have hrn : r ≤ n := by
        simp only [r]
        cases lowestHoledAbove s.holes a with
        | none => simp
        | some l => simp only [Option.map_some, Option.getD_some]; exact Nat.min_le_left _ _
      have hfree : ∀ i, a < i → i ≤ r → ¬ s.hole i := by
        intro i hai hir hh
        obtain ⟨l, hl, hli⟩ := lowest_le hai hh
        simp only [r, hl, Option.map_some, Option.getD_some] at hir
        omega
      have hnmem : n ∈ s.stored := listMax_mem hn
      -- an id the raise passes, on the server, is stored
      have key : ∀ i ∈ c.server, a < i → i ≤ r → i ∈ s.stored := by
        intro i hi hai hir
        have hh := hfree i hai hir
        by_cases hu : i ∈ s.unverified
        · exact hunv i hu
        by_cases hb : i ∈ s.behind
        · rcases h.owed i hb hi with h' | h' | h'
          · exact h'
          · exact absurd h' hh
          · have := h' n hnmem; have := hrn; omega
        · exact (h.above a ha i hi hai).resolve_right hb
      refine { r1 := ?_, above := ?_, owed := h.owed, aboveOwed := h.aboveOwed, anchorTop := ?_, ghosts := ?_,
               confGhosts := fun hr i hi hns hx => ⟨(h.confGhosts hr i hi hns hx).1, fun hsn => by simp at hsn⟩,
               top := h.top }
      · intro i hi hle
        simp only [HStore.anchor, Option.getD_some] at hle
        by_cases hai : a < i
        · exact Or.inl (key i hi hai hle)
        · exact h.r1 i hi (by simp only [HStore.anchor, ha, Option.getD_some]; omega)
      · intro a' ha' i hi hlt
        simp only [Option.some.injEq] at ha'; subst ha'
        exact h.above a ha i hi (by omega)
      · intro a' ha' hon _
        simp only [Option.some.injEq] at ha'; subst ha'
        exact key _ hon hlt (Nat.le_refl _)
      · intro a' ha' i hi hns
        simp only [Option.some.injEq] at ha'; subst ha'
        rcases h.ghosts a ha i hi hns with h' | h' | h'
        · exact Or.inl h'
        · exact Or.inr (Or.inl (by omega))
        · exact Or.inr (Or.inr h')
    · exact h
  · exact h

/-- A step that writes one store (`peer`'s, to `s'`) and changes no other chat keeps `AnchorOk` when the written store's
chat keeps its facts, the store its own, and the records theirs. -/
theorem deliverInOrder_synced {s : HStore} {xs : List Nat} {lo hi : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi) : (s.deliverInOrder xs).synced = some (max s.anchor hi) := by
  rw [deliverInOrder_of hlo hhi, clearAboveIf_synced]

theorem raised_synced_none {s : HStore} (h : s.raised.synced = none) : s.synced = none := by
  cases hs : s.synced with
  | none => rfl
  | some a =>
    exfalso
    unfold HStore.raised at h
    rw [hs] at h
    cases hn : listMax s.stored with
    | none => rw [hn] at h; simp only at h; rw [hs] at h; cases h
    | some n =>
      rw [hn] at h
      dsimp only at h
      split at h
      · cases h
      · rw [hs] at h; cases h

theorem serverIds_gapChat {w w' : HistoryWorld} {peer : Nat} {drop : List Nat}
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (q i : Nat) :
    i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = peer ∧ i ∈ drop) := by
  have hg' : ∀ d, (gapChat peer drop d).peer = d.peer := fun d => by simp only [gapChat]; split <;> rfl
  have hch : w'.chat? q = (w.chat? q).map (gapChat peer drop) := by
    simp only [HistoryWorld.chat?, hchats, List.find?_map]
    congr 1; congr 1; funext d; simp [hg']
  simp only [HistoryWorld.serverIds, hch]
  cases hcq : w.chat? q with
  | none => simp
  | some d =>
    have hdp := (chat?_mem hcq).2
    by_cases hq : q = peer
    · subst hq
      have : (d.peer == q) = true := by simp [hdp]
      simp [gapChat, this, List.mem_filter]
    · have : (d.peer == peer) = false := by simp; omega
      simp [gapChat, this, hq]

theorem AnchorOk.update {w w' : HistoryWorld} (h : AnchorOk w) {peer : Nat} {s' : HStore}
    (hst : ∀ q, w'.store q = if q = peer then s' else w.store q)
    (hchat : ∀ c' ∈ w'.chats, c'.peer = peer ∧ ChatOk c' s' (fun i => (peer, i) ∈ w'.cleared) ∨
      c'.peer ≠ peer ∧ c' ∈ w.chats)
    (hsorted : s'.behind.Pairwise (· < ·)) (hbound : ∀ b ∈ s'.behind, b < w'.nextId ∧ b ≤ topId)
    (hsynced : s'.anchor < w'.nextId) (hunv : ∀ i ∈ s'.unverified, i ∈ s'.stored) (hnext : w.nextId ≤ w'.nextId)
    (hsent : ∀ q ∈ w'.sentNewest, q.2 < w'.nextId) (hrecN : ∀ r ∈ w'.answered, r.newest < r.next)
    (hafter : ∀ r ∈ w'.answered, r.gaps = w'.gaps → ∀ i ∈ w'.serverIds r.entry.key.peer, r.next ≤ i →
      i ∈ (w'.store r.entry.key.peer).stored ∨ i ∈ (w'.store r.entry.key.peer).behind)
    (hafterN : ∀ r ∈ w'.answered, w'.reconciles r.entry.key.peer = false → (w'.store r.entry.key.peer).synced = none →
      ∀ i ∈ w'.serverIds r.entry.key.peer,
      r.next ≤ i → i ∈ (w'.store r.entry.key.peer).stored ∨ i ∈ (w'.store r.entry.key.peer).behind)
    (hmarks : ∀ e ∈ s'.marks, e ∈ (w.store peer).marks ∨ e.2 < w'.nextId := by
      intro e he; left; simpa +zetaDelta using he)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  refine { chat := fun c' hc' => ?_, sorted := fun q => ?_, bound := fun q b hb => ?_, synced := fun q => ?_,
           unverified := fun q i hi => ?_, sent := hsent, recNewest := hrecN, after := hafter,
           afterNone := hafterN, marks := fun q e he => ?_ }
  · rcases hchat c' hc' with ⟨hp, hok⟩ | ⟨hp, hm⟩
    · rw [hst, hp]; simpa using hok
    · rw [hst, hclw]; simp only [hp, ite_false]; exact h.chat c' hm
  · rw [hst]; by_cases hq : q = peer
    · simp only [hq, ite_true]; exact hsorted
    · simp only [hq, ite_false]; exact h.sorted q
  · rw [hst] at hb; by_cases hq : q = peer
    · simp only [hq, ite_true] at hb; exact hbound b hb
    · simp only [hq, ite_false] at hb
      exact ⟨Nat.lt_of_lt_of_le (h.bound q b hb).1 hnext, (h.bound q b hb).2⟩
  · rw [hst]; by_cases hq : q = peer
    · simp only [hq, ite_true]; exact hsynced
    · simp only [hq, ite_false]; exact Nat.lt_of_lt_of_le (h.synced q) hnext
  · rw [hst] at hi ⊢; by_cases hq : q = peer
    · simp only [hq, ite_true] at hi ⊢; exact hunv i hi
    · simp only [hq, ite_false] at hi ⊢; exact h.unverified q i hi
  · rw [hst] at he; by_cases hq : q = peer
    · simp only [hq, ite_true] at he
      rcases hmarks e he with h' | h'
      · exact Nat.lt_of_lt_of_le (h.marks peer e h') hnext
      · exact h'
    · simp only [hq, ite_false] at he; exact Nat.lt_of_lt_of_le (h.marks q e he) hnext


/-! ### Task 5: dialog tops, a confirming chat's gap without an anchor, its account reset -/

/-- A dialog top's store in the main history alone (`dialogTopAll` without its other spaces). -/
def HStore.dialogTopMain (s : HStore) (confirms newState : Bool) (top : Nat) : HStore :=
  let s1 := if s.stored.contains top then s else s.storeOutFresh top
  let s2 := s1.clearAboveIf (s.clearsAbove top) top
  let s3 := if confirms then
      match listMin (s2.stored.filter (top < ·)) with
      | some lo => ({ s2 with holes := s2.holes ++ uncovered s2.holes lo topId } : HStore)
      | none => s2
    else s2
  if s2.topTakesAnchor confirms newState top then
    { s3 with holes := s3.holes ++ uncovered s3.holes (s3.anchor + 1) (top - 1), synced := some top }
  else s3

theorem MainEq.clearAbove {s t : HStore} (a : MainEq s t) (x : Nat) : MainEq (s.clearAbove x) (t.clearAbove x) := by
  obtain ⟨hst, hho, hun, hsy, hbe⟩ := a
  unfold HStore.clearAbove
  rw [hst, hho]
  split
  · exact ⟨rfl, rfl, hun, hsy, hbe⟩
  · exact ⟨hst ▸ rfl, hho, hun, hsy, hbe⟩

theorem MainEq.clearAboveIf {s t : HStore} (a : MainEq s t) (c : Bool) (x : Nat) :
    MainEq (s.clearAboveIf c x) (t.clearAboveIf c x) := by
  unfold HStore.clearAboveIf; split
  · exact a.clearAbove x
  · exact a

theorem MainEq.appendHoles {s t : HStore} (a : MainEq s t) (lo hi : Nat) :
    MainEq ({ s with holes := s.holes ++ uncovered s.holes lo hi } : HStore)
      ({ t with holes := t.holes ++ uncovered t.holes lo hi } : HStore) := by
  obtain ⟨hst, hho, hun, hsy, hbe⟩ := a
  exact ⟨hst, by simp [hho], hun, hsy, hbe⟩

theorem MainEq.withSynced {s t : HStore} (a : MainEq s t) (x : Option Nat) :
    MainEq ({ s with synced := x } : HStore) ({ t with synced := x } : HStore) := by
  obtain ⟨hst, hho, hun, _, hbe⟩ := a
  exact ⟨hst, hho, hun, rfl, hbe⟩

theorem dialogTopAll_mainEq (s : HStore) (m : Nat → List Space) (cf ns : Bool) (top : Nat) :
    MainEq (s.dialogTopAll m cf ns top) (s.dialogTopMain cf ns top) := by
  unfold HStore.dialogTopAll HStore.dialogTopMain
  dsimp only
  generalize hA1 : (if s.stored.contains top = true then s else s.storeOutAllFresh m top) = A1
  generalize hB1 : (if s.stored.contains top = true then s else s.storeOutFresh top) = B1
  have e1 : MainEq A1 B1 := by
    rw [← hA1, ← hB1]; split
    · exact MainEq.refl _
    · exact storeOutAllFresh_mainEq _ _ _
  generalize hA2 : (A1.clearAboveIf (s.clearsAbove top) top).clearTagsAboveIf (s.clearsAbove top) top = A2
  generalize hB2 : B1.clearAboveIf (s.clearsAbove top) top = B2
  have e2 : MainEq A2 B2 := by rw [← hA2, ← hB2]; exact (clearTagsAboveIf_mainEq _ _ _).trans (e1.clearAboveIf _ top)
  have hs2 : A2.stored = B2.stored := e2.stored
  generalize hA3 : (if cf = true then
      match listMin (A2.stored.filter (top < ·)) with
      | some lo => ({ A2 with holes := A2.holes ++ uncovered A2.holes lo topId } : HStore).addAllIn tagSpaces lo topId
      | none => A2
    else A2) = A3
  generalize hB3 : (if cf = true then
      match listMin (B2.stored.filter (top < ·)) with
      | some lo => ({ B2 with holes := B2.holes ++ uncovered B2.holes lo topId } : HStore)
      | none => B2
    else B2) = B3
  have e3 : MainEq A3 B3 := by
    rw [← hA3, ← hB3]
    split
    · have hm : listMin (A2.stored.filter (top < ·)) = listMin (B2.stored.filter (top < ·)) := by rw [hs2]
      rw [hm]
      split
      · exact (addAllIn_mainEq _ tagSpaces_ne _ _).trans (e2.appendHoles _ _)
      · exact e2
    · exact e2
  have htk : A2.topTakesAnchor cf ns top = B2.topTakesAnchor cf ns top := by
    unfold HStore.topTakesAnchor; rw [e2.synced, hs2]
  rw [htk]
  split
  · have han : A3.anchor = B3.anchor := by simp only [HStore.anchor, e3.synced]
    rw [han]
    have hA := addOthersEvery_mainEq
      ({ A3 with holes := A3.holes ++ uncovered A3.holes (B3.anchor + 1) (top - 1) } : HStore) (B3.anchor + 1) (top - 1)
    exact ⟨hA.stored.trans e3.stored, hA.holes.trans (by rw [e3.holes]), hA.unverified.trans e3.unverified, rfl,
      hA.behind.trans e3.behind⟩
  · exact e3

theorem hole_appendHoles {s : HStore} {L : List (Nat × Nat)} {i : Nat} (h : s.hole i) :
    ({ s with holes := s.holes ++ L } : HStore).hole i := by
  obtain ⟨x, hx, hxi⟩ := h
  exact ⟨x, List.mem_append_left _ hx, hxi⟩

/-- `clearAbove x` keeps a hole below `x`, and every hole while something is stored above `x`. -/
theorem clearAbove_hole_keep {s : HStore} {x i : Nat} (h : s.hole i) (hk : i < x ∨ ∃ j ∈ s.stored, x < j) :
    (s.clearAbove x).hole i := by
  unfold HStore.clearAbove
  split
  · rename_i hall
    rcases hk with hk | ⟨j, hj, hjx⟩
    · simp only [HStore.hole] at h ⊢
      exact (inHole_subtract _ _ _ i).mpr ⟨h, by omega⟩
    · have := List.all_eq_true.mp hall j hj
      simp at this; omega
  · exact h

theorem clearAboveIf_hole_keep {s : HStore} {c : Bool} {x i : Nat} (h : s.hole i)
    (hk : i < x ∨ ∃ j ∈ s.stored, x < j) : (s.clearAboveIf c x).hole i := by
  unfold HStore.clearAboveIf; split
  · exact clearAbove_hole_keep h hk
  · exact h

/-- `clearAboveIf` only takes holes away. -/
theorem clearAboveIf_hole_sub {s : HStore} {c : Bool} {x i : Nat} (h : (s.clearAboveIf c x).hole i) : s.hole i := by
  unfold HStore.clearAboveIf at h; split at h
  · unfold HStore.clearAbove at h; split at h
    · simp only [HStore.hole] at h ⊢; exact ((inHole_subtract _ _ _ i).mp h).1
    · exact h
  · exact h

/-- Two stores storing the same ids, the second holing at least what the first does, still do after one clear. -/
theorem clearAboveIf_hole_mono {s t : HStore} (hm : ∀ i, s.hole i → t.hole i) (hst : s.stored = t.stored) (c : Bool)
    (x i : Nat) (h : (s.clearAboveIf c x).hole i) : (t.clearAboveIf c x).hole i := by
  unfold HStore.clearAboveIf at h ⊢
  cases c with
  | false => rw [if_neg Bool.false_ne_true] at h ⊢; exact hm i h
  | true =>
    rw [if_pos rfl] at h ⊢
    unfold HStore.clearAbove at h ⊢
    rw [hst] at h
    split at h
    · rename_i hall
      rw [if_pos hall]
      simp only [HStore.hole] at h ⊢
      obtain ⟨h1, h2⟩ := (inHole_subtract _ _ _ i).mp h
      exact (inHole_subtract _ _ _ i).mpr ⟨hm i h1, h2⟩
    · rename_i hall
      rw [if_neg hall]; exact hm i h

/-- The too-long store's holes: its base's, but for those its top's clear took (phase C2's H1). -/
theorem tooLongStore_hole_sub {s : HStore} {server : List Nat} {i : Nat} (h : (tooLongStore s server).hole i) :
    (tooLongBase s server).hole i := by
  unfold tooLongStore at h; split at h
  · exact clearAboveIf_hole_sub h
  · exact h

theorem tooLongStore_hole_keep {s : HStore} {server : List Nat} {i : Nat} (h : (tooLongBase s server).hole i)
    (hk : ∀ top, listMax server = some top → s.clearsAbove top = true → i < top) : (tooLongStore s server).hole i := by
  unfold tooLongStore; split
  · rename_i top htop
    unfold HStore.clearAboveIf; split
    · rename_i hc; exact clearAbove_hole_keep h (Or.inl (hk top htop hc))
    · exact h
  · exact h

/-- The closed store's holes lie in the store's: before the clear (`uncovered` merges the same hole), and after it. -/
theorem tooLongClosed_hole_le {s : HStore} {S : List Nat} {i : Nat} (h : (tooLongClosed s S).hole i) :
    (tooLongStore s S).hole i := by
  have base : ∀ j, (tooLongClosed0 s S).hole j → (tooLongBase s S).hole j := fun j hj => by
    simp only [HStore.hole, tooLongClosed0, tooLongBase] at hj ⊢
    obtain ⟨x, hx, hxi⟩ := hj
    rcases List.mem_append.mp hx with hm | hm
    · exact ⟨x, List.mem_append_left _ hm, hxi⟩
    · generalize tooLongHole s.synced S = th at hm ⊢
      cases th with
      | none => cases hm
      | some y =>
        simp at hm; subst hm
        simp only [Option.map_some, Option.getD_some]
        exact (inHole_append_uncovered _ _ _ j).mpr (Or.inr hxi)
  unfold tooLongClosed at h; unfold tooLongStore
  cases hm : listMax S with
  | none => rw [hm] at h; exact base i h
  | some top => rw [hm] at h; exact clearAboveIf_hole_mono base rfl _ _ _ h

/-- A sorted list's newest id is among its last `k` (`k > 0`): a too-long answer stores its top. -/
theorem listMax_mem_reverse_take {S : List Nat} (hs : S.Pairwise (· < ·)) {top : Nat} (h : listMax S = some top)
    {k : Nat} (hk : 0 < k) : top ∈ S.reverse.take k := by
  have hrs : S.reverse.Pairwise (fun a b => b < a) := List.pairwise_reverse.mpr hs
  cases hr : S.reverse with
  | nil => rw [List.reverse_eq_nil_iff.mp hr] at h; simp [listMax] at h
  | cons a rest =>
    have ha : a ∈ S := by rw [← List.mem_reverse, hr]; exact List.mem_cons_self ..
    have hle : a ≤ top := listMax_ge h a ha
    have htop : top ∈ S := listMax_mem h
    rw [← List.mem_reverse, hr] at htop
    rcases List.mem_cons.mp htop with h1 | h1
    · subst h1
      cases k with
      | zero => omega
      | succ k => simp
    · rw [hr] at hrs
      have := List.rel_of_pairwise_cons hrs h1
      omega

/-- Clearing a chat's holes from `x` up keeps the invariant when the chat's server has no id above `x` and holds `x`
exactly when the store does: above `x` nothing is stored (the clear's condition) and nothing is on the server. -/
theorem HInv.clearAboveAt {w W' : HistoryWorld} {p : Nat} {s0 : HStore}
    (hi : HInv { W' with stores := (w.setStore p s0).stores }) (c : Bool) (x : Nat)
    (hsrv : ∀ i ∈ W'.serverIds p, i ≤ x) (hx : x ∈ s0.stored ↔ x ∈ W'.serverIds p) :
    HInv { W' with stores := (w.setStore p (s0.clearAboveIf c x)).stores } := by
  have hst : ∀ (s : HStore) q, ({ W' with stores := (w.setStore p s).stores } : HistoryWorld).store q =
      if q = p then s else w.store q := fun s q => store_setStore w p q s
  refine hi.reshape rfl rfl rfl rfl rfl (fun q i h => ?_) (fun q i h => Or.inl ?_) (fun q => ?_) (fun q i h => Or.inl ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb ⊢; by_cases hq : q = p <;> first | (rw [if_neg hq] at hb ⊢; exact hb) | (rw [if_pos hq] at hb ⊢; rwa [clearAboveIf_behind] at hb))
  · rw [hst] at h ⊢; by_cases hq : q = p
    · rw [if_pos hq] at h ⊢; rw [clearAboveIf_stored]; exact h
    · rw [if_neg hq] at h ⊢; exact h
  · rw [hst] at h ⊢; by_cases hq : q = p
    · rw [if_pos hq] at h ⊢; rw [clearAboveIf_stored] at h; exact h
    · rw [if_neg hq] at h ⊢; exact h
  · rw [hst, hst]; by_cases hq : q = p
    · rw [if_pos hq, if_pos hq, clearAboveIf_unverified]
    · rw [if_neg hq, if_neg hq]
  · rw [hst] at h ⊢; by_cases hq : q = p
    · rw [if_pos hq] at h ⊢; rw [clearAboveIf_behind]; exact h
    · rw [if_neg hq] at h ⊢; exact h
  · intro d hd i hh hu hb hclr
    have hag := hi.agrees d hd i
    rw [hst] at hh hu hb hag ⊢
    by_cases hdp : d.peer = p
    · rw [if_pos hdp] at hh hu hb hag ⊢
      rw [clearAboveIf_unverified] at hu; rw [clearAboveIf_behind] at hb; rw [clearAboveIf_stored]
      by_cases hs0 : s0.hole i
      · have hk : ¬ (i < x ∨ ∃ j ∈ s0.stored, x < j) := fun hk => hh (clearAboveIf_hole_keep hs0 hk)
        have hds : W'.serverIds p = d.server := by
          have := serverIds_of_mem hi.nodup hd; rw [hdp] at this; exact this
        rcases Nat.lt_or_ge x i with hgt | hle
        · constructor
          · intro hm; exact absurd (hsrv i (hds ▸ hm)) (by omega)
          · intro hm; exact absurd hgt (Nat.not_lt.mpr (Nat.not_lt.mp fun hlt => hk (Or.inr ⟨i, hm, hlt⟩)))
        · have hix : i = x := Nat.le_antisymm hle (Nat.not_lt.mp fun hlt => hk (Or.inl hlt))
          subst hix; rw [← hds]; exact hx.symm
      · exact hag hs0 hu hb (by clr)
    · rw [if_neg hdp] at hh hu hb hag ⊢; exact hag hh hu hb (by clr)

/-- A channel's too-long answer (F-1) keeps the invariant: `HInv.tooLong0`'s store, then its top's clear (H1), which
takes no hole from an id the server has: the server's newest is the answer's top, stored by it. -/
theorem HInv.tooLong {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer : Nat}
    {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.setStore peer (tooLongClosed (w.store peer) (c.server.filter (!drop.contains ·)))).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered)
    (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    HInv w' := by
  have h0 : HInv { w' with stores := (w.setStore peer (tooLongClosed0 (w.store peer) (c.server.filter (!drop.contains ·)))).stores } :=
    hi.tooLong0 hgo hao hc hchats hnext rfl hdel hgaps hans hspW
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  have hgm : gapChat peer drop c ∈ w'.chats := by rw [hchats]; exact List.mem_map_of_mem hcm
  have hgc : gapChat peer drop c = { c with server := c.server.filter (!drop.contains ·) } := by simp [gapChat, hcp]
  have hsv : w'.serverIds peer = c.server.filter (!drop.contains ·) := by
    have := serverIds_of_mem h0.nodup hgm; rw [hgc] at this; simp only at this; rw [hcp] at this; exact this
  have hsorted : (c.server.filter (!drop.contains ·)).Pairwise (· < ·) := (hi.sorted c hcm).filter _
  refine HInv.congr (w := { w' with stores := (w.setStore peer (tooLongClosed (w.store peer)
    (c.server.filter (!drop.contains ·)))).stores }) ?_ rfl rfl hstores rfl rfl rfl
  unfold tooLongClosed; split
  · rename_i top htop
    refine HInv.clearAboveAt h0 _ top (fun i h => listMax_ge htop i (hsv ▸ h)) ?_
    rw [hsv]
    constructor
    · intro _; exact listMax_mem htop
    · intro _
      show top ∈ (w.store peer).stored ++ _
      by_cases hts : top ∈ (w.store peer).stored
      · exact List.mem_append_left _ hts
      · exact List.mem_append_right _ (List.mem_filter.mpr ⟨listMax_mem_reverse_take hsorted htop (by decide),
          by simpa using hts⟩)
  · exact h0

/-- The main history of a dialog top's store: the top stored; nothing else stored, unverified or owed changes; every hole
kept below the top, and every one while something is stored above it; without the top stored, R2's hole below it. -/
theorem dialogTopMain_facts (s : HStore) (cf ns : Bool) (top : Nat) :
    (∀ i, i ∈ (s.dialogTopMain cf ns top).stored ↔ i ∈ s.stored ∨ i = top) ∧
    (s.dialogTopMain cf ns top).unverified = s.unverified ∧ (s.dialogTopMain cf ns top).behind = s.behind ∧
    (∀ i, s.hole i → (i < top ∨ ∃ j ∈ s.stored, top < j) → (s.dialogTopMain cf ns top).hole i) ∧
    (top ∉ s.stored → ∀ i, s.anchor + 1 ≤ i → i ≤ top - 1 → (s.dialogTopMain cf ns top).hole i) := by
  unfold HStore.dialogTopMain
  dsimp only
  generalize hB1 : (if s.stored.contains top = true then s else s.storeOutFresh top) = B1
  have f1s : ∀ i, i ∈ B1.stored ↔ i ∈ s.stored ∨ i = top := fun i => by
    rw [← hB1]; split
    · rename_i hc
      constructor
      · exact Or.inl
      · rintro (h | rfl)
        · exact h
        · simpa using hc
    · simp [HStore.storeOutFresh]
  have f1u : B1.unverified = s.unverified := by rw [← hB1]; split <;> rfl
  have f1b : B1.behind = s.behind := by rw [← hB1]; split <;> rfl
  have f1h : ∀ i, s.hole i → B1.hole i := fun i h => by
    rw [← hB1]; split
    · exact h
    · simp only [HStore.hole, HStore.storeOutFresh] at h ⊢; exact (inHole_append_uncovered _ _ _ i).mpr (Or.inl h)
  have f1r : top ∉ s.stored → ∀ i, s.anchor + 1 ≤ i → i ≤ top - 1 → B1.hole i := fun hn i h1 h2 => by
    rw [← hB1, if_neg (by simpa using hn)]
    simp only [HStore.hole, HStore.storeOutFresh]
    exact (inHole_append_uncovered _ _ _ i).mpr (Or.inr ⟨h1, h2⟩)
  generalize hB2 : B1.clearAboveIf (s.clearsAbove top) top = B2
  have f2s : B2.stored = B1.stored := by rw [← hB2]; simp
  have f2u : B2.unverified = B1.unverified := by rw [← hB2]; simp
  have f2b : B2.behind = B1.behind := by rw [← hB2]; simp
  have f2h : ∀ i, B1.hole i → (i < top ∨ ∃ j ∈ B1.stored, top < j) → B2.hole i := fun i h hk => by
    rw [← hB2]; exact clearAboveIf_hole_keep h hk
  generalize hB3 : (if cf = true then
      match listMin (B2.stored.filter (top < ·)) with
      | some lo => ({ B2 with holes := B2.holes ++ uncovered B2.holes lo topId } : HStore)
      | none => B2
    else B2) = B3
  have f3 : B3.stored = B2.stored ∧ B3.unverified = B2.unverified ∧ B3.behind = B2.behind ∧
      (∀ i, B2.hole i → B3.hole i) := by
    rw [← hB3]; split
    · split
      · exact ⟨rfl, rfl, rfl, fun i h => hole_appendHoles h⟩
      · exact ⟨rfl, rfl, rfl, fun i h => h⟩
    · exact ⟨rfl, rfl, rfl, fun i h => h⟩
  obtain ⟨g3s, g3u, g3b, g3h⟩ := f3
  have key : ∀ X : HStore, X.stored = B3.stored → X.unverified = B3.unverified → X.behind = B3.behind →
      (∀ i, B3.hole i → X.hole i) →
      (∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i = top) ∧ X.unverified = s.unverified ∧ X.behind = s.behind ∧
      (∀ i, s.hole i → (i < top ∨ ∃ j ∈ s.stored, top < j) → X.hole i) ∧
      (top ∉ s.stored → ∀ i, s.anchor + 1 ≤ i → i ≤ top - 1 → X.hole i) := by
    intro X hxs hxu hxb hxh
    refine ⟨fun i => by rw [hxs, g3s, f2s, f1s], by rw [hxu, g3u, f2u, f1u], by rw [hxb, g3b, f2b, f1b], ?_, ?_⟩
    · intro i h hk
      refine hxh i (g3h i (f2h i (f1h i h) ?_))
      rcases hk with hk | ⟨j, hj, hjt⟩
      · exact Or.inl hk
      · exact Or.inr ⟨j, (f1s j).mpr (Or.inl hj), hjt⟩
    · intro hn i h1 h2
      exact hxh i (g3h i (f2h i (f1r hn i h1 h2) (Or.inl (by omega))))
  split
  · exact key _ rfl rfl rfl (fun i h => hole_appendHoles h)
  · exact key _ rfl rfl rfl (fun i h => h)

/-- A dialog top (`dialogTop`): the store holds the server's top; below it the agreement is the old one, its holes kept;
above it the server holds nothing and every stored id was under a hole, unverified or owed, the holes kept while it is
stored there. -/
theorem HInv.dialogTop {w : HistoryWorld} (hi : HInv w) {peer top : Nat} {ns : Bool} {c : HChat}
    (hc : w.chat? peer = some c) (htop : listMax c.server = some top) :
    HInv (w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top)) := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  have hme := dialogTopAll_mainEq (w.store peer) w.spacesOf c.reconciles ns top
  obtain ⟨hXs, hXu, hXb, hXh, _⟩ := dialogTopMain_facts (w.store peer) c.reconciles ns top
  have hcs : w.serverIds peer = c.server := by rw [← hcp]; exact serverIds_of_mem hi.nodup hcm
  have htm : top ∈ c.server := listMax_mem htop
  have hge : ∀ i ∈ c.server, i ≤ top := listMax_ge htop
  have hst : ∀ q, (w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top)).store q =
      if q = peer then ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top).raised else w.store q :=
    fun q => store_setStore w peer q _
  refine hi.reshape rfl rfl rfl rfl rfl (fun p i h => ?_) (fun p i h => ?_) (fun p => ?_) (fun p i h => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; split at hb <;> first | exact hb | (rename_i hq; subst hq; rw [raised_behind, hme.behind, hXb] at hb; exact hb))
  · rw [hst]; split
    · rename_i hp; subst hp; rw [raised_stored, hme.stored]; exact (hXs i).mpr (Or.inl h)
    · exact h
  · rw [hst] at h; split at h
    · rename_i hp; subst hp
      rw [raised_stored, hme.stored] at h
      rcases (hXs i).mp h with h | rfl
      · exact Or.inl h
      · exact Or.inr (by rw [hcs]; exact htm)
    · exact Or.inl h
  · rw [hst]; split
    · rename_i hp; subst hp; rw [raised_unverified, hme.unverified, hXu]
    · rfl
  · rw [hst]; split
    · rename_i hp; subst hp; exact Or.inl (by rw [raised_behind, hme.behind, hXb]; exact h)
    · exact Or.inl h
  · intro d hd i hh hu hb hclr
    rw [hst] at hh hu hb ⊢
    by_cases hdp : d.peer = peer
    · simp only [hdp, ite_true] at hh hu hb ⊢
      rw [raised_unverified, hme.unverified, hXu] at hu
      rw [raised_behind, hme.behind, hXb] at hb
      rw [raised_stored, hme.stored, hXs]
      have hh' : ¬ ((w.store peer).dialogTopMain c.reconciles ns top).hole i := fun h =>
        hh (by rw [hole_raised, hme.hole]; exact h)
      have hdc : d = c := chat_unique hi.nodup hc (show d ∈ w.chats from hd) hdp
      rw [hdc]
      have hag := hi.agrees c hcm i
      rw [hcp] at hag
      by_cases hit : i = top
      · subst hit; exact ⟨fun _ => Or.inr rfl, fun _ => htm⟩
      · by_cases hlt : i < top
        · have hs0 : ¬ (w.store peer).hole i := fun h => hh' (hXh i h (Or.inl hlt))
          rw [hag hs0 hu hb (by clr)]
          exact ⟨Or.inl, fun h => h.resolve_right hit⟩
        · have hgt : top < i := by omega
          constructor
          · intro h; exact absurd (hge i h) (by omega)
          · rintro (h | h)
            · exfalso
              by_cases hs0 : (w.store peer).hole i
              · exact hh' (hXh i hs0 (Or.inr ⟨i, h, hgt⟩))
              · exact absurd (hge i ((hag hs0 hu hb (by clr)).mpr h)) (by omega)
            · exact absurd h hit
    · simp only [hdp, ite_false] at hh hu hb ⊢
      exact hi.agrees d hd i hh hu hb (by clr)

/-- A dialog top's anchor: one already there stays, but a channel taking its new state raises one below the top to it;
a chat without one takes the top, but for a confirming chat keeping stored ids above it, which takes none. -/
theorem dialogTopMain_synced (s : HStore) (cf ns : Bool) (top : Nat) :
    (∀ a, s.synced = some a → (s.dialogTopMain cf ns top).synced = some a ∨
      ((s.dialogTopMain cf ns top).synced = some top ∧ a < top ∧ cf = false)) ∧
    (s.synced = none → (s.dialogTopMain cf ns top).synced = none ∨
      ((s.dialogTopMain cf ns top).synced = some top ∧ ¬ (cf = true ∧ ∃ j ∈ s.stored, top < j))) := by
  unfold HStore.dialogTopMain
  dsimp only
  generalize hB1 : (if s.stored.contains top = true then s else s.storeOutFresh top) = B1
  have f1y : B1.synced = s.synced := by rw [← hB1]; split <;> rfl
  have f1s : ∀ i, i ∈ B1.stored ↔ i ∈ s.stored ∨ i = top := fun i => by
    rw [← hB1]; split
    · rename_i hc
      constructor
      · exact Or.inl
      · rintro (h | rfl)
        · exact h
        · simpa using hc
    · simp [HStore.storeOutFresh]
  generalize hB2 : B1.clearAboveIf (s.clearsAbove top) top = B2
  have f2y : B2.synced = B1.synced := by rw [← hB2]; simp
  have f2s : B2.stored = B1.stored := by rw [← hB2]; simp
  generalize hB3 : (if cf = true then
      match listMin (B2.stored.filter (top < ·)) with
      | some lo => ({ B2 with holes := B2.holes ++ uncovered B2.holes lo topId } : HStore)
      | none => B2
    else B2) = B3
  have f3y : B3.synced = B2.synced := by
    rw [← hB3]; split
    · split <;> rfl
    · rfl
  have hany : B2.stored.any (top < ·) = true ↔ ∃ j ∈ s.stored, top < j := by
    rw [f2s]; simp only [List.any_eq_true, decide_eq_true_eq]
    constructor
    · rintro ⟨j, hj, hjt⟩
      rcases (f1s j).mp hj with hj | rfl
      · exact ⟨j, hj, hjt⟩
      · omega
    · rintro ⟨j, hj, hjt⟩; exact ⟨j, (f1s j).mpr (Or.inl hj), hjt⟩
  constructor
  · intro a ha
    have h2 : B2.synced = some a := by rw [f2y, f1y, ha]
    by_cases htk : B2.topTakesAnchor cf ns top = true
    · right
      simp only [htk, ↓reduceIte]
      unfold HStore.topTakesAnchor at htk
      rw [h2] at htk
      simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at htk
      exact ⟨trivial, htk.2, htk.1.1⟩
    · left
      simp only [htk, Bool.false_eq_true, ↓reduceIte]; rw [f3y, h2]
  · intro hn
    have h2 : B2.synced = none := by rw [f2y, f1y, hn]
    by_cases htk : B2.topTakesAnchor cf ns top = true
    · right
      simp only [htk, ↓reduceIte]
      refine ⟨trivial, fun ⟨hcf, j, hj, hjt⟩ => ?_⟩
      unfold HStore.topTakesAnchor at htk
      rw [h2] at htk
      simp only [hcf, ↓reduceIte, Bool.not_eq_true'] at htk
      rw [hany.mpr ⟨j, hj, hjt⟩] at htk; cases htk
    · left
      simp only [htk, Bool.false_eq_true, ↓reduceIte]; rw [f3y, h2]

/-- A dialog top's anchor as it was, or the top where it was not. -/
theorem dialogTopMain_synced_cases (s : HStore) (cf ns : Bool) (top : Nat) :
    (s.dialogTopMain cf ns top).synced = s.synced ∨
      ((s.dialogTopMain cf ns top).synced = some top ∧ s.synced ≠ some top) := by
  obtain ⟨y1, y2⟩ := dialogTopMain_synced s cf ns top
  cases hs : s.synced with
  | some a =>
    rcases y1 a hs with h | ⟨h, hat, _⟩
    · exact Or.inl h
    · exact Or.inr ⟨h, fun e => by simp only [Option.some.injEq] at e; omega⟩
  | none =>
    rcases y2 hs with h | ⟨h, _⟩
    · exact Or.inl h
    · exact Or.inr ⟨h, by simp⟩

@[simp] theorem dialogTopAll_marks (s : HStore) (m : Nat → List Space) (cf ns : Bool) (top : Nat) :
    (s.dialogTopAll m cf ns top).marks = s.marks := by
  unfold HStore.dialogTopAll
  dsimp only
  generalize hA1 : (if s.stored.contains top = true then s else s.storeOutAllFresh m top) = A1
  have g1 : A1.marks = s.marks := by rw [← hA1]; split <;> simp
  generalize hA2 : (A1.clearAboveIf (s.clearsAbove top) top).clearTagsAboveIf (s.clearsAbove top) top = A2
  have g2 : A2.marks = s.marks := by rw [← hA2]; simp [g1]
  generalize hA3 : (if cf = true then
      match listMin (A2.stored.filter (top < ·)) with
      | some lo => ({ A2 with holes := A2.holes ++ uncovered A2.holes lo topId } : HStore).addAllIn tagSpaces lo topId
      | none => A2
    else A2) = A3
  have g3 : A3.marks = s.marks := by
    rw [← hA3]; split
    · split
      · simp [g2]
      · exact g2
    · exact g2
  split
  · simp [g3]
  · exact g3

/-- A confirming chat's gap without an anchor (the account's reset of what it passes): every space holed from 1 to the
gap's top, the owed ids up to it no longer owed. Above it the agreement is M5's gap's; at or below it every id is under
the gap's hole but 0, which the server never has and a stored 0 would be holed or unverified (`confGhosts`). -/
theorem HInv.gapFresh {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer lo hi' : Nat}
    {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c) (hdrop : ∀ x ∈ drop, lo ≤ x ∧ x ≤ hi') (hlo : 1 ≤ lo)
    (hrc : c.reconciles = true) (hsn : (w.store peer).synced = none)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (({ w.store peer with
      behind := (w.store peer).behind.filter (hi' < ·) } : HStore).gapped 1 hi' w.nextId)).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered)
    (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let u : HStore := { s with behind := s.behind.filter (hi' < ·) }
  let W0 : HistoryWorld := { w' with stores := (w.setStore peer (gapStore s c.reconciles 1 hi')).stores }
  have h0 : HInv W0 := hi.gap hgo hc (fun x hx => ⟨by have := (hdrop x hx).1; omega, (hdrop x hx).2⟩) hchats hnext
    rfl hdel hgaps hans hspW
  have hst : ∀ q, w'.store q = if q = peer then (u.gapped 1 hi' w.nextId).raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer (u.gapped 1 hi' w.nextId).raised).stores := hstores
    have : w'.store q = (w.setStore peer (u.gapped 1 hi' w.nextId).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hst0 : ∀ q, W0.store q = if q = peer then gapStore s c.reconciles 1 hi' else w.store q :=
    fun q => store_setStore w peer q _
  have hXbeh : (u.gapped 1 hi' w.nextId).behind = s.behind.filter (hi' < ·) := by
    simp [HStore.gapped, u, s, hsn]
  refine h0.reshapeStale rfl rfl rfl rfl rfl (fun q i => ?_) (fun q => ?_) (fun r hr hgr => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; rw [hst0]; split at hb <;> rename_i hq <;> simp only [hq, ite_true, ite_false] at hb ⊢ <;> first | exact hb | (simp only [raised_behind] at hb; simpa [gapStore, u] using gapped_behind_sub hb) | (simp only [raised_behind] at hb; have := gapped_behind_sub hb; simp only [u, List.mem_filter] at this; simpa [gapStore] using this.1) | (simp only [X, raised_behind] at hb; simp only [gapStore]; cases hm : listMax S <;> first | (rw [(accountReset_none w.spacesOf s hm).2.2.1] at hb; cases hb) | (rw [(accountReset_some w.spacesOf s hm).2.2.1] at hb; cases hb)) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPast_facts w.spacesOf s top).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPastNoTop_facts s).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; exact (channelResetStoreAll_more w.spacesOf s how c.server hcond).2.1 b hb) | (simp_all [gapStore]; done))
  · rw [hst, hst0]; by_cases hq : q = peer
    · simp only [hq, ite_true]; simp [u, gapStore]
    · simp only [hq, ite_false]
  · rw [hst, hst0]; by_cases hq : q = peer
    · simp only [hq, ite_true]; simp [u, gapStore, hrc]
    · simp only [hq, ite_false]
  · have hr' : r ∈ w.answered := by rw [← hans]; exact hr
    have := hgo.records r hr'
    have : W0.gaps = w.gaps + 1 := hgaps
    omega
  · intro d hd i hh hu hb hclr
    have hd0 : d ∈ W0.chats := hd
    by_cases hdp : d.peer = peer
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_true] at hh hu hb ⊢
      rw [raised_stored, gapped_stored]
      have hh' : ¬ (u.gapped 1 hi' w.nextId).hole i := by rw [← hole_raised]; exact hh
      rw [raised_unverified, gapped_unverified] at hu
      rw [raised_behind, hXbeh] at hb
      have hW0 := h0.agrees d hd0 i
      rw [hst0] at hW0; simp only [hdp, ite_true] at hW0
      have hhole0 : ¬ (gapStore s c.reconciles 1 hi').hole i := fun h' => hh' (gapped_hole (by
        simp only [HStore.hole, gapStore, List.mem_append, List.mem_singleton] at h'
        rcases h' with ⟨x, hx | hx, h1⟩
        · exact Or.inl ⟨x, hx, h1⟩
        · subst hx; exact Or.inr h1))
      have hu0 : i ∉ (gapStore s c.reconciles 1 hi').unverified := by simpa [u, gapStore, hrc] using hu
      by_cases hbo : i ∈ s.behind
      · have hle : i ≤ hi' := Nat.le_of_not_lt fun hgt => hb (List.mem_filter.mpr ⟨hbo, by simpa using hgt⟩)
        have hi0 : i < 1 := Nat.lt_of_not_le fun h1 => hh' (gapped_hole (Or.inr ⟨h1, hle⟩))
        obtain ⟨d0, hd0m, rfl⟩ := List.mem_map.mp (by rw [← hchats]; exact hd)
        have hgp : (gapChat peer drop d0).peer = d0.peer := by simp only [gapChat]; split <;> rfl
        have hd0p : d0.peer = peer := by rw [← hgp]; exact hdp
        have hd0c : d0 = c := chat_unique hi.nodup hc hd0m hd0p
        have hon : i ∉ d0.server := fun h3 => by have := hi.pos d0 hd0m i h3; omega
        constructor
        · intro h3
          simp only [gapChat, hd0p, beq_self_eq_true, ite_true, List.mem_filter] at h3
          exact (hon h3.1).elim
        · intro h3
          exfalso
          have hr0 : d0.reconciles = true := by rw [hd0c]; exact hrc
          have hok0 := (hao.chat d0 hd0m).confGhosts hr0 i (by rw [hd0p]; exact h3) hon (Or.inl (by clr))
          rw [hd0p] at hok0
          rcases hok0.1 with h4 | h4
          · exact hh' (gapped_hole (Or.inl h4))
          · exact hu h4
      · exact hW0 hhole0 hu0 hbo (by clr)
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      have hW0 := h0.agrees d hd0 i
      rw [hst0] at hW0; simp only [hdp, ite_false] at hW0
      exact hW0 hh hu hb (by clr)

/-- A write after a gap (every record stale) that keeps every stored server id, stores only server ids anew, and may
drop stored ids the server lacks (the account reset's): the invariant, given the agreement and a channel's ghosts. -/
theorem HInv.resetStale {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps) (ha : w'.answered = w.answered)
    (hkeep : ∀ p i, i ∈ w.serverIds p → i ∈ (w.store p).stored → i ∈ (w'.store p).stored)
    (hnew : ∀ p i, i ∈ (w'.store p).stored → i ∈ (w.store p).stored ∨ i ∈ w.serverIds p)
    (hghost : ∀ c ∈ w.chats, c.reconciles = false → ∀ i ∈ (w'.store c.peer).stored, i ∉ c.server →
      i ∈ (w'.store c.peer).unverified)
    (hnorec : ∀ r ∈ w.answered, r.gaps ≠ w.gaps) (hmatch : HMatch w')
    (hsp : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp)
    (hbsub : ∀ p b, b ∈ (w'.store p).behind → b ∈ (w.store p).behind) : HInv w' := by
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  refine { clearedOff := hi.clearedOff_same hclw hc hn hbsub, nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos,
           fresh := by rw [hc, hn]; exact hi.fresh, storedFresh := ?_, deletedOff := ?_, agrees := hmatch,
           ghosts := ?_, records := ?_, stale := ?_ }
  · intro p i h; rw [hn]
    rcases hnew p i h with h' | h'
    · exact hi.storedFresh p i h'
    · exact ((hi.serverIds p).2 i h').2
  · intro p i h; rw [hd] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff p i h
    refine ⟨by rw [hsv]; exact h1, fun h' => ?_, by rw [hn]; exact h3⟩
    rcases hnew p i h' with h'' | h''
    · exact h2 h''
    · exact h1 h''
  · intro c hcm hr i h1 h2; rw [hc] at hcm; exact hghost c hcm hr i h1 h2
  · intro r hr hgr; rw [ha] at hr; rw [hg] at hgr; exact absurd hgr (hnorec r hr)
  · intro r hr; rw [ha] at hr
    have h := hi.stale r hr
    exact { ids := h.ids, real := h.real, inJust := h.inJust, next := by rw [hn]; exact h.next
            window := fun h1 h2 i hi' hsp' hlt hin => by
              rw [hsv] at hi'
              exact (h.window h1 h2 i hi' (spacesOf_congr hsp i ▸ hsp') hlt hin).imp id (hkeep _ i hi') }

/-- The account reset's main history with nothing left on the server: every id from 1 holed, no anchor, nothing owed. -/
theorem accountReset_none (m : Nat → List Space) (s : HStore) {server : List Nat} (h : listMax server = none) :
    (accountResetStoreAll m s server).stored = s.stored ∧ (accountResetStoreAll m s server).unverified = s.unverified ∧
      (accountResetStoreAll m s server).behind = [] ∧ (accountResetStoreAll m s server).synced = none ∧
      ∀ i, (accountResetStoreAll m s server).hole i ↔ s.hole i ∨ (1 ≤ i ∧ i ≤ topId) := by
  unfold accountResetStoreAll
  simp only [h]
  have e := addOthersEvery_mainEq
    ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } : HStore) 1 topId
  refine ⟨e.stored, e.unverified, e.behind, e.synced, fun i => ?_⟩
  rw [e.hole]
  simp only [HStore.hole]
  exact inHole_append_uncovered _ _ _ i

/-- The account reset's main history with the server's top `top`: the top stored, every stored id above it gone, every
id from 1 below it holed, the anchor at the top, nothing owed. -/
theorem accountReset_some (m : Nat → List Space) (s : HStore) {server : List Nat} {top : Nat}
    (h : listMax server = some top) :
    (∀ i, i ∈ (accountResetStoreAll m s server).stored ↔ (i ∈ s.stored ∨ i = top) ∧ i ≤ top) ∧
      (∀ i, i ∈ (accountResetStoreAll m s server).unverified ↔ i ∈ s.unverified ∧ i ≤ top) ∧
      (accountResetStoreAll m s server).behind = [] ∧ (accountResetStoreAll m s server).synced = some top ∧
      ∀ i, i < top → (s.hole i ∨ (1 ≤ i ∧ i ≤ topId)) → (accountResetStoreAll m s server).hole i := by
  unfold accountResetStoreAll
  simp only [h]
  generalize hB0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } : HStore) = B0
  have b0h : ∀ i, s.hole i ∨ (1 ≤ i ∧ i ≤ topId) → B0.hole i := fun i hh => by
    rw [← hB0]; simp only [HStore.hole]; exact (inHole_append_uncovered _ _ _ i).mpr hh
  have b0s : B0.stored = s.stored := by rw [← hB0]
  have b0u : B0.unverified = s.unverified := by rw [← hB0]
  have b0b : B0.behind = [] := by rw [← hB0]
  generalize hA0 : B0.addOthersEvery 1 topId = A0
  have e0 : MainEq A0 B0 := by rw [← hA0]; exact addOthersEvery_mainEq _ _ _
  generalize hA1 : (if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top) = A1
  have a1s : ∀ i, i ∈ A1.stored ↔ i ∈ s.stored ∨ i = top := fun i => by
    rw [← hA1]; split
    · rename_i hc
      rw [e0.stored, b0s]
      constructor
      · exact Or.inl
      · rintro (h' | rfl)
        · exact h'
        · rw [e0.stored, b0s] at hc; simpa using hc
    · rw [(storeOutAllFresh_mainEq _ _ _).stored]
      simp [HStore.storeOutFresh, e0.stored, b0s]
  have a1u : A1.unverified = s.unverified := by
    rw [← hA1]; split
    · rw [e0.unverified, b0u]
    · rw [(storeOutAllFresh_mainEq _ _ _).unverified]; simp [HStore.storeOutFresh, e0.unverified, b0u]
  have a1b : A1.behind = [] := by
    rw [← hA1]; split
    · rw [e0.behind, b0b]
    · rw [(storeOutAllFresh_mainEq _ _ _).behind]; simp [HStore.storeOutFresh, e0.behind, b0b]
  have a1h : ∀ i, B0.hole i → A1.hole i := fun i hh => by
    rw [← hA1]; split
    · exact (e0.hole i).mpr hh
    · rw [(storeOutAllFresh_mainEq _ _ _).hole]
      simp only [HStore.hole, HStore.storeOutFresh]
      exact (inHole_append_uncovered _ _ _ i).mpr (Or.inl ((e0.hole i).mpr hh))
  have e := removeTags_mainEq
    ({ A1 with
        stored := A1.stored.filter (· ≤ top)
        holes := subtractRange A1.holes top topId
        unverified := A1.unverified.filter (· ≤ top)
        synced := some top } : HStore) top topId
  refine ⟨fun i => ?_, fun i => ?_, ?_, ?_, fun i hlt hh => ?_⟩
  · rw [e.stored]; simp only [List.mem_filter, decide_eq_true_eq]; rw [a1s]
  · rw [e.unverified]; simp only [List.mem_filter, decide_eq_true_eq]; rw [a1u]
  · rw [e.behind]; exact a1b
  · rw [e.synced]
  · rw [e.hole]
    simp only [HStore.hole]
    refine (inHole_subtract _ _ _ i).mpr ⟨a1h i (b0h i hh), by omega⟩

/-- The stale-answer reset's write (`accountResetPastStoreAll`): the top stored and nothing else stored, unverified or
owed changes; the anchor the newest stored id; an old hole and every id of `[1, topId]` stay under a hole (nothing is
cleared above the top; the clause's case split on the top is its users'). -/
theorem accountResetPast_facts (m : Nat → List Space) (s : HStore) (top : Nat) :
    (∀ i, i ∈ (accountResetPastStoreAll m s top).stored ↔ i ∈ s.stored ∨ i = top) ∧
    (accountResetPastStoreAll m s top).unverified = s.unverified ∧
    (accountResetPastStoreAll m s top).behind = s.behind ∧
    (accountResetPastStoreAll m s top).synced = some ((listMax (accountResetPastStoreAll m s top).stored).getD top) ∧
    ∀ i, (s.hole i ∨ (1 ≤ i ∧ i ≤ topId)) → (i < top ∨ ∃ j ∈ s.stored, top < j) →
      (accountResetPastStoreAll m s top).hole i := by
  unfold accountResetPastStoreAll
  dsimp only
  generalize hB0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore) = B0
  have b0h : ∀ i, s.hole i ∨ (1 ≤ i ∧ i ≤ topId) → B0.hole i := fun i hh => by
    rw [← hB0]; simp only [HStore.hole]; exact (inHole_append_uncovered _ _ _ i).mpr hh
  have b0s : B0.stored = s.stored := by rw [← hB0]
  have b0u : B0.unverified = s.unverified := by rw [← hB0]
  have b0b : B0.behind = s.behind := by rw [← hB0]
  generalize hA0 : B0.addOthersEvery 1 topId = A0
  have e0 : MainEq A0 B0 := by rw [← hA0]; exact addOthersEvery_mainEq _ _ _
  generalize hA1 : (if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top) = A1
  have a1s : ∀ i, i ∈ A1.stored ↔ i ∈ s.stored ∨ i = top := fun i => by
    rw [← hA1]; split
    · rename_i hc
      rw [e0.stored, b0s]
      constructor
      · exact Or.inl
      · rintro (h' | rfl)
        · exact h'
        · rw [e0.stored, b0s] at hc; simpa using hc
    · rw [(storeOutAllFresh_mainEq _ _ _).stored]
      simp [HStore.storeOutFresh, e0.stored, b0s]
  have a1u : A1.unverified = s.unverified := by
    rw [← hA1]; split
    · rw [e0.unverified, b0u]
    · rw [(storeOutAllFresh_mainEq _ _ _).unverified]; simp [HStore.storeOutFresh, e0.unverified, b0u]
  have a1b : A1.behind = s.behind := by
    rw [← hA1]; split
    · rw [e0.behind, b0b]
    · rw [(storeOutAllFresh_mainEq _ _ _).behind]; simp [HStore.storeOutFresh, e0.behind, b0b]
  have a1h : ∀ i, B0.hole i → A1.hole i := fun i hh => by
    rw [← hA1]; split
    · exact (e0.hole i).mpr hh
    · rw [(storeOutAllFresh_mainEq _ _ _).hole]
      simp only [HStore.hole, HStore.storeOutFresh]
      exact (inHole_append_uncovered _ _ _ i).mpr (Or.inl ((e0.hole i).mpr hh))
  refine ⟨fun i => a1s i, a1u, a1b, rfl, fun i hh _ => ?_⟩
  show HStore.hole { A1 with synced := _ } i
  simpa [HStore.hole] using a1h i (b0h i hh)

@[simp] theorem accountResetPastStoreAll_marks (m : Nat → List Space) (s : HStore) (top : Nat) :
    (accountResetPastStoreAll m s top).marks = s.marks := by
  unfold accountResetPastStoreAll
  dsimp only
  split <;> simp [HStore.storeOutAllFresh]

/-- A confirming chat's account reset (`.tooLong`'s write on a confirming chat, `accountResetStoreAll`): M5's gap over
every id the server may drop, then the reset's write, which keeps every stored server id at or below the top and drops
what the server lacks above it. Below the top only 0 lies outside its hole, which the server never has and a stored 0
would be holed or unverified (`confGhosts`). -/
theorem HInv.accountReset {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer : Nat}
    {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = true)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer
      (accountResetStoreAll w.spacesOf (w.store peer) (c.server.filter (!drop.contains ·)))).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered)
    (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let S := c.server.filter (!drop.contains ·)
  let X := accountResetStoreAll w.spacesOf s S
  let H := max topId ((listMax drop).getD 0)
  let W0 : HistoryWorld := { w' with stores := (w.setStore peer (gapStore s c.reconciles 0 H)).stores }
  have hdropH : ∀ x ∈ drop, 0 ≤ x ∧ x ≤ H := fun x hx => by
    refine ⟨Nat.zero_le _, ?_⟩
    cases hm : listMax drop with
    | none => rw [listMax_none hm] at hx; cases hx
    | some t => have := listMax_ge hm x hx; simp only [H, hm, Option.getD_some]; omega
  have h0 : HInv W0 := hi.gap hgo hc hdropH hchats hnext rfl hdel hgaps hans hspW
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hst0 : ∀ q, W0.store q = if q = peer then gapStore s c.reconciles 0 H else w.store q :=
    fun q => store_setStore w peer q _
  have hsv0 : ∀ q, W0.serverIds q = w'.serverIds q := fun q => rfl
  have hSsub : ∀ i ∈ S, i ∈ c.server := fun i hi' => (List.mem_filter.mp hi').1
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := hao.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  -- the chat after the gap and the reset, by its peer
  have hcW : ∀ d ∈ w'.chats, d.peer = peer → d = { c with server := S } := by
    intro d hd hdp
    rw [hchats] at hd
    obtain ⟨d0, hd0, rfl⟩ := List.mem_map.mp hd
    have hgp : (gapChat peer drop d0).peer = d0.peer := by simp only [gapChat]; split <;> rfl
    have hd0p : d0.peer = peer := by rw [← hgp]; exact hdp
    have hd0c : d0 = c := chat_unique hi.nodup hc hd0 hd0p
    subst hd0c
    simp [gapChat, hd0p, S]
  -- a stored id of the chat the server lacks after the reset, not the top: holed in it or unverified
  have hghostX : ∀ i ∈ s.stored, i ∉ S → (∀ t, listMax S = some t → i < t) →
      X.hole i ∨ i ∈ X.unverified := by
    intro i his hiS hlt
    by_cases hic : i ∈ c.server
    · have h1 := hpos i hic
      have h2 := htopc i hic
      left
      cases hm : listMax S with
      | none => exact ((accountReset_none w.spacesOf s hm).2.2.2.2 i).mpr (Or.inr ⟨h1, h2⟩)
      | some t => exact (accountReset_some w.spacesOf s hm).2.2.2.2 i (hlt t hm) (Or.inr ⟨h1, h2⟩)
    · by_cases hcl : (peer, i) ∈ w.cleared
      · -- a history-clear top: under the reset's hole from 1
        obtain ⟨-, -, hc1, hc2, -⟩ := hi.clearedOff _ hcl
        left
        cases hm : listMax S with
        | none => exact ((accountReset_none w.spacesOf s hm).2.2.2.2 i).mpr (Or.inr ⟨hc1, hc2⟩)
        | some t => exact (accountReset_some w.spacesOf s hm).2.2.2.2 i (hlt t hm) (Or.inr ⟨hc1, hc2⟩)
      have hg := (hok.confGhosts hrc i his hic (Or.inl hcl)).1
      cases hm : listMax S with
      | none =>
        obtain ⟨_, hu, _, _, hh⟩ := accountReset_none w.spacesOf s hm
        rcases hg with h' | h'
        · exact Or.inl ((hh i).mpr (Or.inl h'))
        · exact Or.inr (by rw [hu]; exact h')
      | some t =>
        obtain ⟨_, hu, _, _, hh⟩ := accountReset_some w.spacesOf s hm
        rcases hg with h' | h'
        · exact Or.inl (hh i (hlt t hm) (Or.inl h'))
        · exact Or.inr ((hu i).mpr ⟨h', Nat.le_of_lt (hlt t hm)⟩)
  have hcs : w.serverIds peer = c.server := by rw [← hcp]; exact serverIds_of_mem hi.nodup hcm
  have hsvS : ∀ i, i ∈ w'.serverIds peer ↔ i ∈ S := fun i => by
    rw [serverIds_gapChat hchats peer i, hcs]; simp [S, List.mem_filter]
  have hXr : X.raised.stored = X.stored := raised_stored X
  refine h0.resetStale rfl rfl rfl rfl rfl (fun q i hs h' => ?_) (fun q i h' => ?_) (fun d hd hr i h1 h2 => ?_)
    (fun r hr => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; rw [hst0]; split at hb <;> rename_i hq <;> simp only [hq, ite_true, ite_false] at hb ⊢ <;> first | exact hb | (simp only [raised_behind] at hb; simpa [gapStore, u] using gapped_behind_sub hb) | (simp only [raised_behind] at hb; have := gapped_behind_sub hb; simp only [u, List.mem_filter] at this; simpa [gapStore] using this.1) | (simp only [X, raised_behind] at hb; simp only [gapStore]; cases hm : listMax S <;> first | (rw [(accountReset_none w.spacesOf s hm).2.2.1] at hb; cases hb) | (rw [(accountReset_some w.spacesOf s hm).2.2.1] at hb; cases hb)) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPast_facts w.spacesOf s top).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPastNoTop_facts s).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; exact (channelResetStoreAll_more w.spacesOf s how c.server hcond).2.1 b hb) | (simp_all [gapStore]; done))
  · -- a stored server id stays stored
    rw [hst]; rw [hst0] at h'
    split
    · rename_i hq; subst hq
      simp only [ite_true] at h'
      rw [raised_stored]
      have h'' : i ∈ s.stored := by simpa [gapStore] using h'
      have hiS : i ∈ S := (hsvS i).mp hs
      cases hm : listMax S with
      | none => rw [listMax_none hm] at hiS; cases hiS
      | some t => exact ((accountReset_some w.spacesOf s hm).1 i).mpr ⟨Or.inl h'', listMax_ge hm i hiS⟩
    · rename_i hq; simp only [hq, ite_false] at h'; exact h'
  · -- a stored id was stored before or is the server's top
    rw [hst] at h'; rw [hst0]
    split at h'
    · rename_i hq; subst hq
      simp only [ite_true]
      rw [raised_stored] at h'
      cases hm : listMax S with
      | none =>
        rw [(accountReset_none w.spacesOf s hm).1] at h'
        exact Or.inl (by simpa [gapStore] using h')
      | some t =>
        rcases ((accountReset_some w.spacesOf s hm).1 i).mp h' with ⟨h'' | rfl, _⟩
        · exact Or.inl (by simpa [gapStore] using h'')
        · exact Or.inr ((hsvS _).mpr (listMax_mem hm))
    · rename_i hq; simp only [hq, ite_false]; exact Or.inl h'
  · -- a channel's ghosts: another chat's store is the same
    by_cases hdp : d.peer = peer
    · rw [hcW d hd hdp] at hr; simp only at hr; rw [hrc] at hr; cases hr
    · have := h0.ghosts d hd hr i (by rw [hst0]; simp only [hdp, ite_false]; rw [hst] at h1; simpa [hdp] using h1) h2
      rw [hst0] at this; simp only [hdp, ite_false] at this
      rw [hst]; simpa [hdp] using this
  · have hr' : r ∈ w.answered := by rw [← hans]; exact hr
    have := hgo.records r hr'
    have : W0.gaps = w.gaps + 1 := hgaps
    omega
  · -- the agreement
    intro d hd i hh hu hb hclr
    by_cases hdp : d.peer = peer
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_true] at hh hu hb ⊢
      rw [hole_raised] at hh
      rw [raised_unverified] at hu
      rw [raised_stored]
      rw [hcW d hd hdp]
      cases hm : listMax S with
      | none =>
        obtain ⟨hs, _, _, _, _⟩ := accountReset_none w.spacesOf s hm
        rw [listMax_none hm, hs]
        constructor
        · intro h'; cases h'
        · intro h'
          exfalso
          rcases hghostX i h' (by rw [listMax_none hm]; simp) (fun t ht => by rw [hm] at ht; cases ht) with h3 | h3
          · exact hh h3
          · exact hu h3
      | some t =>
        obtain ⟨hs, _, _, _, hho⟩ := accountReset_some w.spacesOf s hm
        have htS := listMax_mem hm
        have hge := listMax_ge hm
        constructor
        · intro hiS
          by_cases hit : i = t
          · exact (hs i).mpr ⟨Or.inr hit, by omega⟩
          · exfalso
            have hlt : i < t := Nat.lt_of_le_of_ne (hge i hiS) hit
            exact hh (hho i hlt (Or.inr ⟨hpos i (hSsub i hiS), htopc i (hSsub i hiS)⟩))
        · intro h'
          obtain ⟨h1 | rfl, hle⟩ := (hs i).mp h'
          · by_cases hiS : i ∈ S
            · exact hiS
            · exfalso
              rcases hghostX i h1 hiS (fun t' ht' => by
                rw [hm] at ht'; simp only [Option.some.injEq] at ht'; subst ht'
                exact Nat.lt_of_le_of_ne hle (fun e => hiS (e ▸ htS))) with h3 | h3
              · exact hh h3
              · exact hu h3
          · exact htS
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      have hW0 := h0.agrees d hd i
      rw [hst0] at hW0; simp only [hdp, ite_false] at hW0
      exact hW0 hh hu hb (by clr)

theorem map_gapChat_nil (l : List HChat) (peer : Nat) : l.map (gapChat peer []) = l := by
  induction l with
  | nil => rfl
  | cons d l ih =>
    simp only [List.map_cons, ih]
    unfold gapChat; split <;> cases d <;> simp

/-- The `.resetPast` move's condition: a confirming chat, its top a server id, every server id above the top stored or
owed. -/
theorem resetPast_cond {c : HChat} {s : HStore} {top : Nat}
    (h : (c.reconciles && c.server.contains top &&
      c.server.all (fun i => decide (i ≤ top) || s.stored.contains i || s.behind.contains i)) = true) :
    c.reconciles = true ∧ top ∈ c.server ∧ ∀ i ∈ c.server, top < i → i ∈ s.stored ∨ i ∈ s.behind := by
  simp only [Bool.and_eq_true, List.all_eq_true] at h
  obtain ⟨⟨h1, h2⟩, h3⟩ := h
  refine ⟨h1, by simpa using h2, fun i hi hlt => ?_⟩
  have := h3 i hi
  by_cases ha : i ∈ s.stored
  · exact Or.inl ha
  · by_cases hb : i ∈ s.behind
    · exact Or.inr hb
    · exfalso; simp [ha, hb] at this; omega

/-- A confirming chat's account reset with an answer older than the store (`.resetPast`, `accountResetPastStoreAll`):
M5's gap over every id, then the write, which keeps every stored id and stores the answer's top. Every server id above
the top is stored or owed (the move's condition), so the ids it leaves outside its holes agree. -/
theorem HInv.resetPast {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer top : Nat}
    {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = true) (htop : top ∈ c.server)
    (hpast : ∀ i ∈ c.server, top < i → i ∈ (w.store peer).stored ∨ i ∈ (w.store peer).behind)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (accountResetPastStoreAll w.spacesOf (w.store peer) top)).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered)
    (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let X := accountResetPastStoreAll w.spacesOf s top
  let W0 : HistoryWorld := { w' with stores := (w.setStore peer (gapStore s c.reconciles 0 topId)).stores }
  have hmap : W0.chats = w.chats.map (gapChat peer []) := by
    show w'.chats = _
    rw [hchats, map_gapChat_nil]
  have h0 : HInv W0 := hi.gap hgo hc (fun x hx => by cases hx) hmap hnext rfl hdel hgaps hans hspW
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hst0 : ∀ q, W0.store q = if q = peer then gapStore s c.reconciles 0 topId else w.store q :=
    fun q => store_setStore w peer q _
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := hao.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  obtain ⟨xs, xu, xb, _, xh⟩ := accountResetPast_facts w.spacesOf s top
  have hcs : w.serverIds peer = c.server := by rw [← hcp]; exact serverIds_of_mem hi.nodup hcm
  have hsv : ∀ q, W0.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, W0, hchats]
  have hcW : ∀ d ∈ w'.chats, d.peer = peer → d = c := by
    intro d hd hdp
    rw [hchats] at hd
    exact chat_unique hi.nodup hc hd hdp
  refine h0.resetStale rfl rfl rfl rfl rfl (fun q i hs h' => ?_) (fun q i h' => ?_) (fun d hd hr i h1 h2 => ?_)
    (fun r hr => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; rw [hst0]; split at hb <;> rename_i hq <;> simp only [hq, ite_true, ite_false] at hb ⊢ <;> first | exact hb | (simp only [raised_behind] at hb; simpa [gapStore, u] using gapped_behind_sub hb) | (simp only [raised_behind] at hb; have := gapped_behind_sub hb; simp only [u, List.mem_filter] at this; simpa [gapStore] using this.1) | (simp only [X, raised_behind] at hb; simp only [gapStore]; cases hm : listMax S <;> first | (rw [(accountReset_none w.spacesOf s hm).2.2.1] at hb; cases hb) | (rw [(accountReset_some w.spacesOf s hm).2.2.1] at hb; cases hb)) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPast_facts w.spacesOf s top).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPastNoTop_facts s).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; exact (channelResetStoreAll_more w.spacesOf s how c.server hcond).2.1 b hb) | (simp_all [gapStore]; done))
  · -- a stored server id stays stored
    rw [hst]; rw [hst0] at h'
    split
    · rename_i hq; subst hq
      simp only [ite_true] at h'
      rw [raised_stored]
      exact (xs i).mpr (Or.inl (by simpa [gapStore] using h'))
    · rename_i hq; simp only [hq, ite_false] at h'; exact h'
  · -- a stored id was stored before or is the answer's top
    rw [hst] at h'; rw [hst0]
    split at h'
    · rename_i hq; subst hq
      simp only [ite_true]
      rw [raised_stored] at h'
      rcases (xs i).mp h' with h'' | rfl
      · exact Or.inl (by simpa [gapStore] using h'')
      · exact Or.inr (by rw [hsv, hcs]; exact htop)
    · rename_i hq; simp only [hq, ite_false]; exact Or.inl h'
  · -- a channel's ghosts: another chat's store is the same
    by_cases hdp : d.peer = peer
    · have hd' : d ∈ w'.chats := hd
      rw [hcW d hd' hdp] at hr; rw [hrc] at hr; cases hr
    · have := h0.ghosts d hd hr i (by rw [hst0]; simp only [hdp, ite_false]; rw [hst] at h1; simpa [hdp] using h1) h2
      rw [hst0] at this; simp only [hdp, ite_false] at this
      rw [hst]; simpa [hdp] using this
  · have hr' : r ∈ w.answered := by rw [← hans]; exact hr
    have := hgo.records r hr'
    have : W0.gaps = w.gaps + 1 := hgaps
    omega
  · -- the agreement
    intro d hd i hh hu hb hclr
    by_cases hdp : d.peer = peer
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_true] at hh hu hb ⊢
      rw [hole_raised] at hh
      rw [raised_unverified] at hu
      rw [raised_behind] at hb
      rw [raised_stored]
      rw [hcW d hd hdp]
      rw [xb] at hb
      rw [xu] at hu
      constructor
      · intro hic
        rcases Nat.lt_trichotomy i top with hlt | heq | hgt
        · exact absurd (xh i (Or.inr ⟨hpos i hic, htopc i hic⟩) (Or.inl hlt)) hh
        · exact (xs i).mpr (Or.inr heq)
        · rcases hpast i hic hgt with h' | h'
          · exact (xs i).mpr (Or.inl h')
          · exact absurd h' hb
      · intro h'
        rcases (xs i).mp h' with his | rfl
        · by_cases hic : i ∈ c.server
          · exact hic
          · exfalso
            rcases (hok.confGhosts hrc i his hic (Or.inl (by clr))).1 with h3 | h3
            · refine hh (xh i (Or.inl h3) ?_)
              rcases Nat.lt_trichotomy i top with hlt | heq | hgt
              · exact Or.inl hlt
              · exact absurd (heq ▸ htop) hic
              · exact Or.inr ⟨i, his, hgt⟩
            · exact hu h3
        · exact htop
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      have hW0 := h0.agrees d hd i
      rw [hst0] at hW0; simp only [hdp, ite_false] at hW0
      exact hW0 hh hu hb (by clr)

/-- The no-top stale-answer reset's write (`accountResetPastNoTopAll`): nothing stored, unverified or owed changes; the
anchor the newest stored id; an old hole and every id of `[1, topId]` are under a hole. -/
theorem accountResetPastNoTop_facts (s : HStore) :
    (accountResetPastNoTopAll s).stored = s.stored ∧ (accountResetPastNoTopAll s).unverified = s.unverified ∧
    (accountResetPastNoTopAll s).behind = s.behind ∧ (accountResetPastNoTopAll s).synced = listMax s.stored ∧
    ∀ i, (s.hole i ∨ (1 ≤ i ∧ i ≤ topId)) → (accountResetPastNoTopAll s).hole i := by
  unfold accountResetPastNoTopAll
  dsimp only
  have e0 := addOthersEvery_mainEq ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore) 1 topId
  refine ⟨e0.stored, e0.unverified, e0.behind, by show listMax _ = _; rw [e0.stored], fun i hh => ?_⟩
  have h0 : HStore.hole ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore) i := by
    simp only [HStore.hole]; exact (inHole_append_uncovered _ _ _ i).mpr hh
  have := (e0.hole i).mpr h0
  simpa [HStore.hole] using this

@[simp] theorem accountResetPastNoTopAll_marks (s : HStore) : (accountResetPastNoTopAll s).marks = s.marks := by
  unfold accountResetPastNoTopAll
  simp

/-- The `.resetPastNoTop` move's condition: a confirming chat whose every server id is stored or owed. -/
theorem resetPastNoTop_cond {c : HChat} {s : HStore}
    (h : (c.reconciles && c.server.all (fun i => s.stored.contains i || s.behind.contains i)) = true) :
    c.reconciles = true ∧ ∀ i ∈ c.server, i ∈ s.stored ∨ i ∈ s.behind := by
  simp only [Bool.and_eq_true, List.all_eq_true] at h
  obtain ⟨h1, h2⟩ := h
  refine ⟨h1, fun i hi => ?_⟩
  have := h2 i hi
  by_cases ha : i ∈ s.stored
  · exact Or.inl ha
  · by_cases hb : i ∈ s.behind
    · exact Or.inr hb
    · exfalso; simp [ha, hb] at this

/-- A confirming chat's account reset with an answer older than the store and no top (`.resetPastNoTop`): M5's gap over
every id, then the write, which keeps every stored id; every server id lies under the reset's hole. -/
theorem HInv.resetPastNoTop {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer : Nat}
    {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = true)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (accountResetPastNoTopAll (w.store peer))).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered)
    (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let X := accountResetPastNoTopAll s
  let W0 : HistoryWorld := { w' with stores := (w.setStore peer (gapStore s c.reconciles 0 topId)).stores }
  have hmap : W0.chats = w.chats.map (gapChat peer []) := by
    show w'.chats = _
    rw [hchats, map_gapChat_nil]
  have h0 : HInv W0 := hi.gap hgo hc (fun x hx => by cases hx) hmap hnext rfl hdel hgaps hans hspW
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hst0 : ∀ q, W0.store q = if q = peer then gapStore s c.reconciles 0 topId else w.store q :=
    fun q => store_setStore w peer q _
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := hao.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  obtain ⟨xs, xu, xb, _, xh⟩ := accountResetPastNoTop_facts s
  have hcW : ∀ d ∈ w'.chats, d.peer = peer → d = c := by
    intro d hd hdp
    rw [hchats] at hd
    exact chat_unique hi.nodup hc hd hdp
  refine h0.resetStale rfl rfl rfl rfl rfl (fun q i _ h' => ?_) (fun q i h' => ?_) (fun d hd hr i h1 h2 => ?_)
    (fun r hr => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; rw [hst0]; split at hb <;> rename_i hq <;> simp only [hq, ite_true, ite_false] at hb ⊢ <;> first | exact hb | (simp only [raised_behind] at hb; simpa [gapStore, u] using gapped_behind_sub hb) | (simp only [raised_behind] at hb; have := gapped_behind_sub hb; simp only [u, List.mem_filter] at this; simpa [gapStore] using this.1) | (simp only [X, raised_behind] at hb; simp only [gapStore]; cases hm : listMax S <;> first | (rw [(accountReset_none w.spacesOf s hm).2.2.1] at hb; cases hb) | (rw [(accountReset_some w.spacesOf s hm).2.2.1] at hb; cases hb)) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPast_facts w.spacesOf s top).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPastNoTop_facts s).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; exact (channelResetStoreAll_more w.spacesOf s how c.server hcond).2.1 b hb) | (simp_all [gapStore]; done))
  · -- a stored server id stays stored
    rw [hst]; rw [hst0] at h'
    split
    · rename_i hq; subst hq
      simp only [ite_true] at h'
      rw [raised_stored, xs]
      simpa [gapStore] using h'
    · rename_i hq; simp only [hq, ite_false] at h'; exact h'
  · -- nothing is stored anew
    rw [hst] at h'; rw [hst0]
    split at h'
    · rename_i hq; subst hq
      simp only [ite_true]
      rw [raised_stored, xs] at h'
      exact Or.inl (by simpa [gapStore] using h')
    · rename_i hq; simp only [hq, ite_false]; exact Or.inl h'
  · -- a channel's ghosts: another chat's store is the same
    by_cases hdp : d.peer = peer
    · have hd' : d ∈ w'.chats := hd
      rw [hcW d hd' hdp] at hr; rw [hrc] at hr; cases hr
    · have := h0.ghosts d hd hr i (by rw [hst0]; simp only [hdp, ite_false]; rw [hst] at h1; simpa [hdp] using h1) h2
      rw [hst0] at this; simp only [hdp, ite_false] at this
      rw [hst]; simpa [hdp] using this
  · have hr' : r ∈ w.answered := by rw [← hans]; exact hr
    have := hgo.records r hr'
    have : W0.gaps = w.gaps + 1 := hgaps
    omega
  · -- the agreement
    intro d hd i hh hu hb hclr
    by_cases hdp : d.peer = peer
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_true] at hh hu hb ⊢
      rw [hole_raised] at hh
      rw [raised_unverified, xu] at hu
      rw [raised_stored, xs]
      rw [hcW d hd hdp]
      constructor
      · intro hic
        exact absurd (xh i (Or.inr ⟨hpos i hic, htopc i hic⟩)) hh
      · intro his
        by_cases hic : i ∈ c.server
        · exact hic
        · exfalso
          rcases (hok.confGhosts hrc i his hic (Or.inl (by clr))).1 with h3 | h3
          · exact hh (xh i (Or.inl h3))
          · exact hu h3
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      have hW0 := h0.agrees d hd i
      rw [hst0] at hW0; simp only [hdp, ite_false] at hW0
      exact hW0 hh hu hb (by clr)

/-! ### A channel's account reset (`.channelReset`) -/

/-- The `.channelReset` move's condition, by way (`channelResetEnabled`): the answer's top a server id and every server
id above it owed, or for `past` stored or owed; for `dropAnchor` every server id owed. -/
def ChannelResetCond (server : List Nat) (s : HStore) : ChannelResetHow → Prop
  | .unlisted => True
  | .past top => top ∈ server ∧ ∀ i ∈ server, top < i → i ∈ s.stored ∨ i ∈ s.behind
  | .atAnswer top => top ∈ server ∧ ∀ i ∈ server, top < i → i ∈ s.behind
  | .ahead top => top ∈ server ∧ ∀ i ∈ server, top < i → i ∈ s.behind
  | .fresh top => top ∈ server ∧ ∀ i ∈ server, top < i → i ∈ s.behind
  | .dropAnchor => ∀ i ∈ server, i ∈ s.behind

theorem channelReset_cond_owed {server : List Nat} {s : HStore} {top : Nat}
    (h : (server.contains top && server.all fun i => decide (i ≤ top) || s.behind.contains i) = true) :
    top ∈ server ∧ ∀ i ∈ server, top < i → i ∈ s.behind := by
  simp only [Bool.and_eq_true, List.all_eq_true] at h
  obtain ⟨h1, h2⟩ := h
  refine ⟨by simpa using h1, fun i hi hlt => ?_⟩
  have := h2 i hi
  by_cases hb : i ∈ s.behind
  · exact hb
  · exfalso; simp [hb] at this; omega

theorem channelReset_cond {server : List Nat} {s : HStore} {how : ChannelResetHow}
    (h : channelResetEnabled server s how = true) : ChannelResetCond server s how := by
  cases how with
  | unlisted => trivial
  | past top =>
    simp only [channelResetEnabled, Bool.and_eq_true, List.all_eq_true] at h
    obtain ⟨h1, h2⟩ := h
    show top ∈ server ∧ ∀ i ∈ server, top < i → i ∈ s.stored ∨ i ∈ s.behind
    refine ⟨by simpa using h1, fun i hi hlt => ?_⟩
    have := h2 i hi
    by_cases ha : i ∈ s.stored
    · exact Or.inl ha
    · by_cases hb : i ∈ s.behind
      · exact Or.inr hb
      · exfalso; simp [ha, hb] at this; omega
  | atAnswer top => exact channelReset_cond_owed h
  | ahead top => exact channelReset_cond_owed h
  | fresh top => exact channelReset_cond_owed h
  | dropAnchor =>
    simp only [channelResetEnabled, List.all_eq_true] at h
    exact fun i hi => by simpa using h i hi

/-- The reset's hole on a channel (`channelResetHoles`): nothing stored, unverified, owed or anchored changes; an old
hole and every id of `[1, topId]` are under a hole. -/
theorem channelResetHoles_facts (s : HStore) :
    (channelResetHoles s).stored = s.stored ∧ (channelResetHoles s).unverified = s.unverified ∧
    (channelResetHoles s).behind = s.behind ∧ (channelResetHoles s).synced = s.synced ∧
    ∀ i, (s.hole i ∨ (1 ≤ i ∧ i ≤ topId)) → (channelResetHoles s).hole i := by
  unfold channelResetHoles
  have e0 := addOthersEvery_mainEq ({ s with holes := s.holes ++ uncovered s.holes 1 topId } : HStore) 1 topId
  refine ⟨e0.stored, e0.unverified, e0.behind, e0.synced, fun i hh => ?_⟩
  have h0 : HStore.hole ({ s with holes := s.holes ++ uncovered s.holes 1 topId } : HStore) i := by
    simp only [HStore.hole]; exact (inHole_append_uncovered _ _ _ i).mpr hh
  exact (e0.hole i).mpr h0

/-- The answer's top stored onto `s0` (`channelResetTop`), then the holes from it up cleared in the main history and
every tag when `c` (`.UpperHistoryBlock`, `clearHolesAboveStoredTops`). -/
def chTopClear (m : Nat → List Space) (s0 : HStore) (c : Bool) (top : Nat) : HStore :=
  ((channelResetTop m s0 top).clearAboveIf c top).clearTagsAboveIf c top

/-- `chTopClear`: the top stored and nothing else stored, unverified, owed or anchored changes; a hole below the top
stays, and every hole while something is stored above the top or without the clear. -/
theorem chTopClear_facts (m : Nat → List Space) (s0 : HStore) (c : Bool) (top : Nat) :
    (∀ i, i ∈ (chTopClear m s0 c top).stored ↔ i ∈ s0.stored ∨ i = top) ∧
    (chTopClear m s0 c top).unverified = s0.unverified ∧ (chTopClear m s0 c top).behind = s0.behind ∧
    (chTopClear m s0 c top).synced = s0.synced ∧
    ∀ i, s0.hole i → (i < top ∨ (∃ j ∈ s0.stored, top < j) ∨ c = false) → (chTopClear m s0 c top).hole i := by
  unfold chTopClear
  generalize hA1 : channelResetTop m s0 top = A1
  have a1s : ∀ i, i ∈ A1.stored ↔ i ∈ s0.stored ∨ i = top := fun i => by
    rw [← hA1]; unfold channelResetTop; split
    · rename_i hc
      constructor
      · exact Or.inl
      · rintro (h' | rfl)
        · exact h'
        · simpa using hc
    · rw [(storeOutAllFresh_mainEq _ _ _).stored]
      simp [HStore.storeOutFresh]
  have a1e : A1.unverified = s0.unverified ∧ A1.behind = s0.behind ∧ A1.synced = s0.synced := by
    rw [← hA1]; unfold channelResetTop; split
    · exact ⟨rfl, rfl, rfl⟩
    · have e := storeOutAllFresh_mainEq s0 m top
      exact ⟨by rw [e.unverified]; rfl, by rw [e.behind]; rfl, by rw [e.synced]; rfl⟩
  have a1h : ∀ i, s0.hole i → A1.hole i := fun i hh => by
    rw [← hA1]; unfold channelResetTop; split
    · exact hh
    · rw [(storeOutAllFresh_mainEq _ _ _).hole]
      simp only [HStore.hole, HStore.storeOutFresh]
      exact (inHole_append_uncovered _ _ _ i).mpr (Or.inl hh)
  have e2 := clearTagsAboveIf_mainEq (A1.clearAboveIf c top) c top
  refine ⟨fun i => ?_, ?_, ?_, ?_, fun i hh hk => ?_⟩
  · rw [e2.stored, clearAboveIf_stored]; exact a1s i
  · rw [e2.unverified, clearAboveIf_unverified]; exact a1e.1
  · rw [e2.behind, clearAboveIf_behind]; exact a1e.2.1
  · rw [e2.synced, clearAboveIf_synced]; exact a1e.2.2
  · refine (e2.hole i).mpr ?_
    rcases hk with hk | ⟨j, hj, hjt⟩ | hc
    · exact clearAboveIf_hole_keep (a1h i hh) (Or.inl hk)
    · exact clearAboveIf_hole_keep (a1h i hh) (Or.inr ⟨j, (a1s j).mpr (Or.inl hj), hjt⟩)
    · subst hc; exact a1h i hh

theorem channelResetStoreAll_unlisted (m : Nat → List Space) (s : HStore) :
    channelResetStoreAll m s .unlisted = channelResetHoles s := rfl

theorem channelResetStoreAll_past (m : Nat → List Space) (s : HStore) (top : Nat) :
    channelResetStoreAll m s (.past top) =
      chTopClear m (channelResetHoles s) ((channelResetHoles s).clearsAbove top) top := rfl

theorem channelResetStoreAll_atAnswer (m : Nat → List Space) (s : HStore) (top : Nat) :
    channelResetStoreAll m s (.atAnswer top) =
      if (channelResetTop m (channelResetHoles s) top).stored.all (· ≤ top) then
        { chTopClear m (channelResetHoles s) true top with
          synced := (chTopClear m (channelResetHoles s) true top).synced.map (min · top) }
      else chTopClear m (channelResetHoles s) true top := rfl

theorem channelResetStoreAll_ahead (m : Nat → List Space) (s : HStore) (top : Nat) :
    channelResetStoreAll m s (.ahead top) =
      { chTopClear m (channelResetHoles s) true top with
        synced := some top, behind := (chTopClear m (channelResetHoles s) true top).behind.filter (top < ·),
        unverified := (chTopClear m (channelResetHoles s) true top).unverified ++
          (chTopClear m (channelResetHoles s) true top).stored } := rfl

theorem channelResetStoreAll_fresh (m : Nat → List Space) (s : HStore) (top : Nat) :
    channelResetStoreAll m s (.fresh top) =
      { chTopClear m (channelResetHoles s) true top with
        synced := some top, behind := (chTopClear m (channelResetHoles s) true top).behind.filter (top < ·),
        unverified := if s.stored.isEmpty then (chTopClear m (channelResetHoles s) true top).unverified
          else (chTopClear m (channelResetHoles s) true top).unverified ++
            (chTopClear m (channelResetHoles s) true top).stored } := rfl

theorem channelResetStoreAll_dropAnchor (m : Nat → List Space) (s : HStore) :
    channelResetStoreAll m s .dropAnchor =
      { channelResetHoles s with
        synced := none, unverified := (channelResetHoles s).unverified ++ (channelResetHoles s).stored } := rfl

/-- What every way of a channel's account reset keeps (`channelResetStoreAll`): every stored id; it stores only the
answer's top, a server id; what was unverified stays so; and a server id it leaves outside its holes and unowed is
stored (below the top every one is holed, the top is stored, above it the move's condition holds). -/
theorem channelResetStoreAll_keeps (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) (server : List Nat)
    (hcond : ChannelResetCond server s how) (hreal : ∀ i ∈ server, 1 ≤ i ∧ i ≤ topId) :
    (∀ i ∈ s.stored, i ∈ (channelResetStoreAll m s how).stored) ∧
    (∀ i ∈ (channelResetStoreAll m s how).stored, i ∈ s.stored ∨ i ∈ server) ∧
    (∀ i ∈ s.unverified, i ∈ (channelResetStoreAll m s how).unverified) ∧
    (∀ i ∈ server, ¬ (channelResetStoreAll m s how).hole i → i ∉ (channelResetStoreAll m s how).behind →
      i ∈ (channelResetStoreAll m s how).stored) := by
  obtain ⟨h0s, h0u, h0b, _, h0h⟩ := channelResetHoles_facts s
  have hheld : ∀ i ∈ server, (channelResetHoles s).hole i := fun i hi => h0h i (Or.inr (hreal i hi))
  cases how with
  | unlisted =>
    rw [channelResetStoreAll_unlisted]
    refine ⟨fun i hi => by rw [h0s]; exact hi, fun i hi => Or.inl (by rw [← h0s]; exact hi),
      fun i hi => by rw [h0u]; exact hi, fun i hi hh _ => absurd (hheld i hi) hh⟩
  | dropAnchor =>
    rw [channelResetStoreAll_dropAnchor]
    refine ⟨fun i hi => by show i ∈ (channelResetHoles s).stored; rw [h0s]; exact hi,
      fun i hi => Or.inl (by rw [← h0s]; exact hi),
      fun i hi => List.mem_append_left _ (show i ∈ (channelResetHoles s).unverified by rw [h0u]; exact hi),
      fun i hi hh _ => absurd (hheld i hi) hh⟩
  | past top =>
    obtain ⟨htop, hpast⟩ := hcond
    rw [channelResetStoreAll_past]
    obtain ⟨bs, bu, bb, _, bh⟩ :=
      chTopClear_facts m (channelResetHoles s) ((channelResetHoles s).clearsAbove top) top
    rw [h0s] at bs; rw [h0u] at bu; rw [h0b] at bb
    refine ⟨fun i hi => (bs i).mpr (Or.inl hi), fun i hi => ?_, fun i hi => by rw [bu]; exact hi,
      fun i hi hh hb => ?_⟩
    · rcases (bs i).mp hi with h' | rfl
      · exact Or.inl h'
      · exact Or.inr htop
    · rw [bb] at hb
      rcases Nat.lt_trichotomy i top with hlt | heq | hgt
      · exact absurd (bh i (hheld i hi) (Or.inl hlt)) hh
      · exact (bs i).mpr (Or.inr heq)
      · rcases hpast i hi hgt with h' | h'
        · exact (bs i).mpr (Or.inl h')
        · exact absurd h' hb
  | atAnswer top =>
    obtain ⟨htop, howed⟩ := hcond
    rw [channelResetStoreAll_atAnswer]
    obtain ⟨bs, bu, bb, _, bh⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0s] at bs; rw [h0u] at bu; rw [h0b] at bb
    have key : ∀ i ∈ server, ¬ (chTopClear m (channelResetHoles s) true top).hole i →
        i ∉ (chTopClear m (channelResetHoles s) true top).behind → i ∈ (chTopClear m (channelResetHoles s) true top).stored :=
      fun i hi hh hb => by
        rw [bb] at hb
        rcases Nat.lt_trichotomy i top with hlt | heq | hgt
        · exact absurd (bh i (hheld i hi) (Or.inl hlt)) hh
        · exact (bs i).mpr (Or.inr heq)
        · exact absurd (howed i hi hgt) hb
    split
    · exact ⟨fun i hi => (bs i).mpr (Or.inl hi),
        fun i hi => by rcases (bs i).mp hi with h' | rfl; exact Or.inl h'; exact Or.inr htop,
        fun i hi => by show i ∈ (chTopClear m (channelResetHoles s) true top).unverified; rw [bu]; exact hi,
        fun i hi hh hb => key i hi hh hb⟩
    · exact ⟨fun i hi => (bs i).mpr (Or.inl hi),
        fun i hi => by rcases (bs i).mp hi with h' | rfl; exact Or.inl h'; exact Or.inr htop,
        fun i hi => by rw [bu]; exact hi, key⟩
  | ahead top =>
    obtain ⟨htop, howed⟩ := hcond
    rw [channelResetStoreAll_ahead]
    obtain ⟨bs, bu, bb, _, bh⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0s] at bs; rw [h0u] at bu; rw [h0b] at bb
    refine ⟨fun i hi => (bs i).mpr (Or.inl hi),
      fun i hi => by rcases (bs i).mp hi with h' | rfl; exact Or.inl h'; exact Or.inr htop,
      fun i hi => List.mem_append_left _ (show i ∈ (chTopClear m (channelResetHoles s) true top).unverified by
        rw [bu]; exact hi), fun i hi hh hb => ?_⟩
    simp only [bb, List.mem_filter, decide_eq_true_eq, not_and] at hb
    rcases Nat.lt_trichotomy i top with hlt | heq | hgt
    · exact absurd (bh i (hheld i hi) (Or.inl hlt)) hh
    · exact (bs i).mpr (Or.inr heq)
    · exact absurd hgt (hb (howed i hi hgt))
  | fresh top =>
    obtain ⟨htop, howed⟩ := hcond
    rw [channelResetStoreAll_fresh]
    obtain ⟨bs, bu, bb, _, bh⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0s] at bs; rw [h0u] at bu; rw [h0b] at bb
    refine ⟨fun i hi => (bs i).mpr (Or.inl hi),
      fun i hi => by rcases (bs i).mp hi with h' | rfl; exact Or.inl h'; exact Or.inr htop,
      fun i hi => ?_, fun i hi hh hb => ?_⟩
    · show i ∈ (if s.stored.isEmpty then _ else _)
      split
      · rw [bu]; exact hi
      · exact List.mem_append_left _ (show i ∈ (chTopClear m (channelResetHoles s) true top).unverified by
          rw [bu]; exact hi)
    · simp only [bb, List.mem_filter, decide_eq_true_eq, not_and] at hb
      rcases Nat.lt_trichotomy i top with hlt | heq | hgt
      · exact absurd (bh i (hheld i hi) (Or.inl hlt)) hh
      · exact (bs i).mpr (Or.inr heq)
      · exact absurd hgt (hb (howed i hi hgt))

/-- Every way of a channel's account reset keeps every stored id (no way deletes, the owner's Decision 1). -/
theorem channelResetStoreAll_stored_mem (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) :
    ∀ i ∈ s.stored, i ∈ (channelResetStoreAll m s how).stored := by
  intro i hi
  obtain ⟨h0s, _, _, _, _⟩ := channelResetHoles_facts s
  have hb : ∀ c top, i ∈ (chTopClear m (channelResetHoles s) c top).stored := fun c top =>
    ((chTopClear_facts m (channelResetHoles s) c top).1 i).mpr (Or.inl (by rw [h0s]; exact hi))
  cases how with
  | unlisted => rw [channelResetStoreAll_unlisted, h0s]; exact hi
  | dropAnchor =>
    rw [channelResetStoreAll_dropAnchor]
    show i ∈ (channelResetHoles s).stored
    rw [h0s]; exact hi
  | past top => rw [channelResetStoreAll_past]; exact hb _ _
  | atAnswer top => rw [channelResetStoreAll_atAnswer]; split <;> exact hb _ _
  | ahead top => rw [channelResetStoreAll_ahead]; exact hb _ _
  | fresh top => rw [channelResetStoreAll_fresh]; exact hb _ _

/-- The rest of a channel's account reset (`channelResetStoreAll`): only stored ids join the unverified ones; what it owes
it owed (all of it, or what lies above the top it anchors at), in order; its anchor is the old one, lower, or the
answer's top; and left without an anchor, it had none and owes what it owed, or it owes every server id (`dropAnchor`). -/
theorem channelResetStoreAll_more (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) (server : List Nat)
    (hcond : ChannelResetCond server s how) :
    (∀ i ∈ (channelResetStoreAll m s how).unverified, i ∈ s.unverified ∨ i ∈ (channelResetStoreAll m s how).stored) ∧
    (∀ b ∈ (channelResetStoreAll m s how).behind, b ∈ s.behind) ∧
    (s.behind.Pairwise (· < ·) → (channelResetStoreAll m s how).behind.Pairwise (· < ·)) ∧
    (∀ N, s.anchor < N → (∀ i ∈ server, i < N) → (channelResetStoreAll m s how).anchor < N) ∧
    ((channelResetStoreAll m s how).synced = none →
      (s.synced = none ∧ (channelResetStoreAll m s how).behind = s.behind) ∨
      ∀ i ∈ server, i ∈ (channelResetStoreAll m s how).behind) := by
  obtain ⟨_, h0u, h0b, h0y, _⟩ := channelResetHoles_facts s
  cases how with
  | unlisted =>
    rw [channelResetStoreAll_unlisted]
    exact ⟨fun i hi => Or.inl (by rw [← h0u]; exact hi), fun b hb => by rw [← h0b]; exact hb,
      fun h => by rw [h0b]; exact h, fun N hN _ => by unfold HStore.anchor; rw [h0y]; exact hN,
      fun hy => Or.inl ⟨by rw [← h0y]; exact hy, h0b⟩⟩
  | dropAnchor =>
    rw [channelResetStoreAll_dropAnchor]
    refine ⟨fun i hi => ?_, fun b hb => ?_, fun h => ?_, fun N hN _ => ?_, fun _ => Or.inr fun i hi => ?_⟩
    · change i ∈ (channelResetHoles s).unverified ++ (channelResetHoles s).stored at hi
      rcases List.mem_append.mp hi with h | h
      · exact Or.inl (by rw [← h0u]; exact h)
      · exact Or.inr h
    · change b ∈ (channelResetHoles s).behind at hb; rw [h0b] at hb; exact hb
    · change (channelResetHoles s).behind.Pairwise (· < ·); rw [h0b]; exact h
    · show 0 < N; exact Nat.lt_of_le_of_lt (Nat.zero_le _) hN
    · change i ∈ (channelResetHoles s).behind; rw [h0b]; exact hcond i hi
  | past top =>
    rw [channelResetStoreAll_past]
    obtain ⟨_, bu, bb, by', _⟩ :=
      chTopClear_facts m (channelResetHoles s) ((channelResetHoles s).clearsAbove top) top
    rw [h0u] at bu; rw [h0b] at bb; rw [h0y] at by'
    exact ⟨fun i hi => Or.inl (by rw [← bu]; exact hi), fun b hb => by rw [← bb]; exact hb,
      fun h => by rw [bb]; exact h, fun N hN _ => by unfold HStore.anchor; rw [by']; exact hN,
      fun hy => Or.inl ⟨by rw [← by']; exact hy, bb⟩⟩
  | atAnswer top =>
    rw [channelResetStoreAll_atAnswer]
    obtain ⟨_, bu, bb, by', _⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0u] at bu; rw [h0b] at bb; rw [h0y] at by'
    split
    · generalize chTopClear m (channelResetHoles s) true top = B at bu bb by' ⊢
      refine ⟨fun i hi => Or.inl (by rw [← bu]; exact hi), fun b hb => by rw [← bb]; exact hb,
        fun h => by show B.behind.Pairwise _; rw [bb]; exact h, fun N hN _ => ?_, fun hy => Or.inl ⟨?_, bb⟩⟩
      · show (B.synced.map (min · top)).getD 0 < N
        rw [by']
        unfold HStore.anchor at hN
        cases hsy : s.synced with
        | none => rw [hsy] at hN; simpa using hN
        | some a => rw [hsy] at hN; simp at hN ⊢; omega
      · change B.synced.map (min · top) = none at hy
        rw [by'] at hy
        simpa using hy
    · exact ⟨fun i hi => Or.inl (by rw [← bu]; exact hi), fun b hb => by rw [← bb]; exact hb,
        fun h => by rw [bb]; exact h, fun N hN _ => by unfold HStore.anchor; rw [by']; exact hN,
        fun hy => Or.inl ⟨by rw [← by']; exact hy, bb⟩⟩
  | ahead top =>
    obtain ⟨htop, _⟩ := hcond
    rw [channelResetStoreAll_ahead]
    obtain ⟨_, bu, bb, _, _⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0u] at bu; rw [h0b] at bb
    generalize chTopClear m (channelResetHoles s) true top = B at bu bb ⊢
    refine ⟨fun i hi => ?_, fun b hb => ?_, fun h => ?_, fun N _ hsv => hsv top htop, fun hy => by simp at hy⟩
    · change i ∈ B.unverified ++ B.stored at hi
      rcases List.mem_append.mp hi with h | h
      · exact Or.inl (by rw [← bu]; exact h)
      · exact Or.inr h
    · change b ∈ B.behind.filter (top < ·) at hb
      rw [List.mem_filter, bb] at hb; exact hb.1
    · change (B.behind.filter (top < ·)).Pairwise (· < ·); rw [bb]; exact h.filter _
  | fresh top =>
    obtain ⟨htop, _⟩ := hcond
    rw [channelResetStoreAll_fresh]
    obtain ⟨_, bu, bb, _, _⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0u] at bu; rw [h0b] at bb
    generalize chTopClear m (channelResetHoles s) true top = B at bu bb ⊢
    refine ⟨fun i hi => ?_, fun b hb => ?_, fun h => ?_, fun N _ hsv => hsv top htop, fun hy => by simp at hy⟩
    · change i ∈ (if s.stored.isEmpty then B.unverified else B.unverified ++ B.stored) at hi
      split at hi
      · exact Or.inl (by rw [← bu]; exact hi)
      · rcases List.mem_append.mp hi with h | h
        · exact Or.inl (by rw [← bu]; exact h)
        · exact Or.inr h
    · change b ∈ B.behind.filter (top < ·) at hb
      rw [List.mem_filter, bb] at hb; exact hb.1
    · change (B.behind.filter (top < ·)).Pairwise (· < ·); rw [bb]; exact h.filter _

/-- A channel's account reset (`.channelReset`): M5's gap over every id (the channel's stored ids unverified in between,
as a gap's), then the write, which keeps every stored id and stores only the answer's top. Every server id the write
leaves outside its holes and unowed is stored, and a stored id the server lacks was unverified and stays so. -/
theorem HInv.channelReset {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {peer : Nat}
    {how : ChannelResetHow} {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = false)
    (hcond : ChannelResetCond c.server (w.store peer) how)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (channelResetStoreAll w.spacesOf (w.store peer) how)).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered)
    (hspW : w'.spaces = w.spaces := by first | rfl | simp) (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let X := channelResetStoreAll w.spacesOf s how
  let W0 : HistoryWorld := { w' with stores := (w.setStore peer (gapStore s c.reconciles 0 topId)).stores }
  have hmap : W0.chats = w.chats.map (gapChat peer []) := by
    show w'.chats = _
    rw [hchats, map_gapChat_nil]
  have h0 : HInv W0 := hi.gap hgo hc (fun x hx => by cases hx) hmap hnext rfl hdel hgaps hans hspW
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := by
    intro q
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hst0 : ∀ q, W0.store q = if q = peer then gapStore s c.reconciles 0 topId else w.store q :=
    fun q => store_setStore w peer q _
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := hao.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  have hghost : ∀ i ∈ s.stored, i ∉ c.server → i ∈ s.unverified := fun i h1 h2 => by
    have := hi.ghosts c hcm hrc i (by rw [hcp]; exact h1) h2
    rw [hcp] at this; exact this
  obtain ⟨xk, xn, xu, xm⟩ :=
    channelResetStoreAll_keeps w.spacesOf s how c.server hcond (fun i hi' => ⟨hpos i hi', htopc i hi'⟩)
  have hcs : w.serverIds peer = c.server := by rw [← hcp]; exact serverIds_of_mem hi.nodup hcm
  have hsv : ∀ q, W0.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, W0, hchats]
  have hcW : ∀ d ∈ w'.chats, d.peer = peer → d = c := by
    intro d hd hdp
    rw [hchats] at hd
    exact chat_unique hi.nodup hc hd hdp
  refine h0.resetStale rfl rfl rfl rfl rfl (fun q i _ h' => ?_) (fun q i h' => ?_) (fun d hd hr i h1 h2 => ?_)
    (fun r hr => ?_) ?_ (hbsub := fun q b hb => by rw [hst] at hb; rw [hst0]; split at hb <;> rename_i hq <;> simp only [hq, ite_true, ite_false] at hb ⊢ <;> first | exact hb | (simp only [raised_behind] at hb; simpa [gapStore, u] using gapped_behind_sub hb) | (simp only [raised_behind] at hb; have := gapped_behind_sub hb; simp only [u, List.mem_filter] at this; simpa [gapStore] using this.1) | (simp only [X, raised_behind] at hb; simp only [gapStore]; cases hm : listMax S <;> first | (rw [(accountReset_none w.spacesOf s hm).2.2.1] at hb; cases hb) | (rw [(accountReset_some w.spacesOf s hm).2.2.1] at hb; cases hb)) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPast_facts w.spacesOf s top).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; rwa [(accountResetPastNoTop_facts s).2.2.1] at hb) | (simp only [X, raised_behind] at hb; simp only [gapStore]; exact (channelResetStoreAll_more w.spacesOf s how c.server hcond).2.1 b hb) | (simp_all [gapStore]; done))
  · -- a stored id stays stored
    rw [hst]; rw [hst0] at h'
    split
    · rename_i hq; subst hq
      simp only [ite_true] at h'
      rw [raised_stored]
      exact xk i (by simpa [gapStore] using h')
    · rename_i hq; simp only [hq, ite_false] at h'; exact h'
  · -- a stored id was stored before or is the answer's top
    rw [hst] at h'; rw [hst0]
    split at h'
    · rename_i hq; subst hq
      simp only [ite_true]
      rw [raised_stored] at h'
      rcases xn i h' with h'' | h''
      · exact Or.inl (by simpa [gapStore] using h'')
      · exact Or.inr (by rw [hsv, hcs]; exact h'')
    · rename_i hq; simp only [hq, ite_false]; exact Or.inl h'
  · -- a channel's ghosts: this one's were unverified and stay so
    by_cases hdp : d.peer = peer
    · have hd' : d ∈ w'.chats := hd
      rw [hcW d hd' hdp] at h2
      rw [hst] at h1 ⊢
      simp only [hdp, ite_true, raised_stored, raised_unverified] at h1 ⊢
      rcases xn i h1 with h3 | h3
      · exact xu i (hghost i h3 h2)
      · exact absurd h3 h2
    · have := h0.ghosts d hd hr i (by rw [hst0]; simp only [hdp, ite_false]; rw [hst] at h1; simpa [hdp] using h1) h2
      rw [hst0] at this; simp only [hdp, ite_false] at this
      rw [hst]; simpa [hdp] using this
  · have hr' : r ∈ w.answered := by rw [← hans]; exact hr
    have := hgo.records r hr'
    have : W0.gaps = w.gaps + 1 := hgaps
    omega
  · -- the agreement
    intro d hd i hh hu hb hclr
    by_cases hdp : d.peer = peer
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_true] at hh hu hb ⊢
      rw [hole_raised] at hh
      rw [raised_unverified] at hu
      rw [raised_behind] at hb
      rw [raised_stored]
      rw [hcW d hd hdp]
      constructor
      · intro hic; exact xm i hic hh hb
      · intro h'
        rcases xn i h' with his | hic
        · by_cases hic : i ∈ c.server
          · exact hic
          · exact absurd (xu i (hghost i his hic)) hu
        · exact hic
    · rw [hst] at hh hu hb ⊢
      simp only [hdp, ite_false] at hh hu hb ⊢
      have hW0 := h0.agrees d hd i
      rw [hst0] at hW0; simp only [hdp, ite_false] at hW0
      exact hW0 hh hu hb (by clr)

/-- Every server id is a real one (`ChatOk.top`). -/
theorem AnchorOk.serverTop {w : HistoryWorld} (h : AnchorOk w) (p : Nat) : ∀ j ∈ w.serverIds p, j ≤ topId := by
  intro j hj
  unfold HistoryWorld.serverIds at hj
  cases hc : w.chat? p with
  | none => rw [hc] at hj; simp at hj
  | some c =>
    rw [hc] at hj; simp only [Option.map_some, Option.getD_some] at hj
    exact (h.chat c (chat?_mem hc).1).top j hj

/-! ### The clears (P3 of the C4a.2 plan): their store writes, the invariant -/

theorem deleteIds_field {β : Type} (F : HStore → β) (hF : ∀ t x, F (t.deleteId x) = F t) (s : HStore) (ids : List Nat) :
    F (s.deleteIds ids) = F s := by
  induction ids generalizing s with
  | nil => rfl
  | cons x xs ih => exact (ih (s.deleteId x)).trans (hF s x)

theorem mem_deleteIds_stored (s : HStore) (ids : List Nat) (i : Nat) :
    i ∈ (s.deleteIds ids).stored ↔ i ∈ s.stored ∧ i ∉ ids := by
  induction ids generalizing s with
  | nil => simp [HStore.deleteIds]
  | cons x xs ih =>
    show i ∈ ((s.deleteId x).deleteIds xs).stored ↔ _
    rw [ih]; simp [HStore.deleteId, and_assoc]

theorem mem_deleteIds_unverified (s : HStore) (ids : List Nat) (i : Nat) :
    i ∈ (s.deleteIds ids).unverified ↔ i ∈ s.unverified ∧ i ∉ ids := by
  induction ids generalizing s with
  | nil => simp [HStore.deleteIds]
  | cons x xs ih =>
    show i ∈ ((s.deleteId x).deleteIds xs).unverified ↔ _
    rw [ih]; simp [HStore.deleteId, and_assoc]

@[simp] theorem deleteIds_holes (s : HStore) (ids : List Nat) : (s.deleteIds ids).holes = s.holes :=
  deleteIds_field (·.holes) (fun _ _ => rfl) s ids
@[simp] theorem deleteIds_synced (s : HStore) (ids : List Nat) : (s.deleteIds ids).synced = s.synced :=
  deleteIds_field (·.synced) (fun _ _ => rfl) s ids
@[simp] theorem deleteIds_behind (s : HStore) (ids : List Nat) : (s.deleteIds ids).behind = s.behind :=
  deleteIds_field (·.behind) (fun _ _ => rfl) s ids
@[simp] theorem deleteIds_spaceHoles (s : HStore) (ids : List Nat) : (s.deleteIds ids).spaceHoles = s.spaceHoles :=
  deleteIds_field (·.spaceHoles) (fun _ _ => rfl) s ids
@[simp] theorem deleteIds_marks (s : HStore) (ids : List Nat) : (s.deleteIds ids).marks = s.marks :=
  deleteIds_field (·.marks) (fun _ _ => rfl) s ids
theorem deleteIds_anchor (s : HStore) (ids : List Nat) : (s.deleteIds ids).anchor = s.anchor := by
  simp [HStore.anchor]

/-! `clearTo`'s main history. -/
theorem clearTo_stored (s : HStore) (top : Nat) : (s.clearTo top).stored = [] := by
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro i hi
  simp only [HStore.clearTo] at hi
  rw [(removeTags_mainEq _ 1 top).stored] at hi
  simp only [HStore.removeIn, withHolesIn_stored, mem_deleteIds_stored] at hi
  exact hi.2 hi.1

theorem clearTo_holes (s : HStore) (top : Nat) : (s.clearTo top).holes = subtractRange s.holes 1 top := by
  simp only [HStore.clearTo]
  rw [(removeTags_mainEq _ 1 top).holes]
  simp [HStore.removeIn, HStore.withHolesIn, HStore.holesIn]

theorem clearTo_unverified (s : HStore) (top : Nat) (i : Nat) :
    i ∈ (s.clearTo top).unverified ↔ i ∈ s.unverified ∧ i ∉ s.stored := by
  simp only [HStore.clearTo]
  rw [(removeTags_mainEq _ 1 top).unverified]
  simp only [HStore.removeIn, withHolesIn_unverified, mem_deleteIds_unverified]

theorem clearTo_synced (s : HStore) (top : Nat) : (s.clearTo top).synced = some (max s.anchor top) := rfl
theorem clearTo_behind (s : HStore) (top : Nat) : (s.clearTo top).behind = s.behind.filter (top < ·) := rfl
theorem clearTo_marks (s : HStore) (top : Nat) : (s.clearTo top).marks = [] := rfl


/-! `clearChat`'s main history. -/
theorem clearChat_eq (s : HStore) : s.clearChat =
    ((({ s with marks := [] } : HStore).addIn Space.main 1 (min topId (max s.anchor ((listMax s.stored).getD 0)))).addOthersEvery 1
      (min topId (max s.anchor ((listMax s.stored).getD 0)))).deleteIds s.stored := rfl

theorem clearChat_stored (s : HStore) : s.clearChat.stored = [] := by
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro i hi
  rw [clearChat_eq, mem_deleteIds_stored, (addOthersEvery_mainEq _ _ _).stored] at hi
  simp only [HStore.addIn, withHolesIn_stored] at hi
  exact hi.2 hi.1

theorem clearChat_unverified (s : HStore) (i : Nat) :
    i ∈ s.clearChat.unverified ↔ i ∈ s.unverified ∧ i ∉ s.stored := by
  rw [clearChat_eq, mem_deleteIds_unverified, (addOthersEvery_mainEq _ _ _).unverified]
  simp only [HStore.addIn, withHolesIn_unverified]

theorem clearChat_synced (s : HStore) : s.clearChat.synced = s.synced := by
  rw [clearChat_eq, deleteIds_synced, (addOthersEvery_mainEq _ _ _).synced]; simp [HStore.addIn]

theorem clearChat_behind (s : HStore) : s.clearChat.behind = s.behind := by
  rw [clearChat_eq, deleteIds_behind, (addOthersEvery_mainEq _ _ _).behind]; simp [HStore.addIn]

theorem clearChat_marks (s : HStore) : s.clearChat.marks = [] := by
  rw [clearChat_eq, deleteIds_marks, addOthersEvery_marks]; simp [HStore.addIn]

theorem clearChat_hole (s : HStore) (i : Nat) (h : s.hole i) : s.clearChat.hole i := by
  rw [clearChat_eq]
  simp only [HStore.hole, deleteIds_holes, (addOthersEvery_mainEq _ _ _).holes]
  exact addIn_hole _ Space.main _ _ i h

/-! `clearThread`'s main history. -/
theorem clearThread_cases (s : HStore) (m : Nat → List Space) (th : Nat) :
    (s.threadIds m th = [] ∧ s.clearThread m th = { s with marks := s.marks.filter (·.1 != th) }) ∨
    ∃ lo hi, 1 ≤ lo ∧ hi ≤ topId ∧ s.clearThread m th = ((s.threadIds m th).foldl (fun t i => t.addFanAllIn (m i) lo hi)
      ({ s with marks := s.marks.filter (·.1 != th) } : HStore)).deleteIds (s.threadIds m th) := by
  cases h1 : listMin (s.threadIds m th) with
  | none => exact Or.inl ⟨listMin_none h1, by simp only [HStore.clearThread, h1]⟩
  | some lo =>
    cases h2 : listMax (s.threadIds m th) with
    | none => exact Or.inl ⟨listMax_none h2, by simp only [HStore.clearThread, h1, h2]⟩
    | some hi => exact Or.inr ⟨max 1 lo, min topId hi, Nat.le_max_left _ _, Nat.min_le_left _ _,
        by simp only [HStore.clearThread, h1, h2]⟩

theorem clearThread_field {β : Type} (F : HStore → β) (hF : ∀ t sp lo hi, F (t.addIn sp lo hi) = F t)
    (hD : ∀ t x, F (t.deleteId x) = F t) (s : HStore) (m : Nat → List Space) (th : Nat) :
    F (s.clearThread m th) = F ({ s with marks := s.marks.filter (·.1 != th) } : HStore) := by
  rcases clearThread_cases s m th with ⟨_, h⟩ | ⟨lo, hi, -, -, h⟩
  · rw [h]
  · rw [h, deleteIds_field F hD]
    exact foldl_field F _ (fun t i => addFanAllIn_field F hF t (m i) lo hi) _ _

theorem mem_clearThread_stored (s : HStore) (m : Nat → List Space) (th i : Nat) :
    i ∈ (s.clearThread m th).stored ↔ i ∈ s.stored ∧ i ∉ s.threadIds m th := by
  rcases clearThread_cases s m th with ⟨he, h⟩ | ⟨lo, hi, -, -, h⟩
  · rw [h, he]; simp
  · rw [h, mem_deleteIds_stored,
      foldl_field (·.stored) _ (fun t i => addFanAllIn_field (·.stored) (fun _ _ _ _ => by simp [HStore.addIn]) t (m i) lo hi)]

theorem mem_clearThread_unverified (s : HStore) (m : Nat → List Space) (th i : Nat) :
    i ∈ (s.clearThread m th).unverified ↔ i ∈ s.unverified ∧ i ∉ s.threadIds m th := by
  rcases clearThread_cases s m th with ⟨he, h⟩ | ⟨lo, hi, -, -, h⟩
  · rw [h, he]; simp
  · rw [h, mem_deleteIds_unverified,
      foldl_field (·.unverified) _ (fun t i => addFanAllIn_field (·.unverified) (fun _ _ _ _ => by simp [HStore.addIn]) t (m i) lo hi)]

theorem clearThread_synced (s : HStore) (m : Nat → List Space) (th : Nat) : (s.clearThread m th).synced = s.synced :=
  clearThread_field (·.synced) (fun _ _ _ _ => by simp [HStore.addIn]) (fun _ _ => rfl) s m th

theorem clearThread_behind (s : HStore) (m : Nat → List Space) (th : Nat) : (s.clearThread m th).behind = s.behind :=
  clearThread_field (·.behind) (fun _ _ _ _ => by simp [HStore.addIn]) (fun _ _ => rfl) s m th

theorem clearThread_marks (s : HStore) (m : Nat → List Space) (th : Nat) :
    (s.clearThread m th).marks = s.marks.filter (·.1 != th) :=
  clearThread_field (·.marks) (fun _ _ _ _ => by simp [HStore.addIn]) (fun _ _ => rfl) s m th

theorem clearThread_hole (s : HStore) (m : Nat → List Space) (th i : Nat) (h : s.hole i) :
    (s.clearThread m th).hole i := by
  rcases clearThread_cases s m th with ⟨_, he⟩ | ⟨lo, hi, -, -, he⟩
  · rw [he]; exact h
  · rw [he]
    simp only [HStore.hole, deleteIds_holes]
    exact foldl_hole_of _ i (fun t x ht => by
      unfold HStore.addFanAllIn; exact foldl_hole_of _ i (fun u sp hu => addFanIn_hole u sp lo hi i hu) _ _ (Or.inl ht))
      _ _ (Or.inl h)


/-- A clear's store write (P3 of the C4a.2 plan): one store written, nothing else; the store keeps every stored id the
server has and the unverified mark of every id it keeps, every owed server id stays owed, and its main history agrees
with the server outside its holes (`HMatch` at its chat). -/
theorem HInv.clearWrite {w : HistoryWorld} (hi : HInv w) {p : Nat} {X : HStore}
    (hsub : ∀ i ∈ X.stored, i ∈ (w.store p).stored)
    (hkeep : ∀ i ∈ w.serverIds p, i ∈ (w.store p).stored → i ∈ X.stored)
    (hunv : ∀ i ∈ X.stored, (i ∈ X.unverified ↔ i ∈ (w.store p).unverified))
    (hbeh : ∀ i ∈ w.serverIds p, i ∈ (w.store p).behind → i ∈ X.behind)
    (hm : ∀ c ∈ w.chats, c.peer = p → ∀ i, ¬ X.hole i → i ∉ X.unverified → i ∉ X.behind → (c.peer, i) ∉ w.cleared →
      (i ∈ c.server ↔ i ∈ X.stored))
    (hbsub : ∀ b ∈ X.behind, b ∈ (w.store p).behind) :
    HInv (w.setStore p X) := by
  have hst : ∀ q, (w.setStore p X).store q = if q = p then X else w.store q := fun q => store_setStore w p q X
  have hrec : ∀ r, RecOk w r → RecOk (w.setStore p X) r := fun r h =>
    { ids := h.ids
      window := fun h1 h2 i hi' hsp' hin => by
        rcases h.window h1 h2 i hi' hsp' hin with h' | h' | h'
        · exact Or.inl h'
        · rw [hst]; by_cases hq : r.entry.key.peer = p
          · rw [ite_eq_left hq]; rw [hq] at hi' h'; exact Or.inr (Or.inl (hkeep i hi' h'))
          · rw [ite_eq_right hq]; exact Or.inr (Or.inl h')
        · rw [hst]; by_cases hq : r.entry.key.peer = p
          · rw [ite_eq_left hq]; rw [hq] at hi' h'; exact Or.inr (Or.inr (hbeh i hi' h'))
          · rw [ite_eq_right hq]; exact Or.inr (Or.inr h')
      cands := fun cs hcs i hi' hsp' hns hu hin => by
        rw [hst] at hi' hu; by_cases hq : r.entry.key.peer = p
        · rw [ite_eq_left hq] at hi' hu
          refine h.cands cs hcs i ?_ hsp' hns ?_ hin
          · rw [hq]; exact hsub i hi'
          · rw [hq]; exact fun h'' => hu ((hunv i hi').mpr h'')
        · rw [ite_eq_right hq] at hi' hu; exact h.cands cs hcs i hi' hsp' hns hu hin
      gone := h.gone
      batch := fun g hg i hb hns hsi hu => by
        rw [hst] at hsi hu; by_cases hq : r.entry.key.peer = p
        · rw [ite_eq_left hq] at hsi hu
          refine h.batch g hg i hb hns ?_ ?_
          · rw [hq]; exact hsub i hsi
          · rw [hq]; exact fun h'' => hu ((hunv i hsi).mpr h'')
        · rw [ite_eq_right hq] at hsi hu; exact h.batch g hg i hb hns hsi hu
      found := h.found }
  have hstale : ∀ r, StaleOk w r → StaleOk (w.setStore p X) r := fun r h =>
    { ids := h.ids, real := h.real, inJust := h.inJust, next := h.next
      window := fun h1 h2 i hi' hsp' hlt hin => by
        rcases h.window h1 h2 i hi' hsp' hlt hin with h' | h'
        · exact Or.inl h'
        · rw [hst]; by_cases hq : r.entry.key.peer = p
          · rw [ite_eq_left hq]; rw [hq] at hi' h'; exact Or.inr (hkeep i hi' h')
          · rw [ite_eq_right hq]; exact Or.inr h' }
  exact { nodup := hi.nodup, nextPos := hi.nextPos, sorted := hi.sorted, pos := hi.pos, fresh := hi.fresh
          storedFresh := fun q i h => by
            rw [hst] at h; split at h
            · rename_i hq; subst hq; exact hi.storedFresh q i (hsub i h)
            · exact hi.storedFresh q i h
          deletedOff := fun q i h => by
            obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
            refine ⟨h1, ?_, h3⟩
            rw [hst]; split
            · rename_i hq; subst hq; exact fun h' => h2 (hsub i h')
            · exact h2
          agrees := fun c hcm i h1 h2 => by
            rw [hst] at h1 h2 ⊢; by_cases hq : c.peer = p
            · rw [ite_eq_left hq] at h1 h2 ⊢; exact hm c hcm hq i h1 h2
            · rw [ite_eq_right hq] at h1 h2 ⊢; exact hi.agrees c hcm i h1 h2
          clearedOff := fun q hq => by
            obtain ⟨h1, h2, h3, h4, h5⟩ := hi.clearedOff q hq
            refine ⟨h1, h2, h3, h4, fun b hb => h5 b ?_⟩
            rw [hst] at hb; split at hb
            · rename_i hq'; rw [hq']; exact hbsub b hb
            · exact hb
          ghosts := fun c hcm hr i h1 h2 => by
            rw [hst] at h1 ⊢; by_cases hq : c.peer = p
            · rw [ite_eq_left hq] at h1 ⊢
              exact (hunv i h1).mpr (hi.ghosts c hcm hr i (by rw [hq]; exact hsub i h1) h2 |> fun h => by rw [hq] at h; exact h)
            · rw [ite_eq_right hq] at h1 ⊢; exact hi.ghosts c hcm hr i h1 h2
          records := fun r hr hgr hk => hrec r (hi.records r hr hgr (by known))
          stale := fun r hr => hstale r (hi.stale r hr) }


/-- What the interactive clear's precondition (`clearedToOk`) gives. -/
structure ClearedToFacts (w : HistoryWorld) (peer top : Nat) : Prop where
  chat : (w.chat? peer).isSome
  topId : top ≤ topId
  next : top < w.nextId
  server : ∀ i ∈ w.serverIds peer, top < i ∧ i ∈ (w.store peer).behind
  stored : ∀ j ∈ (w.store peer).stored, j ≤ top

theorem clearedToOk_facts {w : HistoryWorld} {peer top : Nat} (h : w.clearedToOk peer top = true) :
    ClearedToFacts w peer top := by
  simp only [HistoryWorld.clearedToOk, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    List.contains_eq_mem] at h
  obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := h
  exact ⟨h1, h2, h3, fun i hi => ⟨(h4 i hi).1, (h4 i hi).2⟩, h5⟩

/-- What a claim-less clear's precondition (`clearOk`) gives. -/
structure ClearFacts (w : HistoryWorld) (peer : Nat) (th : Option Nat) : Prop where
  chat : (w.chat? peer).isSome
  thread : ∀ t, th = some t → 0 < t ∧ t < customBase
  off : ∀ i ∈ w.clearIds peer th, i ∉ w.serverIds peer

theorem clearOk_facts {w : HistoryWorld} {peer : Nat} {th : Option Nat} (h : w.clearOk peer th = true) :
    ClearFacts w peer th := by
  simp only [HistoryWorld.clearOk, Bool.and_eq_true, List.all_eq_true, Bool.not_eq_true',
    List.contains_eq_mem, decide_eq_false_iff_not] at h
  obtain ⟨⟨h1, h2⟩, h3⟩ := h
  refine ⟨h1, fun t ht => ?_, h3⟩
  subst ht
  simpa [Option.all] using h2

theorem HInv.clearedTo {w : HistoryWorld} (hi : HInv w) {peer top : Nat} (hf : ClearedToFacts w peer top) :
    HInv (w.writeStore peer ((w.store peer).clearTo top)) := by
  have hX := clearTo_stored (w.store peer) top
  refine hi.clearWrite (fun i h => ?_) (fun i hsv hs => ?_) (fun i h => ?_) (fun i hsv hb => ?_) (fun c hc hcp i _ _ hb _ => ?_) (hbsub := fun b hb => by simp only [raised_behind, clearTo_behind, List.mem_filter] at hb; first | exact hb | exact hb.1)
  · rw [raised_stored, hX] at h; exact absurd h (List.not_mem_nil)
  · exact absurd (hf.stored i hs) (Nat.not_le.mpr (hf.server i hsv).1)
  · rw [raised_stored, hX] at h; exact absurd h (List.not_mem_nil)
  · rw [raised_behind, clearTo_behind]; exact List.mem_filter.mpr ⟨hb, by simpa using (hf.server i hsv).1⟩
  · rw [raised_stored, hX]
    simp only [List.not_mem_nil, iff_false]
    intro hs
    rw [← serverIds_of_mem hi.nodup hc, hcp] at hs
    apply hb; rw [raised_behind, clearTo_behind]
    exact List.mem_filter.mpr ⟨(hf.server i hs).2, by simpa using (hf.server i hs).1⟩


/-- A claim-less clear's store: the ids it deletes go (with their unverified marks), the main history's holes only grow,
the anchor and the owed ids stay. -/
theorem mem_clearIn_stored (s : HStore) (m : Nat → List Space) (th : Option Nat) (i : Nat) :
    i ∈ (s.clearIn m th).stored ↔ i ∈ s.stored ∧ i ∉ (match th with | none => s.stored | some t => s.threadIds m t) := by
  cases th with
  | none => simp [HStore.clearIn, clearChat_stored]
  | some t => exact mem_clearThread_stored s m t i

theorem mem_clearIn_unverified (s : HStore) (m : Nat → List Space) (th : Option Nat) (i : Nat) :
    i ∈ (s.clearIn m th).unverified ↔
      i ∈ s.unverified ∧ i ∉ (match th with | none => s.stored | some t => s.threadIds m t) := by
  cases th with
  | none => exact clearChat_unverified s i
  | some t => exact mem_clearThread_unverified s m t i

theorem clearIn_behind (s : HStore) (m : Nat → List Space) (th : Option Nat) : (s.clearIn m th).behind = s.behind := by
  cases th with
  | none => exact clearChat_behind s
  | some t => exact clearThread_behind s m t

theorem clearIn_synced (s : HStore) (m : Nat → List Space) (th : Option Nat) : (s.clearIn m th).synced = s.synced := by
  cases th with
  | none => exact clearChat_synced s
  | some t => exact clearThread_synced s m t

theorem clearIn_hole (s : HStore) (m : Nat → List Space) (th : Option Nat) (i : Nat) (h : s.hole i) :
    (s.clearIn m th).hole i := by
  cases th with
  | none => exact clearChat_hole s i h
  | some t => exact clearThread_hole s m t i h

theorem clearIds_eq (w : HistoryWorld) (peer : Nat) (th : Option Nat) :
    w.clearIds peer th = (match th with | none => (w.store peer).stored | some t => (w.store peer).threadIds w.spacesOf t) := by
  cases th <;> rfl

theorem HInv.clearIn {w : HistoryWorld} (hi : HInv w) {peer : Nat} {th : Option Nat} (hf : ClearFacts w peer th) :
    HInv (w.writeStore peer ((w.store peer).clearIn w.spacesOf th)) := by
  have hoff : ∀ i, i ∈ (match th with | none => (w.store peer).stored | some t => (w.store peer).threadIds w.spacesOf t) →
      i ∉ w.serverIds peer := fun i h => hf.off i (by rw [clearIds_eq]; exact h)
  refine hi.clearWrite (fun i h => ?_) (fun i hsv hs => ?_) (fun i h => ?_) (fun i hsv hb => ?_)
    (fun c hc hcp i hh hu hb hclr => ?_) (hbsub := fun b hb => by simp only [raised_behind, clearIn_behind] at hb; first | exact hb | exact hb.1)
  · rw [raised_stored, mem_clearIn_stored] at h; exact h.1
  · rw [raised_stored, mem_clearIn_stored]; exact ⟨hs, fun hd => hoff i hd hsv⟩
  · rw [raised_stored, mem_clearIn_stored] at h
    rw [raised_unverified, mem_clearIn_unverified]
    exact ⟨fun h' => h'.1, fun h' => ⟨h', h.2⟩⟩
  · rw [raised_behind, clearIn_behind]; exact hb
  · rw [raised_stored, mem_clearIn_stored]
    rw [← serverIds_of_mem hi.nodup hc, hcp]
    by_cases hd : i ∈ (match th with | none => (w.store peer).stored | some t => (w.store peer).threadIds w.spacesOf t)
    · simp only [hd, not_true_eq_false, and_false, iff_false]; exact hoff i hd
    · simp only [hd, not_false_eq_true, and_true]
      have hh' : ¬ (w.store peer).hole i := fun h' => hh (by
        simp only [HStore.hole, raised_holes] at h' ⊢
        exact clearIn_hole (w.store peer) w.spacesOf th i h')
      have hu' : i ∉ (w.store peer).unverified := fun h' => hu (by
        rw [raised_unverified, mem_clearIn_unverified]; exact ⟨h', hd⟩)
      have hb' : i ∉ (w.store peer).behind := fun h' => hb (by rw [raised_behind, clearIn_behind]; exact h')
      have := hi.agrees c hc i (by rw [hcp]; exact hh') (by rw [hcp]; exact hu') (by rw [hcp]; exact hb') (by clr)
      rw [hcp, ← serverIds_of_mem hi.nodup hc, hcp] at this
      exact this

/-! ### A history's start (Task 6 of the C4a.2 plan): its store write, the invariant -/

/-- What a history's start's precondition (`historyStartOk`) gives. -/
structure HistoryStartFacts (w : HistoryWorld) (peer : Nat) (th : Option Nat) (id : Nat) : Prop where
  chat : (w.chat? peer).isSome
  thread : ∀ t, th = some t → 0 < t ∧ t < customBase
  top : id ≤ topId + 1
  law : ∀ i ∈ w.serverIds peer, w.inStartSpace i th = true → id ≤ i
  ghosts : th = none → ∀ j ∈ (w.store peer).stored, j < id → j ∈ (w.store peer).unverified
  /-- Every stored id of the space below the start is unverified (phase C4i). -/
  ghostsIn : ∀ j ∈ (w.store peer).stored, j < id → w.inStartSpace j th = true → j ∈ (w.store peer).unverified

theorem historyStartOk_facts {w : HistoryWorld} {peer : Nat} {th : Option Nat} {id : Nat}
    (h : w.historyStartOk peer th id = true) : HistoryStartFacts w peer th id := by
  unfold HistoryWorld.historyStartOk at h
  simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true',
    List.contains_eq_mem] at h
  obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := h
  have gIn : ∀ j ∈ (w.store peer).stored, j < id → w.inStartSpace j th = true → j ∈ (w.store peer).unverified :=
    fun j hj hlt hs => by
      rcases h5 j hj with (h' | h') | h'
      · omega
      · simp [hs] at h'
      · simpa using h'
  refine ⟨h1, fun t ht => ?_, h3, fun i hi hs => ?_, fun hn j hj hlt => gIn j hj hlt (by subst hn; rfl), gIn⟩
  · subst ht; simpa [Option.all] using h2
  · rcases h4 i hi with h | h
    · exact h
    · simp [hs] at h

@[simp] theorem startAt_stored (s : HStore) (sps : List Space) (id : Nat) : (s.startAt sps id).stored = s.stored :=
  removeFanAllIn_field (·.stored) (fun _ _ _ _ => by simp [HStore.removeIn]) s sps _ _
@[simp] theorem startAt_unverified (s : HStore) (sps : List Space) (id : Nat) :
    (s.startAt sps id).unverified = s.unverified :=
  removeFanAllIn_field (·.unverified) (fun _ _ _ _ => by simp [HStore.removeIn]) s sps _ _
@[simp] theorem startAt_synced (s : HStore) (sps : List Space) (id : Nat) : (s.startAt sps id).synced = s.synced :=
  removeFanAllIn_field (·.synced) (fun _ _ _ _ => by simp [HStore.removeIn]) s sps _ _
@[simp] theorem startAt_behind (s : HStore) (sps : List Space) (id : Nat) : (s.startAt sps id).behind = s.behind :=
  removeFanAllIn_field (·.behind) (fun _ _ _ _ => by simp [HStore.removeIn]) s sps _ _
@[simp] theorem startAt_marks (s : HStore) (sps : List Space) (id : Nat) : (s.startAt sps id).marks = s.marks :=
  removeFanAllIn_field (·.marks) (fun _ _ _ _ => by simp [HStore.removeIn]) s sps _ _

/-- A fan-out's removal in the main history: `[lo, hi]` out of it when the main history is among `sps`. -/
theorem removeFanAllIn_hole (s : HStore) (sps : List Space) (lo hi i : Nat) :
    (s.removeFanAllIn sps lo hi).hole i ↔ s.hole i ∧ ¬ (Space.main ∈ sps ∧ lo ≤ i ∧ i ≤ hi) := by
  unfold HStore.removeFanAllIn
  induction sps generalizing s with
  | nil => simp
  | cons sp rest ih =>
    simp only [List.foldl_cons]
    rw [ih]
    have h1 : (s.removeFanIn sp lo hi).hole i ↔ s.hole i ∧ ¬ (sp = Space.main ∧ lo ≤ i ∧ i ≤ hi) := by
      unfold HStore.removeFanIn
      by_cases hm : sp = Space.main
      · subst hm
        simp only [reaches_main, ite_true, HStore.hole, HStore.removeIn, HStore.withHolesIn, HStore.holesIn, ite_true]
        rw [inHole_subtract]; simp
      · split
        · simp only [HStore.hole, HStore.removeIn, HStore.withHolesIn, hm, ite_false]; simp [hm]
        · simp [hm]
    rw [h1]
    simp only [List.mem_cons]
    constructor
    · rintro ⟨⟨h, h2⟩, h3⟩
      refine ⟨h, fun ⟨h4, h5⟩ => ?_⟩
      rcases h4 with h4 | h4
      · exact h2 ⟨h4.symm, h5⟩
      · exact h3 ⟨h4, h5⟩
    · rintro ⟨h, h2⟩
      exact ⟨⟨h, fun ⟨h4, h5⟩ => h2 ⟨Or.inl h4.symm, h5⟩⟩, fun ⟨h4, h5⟩ => h2 ⟨Or.inr h4, h5⟩⟩

theorem startAt_hole (s : HStore) (sps : List Space) (id i : Nat) :
    (s.startAt sps id).hole i ↔ s.hole i ∧ ¬ (Space.main ∈ sps ∧ 1 ≤ i ∧ i ≤ id - 1) := by
  unfold HStore.startAt; exact removeFanAllIn_hole _ _ _ _ _

/-- A main hole a history's start takes out lies below the start, in a chat's start (a topic's leaves the main history). -/
theorem startAt_removed {s : HStore} {th : Option Nat} {id i : Nat} (hh : s.hole i)
    (hn : ¬ (s.startAt (s.startSpaces th) id).hole i) : th = none ∧ 1 ≤ i ∧ i ≤ id - 1 := by
  obtain ⟨hm, h1, h2⟩ : Space.main ∈ s.startSpaces th ∧ 1 ≤ i ∧ i ≤ id - 1 :=
    Classical.byContradiction fun hc => hn ((startAt_hole _ _ _ _).mpr ⟨hh, hc⟩)
  refine ⟨?_, h1, h2⟩
  cases th with
  | none => rfl
  | some t => exact absurd rfl (threadSpaces_ne t _ hm)

theorem HInv.historyStart {w : HistoryWorld} (hi : HInv w) {peer : Nat} {th : Option Nat} {id : Nat}
    (hf : HistoryStartFacts w peer th id) :
    HInv (w.writeStore peer ((w.store peer).startAt ((w.store peer).startSpaces th) id)) := by
  refine hi.clearWrite (fun i h => ?_) (fun i _ hs => ?_) (fun i _ => ?_) (fun i _ hb => ?_)
    (fun c hc hcp i hh hu hb hclr => ?_) (hbsub := fun b hb => by simp only [raised_behind, startAt_behind] at hb; first | exact hb | exact hb.1)
  · rw [raised_stored, startAt_stored] at h; exact h
  · rw [raised_stored, startAt_stored]; exact hs
  · rw [raised_unverified, startAt_unverified]
  · rw [raised_behind, startAt_behind]; exact hb
  · rw [hole_raised] at hh
    rw [raised_unverified, startAt_unverified] at hu
    rw [raised_behind, startAt_behind] at hb
    rw [raised_stored, startAt_stored]
    have hcs := serverIds_of_mem hi.nodup hc
    by_cases hsh : (w.store peer).hole i
    · obtain ⟨hth, h1, h2⟩ := startAt_removed hsh hh
      subst hth
      have hns : i ∉ c.server := fun hs => by
        have := hf.law i (by rw [← hcp, hcs]; exact hs) rfl; omega
      have hnst : i ∉ (w.store peer).stored := fun hs => hu (hf.ghosts rfl i hs (by omega))
      exact iff_of_false hns hnst
    · have := hi.agrees c hc i (by rw [hcp]; exact hsh) (by rw [hcp]; exact hu) (by rw [hcp]; exact hb) (by clr)
      rw [hcp] at this; exact this


/-- A push of several messages (`newMessages`): the invariants take its step as the moves it equals, `missed` for each
message then a page of all of them (`newMessages_chain`). -/
def HChoice.isPushBatch : HChoice → Bool
  | .newMessages _ _ => true
  | _ => false

theorem HInv.next {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hao : AnchorOk w) {c : HChoice}
    (hp : c.isPushBatch = false) (h : w.next c = some w') : HInv w' := by
  cases c with
  | newMessages => simp [HChoice.isPushBatch] at hp
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    exact (hi.congr rfl rfl rfl rfl rfl rfl : HInv { w with effects := w.effects.eraseIdx i }).perform e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, entry, b, sent⟩, hq, rfl⟩ := h
    have base : HInv { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered token (.page token (pageOf (w.serverIn entry.key.peer entry.sp) entry.direction b) (serverTotal (w.serverIn entry.key.peer entry.sp)) (serverOffset (w.serverIn entry.key.peer entry.sp) entry.direction) false)] } :=
      hi.congr rfl rfl rfl rfl rfl rfl
    have fresh := base.freshRecord { token, gaps := sent, entry, b, ids := pageOf (w.serverIn entry.key.peer entry.sp) entry.direction b, total := serverTotal (w.serverIn entry.key.peer entry.sp), offset := serverOffset (w.serverIn entry.key.peer entry.sp) entry.direction, next := w.nextFor entry.key.peer ((w.sentNewest.lookup token).getD 0 + 1), newest := (w.sentNewest.lookup token).getD 0 } rfl rfl rfl rfl rfl rfl
    have freshW := base.freshWindow { token, gaps := sent, entry, b, ids := pageOf (w.serverIn entry.key.peer entry.sp) entry.direction b, total := serverTotal (w.serverIn entry.key.peer entry.sp), offset := serverOffset (w.serverIn entry.key.peer entry.sp) entry.direction, next := w.nextFor entry.key.peer ((w.sentNewest.lookup token).getD 0 + 1), newest := (w.sentNewest.lookup token).getD 0 } rfl rfl rfl
    refine { base with records := ?_, stale := ?_ }
    · intro r hr hgr hk
      simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact (hi.records r hr hgr hk).transfer rfl rfl rfl rfl
      · exact fresh.transfer rfl rfl rfl rfl
    · intro r hr
      simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact (hi.stale r hr).transfer rfl rfl rfl
      · refine { ids := fun i h => w.nextFor_gt _ _ ((hi.serverIds _).2 i (serverIn_sub (pageOf_sub h))).2
                   (Or.inl (serverIn_sub (pageOf_sub h))), next := w.nextFor_le _ _,
                 real := fun i h => ⟨((hi.serverIds _).2 i (serverIn_sub (pageOf_sub h))).1,
                   hao.serverTop _ i (serverIn_sub (pageOf_sub h))⟩,
                 window := fun h1 h2 i hi' hsp' _ hin => Or.inl (freshW h1 h2 i hi' hsp' hin), inJust := ?_ }
        intro h1 h2 i hi'
        simp only [PageRec.justified] at h1 h2 hi' ⊢
        subst h2
        exact pageOf_inJust (fun j hj => ⟨((hi.serverIds _).2 j (serverIn_sub hj)).1, hao.serverTop _ j (serverIn_sub hj)⟩)
          entry h1 _ _ i hi'
  | fail i | refuse i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.congr rfl rfl rfl rfl rfl rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := h
    cases hr : content.bind w.record? with
    | none =>
      simp only [hr]
      exact hi.congr rfl rfl rfl rfl rfl rfl
    | some r =>
      simp only [hr, Option.map_some, Option.getD_some]
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      have h1 := hi.setRecord { r with batch, gone := some (batch.filter fun id => !(w.serverIds r.entry.key.peer).contains id && (w.store r.entry.key.peer).stored.contains id), found := some (batch.filter fun id => (w.serverIds r.entry.key.peer).contains id) } ((hi.stale r hrm).same rfl rfl rfl rfl rfl) (by
        intro hg hk
        have ok := hi.records r hrm hg hk
        refine { ids := ok.ids, window := ok.window, cands := ok.cands, gone := ?_, batch := ?_, found := ?_ }
        · intro g hg' j hj
          simp only [Option.some.injEq] at hg'; subst hg'
          dsimp only at hj ⊢
          simp only [List.mem_filter, Bool.and_eq_true, Bool.not_eq_true', List.contains_iff_mem] at hj
          exact ⟨by simpa using hj.2.1, hi.storedFresh r.entry.key.peer j hj.2.2⟩
        · intro g hg' j hj hns hst
          simp only [Option.some.injEq] at hg'; subst hg'
          dsimp only at hj hns hst ⊢
          simp [List.mem_filter, hj, hns, hst]
        · intro f hf j hj
          simp only [Option.some.injEq] at hf; subst hf
          left; simpa [List.mem_filter] using (List.mem_filter.mp hj).2)
      exact h1.congr rfl rfl rfl rfl rfl rfl
  | confirmFail i | refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.congr rfl rfl rfl rfl rfl rfl
  | deliver i =>
    simp only [HistoryWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact (hi.congr rfl rfl rfl rfl rfl rfl : HInv { w with inbox := w.inbox.eraseIdx i }).feed x
    · cases h
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.congr rfl rfl rfl rfl rfl rfl
  | want peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · simp only [Option.bind_eq_some_iff] at h
      obtain ⟨e, _, h⟩ := h
      split at h
      · cases h
      · cases h; exact hi.feed _
    · cases h
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.feed _
  | validate peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · simp only [Option.bind_eq_some_iff] at h
      obtain ⟨e, _, h⟩ := h
      split at h
      · cases h
      · cases h; exact hi.feed _
    · cases h
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.feed _
  | viewOn peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h
    · cases h; exact hi.congr rfl rfl rfl rfl rfl rfl
  | viewOff peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact hi.congr rfl rfl rfl rfl rfl rfl
    · cases h
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · split at h
      · rename_i _ hbe
        cases h
        exact HInv.mainEqAt (hi.newInOrder hao hc (by simpa using hbe) rfl rfl rfl rfl rfl rfl) rfl
          ((deliverAll_mainEq _ _ _).raised)
      · cases h; exact hi.missed hc rfl rfl rfl rfl rfl rfl
    · cases h
  | delete peer id =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hc
      cases h
      exact HInv.widenAt (hi.delete (by simpa using hc) rfl rfl rfl rfl rfl rfl) rfl (fun i => by simp) (by simp)
        (by simp) (fun i h => by simpa [HStore.hole] using h)
    · cases h
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · rename_i hcond
      cases h
      simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at hcond
      by_cases hf : (c.reconciles && (w.store peer).synced.isNone) = true
      · have hf' := hf
        simp only [Bool.and_eq_true, Option.isNone_iff_eq_none] at hf'
        simp only [hf, ↓reduceIte]
        simp only [hf'.1, ↓reduceIte]
        exact HInv.mainEqAt (hi.gapFresh hgo hao hc (fun x hx => by have := hcond.2 x hx; simpa using this)
          hcond.1.1.1 hf'.1 hf'.2 rfl rfl rfl rfl rfl rfl) rfl ((gappedAll_mainEq _ _ _ _).raised)
      · simp only [hf, Bool.false_eq_true, ↓reduceIte]
        exact HInv.mainEqAt (hi.gapR4 hgo hao hc (fun x hx => by have := hcond.2 x hx; simpa using this)
          rfl rfl rfl rfl rfl rfl) rfl ((gappedAll_mainEq _ _ _ _).raised)
    · cases h
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · cases h; exact hi.missed hc rfl rfl rfl rfl rfl rfl
    · cases h
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond
      cases h
      simp only [Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem, decide_eq_true_eq] at hcond
      exact HInv.widenAtMain (hi.foreignWrite hcond.1 rfl rfl rfl rfl rfl rfl) rfl ((storeOutAllFresh_mainEq _ _ _).raised)
        (fun i => by simp [HStore.storeOutFresh]) (by simp [HStore.storeOutFresh]) (by simp [HStore.storeOutFresh])
        (fun i h => by
          simp only [HStore.hole, raised_holes, HStore.storeOutFresh] at h ⊢
          exact (inHole_append_uncovered _ _ _ i).mpr (Or.inl h))
    · cases h
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · cases h
      exact HInv.widenAtMain (hi.tooLong hgo hao hc rfl rfl rfl rfl rfl rfl) rfl ((tooLongWrite_mainEq _ _ _ _ _).raised)
        (fun i => by simp [tooLongBase, tooLongClosed0]) (by simp [tooLongBase, tooLongClosed0])
        (by simp [tooLongBase, tooLongClosed0]) (fun i h => by
          simp only [HStore.hole, raised_holes] at h ⊢
          exact tooLongClosed_hole_le h)
    · rename_i hnr
      cases h
      exact hi.accountReset hgo hao hc (by simpa using hnr) rfl rfl rfl rfl rfl rfl
  | resetPastNoTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · rename_i hcond
      cases h
      exact hi.resetPastNoTop hgo hao hc (resetPastNoTop_cond hcond).1 rfl rfl rfl rfl rfl rfl
    · cases h
  | resetPast peer top =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · rename_i hcond
      cases h
      obtain ⟨hrc, htop, hpast⟩ := resetPast_cond hcond
      exact hi.resetPast hgo hao hc hrc htop hpast rfl rfl rfl rfl rfl rfl
    · cases h
  | channelReset peer how =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · rename_i hcond
      cases h
      obtain ⟨hrc, hen⟩ : c.reconciles = false ∧ channelResetEnabled c.server (w.store peer) how = true := by
        simpa using hcond
      exact HInv.mainEqAt (hi.channelReset hgo hao hc hrc (channelReset_cond hen) rfl rfl rfl rfl rfl rfl) rfl
        ((channelResetWrite_mainEq _ _ _ _).raised)
    · cases h
  | seed peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h
    · cases h; exact hi.setStoreMainEq (seedIn_mainEq _ _)
  | retag peer id e =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond; cases h; exact hi.retag (retagOk_facts hcond)
    · cases h
  | clearedTo peer top =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond; cases h; exact hi.clearedTo (clearedToOk_facts hcond)
    · cases h
  | clear peer th =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond; cases h; exact hi.clearIn (clearOk_facts hcond)
    · cases h
  | historyStart peer th id =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond; cases h; exact hi.historyStart (historyStartOk_facts hcond)
    · cases h
  | sentInPlace peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · cases h
      obtain ⟨x, hx⟩ := raised_eq ((w.store peer).storeSentInPlace w.nextId)
      exact hi.newMessage hc rfl rfl (sy := x)
        (by show (w.setStore peer ((w.store peer).storeSentInPlace w.nextId).raised).stores = _; rw [hx]; rfl) rfl rfl rfl
    · cases h
  | dialogTop peer ns =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at h
    obtain ⟨c, hc, top, htop, rfl⟩ := h
    exact hi.dialogTop hc htop
  | deliverOwed peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · cases h
    · rename_i b rest hbr
      cases h
      exact HInv.mainEqAt (hi.deliverOwed hao hc (by rw [hbr, List.take_append_drop]) rfl rfl rfl rfl rfl rfl) rfl
        ((deliverAll_mainEq _ _ _).raised)
  | link peer sp id =>
    simp only [HistoryWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h; exact hi.feed _
    · cases h
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.feed _

/-! ### Every reachable world -/

theorem GapsOk.of {w w' : HistoryWorld} (h : GapsOk w) (hg : w.gaps ≤ w'.gaps)
    (ha : ∀ r ∈ w'.answered, ∃ q ∈ w.answered, r.gaps = q.gaps) (hr : ∀ q ∈ w'.requests, q ∈ w.requests ∨ q.2.2.2 = w'.gaps) :
    GapsOk w' where
  records := fun r hr' => by obtain ⟨q, hq, he⟩ := ha r hr'; have := h.records q hq; omega
  requests := fun q hq => by rcases hr q hq with hq | hq
                             · have := h.requests q hq; omega
                             · omega

theorem setRecord_gaps {w : HistoryWorld} {r r' : PageRec} (hr : r ∈ w.answered) (hg : r'.gaps = r.gaps) :
    ∀ q ∈ (w.setRecord r').answered, ∃ q0 ∈ w.answered, q.gaps = q0.gaps := by
  intro q hq
  rcases setRecord_mem hq with rfl | hq
  · exact ⟨r, hr, hg⟩
  · exact ⟨q, hq, rfl⟩

theorem GapsOk.perform {w : HistoryWorld} (h : GapsOk w) (e : History.Effect Token) : GapsOk (w.performEffect e) := by
  have same : ∀ r ∈ w.answered, ∃ q ∈ w.answered, r.gaps = q.gaps := fun r hr => ⟨r, hr, rfl⟩
  cases e with
  | send t entry b =>
    refine h.of (Nat.le_refl _) same fun q hq => ?_
    simp only [HistoryWorld.performEffect, List.mem_append, List.mem_singleton] at hq
    rcases hq with hq | rfl
    · exact Or.inl hq
    · exact Or.inr rfl
  | startTimer t ms => exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | cancel t => exact h.of (Nat.le_refl _) same fun q hq => Or.inl (List.mem_filter.mp hq).1
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.of (Nat.le_refl _) (setRecord_gaps hrm rfl) fun q hq => Or.inl hq
    · exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.of (Nat.le_refl _) (setRecord_gaps hrm rfl) fun q hq => Or.inl hq
    · exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | commit t plan =>
    simp only [HistoryWorld.performEffect, HistoryWorld.commit]
    split
    · exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · split
      · split
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
      split
      · split
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
      · split
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq

theorem GapsOk.feed {w : HistoryWorld} (h : GapsOk w) (x : History.Input Token) : GapsOk (w.feed x) := by
  unfold HistoryWorld.feed; split
  · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, hr, rfl⟩) fun q hq => Or.inl hq
  · exact h

theorem GapsOk.next {w w' : HistoryWorld} (h : GapsOk w) {c : HChoice} (hn : w.next c = some w') : GapsOk w' := by
  have same : ∀ r ∈ w.answered, ∃ q ∈ w.answered, r.gaps = q.gaps := fun r hr => ⟨r, hr, rfl⟩
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact (h.of (w' := { w with effects := w.effects.eraseIdx i }) (Nat.le_refl _) same fun q hq => Or.inl hq).perform e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, entry, b, sent⟩, hq, rfl⟩ := hn
    refine { records := fun r hr => ?_, requests := fun q hq' => h.requests q (List.mem_of_mem_eraseIdx hq') }
    simp only [List.mem_append, List.mem_singleton] at hr
    rcases hr with hr | rfl
    · exact h.records r hr
    · exact h.requests _ (List.mem_of_getElem? (filter_some hq).1)
  | fail i | refuse i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl (List.mem_of_mem_eraseIdx hq)
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    cases hr : content.bind w.record? with
    | none => simp only [hr]; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    | some r =>
      simp only [hr]
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.of (Nat.le_refl _) (setRecord_gaps hrm rfl) fun q hq => Or.inl hq
  | confirmFail i | refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact (h.of (w' := { w with inbox := w.inbox.eraseIdx i }) (Nat.le_refl _) same fun q hq => Or.inl hq).feed x
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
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
    obtain ⟨_, _, rfl⟩ := hn
    exact h.feed _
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
    obtain ⟨_, _, rfl⟩ := hn
    exact h.feed _
  | viewOn peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | viewOff peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · split at hn
      · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
      · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | newMessages peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · split at hn
      · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
      · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
  | resetPastNoTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
    · cases hn
  | resetPast peer top =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
    · cases hn
  | channelReset peer how =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
    · cases hn
  | seed peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | retag peer id e =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | clearedTo peer top =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | clear peer th =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | historyStart peer th id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | sentInPlace peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | dialogTop peer ns =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hn
    obtain ⟨c, _, top, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | deliverOwed peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | link peer sp id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
      · cases hn; exact h.feed _
    · cases hn
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.feed _

theorem mem_of_lookup : ∀ {l : List (Token × Nat)} {k : Token} {v : Nat}, l.lookup k = some v → (k, v) ∈ l
  | [], _, _, h => by simp [List.lookup] at h
  | (k', v') :: rest, k, v, h => by
    simp only [List.lookup] at h
    split at h
    · rename_i hk
      simp only [Option.some.injEq] at h; subst h
      have : k = k' := by simpa using hk
      subst this; simp
    · exact List.mem_cons_of_mem _ (mem_of_lookup h)

theorem setRecord_facts {w : HistoryWorld} {r r' : PageRec} (hr : r ∈ w.answered) (hg : r'.gaps = r.gaps)
    (hn : r'.next = r.next) (hw : r'.newest = r.newest) (he : r'.entry = r.entry) :
    ∀ q ∈ (w.setRecord r').answered, ∃ q0 ∈ w.answered, q0.gaps = q.gaps ∧ q0.next = q.next ∧ q0.newest = q.newest ∧
      q0.entry.key.peer = q.entry.key.peer := by
  intro q hq
  rcases setRecord_mem hq with rfl | hq
  · exact ⟨r, hr, hg.symm, hn.symm, hw.symm, by rw [he]⟩
  · exact ⟨q, hq, rfl, rfl, rfl, rfl⟩

/-- The server ids after a new id in `peer`'s chat (`newMsgChat`). -/
theorem serverIds_newMsg {w w' : HistoryWorld} (hi : HInv w) {peer : Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (q i : Nat) :
    i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∨ (q = peer ∧ i = w.nextId) := by
  obtain ⟨_, hcp⟩ := chat?_mem hc
  have hg : ∀ d, (newMsgChat c peer w.nextId d).peer = d.peer := fun d => by simp only [newMsgChat]; split <;> rfl
  have hch : w'.chat? q = (w.chat? q).map (newMsgChat c peer w.nextId) := by
    simp only [HistoryWorld.chat?, hchats, List.find?_map]
    congr 1; congr 1; funext d; simp [hg]
  simp only [HistoryWorld.serverIds, hch]
  by_cases hq : q = peer
  · subst hq; rw [hc]; simp [newMsgChat, hcp]
  · cases hcq : w.chat? q with
    | none => simp [hq]
    | some d =>
      have hdp := (chat?_mem hcq).2
      have : (d.peer == q) = true := by simp [hdp]
      have hne : (d.peer == peer) = false := by simp; omega
      simp [newMsgChat, hne, hq]

/-- A message made while the channel is behind (a missed one, or a push held by R5): the server and the owed ids gain
the fresh id, nothing is stored. -/
theorem AnchorOk.owe {w w' : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {peer : Nat} {c : HChat}
    (hc : w.chat? peer = some c) (htop : w.nextId ≤ topId)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1)
    (hstores : w'.stores = (w.setStore peer { w.store peer with behind := (w.store peer).behind ++ [w.nextId] }).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let x := w.nextId
  let s' : HStore := { s with behind := s.behind ++ [x] }
  have hst : ∀ q, w'.store q = if q = peer then s' else w.store q := fun q => by
    have : w'.store q = (w.setStore peer s').store q := by simp [HistoryWorld.store, hstores, s', s, x]
    rw [this, store_setStore]
  have hsrv := serverIds_newMsg hi hc hchats
  have hfresh : ∀ i ∈ c.server, i < x := fun i hi' => hi.fresh c hcm i hi'
  have hsx : ∀ j ∈ s.stored, j < x := fun j hj => hi.storedFresh peer j hj
  have hax : s.anchor < x := h.synced peer
  have hok := h.chat c hcm
  rw [hcp] at hok
  refine h.update hst (fun c' hc' => ?_) ?_ (fun b hb => ?_) ?_ (fun i hu => ?_) (by rw [hnext]; omega)
    (by rw [hsent, hnext]; exact fun q hq => Nat.lt_succ_of_lt (h.sent q hq)) (by rw [hans]; exact h.recNewest)
    (fun r hr hgr i hi' hle => ?_) (fun r hr hrc hsy i hi' hle => ?_)
  · rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      left
      have hceq : newMsgChat d peer x d = { d with server := d.server ++ [x] } := by simp [newMsgChat, hdp]
      refine ⟨by simp [newMsgChat, hdp], ?_⟩
      rw [hceq]
      refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_, confGhosts := ?_,
               top := fun i hi' => by
                 rcases List.mem_append.mp hi' with hi' | hi'
                 · exact hok.top i hi'
                 · simp at hi'; omega }
      · intro i hi' hle
        rcases List.mem_append.mp hi' with hi' | hi'
        · exact hok.r1 i hi' hle
        · simp at hi'; subst hi'; exact absurd hle (by show ¬ x ≤ s.anchor; omega)
      · intro a ha i hi' hlt
        rcases List.mem_append.mp hi' with hi' | hi'
        · rcases hok.above a ha i hi' hlt with h' | h'
          · exact Or.inl h'
          · exact Or.inr (List.mem_append_left _ h')
        · simp at hi'; exact Or.inr (by simp [s', hi'])
      · intro b hb hbs
        rcases List.mem_append.mp hb with hb | hb
        · rcases List.mem_append.mp hbs with hbs | hbs
          · exact hok.owed b hb hbs
          · simp at hbs; exact absurd (h.bound peer b hb).1 (by omega)
        · simp at hb; subst hb; exact Or.inr (Or.inr hsx)
      · intro b hb i hi' hlt
        rcases List.mem_append.mp hi' with hi' | hi'
        · rcases List.mem_append.mp hb with hb | hb
          · rcases hok.aboveOwed b hb i hi' hlt with h' | h'
            · exact Or.inl h'
            · exact Or.inr (List.mem_append_left _ h')
          · simp at hb; subst hb; exact absurd (hfresh i hi') (by omega)
        · simp at hi'; exact Or.inr (by simp [s', hi'])
      · intro a ha has hab
        have hne : a ≠ x := fun e => by
          have : s.anchor = a := by
            show s.synced.getD 0 = a
            rw [show s.synced = s'.synced from rfl, ha]; rfl
          omega
        rcases List.mem_append.mp has with has | has
        · rcases List.mem_append.mp hab with hab | hab
          · exact hok.anchorTop a ha has hab
          · simp at hab; exact absurd hab hne
        · simp at has; exact absurd has hne
      · intro a ha i hi' hns
        rw [hclw]; exact hok.ghosts a ha i hi' (fun h' => hns (List.mem_append_left _ h'))
      · intro hr i hi' hns hx
        have hg := hok.confGhosts hr i hi' (fun h' => hns (List.mem_append_left _ h')) (excuse_of hx (by xcl) (fun hb => by rcases List.mem_append.mp hb with h | h; exact h; simp at h; have := hsx i hi'; omega))
        refine ⟨hg.1, fun hsn b hb => ?_⟩
        rcases List.mem_append.mp hb with hb | hb
        · exact hg.2 hsn b hb
        · simp at hb; subst hb; exact hsx i hi'
    · right
      exact ⟨by simp [newMsgChat, hdp], by simp [newMsgChat, hdp, hd]⟩
  · exact List.pairwise_append.mpr ⟨h.sorted peer, by simp, fun a ha b hb => by
      simp at hb; subst hb; exact (h.bound peer a ha).1⟩
  · rcases List.mem_append.mp hb with hb | hb
    · exact ⟨by rw [hnext]; exact Nat.lt_succ_of_lt (h.bound peer b hb).1, (h.bound peer b hb).2⟩
    · simp at hb; subst hb; exact ⟨by rw [hnext]; omega, htop⟩
  · rw [hnext]; simp only [HStore.anchor] at hax ⊢; simp [s']; omega
  · exact h.unverified peer i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    rcases (hsrv _ i).mp hi' with hi' | ⟨hp, rfl⟩
    · rw [hst]
      by_cases hp : r.entry.key.peer = peer
      · simp only [hp, ite_true]
        rcases h.after r hr hgr i hi' hle with h' | h'
        · exact Or.inl (by rw [hp] at h'; exact h')
        · exact Or.inr (List.mem_append_left _ (by rw [hp] at h'; exact h'))
      · simp only [hp, ite_false]; exact h.after r hr hgr i hi' hle
    · rw [hst, hp]; simp only [ite_true]; right; simp [s', x]
  · rw [hans] at hr
    rcases (hsrv _ i).mp hi' with hi' | ⟨hp, rfl⟩
    · rw [hst] at hsy ⊢
      by_cases hp : r.entry.key.peer = peer
      · simp only [hp, ite_true] at hsy ⊢
        rcases h.afterNone r hr ((newMsgChat_reconciles hchats _).symm.trans hrc) (by rw [hp]; exact hsy) i hi' hle with h' | h'
        · exact Or.inl (by rw [hp] at h'; exact h')
        · exact Or.inr (List.mem_append_left _ (by rw [hp] at h'; exact h'))
      · simp only [hp, ite_false] at hsy ⊢; exact h.afterNone r hr ((newMsgChat_reconciles hchats _).symm.trans hrc) hsy i hi' hle
    · rw [hst, hp]; simp only [ite_true]; right; simp [s', x]

/-- The derived anchor stays below the next id: it rises at most to the newest stored id. -/
theorem raised_anchor_lt {s : HStore} {N : Nat} (ha : s.anchor < N) (hs : ∀ j ∈ s.stored, j < N) :
    s.raised.anchor < N := by
  unfold HStore.raised
  split
  · rename_i a n hsy hn
    dsimp only
    split
    · simp only [HStore.anchor, Option.getD_some]
      have hnN := hs n (listMax_mem hn)
      cases lowestHoledAbove s.holes a <;> simp <;> omega
    · exact ha
  · exact ha

/-- `ChatOk` through the derived anchor, the agreement read from the world that holds the raised store. -/
theorem ChatOk.raisedIn {w' : HistoryWorld} (hm : HMatch w') {c' : HChat} (hc' : c' ∈ w'.chats) {X : HStore}
    (hX : w'.store c'.peer = X.raised) (hok : ChatOk c' X cl) (hunv : ∀ i ∈ X.unverified, i ∈ X.stored) :
    ChatOk c' X.raised cl :=
  hok.raised hunv

/-- A delivered deletion: the server and the store lose the id. -/
theorem AnchorOk.delete {w w' : HistoryWorld} (hi : HInv w) (hm : HMatch w') (h : AnchorOk w) {peer id : Nat}
    (hid : id ∈ w.serverIds peer)
    (hchats : w'.chats = w.chats.map (delChat peer id)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer { w.store peer with stored := (w.store peer).stored.filter (· != id), unverified := (w.store peer).unverified.filter (· != id) }).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  let s := w.store peer
  let X : HStore := { s with stored := s.stored.filter (· != id), unverified := s.unverified.filter (· != id) }
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hXs : ∀ i, i ∈ X.stored ↔ i ∈ s.stored ∧ i ≠ id := fun i => by simp [X]
  have hXu : ∀ i, i ∈ X.unverified ↔ i ∈ s.unverified ∧ i ≠ id := fun i => by simp [X]
  have hdg : ∀ d, (delChat peer id d).peer = d.peer := fun d => by simp only [delChat]; split <;> rfl
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = peer ∧ i = id) := by
    intro q i
    have hch : w'.chat? q = (w.chat? q).map (delChat peer id) := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hdg]
    simp only [HistoryWorld.serverIds, hch]
    cases hcq : w.chat? q with
    | none => simp
    | some d =>
      have hdp := (chat?_mem hcq).2
      by_cases hq : q = peer
      · subst hq; simp [delChat, hdp]
      · have hne : (d.peer == peer) = false := by simp; omega
        simp [delChat, hne, hq]
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    rw [hXu] at hu; rw [hXs]; exact ⟨h.unverified peer i hu.1, hu.2⟩
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind]; exact h.sorted peer) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm)
    (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest) (fun r hr hgr i hi' hle => ?_)
    (fun r hr hrc hsy i hi' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · left
      have hp' : (delChat peer id d).peer = peer := by rw [hdg]; exact hdp
      refine ⟨hp', ChatOk.raisedIn hm hc'0 (by rw [hst, hp']; simp) ?_ hunvX⟩
      have hok := h.chat d hd
      rw [hdp] at hok
      have hceq : delChat peer id d = { d with server := d.server.filter (· != id) } := by simp [delChat, hdp]
      rw [hceq]
      have hsv : ∀ i, i ∈ d.server.filter (· != id) ↔ i ∈ d.server ∧ i ≠ id := fun i => by simp
      refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
               confGhosts := fun hr i hi' hns hx => by
                 rw [hXs] at hi'
                 have hg := hok.confGhosts hr i hi'.1 (fun h' => hns ((hsv i).mpr ⟨h', hi'.2⟩)) (excuse_of hx (by xcl) (fun hb => by bh))
                 refine ⟨?_, hg.2⟩
                 rcases hg.1 with h' | h'
                 · exact Or.inl h'
                 · exact Or.inr ((hXu i).mpr ⟨h', hi'.2⟩),
               top := fun i hi' => hok.top i ((hsv i).mp hi').1 }
      · intro i hi' hle
        rw [hsv] at hi'
        rcases hok.r1 i hi'.1 hle with h' | h'
        · exact Or.inl ((hXs i).mpr ⟨h', hi'.2⟩)
        · exact Or.inr h'
      · intro a ha i hi' hlt
        rw [hsv] at hi'
        rcases hok.above a ha i hi'.1 hlt with h' | h'
        · exact Or.inl ((hXs i).mpr ⟨h', hi'.2⟩)
        · exact Or.inr h'
      · intro b hb hbs
        rw [hsv] at hbs
        rcases hok.owed b hb hbs.1 with h' | h' | h'
        · exact Or.inl ((hXs b).mpr ⟨h', hbs.2⟩)
        · exact Or.inr (Or.inl h')
        · exact Or.inr (Or.inr fun j hj => h' j ((hXs j).mp hj).1)
      · intro b hb i hi' hlt
        rw [hsv] at hi'
        rcases hok.aboveOwed b hb i hi'.1 hlt with h' | h'
        · exact Or.inl ((hXs i).mpr ⟨h', hi'.2⟩)
        · exact Or.inr h'
      · intro a ha has hab
        rw [hsv] at has
        exact (hXs a).mpr ⟨hok.anchorTop a ha has.1 hab, has.2⟩
      · intro a ha i hi' hns
        rw [hXs] at hi'
        rw [hsv] at hns
        rcases hok.ghosts a ha i hi'.1 (fun h' => hns ⟨h', hi'.2⟩) with h' | h'
        · exact Or.inl ((hXu i).mpr ⟨h', hi'.2⟩)
        · exact Or.inr (by rw [hclw]; exact h')
    · right
      exact ⟨by rw [hdg]; exact hdp, by simp [delChat, hdp, hd]⟩
  · rw [raised_behind] at hb
    exact ⟨by rw [hnext]; exact (h.bound peer b hb).1, (h.bound peer b hb).2⟩
  · rw [hnext]
    exact raised_anchor_lt (h.synced peer) (fun j hj => hi.storedFresh peer j ((hXs j).mp hj).1)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    rw [hsrv] at hi'
    rw [hst]
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind]
      have hne : i ≠ id := fun e => hi'.2 ⟨hp, e⟩
      rcases h.after r hr hgr i hi'.1 hle with h' | h'
      · exact Or.inl ((hXs i).mpr ⟨by rw [hp] at h'; exact h', hne⟩)
      · exact Or.inr (by rw [hp] at h'; exact h')
    · simp only [hp, ite_false]; exact h.after r hr hgr i hi'.1 hle
  · rw [hans] at hr
    rw [hsrv] at hi'
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind] at hsy ⊢
      have hne : i ≠ id := fun e => hi'.2 ⟨hp, e⟩
      rcases h.afterNone r hr ((delChat_reconciles hchats _).symm.trans hrc) (by rw [hp]; exact raised_synced_none (s := X) hsy) i hi'.1 hle with h' | h'
      · exact Or.inl ((hXs i).mpr ⟨by rw [hp] at h'; exact h', hne⟩)
      · exact Or.inr (by rw [hp] at h'; exact h')
    · simp only [hp, ite_false] at hsy ⊢; exact h.afterNone r hr ((delChat_reconciles hchats _).symm.trans hrc) hsy i hi'.1 hle

/-- Another fill stores a server message out of order (R2): stored with `[a + 1, id − 1]` holed below it. An owed id
it passes is at or below the anchor (R1 has it), under R2's hole, or above it still. -/
theorem AnchorOk.foreignWrite {w w' : HistoryWorld} (hi : HInv w) (hm : HMatch w') (h : AnchorOk w) {peer id : Nat}
    (hid : id ∈ w.serverIds peer) (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer ((w.store peer).storeOutFresh id)).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  let s := w.store peer
  let X := s.storeOutFresh id
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hXs : ∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i = id := fun i => by simp [X, HStore.storeOutFresh]
  have hXh : ∀ i, X.hole i ↔ s.hole i ∨ (s.anchor + 1 ≤ i ∧ i ≤ id - 1) := fun i => by
    simp only [HStore.hole, X, HStore.storeOutFresh]; exact inHole_append_uncovered _ _ _ i
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => (hXs i).mpr (Or.inl (h.unverified peer i hu))
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind]; exact h.sorted peer) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm)
    (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest) (fun r hr hgr i hi' hle => ?_)
    (fun r hr hrc hsy i hi' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = peer
    · left
      refine ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) ?_ hunvX⟩
      have hok := h.chat c' hc'
      rw [hdp] at hok
      have hcs : c'.server = w.serverIds peer := by rw [← hdp]; exact (serverIds_of_mem hi.nodup hc').symm
      refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
               confGhosts := fun hr i hi' hns hx => by
                 rcases (hXs i).mp hi' with h1 | rfl
                 · have hg := hok.confGhosts hr i h1 hns (excuse_of hx (by xcl) (fun hb => by bh))
                   refine ⟨?_, hg.2⟩
                   rcases hg.1 with h' | h'
                   · exact Or.inl ((hXh i).mpr (Or.inl h'))
                   · exact Or.inr h'
                 · exact absurd (by rw [hcs]; exact hid) hns,
               top := hok.top }
      · intro i hi' hle
        rcases hok.r1 i hi' hle with h' | h'
        · exact Or.inl ((hXs i).mpr (Or.inl h'))
        · exact Or.inr ((hXh i).mpr (Or.inl h'))
      · intro a ha i hi' hlt
        rcases hok.above a ha i hi' hlt with h' | h'
        · exact Or.inl ((hXs i).mpr (Or.inl h'))
        · exact Or.inr h'
      · intro b hb hbs
        rcases hok.owed b hb hbs with h' | h' | h'
        · exact Or.inl ((hXs b).mpr (Or.inl h'))
        · exact Or.inr (Or.inl ((hXh b).mpr (Or.inl h')))
        · by_cases hbi : b = id
          · exact Or.inl ((hXs b).mpr (Or.inr hbi))
          by_cases hlt : b < id
          · by_cases hba : b ≤ s.anchor
            · rcases hok.r1 b hbs hba with h'' | h''
              · exact Or.inl ((hXs b).mpr (Or.inl h''))
              · exact Or.inr (Or.inl ((hXh b).mpr (Or.inl h'')))
            · exact Or.inr (Or.inl ((hXh b).mpr (Or.inr ⟨by omega, by omega⟩)))
          · exact Or.inr (Or.inr fun j hj => by
              rcases (hXs j).mp hj with hj | hj
              · exact h' j hj
              · omega)
      · intro b hb i hi' hlt
        rcases hok.aboveOwed b hb i hi' hlt with h' | h'
        · exact Or.inl ((hXs i).mpr (Or.inl h'))
        · exact Or.inr h'
      · intro a ha has hab
        exact (hXs a).mpr (Or.inl (hok.anchorTop a ha has hab))
      · intro a ha i hi' hns
        rcases (hXs i).mp hi' with hi' | hi'
        · rw [hclw]; exact hok.ghosts a ha i hi' hns
        · subst hi'; rw [hcs] at hns; exact absurd hid hns
    · right; exact ⟨hdp, hc'⟩
  · rw [raised_behind] at hb
    exact ⟨by rw [hnext]; exact (h.bound peer b hb).1, (h.bound peer b hb).2⟩
  · rw [hnext]
    exact raised_anchor_lt (h.synced peer) (fun j hj => by
      rcases (hXs j).mp hj with hj | hj
      · exact hi.storedFresh peer j hj
      · subst hj; exact ((hi.serverIds peer).2 _ hid).2)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    rw [hsv] at hi'
    rw [hst]
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind]
      rcases h.after r hr hgr i hi' hle with h' | h'
      · exact Or.inl ((hXs i).mpr (Or.inl (by rw [hp] at h'; exact h')))
      · exact Or.inr (by rw [hp] at h'; exact h')
    · simp only [hp, ite_false]; exact h.after r hr hgr i hi' hle
  · rw [hans] at hr
    rw [hsv] at hi'
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind] at hsy ⊢
      rcases h.afterNone r hr ((reconciles_congr hchats _).symm.trans hrc) (by rw [hp]; exact raised_synced_none (s := X) hsy) i hi' hle with h' | h'
      · exact Or.inl ((hXs i).mpr (Or.inl (by rw [hp] at h'; exact h')))
      · exact Or.inr (by rw [hp] at h'; exact h')
    · simp only [hp, ite_false] at hsy ⊢; exact h.afterNone r hr ((reconciles_congr hchats _).symm.trans hrc) hsy i hi' hle

/-- A channel's too-long answer (F-1): the newest stored, the hole from just above the anchor to just below the top
(what of it no hole covers), every stored id unverified, the anchor at the top, nothing owed; every record is stale. -/
theorem AnchorOk.tooLong {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hm : HMatch w') (h : AnchorOk w)
    {peer : Nat} {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (tooLongStore (w.store peer) (c.server.filter (!drop.contains ·)))).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps + 1)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let S := c.server.filter (!drop.contains ·)
  let X := tooLongStore s S
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hSsub : ∀ i ∈ S, i ∈ c.server := fun i hi' => (List.mem_filter.mp hi').1
  have hnewS : ∀ i ∈ S.reverse.take hCount, i ∈ S := fun i hi' => List.mem_reverse.mp (List.mem_of_mem_take hi')
  have hXs : ∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i ∈ S.reverse.take hCount := fun i => by
    simp only [X, tooLongStore_stored, tooLongBase, List.mem_append, List.mem_filter, Bool.not_eq_true',
      List.contains_eq_mem, decide_eq_false_iff_not]
    constructor
    · rintro (h' | ⟨h', _⟩)
      · exact Or.inl h'
      · exact Or.inr h'
    · rintro (h' | h')
      · exact Or.inl h'
      · by_cases hs : i ∈ s.stored
        · exact Or.inl hs
        · exact Or.inr ⟨h', hs⟩
  have hXu : ∀ i, i ∈ X.unverified ↔ i ∈ s.unverified ∨ i ∈ s.stored := fun i => by simp [X, tooLongBase]
  have hXb : X.behind = [] := by simp [X, tooLongBase]
  -- the top's clear (H1) takes only holes from the top up, when the anchor lies below the top
  have hXh : ∀ i, (∀ top, listMax S = some top → s.clearsAbove top = true → i < top) →
      s.hole i ∨ (∃ hh ∈ (tooLongHole s.synced S).toList, hh.1 ≤ i ∧ i ≤ hh.2) → X.hole i := by
    intro i hk h'
    refine tooLongStore_hole_keep ?_ hk
    simp only [HStore.hole, tooLongBase]
    rcases h' with ⟨x, hx, hxi⟩ | ⟨x, hx, hxi⟩
    · exact ⟨x, List.mem_append_left _ hx, hxi⟩
    · generalize tooLongHole s.synced S = th at hx ⊢
      cases th with
      | none => cases hx
      | some y =>
        simp at hx; subst hx
        simp only [Option.map_some, Option.getD_some]
        exact (inHole_append_uncovered _ _ _ i).mpr (Or.inr hxi)
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    rcases (hXu i).mp hu with hu | hu
    · exact (hXs i).mpr (Or.inl (h.unverified peer i hu))
    · exact (hXs i).mpr (Or.inl hu)
  have hholeLt : ∀ i, (∃ hh ∈ (tooLongHole s.synced S).toList, hh.1 ≤ i ∧ i ≤ hh.2) →
      ∀ top, listMax S = some top → s.clearsAbove top = true → i < top := by
    intro i ⟨hh, hhm, _, hih⟩ top htop _
    have hpos : 0 < top := hi.pos c hcm top (hSsub top (listMax_mem htop))
    simp only [tooLongHole, htop, Option.map_some, Option.getD_some] at hhm
    split at hhm
    · simp at hhm; subst hhm; simp only at hih; omega
    · cases hhm
  have hok := h.chat c hcm
  rw [hcp] at hok
  have hsorted : S.Pairwise (· < ·) := (hi.sorted c hcm).filter _
  have hdg : ∀ d, (gapChat peer drop d).peer = d.peer := fun d => by simp only [gapChat]; split <;> rfl
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, hXb]; simp) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm)
    (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest) (fun r hr hgr i hi' hle => ?_)
    (fun r hr hrc hsy i hi' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      left
      have hp' : (gapChat peer drop d).peer = peer := by rw [hdg]; exact hdp
      refine ⟨hp', ChatOk.raisedIn hm hc'0 (by rw [hst, hp']; simp) ?_ hunvX⟩
      have hceq : gapChat peer drop d = { d with server := S } := by simp [gapChat, hdp, S]
      rw [hceq]
      refine { r1 := ?_, above := ?_, owed := fun b hb => (by rw [hXb] at hb; cases hb),
               aboveOwed := fun b hb => (by rw [hXb] at hb; cases hb),
               anchorTop := fun a _ _ hab => (by rw [hXb] at hab; cases hab), ghosts := ?_,
               confGhosts := fun _ i hi' hns hx => by
                 refine ⟨?_, fun _ b hb => by rw [hXb] at hb; cases hb⟩
                 rcases (hXs i).mp hi' with h1 | h1
                 · exact Or.inr ((hXu i).mpr (Or.inr h1))
                 · exact absurd (List.mem_reverse.mp (List.mem_of_mem_take h1)) hns,
               top := fun i hi' => hok.top i (hSsub i hi') }
      · intro i hi' hle
        cases ht : listMax S with
        | none => rw [listMax_none ht] at hi'; cases hi'
        | some t =>
          have hXa : X.anchor = max s.anchor t := by simp [X, tooLongBase, HStore.anchor, ht]
          rw [hXa] at hle
          by_cases hai : i ≤ s.anchor
          · rcases hok.r1 i (hSsub i hi') hai with h' | h'
            · exact Or.inl ((hXs i).mpr (Or.inl h'))
            · -- at or below the old anchor, which the clear runs above (`clearsAbove`)
              refine Or.inr (hXh i (fun top htop hcl => ?_) (Or.inl h'))
              have hpos : 0 < i := hi.pos _ hcm i (hSsub i hi')
              cases hsy : s.synced with
              | none => simp [HStore.anchor, hsy] at hai; omega
              | some a =>
                simp [HStore.clearsAbove, hsy] at hcl; simp [HStore.anchor, hsy] at hai; omega
          · rcases tooLong_covers hsorted (s := s) ⟨by simp only [HStore.anchor] at hai; omega,
              hok.top i (hSsub i hi')⟩ hi' with h' | h'
            · exact Or.inl ((hXs i).mpr (Or.inr h'))
            · exact Or.inr (hXh i (hholeLt i h') (Or.inr h'))
      · intro a ha i hi' hlt
        cases ht : listMax S with
        | none => rw [listMax_none ht] at hi'; cases hi'
        | some t =>
          have : t ≤ a := by simp [X, tooLongBase, ht] at ha; omega
          exact absurd (listMax_ge ht i hi') (by omega)
      · intro a _ i hi' hns
        rcases (hXs i).mp hi' with h' | h'
        · exact Or.inl ((hXu i).mpr (Or.inr h'))
        · exact absurd (hnewS i h') hns
    · right
      exact ⟨by rw [hdg]; exact hdp, by simp [gapChat, hdp, hd]⟩
  · rw [raised_behind, hXb] at hb; cases hb
  · rw [hnext]
    have hXa : X.anchor < w.nextId := by
      cases ht : listMax S with
      | none => simp [X, tooLongBase, HStore.anchor, ht]; exact h.synced peer
      | some t =>
        simp only [X, tooLongStore_synced, tooLongBase, HStore.anchor, ht, Option.getD_some]
        have h1 : s.anchor < w.nextId := h.synced peer
        have h2 := hi.fresh c hcm t (hSsub t (listMax_mem ht))
        simp only [HStore.anchor] at h1
        omega
    exact raised_anchor_lt hXa (fun j hj => by
      rcases (hXs j).mp hj with hj | hj
      · exact hi.storedFresh peer j hj
      · exact hi.fresh c hcm j (hSsub j (hnewS j hj)))
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · rw [hans] at hr
    rw [hst] at hsy
    have hsv := serverIds_gapChat hchats
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true] at hsy
      have hX : X.synced = none := raised_synced_none hsy
      have hS : S = [] := by
        cases hm : listMax S with
        | none => exact listMax_none hm
        | some t => simp [X, tooLongBase, hm] at hX
      have hi2 := (hsv _ i).mp hi'
      rw [hp] at hi2
      have hcs : w.serverIds peer = c.server := by rw [← hcp]; exact serverIds_of_mem hi.nodup hcm
      have : i ∈ S := List.mem_filter.mpr ⟨hcs ▸ hi2.1, by simpa using fun hd => hi2.2 ⟨rfl, hd⟩⟩
      rw [hS] at this; cases this
    · rw [hst]; simp only [hp, ite_false] at hsy ⊢
      exact h.afterNone r hr ((gapChat_reconciles hchats _).symm.trans hrc) hsy i ((hsv _ i).mp hi').1 hle

/-- A gap's store, by case: above the anchor (R4) the hole from just above it, the anchor raised, the owed ids it
passes dropped; otherwise the hole over `[lo, hi]` only. -/
theorem gapped_cases (s : HStore) (lo hi next : Nat) :
    (∃ a, s.synced = some a ∧ a < hi ∧ s.gapped lo hi next = { s with holes := s.holes ++ [(min lo (a + 1), hi)], synced := some (max a (min hi (next - 1))), behind := s.behind.filter (max a (min hi (next - 1)) < ·) }) ∨
    ((∀ a, s.synced = some a → hi ≤ a) ∧ s.gapped lo hi next = { s with holes := s.holes ++ [(lo, hi)] }) := by
  cases ha : s.synced with
  | none => right; exact ⟨fun a h => (by cases h), (by simp [HStore.gapped, ha])⟩
  | some a =>
    by_cases hle : hi ≤ a
    · right; exact ⟨fun a' h => (by simp at h; subst h; exact hle), (by simp [HStore.gapped, ha, hle])⟩
    · left; exact ⟨a, rfl, (by omega), (by simp [HStore.gapped, ha, hle])⟩

/-- A gap in R4's shape: the server drops `drop` unheard, the store holes the gap (from just above the anchor when it
reaches above it, the anchor raised to its end and the owed ids it passes dropped); every record is stale. -/
theorem AnchorOk.gap {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hm : HMatch w') (h : AnchorOk w)
    {peer lo hi' : Nat} {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hdrop : ∀ x ∈ drop, lo ≤ x ∧ x ≤ hi') (hnf : c.reconciles = true → (w.store peer).synced ≠ none)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (({ w.store peer with
      unverified := (gapStore (w.store peer) c.reconciles lo hi').unverified } : HStore).gapped lo hi' w.nextId)).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps + 1)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let u : HStore := { s with unverified := (gapStore s c.reconciles lo hi').unverified }
  let X := u.gapped lo hi' w.nextId
  let S := c.server.filter (!drop.contains ·)
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hSsub : ∀ i ∈ S, i ∈ c.server := fun i hi'' => (List.mem_filter.mp hi'').1
  have hSnd : ∀ i ∈ c.server, i ∉ drop → i ∈ S := fun i h1 h2 => by simp [S, h1, h2]
  have hXs : X.stored = s.stored := by simp [X, u]
  have hXu : ∀ i, i ∈ X.unverified ↔ i ∈ s.unverified ∨ (c.reconciles = false ∧ i ∈ s.stored ∧ lo ≤ i ∧ i ≤ hi') :=
    fun i => by cases hr : c.reconciles <;> simp [X, u, gapStore, hr]
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    rw [hXs]
    rcases (hXu i).mp hu with hu | hu
    · exact h.unverified peer i hu
    · exact hu.2.1
  have hok := h.chat c hcm
  rw [hcp] at hok
  have hdg : ∀ d, (gapChat peer drop d).peer = d.peer := fun d => by simp only [gapChat]; split <;> rfl
  -- the gap's store, by case
  have hcase := gapped_cases u lo hi' w.nextId
  have hXh : ∀ i, s.hole i → X.hole i := fun i hh => gapped_hole (s := u) (Or.inl hh)
  have hXb : ∀ b ∈ X.behind, b ∈ s.behind := fun b hb => gapped_behind_sub (s := u) hb
  refine h.update hst (fun c' hc' => ?_) ?_ (fun b hb => ?_) ?_ (fun i hu => ?_) (Nat.le_of_eq hnext.symm)
    (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest) (fun r hr hgr i hi'' hle => ?_)
    (fun r hr hrc hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      subst hdp
      left
      have hp' : (gapChat d.peer drop d).peer = d.peer := hdg d
      refine ⟨hp', ChatOk.raisedIn hm hc'0 (by rw [hst, hp']; simp) ?_ hunvX⟩
      have hceq : gapChat d.peer drop d = { d with server := S } := by simp [gapChat, S]
      rw [hceq]
      rcases hcase with ⟨a, ha, hlt, he⟩ | ⟨hle, he⟩
      · -- R4: above the anchor
        let a' := max a (min hi' (w.nextId - 1))
        have hXa : X.synced = some a' := by simp only [X]; rw [he]
        have hXbeh : X.behind = s.behind.filter (a' < ·) := by simp only [X]; rw [he]
        have hXho : ∀ i, a + 1 ≤ i → i ≤ hi' → X.hole i := fun i h1 h2 => by
          simp only [X, HStore.hole]; rw [he]
          exact ⟨_, List.mem_append_right _ (List.mem_singleton_self _), by simp; omega, h2⟩
        have hsa : s.synced = some a := ha
        refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
                 confGhosts := ?_, top := fun i hi'' => hok.top i (hSsub i hi'') }
        · intro i hi'' hle'
          have hle'' : i ≤ a' := by simp only [HStore.anchor, hXa, Option.getD_some] at hle'; exact hle'
          by_cases hai : i ≤ a
          · rcases hok.r1 i (hSsub i hi'') (by show i ≤ s.anchor; simp only [HStore.anchor, hsa, Option.getD_some]; exact hai) with h' | h'
            · exact Or.inl (by rw [hXs]; exact h')
            · exact Or.inr (hXh i h')
          · exact Or.inr (hXho i (by omega) (by omega))
        · intro a'' ha'' i hi'' hlt'
          rw [hXa] at ha''; simp only [Option.some.injEq] at ha''; subst ha''
          rcases hok.above a hsa i (hSsub i hi'') (by omega) with h' | h'
          · exact Or.inl (by rw [hXs]; exact h')
          · exact Or.inr (by rw [hXbeh]; exact List.mem_filter.mpr ⟨h', by simpa using hlt'⟩)
        · intro b hb hbs
          rcases hok.owed b (hXb b hb) (hSsub b hbs) with h' | h' | h'
          · exact Or.inl (by rw [hXs]; exact h')
          · exact Or.inr (Or.inl (hXh b h'))
          · exact Or.inr (Or.inr (by rw [hXs]; exact h'))
        · intro b hb i hi'' hlt'
          rw [hXbeh] at hb
          obtain ⟨hb0, hba⟩ := List.mem_filter.mp hb
          simp only [decide_eq_true_eq] at hba
          rcases hok.aboveOwed b hb0 i (hSsub i hi'') hlt' with h' | h'
          · exact Or.inl (by rw [hXs]; exact h')
          · exact Or.inr (by rw [hXbeh]; exact List.mem_filter.mpr ⟨h', by simp; omega⟩)
        · intro a'' ha'' _ hab
          rw [hXa] at ha''; simp only [Option.some.injEq] at ha''; subst ha''
          rw [hXbeh] at hab
          simp at hab
        · intro a'' ha'' i hi'' hns
          rw [hXa] at ha''; simp only [Option.some.injEq] at ha''; subst ha''
          rw [hXs] at hi''
          by_cases hon : i ∈ d.server
          · have hid : i ∈ drop := Classical.byContradiction fun hnd => hns (hSnd i hon hnd)
            obtain ⟨h1, h2⟩ := hdrop i hid
            cases hr : d.reconciles
            · exact Or.inl ((hXu i).mpr (Or.inr ⟨hr, hi'', h1, h2⟩))
            · right; left
              have := hi.storedFresh d.peer i hi''
              omega
          · rcases hok.ghosts a hsa i hi'' hon with h' | h' | h'
            · exact Or.inl ((hXu i).mpr (Or.inl h'))
            · exact Or.inr (Or.inl (by omega))
            · exact Or.inr (Or.inr (by rw [hclw]; exact h'))
        · intro hr i hi'' hns hx
          refine ⟨?_, fun hsn => by rw [hXa] at hsn; cases hsn⟩
          rw [hXs] at hi''
          by_cases hon : i ∈ d.server
          · have hid : i ∈ drop := Classical.byContradiction fun hnd => hns (hSnd i hon hnd)
            exact Or.inl (gapped_hole (s := u) (Or.inr (hdrop i hid)))
          · rcases (hok.confGhosts hr i hi'' hon (excuse_of hx (by xcl) (fun hb => by bh))).1 with h' | h'
            · exact Or.inl (hXh i h')
            · exact Or.inr ((hXu i).mpr (Or.inl h'))
      · -- at or below the anchor, or without one: the hole only
        have hXa : X.synced = s.synced := by simp only [X]; rw [he]
        have hXbeh : X.behind = s.behind := by simp only [X]; rw [he]
        have hXan : X.anchor = s.anchor := by simp [HStore.anchor, hXa]
        refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
                 confGhosts := ?_, top := fun i hi'' => hok.top i (hSsub i hi'') }
        · intro i hi'' hle'
          rw [hXan] at hle'
          rcases hok.r1 i (hSsub i hi'') hle' with h' | h'
          · exact Or.inl (by rw [hXs]; exact h')
          · exact Or.inr (hXh i h')
        · intro a'' ha'' i hi'' hlt'
          rw [hXa] at ha''
          rcases hok.above a'' ha'' i (hSsub i hi'') hlt' with h' | h'
          · exact Or.inl (by rw [hXs]; exact h')
          · exact Or.inr (by rw [hXbeh]; exact h')
        · intro b hb hbs
          rw [hXbeh] at hb
          rcases hok.owed b hb (hSsub b hbs) with h' | h' | h'
          · exact Or.inl (by rw [hXs]; exact h')
          · exact Or.inr (Or.inl (hXh b h'))
          · exact Or.inr (Or.inr (by rw [hXs]; exact h'))
        · intro b hb i hi'' hlt'
          rw [hXbeh] at hb
          rcases hok.aboveOwed b hb i (hSsub i hi'') hlt' with h' | h'
          · exact Or.inl (by rw [hXs]; exact h')
          · exact Or.inr (by rw [hXbeh]; exact h')
        · intro a'' ha'' has hab
          rw [hXa] at ha''; rw [hXbeh] at hab
          rw [hXs]; exact hok.anchorTop a'' ha'' (hSsub a'' has) hab
        · intro a'' ha'' i hi'' hns
          rw [hXa] at ha''; rw [hXs] at hi''
          by_cases hon : i ∈ d.server
          · have hid : i ∈ drop := Classical.byContradiction fun hnd => hns (hSnd i hon hnd)
            obtain ⟨h1, h2⟩ := hdrop i hid
            cases hr : d.reconciles
            · exact Or.inl ((hXu i).mpr (Or.inr ⟨hr, hi'', h1, h2⟩))
            · exact Or.inr (Or.inl (by have := hle a'' ha''; omega))
          · rcases hok.ghosts a'' ha'' i hi'' hon with h' | h' | h'
            · exact Or.inl ((hXu i).mpr (Or.inl h'))
            · exact Or.inr (Or.inl h')
            · exact Or.inr (Or.inr (by rw [hclw]; exact h'))
        · intro hr i hi'' hns hx
          rw [hXs] at hi''
          by_cases hon : i ∈ d.server
          · have hid : i ∈ drop := Classical.byContradiction fun hnd => hns (hSnd i hon hnd)
            refine ⟨Or.inl (gapped_hole (s := u) (Or.inr (hdrop i hid))), fun hsn => ?_⟩
            rw [hXa] at hsn
            exact absurd hsn (hnf hr)
          · have hg := hok.confGhosts hr i hi'' hon (excuse_of hx (by xcl) (fun hb => by bh))
            refine ⟨hg.1.imp (hXh i) (fun h' => (hXu i).mpr (Or.inl h')), fun hsn b hb => ?_⟩
            rw [hXa] at hsn; rw [hXbeh] at hb
            exact hg.2 hsn b hb
    · right
      exact ⟨by rw [hdg]; exact hdp, by simp [gapChat, hdp, hd]⟩
  · rw [raised_behind]
    rcases hcase with ⟨a, _, _, he⟩ | ⟨_, he⟩
    · simp only [X]; rw [he]; exact (h.sorted peer).filter _
    · simp only [X]; rw [he]; exact h.sorted peer
  · rw [raised_behind] at hb
    have := h.bound peer b (hXb b hb)
    exact ⟨by rw [hnext]; exact this.1, this.2⟩
  · rw [hnext]
    have hXa : X.anchor < w.nextId := by
      rcases hcase with ⟨a, ha', _, he⟩ | ⟨_, he⟩
      · simp only [X, HStore.anchor]; rw [he]; simp only [Option.getD_some]
        have hsy : (w.store peer).synced = some a := ha'
        have := h.synced peer
        simp only [HStore.anchor, hsy, Option.getD_some] at this
        have hpos := hi.nextPos
        omega
      · simp only [X, HStore.anchor]; rw [he]; exact h.synced peer
    exact raised_anchor_lt hXa (fun j hj => by rw [hXs] at hj; exact hi.storedFresh peer j hj)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · rw [hans] at hr
    have hsv := serverIds_gapChat hchats
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind] at hsy ⊢
      have hX : X.synced = none := raised_synced_none hsy
      have hi2 := (hsv _ i).mp hi''
      rw [hp] at hi2
      rcases hcase with ⟨a, _, _, he⟩ | ⟨_, he⟩
      · simp only [X] at hX; rw [he] at hX; simp at hX
      · have hsn : s.synced = none := by simp only [X] at hX; rw [he] at hX; exact hX
        have hXb' : X.behind = s.behind := by simp only [X]; rw [he]
        rcases h.afterNone r hr ((gapChat_reconciles hchats _).symm.trans hrc) (by rw [hp]; exact hsn) i (by rw [hp]; exact hi2.1) hle with h' | h'
        · exact Or.inl (by rw [hXs]; rw [hp] at h'; exact h')
        · exact Or.inr (by rw [hXb']; rw [hp] at h'; exact h')
    · simp only [hp, ite_false] at hsy ⊢
      exact h.afterNone r hr ((gapChat_reconciles hchats _).symm.trans hrc) hsy i ((hsv _ i).mp hi'').1 hle

/-- A hole in-order delivery keeps: one at or below the anchor and below the batch's newest, or, without an anchor,
R1's note's hole below the batch's lowest. -/
theorem deliverInOrder_hole_keep {s : HStore} {xs : List Nat} {lo hi i : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi)
    (h : (s.hole i ∧ ∀ a, s.synced = some a → i ≤ a) ∨ (s.synced = none ∧ 1 ≤ i ∧ i < lo)) (hih : i < hi) :
    (s.deliverInOrder xs).hole i := by
  rw [deliverInOrder_of hlo hhi]
  simp only [HStore.hole, HStore.clearAboveIf, HStore.clearAbove]
  have base : ∃ x ∈ (match s.synced with
      | some a => if a < hi then subtractRange s.holes (a + 1) hi else s.holes
      | none => s.holes ++ uncovered s.holes 1 (lo - 1)), x.1 ≤ i ∧ i ≤ x.2 := by
    cases hsy : s.synced with
    | none =>
      simp only
      rw [inHole_append_uncovered]
      rcases h with ⟨hh, _⟩ | ⟨_, h1, h2⟩
      · exact Or.inl hh
      · exact Or.inr ⟨h1, by omega⟩
    | some a =>
      simp only
      rcases h with ⟨hh, hle⟩ | ⟨h0, _⟩
      · have := hle a hsy
        split
        · rw [inHole_subtract]; exact ⟨hh, by omega⟩
        · exact hh
      · rw [hsy] at h0; cases h0
  split
  · split
    · rw [inHole_subtract]; exact ⟨base, by omega⟩
    · exact base
  · exact base

/-- In-order delivery of a batch at or below the anchor changes no hole (R3 clears nothing there, and nothing above it:
`clearsAbove`). -/
theorem deliverInOrder_holes_below {s : HStore} {xs : List Nat} {lo hi a : Nat} (hlo : listMin xs = some lo)
    (hhi : listMax xs = some hi) (hsy : s.synced = some a) (hle : hi ≤ a) : (s.deliverInOrder xs).holes = s.holes := by
  rw [deliverInOrder_of hlo hhi]
  have h1 : ¬ a < hi := by omega
  simp [HStore.clearAboveIf, HStore.clearsAbove, hsy, h1]

/-- A chat's anchor facts after in-order delivery (R3) of a batch `xs` to its store `s`, owing `R` afterwards (`t`): the
owed ids not delivered, all above the batch. `c` the chat before, `c'` after (the batch's new ids added). The new anchor
is the batch's newest or the old one; R1 below it holds by the old R1 and the holes in-order delivery keeps (all of them
for a batch at or below the anchor), by `above` (every server id above the old anchor stored or owed, the owed ones on
the server delivered or still owed), and by `hup` (a server id above the batch's lowest is delivered, stored already, or
still owed). -/
theorem ChatOk.inOrderOwing {c c' : HChat} {s : HStore} {xs R : List Nat} {lo hi : Nat} (hok : ChatOk c s cl)
    (hlo : listMin xs = some lo) (hhi : listMax xs = some hi)
    (hS : ∀ i ∈ c.server, i ∈ c'.server) (hS' : ∀ i ∈ c'.server, i ∈ c.server ∨ i ∈ xs)
    (hxs : ∀ i ∈ xs, i ∈ c'.server) (hown : ∀ b ∈ s.behind, b ∈ c'.server → b ∈ xs ∨ b ∈ R)
    (hR : ∀ r ∈ R, r ∈ s.behind) (hRabove : ∀ r ∈ R, hi < r)
    (hup : ∀ i ∈ c'.server, lo < i → i ∉ xs → i ∈ s.stored ∨ i ∈ R)
    (hpos : ∀ i ∈ c'.server, 0 < i) (htop : ∀ i ∈ xs, i ≤ topId) (hrec : c'.reconciles = c.reconciles)
    (hghost0 : s.synced = none → ∀ i ∈ s.stored, i ∉ c'.server → i ∈ s.unverified ∨ i ≤ hi) :
    ChatOk c' (({ s with behind := R } : HStore).deliverInOrder xs) cl := by
  let t : HStore := { s with behind := R }
  have hst : ∀ i, i ∈ (t.deliverInOrder xs).stored ↔ i ∈ s.stored ∨ i ∈ xs := fun i => deliverInOrder_stored i
  have hbeh : (t.deliverInOrder xs).behind = R := by rw [deliverInOrder_behind]
  have hsyn : (t.deliverInOrder xs).synced = some (max s.anchor hi) := by
    rw [deliverInOrder_of hlo hhi]; simp [t, HStore.anchor]
  have hmem := listMax_mem hhi
  have hge := listMax_ge hhi
  have hlom := listMin_mem hlo
  have hloe := listMin_le hlo
  -- a server id not stored afterwards lies below the batch's lowest, or is still owed, and was not delivered
  have hnot : ∀ i ∈ c'.server, i ∉ (t.deliverInOrder xs).stored → i ∉ xs ∧ i ∉ s.stored ∧ (i ≤ lo ∨ i ∈ R) := by
    intro i hi' hn
    rw [hst] at hn
    refine ⟨fun h' => hn (Or.inr h'), fun h' => hn (Or.inl h'), ?_⟩
    by_cases hle : i ≤ lo
    · exact Or.inl hle
    · rcases hup i hi' (by omega) (fun h' => hn (Or.inr h')) with h' | h'
      · exact absurd (Or.inl h') hn
      · exact Or.inr h'
  refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
           confGhosts := fun hr i hi' hns hx => by
             refine ⟨?_, fun hsn => by rw [hsyn] at hsn; cases hsn⟩
             have hr0 : c.reconciles = true := by rw [← hrec]; exact hr
             have hsi : i ∈ s.stored := ((hst i).mp hi').resolve_right (fun hx => hns (hxs i hx))
             have hnc : i ∉ c.server := fun h' => hns (hS i h')
             rcases (hok.confGhosts hr0 i hsi hnc (excuse_of hx (by xcl) (fun hb => by bh))).1 with hh | hu
             · by_cases hk : (t.deliverInOrder xs).hole i
               · exact Or.inl hk
               · rcases deliverInOrder_cleared (s := t) hlo hhi hh hk with ⟨a, ha, hai, hih⟩ | ⟨hall, hhii⟩
                 · rcases hok.ghosts a ha i hsi hnc with hu | hle | hcl
                   · exact Or.inr (by rw [deliverInOrder_unverified]; exact hu)
                   · omega
                   · rcases hx with hx | hx
                     · exact absurd hcl hx
                     · rw [hbeh] at hx; have := hRabove i hx; omega
                 · have h1 := hall i hi'
                   have h2 : i = hi := by omega
                   exact absurd (h2 ▸ hxs hi hmem) hns
             · exact Or.inr (by rw [deliverInOrder_unverified]; exact hu),
           top := fun i hi' => ((hS' i hi').elim (hok.top i) (htop i)) }
  · intro i hi' hia'
    by_cases hsd : i ∈ (t.deliverInOrder xs).stored
    · exact Or.inl hsd
    obtain ⟨hnx, hns, hle | hiR⟩ := hnot i hi' hsd
    · have hil : i < lo := by
        rcases Nat.lt_or_ge i lo with h' | h'
        · exact h'
        · have : i = lo := by omega
          subst this; exact absurd hlom hnx
      have hic : i ∈ c.server := (hS' i hi').resolve_right hnx
      right
      rcases Option.eq_none_or_eq_some s.synced with hsy | ⟨a, hsy⟩
      · exact deliverInOrder_hole_keep (s := t) hlo hhi (Or.inr ⟨hsy, hpos i hi', hil⟩) (by have := hloe hi hmem; omega)
      · by_cases hia : i ≤ a
        · rcases hok.r1 i hic (by simp [HStore.anchor, hsy]; exact hia) with h' | h'
          · exact absurd h' hns
          · exact deliverInOrder_hole_keep (s := t) hlo hhi
              (Or.inl ⟨h', fun a' ha' => by simp [t, hsy] at ha'; omega⟩) (by have := hloe hi hmem; omega)
        · rcases hok.above a hsy i hic (by omega) with h' | h'
          · exact absurd h' hns
          · rcases hown i h' hi' with h'' | h''
            · exact absurd h'' hnx
            · have := hRabove i h''
              have := hloe hi hmem
              omega
    · -- an id still owed at or below the new anchor lies at or below the old one, whose holes the batch keeps
      have hgt := hRabove i hiR
      have hic : i ∈ c.server := (hS' i hi').resolve_right hnx
      have hXa : (t.deliverInOrder xs).anchor = max s.anchor hi := by simp [HStore.anchor, hsyn]
      rw [hXa] at hia'
      rcases Option.eq_none_or_eq_some s.synced with hsy | ⟨a, hsy⟩
      · have h0 : s.anchor = 0 := by simp [HStore.anchor, hsy]
        rw [h0] at hia'; omega
      · have ha : s.anchor = a := by simp [HStore.anchor, hsy]
        rw [ha] at hia'
        have hia : i ≤ a := by omega
        have hha : hi ≤ a := by omega
        rcases hok.r1 i hic (by rw [ha]; exact hia) with h' | h'
        · exact absurd h' hns
        · right
          have hholes : (t.deliverInOrder xs).holes = t.holes :=
            deliverInOrder_holes_below (s := t) hlo hhi (by simp [t, hsy]) hha
          simp only [HStore.hole] at h' ⊢
          rw [hholes]; exact h'
  · intro a' ha' i hi' hlt
    rw [hsyn] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
    rw [hst, hbeh]
    by_cases hx : i ∈ xs
    · exact Or.inl (Or.inr hx)
    · rcases hup i hi' (by have := hloe hi hmem; omega) hx with h' | h'
      · exact Or.inl (Or.inl h')
      · exact Or.inr h'
  · intro r hr hrs
    rw [hbeh] at hr
    have hgt := hRabove r hr
    have hrc : r ∈ c.server := (hS' r hrs).resolve_right (fun hx => by have := hge r hx; omega)
    rcases hok.owed r (hR r hr) hrc with h' | h' | h'
    · exact Or.inl ((hst r).mpr (Or.inl h'))
    · by_cases hk : (t.deliverInOrder xs).hole r
      · exact Or.inr (Or.inl hk)
      · rcases deliverInOrder_cleared (s := t) hlo hhi h' hk with ⟨a, _, _, hra⟩ | ⟨hall, _⟩
        · omega
        · exact Or.inr (Or.inr fun j hj => by have := hall j hj; omega)
    · refine Or.inr (Or.inr fun j hj => ?_)
      rcases (hst j).mp hj with hj | hj
      · exact h' j hj
      · have := hge j hj; omega
  · intro r hr i hi' hlt
    rw [hbeh] at hr ⊢
    rcases hS' i hi' with hic | hx
    · rcases hok.aboveOwed r (hR r hr) i hic hlt with h' | h'
      · exact Or.inl ((hst i).mpr (Or.inl h'))
      · rcases hown i h' hi' with h'' | h''
        · exact Or.inl ((hst i).mpr (Or.inr h''))
        · exact Or.inr h''
    · exact Or.inl ((hst i).mpr (Or.inr hx))
  · intro a' ha' hac haR
    rw [hbeh] at haR
    rw [hsyn] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
    have hgt := hRabove _ haR
    rcases Option.eq_none_or_eq_some s.synced with hsy | ⟨a, hsy⟩
    · have h0 : s.anchor = 0 := by simp [HStore.anchor, hsy]
      rw [h0] at hgt; omega
    · have ha : s.anchor = a := by simp [HStore.anchor, hsy]
      rw [ha] at hgt hac haR ⊢
      have hma : max a hi = a := by omega
      rw [hma] at hac haR ⊢
      have hac' : a ∈ c.server := (hS' a hac).resolve_right (fun hx => by have := hge a hx; omega)
      exact (hst a).mpr (Or.inl (hok.anchorTop a hsy hac' (hR a haR)))
  · intro a' ha' i hi' hns
    rw [hsyn] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
    rw [hst] at hi'
    rcases hi' with hi' | hi'
    · rcases Option.eq_none_or_eq_some s.synced with hsy | ⟨a, hsy⟩
      · rcases hghost0 hsy i hi' hns with h' | h'
        · exact Or.inl (by simp [deliverInOrder_unverified, t]; exact h')
        · exact Or.inr (Or.inl (by omega))
      · rcases hok.ghosts a hsy i hi' (fun h' => hns (hS i h')) with h' | h' | h'
        · exact Or.inl (by simp [deliverInOrder_unverified, t]; exact h')
        · exact Or.inr (Or.inl (by simp [HStore.anchor, hsy]; omega))
        · exact Or.inr (Or.inr h')
    · exact absurd (hxs i hi') hns

/-- `inOrderOwing` owing nothing afterwards. -/
theorem ChatOk.inOrder {c c' : HChat} {s : HStore} {xs : List Nat} {lo hi : Nat} (hok : ChatOk c s cl)
    (hlo : listMin xs = some lo) (hhi : listMax xs = some hi)
    (hS : ∀ i ∈ c.server, i ∈ c'.server) (hS' : ∀ i ∈ c'.server, i ∈ c.server ∨ i ∈ xs)
    (hxs : ∀ i ∈ xs, i ∈ c'.server) (hown : ∀ b ∈ s.behind, b ∈ c'.server → b ∈ xs)
    (hup : ∀ i ∈ c'.server, lo < i → i ∉ xs → i ∈ s.stored)
    (hpos : ∀ i ∈ c'.server, 0 < i) (htop : ∀ i ∈ xs, i ≤ topId) (hrec : c'.reconciles = c.reconciles)
    (hghost0 : s.synced = none → ∀ i ∈ s.stored, i ∉ c'.server → i ∈ s.unverified ∨ i ≤ hi) :
    ChatOk c' (({ s with behind := [] } : HStore).deliverInOrder xs) cl :=
  ChatOk.inOrderOwing (R := []) hok hlo hhi hS hS' hxs (fun b hb hon => Or.inl (hown b hb hon))
    (fun _ h => by cases h) (fun _ h => by cases h) (fun i hi' hlt hnx => Or.inl (hup i hi' hlt hnx)) hpos htop hrec
    hghost0

theorem with_behind_nil {s : HStore} (h : s.behind = []) : ({ s with behind := [] } : HStore) = s := by
  cases s; simp_all

theorem deliverInOrder_nil (s : HStore) : s.deliverInOrder [] = s := by
  simp [HStore.deliverInOrder, listMin]

/-- The channel's difference delivers the lowest ids it owes, `P`, as one batch (R3; a page): stored when the server
still has them, the rest `R` still owed. -/
theorem AnchorOk.deliverOwed {w w' : HistoryWorld} (hi : HInv w) (hm : HMatch w') (h : AnchorOk w) {peer : Nat}
    {c : HChat} (hc : w.chat? peer = some c) {P R : List Nat} (hbr : (w.store peer).behind = P ++ R)
    (hstores : w'.stores = (w.writeStore peer (({ w.store peer with behind := R } : HStore).deliverInOrder
      (P.filter c.server.contains))).stores)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hsent : w'.sentNewest = w.sentNewest)
    (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) : AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let xs := P.filter c.server.contains
  let t : HStore := { s with behind := R }
  let X := t.deliverInOrder xs
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hxs : ∀ i, i ∈ xs ↔ i ∈ P ∧ i ∈ c.server := fun i => by simp [xs]
  have hsb : ∀ i, i ∈ s.behind ↔ i ∈ P ∨ i ∈ R := fun i => by
    show i ∈ (w.store peer).behind ↔ _
    rw [hbr]; simp
  have hsorted := h.sorted peer
  rw [hbr] at hsorted
  have hrest : ∀ x ∈ P, ∀ r ∈ R, x < r := fun x hx r hr => (List.pairwise_append.mp hsorted).2.2 x hx r hr
  have hXs : ∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i ∈ xs := fun i => deliverInOrder_stored i
  have hok := h.chat c hcm
  rw [hcp] at hok
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    simp only [X, deliverInOrder_unverified, t] at hu
    exact (hXs i).mpr (Or.inl (h.unverified peer i hu))
  have hcs := serverIds_of_mem hi.nodup hcm
  rw [hcp] at hcs
  have hokX : ChatOk c X (fun i => (peer, i) ∈ w'.cleared) := by
    by_cases hx0 : xs = []
    · -- every id of the batch was deleted: the store only owes the rest
      have hX : X = t := by simp only [X]; rw [hx0, deliverInOrder_nil]
      rw [hX]
      have hbn : ∀ x ∈ P, x ∉ c.server := fun x hxP hb => by
        have := (hxs x).mpr ⟨hxP, hb⟩
        rw [hx0] at this; cases this
      have hrb : ∀ i ∈ c.server, i ∈ s.behind → i ∈ R := fun i hi' hb' =>
        ((hsb i).mp hb').resolve_left (fun he => hbn i he hi')
      exact { r1 := hok.r1,
              above := fun a ha i hi' hlt => (hok.above a ha i hi' hlt).imp id (hrb i hi'),
              owed := fun r hr hrs => hok.owed r ((hsb r).mpr (Or.inr hr)) hrs,
              aboveOwed := fun r hr i hi' hlt =>
                (hok.aboveOwed r ((hsb r).mpr (Or.inr hr)) i hi' hlt).imp id (hrb i hi'),
              anchorTop := fun a ha hac har => hok.anchorTop a ha hac ((hsb a).mpr (Or.inr har)),
              ghosts := by rw [hclw]; exact hok.ghosts,
              confGhosts := fun hr i hi' hns hx => ⟨(hok.confGhosts hr i hi' hns (excuse_of hx (by xcl) (fun hb => (hsb _).mpr (Or.inr hb)))).1,
                fun hsn r hrr => (hok.confGhosts hr i hi' hns (excuse_of hx (by xcl) (fun hb => (hsb _).mpr (Or.inr hb)))).2 hsn r ((hsb r).mpr (Or.inr hrr))⟩,
              top := hok.top }
    · obtain ⟨lo, hlo⟩ : ∃ lo, listMin xs = some lo := by
        cases hxl : xs with
        | nil => exact absurd hxl hx0
        | cons y ys => exact ⟨_, rfl⟩
      obtain ⟨hi', hhi⟩ := listMax_some_of_min hlo
      have hlob : lo ∈ P := ((hxs lo).mp (listMin_mem hlo)).1
      have hhib : hi' ∈ P := ((hxs hi').mp (listMax_mem hhi)).1
      exact ChatOk.inOrderOwing (c := c) (R := R) (by rw [hclw]; exact hok) hlo hhi (fun i h' => h') (fun i h' => Or.inl h')
        (fun i h' => ((hxs i).mp h').2)
        (fun b' hb' hon => by
          rcases (hsb b').mp hb' with he | hr
          · exact Or.inl ((hxs b').mpr ⟨he, hon⟩)
          · exact Or.inr hr)
        (fun r hr => (hsb r).mpr (Or.inr hr)) (fun r hr => hrest hi' hhib r hr)
        (fun i hi'' hlt hnx => by
          rcases hok.aboveOwed lo ((hsb lo).mpr (Or.inl hlob)) i hi'' hlt with h' | h'
          · exact Or.inl h'
          · rcases (hsb i).mp h' with he | hr
            · exact absurd ((hxs i).mpr ⟨he, hi''⟩) hnx
            · exact Or.inr hr)
        (fun i hi'' => hi.pos c hcm i hi'') (fun i h' => hok.top i ((hxs i).mp h').2) rfl
        (fun hsn i hi'' hns => by
          cases hr : c.reconciles
          · refine Or.inl ?_
            have := hi.ghosts c hcm hr i (by rw [hcp]; exact hi'') hns
            rw [hcp] at this; exact this
          · by_cases hcl : (peer, i) ∈ w.cleared
            · exact Or.inr (Nat.le_of_lt ((hi.clearedOff _ hcl).2.2.2.2 hi' ((hsb hi').mpr (Or.inl hhib))))
            · exact Or.inr (Nat.le_of_lt ((hok.confGhosts hr i hi'' hns (Or.inl hcl)).2 hsn hi' ((hsb hi').mpr (Or.inl hhib)))))
  refine h.update hst (fun c' hc' => ?_)
    (by rw [raised_behind]; simp only [X, deliverInOrder_behind, t]; exact (List.pairwise_append.mp hsorted).2.1)
    (fun b' hb' => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm)
    (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest) (fun r hr hgr i hi'' hle => ?_)
    (fun r hr hrc hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = peer
    · have hdc := chat_unique hi.nodup hc hc' hdp
      subst hdc
      exact Or.inl ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) hokX hunvX⟩
    · exact Or.inr ⟨hdp, hc'⟩
  · rw [raised_behind] at hb'; simp only [X, deliverInOrder_behind, t] at hb'
    rw [hnext]; exact h.bound peer b' ((hsb b').mpr (Or.inr hb'))
  · rw [hnext]
    refine raised_anchor_lt ?_ (fun j hj => by
      rcases (hXs j).mp hj with hj | hj
      · exact hi.storedFresh peer j hj
      · exact hi.fresh c hcm j ((hxs j).mp hj).2)
    by_cases hx0 : xs = []
    · simp only [X]; rw [hx0, deliverInOrder_nil]; exact h.synced peer
    · obtain ⟨lo, hlo⟩ : ∃ lo, listMin xs = some lo := by
        cases hxl : xs with
        | nil => exact absurd hxl hx0
        | cons y ys => exact ⟨_, rfl⟩
      obtain ⟨hi', hhi⟩ := listMax_some_of_min hlo
      have hX : X.anchor = max s.anchor hi' := by
        simp only [X]; rw [deliverInOrder_of hlo hhi]; simp [t, HStore.anchor]
      rw [hX]
      have : s.anchor < w.nextId := h.synced peer
      have := hi.fresh c hcm hi' ((hxs hi').mp (listMax_mem hhi)).2
      omega
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have hsv : w'.serverIds r.entry.key.peer = w.serverIds r.entry.key.peer := by
      simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
    rw [hsv] at hi''
    rw [hst]
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind]
      rcases h.after r hr hgr i hi'' hle with h' | h'
      · exact Or.inl ((hXs i).mpr (Or.inl (by rw [hp] at h'; exact h')))
      · rw [hp] at h' hi''
        rw [hcs] at hi''
        rcases (hsb i).mp h' with he | hr
        · exact Or.inl ((hXs i).mpr (Or.inr ((hxs i).mpr ⟨he, hi''⟩)))
        · exact Or.inr (by simp only [X, deliverInOrder_behind, t]; exact hr)
    · simp only [hp, ite_false]; exact h.after r hr hgr i hi'' hle
  · rw [hans] at hr
    have hsv : w'.serverIds r.entry.key.peer = w.serverIds r.entry.key.peer := by
      simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
    rw [hsv] at hi''
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind] at hsy ⊢
      have hX : X.synced = none := raised_synced_none hsy
      by_cases hx0 : xs = []
      · have hXt : X = t := by simp only [X]; rw [hx0, deliverInOrder_nil]
        rw [hXt] at hX ⊢
        rcases h.afterNone r hr ((reconciles_congr hchats _).symm.trans hrc) (by rw [hp]; exact hX) i hi'' hle with h' | h'
        · exact Or.inl (by rw [hp] at h'; exact h')
        · rw [hp] at h' hi''
          rcases (hsb i).mp h' with he | hr
          · exfalso
            have : i ∈ xs := (hxs i).mpr ⟨he, by rw [hcs] at hi''; exact hi''⟩
            rw [hx0] at this; cases this
          · exact Or.inr hr
      · exfalso
        obtain ⟨lo, hlo⟩ : ∃ lo, listMin xs = some lo := by
          cases hxl : xs with
          | nil => exact absurd hxl hx0
          | cons y ys => exact ⟨_, rfl⟩
        obtain ⟨hh, hhi⟩ := listMax_some_of_min hlo
        have hne : X.synced = some _ := deliverInOrder_synced hlo hhi
        rw [hne] at hX; cases hX
    · simp only [hp, ite_false] at hsy ⊢; exact h.afterNone r hr ((reconciles_congr hchats _).symm.trans hrc) hsy i hi'' hle

/-- A new message delivered in order (R3): the server gains it, the store delivers it (it owes nothing). -/
theorem AnchorOk.inOrderNew {w w' : HistoryWorld} (hi : HInv w) (hm : HMatch w') (h : AnchorOk w) {peer : Nat}
    {c : HChat} (hc : w.chat? peer = some c) (hbe : (w.store peer).behind = []) (htop : w.nextId ≤ topId)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1)
    (hstores : w'.stores = (w.writeStore peer ((w.store peer).deliverInOrder [w.nextId])).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let x := w.nextId
  let X := s.deliverInOrder [x]
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hXs : ∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i = x := fun i => by rw [deliverInOrder_stored]; simp
  have hsrv := serverIds_newMsg hi hc hchats
  have hok := h.chat c hcm
  rw [hcp] at hok
  have hfresh : ∀ i ∈ c.server, i < x := fun i hi' => hi.fresh c hcm i hi'
  have hsx : ∀ j ∈ s.stored, j < x := fun j hj => hi.storedFresh peer j hj
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    simp only [X, deliverInOrder_unverified] at hu
    exact (hXs i).mpr (Or.inl (h.unverified peer i hu))
  have hXt : X = ({ s with behind := [] } : HStore).deliverInOrder [x] := by
    simp only [X]; rw [with_behind_nil hbe]
  have hdg : ∀ d, (newMsgChat c peer x d).peer = d.peer := fun d => by simp only [newMsgChat]; split <;> rfl
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind]; simp [X, hbe, s]) (fun b hb => ?_) ?_
    (fun i hu => ?_) (by rw [hnext]; omega)
    (by rw [hsent, hnext]; exact fun q hq => Nat.lt_succ_of_lt (h.sent q hq)) (by rw [hans]; exact h.recNewest)
    (fun r hr hgr i hi'' hle => ?_) (fun r hr hrc hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      left
      have hp' : (newMsgChat d peer x d).peer = peer := by rw [hdg]; exact hdp
      refine ⟨hp', ChatOk.raisedIn hm hc'0 (by rw [hst, hp']; simp) ?_ hunvX⟩
      have hceq : newMsgChat d peer x d = { d with server := d.server ++ [x] } := by simp [newMsgChat, hdp]
      rw [hceq, hXt]
      exact ChatOk.inOrder (c := d) (by rw [hclw]; exact hok) (lo := x) (hi := x) rfl rfl (fun i h' => List.mem_append_left _ h')
        (fun i h' => by
          rcases List.mem_append.mp h' with h' | h'
          · exact Or.inl h'
          · exact Or.inr h')
        (fun i h' => by simp at h'; simp [h'])
        (fun b hb => by simp [s, hbe] at hb)
        (fun i hi'' hlt _ => by
          rcases List.mem_append.mp hi'' with h' | h'
          · exact absurd (hfresh i h') (by omega)
          · simp at h'; omega)
        (fun i hi'' => by
          rcases List.mem_append.mp hi'' with h' | h'
          · exact hi.pos d hd i h'
          · simp at h'; subst h'; exact hi.nextPos)
        (fun i h' => by simp at h'; subst h'; exact htop) rfl
        (fun _ i hi'' _ => Or.inr (Nat.le_of_lt (hsx i hi'')))
    · right
      exact ⟨by rw [hdg]; exact hdp, by simp [newMsgChat, hdp, hd]⟩
  · rw [raised_behind] at hb; simp [X, hbe, s] at hb
  · rw [hnext]
    refine raised_anchor_lt ?_ (fun j hj => by
      rcases (hXs j).mp hj with hj | hj
      · exact Nat.lt_succ_of_lt (hsx j hj)
      · subst hj; omega)
    have hX : X.anchor = max s.anchor x := by
      simp only [X]; rw [deliverInOrder_of (lo := x) (hi := x) rfl rfl]; simp [HStore.anchor]
    rw [hX]
    have : s.anchor < w.nextId := h.synced peer
    show max s.anchor x < w.nextId + 1
    omega
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    rw [hst]
    rcases (hsrv _ i).mp hi'' with hi'' | ⟨hp, rfl⟩
    · by_cases hp : r.entry.key.peer = peer
      · simp only [hp, ite_true, raised_stored, raised_behind]
        rcases h.after r hr hgr i hi'' hle with h' | h'
        · exact Or.inl ((hXs i).mpr (Or.inl (by rw [hp] at h'; exact h')))
        · rw [hp] at h'; simp [s, hbe] at h'
      · simp only [hp, ite_false]; exact h.after r hr hgr i hi'' hle
    · simp only [hp, ite_true, raised_stored]
      exact Or.inl ((hXs _).mpr (Or.inr rfl))
  · rw [hans] at hr
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · exfalso
      simp only [hp, ite_true] at hsy
      have hX : X.synced = none := raised_synced_none hsy
      have hne : X.synced = some _ := deliverInOrder_synced (lo := x) (hi := x) rfl rfl
      rw [hne] at hX; cases hX
    · simp only [hp, ite_false] at hsy ⊢
      rcases (hsrv _ i).mp hi'' with hi'' | ⟨hp', _⟩
      · exact h.afterNone r hr ((newMsgChat_reconciles hchats _).symm.trans hrc) hsy i hi'' hle
      · exact absurd hp' hp

/-- A sent message taking its id in place (P2 of the C4a.2 plan): the server gains the next id and the store holds it,
nothing else changing. With nothing owed every clause carries over. -/
theorem ChatOk.sentInPlace {c : HChat} {s : HStore} {x : Nat} (hok : ChatOk c s cl) (hbe : s.behind = [])
    (htop : x ≤ topId) : ChatOk { c with server := c.server ++ [x] } { s with stored := s.stored ++ [x] } cl :=
  { r1 := fun i hi hle => by
      rcases List.mem_append.mp hi with hi | hi
      · rcases hok.r1 i hi hle with h | h
        · exact Or.inl (List.mem_append_left _ h)
        · exact Or.inr h
      · simp at hi; subst hi; exact Or.inl (by simp)
    above := fun a ha i hi hlt => by
      rcases List.mem_append.mp hi with hi | hi
      · rcases hok.above a ha i hi hlt with h | h
        · exact Or.inl (List.mem_append_left _ h)
        · exact Or.inr h
      · simp at hi; subst hi; exact Or.inl (by simp)
    owed := fun b hb => by simp [hbe] at hb
    aboveOwed := fun b hb => by simp [hbe] at hb
    anchorTop := fun a _ _ hb => by simp [hbe] at hb
    ghosts := fun a ha i hi hns => by
      rcases List.mem_append.mp hi with hi | hi
      · exact hok.ghosts a ha i hi (fun h => hns (List.mem_append_left _ h))
      · simp at hi; subst hi; exact (hns (by simp)).elim
    confGhosts := fun hr i hi hns hx => by
      rcases List.mem_append.mp hi with hi | hi
      · obtain ⟨h1, _⟩ := hok.confGhosts hr i hi (fun h => hns (List.mem_append_left _ h)) hx
        exact ⟨h1, fun _ b hb => by simp [hbe] at hb⟩
      · simp at hi; subst hi; exact (hns (by simp)).elim
    top := fun i hi => by
      rcases List.mem_append.mp hi with hi | hi
      · exact hok.top i hi
      · simp at hi; subst hi; exact htop }

/-- A sent message taking its id in place (P2): the server gains the next id, the store holds it with no hole of its own,
the chat owing nothing and anchored or confirming (`hrec`: so `afterNone`, a non-confirming chat's clause without an
anchor, is never at stake). -/
theorem AnchorOk.sentInPlace {w w' : HistoryWorld} (hi : HInv w) (hm : HMatch w') (h : AnchorOk w) {peer : Nat}
    {c : HChat} (hc : w.chat? peer = some c) (hbe : (w.store peer).behind = []) (htop : w.nextId ≤ topId)
    (hrec : ((w.store peer).synced.isSome || c.reconciles) = true)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1)
    (hstores : w'.stores = (w.writeStore peer ((w.store peer).storeSentInPlace w.nextId)).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let x := w.nextId
  let X := s.storeSentInPlace x
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hXs : ∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i = x := fun i => by simp [X, HStore.storeSentInPlace]
  have hsrv := serverIds_newMsg hi hc hchats
  have hok := h.chat c hcm
  rw [hcp] at hok
  have hsx : ∀ j ∈ s.stored, j < x := fun j hj => hi.storedFresh peer j hj
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => (hXs i).mpr (Or.inl (h.unverified peer i hu))
  have hdg : ∀ d, (newMsgChat c peer x d).peer = d.peer := fun d => by simp only [newMsgChat]; split <;> rfl
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind]; simp [X, HStore.storeSentInPlace, hbe, s])
    (fun b hb => ?_) ?_ (fun i hu => ?_) (by rw [hnext]; omega)
    (by rw [hsent, hnext]; exact fun q hq => Nat.lt_succ_of_lt (h.sent q hq)) (by rw [hans]; exact h.recNewest)
    (fun r hr hgr i hi'' hle => ?_) (fun r hr hrc hsy i hi'' hle => ?_)
    (hmarks := fun e he => by rw [raised_marks] at he; exact Or.inl he)
  · have hc'0 := hc'
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      left
      have hp' : (newMsgChat d peer x d).peer = peer := by rw [hdg]; exact hdp
      refine ⟨hp', ChatOk.raisedIn hm hc'0 (by rw [hst, hp']; simp) ?_ hunvX⟩
      have hceq : newMsgChat d peer x d = { d with server := d.server ++ [x] } := by simp [newMsgChat, hdp]
      rw [hceq]
      exact ChatOk.sentInPlace (by rw [hclw]; exact hok) hbe htop
    · right
      exact ⟨by rw [hdg]; exact hdp, by simp [newMsgChat, hdp, hd]⟩
  · rw [raised_behind] at hb; simp [X, HStore.storeSentInPlace, hbe, s] at hb
  · rw [hnext]
    refine raised_anchor_lt ?_ (fun j hj => by
      rcases (hXs j).mp hj with hj | hj
      · exact Nat.lt_succ_of_lt (hsx j hj)
      · subst hj; omega)
    have : s.anchor < w.nextId := h.synced peer
    show s.anchor < w.nextId + 1
    omega
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    rw [hst]
    rcases (hsrv _ i).mp hi'' with hi'' | ⟨hp, rfl⟩
    · by_cases hp : r.entry.key.peer = peer
      · simp only [hp, ite_true, raised_stored, raised_behind]
        rcases h.after r hr hgr i hi'' hle with h' | h'
        · exact Or.inl ((hXs i).mpr (Or.inl (by rw [hp] at h'; exact h')))
        · rw [hp] at h'; simp [hbe] at h'
      · simp only [hp, ite_false]; exact h.after r hr hgr i hi'' hle
    · simp only [hp, ite_true, raised_stored]
      exact Or.inl ((hXs _).mpr (Or.inr rfl))
  · rw [hans] at hr
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · exfalso
      simp only [hp, ite_true] at hsy
      have hs0 : (w.store peer).synced = none := raised_synced_none (s := X) hsy
      have hrc' : w.reconciles peer = false := by
        rw [hp] at hrc; rw [← newMsgChat_reconciles hchats peer]; exact hrc
      rw [hs0] at hrec
      simp only [Option.isSome_none, Bool.false_or] at hrec
      simp [HistoryWorld.reconciles, hc, hrec] at hrc'
    · simp only [hp, ite_false] at hsy ⊢
      rcases (hsrv _ i).mp hi'' with hi'' | ⟨hp', _⟩
      · exact h.afterNone r hr ((newMsgChat_reconciles hchats _).symm.trans hrc) hsy i hi'' hle
      · exact absurd hp' hp

/-- What a space proves is below the next id (Task 3: `newestAtSend` per space; a thread's mark counts). -/
theorem provenIn_lt {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) (p : Nat)
    (hmk : ∀ e ∈ (w.store p).marks, e.2 < w.nextId) (m : Nat → List Space) (sp : Space) :
    (w.store p).provenIn m sp < w.nextId := by
  have hpos := hi.nextPos
  have hmark : (w.store p).markIn sp < w.nextId := by
    unfold HStore.markIn; split
    · exact markOf_lt hpos hmk _
    · exact hpos
  unfold HStore.provenIn HStore.newestIn
  have ha : (w.store p).anchor < w.nextId := h.synced p
  cases hm : listMax ((w.store p).stored.filter fun i => (m i).contains sp) with
  | none => simp only [Option.getD_none]; omega
  | some n =>
    have := hi.storedFresh p n (List.mem_filter.mp (listMax_mem hm)).1
    simp only [Option.getD_some]; omega

theorem validateStore_stored (s : HStore) (page gone found : List Nat) (i : Nat) :
    i ∈ (validateStore s page gone found).stored ↔ (i ∈ s.stored ∧ i ∉ gone) ∨ (i ∈ page ∧ i ∉ s.stored) := by
  simp [validateStore, List.mem_filter]

theorem validateStore_unverified (s : HStore) (page gone found : List Nat) (i : Nat) :
    i ∈ (validateStore s page gone found).unverified ↔ i ∈ s.unverified ∧ i ∉ page ∧ i ∉ found ∧ i ∉ gone := by
  simp only [validateStore, List.mem_filter, Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem,
    decide_eq_false_iff_not]
  constructor
  · rintro ⟨h1, ⟨h2, h3⟩, h4⟩; exact ⟨h1, h2, h3, h4⟩
  · rintro ⟨h1, h2, h3, h4⟩; exact ⟨h1, ⟨h2, h3⟩, h4⟩

theorem validateStore_hole (s : HStore) (page gone found : List Nat) (i : Nat) :
    (validateStore s page gone found).hole i ↔ s.hole i ∨
      (s.anchor + 1 ≤ i ∧ i ≤ (listMax (page.filter fun j => !s.stored.contains j)).getD 0 - 1) := by
  simp only [HStore.hole, validateStore]; exact inHole_append_uncovered _ _ _ i

@[simp] theorem validateStore_behind (s : HStore) (page gone found : List Nat) :
    (validateStore s page gone found).behind = s.behind := rfl
@[simp] theorem validateStore_synced (s : HStore) (page gone found : List Nat) :
    (validateStore s page gone found).synced = s.synced := rfl

/-- A revalidation's commit (M5b), sent under the current gaps: its new ids are the server's and holed below (R2), its
gone ids are not the server's, and it settles only ids the server has or that it deletes. -/
theorem AnchorOk.commitValidate {w w' : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {r : PageRec}
    (hrm : r ∈ w.answered) (hgap : r.gaps = w.gaps) (hm : HMatch w')
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hsent : w'.sentNewest = w.sentNewest)
    (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered.filter (·.token != r.token))
    (hstores : w'.stores = (w.writeStore r.entry.key.peer
      (validateStore (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.gone.getD []) ((r.found.getD []).filter fun i => !w.deleted.contains (r.entry.key.peer, i) &&
          (w.store r.entry.key.peer).stored.contains i && !(r.gone.getD []).contains i))).stores)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  have okK := hi.records r hrm hgap
  generalize hp : r.entry.key.peer = p at hstores
  generalize hG : r.gone.getD [] = G at hstores
  generalize hF : r.found.getD [] = F at hstores
  let s := w.store p
  let page := r.ids.filter fun i => !w.deleted.contains (p, i)
  let found := F.filter fun i => !w.deleted.contains (p, i) && s.stored.contains i && !G.contains i
  let X := validateStore s page G found
  have hst : ∀ q, w'.store q = if q = p then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore p X.raised).stores := hstores
    have : w'.store q = (w.setStore p X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hpageF : ∀ i ∈ page, i < w.nextId := fun i hi' =>
    Nat.lt_of_lt_of_le ((hi.stale r hrm).ids i (List.mem_filter.mp hi').1) (hi.stale r hrm).next
  have hpage : (w.chat? p).isSome = true → ∀ i ∈ page, i ∈ w.serverIds p := fun hk i hi' => by
    have ok := okK (by rw [hp]; exact hk)
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hi'
    rcases ok.ids i h1 with h' | h'
    · rw [← hp]; exact h'
    · rw [hp] at h'; simp [h'] at h2
  have hgone : ∀ i ∈ w.serverIds p, i ∉ G := fun i hs hg' => by
    have ok := okK (by rw [hp]; cases hk : w.chat? p <;> simp_all [HistoryWorld.serverIds])
    cases hg : r.gone with
    | none => rw [hg] at hG; simp only [Option.getD_none] at hG; subst hG; cases hg'
    | some g =>
      rw [hg] at hG; simp only [Option.getD_some] at hG; subst hG
      exact (ok.gone g hg i hg').1 (by rw [hp]; exact hs)
  have hfound : (w.chat? p).isSome = true → ∀ i ∈ found, i ∈ w.serverIds p := fun hk i hi' => by
    have ok := okK (by rw [hp]; exact hk)
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hi'
    have hd : (p, i) ∉ w.deleted := fun hd => by simp [hd] at h2
    cases hf : r.found with
    | none => rw [hf] at hF; simp only [Option.getD_none] at hF; subst hF; cases h1
    | some f =>
      rw [hf] at hF; simp only [Option.getD_some] at hF; subst hF
      rcases ok.found f hf i h1 with h' | h'
      · rw [← hp]; exact h'
      · rw [hp] at h'; exact absurd h' hd
  have hXs : ∀ i, i ∈ X.stored ↔ (i ∈ s.stored ∧ i ∉ G) ∨ (i ∈ page ∧ i ∉ s.stored) :=
    fun i => validateStore_stored s page G found i
  have hXu : ∀ i, i ∈ X.unverified ↔ i ∈ s.unverified ∧ i ∉ page ∧ i ∉ found ∧ i ∉ G :=
    fun i => validateStore_unverified s page G found i
  have hXh : ∀ i, X.hole i ↔ s.hole i ∨
      (s.anchor + 1 ≤ i ∧ i ≤ (listMax (page.filter fun j => !s.stored.contains j)).getD 0 - 1) :=
    fun i => validateStore_hole s page G found i
  have hXa : X.anchor = s.anchor := rfl
  have hXsy : X.synced = s.synced := rfl
  have hXb : X.behind = s.behind := rfl
  have hkeep : ∀ i ∈ w.serverIds p, i ∈ s.stored → i ∈ X.stored := fun i hs h' => (hXs i).mpr (Or.inl ⟨h', hgone i hs⟩)
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    obtain ⟨h1, _, _, h4⟩ := (hXu i).mp hu
    exact (hXs i).mpr (Or.inl ⟨h.unverified p i h1, h4⟩)
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, hXb]; exact h.sorted p)
    (fun b hb => ?_) ?_ (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsent, hnext]; exact h.sent)
    (fun q hq => by rw [hans] at hq; exact h.recNewest q (List.mem_filter.mp hq).1)
    (fun q hq hgq i hi'' hle => ?_) (fun q hq hrc hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = p
    · have hkp : (w.chat? p).isSome = true := by rw [← hdp, chat?_of_mem hi.nodup hc']; rfl
      have hpage := hpage hkp
      have hfound := hfound hkp
      left
      refine ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) ?_ hunvX⟩
      have hok := h.chat c' hc'
      rw [hdp] at hok
      have hcs : c'.server = w.serverIds p := by rw [← hdp]; exact (serverIds_of_mem hi.nodup hc').symm
      have hsrv : ∀ i ∈ c'.server, i ∈ w.serverIds p := fun i hi' => hcs ▸ hi'
      refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
               confGhosts := fun hr i hi' hns hx => by
                 rcases (hXs i).mp hi' with ⟨h1, h2⟩ | ⟨h1, _⟩
                 · have hg := hok.confGhosts hr i h1 hns (excuse_of hx (by xcl) (fun hb => by bh))
                   refine ⟨?_, fun hsn b hb => hg.2 (by rw [← hXsy]; exact hsn) b (by rw [← hXb]; exact hb)⟩
                   rcases hg.1 with h3 | h3
                   · exact Or.inl ((hXh i).mpr (Or.inl h3))
                   · exact Or.inr ((hXu i).mpr ⟨h3, fun hp' => hns (by rw [hcs]; exact hpage i hp'),
                       fun hf' => hns (by rw [hcs]; exact hfound i hf'), h2⟩)
                 · exact absurd (by rw [hcs]; exact hpage i h1) hns,
               top := hok.top }
      · intro i hi' hle
        rw [hXa] at hle
        rcases hok.r1 i hi' hle with h' | h'
        · exact Or.inl (hkeep i (hsrv i hi') h')
        · exact Or.inr ((hXh i).mpr (Or.inl h'))
      · intro a ha i hi' hlt
        rw [hXsy] at ha
        rcases hok.above a ha i hi' hlt with h' | h'
        · exact Or.inl (hkeep i (hsrv i hi') h')
        · exact Or.inr (by rw [hXb]; exact h')
      · intro b hb hbs
        rw [hXb] at hb
        rcases hok.owed b hb hbs with h' | h' | h'
        · exact Or.inl (hkeep b (hsrv b hbs) h')
        · exact Or.inr (Or.inl ((hXh b).mpr (Or.inl h')))
        · by_cases hbx : b ∈ X.stored
          · exact Or.inl hbx
          by_cases hfr : ∃ j ∈ page.filter (fun j => !s.stored.contains j), b < j
          · obtain ⟨j, hj, hbj⟩ := hfr
            by_cases hba : b ≤ s.anchor
            · rcases hok.r1 b hbs hba with h'' | h''
              · exact Or.inl (hkeep b (hsrv b hbs) h'')
              · exact Or.inr (Or.inl ((hXh b).mpr (Or.inl h'')))
            · cases hM : listMax (page.filter fun j => !s.stored.contains j) with
              | none => rw [listMax_none hM] at hj; cases hj
              | some M =>
                have hjM := listMax_ge hM j hj
                refine Or.inr (Or.inl ((hXh b).mpr (Or.inr ⟨by omega, ?_⟩)))
                rw [hM]; simp only [Option.getD_some]; omega
          · right; right
            intro j hj
            rcases (hXs j).mp hj with ⟨hj1, _⟩ | ⟨hj1, hj2⟩
            · exact h' j hj1
            · have hne : j ≠ b := fun e => hbx (e ▸ hj)
              have hjf : j ∈ page.filter (fun j => !s.stored.contains j) := by simp [List.mem_filter, hj1, hj2]
              have : ¬ b < j := fun hlt => hfr ⟨j, hjf, hlt⟩
              omega
      · intro b hb i hi' hlt
        rw [hXb] at hb
        rcases hok.aboveOwed b hb i hi' hlt with h' | h'
        · exact Or.inl (hkeep i (hsrv i hi') h')
        · exact Or.inr (by rw [hXb]; exact h')
      · intro a ha has hab
        rw [hXsy] at ha; rw [hXb] at hab
        exact hkeep a (hsrv a has) (hok.anchorTop a ha has hab)
      · intro a ha i hi' hns
        rw [hXsy] at ha
        rcases (hXs i).mp hi' with ⟨h1, h2⟩ | ⟨h1, _⟩
        · rcases hok.ghosts a ha i h1 hns with hu | hle
          · refine Or.inl ((hXu i).mpr ⟨hu, fun hpg => hns ?_, fun hfd => hns ?_, h2⟩)
            · rw [hcs]; exact hpage i hpg
            · rw [hcs]; exact hfound i hfd
          · exact Or.inr (by rw [hclw]; exact hle)
        · exact absurd (by rw [hcs]; exact hpage i h1) hns
    · right; exact ⟨hdp, hc'⟩
  · rw [raised_behind, hXb] at hb
    exact ⟨by rw [hnext]; exact (h.bound p b hb).1, (h.bound p b hb).2⟩
  · rw [hnext]
    exact raised_anchor_lt (by rw [hXa]; exact h.synced p) (fun j hj => by
      rcases (hXs j).mp hj with ⟨hj1, _⟩ | ⟨hj1, _⟩
      · exact hi.storedFresh p j hj1
      · exact hpageF j hj1)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hq; rw [hgaps] at hgq
    obtain ⟨hqm, _⟩ := List.mem_filter.mp hq
    rw [hsv] at hi''
    rw [hst]
    by_cases hq' : q.entry.key.peer = p
    · simp only [hq', ite_true, raised_stored, raised_behind]
      rw [hq'] at hi''
      rcases h.after q hqm hgq i (by rw [hq']; exact hi'') hle with h' | h'
      · rw [hq'] at h'; exact Or.inl (hkeep i hi'' h')
      · rw [hq'] at h'; exact Or.inr (by rw [hXb]; exact h')
    · simp only [hq', ite_false]; exact h.after q hqm hgq i hi'' hle
  · rw [hans] at hq
    obtain ⟨hqm, _⟩ := List.mem_filter.mp hq
    rw [hsv] at hi''
    rw [hst] at hsy ⊢
    by_cases hq' : q.entry.key.peer = p
    · simp only [hq', ite_true, raised_stored, raised_behind] at hsy ⊢
      rw [hq'] at hi''
      rcases h.afterNone q hqm ((reconciles_congr hchats _).symm.trans hrc) (by rw [hq']; exact raised_synced_none (s := X) hsy) i (by rw [hq']; exact hi'') hle with h' | h'
      · rw [hq'] at h'; exact Or.inl (hkeep i hi'' h')
      · rw [hq'] at h'; exact Or.inr (by rw [hXb]; exact h')
    · simp only [hq', ite_false] at hsy ⊢; exact h.afterNone q hqm ((reconciles_congr hchats _).symm.trans hrc) hsy i hi'' hle

/-- `storePage`'s store before its raise: the page's new ids stored, its own space holed below it. -/
def storePageX (s : HStore) (page : List Nat) (closed : Nat × Nat) : HStore :=
  { s with stored := s.stored ++ page.filter (fun i => !s.stored.contains i), holes := s.holes ++ fillHoleBelowPage s page closed }

@[simp] theorem storePageX_marks (s : HStore) (page : List Nat) (closed : Nat × Nat) :
    (storePageX s page closed).marks = s.marks := rfl

theorem storePage_eq (s : HStore) (page : List Nat) (closed : Nat × Nat) :
    s.storePage page closed = (storePageX s page closed).raised := rfl

theorem storePageX_stored (s : HStore) (page : List Nat) (closed : Nat × Nat) (i : Nat) :
    i ∈ (storePageX s page closed).stored ↔ i ∈ s.stored ∨ i ∈ page := by
  simp only [storePageX, List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem,
    decide_eq_false_iff_not]
  constructor
  · rintro (h | ⟨h, _⟩)
    · exact Or.inl h
    · exact Or.inr h
  · rintro (h | h)
    · exact Or.inl h
    · by_cases hs : i ∈ s.stored
      · exact Or.inl hs
      · exact Or.inr ⟨h, hs⟩

theorem storePageX_hole_of {s : HStore} {page : List Nat} {closed : Nat × Nat} {i : Nat} (h : s.hole i) :
    (storePageX s page closed).hole i := by
  obtain ⟨x, hx, hxi⟩ := h
  exact ⟨x, List.mem_append_left _ hx, hxi⟩

/-- The own-space hole: between the floor (the anchor, the newest id stored before the page) and the closed range,
when the page reaches it. -/
theorem storePageX_hole_below {s : HStore} {page : List Nat} {closed : Nat × Nat} {h i : Nat}
    (hh : listMax page = some h) (hch : closed.1 ≤ h) (hlo : max s.anchor ((listMax s.stored).getD 0) < i)
    (hhi : i < closed.1) : (storePageX s page closed).hole i := by
  simp only [HStore.hole, storePageX, fillHoleBelowPage, hh, provenFrom, hch, ↓reduceIte]
  exact (inHole_append_uncovered _ _ _ i).mpr (Or.inr ⟨by omega, by omega⟩)

/-- The own-space hole of a page below the range it closes: between the floor and the page's lowest id. -/
theorem storePageX_hole_belowPage {s : HStore} {page : List Nat} {closed : Nat × Nat} {h lo i : Nat}
    (hh : listMax page = some h) (hl : listMin page = some lo) (hch : ¬ closed.1 ≤ h)
    (hlo : max s.anchor ((listMax s.stored).getD 0) < i) (hhi : i < lo) : (storePageX s page closed).hole i := by
  simp only [HStore.hole, storePageX, fillHoleBelowPage, hh, provenFrom, hch, ↓reduceIte, hl, Option.getD_some]
  exact (inHole_append_uncovered _ _ _ i).mpr (Or.inr ⟨by omega, by omega⟩)

/-- An owed id the store neither stores nor holes, above every stored id and the anchor, with a page id above it: the
page's own-space hole covers it. Inside the range the page justifies (`hwin`: below `next`, in the answer or stored) it
would be stored, so it lies below that range, and the page lies inside it (`hinJ`): below the closed range when the
page reaches it, else below the page. -/
theorem storePageX_owed_held {c : HChat} {s : HStore} {page ids : List Nat} {closed J : Nat × Nat} {next b j : Nat}
    (hpage : ∀ j ∈ page, j ∈ ids ∧ j < next) (hids : ∀ i ∈ ids, i ∈ c.server → i ∈ page)
    (hwin : ∀ i ∈ c.server, i < next → J.1 ≤ i → i ≤ J.2 → i ∈ ids ∨ i ∈ s.stored)
    (hJ : J.1 ≤ closed.1) (hinJ : ∀ i ∈ ids, J.1 ≤ i ∧ i ≤ J.2) (hbs : b ∈ c.server)
    (hbx : b ∉ (storePageX s page closed).stored) (habove : ∀ j ∈ s.stored, j < b) (hba : s.anchor < b)
    (hj : j ∈ page) (hbj : b < j) : (storePageX s page closed).hole b := by
  have hXs := storePageX_stored s page closed
  obtain ⟨hji, hjn⟩ := hpage j hj
  have hjJ := hinJ j hji
  have hbJ : b < J.1 := by
    refine Nat.lt_of_not_le fun hcb => ?_
    rcases hwin b hbs (by omega) hcb (by omega) with h'' | h''
    · exact hbx ((hXs b).mpr (Or.inr (hids b h'' hbs)))
    · exact hbx ((hXs b).mpr (Or.inl h''))
  have hfl : (listMax s.stored).getD 0 < b := by
    cases hn : listMax s.stored with
    | none => simp only [Option.getD_none]; omega
    | some n => simp only [Option.getD_some]; exact habove n (listMax_mem hn)
  cases hh : listMax page with
  | none => rw [listMax_none hh] at hj; cases hj
  | some h =>
    by_cases hch : closed.1 ≤ h
    · exact storePageX_hole_below hh hch (by omega) (by omega)
    · obtain ⟨lo, hl⟩ : ∃ lo, listMin page = some lo := by
        cases hp : page with
        | nil => rw [hp] at hj; cases hj
        | cons x rest => exact ⟨_, rfl⟩
      have hlo := hinJ lo (hpage lo (listMin_mem hl)).1
      exact storePageX_hole_belowPage hh hl hch (by omega) (by omega)

/-- `ChatOk` through `storePage`'s store before its raise. A page id above an owed id the store neither stores nor holes
makes the own-space hole cover it: the id lies above the floor, and below the closed range, since inside the range the
page justifies (`hwin`: below `next`, in the answer or stored) it would be stored; the closed range starts at or below
the page (`hlow`, the plan's fact on a chat that owes). -/
theorem ChatOk.pageStored {c : HChat} {s : HStore} {page ids : List Nat} {closed J : Nat × Nat} {next : Nat}
    (hok : ChatOk c s cl) (hpage : ∀ j ∈ page, j ∈ c.server ∧ j ∈ ids ∧ j < next)
    (hids : ∀ i ∈ ids, i ∈ c.server → i ∈ page)
    (hwin : ∀ i ∈ c.server, i < next → J.1 ≤ i → i ≤ J.2 → i ∈ ids ∨ i ∈ s.stored)
    (hJ : J.1 ≤ closed.1) (hinJ : ∀ i ∈ ids, J.1 ≤ i ∧ i ≤ J.2) :
    ChatOk c (storePageX s page closed) cl := by
  have hXs := storePageX_stored s page closed
  have hXa : (storePageX s page closed).anchor = s.anchor := rfl
  have hXsy : (storePageX s page closed).synced = s.synced := rfl
  have hXb : (storePageX s page closed).behind = s.behind := rfl
  have hXu : (storePageX s page closed).unverified = s.unverified := rfl
  refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
           confGhosts := fun hr i hi hns hx => by
             rcases (hXs i).mp hi with h' | h'
             · have hg := hok.confGhosts hr i h' hns hx
               exact ⟨hg.1.imp storePageX_hole_of (fun hu => by rw [hXu]; exact hu),
                 fun hsn b hb => hg.2 (by rw [← hXsy]; exact hsn) b (by rw [← hXb]; exact hb)⟩
             · exact absurd (hpage i h').1 hns,
           top := hok.top }
  · intro i hi hle
    rw [hXa] at hle
    rcases hok.r1 i hi hle with h' | h'
    · exact Or.inl ((hXs i).mpr (Or.inl h'))
    · exact Or.inr (storePageX_hole_of h')
  · intro a ha i hi hlt
    rw [hXsy] at ha
    rcases hok.above a ha i hi hlt with h' | h'
    · exact Or.inl ((hXs i).mpr (Or.inl h'))
    · exact Or.inr (by rw [hXb]; exact h')
  · intro b hb hbs
    rw [hXb] at hb
    rcases hok.owed b hb hbs with h' | h' | h'
    · exact Or.inl ((hXs b).mpr (Or.inl h'))
    · exact Or.inr (Or.inl (storePageX_hole_of h'))
    · by_cases hbx : b ∈ (storePageX s page closed).stored
      · exact Or.inl hbx
      by_cases hfr : ∃ j ∈ page, b < j
      · obtain ⟨j, hj, hbj⟩ := hfr
        by_cases hba : b ≤ s.anchor
        · rcases hok.r1 b hbs hba with h'' | h''
          · exact Or.inl ((hXs b).mpr (Or.inl h''))
          · exact Or.inr (Or.inl (storePageX_hole_of h''))
        · exact Or.inr (Or.inl (storePageX_owed_held (fun j hj => ⟨(hpage j hj).2.1, (hpage j hj).2.2⟩) hids hwin hJ
            hinJ hbs hbx h' (by omega) hj hbj))
      · right; right
        intro j hj
        rcases (hXs j).mp hj with hj' | hj'
        · exact h' j hj'
        · have hne : j ≠ b := fun e => hbx (e ▸ hj)
          have : ¬ b < j := fun hlt => hfr ⟨j, hj', hlt⟩
          omega
  · intro b hb i hi hlt
    rw [hXb] at hb
    rcases hok.aboveOwed b hb i hi hlt with h' | h'
    · exact Or.inl ((hXs i).mpr (Or.inl h'))
    · exact Or.inr (by rw [hXb]; exact h')
  · intro a ha has hab
    rw [hXsy] at ha; rw [hXb] at hab
    exact (hXs a).mpr (Or.inl (hok.anchorTop a ha has hab))
  · intro a ha i hi hns
    rw [hXsy] at ha
    rcases (hXs i).mp hi with h' | h'
    · rw [hXu]; exact hok.ghosts a ha i h' hns
    · exact absurd (hpage i h').1 hns

theorem stored_le_proven {S : HStore} {j : Nat} (hj : j ∈ S.stored) : j ≤ S.proven := by
  unfold HStore.proven
  cases hn : listMax S.stored with
  | none => rw [listMax_none hn] at hj; cases hj
  | some n => have := listMax_ge hn j hj; simp only [Option.getD_some]; omega

theorem anchor_le_proven (S : HStore) : S.anchor ≤ S.proven := by
  unfold HStore.proven; omega

/-- I-2's window holds an id made after the answer (above `n₀` and the answer's newest) inside the close and below the
newest id the store proves. -/
theorem keptBelowNewer_mem {S : HStore} {ids : List Nat} {closed : Nat × Nat} {n₀ i : Nat} (h1 : n₀ < i)
    (h2 : (listMax ids).getD (closed.1 - 1) < i) (h3 : closed.1 ≤ i) (h4 : i ≤ closed.2) (h5 : i < S.proven) :
    ∃ lo hi, keptBelowNewer S ids closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi := by
  unfold keptBelowNewer
  generalize (listMax ids).getD (closed.1 - 1) = t at h2 ⊢
  generalize S.proven = n at h5 ⊢
  simp only
  rw [if_pos (by simp only [Bool.and_eq_true, decide_eq_true_eq]; omega)]
  exact ⟨_, _, rfl, by omega, by omega⟩

theorem known_of_reconciles {w : HistoryWorld} {p : Nat} (h : w.reconciles p = true) : (w.chat? p).isSome = true := by
  cases hk : w.chat? p <;> simp_all [HistoryWorld.reconciles]

/-- On a confirming chat, a fresh main commit's closed range holds no stored id the server lacks that is not unverified
and that its confirmation did not find gone: such an id is a candidate (`RecOk.cands`), the guard has every candidate
inside the range asked (`closeOk`), and the confirmation's answer lists it (`RecOk.batch`). -/
theorem closeOk_noGhost {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered) (hgap : r.gaps = w.gaps)
    {closed : Nat × Nat} (hk : w.closeOk r closed = true) (hsp : r.entry.sp = Space.main)
    (hr : w.reconciles r.entry.key.peer = true) {i : Nat}
    (hs : i ∈ (w.store r.entry.key.peer).stored) (hns : i ∉ w.serverIds r.entry.key.peer)
    (hu : i ∉ (w.store r.entry.key.peer).unverified) (hc1 : closed.1 ≤ i) (hc2 : i ≤ closed.2) :
    i ∈ r.gone.getD [] := by
  have ok := hi.records r hrm hgap (known_of_reconciles hr)
  simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hk
  obtain ⟨⟨⟨⟨⟨⟨⟨_, _⟩, hj1⟩, hj2⟩, hrec⟩, _⟩, _⟩, _⟩ := hk
  have hin : inRange r.justified i = true := by simp [inRange]; omega
  rw [hr] at hrec
  simp only [Bool.not_true, Bool.false_or] at hrec
  cases hcs' : r.cands with
  | none => rw [hcs'] at hrec; simp at hrec
  | some cs =>
    rw [hcs'] at hrec
    simp only [List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true', Bool.and_eq_true,
      Option.isSome_iff_exists] at hrec
    have hic := ok.cands cs hcs' i hs (by rw [hsp]; exact spacesOf_main w i) hns hu hin
    rcases hrec i hic with h' | ⟨hb', g, hg⟩
    · simp [inRange] at h'; omega
    · have := ok.batch g hg i (by simpa using hb') hns hs hu
      rw [hg]; simpa using this

/-- `ChatOk` through a fill's close: a server id of the closed range the store does not hold was made after the answer
and is owed (`hlost`); below the newest id the store proves I-2 keeps its hole, at it it would be the anchor (which
`anchorTop` stores), above it it lies above every stored id. -/
theorem ChatOk.closeSkip {c : HChat} {S : HStore} {ids : List Nat} {closed : Nat × Nat} {n₀ next : Nat}
    (hok : ChatOk c S cl)
    (hlost : ∀ i ∈ c.server, closed.1 ≤ i → i ≤ closed.2 → i ∉ S.stored → next ≤ i ∧ i ∈ S.behind)
    (hn₀ : n₀ < next) (hids : ∀ i ∈ ids, i < next)
    (hnoGhost : c.reconciles = true → ∀ i ∈ S.stored, i ∉ c.server →
      ¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨ i ∈ S.unverified) :
    ChatOk c { S with holes := closeSkipping S.holes closed (keptBelowNewer S ids closed n₀) } cl := by
  let Y : HStore := { S with holes := closeSkipping S.holes closed (keptBelowNewer S ids closed n₀) }
  have hYh : ∀ i, Y.hole i ↔ S.hole i ∧ (¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨
      ∃ lo hi, keptBelowNewer S ids closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) :=
    fun i => inHole_closeSkipping _ _ _ (fun lo hi hk => keptBelowNewer_window hk) i
  -- a server id under a hole that the close takes, not stored, was made after the answer, is owed, and lies at or above
  -- the newest id the store proves
  have hgone : ∀ i ∈ c.server, S.hole i → ¬ Y.hole i → i ∉ S.stored → next ≤ i ∧ S.proven ≤ i ∧ i ∈ S.behind := by
    intro i hi hh hny hns
    have hin : closed.1 ≤ i ∧ i ≤ closed.2 := Classical.byContradiction fun hc => hny ((hYh i).mpr ⟨hh, Or.inl hc⟩)
    obtain ⟨hni, hb⟩ := hlost i hi hin.1 hin.2 hns
    refine ⟨hni, Nat.le_of_not_lt fun hlt => hny ((hYh i).mpr ⟨hh, Or.inr ?_⟩), hb⟩
    refine keptBelowNewer_mem (by omega) ?_ hin.1 hin.2 hlt
    cases hm : listMax ids with
    | none => simp only [Option.getD_none]; omega
    | some m => have := hids m (listMax_mem hm); simp only [Option.getD_some]; omega
  refine { r1 := ?_, above := hok.above, owed := ?_, aboveOwed := hok.aboveOwed, anchorTop := hok.anchorTop,
           ghosts := hok.ghosts,
           confGhosts := fun hr i hi hns hx => by
             have hg := hok.confGhosts hr i hi hns hx
             refine ⟨?_, hg.2⟩
             rcases hg.1 with hh | hu
             · by_cases hy : Y.hole i
               · exact Or.inl hy
               · have hin : closed.1 ≤ i ∧ i ≤ closed.2 :=
                   Classical.byContradiction fun hc => hy ((hYh i).mpr ⟨hh, Or.inl hc⟩)
                 rcases hnoGhost hr i hi hns with h' | h'
                 · exact absurd hin h'
                 · exact Or.inr h'
             · exact Or.inr hu,
           top := hok.top }
  · intro i hi hle
    rcases hok.r1 i hi hle with h' | h'
    · exact Or.inl h'
    · by_cases hy : Y.hole i
      · exact Or.inr hy
      by_cases hs : i ∈ S.stored
      · exact Or.inl hs
      obtain ⟨hni, hp, hb⟩ := hgone i hi h' hy hs
      have ha := anchor_le_proven S
      have hle' : i ≤ S.anchor := hle
      have hia : S.anchor = i := by omega
      have hsy : S.synced = some i := by
        cases hsy : S.synced with
        | none => simp only [HStore.anchor, hsy, Option.getD_none] at hia; omega
        | some a => simp only [HStore.anchor, hsy, Option.getD_some] at hia; rw [hia]
      exact absurd (hok.anchorTop i hsy hi hb) hs
  · intro b hb hbs
    rcases hok.owed b hb hbs with h' | h' | h'
    · exact Or.inl h'
    · by_cases hy : Y.hole b
      · exact Or.inr (Or.inl hy)
      by_cases hs : b ∈ S.stored
      · exact Or.inl hs
      obtain ⟨_, hp, _⟩ := hgone b hbs h' hy hs
      refine Or.inr (Or.inr fun j hj => ?_)
      have hjS : j ∈ S.stored := hj
      have hjp := stored_le_proven hjS
      have hne : j ≠ b := fun e => hs (e ▸ hjS)
      omega
    · exact Or.inr (Or.inr h')

/-- `ChatOk` through deleting ids the server does not have (a commit's gone). -/
theorem ChatOk.dropIds {c : HChat} {S : HStore} {G : List Nat} (hok : ChatOk c S cl) (hG : ∀ i ∈ G, i ∉ c.server) :
    ChatOk c { S with stored := S.stored.filter (fun i => !G.contains i), unverified := S.unverified.filter (fun i => !G.contains i) } cl := by
  have hXs : ∀ i, i ∈ c.server → i ∈ S.stored →
      i ∈ ({ S with stored := S.stored.filter (fun i => !G.contains i), unverified := S.unverified.filter (fun i => !G.contains i) } : HStore).stored :=
    fun i hi hs => List.mem_filter.mpr ⟨hs, by simpa using fun hg => hG i hg hi⟩
  refine { r1 := fun i hi hle => (hok.r1 i hi hle).imp (hXs i hi) id,
           above := fun a ha i hi hlt => (hok.above a ha i hi hlt).imp (hXs i hi) id, owed := ?_,
           aboveOwed := fun b hb i hi hlt => (hok.aboveOwed b hb i hi hlt).imp (hXs i hi) id,
           anchorTop := fun a ha has hab => hXs a has (hok.anchorTop a ha has hab), ghosts := ?_,
           confGhosts := fun hr i hi hns hx => by
             have hi' := List.mem_filter.mp hi
             have hg := hok.confGhosts hr i hi'.1 hns hx
             exact ⟨hg.1.imp id (fun hu => List.mem_filter.mpr ⟨hu, hi'.2⟩), hg.2⟩,
           top := hok.top }
  · intro b hb hbs
    rcases hok.owed b hb hbs with h' | h' | h'
    · exact Or.inl (hXs b hbs h')
    · exact Or.inr (Or.inl h')
    · exact Or.inr (Or.inr fun j hj => h' j (List.mem_filter.mp hj).1)
  · intro a ha i hi hns
    obtain ⟨hi1, hi2⟩ := List.mem_filter.mp hi
    rcases hok.ghosts a ha i hi1 hns with h' | h'
    · exact Or.inl (List.mem_filter.mpr ⟨h', hi2⟩)
    · exact Or.inr h'

/-- `ChatOk` through the fill-to-top raise to the newest id of a page the store holds: between the old anchor and it,
an id under no hole is stored or owed (`hm`, the agreement), and owed below a stored id it is held. Without an anchor
before, the ids above the page are stored or owed (`habove`) and every ghost unverified (`hghost`). -/
theorem ChatOk.raiseTo {c : HChat} {S : HStore} {page : List Nat} (hok : ChatOk c S cl)
    (hm : ∀ i ∈ c.server, ¬ S.hole i → i ∉ S.unverified → i ∉ S.behind → i ∈ S.stored)
    (hunv : ∀ i ∈ S.unverified, i ∈ S.stored) (hpage : ∀ j ∈ page, j ∈ S.stored)
    (hghost : S.synced = none → ∀ i ∈ S.stored, i ∉ c.server → i ∈ S.unverified)
    (habove : S.synced = none → ∀ t, listMax page = some t → ∀ i ∈ c.server, t < i → i ∈ S.stored ∨ i ∈ S.behind) :
    ChatOk c (S.raiseTo page) cl := by
  unfold HStore.raiseTo
  cases ht : listMax page with
  | none => exact hok
  | some t =>
    simp only
    have htS := hpage t (listMax_mem ht)
    have hXa : ({ S with synced := some (max S.anchor t) } : HStore).anchor = max S.anchor t := rfl
    refine { r1 := ?_, above := ?_, owed := hok.owed, aboveOwed := hok.aboveOwed, anchorTop := ?_, ghosts := ?_,
             confGhosts := fun hr i hi hns hx => ⟨(hok.confGhosts hr i hi hns hx).1, fun hsn => by simp at hsn⟩,
             top := hok.top }
    · intro i hi hle
      rw [hXa] at hle
      by_cases hia : i ≤ S.anchor
      · exact hok.r1 i hi hia
      by_cases hs : i ∈ S.stored
      · exact Or.inl hs
      by_cases hh : S.hole i
      · exact Or.inr hh
      have hit : i ≤ t := by omega
      by_cases hu : i ∈ S.unverified
      · exact absurd (hunv i hu) hs
      by_cases hb : i ∈ S.behind
      · rcases hok.owed i hb hi with h' | h' | h'
        · exact Or.inl h'
        · exact Or.inr h'
        · have := h' t htS
          omega
      · exact absurd (hm i hi hh hu hb) hs
    · intro a ha i hi hlt
      simp only [Option.some.injEq] at ha; subst ha
      cases hsy : S.synced with
      | none => exact habove hsy t ht i hi (by omega)
      | some a3 =>
        have : S.anchor = a3 := by simp [HStore.anchor, hsy]
        exact hok.above a3 hsy i hi (by omega)
    · intro a ha has hab
      simp only [Option.some.injEq] at ha; subst ha
      by_cases hta : S.anchor ≤ t
      · have : max S.anchor t = t := by omega
        rw [this]; exact htS
      · have hmx : max S.anchor t = S.anchor := by omega
        rw [hmx] at has hab ⊢
        have hsy : S.synced = some S.anchor := by
          cases hsy : S.synced with
          | none => simp [HStore.anchor, hsy] at hta
          | some a3 => simp [HStore.anchor, hsy]
        exact hok.anchorTop _ hsy has hab
    · intro a ha i hi hns
      simp only [Option.some.injEq] at ha; subst ha
      cases hsy : S.synced with
      | none => exact Or.inl (hghost hsy i hi hns)
      | some a3 =>
        have : S.anchor = a3 := by simp [HStore.anchor, hsy]
        rcases hok.ghosts a3 hsy i hi hns with h' | h' | h'
        · exact Or.inl h'
        · exact Or.inr (Or.inl (by omega))
        · exact Or.inr (Or.inr h')

/-- The derived anchor reads no unverified id. -/
theorem raised_withUnverified (s : HStore) (u : List Nat) :
    ({ s with unverified := u } : HStore).raised = { s.raised with unverified := u } := by
  cases hs : s.synced with
  | none => simp [HStore.raised, hs]
  | some a =>
    cases hn : listMax s.stored with
    | none => simp [HStore.raised, hs, hn]
    | some n => simp only [HStore.raised, hs, hn]; split <;> simp_all

/-- `ChatOk` through a stale page's store before its raise: the page stored with its own-space hole, and its ids
unverified (a gap since may have dropped them from the server). -/
theorem ChatOk.pageStoredStale {c : HChat} {s : HStore} {page ids : List Nat} {closed J : Nat × Nat} {next : Nat}
    (hok : ChatOk c s cl) (hpage : ∀ j ∈ page, j ∈ ids ∧ j < next)
    (hids : ∀ i ∈ ids, i ∈ c.server → i ∈ page)
    (hwin : ∀ i ∈ c.server, i < next → J.1 ≤ i → i ≤ J.2 → i ∈ ids ∨ i ∈ s.stored)
    (hJ : J.1 ≤ closed.1) (hlow : c.reconciles = false → ∀ i ∈ ids, closed.1 ≤ i ∧ i ≤ J.2)
    (hrec : c.reconciles = false) :
    ChatOk c { storePageX s page closed with unverified := s.unverified ++ page } cl := by
  let X : HStore := { storePageX s page closed with unverified := s.unverified ++ page }
  have hXs : ∀ i, i ∈ X.stored ↔ i ∈ s.stored ∨ i ∈ page := storePageX_stored s page closed
  have hXa : X.anchor = s.anchor := rfl
  have hXsy : X.synced = s.synced := rfl
  have hXb : X.behind = s.behind := rfl
  have hXh : ∀ i, s.hole i → X.hole i := fun i h' => storePageX_hole_of h'
  show ChatOk c X _
  refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
           confGhosts := fun hr => (by rw [hrec] at hr; cases hr), top := hok.top }
  · intro i hi hle
    rw [hXa] at hle
    rcases hok.r1 i hi hle with h' | h'
    · exact Or.inl ((hXs i).mpr (Or.inl h'))
    · exact Or.inr (hXh i h')
  · intro a ha i hi hlt
    rw [hXsy] at ha
    rcases hok.above a ha i hi hlt with h' | h'
    · exact Or.inl ((hXs i).mpr (Or.inl h'))
    · exact Or.inr (by rw [hXb]; exact h')
  · intro b hb hbs
    rw [hXb] at hb
    rcases hok.owed b hb hbs with h' | h' | h'
    · exact Or.inl ((hXs b).mpr (Or.inl h'))
    · exact Or.inr (Or.inl (hXh b h'))
    · by_cases hbx : b ∈ X.stored
      · exact Or.inl hbx
      by_cases hfr : ∃ j ∈ page, b < j
      · obtain ⟨j, hj, hbj⟩ := hfr
        by_cases hba : b ≤ s.anchor
        · rcases hok.r1 b hbs hba with h'' | h''
          · exact Or.inl ((hXs b).mpr (Or.inl h''))
          · exact Or.inr (Or.inl (hXh b h''))
        · obtain ⟨hji, hjn⟩ := hpage j hj
          cases hh : listMax page with
          | none => rw [listMax_none hh] at hj; cases hj
          | some h =>
            have hhp := listMax_mem hh
            have hch : closed.1 ≤ h := (hlow hrec h (hpage h hhp).1).1
            have hjJ : j ≤ J.2 := (hlow hrec j hji).2
            have hbc : b < closed.1 := by
              refine Nat.lt_of_not_le fun hcb => ?_
              rcases hwin b hbs (by omega) (by omega) (by omega) with h'' | h''
              · exact hbx ((hXs b).mpr (Or.inr (hids b h'' hbs)))
              · exact hbx ((hXs b).mpr (Or.inl h''))
            have hfl : (listMax s.stored).getD 0 < b := by
              cases hn : listMax s.stored with
              | none => simp only [Option.getD_none]; omega
              | some n => simp only [Option.getD_some]; exact h' n (listMax_mem hn)
            exact Or.inr (Or.inl (storePageX_hole_below hh hch (by omega) hbc))
      · right; right
        intro j hj
        rcases (hXs j).mp hj with hj' | hj'
        · exact h' j hj'
        · have hne : j ≠ b := fun e => hbx (e ▸ hj)
          have : ¬ b < j := fun hlt => hfr ⟨j, hj', hlt⟩
          omega
  · intro b hb i hi hlt
    rw [hXb] at hb
    rcases hok.aboveOwed b hb i hi hlt with h' | h'
    · exact Or.inl ((hXs i).mpr (Or.inl h'))
    · exact Or.inr (by rw [hXb]; exact h')
  · intro a ha has hab
    rw [hXsy] at ha; rw [hXb] at hab
    exact (hXs a).mpr (Or.inl (hok.anchorTop a ha has hab))
  · intro a ha i hi hns
    rw [hXsy] at ha
    rcases (hXs i).mp hi with h' | h'
    · rcases hok.ghosts a ha i h' hns with hu | hle
      · exact Or.inl (List.mem_append_left _ hu)
      · exact Or.inr hle
    · exact Or.inl (List.mem_append_right _ h')

/-! A main fill's commit in the anchor facts (Task 3): Task 2's raise, the stores alike in the main history. -/

theorem ChatOk.mainEq {c : HChat} {s t : HStore} (h : ChatOk c t cl) (a : MainEq s t) : ChatOk c s cl := by
  obtain ⟨hst, hho, hun, hsy, hbe⟩ := a
  have hhole : ∀ i, s.hole i ↔ t.hole i := fun i => by simp [HStore.hole, hho]
  have han : s.anchor = t.anchor := by simp [HStore.anchor, hsy]
  exact { r1 := fun i hi hle => by rw [hst, hhole]; exact h.r1 i hi (han ▸ hle)
          above := fun x hx i hi hlt => by rw [hst, hbe]; exact h.above x (hsy ▸ hx) i hi hlt
          owed := fun b hb hbs => by rw [hst, hhole]; exact h.owed b (hbe ▸ hb) hbs
          aboveOwed := fun b hb i hi hlt => by rw [hst, hbe]; exact h.aboveOwed b (hbe ▸ hb) i hi hlt
          anchorTop := fun x hx hxs hxb => by rw [hst]; exact h.anchorTop x (hsy ▸ hx) hxs (hbe ▸ hxb)
          ghosts := fun x hx i hi hns => by rw [hun]; exact h.ghosts x (hsy ▸ hx) i (hst ▸ hi) hns
          confGhosts := fun hr i hi hns hx => by
            rw [hhole, hun, hsy, hbe]; rw [hst] at hi; exact h.confGhosts hr i hi hns (excuse_of hx (by xcl) (fun hb => by bh))
          top := h.top }

/-- A store alike in the main history to one that keeps the anchor facts keeps them. -/
theorem AnchorOk.mainEqAt {w W' : HistoryWorld} {p : Nat} {s s' : HStore}
    (h : AnchorOk { W' with stores := (w.setStore p s).stores }) (hW' : W'.stores = (w.setStore p s').stores)
    (hme : MainEq s' s) (hmk : ∀ e ∈ s'.marks, e ∈ s.marks ∨ e.2 < W'.nextId) : AnchorOk W' := by
  have e1 : ∀ q, ({ W' with stores := (w.setStore p s).stores } : HistoryWorld).store q = if q = p then s else w.store q :=
    fun q => store_setStore w p q s
  have e2 : ∀ q, W'.store q = if q = p then s' else w.store q := fun q => by
    have : W'.store q = (w.setStore p s').store q := by simp [HistoryWorld.store, hW']
    rw [this, store_setStore]
  have hq : ∀ q, MainEq (W'.store q) (({ W' with stores := (w.setStore p s).stores } : HistoryWorld).store q) := by
    intro q; rw [e1, e2]; by_cases hqp : q = p
    · simp only [hqp, ite_true]; exact hme
    · simp only [hqp, ite_false]; exact MainEq.refl _
  exact { chat := fun c hc => (h.chat c hc).mainEq (hq c.peer)
          sorted := fun q => by rw [(hq q).behind]; exact h.sorted q
          bound := fun q b hb => by rw [(hq q).behind] at hb; exact h.bound q b hb
          synced := fun q => by rw [(hq q).anchor]; exact h.synced q
          unverified := fun q i hi => by
            rw [(hq q).unverified] at hi; rw [(hq q).stored]; exact h.unverified q i hi
          sent := h.sent, recNewest := h.recNewest
          after := fun r hr hg i hi hle => by rw [(hq _).stored, (hq _).behind]; exact h.after r hr hg i hi hle
          afterNone := fun r hr hrc hsy i hi hle => by
            rw [(hq _).synced] at hsy; rw [(hq _).stored, (hq _).behind]; exact h.afterNone r hr hrc hsy i hi hle
          marks := fun q e he => by
            rw [e2] at he; by_cases hqp : q = p
            · simp only [hqp, ite_true] at he
              rcases hmk e he with h' | h'
              · exact h.marks p e (by rw [e1]; simpa using h')
              · exact h'
            · have := h.marks q e (by rw [e1]; simpa [hqp] using he)
              exact this }

/-- A store alike in the main history to another but for more holes (a confirming fill's re-holes after its close,
`reholeAfter`: P4a of the C4b.1 plan). -/
structure MainWider (s t : HStore) : Prop where
  stored : s.stored = t.stored
  unverified : s.unverified = t.unverified
  synced : s.synced = t.synced
  behind : s.behind = t.behind
  hole : ∀ i, t.hole i → s.hole i

theorem MainWider.ofMainEq {s t : HStore} (a : MainEq s t) : MainWider s t :=
  ⟨a.stored, a.unverified, a.synced, a.behind, fun i h => (a.hole i).mpr h⟩

theorem MainWider.mainEqTrans {s t u : HStore} (a : MainEq s t) (b : MainWider t u) : MainWider s u :=
  ⟨a.stored.trans b.stored, a.unverified.trans b.unverified, a.synced.trans b.synced, a.behind.trans b.behind,
   fun i h => (a.hole i).mpr (b.hole i h)⟩

theorem MainWider.transMainEq {s t u : HStore} (a : MainWider s t) (b : MainEq t u) : MainWider s u :=
  ⟨a.stored.trans b.stored, a.unverified.trans b.unverified, a.synced.trans b.synced, a.behind.trans b.behind,
   fun i h => a.hole i ((b.hole i).mpr h)⟩

theorem MainWider.anchor {s t : HStore} (a : MainWider s t) : s.anchor = t.anchor := by
  simp [HStore.anchor, a.synced]

/-- More holes keep a chat's anchor facts: each claims an id stored or holed, or less. -/
theorem ChatOk.wider {c : HChat} {s t : HStore} (h : ChatOk c t cl) (a : MainWider s t) : ChatOk c s cl := by
  obtain ⟨hst, hun, hsy, hbe, hh⟩ := a
  have han : s.anchor = t.anchor := by simp [HStore.anchor, hsy]
  exact { r1 := fun i hi hle => by
            rw [hst]; rcases h.r1 i hi (han ▸ hle) with h' | h'
            · exact Or.inl h'
            · exact Or.inr (hh i h')
          above := fun x hx i hi hlt => by rw [hst, hbe]; exact h.above x (hsy ▸ hx) i hi hlt
          owed := fun b hb hbs => by
            rw [hst]; rcases h.owed b (hbe ▸ hb) hbs with h' | h' | h'
            · exact Or.inl h'
            · exact Or.inr (Or.inl (hh b h'))
            · exact Or.inr (Or.inr h')
          aboveOwed := fun b hb i hi hlt => by rw [hst, hbe]; exact h.aboveOwed b (hbe ▸ hb) i hi hlt
          anchorTop := fun x hx hxs hxb => by rw [hst]; exact h.anchorTop x (hsy ▸ hx) hxs (hbe ▸ hxb)
          ghosts := fun x hx i hi hns => by rw [hun]; exact h.ghosts x (hsy ▸ hx) i (hst ▸ hi) hns
          confGhosts := fun hr i hi hns hx => by
            rw [hst] at hi
            obtain ⟨h1, h2⟩ := h.confGhosts hr i hi hns (excuse_of hx (by xcl) (fun hb => by bh))
            refine ⟨?_, fun hn b hb => h2 (hsy ▸ hn) b (hbe ▸ hb)⟩
            rcases h1 with h1 | h1
            · exact Or.inl (hh i h1)
            · exact Or.inr (hun ▸ h1)
          top := h.top }

/-- A store alike in the main history but for more holes to one that keeps the anchor facts keeps them. -/
theorem AnchorOk.widerAt {w W' : HistoryWorld} {p : Nat} {s s' : HStore}
    (h : AnchorOk { W' with stores := (w.setStore p s).stores }) (hW' : W'.stores = (w.setStore p s').stores)
    (hme : MainWider s' s) (hmk : ∀ e ∈ s'.marks, e ∈ s.marks ∨ e.2 < W'.nextId) : AnchorOk W' := by
  have e1 : ∀ q, ({ W' with stores := (w.setStore p s).stores } : HistoryWorld).store q = if q = p then s else w.store q :=
    fun q => store_setStore w p q s
  have e2 : ∀ q, W'.store q = if q = p then s' else w.store q := fun q => by
    have : W'.store q = (w.setStore p s').store q := by simp [HistoryWorld.store, hW']
    rw [this, store_setStore]
  have hq : ∀ q, MainWider (W'.store q) (({ W' with stores := (w.setStore p s).stores } : HistoryWorld).store q) := by
    intro q; rw [e1, e2]; by_cases hqp : q = p
    · simp only [hqp, ite_true]; exact hme
    · simp only [hqp, ite_false]; exact MainWider.ofMainEq (MainEq.refl _)
  exact { chat := fun c hc => (h.chat c hc).wider (hq c.peer)
          sorted := fun q => by rw [(hq q).behind]; exact h.sorted q
          bound := fun q b hb => by rw [(hq q).behind] at hb; exact h.bound q b hb
          synced := fun q => by rw [(hq q).anchor]; exact h.synced q
          unverified := fun q i hi => by
            rw [(hq q).unverified] at hi; rw [(hq q).stored]; exact h.unverified q i hi
          sent := h.sent, recNewest := h.recNewest
          after := fun r hr hg i hi hle => by rw [(hq _).stored, (hq _).behind]; exact h.after r hr hg i hi hle
          afterNone := fun r hr hrc hsy i hi hle => by
            rw [(hq _).synced] at hsy; rw [(hq _).stored, (hq _).behind]; exact h.afterNone r hr hrc hsy i hi hle
          marks := fun q e he => by
            rw [e2] at he; by_cases hqp : q = p
            · simp only [hqp, ite_true] at he
              rcases hmk e he with h' | h'
              · exact h.marks p e (by rw [e1]; simpa using h')
              · exact h'
            · have := h.marks q e (by rw [e1]; simpa [hqp] using he)
              exact this }

theorem commitStore_raised_synced (s : HStore) (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    (commitStore s page gone answer closed n₀).raised.synced = (commitStore s page gone answer closed n₀).synced := by
  unfold commitStore HStore.closeFill; exact raised_raised_synced _

/-- A store swapped for one alike in the main history with the same marks (a read seeding a thread's tag space) keeps
`AnchorOk`. -/
theorem AnchorOk.setStoreMainEq {w : HistoryWorld} (h : AnchorOk w) {p : Nat} {s : HStore} (hme : MainEq s (w.store p))
    (hmk : s.marks = (w.store p).marks) : AnchorOk (w.setStore p s) := by
  have e2 : ∀ q, (w.setStore p s).store q = if q = p then s else w.store q := fun q => store_setStore w p q s
  have hq : ∀ q, MainEq ((w.setStore p s).store q) (w.store q) := by
    intro q; rw [e2]; by_cases hqp : q = p
    · subst hqp; simp only [ite_true]; exact hme
    · simp only [hqp, ite_false]; exact MainEq.refl _
  exact { chat := fun c hc => (h.chat c hc).mainEq (hq c.peer)
          sorted := fun q => by rw [(hq q).behind]; exact h.sorted q
          bound := fun q b hb => by rw [(hq q).behind] at hb; exact h.bound q b hb
          synced := fun q => by rw [(hq q).anchor]; exact h.synced q
          unverified := fun q i hi => by
            rw [(hq q).unverified] at hi; rw [(hq q).stored]; exact h.unverified q i hi
          sent := h.sent, recNewest := h.recNewest
          after := fun r hr hg i hi hle => by rw [(hq _).stored, (hq _).behind]; exact h.after r hr hg i hi hle
          afterNone := fun r hr hrc hsy i hi hle => by
            rw [(hq _).synced] at hsy; rw [(hq _).stored, (hq _).behind]; exact h.afterNone r hr hrc hsy i hi hle
          marks := fun q e he => by
            rw [e2] at he; by_cases hqp : q = p
            · subst hqp; simp only [ite_true] at he; rw [hmk] at he; exact h.marks q e he
            · simp only [hqp, ite_false] at he; exact h.marks q e he }

/-- Task 2's fill-to-top raise: `fillToTop`'s main history part, which a main fill's commit reads. -/
def HistoryWorld.fillToTopMain (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) : HStore :=
  if !w.reconciles r.entry.key.peer && r.justified.2 == topId then s.raiseTo page else s

theorem fillToTopMain_eq (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    ∃ a, w.fillToTopMain r page s = { s with synced := a } := by
  unfold HistoryWorld.fillToTopMain; split
  · exact raiseTo_eq s page
  · exact ⟨s.synced, rfl⟩

@[simp] theorem fillToTopMain_marks (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    (w.fillToTopMain r page s).marks = s.marks := by
  obtain ⟨a, h⟩ := fillToTopMain_eq w r page s; rw [h]

/-- A commit's marks are the store's own or its answer's newest, so below the next id (`StaleOk`: every answered page's
ids are below its `next`, and that is at most the next id). -/
theorem marks_lt_of {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {r : PageRec} (hrm : r ∈ w.answered)
    {e : Nat × Nat} (he : e ∈ (w.store r.entry.key.peer).marks ∨ e.2 ∈ r.ids) : e.2 < w.nextId := by
  rcases he with h' | h'
  · exact h.marks _ e h'
  · exact Nat.lt_of_lt_of_le ((hi.stale r hrm).ids _ h') (hi.stale r hrm).next

@[simp] theorem fillToTopMain_stored (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    (w.fillToTopMain r page s).stored = s.stored := by obtain ⟨a, h⟩ := fillToTopMain_eq w r page s; rw [h]
@[simp] theorem fillToTopMain_holes (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    (w.fillToTopMain r page s).holes = s.holes := by obtain ⟨a, h⟩ := fillToTopMain_eq w r page s; rw [h]
@[simp] theorem fillToTopMain_unverified (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    (w.fillToTopMain r page s).unverified = s.unverified := by obtain ⟨a, h⟩ := fillToTopMain_eq w r page s; rw [h]
@[simp] theorem fillToTopMain_behind (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    (w.fillToTopMain r page s).behind = s.behind := by obtain ⟨a, h⟩ := fillToTopMain_eq w r page s; rw [h]

theorem fillToTop_main (w : HistoryWorld) {r : PageRec} (hsp : r.entry.sp = Space.main) (page : List Nat)
    (s : HStore) : MainEq (w.fillToTop r page s) (w.fillToTopMain r page s) := by
  unfold HistoryWorld.fillToTop HistoryWorld.fillToTopMain
  have hc : (!w.reconciles r.entry.key.peer && r.entry.sp == Space.main && r.justified.2 == topId) =
      (!w.reconciles r.entry.key.peer && r.justified.2 == topId) := by
    rw [hsp]; simp
  rw [hc]
  split
  · split
    · exact MainEq.raiseTo (copyMainHoles_mainEq s _ _) page
    · rename_i hn
      unfold HStore.raiseTo; rw [hn]; exact MainEq.refl _
  · exact MainEq.refl _

/-- A page sent before a gap, written under `staleCloseOk` (a channel's, closing below the next id at its answer): its
page stored and unverified, the close (over ids that existed at the answer, all in the page or stored), the fill-to-top
raise to its page, the derived anchor. -/
theorem AnchorOk.commitStale {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (h : AnchorOk w) {r : PageRec}
    (hrm : r ∈ w.answered) (hgap : r.gaps ≠ w.gaps) {closed : Nat × Nat} (hok : w.staleCloseOk r closed = true) (hsp : r.entry.sp = Space.main)
    (hm : HMatch w')
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hsent : w'.sentNewest = w.sentNewest)
    (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered.filter (·.token != r.token))
    (hstores : w'.stores = (w.writeStore r.entry.key.peer (w.fillToTopMain r
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (staleStore (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) r.ids closed r.newest))).stores)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  have st := hi.stale r hrm
  have hco := hok
  simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq, beq_iff_eq] at hco
  obtain ⟨⟨⟨⟨⟨⟨⟨hrec, hsafe⟩, hb⟩, hJ1⟩, hJ2⟩, hcl⟩, hcn⟩, hfp⟩ := hco
  have hlow : w.reconciles r.entry.key.peer = false → ∀ i ∈ r.ids, closed.1 ≤ i := fun hr i hi' => by
    simp only [HistoryWorld.fromPage, hr, Bool.false_or, List.all_eq_true, decide_eq_true_eq] at hfp
    exact hfp i hi'
  generalize hp : r.entry.key.peer = p at hstores hlow hrec
  let s := w.store p
  let page := r.ids.filter fun i => !w.deleted.contains (p, i)
  let X1 := storePageX s page closed
  let X1u : HStore := { X1 with unverified := s.unverified ++ page }
  let S2 : HStore := { X1.raised with unverified := X1.raised.unverified ++ page }
  let Y : HStore := { S2 with holes := closeSkipping S2.holes closed (keptBelowNewer S2 r.ids closed r.newest) }
  let S4 := w.fillToTopMain r page Y.raised
  have hst : ∀ q, w'.store q = if q = p then S4.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore p S4.raised).stores := hstores
    have : w'.store q = (w.setStore p S4.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hS2eq : X1u.raised = S2 := by
    simp only [X1u, S2]; rw [raised_withUnverified, raised_unverified]; rfl
  -- the record's facts, on the chat's ids
  have hsrvP : ∀ i ∈ w.serverIds p, (p, i) ∉ w.deleted := fun i hs hd => (hi.deletedOff p i hd).1 hs
  have hpageS : ∀ j ∈ page, j ∈ r.ids ∧ j < r.next := fun j hj => by
    obtain ⟨h1, _⟩ := List.mem_filter.mp hj
    exact ⟨h1, st.ids j h1⟩
  have hidsP : ∀ i ∈ r.ids, i ∈ w.serverIds p → i ∈ page := fun i h1 hs =>
    List.mem_filter.mpr ⟨h1, by simpa using hsrvP i hs⟩
  have hwin : ∀ i ∈ w.serverIds p, i < r.next → r.justified.1 ≤ i → i ≤ r.justified.2 → i ∈ r.ids ∨ i ∈ s.stored :=
    fun i hs hlt h1 h2 => by
      have := st.window hsafe hb i (by rw [hp]; exact hs) (by rw [hsp]; exact spacesOf_main w i) hlt (by simp [inRange]; omega)
      rw [hp] at this; exact this
  have hjust : ∀ i ∈ r.ids, r.justified.1 ≤ i ∧ i ≤ r.justified.2 := fun i hi' => by
    have := st.inJust hsafe hb i hi'
    simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at this
    exact this
  -- the stores' ids
  have hX1s := storePageX_stored s page closed
  have hS2s : ∀ i, i ∈ S2.stored ↔ i ∈ s.stored ∨ i ∈ page := fun i => by
    simp only [S2, raised_stored]; exact hX1s i
  have hkeep : ∀ i, i ∈ s.stored ∨ i ∈ page → i ∈ S2.stored := fun i h' => (hS2s i).mpr h'
  have hS2u : ∀ i, i ∈ S2.unverified ↔ i ∈ s.unverified ∨ i ∈ page := fun i => by
    simp [S2, X1, storePageX]
  have hS2b : S2.behind = s.behind := by simp [S2, X1, storePageX]
  have hunvS2 : ∀ i ∈ S2.unverified, i ∈ S2.stored := fun i hu => by
    rcases (hS2u i).mp hu with h1 | h1
    · exact hkeep i (Or.inl (h.unverified p i h1))
    · exact hkeep i (Or.inr h1)
  have hS4 : S4.stored = S2.stored ∧ S4.holes = Y.holes ∧ S4.unverified = S2.unverified ∧ S4.behind = s.behind := by
    refine ⟨?_, ?_, ?_, ?_⟩ <;> simp [S4, Y, S2, X1, storePageX]
  have hunvS4 : ∀ i ∈ S4.unverified, i ∈ S4.stored := fun i hu => by
    rw [hS4.2.2.1] at hu; rw [hS4.1]; exact hunvS2 i hu
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hsnY : Y.raised.synced = none → s.synced = none := by
    intro hY
    have hY' : X1.raised.synced = none := raised_synced_none (s := Y) hY
    exact raised_synced_none (s := X1) hY'
  have hsn : S4.raised.synced = none → s.synced = none := by
    intro h4
    have h4' := raised_synced_none h4
    refine hsnY ?_
    simp only [S4] at h4'
    unfold HistoryWorld.fillToTopMain at h4'
    split at h4'
    · unfold HStore.raiseTo at h4'
      cases ht : listMax page with
      | none => rw [ht] at h4'; exact h4'
      | some t => rw [ht] at h4'; simp at h4'
    · exact h4'
  have hpageN : ∀ j ∈ page, j < w.nextId := fun j hj => Nat.lt_of_lt_of_le (hpageS j hj).2 st.next
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, hS4.2.2.2]; exact h.sorted p)
    (fun b hb => ?_) ?_ (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsent, hnext]; exact h.sent)
    (fun q hq => by rw [hans] at hq; exact h.recNewest q (List.mem_filter.mp hq).1)
    (fun q hq hgq i hi'' hle => ?_) (fun q hq hrc hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = p
    · left
      refine ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) ?_ hunvS4⟩
      have hokS := h.chat c' hc'
      rw [hdp] at hokS
      have hcs : c'.server = w.serverIds p := by rw [← hdp]; exact (serverIds_of_mem hi.nodup hc').symm
      have hrc : w.reconciles p = c'.reconciles := by
        rw [← hdp]; simp [HistoryWorld.reconciles, chat?_of_mem hi.nodup hc']
      have hcrec : c'.reconciles = false := by rw [← hrc]; exact hrec
      have hmY : ∀ i ∈ c'.server, ¬ Y.hole i → i ∉ Y.unverified → i ∉ Y.behind → i ∈ Y.stored := by
        intro i hsv h1 h2 h3
        have := hm c' hc'0 i
        rw [hst, hdp] at this
        simp only [ite_true, HStore.hole, raised_holes, raised_unverified, raised_behind, raised_stored] at this
        rw [hS4.2.1, hS4.2.2.1, hS4.2.2.2, hS4.1] at this
        refine (this h1 h2 (by rw [← hS2b]; exact h3) fun hcl => ?_).mp hsv
        rw [hclw] at hcl
        exact (hi.clearedOff _ hcl).1 (by rw [← hcs]; exact hsv)
      -- A: the page stored and unverified, then its raise
      have hA : ChatOk c' X1u (fun i => (p, i) ∈ w.cleared) := ChatOk.pageStoredStale hokS hpageS (fun i h1 hs => hidsP i h1 (hcs ▸ hs))
        (fun i hs hlt h1 h2 => hwin i (hcs ▸ hs) hlt h1 h2) hJ1 (fun _ i hi' => ⟨hlow hrec i hi', (hjust i hi').2⟩)
        (by rw [← reconciles_of_mem hi.nodup hc', hdp]; exact hrec)
      have hA' : ChatOk c' S2 (fun i => (p, i) ∈ w.cleared) := by
        rw [← hS2eq]
        refine hA.raised (fun i hu => ?_)
        · rcases List.mem_append.mp hu with hu | hu
          · exact (hX1s i).mpr (Or.inl (h.unverified p i hu))
          · exact (hX1s i).mpr (Or.inr hu)
      -- C: the close, over ids that existed at the answer
      have hC : ChatOk c' Y (fun i => (p, i) ∈ w.cleared) := by
        refine hA'.closeSkip (next := r.next) (fun i hs h1 h2 hns => ?_) (h.recNewest r hrm) st.ids
          (hnoGhost := fun hr => by
            have h1 : c'.reconciles = false := by rw [← reconciles_of_mem hi.nodup hc', hdp]; exact hrec
            rw [hr] at h1; cases h1)
        have hsP : i ∈ w.serverIds p := hcs ▸ hs
        rcases hwin i hsP (by omega) (by omega) (by omega) with h' | h'
        · exact absurd (hkeep i (Or.inr (hidsP i h' hsP))) hns
        · exact absurd (hkeep i (Or.inl h')) hns
      have hunvY : ∀ i ∈ Y.unverified, i ∈ Y.stored := hunvS2
      have hD : ChatOk c' Y.raised _ := hC.raised hunvY
      -- E: the fill-to-top raise to the page
      rw [hclw]; show ChatOk c' (w.fillToTopMain r page Y.raised) (fun i => (p, i) ∈ w.cleared)
      unfold HistoryWorld.fillToTopMain
      split
      · rename_i hcond
        simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq] at hcond
        obtain ⟨_, htop⟩ := hcond
        refine hD.raiseTo (fun i hs hh hu hb' => ?_) (by simpa using hunvY) (fun j hj => ?_)
          (fun _ i hs hns => ?_) (fun hsy t ht i hs hti => ?_)
        · have := hmY i hs (by simpa [HStore.hole] using hh) (by simpa using hu) (by simpa using hb')
          simpa using this
        · rw [raised_stored]; exact hkeep j (Or.inr hj)
        · rw [raised_stored] at hs; rw [raised_unverified]
          rcases (hS2s i).mp hs with hs1 | hs1
          · have := hi.ghosts c' hc' hcrec i (by rw [hdp]; exact hs1) hns
            rw [hdp] at this
            exact (hS2u i).mpr (Or.inl this)
          · exact (hS2u i).mpr (Or.inr hs1)
        · rw [raised_stored, raised_behind]
          have htp := listMax_mem ht
          have hct := hlow hrec t (hpageS t htp).1
          have hsP : i ∈ w.serverIds p := hcs ▸ hs
          have hitop := hokS.top i hs
          by_cases hin : i < r.next
          · rcases hwin i hsP hin (by omega) (by omega) with h' | h'
            · exact absurd (listMax_ge ht i (hidsP i h' hsP)) (by omega)
            · exact Or.inl (hkeep i (Or.inl h'))
          · have hsn0 : s.synced = none := hsnY hsy
            rcases h.afterNone r hrm (by rw [hp]; exact hrec) (by rw [hp]; exact hsn0) i (by rw [hp]; exact hsP) (by omega) with h' | h'
            · rw [hp] at h'; exact Or.inl (hkeep i (Or.inl h'))
            · rw [hp] at h'; exact Or.inr (show i ∈ S2.behind by rw [hS2b]; exact h')
      · exact hD
    · right; exact ⟨hdp, hc'⟩
  · rw [raised_behind, hS4.2.2.2] at hb
    exact ⟨by rw [hnext]; exact (h.bound p b hb).1, (h.bound p b hb).2⟩
  · rw [hnext]
    have hS2lt : ∀ j ∈ S2.stored, j < w.nextId := fun j hj => by
      rcases (hS2s j).mp hj with hj | hj
      · exact hi.storedFresh p j hj
      · exact hpageN j hj
    have hX1a : X1.raised.anchor < w.nextId := raised_anchor_lt (h.synced p) (fun j hj => by
      rcases (hX1s j).mp hj with hj | hj
      · exact hi.storedFresh p j hj
      · exact hpageN j hj)
    have hYa : Y.raised.anchor < w.nextId := raised_anchor_lt hX1a hS2lt
    have hS4a : S4.anchor < w.nextId := by
      simp only [S4]
      unfold HistoryWorld.fillToTopMain
      split
      · unfold HStore.raiseTo
        cases ht : listMax page with
        | none => exact hYa
        | some t =>
          have := hpageN t (listMax_mem ht)
          show max Y.raised.anchor t < w.nextId
          omega
      · exact hYa
    exact raised_anchor_lt hS4a (fun j hj => by rw [hS4.1] at hj; exact hS2lt j hj)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvS4 i hu
  · rw [hans] at hq; rw [hgaps] at hgq
    obtain ⟨hqm, _⟩ := List.mem_filter.mp hq
    rw [hsv] at hi''
    rw [hst]
    by_cases hq' : q.entry.key.peer = p
    · simp only [hq', ite_true, raised_stored, raised_behind]
      rw [hS4.1, hS4.2.2.2]
      rw [hq'] at hi''
      rcases h.after q hqm hgq i (by rw [hq']; exact hi'') hle with h' | h'
      · rw [hq'] at h'; exact Or.inl (hkeep i (Or.inl h'))
      · rw [hq'] at h'; exact Or.inr h'
    · simp only [hq', ite_false]; exact h.after q hqm hgq i hi'' hle
  · rw [hans] at hq
    obtain ⟨hqm, _⟩ := List.mem_filter.mp hq
    rw [hsv] at hi''
    rw [hst] at hsy ⊢
    by_cases hq' : q.entry.key.peer = p
    · simp only [hq', ite_true, raised_stored, raised_behind] at hsy ⊢
      rw [hS4.1, hS4.2.2.2]
      rw [hq'] at hi''
      rcases h.afterNone q hqm ((reconciles_congr hchats _).symm.trans hrc) (by rw [hq']; exact hsn hsy) i (by rw [hq']; exact hi'') hle with h' | h'
      · rw [hq'] at h'; exact Or.inl (hkeep i (Or.inl h'))
      · rw [hq'] at h'; exact Or.inr h'
    · simp only [hq', ite_false] at hsy ⊢; exact h.afterNone q hqm ((reconciles_congr hchats _).symm.trans hrc) hsy i hi'' hle

/-- A main fill's re-holes in a confirming chat leave the anchor its commit raised (the commit's store is raised, and
holes added only lower the raise's target), and add holes only; a chat that does not confirm re-holes nothing. -/
theorem fillToTopMain_rehole_wider (w : HistoryWorld) (r : PageRec) (page : List Nat) (C : HStore) (sp : Space)
    (J cl : Nat × Nat) (hC : C.raised.synced = C.synced) :
    MainWider (w.fillToTopMain r page (C.reholeAfter sp (!w.reconciles r.entry.key.peer) J cl [])).raised
      (w.fillToTopMain r page C).raised := by
  cases hrc : w.reconciles r.entry.key.peer
  · exact MainWider.ofMainEq (MainEq.refl _)
  · simp only [HistoryWorld.fillToTopMain, hrc, Bool.not_true, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
    refine ⟨by simp, by simp, ?_, by simp, fun i h => ?_⟩
    · rw [raised_synced_of_wider hC (reholeAfter_stored _ _ _ _ _ _) (reholeAfter_synced _ _ _ _ _ _)
        (fun i h => reholeAfter_hole _ _ _ _ _ _ i h), reholeAfter_synced, hC]
    · simp only [HStore.hole, raised_holes] at h ⊢
      exact reholeAfter_hole _ _ _ _ _ _ i h

/-- A page sent under the current gaps, written under the host's guard (`closeOk`): its page stored with its own-space
hole, the gone deleted, the close skipping I-2's window, the fill-to-top raise to its page, the derived anchor. -/
theorem AnchorOk.commitFresh {w w' : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {r : PageRec}
    (hrm : r ∈ w.answered) (hgap : r.gaps = w.gaps) {closed : Nat × Nat} (hok : w.closeOk r closed = true) (hsp : r.entry.sp = Space.main)
    (hm : HMatch w')
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hsent : w'.sentNewest = w.sentNewest)
    (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered.filter (·.token != r.token))
    (hstores : w'.stores = (w.writeStore r.entry.key.peer (w.fillToTopMain r
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (commitStore (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.gone.getD []) r.ids closed r.newest))).stores)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  have okK := hi.records r hrm hgap
  have st := hi.stale r hrm
  have hco := hok
  simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hco
  obtain ⟨⟨⟨⟨⟨⟨⟨hsafe, hb⟩, hJ1⟩, hJ2⟩, _⟩, hcl⟩, hfp⟩, _⟩ := hco
  have hlow : w.reconciles r.entry.key.peer = false → ∀ i ∈ r.ids, closed.1 ≤ i := fun hr i hi' => by
    simp only [HistoryWorld.fromPage, hr, Bool.false_or, List.all_eq_true, decide_eq_true_eq] at hfp
    exact hfp i hi'
  generalize hp : r.entry.key.peer = p at hstores hlow
  generalize hG : r.gone.getD [] = G at hstores
  let s := w.store p
  let page := r.ids.filter fun i => !w.deleted.contains (p, i)
  let X1 := storePageX s page closed
  let S2 : HStore := { X1.raised with stored := X1.raised.stored.filter (fun i => !G.contains i), unverified := X1.raised.unverified.filter (fun i => !G.contains i) }
  let Y : HStore := { S2 with holes := closeSkipping S2.holes closed (keptBelowNewer S2 r.ids closed r.newest) }
  let S4 := w.fillToTopMain r page Y.raised
  have hcommit : commitStore s page G r.ids closed r.newest = Y.raised := rfl
  have hst : ∀ q, w'.store q = if q = p then S4.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore p S4.raised).stores := hstores
    have : w'.store q = (w.setStore p S4.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  -- the record's facts, on the chat's ids
  have hsrvP : ∀ i ∈ w.serverIds p, (p, i) ∉ w.deleted := fun i hs hd => (hi.deletedOff p i hd).1 hs
  have hpageF : ∀ j ∈ page, j < w.nextId := fun j hj =>
    Nat.lt_of_lt_of_le (st.ids j (List.mem_filter.mp hj).1) st.next
  have hpageS : (w.chat? p).isSome = true → ∀ j ∈ page, j ∈ w.serverIds p ∧ j ∈ r.ids ∧ j < r.next := fun hk j hj => by
    have okR := okK (by rw [hp]; exact hk)
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hj
    refine ⟨?_, h1, st.ids j h1⟩
    rcases okR.ids j h1 with h' | h'
    · rw [← hp]; exact h'
    · rw [hp] at h'; simp [h'] at h2
  have hidsP : ∀ i ∈ r.ids, i ∈ w.serverIds p → i ∈ page := fun i h1 hs =>
    List.mem_filter.mpr ⟨h1, by simpa using hsrvP i hs⟩
  have hwin : ∀ i ∈ w.serverIds p, i < r.next → r.justified.1 ≤ i → i ≤ r.justified.2 → i ∈ r.ids ∨ i ∈ s.stored :=
    fun i hs hlt h1 h2 => by
      have := st.window hsafe hb i (by rw [hp]; exact hs) (by rw [hsp]; exact spacesOf_main w i) hlt (by simp [inRange]; omega)
      rw [hp] at this; exact this
  have hjust : ∀ i ∈ r.ids, r.justified.1 ≤ i ∧ i ≤ r.justified.2 := fun i hi' => by
    have := st.inJust hsafe hb i hi'
    simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at this
    exact this
  have hgone : ∀ i ∈ w.serverIds p, i ∉ G := fun i hs hg' => by
    have okR := okK (by rw [hp]; cases hk : w.chat? p <;> simp_all [HistoryWorld.serverIds])
    cases hg : r.gone with
    | none => rw [hg] at hG; simp only [Option.getD_none] at hG; subst hG; cases hg'
    | some g =>
      rw [hg] at hG; simp only [Option.getD_some] at hG; subst hG
      exact (okR.gone g hg i hg').1 (by rw [hp]; exact hs)
  -- the stores' ids
  have hX1s := storePageX_stored s page closed
  have hS2s : ∀ i, i ∈ S2.stored ↔ (i ∈ s.stored ∨ i ∈ page) ∧ i ∉ G := fun i => by
    simp only [S2, List.mem_filter, raised_stored, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
    rw [hX1s]
  have hkeep : ∀ i ∈ w.serverIds p, i ∈ s.stored ∨ i ∈ page → i ∈ S2.stored := fun i hs h' =>
    (hS2s i).mpr ⟨h', hgone i hs⟩
  have hYs : Y.stored = S2.stored := rfl
  have hS2u : ∀ i, i ∈ S2.unverified ↔ i ∈ s.unverified ∧ i ∉ G := fun i => by
    simp [S2, X1, storePageX, List.mem_filter]
  have hS2b : S2.behind = s.behind := by simp [S2, X1, storePageX]
  have hunvS2 : ∀ i ∈ S2.unverified, i ∈ S2.stored := fun i hu => by
    obtain ⟨h1, h2⟩ := (hS2u i).mp hu
    exact (hS2s i).mpr ⟨Or.inl (h.unverified p i h1), h2⟩
  have hS4 : S4.stored = S2.stored ∧ S4.holes = Y.holes ∧ S4.unverified = S2.unverified ∧ S4.behind = s.behind := by
    refine ⟨?_, ?_, ?_, ?_⟩ <;> simp [S4, Y, S2, X1, storePageX]
  have hunvS4 : ∀ i ∈ S4.unverified, i ∈ S4.stored := fun i hu => by
    rw [hS4.2.2.1] at hu; rw [hS4.1]; exact hunvS2 i hu
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hsn : S4.raised.synced = none → s.synced = none := by
    intro h4
    have h4' := raised_synced_none h4
    have hY : Y.raised.synced = none := by
      simp only [S4] at h4'
      unfold HistoryWorld.fillToTopMain at h4'
      split at h4'
      · unfold HStore.raiseTo at h4'
        cases ht : listMax page with
        | none => rw [ht] at h4'; exact h4'
        | some t => rw [ht] at h4'; simp at h4'
      · exact h4'
    have hY' : X1.raised.synced = none := raised_synced_none (s := Y) hY
    exact raised_synced_none (s := X1) hY'
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, hS4.2.2.2]; exact h.sorted p)
    (fun b hb => ?_) ?_ (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsent, hnext]; exact h.sent)
    (fun q hq => by rw [hans] at hq; exact h.recNewest q (List.mem_filter.mp hq).1)
    (fun q hq hgq i hi'' hle => ?_) (fun q hq hrc hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = p
    · have hkp : (w.chat? p).isSome = true := by rw [← hdp, chat?_of_mem hi.nodup hc']; rfl
      have hpageS := hpageS hkp
      have okR := okK (by rw [hp]; exact hkp)
      left
      refine ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) ?_ hunvS4⟩
      have hokS := h.chat c' hc'
      rw [hdp] at hokS
      have hcs : c'.server = w.serverIds p := by rw [← hdp]; exact (serverIds_of_mem hi.nodup hc').symm
      have hrc : w.reconciles p = c'.reconciles := by
        rw [← hdp]; simp [HistoryWorld.reconciles, chat?_of_mem hi.nodup hc']
      -- the agreement after the commit, on the close's store
      have hmY : ∀ i ∈ c'.server, ¬ Y.hole i → i ∉ Y.unverified → i ∉ Y.behind → i ∈ Y.stored := by
        intro i hsv h1 h2 h3
        have := hm c' hc'0 i
        rw [hst, hdp] at this
        simp only [ite_true, HStore.hole, raised_holes, raised_unverified, raised_behind, raised_stored] at this
        rw [hS4.2.1, hS4.2.2.1, hS4.2.2.2, hS4.1] at this
        refine (this h1 h2 (by rw [← hS2b]; exact h3) fun hcl => ?_).mp hsv
        rw [hclw] at hcl
        exact (hi.clearedOff _ hcl).1 (by rw [← hcs]; exact hsv)
      -- A: the page stored, then its raise
      have hA : ChatOk c' X1 (fun i => (p, i) ∈ w.cleared) := by
        refine ChatOk.pageStored hokS (fun j hj => ?_) (fun i h1 hs => hidsP i h1 (hcs ▸ hs))
          (fun i hs hlt h1 h2 => hwin i (hcs ▸ hs) hlt h1 h2) hJ1 hjust
        obtain ⟨a1, a2, a3⟩ := hpageS j hj
        exact ⟨hcs ▸ a1, a2, a3⟩
      have hA' : ChatOk c' X1.raised (fun i => (p, i) ∈ w.cleared) := by
        exact hA.raised (fun i hu => (hX1s i).mpr (Or.inl (h.unverified p i hu)))
      -- B: the gone deleted
      have hB : ChatOk c' S2 (fun i => (p, i) ∈ w.cleared) := hA'.dropIds (fun i hg hs => hgone i (hcs ▸ hs) hg)
      -- C: the close
      have hC : ChatOk c' Y (fun i => (p, i) ∈ w.cleared) := by
        refine hB.closeSkip (next := r.next) (fun i hs h1 h2 hns => ?_) (h.recNewest r hrm) st.ids
          (hnoGhost := fun hr i hi' hns => by
            obtain ⟨hsp', hng⟩ := (hS2s i).mp hi'
            rcases hsp' with hs0 | hpg
            · by_cases hu0 : i ∈ s.unverified
              · exact Or.inr ((hS2u i).mpr ⟨hu0, hng⟩)
              · refine Or.inl fun hin => hng ?_
                have hrw : w.reconciles r.entry.key.peer = true := by
                  rw [hp, ← hdp, reconciles_of_mem hi.nodup hc']; exact hr
                have := closeOk_noGhost hi hrm hgap hok hsp hrw (by rw [hp]; exact hs0)
                  (by rw [hp]; exact fun h' => hns (by rw [hcs]; exact h')) (by rw [hp]; exact hu0) hin.1 hin.2
                rw [hG] at this; exact this
            · exact absurd (by rw [hcs]; exact (hpageS i hpg).1) hns)
        have hsP : i ∈ w.serverIds p := hcs ▸ hs
        have hnl : r.next ≤ i := by
          refine Nat.le_of_not_lt fun hlt => hns ?_
          rcases hwin i hsP hlt (by omega) (by omega) with h' | h'
          · exact hkeep i hsP (Or.inr (hidsP i h' hsP))
          · exact hkeep i hsP (Or.inl h')
        refine ⟨hnl, ?_⟩
        rcases h.after r hrm hgap i (by rw [hp]; exact hsP) hnl with h' | h'
        · rw [hp] at h'; exact absurd (hkeep i hsP (Or.inl h')) hns
        · rw [hp] at h'; rw [hS2b]; exact h'
      have hunvY : ∀ i ∈ Y.unverified, i ∈ Y.stored := hunvS2
      -- D: the close's raise
      have hD : ChatOk c' Y.raised _ := hC.raised hunvY
      -- E: the fill-to-top raise to the page
      rw [hclw]; show ChatOk c' (w.fillToTopMain r page Y.raised) (fun i => (p, i) ∈ w.cleared)
      unfold HistoryWorld.fillToTopMain
      split
      · rename_i hcond
        simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq] at hcond
        obtain ⟨hrec, htop⟩ := hcond
        rw [hp] at hrec
        have hcrec : c'.reconciles = false := by rw [← hrc]; exact hrec
        refine hD.raiseTo (fun i hs hh hu hb' => ?_) (by simpa using hunvY) (fun j hj => ?_)
          (fun _ i hs hns => ?_) (fun _ t ht i hs hti => ?_)
        · have := hmY i hs (by simpa [HStore.hole] using hh) (by simpa using hu) (by simpa using hb')
          simpa using this
        · rw [raised_stored]; exact hkeep j (hpageS j hj).1 (Or.inr hj)
        · rw [raised_stored] at hs; rw [raised_unverified]
          obtain ⟨hs1, hs2⟩ := (hS2s i).mp hs
          rcases hs1 with hs1 | hs1
          · have := hi.ghosts c' hc' hcrec i (by rw [hdp]; exact hs1) hns
            rw [hdp] at this
            exact (hS2u i).mpr ⟨this, hs2⟩
          · exact absurd (hcs ▸ (hpageS i hs1).1) hns
        · rw [raised_stored, raised_behind]
          have htp := listMax_mem ht
          have hct := hlow hrec t (hpageS t htp).2.1
          have hsP : i ∈ w.serverIds p := hcs ▸ hs
          have hitop := hokS.top i hs
          have hw := okR.window hsafe hb i (by rw [hp]; exact hsP) (by rw [hsp]; exact spacesOf_main w i)
            (by simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]; constructor <;> omega)
          rw [hp] at hw
          rcases hw with h' | h' | h'
          · exact absurd (listMax_ge ht i (hidsP i h' hsP)) (by omega)
          · exact Or.inl (hkeep i hsP (Or.inl h'))
          · exact Or.inr (show i ∈ S2.behind by rw [hS2b]; exact h')
      · exact hD
    · right; exact ⟨hdp, hc'⟩
  · rw [raised_behind, hS4.2.2.2] at hb
    exact ⟨by rw [hnext]; exact (h.bound p b hb).1, (h.bound p b hb).2⟩
  · rw [hnext]
    have hS2lt : ∀ j ∈ S2.stored, j < w.nextId := fun j hj => by
      rcases ((hS2s j).mp hj).1 with hj | hj
      · exact hi.storedFresh p j hj
      · exact hpageF j hj
    have hX1a : X1.raised.anchor < w.nextId := raised_anchor_lt (h.synced p) (fun j hj => by
      rcases (hX1s j).mp hj with hj | hj
      · exact hi.storedFresh p j hj
      · exact hpageF j hj)
    have hYa : Y.raised.anchor < w.nextId := raised_anchor_lt hX1a hS2lt
    have hS4a : S4.anchor < w.nextId := by
      simp only [S4]
      unfold HistoryWorld.fillToTopMain
      split
      · unfold HStore.raiseTo
        cases ht : listMax page with
        | none => exact hYa
        | some t =>
          have := hpageF t (listMax_mem ht)
          show max Y.raised.anchor t < w.nextId
          omega
      · exact hYa
    exact raised_anchor_lt hS4a (fun j hj => by rw [hS4.1] at hj; exact hS2lt j hj)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvS4 i hu
  · rw [hans] at hq; rw [hgaps] at hgq
    obtain ⟨hqm, _⟩ := List.mem_filter.mp hq
    rw [hsv] at hi''
    rw [hst]
    by_cases hq' : q.entry.key.peer = p
    · simp only [hq', ite_true, raised_stored, raised_behind]
      rw [hS4.1, hS4.2.2.2]
      rw [hq'] at hi''
      rcases h.after q hqm hgq i (by rw [hq']; exact hi'') hle with h' | h'
      · rw [hq'] at h'; exact Or.inl (hkeep i hi'' (Or.inl h'))
      · rw [hq'] at h'; exact Or.inr h'
    · simp only [hq', ite_false]; exact h.after q hqm hgq i hi'' hle
  · rw [hans] at hq
    obtain ⟨hqm, _⟩ := List.mem_filter.mp hq
    rw [hsv] at hi''
    rw [hst] at hsy ⊢
    by_cases hq' : q.entry.key.peer = p
    · simp only [hq', ite_true, raised_stored, raised_behind] at hsy ⊢
      rw [hS4.1, hS4.2.2.2]
      rw [hq'] at hi''
      rcases h.afterNone q hqm ((reconciles_congr hchats _).symm.trans hrc) (by rw [hq']; exact hsn hsy) i (by rw [hq']; exact hi'') hle with h' | h'
      · rw [hq'] at h'; exact Or.inl (hkeep i hi'' (Or.inl h'))
      · rw [hq'] at h'; exact Or.inr h'
    · simp only [hq', ite_false] at hsy ⊢; exact h.afterNone q hqm ((reconciles_congr hchats _).symm.trans hrc) hsy i hi'' hle

/-- Every effect the host performs keeps `AnchorOk`. -/
theorem HMatch.mainEq {W W' : HistoryWorld} (h : HMatch W) (hc : W'.chats = W.chats)
    (hq : ∀ q, MainEq (W'.store q) (W.store q))
    (hclw : W'.cleared = W.cleared := by first | rfl | assumption | simp) : HMatch W' := fun c hcm i h1 h2 h3 h4 => by
  rw [hc] at hcm
  rw [(hq _).stored]
  exact h c hcm i (fun hh => h1 (((hq _).hole i).mpr hh)) (by rw [← (hq _).unverified]; exact h2)
    (by rw [← (hq _).behind]; exact h3) (by rwa [hclw] at h4)

theorem setStore_mainEq (w : HistoryWorld) (p : Nat) {s s' : HStore} (hme : MainEq s' s) (q : Nat) :
    MainEq ((w.setStore p s').store q) ((w.setStore p s).store q) := by
  rw [store_setStore, store_setStore]; by_cases h : q = p
  · simp only [h, ite_true]; exact hme
  · simp only [h, ite_false]; exact MainEq.refl _

/-- The anchor facts of a world whose store is alike in the main history to Task 2's: Task 2's lemma over the world
with Task 2's store, its agreement carried from the world's. -/
theorem AnchorOk.viaMain {w W' : HistoryWorld} {p : Nat} {s s' : HStore}
    (hW' : W'.stores = (w.setStore p s').stores) (hme : MainEq s' s) (hm' : HMatch W')
    (k : HMatch { W' with stores := (w.setStore p s).stores } → AnchorOk { W' with stores := (w.setStore p s).stores })
    (hmk : ∀ e ∈ s'.marks, e ∈ s.marks ∨ e.2 < W'.nextId := by intro e he; left; simpa using he) :
    AnchorOk W' :=
  AnchorOk.mainEqAt (k (hm'.mainEq rfl (fun q => by
    rw [show W'.store q = (w.setStore p s').store q from by simp [HistoryWorld.store, hW']]
    exact setStore_mainEq w p hme.symm q))) hW' hme hmk

/-! A thread's or a tag's fill in the anchor facts (Task 3): its page's new ids, the server's, stored in the main history
with R2's hole below each, the derived anchor, then the commit's own deletions or unverified ids, then the anchor again. -/

theorem ChatOk.storeFresh {c : HChat} {s Z : HStore} {F U : List Nat} (hok : ChatOk c s cl)
    (hF : ∀ i ∈ F, i ∈ c.server ∨ i ∈ U) (hZs : ∀ i, i ∈ Z.stored ↔ i ∈ s.stored ∨ i ∈ F)
    (hZu : Z.unverified = s.unverified ++ U) (hZb : Z.behind = s.behind)
    (hZy : Z.synced = s.synced) (hZh : ∀ i, s.hole i → Z.hole i)
    (hR2 : ∀ M ∈ F, ∀ i, s.anchor + 1 ≤ i → i ≤ M - 1 → Z.hole i) (hUc : c.reconciles = true → U = []) :
    ChatOk c Z cl := by
  have han : Z.anchor = s.anchor := by simp [HStore.anchor, hZy]
  refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
           confGhosts := fun hr i hi hns hx => by
             rcases (hZs i).mp hi with hs | hf
             · have hg := hok.confGhosts hr i hs hns (excuse_of hx (by xcl) (fun hb => by bh))
               refine ⟨hg.1.imp (hZh i) (fun hu => by rw [hZu]; exact List.mem_append_left _ hu), fun hsn b hb => ?_⟩
               exact hg.2 (by rw [← hZy]; exact hsn) b (by rw [← hZb]; exact hb)
             · rcases hF i hf with h' | h'
               · exact absurd h' hns
               · exact absurd h' (by rw [hUc hr]; simp),
           top := hok.top }
  · intro i hi hle; rw [han] at hle
    rcases hok.r1 i hi hle with h | h
    · exact Or.inl ((hZs i).mpr (Or.inl h))
    · exact Or.inr (hZh i h)
  · intro a ha i hi hlt; rw [hZy] at ha; rw [hZb]
    rcases hok.above a ha i hi hlt with h | h
    · exact Or.inl ((hZs i).mpr (Or.inl h))
    · exact Or.inr h
  · intro b hb hbs; rw [hZb] at hb
    rcases hok.owed b hb hbs with h | h | h
    · exact Or.inl ((hZs b).mpr (Or.inl h))
    · exact Or.inr (Or.inl (hZh b h))
    · by_cases hbF : b ∈ F
      · exact Or.inl ((hZs b).mpr (Or.inr hbF))
      by_cases hex : ∃ M ∈ F, b < M
      · obtain ⟨M, hM, hbM⟩ := hex
        by_cases hba : b ≤ s.anchor
        · rcases hok.r1 b hbs hba with h' | h'
          · exact Or.inl ((hZs b).mpr (Or.inl h'))
          · exact Or.inr (Or.inl (hZh b h'))
        · exact Or.inr (Or.inl (hR2 M hM b (by omega) (by omega)))
      · refine Or.inr (Or.inr fun j hj => ?_)
        rcases (hZs j).mp hj with hj | hj
        · exact h j hj
        · have h1 : ¬ b < j := fun hl => hex ⟨j, hj, hl⟩
          have h2 : j ≠ b := fun he => hbF (he ▸ hj)
          omega
  · intro b hb i hi hlt; rw [hZb] at hb ⊢
    rcases hok.aboveOwed b hb i hi hlt with h | h
    · exact Or.inl ((hZs i).mpr (Or.inl h))
    · exact Or.inr h
  · intro a ha has hab; rw [hZy] at ha; rw [hZb] at hab
    exact (hZs a).mpr (Or.inl (hok.anchorTop a ha has hab))
  · intro a ha i hi hns; rw [hZy] at ha; rw [hZu]
    rcases (hZs i).mp hi with hi | hi
    · exact (hok.ghosts a ha i hi hns).imp (List.mem_append_left _) id
    · rcases hF i hi with h | h
      · exact absurd h hns
      · exact Or.inl (List.mem_append_right _ h)

theorem ChatOk.addUnverified {c : HChat} {S : HStore} (hok : ChatOk c S cl) (U : List Nat) :
    ChatOk c (S.addUnverified U) cl where
  r1 := hok.r1
  above := hok.above
  owed := hok.owed
  aboveOwed := hok.aboveOwed
  anchorTop := hok.anchorTop
  ghosts := fun a ha i hi hns => (hok.ghosts a ha i hi hns).imp (fun h => List.mem_append_left _ h) id
  confGhosts := fun hr i hi hns hx =>
    ⟨(hok.confGhosts hr i hi hns hx).1.imp id (fun h => List.mem_append_left _ h), (hok.confGhosts hr i hi hns hx).2⟩
  top := hok.top

/-- A thread's or a tag's page stored, before the derived anchor: its main history alike to the store with the page's new
ids added and the holes `fillOthers` writes. -/
theorem storePageIn_other_eq (s : HStore) (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main) (page : List Nat)
    (closed : Nat × Nat) : ∃ L, s.storePageIn m sp page closed =
      ((({ s with stored := s.stored ++ page.filter fun i => !s.stored.contains i } : HStore).fillOthers m sp
        (page.filter fun i => !s.stored.contains i) s.anchor closed).withHolesIn sp L).raised :=
  ⟨_, by unfold HStore.storePageIn; rw [if_neg hsp]⟩

theorem ChatOk.storePageOther {c : HChat} {s : HStore} {m : Nat → List Space} {sp : Space} (hsp : sp ≠ Space.main)
    {page : List Nat} {closed : Nat × Nat} {U : List Nat} (hok : ChatOk c s cl)
    (hunv : ∀ i ∈ s.unverified, i ∈ s.stored) (hpage : ∀ i ∈ page, i ∈ c.server ∨ i ∈ U) (hU : ∀ i ∈ U, i ∈ page)
    (hm : ∀ i, Space.main ∈ m i) (hUc : c.reconciles = true → U = []) :
    ChatOk c ((s.storePageIn m sp page closed).addUnverified U) cl := by
  obtain ⟨L, hY⟩ := storePageIn_other_eq s m hsp page closed
  rw [hY]
  have hcomm : ∀ (T : HStore), T.raised.addUnverified U = (T.addUnverified U).raised := fun T => by
    have h1 : (T.addUnverified U).raised = { T.raised with unverified := T.unverified ++ U } :=
      raised_withUnverified T (T.unverified ++ U)
    rw [h1]; unfold HStore.addUnverified; rw [raised_unverified]
  rw [hcomm]
  generalize hF : page.filter (fun i => !s.stored.contains i) = F
  have hFs : ∀ i ∈ F, i ∈ page := fun i hi => by rw [← hF] at hi; exact (List.mem_filter.mp hi).1
  have hpF : ∀ i ∈ page, i ∈ s.stored ∨ i ∈ F := fun i hi => by
    by_cases hs : i ∈ s.stored
    · exact Or.inl hs
    · exact Or.inr (by rw [← hF]; exact List.mem_filter.mpr ⟨hi, by simpa using hs⟩)
  let Z0 := ({ s with stored := s.stored ++ F } : HStore).fillOthers m sp F s.anchor closed
  have hZs : ∀ i, i ∈ (Z0.addUnverified U).stored ↔ i ∈ s.stored ∨ i ∈ F := fun i => by
    simp only [Z0, HStore.addUnverified, fillOthers_stored, List.mem_append]
  have hZu : (Z0.addUnverified U).unverified = s.unverified ++ U := by
    simp only [Z0, HStore.addUnverified, fillOthers_unverified]
  have hZb : (Z0.addUnverified U).behind = s.behind := by simp only [Z0, HStore.addUnverified, fillOthers_behind]
  have hZy : (Z0.addUnverified U).synced = s.synced := by simp only [Z0, HStore.addUnverified, fillOthers_synced]
  have hZh : ∀ i, s.hole i → (Z0.addUnverified U).hole i := fun i h => by
    have := fillOthers_hole ({ s with stored := s.stored ++ F } : HStore) m sp F s.anchor closed i
      (Or.inl (by simpa [HStore.hole] using h))
    simpa [Z0, HStore.hole, HStore.addUnverified] using this
  have hR2 : ∀ M ∈ F, ∀ i, s.anchor + 1 ≤ i → i ≤ M - 1 → (Z0.addUnverified U).hole i := fun M hM i h1 h2 => by
    have := fillOthers_hole ({ s with stored := s.stored ++ F } : HStore) m sp F s.anchor closed i
      (Or.inr ⟨hsp, M, hM, hm M, h1, h2⟩)
    simpa [Z0, HStore.hole, HStore.addUnverified] using this
  have hZ : ChatOk c (Z0.addUnverified U) _ :=
    hok.storeFresh (fun i hi => hpage i (hFs i hi)) hZs hZu hZb hZy hZh hR2 hUc
  have hme : MainEq ((Z0.withHolesIn sp L).addUnverified U) (Z0.addUnverified U) := by
    have h0 := withHolesIn_mainEq Z0 hsp L
    exact ⟨h0.stored, h0.holes, by simp only [HStore.addUnverified, h0.unverified], h0.synced, h0.behind⟩
  refine (hZ.mainEq hme).raised (fun i hu => ?_)
  · rw [hme.unverified, hZu] at hu; rw [hme.stored, hZs]
    rcases List.mem_append.mp hu with hu | hu
    · exact Or.inl (hunv i hu)
    · exact hpF i (hU i hu)

theorem storePageIn_other_synced (s : HStore) (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main)
    (page : List Nat) (closed : Nat × Nat) (h : (s.storePageIn m sp page closed).synced = none) : s.synced = none := by
  obtain ⟨L, hY⟩ := storePageIn_other_eq s m hsp page closed
  rw [hY] at h
  have := raised_synced_none h
  rwa [withHolesIn_synced, fillOthers_synced] at this

theorem storePageIn_other_anchor_lt (s : HStore) (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main)
    (page : List Nat) (closed : Nat × Nat) {N : Nat} (ha : s.anchor < N)
    (hs : ∀ j ∈ s.stored ++ page.filter (fun i => !s.stored.contains i), j < N) :
    (s.storePageIn m sp page closed).anchor < N := by
  obtain ⟨L, hY⟩ := storePageIn_other_eq s m hsp page closed
  rw [hY]
  refine raised_anchor_lt ?_ (fun j hj => ?_)
  · simpa [HStore.anchor, withHolesIn_synced, fillOthers_synced] using ha
  · rw [withHolesIn_stored, fillOthers_stored] at hj; exact hs j hj

/-- A store written off the main history's close (a thread's or a tag's fill): the anchor facts from its chat's
`ChatOk` before the final derived anchor, the records untouched but dropped. -/
theorem AnchorOk.writeOther {w W' : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {peer : Nat} {X : HStore}
    (hm : HMatch W') (hchats : W'.chats = w.chats) (hnext : W'.nextId = w.nextId)
    (hsentW : W'.sentNewest = w.sentNewest) (hgaps : W'.gaps = w.gaps) (hans : ∀ q ∈ W'.answered, q ∈ w.answered)
    (hstores : W'.stores = (w.setStore peer X.raised).stores)
    (hchat : ∀ c ∈ w.chats, c.peer = peer → ChatOk c X (fun i => (peer, i) ∈ w.cleared))
    (hXb : X.behind = (w.store peer).behind) (hXy : X.synced = none → (w.store peer).synced = none)
    (hXa : X.anchor < w.nextId) (hXst : ∀ j ∈ X.stored, j < w.nextId) (hXu : ∀ i ∈ X.unverified, i ∈ X.stored)
    (hXkeep : ∀ i ∈ w.serverIds peer, i ∈ (w.store peer).stored → i ∈ X.stored)
    (hXm : X.marks = (w.store peer).marks := by simp)
    (hclw : W'.cleared = w.cleared := by first | rfl | assumption | simp) : AnchorOk W' := by
  have hst : ∀ q, W'.store q = if q = peer then X.raised else w.store q := fun q => by
    have : W'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hstores]
    rw [this, store_setStore]
  have hsv : ∀ q, W'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, hXb]; exact h.sorted peer) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsentW, hnext]; exact h.sent)
    (fun r hr => h.recNewest r (hans r hr)) (fun r hr hgr i hi' hle => ?_) (fun r hr hrc hsy i hi' hle => ?_)
    (hmarks := fun e he => Or.inl (by rw [raised_marks, hXm] at he; exact he))
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = peer
    · exact Or.inl ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) (by rw [hclw]; exact hchat c' hc' hdp) hXu⟩
    · exact Or.inr ⟨hdp, hc'⟩
  · rw [raised_behind, hXb] at hb
    exact ⟨by rw [hnext]; exact (h.bound peer b hb).1, (h.bound peer b hb).2⟩
  · rw [hnext]; exact raised_anchor_lt hXa hXst
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hXu i hu
  · rw [hgaps] at hgr; rw [hsv] at hi'
    rw [hst]
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind]
      rw [hp] at hi'
      rcases h.after r (hans r hr) hgr i (by rw [hp]; exact hi') hle with h' | h'
      · exact Or.inl (hXkeep i hi' (by rw [hp] at h'; exact h'))
      · exact Or.inr (by rw [hXb]; rw [hp] at h'; exact h')
    · simp only [hp, ite_false]; exact h.after r (hans r hr) hgr i hi' hle
  · rw [hsv] at hi'
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind] at hsy ⊢
      rw [hp] at hi'
      rcases h.afterNone r (hans r hr) ((reconciles_congr hchats _).symm.trans hrc) (by rw [hp]; exact hXy (raised_synced_none hsy)) i (by rw [hp]; exact hi') hle
        with h' | h'
      · exact Or.inl (hXkeep i hi' (by rw [hp] at h'; exact h'))
      · exact Or.inr (by rw [hXb]; rw [hp] at h'; exact h')
    · simp only [hp, ite_false] at hsy ⊢; exact h.afterNone r (hans r hr) ((reconciles_congr hchats _).symm.trans hrc) hsy i hi' hle

/-- A guarded commit that applies, without re-holes (`HInv.commitApplied` with nothing re-holed), keeps the anchor
facts. -/
theorem AnchorOk.commitPlain {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {r : PageRec} (hrm : r ∈ w.answered)
    (hg' : r.gaps = w.gaps) {closed : Nat × Nat} (hok : w.closeOk r closed = true) (ib : List (History.Input Token)) :
    AnchorOk { w.writeStore r.entry.key.peer (w.fillToTop r (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed r.newest))
      with answered := w.answered.filter (·.token != r.token), inbox := ib } := by
  have hw : HInv { w.writeStore r.entry.key.peer (w.fillToTop r
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed r.newest))
      with answered := w.answered.filter (·.token != r.token), inbox := ib } :=
    hi.commitApplied hrm hg' hok true r.justified [] ib
  by_cases hsp : r.entry.sp = Space.main
  · exact AnchorOk.viaMain rfl
      ((((commitStoreIn_main' _ hsp _ _ _ _ _ _ _).fillToTop w r _).trans (fillToTop_main w hsp _ _)).raised)
      hw.agrees (hmk := fun e he => Or.inr (marks_lt_of hi h hrm (commitStoreIn_marks _ _ _ _ _ _ _ _ _ e (by simpa using he)))) fun hm => AnchorOk.commitFresh hi h hrm hg' hok hsp hm rfl rfl rfl rfl rfl rfl
  · rw [fillToTop_other w hsp] at hw ⊢
    have okK := hi.records r hrm hg'
    have st := hi.stale r hrm
    have hcs : ∀ c ∈ w.chats, c.peer = r.entry.key.peer → c.server = w.serverIds r.entry.key.peer :=
      fun c hc hcp => by rw [← hcp]; exact (serverIds_of_mem hi.nodup hc).symm
    have hokP : ∀ c ∈ w.chats, c.peer = r.entry.key.peer → ChatOk c (w.store r.entry.key.peer) _ :=
      fun c hc hcp => by have := h.chat c hc; rw [hcp] at this; exact this
    obtain ⟨hpS, hpU, hpB, _⟩ := storePageIn_other (w.store r.entry.key.peer) w.spacesOf hsp
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) closed
    have hpage : ∀ i ∈ r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)),
        (w.chat? r.entry.key.peer).isSome = true → i ∈ w.serverIds r.entry.key.peer := fun i hp hk => by
      have okR := okK hk
      obtain ⟨hid, hnd⟩ := List.mem_filter.mp hp
      rcases okR.ids i hid with h2 | h2
      · exact h2
      · simp only [Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hnd
        exact absurd h2 hnd
    have hG : ∀ i ∈ r.gone.getD [], i ∉ w.serverIds r.entry.key.peer := fun i hg2 => by
      cases hgo : r.gone with
      | none => simp [hgo] at hg2
      | some g =>
        rw [hgo] at hg2; intro hs
        have okR := okK (by cases hk : w.chat? r.entry.key.peer <;> simp_all [HistoryWorld.serverIds])
        exact (okR.gone g hgo i hg2).1 hs
    have hfresh : ∀ j ∈ (w.store r.entry.key.peer).stored ++
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)).filter
          (fun i => !(w.store r.entry.key.peer).stored.contains i), j < w.nextId := by
      intro j hj
      rcases List.mem_append.mp hj with hj | hj
      · exact hi.storedFresh _ j hj
      · exact Nat.lt_of_lt_of_le (st.ids j (List.mem_filter.mp (List.mem_filter.mp hj).1).1) st.next
    refine AnchorOk.viaMain rfl ((commitStoreIn_other _ hsp _ _ _ _ _ _ _).raised) hw.agrees
      (hmk := fun e he => Or.inr (marks_lt_of hi h hrm (commitStoreIn_marks _ _ _ _ _ _ _ _ _ e (by simpa using he)))) fun hm =>
      AnchorOk.writeOther hi h hm rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1) rfl
        (fun c hc hcp => ?_) ?_ ?_ ?_ ?_ ?_ ?_
    · have hY := (hokP c hc hcp).storePageOther (U := []) (closed := closed) hsp (h.unverified _)
        (fun i hi' => Or.inl (by rw [hcs c hc hcp]; exact hpage i hi' (by rw [← hcp, chat?_of_mem hi.nodup hc]; rfl))) (fun i hi' => by cases hi')
        (spacesOf_main w) (fun _ => rfl)
      have hY' := hY.mainEq (s := (w.store r.entry.key.peer).storePageIn w.spacesOf r.entry.sp
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) closed)
        ⟨rfl, rfl, by simp [HStore.addUnverified], rfl, rfl⟩
      exact ChatOk.dropIds hY' (fun i hi' => by rw [hcs c hc hcp]; exact hG i hi')
    · simp only [HStore.dropGone]; exact hpB
    · intro hy; exact storePageIn_other_synced _ _ hsp _ _ (by simpa [HStore.dropGone] using hy)
    · simp only [HStore.dropGone]
      exact storePageIn_other_anchor_lt _ _ hsp _ _ (h.synced _) hfresh
    · intro j hj
      simp only [HStore.dropGone, List.mem_filter] at hj
      rw [hpS] at hj; exact hfresh j hj.1
    · intro i hu
      simp only [HStore.dropGone, List.mem_filter] at hu ⊢
      rw [hpU] at hu; rw [hpS]
      exact ⟨List.mem_append_left _ (h.unverified _ i hu.1), hu.2⟩
    · intro i hs hst
      simp only [HStore.dropGone, List.mem_filter]
      rw [hpS]
      exact ⟨List.mem_append_left _ hst, by simpa using fun hg2 => hG i hg2 hs⟩

/-- A commit's re-holes (`reholeAfter`, P4a of the C4b.1 plan) leave its store alike in the main history but for more
holes: a main fill's in a confirming chat keep the anchor its close raised, any other fill's touch no main hole, and a
chat that does not confirm re-holes nothing. -/
theorem commit_rehole_wider (w : HistoryWorld) (r : PageRec) (page : List Nat) (m : Nat → List Space) (s : HStore)
    (gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainWider (w.fillToTop r page ((commitStoreIn m r.entry.sp (!w.reconciles r.entry.key.peer) s page gone answer closed
        n₀).reholeAfter r.entry.sp (!w.reconciles r.entry.key.peer) r.justified closed [])).raised
      (w.fillToTop r page (commitStoreIn m r.entry.sp (!w.reconciles r.entry.key.peer) s page gone answer closed n₀)).raised := by
  by_cases hsp : r.entry.sp = Space.main
  · exact MainWider.mainEqTrans
      ((((commitStoreIn_main' m hsp _ s page gone answer closed n₀).reholeAfter _ _ _ _ _).fillToTop w r page).trans
        (fillToTop_main w hsp _ _)).raised
      (MainWider.transMainEq (fillToTopMain_rehole_wider _ _ _ _ _ _ _ (commitStore_raised_synced _ _ _ _ _ _))
        ((((commitStoreIn_main' m hsp _ s page gone answer closed n₀).fillToTop w r page).trans
          (fillToTop_main w hsp _ _)).raised).symm)
  · exact MainWider.ofMainEq ((MainEq.fillToTop (reholeAfter_mainEq_of_ne _ hsp _ _ _ _) w r page).raised)

theorem AnchorOk.perform {w : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (h : AnchorOk w)
    (e : History.Effect Token) : AnchorOk (w.performEffect e) := by
  have hw := hi.perform e
  have same : ∀ (W : HistoryWorld), W.chats = w.chats → W.nextId = w.nextId → W.stores = w.stores →
      W.sentNewest = w.sentNewest → W.answered = w.answered → W.gaps = w.gaps → W.cleared = w.cleared → AnchorOk W :=
    fun W hc hn hs hsn ha hg hclw => h.keep hc hn hs (by rw [hsn, hn]; exact h.sent)
      (fun q hq => ⟨q, by rw [← ha]; exact hq, rfl, rfl, rfl, rfl⟩) hg
  cases e with
  | send t entry b =>
    refine h.keep rfl rfl rfl (fun q hq => ?_) (fun q hq => ⟨q, hq, rfl, rfl, rfl, rfl⟩) rfl
    simp only [HistoryWorld.performEffect, List.mem_cons] at hq
    rcases hq with rfl | hq
    · exact provenIn_lt hi h _ (h.marks _) _ _
    · exact h.sent q hq
  | startTimer t ms => exact same _ rfl rfl rfl rfl rfl rfl rfl
  | cancel t => exact same _ rfl rfl rfl rfl rfl rfl rfl
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.keep rfl rfl rfl h.sent (setRecord_facts hrm rfl rfl rfl rfl) rfl
    · exact same _ rfl rfl rfl rfl rfl rfl rfl
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.keep rfl rfl rfl h.sent (setRecord_facts hrm rfl rfl rfl rfl) rfl
    · exact same _ rfl rfl rfl rfl rfl rfl rfl
  | commit t plan =>
    simp only [HistoryWorld.performEffect, HistoryWorld.commit] at hw ⊢
    rcases hr : plan.content.bind w.record? with _ | r
    · simp only [hr] at hw ⊢
      exact same _ rfl rfl rfl rfl rfl rfl rfl
    · simp only [hr] at hw ⊢
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      have drop : ∀ (W : HistoryWorld), W.chats = w.chats → W.nextId = w.nextId → W.stores = w.stores →
          W.sentNewest = w.sentNewest → W.answered = w.answered.filter (·.token != r.token) → W.gaps = w.gaps →
          W.cleared = w.cleared → AnchorOk W :=
        fun W hc hn hs hsn ha hg hclw => h.keep hc hn hs (by rw [hsn, hn]; exact h.sent)
          (fun q hq => by rw [ha] at hq; exact ⟨q, (List.mem_filter.mp hq).1, rfl, rfl, rfl, rfl⟩) hg
      cases hval : r.entry.shape.validates
      · simp only [hval, Bool.false_eq_true, ↓reduceIte] at hw ⊢
        cases hg : (r.gaps != w.gaps)
        · simp only [hg, Bool.false_eq_true, ↓reduceIte] at hw ⊢
          have hg' : r.gaps = w.gaps := by simpa using hg
          cases hok : w.closeOk r plan.closed
          · simp only [hok, Bool.false_eq_true, ↓reduceIte] at hw ⊢
            exact drop _ rfl rfl rfl rfl rfl rfl rfl
          · simp only [hok, ↓reduceIte] at hw ⊢
            exact AnchorOk.widerAt (AnchorOk.commitPlain hi h hrm hg' hok _) rfl (commit_rehole_wider _ _ _ _ _ _ _ _ _)
              (fun e he => Or.inr (marks_lt_of hi h hrm (commitStoreIn_marks _ _ _ _ _ _ _ _ _ e (by simpa using he))))
        · simp only [hg, ↓reduceIte] at hw ⊢
          have hg' : r.gaps ≠ w.gaps := by simpa using hg
          cases hok : w.staleCloseOk r plan.closed
          · simp only [hok, Bool.false_eq_true, ↓reduceIte] at hw ⊢
            exact drop _ rfl rfl rfl rfl rfl rfl rfl
          · simp only [hok, ↓reduceIte] at hw ⊢
            by_cases hsp : r.entry.sp = Space.main
            · exact AnchorOk.viaMain rfl
                ((((staleStoreIn_main' _ hsp _ _ _ _ _ _ _).fillToTop w r _).trans (fillToTop_main w hsp _ _)).raised)
                hw.agrees (hmk := fun e he => Or.inr (marks_lt_of hi h hrm (staleStoreIn_marks _ _ _ _ _ _ _ _ _ e (by simpa using he)))) fun hm => AnchorOk.commitStale hi hgo h hrm hg' hok hsp hm rfl rfl rfl rfl rfl rfl
            · rw [fillToTop_other w hsp] at hw ⊢
              have st := hi.stale r hrm
              have hcs : ∀ c ∈ w.chats, c.peer = r.entry.key.peer → c.server = w.serverIds r.entry.key.peer :=
                fun c hc hcp => by rw [← hcp]; exact (serverIds_of_mem hi.nodup hc).symm
              have hokP : ∀ c ∈ w.chats, c.peer = r.entry.key.peer → ChatOk c (w.store r.entry.key.peer) _ :=
                fun c hc hcp => by have := h.chat c hc; rw [hcp] at this; exact this
              obtain ⟨hpS, hpU, hpB, _⟩ := storePageIn_other (w.store r.entry.key.peer) w.spacesOf hsp
                (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) plan.closed
              have hfresh : ∀ j ∈ (w.store r.entry.key.peer).stored ++
                  (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)).filter
                    (fun i => !(w.store r.entry.key.peer).stored.contains i), j < w.nextId := by
                intro j hj
                rcases List.mem_append.mp hj with hj | hj
                · exact hi.storedFresh _ j hj
                · have := st.ids j (List.mem_filter.mp (List.mem_filter.mp hj).1).1
                  have := st.next
                  omega
              have hpg : ∀ i ∈ r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)),
                  i ∈ (w.store r.entry.key.peer).stored ∨ i ∈ (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)).filter
                    (fun i => !(w.store r.entry.key.peer).stored.contains i) := fun i hi' => by
                by_cases hs : i ∈ (w.store r.entry.key.peer).stored
                · exact Or.inl hs
                · exact Or.inr (List.mem_filter.mpr ⟨hi', by simpa using hs⟩)
              refine AnchorOk.viaMain rfl ((staleStoreIn_other _ hsp _ _ _ _ _ _ _).raised) hw.agrees
                (hmk := fun e he => Or.inr (marks_lt_of hi h hrm (staleStoreIn_marks _ _ _ _ _ _ _ _ _ e (by simpa using he)))) fun hm =>
                AnchorOk.writeOther hi h hm rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1) rfl
                  (fun c hc hcp => ?_) ?_ ?_ ?_ ?_ ?_ ?_
              · exact (hokP c hc hcp).storePageOther hsp (h.unverified _) (fun i hi' => Or.inr hi')
                  (fun i hi' => hi') (spacesOf_main w) (fun hr => by
                    have h1 := staleCloseOk_reconciles hok
                    rw [← hcp, reconciles_of_mem hi.nodup hc, hr] at h1; cases h1)
              · simp only [HStore.addUnverified]; exact hpB
              · intro hy; exact storePageIn_other_synced _ _ hsp _ _ (by simpa [HStore.addUnverified] using hy)
              · simp only [HStore.addUnverified]
                exact storePageIn_other_anchor_lt _ _ hsp _ _ (h.synced _) hfresh
              · intro j hj
                simp only [HStore.addUnverified] at hj
                rw [hpS] at hj; exact hfresh j hj
              · intro i hu
                simp only [HStore.addUnverified, List.mem_append] at hu ⊢
                rw [hpU] at hu; rw [hpS]
                rcases hu with hu | hu
                · exact List.mem_append_left _ (h.unverified _ i hu)
                · rcases hpg i hu with h' | h'
                  · exact List.mem_append_left _ h'
                  · exact List.mem_append_right _ h'
              · intro i _ hst
                simp only [HStore.addUnverified]
                rw [hpS]; exact List.mem_append_left _ hst
      · simp only [hval, ↓reduceIte] at hw ⊢
        cases hg : (r.gaps != w.gaps)
        · simp only [hg, Bool.false_eq_true, ↓reduceIte] at hw ⊢
          exact AnchorOk.viaMain rfl ((validateStoreAll_mainEq _ _ _ _ _).raised) hw.agrees
            fun hm => AnchorOk.commitValidate hi h hrm (by simpa using hg) hm rfl rfl rfl rfl rfl rfl
        · simp only [hg, ↓reduceIte] at hw ⊢
          exact drop _ rfl rfl rfl rfl rfl rfl rfl



/-- The anchor facts through a dialog top: the store holds the top, below it R2 (the top new) or the old R1 and the owed
ids' place (the top stored already) hold what lies under an anchor it gives (a first one, or a channel's raised to the
top with its new state), and a confirming chat keeping stored ids above the top takes none. -/
theorem ChatOk.dialogTop {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {peer top : Nat} {ns : Bool} {c : HChat}
    (hc : w.chat? peer = some c) (htop : listMax c.server = some top) :
    ChatOk c ((w.store peer).dialogTopMain c.reconciles ns top) (fun i => (peer, i) ∈ w.cleared) := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  obtain ⟨hXs, hXu, hXb, hXh, hXr⟩ := dialogTopMain_facts (w.store peer) c.reconciles ns top
  obtain ⟨hXy1, hXy2⟩ := dialogTopMain_synced (w.store peer) c.reconciles ns top
  have htm : top ∈ c.server := listMax_mem htop
  have hge : ∀ i ∈ c.server, i ≤ top := listMax_ge htop
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := h.chat c hcm
  rw [hcp] at hok
  have hag := hi.agrees c hcm
  rw [hcp] at hag
  have hsrvc : ∀ i ∈ c.server, (peer, i) ∉ w.cleared := fun i hi' hcl =>
    (hi.clearedOff _ hcl).1 (by show i ∈ w.serverIds peer; rw [← hcp, serverIds_of_mem hi.nodup hcm]; exact hi')
  -- Every server id below the top the store lacks ends under a hole: the old R1 at or below the anchor, R2 of a new
  -- top above it, and with the top stored already, the agreement and the owed ids' place.
  have hbelow : ∀ i ∈ c.server, i < top → i ∉ (w.store peer).stored →
      ((w.store peer).dialogTopMain c.reconciles ns top).hole i := by
    intro i hi' hlt hs
    by_cases htS : top ∈ (w.store peer).stored
    · have hsh : (w.store peer).hole i := by
        refine Classical.byContradiction fun hsh => ?_
        have hu : i ∉ (w.store peer).unverified := fun hu => hs (h.unverified peer i hu)
        by_cases hb : i ∈ (w.store peer).behind
        · rcases hok.owed i hb hi' with h'' | h'' | h''
          · exact hs h''
          · exact hsh h''
          · exact absurd (h'' top htS) (by omega)
        · exact hs ((hag i hsh hu hb (hsrvc i hi')).mp hi')
      exact hXh i hsh (Or.inl hlt)
    · by_cases hia : i ≤ (w.store peer).anchor
      · rcases hok.r1 i hi' hia with h' | h'
        · exact absurd h' hs
        · exact hXh i h' (Or.inl hlt)
      · exact hXr htS i (by omega) (by omega)
  refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_, confGhosts := ?_,
           top := hok.top }
  · intro i hi' _
    by_cases hit : i = top
    · exact Or.inl ((hXs i).mpr (Or.inr hit))
    have hlt : i < top := Nat.lt_of_le_of_ne (hge i hi') hit
    by_cases hs : i ∈ (w.store peer).stored
    · exact Or.inl ((hXs i).mpr (Or.inl hs))
    exact Or.inr (hbelow i hi' hlt hs)
  · intro a' ha' i hi' hlt
    rcases dialogTopMain_synced_cases (w.store peer) c.reconciles ns top with hy | ⟨hy, _⟩
    · rw [hy] at ha'
      rcases hok.above a' ha' i hi' hlt with h' | h'
      · exact Or.inl ((hXs i).mpr (Or.inl h'))
      · exact Or.inr (by rw [hXb]; exact h')
    · rw [hy] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
      exact absurd (hge i hi') (by omega)
  · intro b hb hbs
    rw [hXb] at hb
    by_cases hbt : b = top
    · exact Or.inl ((hXs b).mpr (Or.inr hbt))
    have hlt : b < top := Nat.lt_of_le_of_ne (hge b hbs) hbt
    rcases hok.owed b hb hbs with h' | h' | h'
    · exact Or.inl ((hXs b).mpr (Or.inl h'))
    · exact Or.inr (Or.inl (hXh b h' (Or.inl hlt)))
    · have htS : top ∉ (w.store peer).stored := fun ht => absurd (h' top ht) (by omega)
      by_cases hba : b ≤ (w.store peer).anchor
      · rcases hok.r1 b hbs hba with h'' | h''
        · exact Or.inl ((hXs b).mpr (Or.inl h''))
        · exact Or.inr (Or.inl (hXh b h'' (Or.inl hlt)))
      · exact Or.inr (Or.inl (hXr htS b (by omega) (by omega)))
  · intro b hb i hi' hlt
    rw [hXb] at hb
    rcases hok.aboveOwed b hb i hi' hlt with h' | h'
    · exact Or.inl ((hXs i).mpr (Or.inl h'))
    · exact Or.inr (by rw [hXb]; exact h')
  · intro a' ha' has hab
    rw [hXb] at hab
    rcases dialogTopMain_synced_cases (w.store peer) c.reconciles ns top with hy | ⟨hy, _⟩
    · rw [hy] at ha'
      exact (hXs a').mpr (Or.inl (hok.anchorTop a' ha' has hab))
    · rw [hy] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
      exact (hXs _).mpr (Or.inr rfl)
  · intro a' ha' i hi' hns
    have hit : i ≠ top := fun e => hns (e ▸ htm)
    have hsi : i ∈ (w.store peer).stored := ((hXs i).mp hi').resolve_right hit
    rw [hXu]
    cases hsy : (w.store peer).synced with
    | some a =>
      rcases hXy1 a hsy with hy | ⟨hy, _, hcf⟩
      · rw [hy] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
        exact hok.ghosts a hsy i hsi hns
      · rw [hy] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
        refine Or.inl ?_
        have := hi.ghosts c hcm hcf i (by rw [hcp]; exact hsi) hns
        rw [hcp] at this; exact this
    | none =>
      rcases hXy2 hsy with hn | ⟨hy, hnc⟩
      · rw [hn] at ha'; cases ha'
      · rw [hy] at ha'; simp only [Option.some.injEq] at ha'; subst ha'
        cases hr : c.reconciles
        · refine Or.inl ?_
          have := hi.ghosts c hcm hr i (by rw [hcp]; exact hsi) hns
          rw [hcp] at this; exact this
        · exact Or.inr (Or.inl (Nat.le_of_not_lt fun hgt => hnc ⟨hr, i, hsi, hgt⟩))
  · intro hr i hi' hns hx
    have hit : i ≠ top := fun e => hns (e ▸ htm)
    have hsi : i ∈ (w.store peer).stored := ((hXs i).mp hi').resolve_right hit
    have hg := hok.confGhosts hr i hsi hns (excuse_of hx (by xcl) (fun hb => by bh))
    refine ⟨?_, fun hsn b hb => ?_⟩
    · rcases hg.1 with h' | h'
      · refine Or.inl (hXh i h' ?_)
        rcases Nat.lt_or_gt_of_ne hit with hlt | hgt
        · exact Or.inl hlt
        · exact Or.inr ⟨i, hsi, hgt⟩
      · exact Or.inr (by rw [hXu]; exact h')
    · rw [hXb] at hb
      rcases dialogTopMain_synced_cases (w.store peer) c.reconciles ns top with hy | ⟨hy, _⟩
      · rw [hy] at hsn; exact hg.2 hsn b hb
      · rw [hy] at hsn; cases hsn

/-- A dialog top keeps the anchor facts (`ChatOk.dialogTop` on its main history). -/
theorem AnchorOk.dialogTop {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {peer top : Nat} {ns : Bool} {c : HChat}
    (hc : w.chat? peer = some c) (htop : listMax c.server = some top)
    (hm : HMatch (w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top))) :
    AnchorOk (w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top)) := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  have hme := dialogTopAll_mainEq (w.store peer) w.spacesOf c.reconciles ns top
  obtain ⟨hXs, hXu, hXb, _, _⟩ := dialogTopMain_facts (w.store peer) c.reconciles ns top
  have hst : ∀ q, (w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top)).store q =
      if q = peer then ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top).raised else w.store q :=
    fun q => store_setStore w peer q _
  have htN : top < w.nextId := hi.fresh c hcm top (listMax_mem htop)
  have hYs : ∀ i, i ∈ ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top).stored ↔
      i ∈ (w.store peer).stored ∨ i = top := fun i => by rw [hme.stored]; exact hXs i
  have hunvY : ∀ i ∈ ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top).unverified,
      i ∈ ((w.store peer).dialogTopAll w.spacesOf c.reconciles ns top).stored := fun i hu => by
    rw [hme.unverified, hXu] at hu; exact (hYs i).mpr (Or.inl (h.unverified peer i hu))
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, hme.behind, hXb]; exact h.sorted peer)
    (fun b hb => ?_) ?_ (fun i hu => ?_) (Nat.le_refl _) h.sent h.recNewest (fun r hr hgr i hi' hle => ?_)
    (fun r hr hrc hsy i hi' hle => ?_)
  · by_cases hdp : c'.peer = peer
    · left
      refine ⟨hdp, ChatOk.raisedIn hm hc' (by rw [hst, hdp]; simp) ?_ hunvY⟩
      have hd : c' = c := chat_unique hi.nodup hc hc' hdp
      rw [hd]; exact (ChatOk.dialogTop hi h hc htop).mainEq hme
    · exact Or.inr ⟨hdp, hc'⟩
  · rw [raised_behind, hme.behind, hXb] at hb; exact h.bound peer b hb
  · have hXa : ((w.store peer).dialogTopMain c.reconciles ns top).anchor < w.nextId := by
      rcases dialogTopMain_synced_cases (w.store peer) c.reconciles ns top with hy | ⟨hy, _⟩
      · simp only [HStore.anchor, hy]; exact h.synced peer
      · simp only [HStore.anchor, hy, Option.getD_some]; exact htN
    exact raised_anchor_lt (by rw [hme.anchor]; exact hXa) (fun j hj => by
      rcases (hYs j).mp hj with hj | hj
      · exact hi.storedFresh peer j hj
      · subst hj; exact htN)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvY i hu
  · rw [hst]
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind]
      rcases h.after r hr hgr i hi' hle with h' | h'
      · rw [hp] at h'; exact Or.inl ((hYs i).mpr (Or.inl h'))
      · rw [hp] at h'; exact Or.inr (by rw [hme.behind, hXb]; exact h')
    · simp only [hp, ite_false]; exact h.after r hr hgr i hi' hle
  · rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind] at hsy ⊢
      have hsy0 : (w.store peer).synced = none := by
        have h1 := raised_synced_none hsy
        rw [hme.synced] at h1
        rcases dialogTopMain_synced_cases (w.store peer) c.reconciles ns top with hy | ⟨hy, _⟩
        · rw [hy] at h1; exact h1
        · rw [hy] at h1; cases h1
      rcases h.afterNone r hr hrc (by rw [hp]; exact hsy0) i hi' hle with h' | h'
      · rw [hp] at h'; exact Or.inl ((hYs i).mpr (Or.inl h'))
      · rw [hp] at h'; exact Or.inr (by rw [hme.behind, hXb]; exact h')
    · simp only [hp, ite_false] at hsy ⊢; exact h.afterNone r hr hrc hsy i hi' hle

/-- The anchor facts through a confirming chat's gap without an anchor: still no anchor, every space holed from 1 to the
gap's top, the owed ids up to it no longer owed (every id the gap passes, ghosts it made included, lies below the owed
ids left); every record is stale. -/
theorem AnchorOk.gapFresh {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hm : HMatch w') (h : AnchorOk w)
    {peer lo hi' : Nat} {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hdrop : ∀ x ∈ drop, lo ≤ x ∧ x ≤ hi') (hlo : 1 ≤ lo) (hrc : c.reconciles = true)
    (hsn : (w.store peer).synced = none)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (({ w.store peer with
      behind := (w.store peer).behind.filter (hi' < ·) } : HStore).gapped 1 hi' w.nextId)).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps + 1)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let u : HStore := { s with behind := s.behind.filter (hi' < ·) }
  let X := u.gapped 1 hi' w.nextId
  let S := c.server.filter (!drop.contains ·)
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hSsub : ∀ i ∈ S, i ∈ c.server := fun i hi'' => (List.mem_filter.mp hi'').1
  have hSnd : ∀ i ∈ c.server, i ∉ drop → i ∈ S := fun i h1 h2 => by simp [S, h1, h2]
  have hXs : X.stored = s.stored := by simp [X, u]
  have hXu : X.unverified = s.unverified := by simp [X, u]
  have hXy : X.synced = none := by simp [X, u, HStore.gapped, s, hsn]
  have hXb : X.behind = s.behind.filter (hi' < ·) := by simp [X, u, HStore.gapped, s, hsn]
  have hXh : ∀ i, s.hole i → X.hole i := fun i hh => gapped_hole (s := u) (Or.inl hh)
  have hXho : ∀ i, 1 ≤ i → i ≤ hi' → X.hole i := fun i h1 h2 => gapped_hole (s := u) (Or.inr ⟨h1, h2⟩)
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    rw [hXu] at hu; rw [hXs]; exact h.unverified peer i hu
  have hok := h.chat c hcm
  rw [hcp] at hok
  have hdg : ∀ d, (gapChat peer drop d).peer = d.peer := fun d => by simp only [gapChat]; split <;> rfl
  refine h.update hst (fun c' hc' => ?_) ?_ (fun b hb => ?_) ?_ (fun i hu => ?_) (Nat.le_of_eq hnext.symm)
    (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest) (fun r hr hgr i hi'' hle => ?_)
    (fun r hr hrc' hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      subst hdp
      left
      have hp' : (gapChat d.peer drop d).peer = d.peer := hdg d
      refine ⟨hp', ChatOk.raisedIn hm hc'0 (by rw [hst, hp']; simp) ?_ hunvX⟩
      have hceq : gapChat d.peer drop d = { d with server := S } := by simp [gapChat, S]
      rw [hceq]
      refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
               confGhosts := ?_, top := fun i hi'' => hok.top i (hSsub i hi'') }
      · intro i hi'' hle'
        simp only [HStore.anchor, hXy, Option.getD_none] at hle'
        have := hi.pos d hcm i (hSsub i hi'')
        omega
      · intro a ha; rw [hXy] at ha; cases ha
      · intro b hb hbs
        rw [hXb] at hb
        rcases hok.owed b (List.mem_filter.mp hb).1 (hSsub b hbs) with h' | h' | h'
        · exact Or.inl (by rw [hXs]; exact h')
        · exact Or.inr (Or.inl (hXh b h'))
        · exact Or.inr (Or.inr (by rw [hXs]; exact h'))
      · intro b hb i hi'' hlt'
        rw [hXb] at hb
        obtain ⟨hb0, hba⟩ := List.mem_filter.mp hb
        simp only [decide_eq_true_eq] at hba
        rcases hok.aboveOwed b hb0 i (hSsub i hi'') hlt' with h' | h'
        · exact Or.inl (by rw [hXs]; exact h')
        · exact Or.inr (by rw [hXb]; exact List.mem_filter.mpr ⟨h', by simp; omega⟩)
      · intro a ha; rw [hXy] at ha; cases ha
      · intro a ha; rw [hXy] at ha; cases ha
      · intro hr i hi'' hns hx
        rw [hXs] at hi''
        by_cases hon : i ∈ d.server
        · have hid : i ∈ drop := Classical.byContradiction fun hnd => hns (hSnd i hon hnd)
          obtain ⟨h1, h2⟩ := hdrop i hid
          refine ⟨Or.inl (hXho i (by omega) h2), fun _ b hb => ?_⟩
          rw [hXb] at hb
          have := (List.mem_filter.mp hb).2
          simp only [decide_eq_true_eq] at this
          omega
        · have hg := hok.confGhosts hr i hi'' hon (excuse_of hx (by xcl) (fun hb => by bh))
          refine ⟨hg.1.imp (hXh i) (fun h' => by rw [hXu]; exact h'), fun _ b hb => ?_⟩
          rw [hXb] at hb
          exact hg.2 hsn b (List.mem_filter.mp hb).1
    · right
      exact ⟨by rw [hdg]; exact hdp, by simp [gapChat, hdp, hd]⟩
  · rw [raised_behind, hXb]; exact (h.sorted peer).filter _
  · rw [raised_behind, hXb] at hb
    have := h.bound peer b (List.mem_filter.mp hb).1
    exact ⟨by rw [hnext]; exact this.1, this.2⟩
  · rw [hnext]
    have hXa : X.anchor < w.nextId := by
      simp only [HStore.anchor, hXy, Option.getD_none]; exact hi.nextPos
    exact raised_anchor_lt hXa (fun j hj => by rw [hXs] at hj; exact hi.storedFresh peer j hj)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · rw [hans] at hr
    have hsv := serverIds_gapChat hchats
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · exfalso
      have h1 := (gapChat_reconciles hchats _).symm.trans hrc'
      rw [hp, ← hcp, reconciles_of_mem hi.nodup hcm, hrc] at h1
      cases h1
    · simp only [hp, ite_false] at hsy ⊢
      exact h.afterNone r hr ((gapChat_reconciles hchats _).symm.trans hrc') hsy i ((hsv _ i).mp hi'').1 hle

@[simp] theorem accountResetStoreAll_marks (m : Nat → List Space) (s : HStore) (server : List Nat) :
    (accountResetStoreAll m s server).marks = s.marks := by
  unfold accountResetStoreAll
  split
  · dsimp only
    split <;> simp
  · simp

/-- The anchor facts through a confirming chat's account reset: the top its anchor with nothing owed and every id from 1
below it holed, or with nothing left on the server no anchor and nothing owed; every record is stale. -/
theorem AnchorOk.accountReset {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hm : HMatch w') (h : AnchorOk w)
    {peer : Nat} {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = true)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer
      (accountResetStoreAll w.spacesOf (w.store peer) (c.server.filter (!drop.contains ·)))).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps + 1)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let S := c.server.filter (!drop.contains ·)
  let X := accountResetStoreAll w.spacesOf s S
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hSsub : ∀ i ∈ S, i ∈ c.server := fun i hi' => (List.mem_filter.mp hi').1
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := h.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  have hdg : ∀ d, (gapChat peer drop d).peer = d.peer := fun d => by simp only [gapChat]; split <;> rfl
  -- the facts of the reset's store, whichever way the server ends
  have hXb : X.behind = [] := by
    cases hmS : listMax S with
    | none => exact (accountReset_none w.spacesOf s hmS).2.2.1
    | some t => exact (accountReset_some w.spacesOf s hmS).2.2.1
  have hXs : ∀ i ∈ X.stored, i ∈ s.stored ∨ i ∈ S := fun i hi' => by
    cases hmS : listMax S with
    | none => rw [(accountReset_none w.spacesOf s hmS).1] at hi'; exact Or.inl hi'
    | some t =>
      rcases ((accountReset_some w.spacesOf s hmS).1 i).mp hi' with ⟨h1 | rfl, _⟩
      · exact Or.inl h1
      · exact Or.inr (listMax_mem hmS)
  have hXu : ∀ i ∈ X.unverified, i ∈ s.unverified := fun i hu => by
    cases hmS : listMax S with
    | none => rw [(accountReset_none w.spacesOf s hmS).2.1] at hu; exact hu
    | some t => exact (((accountReset_some w.spacesOf s hmS).2.1 i).mp hu).1
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    cases hmS : listMax S with
    | none =>
      obtain ⟨hs, hun, _⟩ := accountReset_none w.spacesOf s hmS
      rw [hun] at hu; rw [hs]; exact h.unverified peer i hu
    | some t =>
      obtain ⟨hs, hun, _⟩ := accountReset_some w.spacesOf s hmS
      obtain ⟨h1, h2⟩ := (hun i).mp hu
      exact (hs i).mpr ⟨Or.inl (h.unverified peer i h1), h2⟩
  -- a stored id the server lacks after the reset, below the top or without one: holed or unverified
  have hghostX : ∀ i ∈ s.stored, i ∉ S → (∀ t, listMax S = some t → i < t) → X.hole i ∨ i ∈ X.unverified := by
    intro i his hiS hlt
    by_cases hic : i ∈ c.server
    · left
      cases hm' : listMax S with
      | none => exact ((accountReset_none w.spacesOf s hm').2.2.2.2 i).mpr (Or.inr ⟨hpos i hic, htopc i hic⟩)
      | some t => exact (accountReset_some w.spacesOf s hm').2.2.2.2 i (hlt t hm') (Or.inr ⟨hpos i hic, htopc i hic⟩)
    · by_cases hcl : (peer, i) ∈ w.cleared
      · obtain ⟨-, -, hc1, hc2, -⟩ := hi.clearedOff _ hcl
        left
        cases hm' : listMax S with
        | none => exact ((accountReset_none w.spacesOf s hm').2.2.2.2 i).mpr (Or.inr ⟨hc1, hc2⟩)
        | some t => exact (accountReset_some w.spacesOf s hm').2.2.2.2 i (hlt t hm') (Or.inr ⟨hc1, hc2⟩)
      have hg := (hok.confGhosts hrc i his hic (Or.inl hcl)).1
      cases hm' : listMax S with
      | none =>
        obtain ⟨_, hu, _, _, hh⟩ := accountReset_none w.spacesOf s hm'
        rcases hg with h' | h'
        · exact Or.inl ((hh i).mpr (Or.inl h'))
        · exact Or.inr (by rw [hu]; exact h')
      | some t =>
        obtain ⟨_, hu, _, _, hh⟩ := accountReset_some w.spacesOf s hm'
        rcases hg with h' | h'
        · exact Or.inl (hh i (hlt t hm') (Or.inl h'))
        · exact Or.inr ((hu i).mpr ⟨h', Nat.le_of_lt (hlt t hm')⟩)
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, hXb]; exact List.Pairwise.nil) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest)
    (fun r hr hgr i hi'' hle => ?_) (fun r hr hrc' hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hc'
    by_cases hdp : d.peer = peer
    · have hdc := chat_unique hi.nodup hc hd hdp
      subst hdc
      subst hdp
      left
      have hp' : (gapChat d.peer drop d).peer = d.peer := hdg d
      refine ⟨hp', ChatOk.raisedIn hm hc'0 (by rw [hst, hp']; simp) ?_ hunvX⟩
      have hceq : gapChat d.peer drop d = { d with server := S } := by simp [gapChat, S]
      rw [hceq]
      cases hmS : listMax S with
      | none =>
        obtain ⟨hs, hun, _, hy, hh⟩ := accountReset_none w.spacesOf s hmS
        have hS0 := listMax_none hmS
        refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
                 confGhosts := ?_, top := fun i hi'' => hok.top i (hSsub i hi'') }
        · intro i hi''
          have hiS : i ∈ S := hi''
          rw [hS0] at hiS; cases hiS
        · intro a ha; rw [hy] at ha; cases ha
        · intro b hb; rw [hXb] at hb; cases hb
        · intro b hb; rw [hXb] at hb; cases hb
        · intro a ha; rw [hy] at ha; cases ha
        · intro a ha; rw [hy] at ha; cases ha
        · intro _ i hi'' hns hx
          rw [hs] at hi''
          refine ⟨hghostX i hi'' hns (fun t ht => by rw [hmS] at ht; cases ht), fun _ b hb => ?_⟩
          rw [hXb] at hb; cases hb
      | some t =>
        obtain ⟨hs, hun, _, hy, hh⟩ := accountReset_some w.spacesOf s hmS
        have htS := listMax_mem hmS
        have hge := listMax_ge hmS
        refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
                 confGhosts := ?_, top := fun i hi'' => hok.top i (hSsub i hi'') }
        · intro i hi'' hle
          have hXa : X.synced.getD 0 = t := by rw [show X.synced = some t from hy]; rfl
          simp only [HStore.anchor] at hle; rw [hXa] at hle
          by_cases hit : i = t
          · exact Or.inl ((hs i).mpr ⟨Or.inr hit, hle⟩)
          · exact Or.inr (hh i (Nat.lt_of_le_of_ne hle hit) (Or.inr ⟨hpos i (hSsub i hi''), htopc i (hSsub i hi'')⟩))
        · intro a ha i hi'' hlt
          rw [hy] at ha; simp only [Option.some.injEq] at ha; subst ha
          exact absurd (hge i hi'') (by omega)
        · intro b hb; rw [hXb] at hb; cases hb
        · intro b hb; rw [hXb] at hb; cases hb
        · intro a ha has hab; rw [hXb] at hab; cases hab
        · intro a ha i hi'' _
          rw [hy] at ha; simp only [Option.some.injEq] at ha; subst ha
          exact Or.inr (Or.inl ((hs i).mp hi'').2)
        · intro _ i hi'' hns hx
          obtain ⟨h1, hle⟩ := (hs i).mp hi''
          refine ⟨?_, fun hsn => by rw [hy] at hsn; cases hsn⟩
          rcases h1 with h1 | rfl
          · exact hghostX i h1 hns (fun t' ht' => by
              rw [hmS] at ht'; simp only [Option.some.injEq] at ht'; subst ht'
              exact Nat.lt_of_le_of_ne hle (fun e => hns (e ▸ htS)))
          · exact absurd htS hns
    · right
      exact ⟨by rw [hdg]; exact hdp, by simp [gapChat, hdp, hd]⟩
  · rw [raised_behind, hXb] at hb; cases hb
  · rw [hnext]
    have hXa : X.anchor < w.nextId := by
      cases hmS : listMax S with
      | none =>
        show X.synced.getD 0 < w.nextId
        rw [show X.synced = none from (accountReset_none w.spacesOf s hmS).2.2.2.1]; exact hi.nextPos
      | some t =>
        show X.synced.getD 0 < w.nextId
        rw [show X.synced = some t from (accountReset_some w.spacesOf s hmS).2.2.2.1]
        exact hi.fresh c hcm t (hSsub t (listMax_mem hmS))
    exact raised_anchor_lt hXa (fun j hj => by
      rcases hXs j hj with hj | hj
      · exact hi.storedFresh peer j hj
      · exact hi.fresh c hcm j (hSsub j hj))
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · rw [hans] at hr
    have hsv := serverIds_gapChat hchats
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · exfalso
      have h1 := (gapChat_reconciles hchats _).symm.trans hrc'
      rw [hp, ← hcp, reconciles_of_mem hi.nodup hcm, hrc] at h1
      cases h1
    · simp only [hp, ite_false] at hsy ⊢
      exact h.afterNone r hr ((gapChat_reconciles hchats _).symm.trans hrc') hsy i ((hsv _ i).mp hi'').1 hle

/-- The stale-answer account reset of a confirming chat (`.resetPast`) keeps the anchor facts: everything up to the top is
under the reset's hole or the stored top, and with ids kept above it everything up to the newest of them too, which is
the anchor; every server id above the anchor is stored or owed (the move's condition), and nothing owed changes. -/
theorem AnchorOk.resetPast {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hm : HMatch w') (h : AnchorOk w)
    {peer top : Nat} {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = true) (htop : top ∈ c.server)
    (hpast : ∀ i ∈ c.server, top < i → i ∈ (w.store peer).stored ∨ i ∈ (w.store peer).behind)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (accountResetPastStoreAll w.spacesOf (w.store peer) top)).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps + 1)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let X := accountResetPastStoreAll w.spacesOf s top
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := h.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  obtain ⟨xs, xu, xb, xy, xh⟩ := accountResetPast_facts w.spacesOf s top
  have hXstop : top ∈ X.stored := (xs top).mpr (Or.inr rfl)
  cases hM : listMax X.stored with
  | none => rw [listMax_none hM] at hXstop; cases hXstop
  | some M =>
  have hXy : X.synced = some M := by rw [xy, hM]; rfl
  have hXa : X.anchor = M := by show X.synced.getD 0 = M; rw [hXy]; rfl
  have hMge : ∀ j ∈ X.stored, j ≤ M := listMax_ge hM
  have hMmem : M ∈ X.stored := listMax_mem hM
  have htM : top ≤ M := hMge top hXstop
  -- above the top, the anchor's facts hold because something is kept above it
  have hkept : top < M → ∃ j ∈ s.stored, top < j := fun hlt => by
    rcases (xs M).mp hMmem with h' | h'
    · exact ⟨M, h', hlt⟩
    · omega
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    rw [xu] at hu; exact (xs i).mpr (Or.inl (h.unverified peer i hu))
  have hsvW : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, xb]; exact h.sorted peer) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest)
    (fun r hr hgr i hi'' hle => ?_) (fun r hr hrc' hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = peer
    · have hdc := chat_unique hi.nodup hc hc' hdp
      subst hdc
      left
      refine ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) ?_ hunvX⟩
      refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
               confGhosts := ?_, top := hok.top }
      · intro i hi'' hle
        rw [hXa] at hle
        rcases Nat.lt_trichotomy i top with hlt | heq | hgt
        · exact Or.inr (xh i (Or.inr ⟨hpos i hi'', htopc i hi''⟩) (Or.inl hlt))
        · exact Or.inl ((xs i).mpr (Or.inr heq))
        · exact Or.inr (xh i (Or.inr ⟨hpos i hi'', htopc i hi''⟩) (Or.inr (hkept (by omega))))
      · intro a ha i hi'' hlt
        rw [hXy] at ha; simp only [Option.some.injEq] at ha; subst ha
        rcases hpast i hi'' (by omega) with h' | h'
        · exact Or.inl ((xs i).mpr (Or.inl h'))
        · exact Or.inr (by rw [xb]; exact h')
      · intro b hb hbs
        rw [xb] at hb
        rcases Nat.lt_trichotomy b top with hlt | heq | hgt
        · exact Or.inr (Or.inl (xh b (Or.inr ⟨hpos b hbs, htopc b hbs⟩) (Or.inl hlt)))
        · exact Or.inl ((xs b).mpr (Or.inr heq))
        · by_cases hk : ∃ j ∈ s.stored, top < j
          · exact Or.inr (Or.inl (xh b (Or.inr ⟨hpos b hbs, htopc b hbs⟩) (Or.inr hk)))
          · refine Or.inr (Or.inr fun j hj => ?_)
            rcases (xs j).mp hj with hj | rfl
            · have : ¬ top < j := fun hlt => hk ⟨j, hj, hlt⟩
              omega
            · exact hgt
      · intro b hb i hi'' hlt
        rw [xb] at hb
        rcases hok.aboveOwed b hb i hi'' hlt with h' | h'
        · exact Or.inl ((xs i).mpr (Or.inl h'))
        · exact Or.inr (by rw [xb]; exact h')
      · intro a ha _ _
        rw [hXy] at ha; simp only [Option.some.injEq] at ha; subst ha
        exact hMmem
      · intro a ha i hi'' _
        rw [hXy] at ha; simp only [Option.some.injEq] at ha; subst ha
        exact Or.inr (Or.inl (hMge i hi''))
      · intro _ i hi'' hns hx
        refine ⟨?_, fun hsn => by rw [hXy] at hsn; cases hsn⟩
        rcases (xs i).mp hi'' with his | rfl
        · rcases (hok.confGhosts hrc i his hns (excuse_of hx (by xcl) (fun hb => by bh))).1 with h3 | h3
          · refine Or.inl (xh i (Or.inl h3) ?_)
            rcases Nat.lt_trichotomy i top with hlt | heq | hgt
            · exact Or.inl hlt
            · exact absurd (heq ▸ htop) hns
            · exact Or.inr ⟨i, his, hgt⟩
          · exact Or.inr (by rw [xu]; exact h3)
        · exact absurd htop hns
    · right
      exact ⟨hdp, hc'⟩
  · rw [raised_behind, xb] at hb; rw [hnext]; exact h.bound peer b hb
  · rw [hnext]
    have hXa' : X.anchor < w.nextId := by
      rw [hXa]
      rcases (xs M).mp hMmem with h' | h'
      · exact hi.storedFresh peer M h'
      · rw [h']; exact hi.fresh c hcm top htop
    exact raised_anchor_lt hXa' (fun j hj => by
      rcases (xs j).mp hj with hj | rfl
      · exact hi.storedFresh peer j hj
      · exact hi.fresh c hcm j htop)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · rw [hans] at hr
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · exfalso
      have h1 : w.reconciles r.entry.key.peer = false := by rw [← reconciles_congr hchats]; exact hrc'
      rw [hp, ← hcp, reconciles_of_mem hi.nodup hcm, hrc] at h1
      cases h1
    · simp only [hp, ite_false] at hsy ⊢
      rw [hsvW] at hi''
      exact h.afterNone r hr (by rw [← reconciles_congr hchats]; exact hrc') hsy i hi'' hle

/-- The no-top stale-answer account reset (`.resetPastNoTop`) keeps the anchor facts: every server id is under the
reset's hole, the anchor is the newest stored id (none when nothing is stored), every server id above it is owed (the
move's condition), and nothing owed changes. -/
theorem AnchorOk.resetPastNoTop {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hm : HMatch w') (h : AnchorOk w)
    {peer : Nat} {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = true)
    (hpast : ∀ i ∈ c.server, i ∈ (w.store peer).stored ∨ i ∈ (w.store peer).behind)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (accountResetPastNoTopAll (w.store peer))).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps + 1)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let X := accountResetPastNoTopAll s
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := h.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  obtain ⟨xs, xu, xb, xy, xh⟩ := accountResetPastNoTop_facts s
  have hholed : ∀ i ∈ c.server, X.hole i := fun i hi' => xh i (Or.inr ⟨hpos i hi', htopc i hi'⟩)
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    rw [xu] at hu; rw [xs]; exact h.unverified peer i hu
  have hsvW : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind, xb]; exact h.sorted peer) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest)
    (fun r hr hgr i hi'' hle => ?_) (fun r hr hrc' hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = peer
    · have hdc := chat_unique hi.nodup hc hc' hdp
      subst hdc
      left
      refine ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) ?_ hunvX⟩
      refine { r1 := fun i hi'' _ => Or.inr (hholed i hi''), above := ?_,
               owed := fun b _ hbs => Or.inr (Or.inl (hholed b hbs)), aboveOwed := ?_, anchorTop := ?_,
               ghosts := ?_, confGhosts := ?_, top := hok.top }
      · intro a ha i hi'' hlt
        rw [xy] at ha
        rcases hpast i hi'' with h' | h'
        · exfalso; have := listMax_ge ha i h'; omega
        · exact Or.inr (by rw [xb]; exact h')
      · intro b hb i hi'' hlt
        rw [xb] at hb
        rcases hok.aboveOwed b hb i hi'' hlt with h' | h'
        · exact Or.inl (by rw [xs]; exact h')
        · exact Or.inr (by rw [xb]; exact h')
      · intro a ha _ _
        rw [xy] at ha; rw [xs]; exact listMax_mem ha
      · intro a ha i hi'' _
        rw [xy] at ha; rw [xs] at hi''
        exact Or.inr (Or.inl (listMax_ge ha i hi''))
      · intro _ i hi'' hns hx
        rw [xs] at hi''
        refine ⟨?_, fun hsn => ?_⟩
        · rcases (hok.confGhosts hrc i hi'' hns (excuse_of hx (by xcl) (fun hb => by bh))).1 with h3 | h3
          · exact Or.inl (xh i (Or.inl h3))
          · exact Or.inr (by rw [xu]; exact h3)
        · rw [xy] at hsn; rw [listMax_none hsn] at hi''; cases hi''
    · right
      exact ⟨hdp, hc'⟩
  · rw [raised_behind, xb] at hb; rw [hnext]; exact h.bound peer b hb
  · rw [hnext]
    have hXa' : X.anchor < w.nextId := by
      show X.synced.getD 0 < w.nextId
      rw [xy]
      cases hM : listMax s.stored with
      | none => exact hi.nextPos
      | some M => exact hi.storedFresh peer M (listMax_mem hM)
    exact raised_anchor_lt hXa' (fun j hj => by rw [xs] at hj; exact hi.storedFresh peer j hj)
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · rw [hans] at hr
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · exfalso
      have h1 : w.reconciles r.entry.key.peer = false := by rw [← reconciles_congr hchats]; exact hrc'
      rw [hp, ← hcp, reconciles_of_mem hi.nodup hcm, hrc] at h1
      cases h1
    · simp only [hp, ite_false] at hsy ⊢
      rw [hsvW] at hi''
      exact h.afterNone r hr (by rw [← reconciles_congr hchats]; exact hrc') hsy i hi'' hle

@[simp] theorem channelResetStoreAll_marks (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) :
    (channelResetStoreAll m s how).marks = s.marks := by
  have h0 : (channelResetHoles s).marks = s.marks := by unfold channelResetHoles; simp
  have h1 : ∀ c top, (chTopClear m (channelResetHoles s) c top).marks = s.marks := fun c top => by
    unfold chTopClear channelResetTop; split <;> simp [HStore.storeOutAllFresh, h0]
  cases how with
  | unlisted => rw [channelResetStoreAll_unlisted]; exact h0
  | dropAnchor => rw [channelResetStoreAll_dropAnchor]; exact h0
  | past top => rw [channelResetStoreAll_past]; exact h1 _ _
  | atAnswer top => rw [channelResetStoreAll_atAnswer]; split <;> exact h1 _ _
  | ahead top => rw [channelResetStoreAll_ahead]; exact h1 _ _
  | fresh top => rw [channelResetStoreAll_fresh]; exact h1 _ _

/-- A channel's anchor facts through its account reset (`.channelReset`), way by way. Below the answer's top every server
id is under the reset's hole and the top is stored. Above it the facts hold as they did (`unlisted`, `past`, `atAnswer`
with something stored above the top, everything there under the hole), or because every server id above the top is owed
(`atAnswer` otherwise, its anchor brought down to the top; `ahead`, `fresh`, the top the anchor); `dropAnchor` leaves no
anchor. A stored id the server lacks is unverified, or at most the anchor. -/
theorem ChatOk.channelReset {c : HChat} {s : HStore} (m : Nat → List Space) {how : ChannelResetHow}
    (hok : ChatOk c s cl) (hrc : c.reconciles = false) (hpos : ∀ i ∈ c.server, 0 < i)
    (hcond : ChannelResetCond c.server s how) : ChatOk c (channelResetStoreAll m s how) cl := by
  obtain ⟨h0s, h0u, h0b, h0y, h0h⟩ := channelResetHoles_facts s
  have hheld : ∀ i ∈ c.server, (channelResetHoles s).hole i := fun i hi => h0h i (Or.inr ⟨hpos i hi, hok.top i hi⟩)
  have hcg : c.reconciles = true → False := fun h => by rw [hrc] at h; cases h
  cases how with
  | unlisted =>
    rw [channelResetStoreAll_unlisted]
    refine { r1 := fun i hi _ => Or.inr (hheld i hi), above := ?_, owed := fun b _ hbs => Or.inr (Or.inl (hheld b hbs)),
             aboveOwed := ?_, anchorTop := ?_, ghosts := ?_, confGhosts := fun h => (hcg h).elim, top := hok.top }
    · intro a ha i hi hlt; rw [h0y] at ha; rw [h0s, h0b]; exact hok.above a ha i hi hlt
    · intro b hb i hi hlt; rw [h0b] at hb; rw [h0s, h0b]; exact hok.aboveOwed b hb i hi hlt
    · intro a ha h1 h2; rw [h0y] at ha; rw [h0b] at h2; rw [h0s]; exact hok.anchorTop a ha h1 h2
    · intro a ha i hi hns; rw [h0y] at ha; rw [h0s] at hi; rw [h0u]; exact hok.ghosts a ha i hi hns
  | dropAnchor =>
    rw [channelResetStoreAll_dropAnchor]
    refine { r1 := fun i hi _ => Or.inr (hheld i hi), above := fun a ha => by simp at ha,
             owed := fun b _ hbs => Or.inr (Or.inl (hheld b hbs)), aboveOwed := ?_, anchorTop := fun a ha => by simp at ha,
             ghosts := fun a ha => by simp at ha, confGhosts := fun h => (hcg h).elim, top := hok.top }
    intro b hb i hi hlt
    change b ∈ (channelResetHoles s).behind at hb
    show i ∈ (channelResetHoles s).stored ∨ i ∈ (channelResetHoles s).behind
    rw [h0b] at hb; rw [h0s, h0b]; exact hok.aboveOwed b hb i hi hlt
  | past top =>
    obtain ⟨htop, hpast⟩ := hcond
    rw [channelResetStoreAll_past]
    obtain ⟨bs, bu, bb, by', bh⟩ :=
      chTopClear_facts m (channelResetHoles s) ((channelResetHoles s).clearsAbove top) top
    rw [h0s] at bs bh; rw [h0u] at bu; rw [h0b] at bb; rw [h0y] at by'
    have hcl : (channelResetHoles s).clearsAbove top = s.clearsAbove top := by simp [HStore.clearsAbove, h0y]
    generalize chTopClear m (channelResetHoles s) ((channelResetHoles s).clearsAbove top) top = X at bs bu bb by' bh ⊢
    rw [hcl] at bh
    have hXh : ∀ i ∈ c.server, (i < top ∨ (∃ j ∈ s.stored, top < j) ∨ s.clearsAbove top = false) → X.hole i :=
      fun i hi hk => bh i (hheld i hi) hk
    refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
             confGhosts := fun h => (hcg h).elim, top := hok.top }
    · intro i hi hle
      have hXa : X.anchor = s.anchor := by unfold HStore.anchor; rw [by']
      rw [hXa] at hle
      rcases Nat.lt_trichotomy i top with hlt | heq | hgt
      · exact Or.inr (hXh i hi (Or.inl hlt))
      · exact Or.inl ((bs i).mpr (Or.inr heq))
      · by_cases hk : s.clearsAbove top = false
        · exact Or.inr (hXh i hi (Or.inr (Or.inr hk)))
        · exfalso
          have hk' : s.clearsAbove top = true := by simpa using hk
          have hp := hpos i hi
          unfold HStore.clearsAbove at hk'
          unfold HStore.anchor at hle
          cases hsy : s.synced with
          | none => rw [hsy] at hle; simp at hle; omega
          | some a => rw [hsy] at hk' hle; simp at hk' hle; omega
    · intro a ha i hi hlt
      rw [by'] at ha
      rcases hok.above a ha i hi hlt with h' | h'
      · exact Or.inl ((bs i).mpr (Or.inl h'))
      · exact Or.inr (by rw [bb]; exact h')
    · intro b hb hbs
      rw [bb] at hb
      rcases Nat.lt_trichotomy b top with hlt | heq | hgt
      · exact Or.inr (Or.inl (hXh b hbs (Or.inl hlt)))
      · exact Or.inl ((bs b).mpr (Or.inr heq))
      · by_cases hk : (∃ j ∈ s.stored, top < j) ∨ s.clearsAbove top = false
        · exact Or.inr (Or.inl (hXh b hbs (Or.inr hk)))
        · refine Or.inr (Or.inr fun j hj => ?_)
          rcases (bs j).mp hj with hj | rfl
          · have : ¬ top < j := fun hlt => hk (Or.inl ⟨j, hj, hlt⟩)
            omega
          · exact hgt
    · intro b hb i hi hlt
      rw [bb] at hb
      rcases hok.aboveOwed b hb i hi hlt with h' | h'
      · exact Or.inl ((bs i).mpr (Or.inl h'))
      · exact Or.inr (by rw [bb]; exact h')
    · intro a ha h1 h2
      rw [by'] at ha; rw [bb] at h2
      exact (bs a).mpr (Or.inl (hok.anchorTop a ha h1 h2))
    · intro a ha i hi hns
      rw [by'] at ha; rw [bu]
      rcases (bs i).mp hi with h' | rfl
      · exact hok.ghosts a ha i h' hns
      · exact absurd htop hns
  | atAnswer top =>
    obtain ⟨htop, howed⟩ := hcond
    rw [channelResetStoreAll_atAnswer]
    obtain ⟨bs, bu, bb, by', bh⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0s] at bs bh; rw [h0u] at bu; rw [h0b] at bb; rw [h0y] at by'
    have hTs : ∀ i, i ∈ (channelResetTop m (channelResetHoles s) top).stored ↔ i ∈ s.stored ∨ i = top := fun i => by
      have e : (chTopClear m (channelResetHoles s) true top).stored = (channelResetTop m (channelResetHoles s) top).stored := by
        unfold chTopClear; rw [(clearTagsAboveIf_mainEq _ _ _).stored, clearAboveIf_stored]
      rw [← e]; exact bs i
    split
    · rename_i hA
      have hle : ∀ j ∈ s.stored, j ≤ top := fun j hj => by
        have := List.all_eq_true.mp hA j ((hTs j).mpr (Or.inl hj))
        simpa using this
      generalize chTopClear m (channelResetHoles s) true top = B at bs bu bb by' bh ⊢
      have hXh : ∀ i ∈ c.server, i < top → B.hole i := fun i hi hlt => bh i (hheld i hi) (Or.inl hlt)
      refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
               confGhosts := fun h => (hcg h).elim, top := hok.top }
      · intro i hi hla
        have hXa : (B.synced.map (min · top)).getD 0 ≤ top := by
          rw [by']; cases s.synced <;> simp [Nat.min_le_right]
        have hle' : i ≤ top := Nat.le_trans hla hXa
        rcases Nat.lt_or_eq_of_le hle' with hlt | heq
        · exact Or.inr (hXh i hi hlt)
        · exact Or.inl ((bs i).mpr (Or.inr heq))
      · intro a' ha' i hi hlt
        change B.synced.map (min · top) = some a' at ha'
        rw [by'] at ha'
        cases hsy : s.synced with
        | none => rw [hsy] at ha'; cases ha'
        | some a =>
          rw [hsy] at ha'; simp only [Option.map_some, Option.some.injEq] at ha'
          by_cases hat : a ≤ top
          · rcases hok.above a hsy i hi (by omega) with h' | h'
            · exact Or.inl ((bs i).mpr (Or.inl h'))
            · exact Or.inr (by show i ∈ B.behind; rw [bb]; exact h')
          · exact Or.inr (by show i ∈ B.behind; rw [bb]; exact howed i hi (by omega))
      · intro b hb hbs
        change b ∈ B.behind at hb
        rw [bb] at hb
        rcases Nat.lt_trichotomy b top with hlt | heq | hgt
        · exact Or.inr (Or.inl (hXh b hbs hlt))
        · exact Or.inl ((bs b).mpr (Or.inr heq))
        · refine Or.inr (Or.inr fun j hj => ?_)
          rcases (bs j).mp hj with hj | rfl
          · have := hle j hj; omega
          · exact hgt
      · intro b hb i hi hlt
        change b ∈ B.behind at hb
        rw [bb] at hb
        rcases hok.aboveOwed b hb i hi hlt with h' | h'
        · exact Or.inl ((bs i).mpr (Or.inl h'))
        · exact Or.inr (by show i ∈ B.behind; rw [bb]; exact h')
      · intro a' ha' h1 h2
        change B.synced.map (min · top) = some a' at ha'
        change a' ∈ B.behind at h2
        rw [by'] at ha'; rw [bb] at h2
        cases hsy : s.synced with
        | none => rw [hsy] at ha'; cases ha'
        | some a =>
          rw [hsy] at ha'; simp only [Option.map_some, Option.some.injEq] at ha'
          by_cases hat : a ≤ top
          · have e : a' = a := by omega
            rw [e] at h1 h2 ⊢
            exact (bs a).mpr (Or.inl (hok.anchorTop a hsy h1 h2))
          · have e : a' = top := by omega
            rw [e]; exact (bs top).mpr (Or.inr rfl)
      · intro a' ha' i hi hns
        change B.synced.map (min · top) = some a' at ha'
        rw [by'] at ha'
        show i ∈ B.unverified ∨ i ≤ a' ∨ cl i
        rw [bu]
        rcases (bs i).mp hi with h' | rfl
        · cases hsy : s.synced with
          | none => rw [hsy] at ha'; cases ha'
          | some a =>
            rw [hsy] at ha'; simp only [Option.map_some, Option.some.injEq] at ha'
            by_cases hat : a ≤ top
            · rcases hok.ghosts a hsy i h' hns with h3 | h3 | h3
              · exact Or.inl h3
              · exact Or.inr (Or.inl (by omega))
              · exact Or.inr (Or.inr h3)
            · exact Or.inr (Or.inl (by have := hle i h'; omega))
        · exact absurd htop hns
    · rename_i hA
      have hk : ∃ j ∈ s.stored, top < j := Classical.byContradiction fun hno => hA (List.all_eq_true.mpr fun j hj => by
        rcases (hTs j).mp hj with hj' | rfl
        · have : ¬ top < j := fun hlt => hno ⟨j, hj', hlt⟩
          simp only [decide_eq_true_eq]; omega
        · simp)
      generalize chTopClear m (channelResetHoles s) true top = B at bs bu bb by' bh ⊢
      have hXh : ∀ i ∈ c.server, B.hole i := fun i hi => bh i (hheld i hi) (Or.inr (Or.inl hk))
      refine { r1 := fun i hi _ => Or.inr (hXh i hi), above := ?_, owed := fun b _ hbs => Or.inr (Or.inl (hXh b hbs)),
               aboveOwed := ?_, anchorTop := ?_, ghosts := ?_, confGhosts := fun h => (hcg h).elim, top := hok.top }
      · intro a ha i hi hlt
        rw [by'] at ha
        rcases hok.above a ha i hi hlt with h' | h'
        · exact Or.inl ((bs i).mpr (Or.inl h'))
        · exact Or.inr (by rw [bb]; exact h')
      · intro b hb i hi hlt
        rw [bb] at hb
        rcases hok.aboveOwed b hb i hi hlt with h' | h'
        · exact Or.inl ((bs i).mpr (Or.inl h'))
        · exact Or.inr (by rw [bb]; exact h')
      · intro a ha h1 h2
        rw [by'] at ha; rw [bb] at h2
        exact (bs a).mpr (Or.inl (hok.anchorTop a ha h1 h2))
      · intro a ha i hi hns
        rw [by'] at ha; rw [bu]
        rcases (bs i).mp hi with h' | rfl
        · exact hok.ghosts a ha i h' hns
        · exact absurd htop hns
  | ahead top =>
    obtain ⟨htop, howed⟩ := hcond
    rw [channelResetStoreAll_ahead]
    obtain ⟨bs, bu, bb, _, bh⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0s] at bs bh; rw [h0u] at bu; rw [h0b] at bb
    generalize chTopClear m (channelResetHoles s) true top = B at bs bu bb bh ⊢
    have hXh : ∀ i ∈ c.server, (i < top ∨ ∃ j ∈ s.stored, top < j) → B.hole i := fun i hi hk =>
      bh i (hheld i hi) (hk.elim Or.inl fun h => Or.inr (Or.inl h))
    refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
             confGhosts := fun h => (hcg h).elim, top := hok.top }
    · intro i hi hle
      change i ≤ top at hle
      rcases Nat.lt_or_eq_of_le hle with hlt | heq
      · exact Or.inr (hXh i hi (Or.inl hlt))
      · exact Or.inl ((bs i).mpr (Or.inr heq))
    · intro a ha i hi hlt
      change some top = some a at ha
      simp only [Option.some.injEq] at ha; subst ha
      exact Or.inr (List.mem_filter.mpr ⟨by rw [bb]; exact howed i hi hlt, by simpa using hlt⟩)
    · intro b hb hbs
      change b ∈ B.behind.filter (top < ·) at hb
      rw [List.mem_filter, bb] at hb
      have hbt : top < b := by simpa using hb.2
      by_cases hk : ∃ j ∈ s.stored, top < j
      · exact Or.inr (Or.inl (hXh b hbs (Or.inr hk)))
      · refine Or.inr (Or.inr fun j hj => ?_)
        rcases (bs j).mp hj with hj | rfl
        · have : ¬ top < j := fun hlt => hk ⟨j, hj, hlt⟩
          omega
        · exact hbt
    · intro b hb i hi hlt
      change b ∈ B.behind.filter (top < ·) at hb
      rw [List.mem_filter, bb] at hb
      have hbt : top < b := by simpa using hb.2
      exact Or.inr (List.mem_filter.mpr ⟨by rw [bb]; exact howed i hi (by omega), by simpa using (show top < i by omega)⟩)
    · intro a ha _ _
      change some top = some a at ha
      simp only [Option.some.injEq] at ha; subst ha
      exact (bs top).mpr (Or.inr rfl)
    · intro a _ i hi _
      exact Or.inl (List.mem_append_right _ hi)
  | fresh top =>
    obtain ⟨htop, howed⟩ := hcond
    rw [channelResetStoreAll_fresh]
    obtain ⟨bs, bu, bb, _, bh⟩ := chTopClear_facts m (channelResetHoles s) true top
    rw [h0s] at bs bh; rw [h0u] at bu; rw [h0b] at bb
    generalize chTopClear m (channelResetHoles s) true top = B at bs bu bb bh ⊢
    have hXh : ∀ i ∈ c.server, (i < top ∨ ∃ j ∈ s.stored, top < j) → B.hole i := fun i hi hk =>
      bh i (hheld i hi) (hk.elim Or.inl fun h => Or.inr (Or.inl h))
    refine { r1 := ?_, above := ?_, owed := ?_, aboveOwed := ?_, anchorTop := ?_, ghosts := ?_,
             confGhosts := fun h => (hcg h).elim, top := hok.top }
    · intro i hi hle
      change i ≤ top at hle
      rcases Nat.lt_or_eq_of_le hle with hlt | heq
      · exact Or.inr (hXh i hi (Or.inl hlt))
      · exact Or.inl ((bs i).mpr (Or.inr heq))
    · intro a ha i hi hlt
      change some top = some a at ha
      simp only [Option.some.injEq] at ha; subst ha
      exact Or.inr (List.mem_filter.mpr ⟨by rw [bb]; exact howed i hi hlt, by simpa using hlt⟩)
    · intro b hb hbs
      change b ∈ B.behind.filter (top < ·) at hb
      rw [List.mem_filter, bb] at hb
      have hbt : top < b := by simpa using hb.2
      by_cases hk : ∃ j ∈ s.stored, top < j
      · exact Or.inr (Or.inl (hXh b hbs (Or.inr hk)))
      · refine Or.inr (Or.inr fun j hj => ?_)
        rcases (bs j).mp hj with hj | rfl
        · have : ¬ top < j := fun hlt => hk ⟨j, hj, hlt⟩
          omega
        · exact hbt
    · intro b hb i hi hlt
      change b ∈ B.behind.filter (top < ·) at hb
      rw [List.mem_filter, bb] at hb
      have hbt : top < b := by simpa using hb.2
      exact Or.inr (List.mem_filter.mpr ⟨by rw [bb]; exact howed i hi (by omega), by simpa using (show top < i by omega)⟩)
    · intro a ha _ _
      change some top = some a at ha
      simp only [Option.some.injEq] at ha; subst ha
      exact (bs top).mpr (Or.inr rfl)
    · intro a _ i hi hns
      left
      show i ∈ (if s.stored.isEmpty then B.unverified else B.unverified ++ B.stored)
      split
      · rename_i hemp
        exfalso
        rcases (bs i).mp hi with h' | rfl
        · rw [List.isEmpty_iff] at hemp; rw [hemp] at h'; cases h'
        · exact hns htop
      · exact List.mem_append_right _ hi

/-- A channel's account reset (`.channelReset`) keeps the anchor facts (`ChatOk.channelReset`): what it owes it owed, in
order; its anchor stays below the next id; and a channel left without an anchor finds every server id made after a
page's answer stored or owed as before, or owes every server id (`dropAnchor`). -/
theorem AnchorOk.channelReset {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hm : HMatch w') (h : AnchorOk w)
    {peer : Nat} {how : ChannelResetHow} {c : HChat} (hc : w.chat? peer = some c) (hrc : c.reconciles = false)
    (hcond : ChannelResetCond c.server (w.store peer) how)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.writeStore peer (channelResetStoreAll w.spacesOf (w.store peer) how)).stores)
    (hsent : w'.sentNewest = w.sentNewest) (hans : w'.answered = w.answered) (hgaps : w'.gaps = w.gaps + 1)
    (hclw : w'.cleared = w.cleared := by first | rfl | assumption | simp) :
    AnchorOk w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let s := w.store peer
  let X := channelResetStoreAll w.spacesOf s how
  have hst : ∀ q, w'.store q = if q = peer then X.raised else w.store q := fun q => by
    have hs' : w'.stores = (w.setStore peer X.raised).stores := hstores
    have : w'.store q = (w.setStore peer X.raised).store q := by simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hpos : ∀ i ∈ c.server, 0 < i := fun i hi' => hi.pos c hcm i hi'
  have hok := h.chat c hcm
  rw [hcp] at hok
  have htopc : ∀ i ∈ c.server, i ≤ topId := fun i hi' => hok.top i hi'
  obtain ⟨xk, xn, _, _⟩ :=
    channelResetStoreAll_keeps w.spacesOf s how c.server hcond (fun i hi' => ⟨hpos i hi', htopc i hi'⟩)
  obtain ⟨xu, xb, xsort, xa, xnone⟩ := channelResetStoreAll_more w.spacesOf s how c.server hcond
  have hX : ChatOk c X _ := ChatOk.channelReset w.spacesOf hok hrc hpos hcond
  have hunvX : ∀ i ∈ X.unverified, i ∈ X.stored := fun i hu => by
    rcases xu i hu with h' | h'
    · exact xk i (h.unverified peer i h')
    · exact h'
  have hXn : ∀ j ∈ X.stored, j < w.nextId := fun j hj => by
    rcases xn j hj with h' | h'
    · exact hi.storedFresh peer j h'
    · exact hi.fresh c hcm j h'
  have hcs : w.serverIds peer = c.server := by rw [← hcp]; exact serverIds_of_mem hi.nodup hcm
  have hsvW : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind]; exact xsort (h.sorted peer)) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_of_eq hnext.symm) (by rw [hsent, hnext]; exact h.sent) (by rw [hans]; exact h.recNewest)
    (fun r hr hgr i hi'' hle => ?_) (fun r hr hrc' hsy i hi'' hle => ?_)
  · have hc'0 := hc'
    rw [hchats] at hc'
    by_cases hdp : c'.peer = peer
    · have hdc := chat_unique hi.nodup hc hc' hdp
      subst hdc
      left
      exact ⟨hdp, ChatOk.raisedIn hm hc'0 (by rw [hst, hdp]; simp) (by rw [hclw]; exact hX) hunvX⟩
    · right
      exact ⟨hdp, hc'⟩
  · rw [raised_behind] at hb; rw [hnext]; exact h.bound peer b (xb b hb)
  · rw [hnext]
    exact raised_anchor_lt (xa w.nextId (h.synced peer) (fun i hi' => hi.fresh c hcm i hi')) hXn
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hunvX i hu
  · rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · rw [hans] at hr
    rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true] at hsy ⊢
      rw [raised_stored, raised_behind]
      have hi3 : i ∈ c.server := by rw [hsvW, hp, hcs] at hi''; exact hi''
      rcases xnone (raised_synced_none hsy) with ⟨hs0, hbe⟩ | hall
      · have hrw : w.reconciles r.entry.key.peer = false := by
          rw [hp, ← hcp, reconciles_of_mem hi.nodup hcm]; exact hrc
        have := h.afterNone r hr hrw (by rw [hp]; exact hs0) i (by rw [hp, hcs]; exact hi3) hle
        rw [hp] at this
        rcases this with h1 | h1
        · exact Or.inl (xk i h1)
        · exact Or.inr (by rw [hbe]; exact h1)
      · exact Or.inr (hall i hi3)
    · simp only [hp, ite_false] at hsy ⊢
      rw [hsvW] at hi''
      exact h.afterNone r hr (by rw [← reconciles_congr hchats]; exact hrc') hsy i hi'' hle

/-! ### The clears (P3 of the C4a.2 plan): the anchor facts -/

/-- `writeOther` for a clear's write: its owed ids a sublist of the store's, every owed server id still owed, and its marks
among the store's. -/
theorem AnchorOk.clearWrite {w : HistoryWorld} (h : AnchorOk w) {peer : Nat} {X : HStore}
    (hm : HMatch (w.setStore peer X.raised))
    (hchat : ∀ c ∈ w.chats, c.peer = peer → ChatOk c X (fun i => (peer, i) ∈ w.cleared))
    (hXb : X.behind.Sublist (w.store peer).behind)
    (hXbs : ∀ i ∈ w.serverIds peer, i ∈ (w.store peer).behind → i ∈ X.behind)
    (hXy : X.synced = none → (w.store peer).synced = none)
    (hXa : X.anchor < w.nextId) (hXst : ∀ j ∈ X.stored, j < w.nextId) (hXu : ∀ i ∈ X.unverified, i ∈ X.stored)
    (hXkeep : ∀ i ∈ w.serverIds peer, i ∈ (w.store peer).stored → i ∈ X.stored)
    (hXm : ∀ e ∈ X.marks, e ∈ (w.store peer).marks) : AnchorOk (w.setStore peer X.raised) := by
  have hst : ∀ q, (w.setStore peer X.raised).store q = if q = peer then X.raised else w.store q :=
    fun q => store_setStore w peer q X.raised
  refine h.update hst (fun c' hc' => ?_) (by rw [raised_behind]; exact (h.sorted peer).sublist hXb) (fun b hb => ?_) ?_
    (fun i hu => ?_) (Nat.le_refl _) h.sent h.recNewest (fun r hr hgr i hi' hle => ?_) (fun r hr hrc hsy i hi' hle => ?_)
    (hmarks := fun e he => Or.inl (by rw [raised_marks] at he; exact hXm e he))
  · by_cases hdp : c'.peer = peer
    · exact Or.inl ⟨hdp, ChatOk.raisedIn hm hc' (by rw [hst, hdp]; simp) (hchat c' hc' hdp) hXu⟩
    · exact Or.inr ⟨hdp, hc'⟩
  · rw [raised_behind] at hb
    exact h.bound peer b (hXb.subset hb)
  · exact raised_anchor_lt hXa hXst
  · rw [raised_unverified] at hu; rw [raised_stored]; exact hXu i hu
  · rw [hst]
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind]
      rw [hp] at hi'
      rcases h.after r hr hgr i (by rw [hp]; exact hi') hle with h' | h'
      · exact Or.inl (hXkeep i hi' (by rw [hp] at h'; exact h'))
      · exact Or.inr (hXbs i hi' (by rw [hp] at h'; exact h'))
    · simp only [hp, ite_false]; exact h.after r hr hgr i hi' hle
  · rw [hst] at hsy ⊢
    by_cases hp : r.entry.key.peer = peer
    · simp only [hp, ite_true, raised_stored, raised_behind] at hsy ⊢
      rw [hp] at hi'
      rcases h.afterNone r hr hrc (by rw [hp]; exact hXy (raised_synced_none hsy)) i (by rw [hp]; exact hi') hle
        with h' | h'
      · exact Or.inl (hXkeep i hi' (by rw [hp] at h'; exact h'))
      · exact Or.inr (hXbs i hi' (by rw [hp] at h'; exact h'))
    · simp only [hp, ite_false] at hsy ⊢; exact h.afterNone r hr hrc hsy i hi' hle


theorem clearTo_hole (s : HStore) (top i : Nat) : (s.clearTo top).hole i ↔ s.hole i ∧ ¬ (1 ≤ i ∧ i ≤ top) := by
  simp only [HStore.hole, clearTo_holes]; exact inHole_subtract _ _ _ _

theorem clearTo_anchor (s : HStore) (top : Nat) : (s.clearTo top).anchor = max s.anchor top := rfl

/-- The interactive clear's store keeps its chat's anchor facts: the server holds nothing at or below the top, and owes
every id above it. -/
theorem ChatOk.clearTo {c : HChat} {s : HStore} (h : ChatOk c s cl) {top : Nat}
    (hsrv : ∀ i ∈ c.server, top < i ∧ i ∈ s.behind) (hst : ∀ j ∈ s.stored, j ≤ top) : ChatOk c (s.clearTo top) cl where
  r1 := fun i hi hle => by
    right
    have ht := (hsrv i hi).1
    rw [clearTo_anchor] at hle
    have ha : i ≤ s.anchor := by omega
    rcases h.r1 i hi ha with hs | hh
    · exact absurd (hst i hs) (by omega)
    · exact (clearTo_hole s top i).mpr ⟨hh, by omega⟩
  above := fun a ha i hi hlt => by
    right; rw [clearTo_behind]; exact List.mem_filter.mpr ⟨(hsrv i hi).2, by simpa using (hsrv i hi).1⟩
  owed := fun b hb hbs => by
    right; right; intro j hj; rw [clearTo_stored] at hj; exact absurd hj List.not_mem_nil
  aboveOwed := fun b hb i hi hlt => by
    right; rw [clearTo_behind]; exact List.mem_filter.mpr ⟨(hsrv i hi).2, by simpa using (hsrv i hi).1⟩
  anchorTop := fun a ha has hab => by
    exfalso
    rw [clearTo_synced] at ha
    have hat := (hsrv a has).1
    have hamax : max s.anchor top = a := Option.some.inj ha
    have hsa : s.anchor = a := by omega
    have hsy : s.synced = some a := by
      unfold HStore.anchor at hsa
      cases hs : s.synced with
      | none => rw [hs] at hsa; simp at hsa; omega
      | some x => rw [hs] at hsa; simp at hsa; rw [hsa]
    exact absurd (hst a (h.anchorTop a hsy has (hsrv a has).2)) (by omega)
  ghosts := fun a ha i hi => by rw [clearTo_stored] at hi; exact absurd hi List.not_mem_nil
  confGhosts := fun hr i hi => by rw [clearTo_stored] at hi; exact absurd hi List.not_mem_nil
  top := h.top

/-- A claim-less clear's store keeps its chat's anchor facts: it deletes only ids the server does not have. -/
theorem ChatOk.clearIn {c : HChat} {s : HStore} (h : ChatOk c s cl) {m : Nat → List Space} {th : Option Nat}
    (hoff : ∀ i, i ∈ (match th with | none => s.stored | some t => s.threadIds m t) → i ∉ c.server) :
    ChatOk c (s.clearIn m th) cl := by
  have hkeep : ∀ i ∈ c.server, i ∈ s.stored → i ∈ (s.clearIn m th).stored := fun i hi hs =>
    (mem_clearIn_stored s m th i).mpr ⟨hs, fun hd => hoff i hd hi⟩
  have hsub : ∀ i ∈ (s.clearIn m th).stored, i ∈ s.stored := fun i hi => ((mem_clearIn_stored s m th i).mp hi).1
  have hy := clearIn_synced s m th
  have hb := clearIn_behind s m th
  have hanc : (s.clearIn m th).anchor = s.anchor := by simp [HStore.anchor, hy]
  exact
  { r1 := fun i hi hle => by
      rw [hanc] at hle
      rcases h.r1 i hi hle with hs | hh
      · exact Or.inl (hkeep i hi hs)
      · exact Or.inr (clearIn_hole s m th i hh)
    above := fun a ha i hi hlt => by
      rw [hy] at ha; rw [hb]
      rcases h.above a ha i hi hlt with hs | hs
      · exact Or.inl (hkeep i hi hs)
      · exact Or.inr hs
    owed := fun b hbm hbs => by
      rw [hb] at hbm
      rcases h.owed b hbm hbs with hs | hh | hlt
      · exact Or.inl (hkeep b hbs hs)
      · exact Or.inr (Or.inl (clearIn_hole s m th b hh))
      · exact Or.inr (Or.inr fun j hj => hlt j (hsub j hj))
    aboveOwed := fun b hbm i hi hlt => by
      rw [hb] at hbm ⊢
      rcases h.aboveOwed b hbm i hi hlt with hs | hs
      · exact Or.inl (hkeep i hi hs)
      · exact Or.inr hs
    anchorTop := fun a ha has hab => by
      rw [hy] at ha; rw [hb] at hab
      exact hkeep a has (h.anchorTop a ha has hab)
    ghosts := fun a ha i hi hns => by
      rw [hy] at ha
      have hi' := (mem_clearIn_stored s m th i).mp hi
      rcases h.ghosts a ha i hi'.1 hns with hu | hle
      · exact Or.inl ((mem_clearIn_unverified s m th i).mpr ⟨hu, hi'.2⟩)
      · exact Or.inr hle
    confGhosts := fun hr i hi hns hx => by
      have hi' := (mem_clearIn_stored s m th i).mp hi
      obtain ⟨h1, h2⟩ := h.confGhosts hr i hi'.1 hns (excuse_of hx (by xcl) (fun hb => by bh))
      refine ⟨?_, fun hn b hbm => h2 (by rw [← hy]; exact hn) b (by rw [← hb]; exact hbm)⟩
      rcases h1 with hh | hu
      · exact Or.inl (clearIn_hole s m th i hh)
      · exact Or.inr ((mem_clearIn_unverified s m th i).mpr ⟨hu, hi'.2⟩)
    top := h.top }


theorem clearIn_marks_sub (s : HStore) (m : Nat → List Space) (th : Option Nat) :
    ∀ e ∈ (s.clearIn m th).marks, e ∈ s.marks := by
  cases th with
  | none => intro e he; simp [HStore.clearIn, clearChat_marks] at he
  | some t => intro e he; simp only [HStore.clearIn, clearThread_marks, List.mem_filter] at he; exact he.1

theorem AnchorOk.clearedTo {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {peer top : Nat}
    (hf : ClearedToFacts w peer top) : AnchorOk (w.writeStore peer ((w.store peer).clearTo top)) := by
  have hw' := hi.clearedTo hf
  have hsrv : ∀ i ∈ w.serverIds peer, i ∈ ((w.store peer).clearTo top).behind := fun i hi' => by
    rw [clearTo_behind]; exact List.mem_filter.mpr ⟨(hf.server i hi').2, by simpa using (hf.server i hi').1⟩
  refine h.clearWrite hw'.agrees (fun c hc hcp => ?_) (by rw [clearTo_behind]; exact List.filter_sublist)
    (fun i hi' _ => hsrv i hi') (fun hy => by rw [clearTo_synced] at hy; cases hy) ?_
    (fun j hj => by rw [clearTo_stored] at hj; exact absurd hj List.not_mem_nil)
    (fun i hu => ?_) (fun i hi' hs => absurd (hf.stored i hs) (Nat.not_le.mpr (hf.server i hi').1))
    (fun e he => by rw [clearTo_marks] at he; exact absurd he List.not_mem_nil)
  · have hcs := serverIds_of_mem hi.nodup hc
    have hok := h.chat c hc
    rw [hcp] at hok
    exact hok.clearTo (fun i hi' => by rw [← hcs, hcp] at hi'; exact hf.server i hi') hf.stored
  · rw [clearTo_anchor]; exact Nat.max_lt.mpr ⟨h.synced peer, hf.next⟩
  · exact absurd ((clearTo_unverified _ _ i).mp hu).2 (fun hn => hn (h.unverified peer i ((clearTo_unverified _ _ i).mp hu).1))

theorem AnchorOk.clearIn {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {peer : Nat} {th : Option Nat}
    (hf : ClearFacts w peer th) : AnchorOk (w.writeStore peer ((w.store peer).clearIn w.spacesOf th)) := by
  have hw' := hi.clearIn hf
  have hoff : ∀ i, i ∈ (match th with | none => (w.store peer).stored | some t => (w.store peer).threadIds w.spacesOf t) →
      i ∉ w.serverIds peer := fun i hd => hf.off i (by rw [clearIds_eq]; exact hd)
  have hb := clearIn_behind (w.store peer) w.spacesOf th
  refine h.clearWrite hw'.agrees (fun c hc hcp => ?_) (by rw [hb]; exact List.Sublist.refl _) (fun i _ hbm => by rw [hb]; exact hbm)
    (fun hy => by rw [clearIn_synced] at hy; exact hy) ?_ (fun j hj => hi.storedFresh peer j ((mem_clearIn_stored _ _ _ j).mp hj).1)
    (fun i hu => ?_) (fun i hi' hs => (mem_clearIn_stored _ _ _ i).mpr ⟨hs, fun hd => hoff i hd hi'⟩)
    (clearIn_marks_sub _ _ _)
  · have hcs := serverIds_of_mem hi.nodup hc
    have hok := h.chat c hc
    rw [hcp] at hok
    exact hok.clearIn (fun i hd hs => hoff i hd (by rw [← hcp, hcs]; exact hs))
  · simp only [HStore.anchor, clearIn_synced]; exact h.synced peer
  · have hu' := (mem_clearIn_unverified _ _ _ i).mp hu
    exact (mem_clearIn_stored _ _ _ i).mpr ⟨h.unverified peer i hu'.1, hu'.2⟩

/-! ### A history's start (Task 6 of the C4a.2 plan): the anchor facts -/

/-- A store whose main history differs only by holes taken out over ids the server does not have (a stored one among
them unverified) keeps its chat's anchor facts. -/
theorem ChatOk.removeHoles {c : HChat} {s X : HStore} (h : ChatOk c s cl) (hst : X.stored = s.stored)
    (hu : X.unverified = s.unverified) (hb : X.behind = s.behind) (hy : X.synced = s.synced)
    (hrem : ∀ i, s.hole i → ¬ X.hole i → i ∉ c.server ∧ (i ∈ s.stored → i ∈ s.unverified)) : ChatOk c X cl := by
  have hanc : X.anchor = s.anchor := by simp [HStore.anchor, hy]
  have hkeep : ∀ i ∈ c.server, s.hole i → X.hole i := fun i hi hh =>
    Classical.byContradiction fun hn => (hrem i hh hn).1 hi
  exact
  { r1 := fun i hi hle => by
      rw [hanc] at hle; rw [hst]
      rcases h.r1 i hi hle with hs | hh
      · exact Or.inl hs
      · exact Or.inr (hkeep i hi hh)
    above := fun a ha i hi hlt => by rw [hy] at ha; rw [hst, hb]; exact h.above a ha i hi hlt
    owed := fun b hbm hbs => by
      rw [hb] at hbm; rw [hst]
      rcases h.owed b hbm hbs with hs | hh | hlt
      · exact Or.inl hs
      · exact Or.inr (Or.inl (hkeep b hbs hh))
      · exact Or.inr (Or.inr hlt)
    aboveOwed := fun b hbm i hi hlt => by rw [hb] at hbm ⊢; rw [hst]; exact h.aboveOwed b hbm i hi hlt
    anchorTop := fun a ha has hab => by rw [hy] at ha; rw [hb] at hab; rw [hst]; exact h.anchorTop a ha has hab
    ghosts := fun a ha i hi hns => by rw [hy] at ha; rw [hst] at hi; rw [hu]; exact h.ghosts a ha i hi hns
    confGhosts := fun hr i hi hns hx => by
      rw [hst] at hi
      obtain ⟨h1, h2⟩ := h.confGhosts hr i hi hns (excuse_of hx (by xcl) (fun hb => by bh))
      refine ⟨?_, fun hn b hbm => h2 (by rw [← hy]; exact hn) b (by rw [← hb]; exact hbm)⟩
      rcases h1 with hh | hv
      · by_cases hx : X.hole i
        · exact Or.inl hx
        · exact Or.inr (by rw [hu]; exact (hrem i hh hx).2 hi)
      · exact Or.inr (by rw [hu]; exact hv)
    top := h.top }

theorem AnchorOk.historyStart {w : HistoryWorld} (hi : HInv w) (h : AnchorOk w) {peer : Nat} {th : Option Nat}
    {id : Nat} (hf : HistoryStartFacts w peer th id) :
    AnchorOk (w.writeStore peer ((w.store peer).startAt ((w.store peer).startSpaces th) id)) := by
  have hw' := hi.historyStart hf
  refine h.clearWrite hw'.agrees (fun c hc hcp => ?_) (by rw [startAt_behind]; exact List.Sublist.refl _)
    (fun i _ hb => by rw [startAt_behind]; exact hb) (fun hy => by rw [startAt_synced] at hy; exact hy)
    (by simp only [HStore.anchor, startAt_synced]; exact h.synced peer)
    (fun j hj => by rw [startAt_stored] at hj; exact hi.storedFresh peer j hj)
    (fun i hu => by rw [startAt_unverified] at hu; rw [startAt_stored]; exact h.unverified peer i hu)
    (fun i _ hs => by rw [startAt_stored]; exact hs) (fun e he => by rw [startAt_marks] at he; exact he)
  have hcs := serverIds_of_mem hi.nodup hc
  have hok := h.chat c hc
  rw [hcp] at hok
  refine hok.removeHoles (startAt_stored _ _ _) (startAt_unverified _ _ _) (startAt_behind _ _ _)
    (startAt_synced _ _ _) (fun i hsh hnh => ?_)
  obtain ⟨hth, h1, h2⟩ := startAt_removed hsh hnh
  subst hth
  refine ⟨fun hs => ?_, fun hs => hf.ghosts rfl i hs (by omega)⟩
  have := hf.law i (by rw [← hcp, hcs]; exact hs) rfl; omega


/-- Every step keeps `AnchorOk`. -/
theorem AnchorOk.next {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (h : AnchorOk w) {c : HChoice}
    (hp : c.isPushBatch = false) (hn : w.next c = some w') : AnchorOk w' := by
  have same : ∀ {v : HistoryWorld}, v.stores = w.stores → v.chats = w.chats → v.nextId = w.nextId →
      v.sentNewest = w.sentNewest → v.answered = w.answered → v.gaps = w.gaps → v.cleared = w.cleared → AnchorOk v :=
    fun hs hc hn' hsn ha hg hclw => h.keep hc hn' hs (by rw [hsn, hn']; exact h.sent)
      (fun r hr => ⟨r, by rw [← ha]; exact hr, rfl, rfl, rfl, rfl⟩) hg
  have feed : ∀ (v : HistoryWorld) (x : History.Input Token), v.stores = w.stores → v.chats = w.chats →
      v.nextId = w.nextId → v.sentNewest = w.sentNewest → v.answered = w.answered → v.gaps = w.gaps →
      v.cleared = w.cleared → AnchorOk (v.feed x) := by
    intro v x hs hc hn' hsn ha hg hcl
    unfold HistoryWorld.feed; split
    · exact same hs hc hn' hsn ha hg hcl
    · exact same hs hc hn' hsn ha hg hcl
  cases c with
  | newMessages => simp [HChoice.isPushBatch] at hp
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact AnchorOk.perform (w := { w with effects := w.effects.eraseIdx i }) (hi.congr rfl rfl rfl rfl rfl rfl)
      (hgo.of (Nat.le_refl _) (fun r hr => ⟨r, hr, rfl⟩) (fun q hq => Or.inl hq)) (same rfl rfl rfl rfl rfl rfl rfl) e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, entry, b, sent⟩, hq, rfl⟩ := hn
    refine { chat := h.chat, sorted := h.sorted, bound := h.bound, synced := h.synced, unverified := h.unverified,
             sent := h.sent, recNewest := fun r hr => ?_, after := fun r hr hgr i hi' hle => ?_,
             afterNone := fun r hr hrc hsy i hi' hle => ?_, marks := h.marks }
    · simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact h.recNewest r hr
      · dsimp only
        cases hl : w.sentNewest.lookup token with
        | none => exact w.nextFor_gt _ _ hi.nextPos (Or.inr Nat.zero_lt_one)
        | some v =>
          simp only [Option.getD_some]
          exact w.nextFor_gt _ _ (h.sent _ (mem_of_lookup hl)) (Or.inr (Nat.lt_succ_self _))
    · simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact h.after r hr hgr i hi' hle
      · exact absurd hle (Nat.not_le.mpr (w.nextFor_gt _ _ ((hi.serverIds _).2 i hi').2 (Or.inl hi')))
    · simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact h.afterNone r hr hrc hsy i hi' hle
      · exact absurd hle (Nat.not_le.mpr (w.nextFor_gt _ _ ((hi.serverIds _).2 i hi').2 (Or.inl hi')))
  | fail i | refuse i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact same rfl rfl rfl rfl rfl rfl rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    cases hr : content.bind w.record? with
    | none => simp only [hr]; exact same rfl rfl rfl rfl rfl rfl rfl
    | some r =>
      simp only [hr]
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.keep rfl rfl rfl h.sent (setRecord_facts hrm rfl rfl rfl rfl) rfl
  | confirmFail i | refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact same rfl rfl rfl rfl rfl rfl rfl
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact feed _ x rfl rfl rfl rfl rfl rfl rfl
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact same rfl rfl rfl rfl rfl rfl rfl
  | want peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact feed _ _ rfl rfl rfl rfl rfl rfl rfl
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact feed _ _ rfl rfl rfl rfl rfl rfl rfl
  | validate peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact feed _ _ rfl rfl rfl rfl rfl rfl rfl
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact feed _ _ rfl rfl rfl rfl rfl rfl rfl
  | viewOn peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact same rfl rfl rfl rfl rfl rfl rfl
  | viewOff peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact same rfl rfl rfl rfl rfl rfl rfl
    · cases hn
  | newMessage peer =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i htop
      split at hn
      · rename_i hbe
        cases hn
        exact AnchorOk.viaMain rfl ((deliverAll_mainEq _ _ _).raised) hw'.agrees fun hm =>
          AnchorOk.inOrderNew hi hm h hc (by simpa using hbe) (by simpa using htop) rfl rfl rfl rfl rfl rfl
      · cases hn
        exact AnchorOk.owe hi h hc (by simpa using htop) rfl rfl rfl rfl rfl rfl
    · cases hn
  | delete peer id =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcd
      cases hn
      exact AnchorOk.delete hi hw'.agrees h (by simpa using hcd) rfl rfl rfl rfl rfl rfl
    · cases hn
  | gap peer lo hi' drop =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at hcond
      by_cases hf : (c.reconciles && (w.store peer).synced.isNone) = true
      · have hf' := hf
        simp only [Bool.and_eq_true, Option.isNone_iff_eq_none] at hf'
        simp only [hf, ↓reduceIte] at hw' ⊢
        simp only [hf'.1, ↓reduceIte] at hw' ⊢
        exact AnchorOk.viaMain rfl ((gappedAll_mainEq _ _ _ _).raised) hw'.agrees fun hm =>
          AnchorOk.gapFresh hi hgo hm h hc (fun x hx => by have := hcond.2 x hx; simpa using this)
            hcond.1.1.1 hf'.1 hf'.2 rfl rfl rfl rfl rfl rfl
      · simp only [hf, Bool.false_eq_true, ↓reduceIte] at hw' ⊢
        exact AnchorOk.viaMain rfl ((gappedAll_mainEq _ _ _ _).raised) hw'.agrees fun hm =>
          AnchorOk.gap hi hgo hm h hc (fun x hx => by have := hcond.2 x hx; simpa using this)
            (fun hr hsn => hf (by simp [hr, hsn])) rfl rfl rfl rfl rfl rfl
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      exact AnchorOk.owe hi h hc (by simpa using hcond) rfl rfl rfl rfl rfl rfl
    · cases hn
  | foreignWrite peer id =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem, decide_eq_true_eq] at hcond
      exact AnchorOk.viaMain rfl ((storeOutAllFresh_mainEq _ _ _).raised) hw'.agrees fun hm =>
        AnchorOk.foreignWrite hi hm h hcond.1 rfl rfl rfl rfl rfl rfl
    · cases hn
  | tooLong peer drop =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      exact AnchorOk.viaMain rfl ((tooLongWrite_mainEq _ _ _ _ _).raised) hw'.agrees fun hm =>
        AnchorOk.tooLong hi hgo hm h hc rfl rfl rfl rfl rfl rfl
    · rename_i hnr
      cases hn
      exact AnchorOk.accountReset hi hgo hw'.agrees h hc (by simpa using hnr) rfl rfl rfl rfl rfl rfl
  | resetPastNoTop peer =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      obtain ⟨hrc, hpast⟩ := resetPastNoTop_cond hcond
      exact AnchorOk.resetPastNoTop hi hgo hw'.agrees h hc hrc hpast rfl rfl rfl rfl rfl rfl
    · cases hn
  | resetPast peer top =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      obtain ⟨hrc, htop, hpast⟩ := resetPast_cond hcond
      exact AnchorOk.resetPast hi hgo hw'.agrees h hc hrc htop hpast rfl rfl rfl rfl rfl rfl
    · cases hn
  | channelReset peer how =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      obtain ⟨hrc, hen⟩ : c.reconciles = false ∧ channelResetEnabled c.server (w.store peer) how = true := by
        simpa using hcond
      exact AnchorOk.viaMain rfl ((channelResetWrite_mainEq _ _ _ _).raised) hw'.agrees fun hm =>
        AnchorOk.channelReset hi hgo hm h hc hrc (channelReset_cond hen) rfl rfl rfl rfl rfl rfl
    · cases hn
  | seed peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact h.setStoreMainEq (seedIn_mainEq _ _) (seedIn_marks _ _)
  | retag peer id e =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond
      cases hn
      have hf := retagOk_facts hcond
      have hme := joinSpaces_mainEq w (w.store peer) id e
      exact h.writeOther hi hw'.agrees rfl rfl rfl rfl (fun q hq => hq) rfl
        (fun c hc hcp => by subst hcp; exact (h.chat c hc).mainEq hme) hme.behind
        (fun hy => by rw [← hme.synced]; exact hy) (by rw [hme.anchor]; exact h.synced peer)
        (fun j hj => by rw [hme.stored] at hj; exact hi.storedFresh peer j hj)
        (fun i hu => by rw [hme.unverified] at hu; rw [hme.stored]; exact h.unverified peer i hu)
        (fun i _ hs => by rw [hme.stored]; exact hs) (by simp [HStore.joinSpaces])
    · cases hn
  | clearedTo peer top =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond; cases hn; exact h.clearedTo hi (clearedToOk_facts hcond)
    · cases hn
  | clear peer th =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond; cases hn; exact h.clearIn hi (clearOk_facts hcond)
    · cases hn
  | historyStart peer th id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond; cases hn; exact h.historyStart hi (historyStartOk_facts hcond)
    · cases hn
  | sentInPlace peer =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
      obtain ⟨⟨htop, hbe⟩, hrec⟩ := hcond
      exact AnchorOk.sentInPlace hi hw'.agrees h hc (by simpa using hbe) htop hrec rfl rfl rfl rfl rfl rfl
    · cases hn
  | dialogTop peer ns =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hn
    obtain ⟨c, hc, top, htop, rfl⟩ := hn
    exact AnchorOk.dialogTop hi h hc htop hw'.agrees
  | deliverOwed peer more =>
    have hw' := HInv.next hi hgo h hp hn
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
    · rename_i b rest hbr
      cases hn
      exact AnchorOk.viaMain rfl ((deliverAll_mainEq _ _ _).raised) hw'.agrees fun hm =>
        AnchorOk.deliverOwed hi hm h hc (by rw [hbr, List.take_append_drop]) rfl rfl rfl rfl rfl rfl
  | link peer sp id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
      · cases hn; exact feed _ _ rfl rfl rfl rfl rfl rfl rfl
    · cases hn
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact feed _ _ rfl rfl rfl rfl rfl rfl rfl

theorem hInv_initial (chats : List HChat) (nextId : Nat) (spaces : List (Nat × MsgSpaces))
    (hn : (chats.map (·.peer)).Nodup) (hpos : 0 < nextId)
    (hc : ∀ c ∈ chats, c.server.Pairwise (· < ·) ∧ ∀ i ∈ c.server, 0 < i ∧ i < nextId ∧ i ≤ topId) :
    HInv { chats, nextId, stores := [], spaces } := by
  have hst : ∀ p, ({ chats, nextId, stores := [], spaces } : HistoryWorld).store p = {} := fun p => rfl
  refine { nodup := hn, nextPos := hpos, sorted := fun c h => (hc c h).1, pos := fun c h i hi => ((hc c h).2 i hi).1,
           fresh := fun c h i hi => ((hc c h).2 i hi).2.1, storedFresh := ?_, deletedOff := ?_, agrees := ?_,
           ghosts := ?_, records := ?_, stale := ?_, clearedOff := fun q hq => by simp at hq }
  · intro p i h; rw [hst] at h; simp at h
  · intro p i h; simp at h
  · intro c h i hh _ _ hclr
    rw [hst] at hh ⊢
    simp only [HStore.hole, List.mem_singleton, exists_eq_left, not_and, Nat.not_le] at hh
    constructor
    · intro hi; have := (hc c h).2 i hi; have := hh this.1; omega
    · intro hi; simp at hi
  · intro c h _ i hi; rw [hst] at hi; simp at hi
  · intro r hr; simp at hr
  · intro r h; simp at h

/-- History's safety (M5 Task 3, Review Focus 1 and 2): every reachable world agrees with the server outside its holes
and unverified ids, whatever the machine plans: the host's guarded commit never reveals a stored id the server does not
have, nor hides one it has. -/

theorem anchorOk_initial (chats : List HChat) (nextId : Nat) (spaces : List (Nat × MsgSpaces)) (hpos : 0 < nextId)
    (hcp : ∀ c ∈ chats, ∀ i ∈ c.server, 0 < i ∧ i ≤ topId) : AnchorOk { chats, nextId, stores := [], spaces } where
  chat := fun c hc' => {
    top := fun i hi => (hcp c hc' i hi).2
    r1 := fun i hi hle => by
      have := (hcp c hc' i hi).1
      simp [HistoryWorld.store, HStore.anchor] at hle; omega
    above := fun a ha => by simp [HistoryWorld.store] at ha
    owed := fun b hb => by simp [HistoryWorld.store] at hb
    aboveOwed := fun b hb => by simp [HistoryWorld.store] at hb
    anchorTop := fun a ha => by simp [HistoryWorld.store] at ha
    ghosts := fun a ha => by simp [HistoryWorld.store] at ha
    confGhosts := fun _ i hi => by simp [HistoryWorld.store] at hi }
  sorted := fun p => by simp [HistoryWorld.store]
  bound := fun p b hb => by simp [HistoryWorld.store] at hb
  synced := fun p => by simp [HistoryWorld.store, HStore.anchor]; exact hpos
  unverified := fun p i hi => by simp [HistoryWorld.store] at hi
  sent := fun q hq => by simp at hq
  recNewest := fun r hr => by simp at hr
  after := fun r hr => by simp at hr
  afterNone := fun r hr => by simp at hr
  marks := fun p e he => by simp [HistoryWorld.store] at he

/-! ### A push of several messages: the moves it equals

The host stores a push of several messages of one chat as one in-order batch (the replay merges one update group's adds).
Onto a chat that owes nothing that is the world `missed` for each message, then a page of all of them, makes; onto one
that owes, `missed` for each. So its step keeps every invariant the moves keep (`newMessages_chain`). -/

/-- `w'` follows `w` by moves none of which is a push of several messages. -/
inductive HChain : HistoryWorld → HistoryWorld → Prop
  | refl (w : HistoryWorld) : HChain w w
  | step {w w₁ w' : HistoryWorld} (c : HChoice) : c.isPushBatch = false → w.next c = some w₁ → HChain w₁ w' →
      HChain w w'

theorem HChain.tail {w w₁ w' : HistoryWorld} (h : HChain w w₁) {c : HChoice} (hc : c.isPushBatch = false)
    (hn : w₁.next c = some w') : HChain w w' := by
  induction h with
  | refl => exact .step c hc hn (.refl _)
  | step c' hc' hn' _ ih => exact .step c' hc' hn' (ih hn)

theorem HChain.reachable {w w' : HistoryWorld} (h : HChain w w') (hr : HReachable w) : HReachable w' := by
  induction h with
  | refl => exact hr
  | step _ _ hn _ ih => exact ih (.step hr hn)

/-- The world after `k` messages of `peer`'s chat (`c`) the store does not hear of, from the next id up: the server
gains them, the store owes them. -/
def missedWorld (w : HistoryWorld) (peer : Nat) (c : HChat) (k : Nat) : HistoryWorld :=
  { w.setStore peer { w.store peer with behind := (w.store peer).behind ++ List.range' w.nextId k } with
    chats := w.chats.map (fun d => if d.peer == peer then { d with server := c.server ++ List.range' w.nextId k } else d),
    nextId := w.nextId + k }

theorem missedWorld_chat {w : HistoryWorld} {peer : Nat} {c : HChat} (hc : w.chat? peer = some c) (k : Nat) :
    (missedWorld w peer c k).chat? peer = some { c with server := c.server ++ List.range' w.nextId k } := by
  have hp := (chat?_mem hc).2
  have hf : ((fun d : HChat => d.peer == peer) ∘ fun d : HChat =>
      if d.peer == peer then { d with server := c.server ++ List.range' w.nextId k } else d) = fun d => d.peer == peer := by
    funext d; simp only [Function.comp]; split <;> simp_all
  simp only [missedWorld, HistoryWorld.chat?, List.find?_map, hf]
  simp only [HistoryWorld.chat?] at hc
  rw [hc]; simp [hp]

theorem missedWorld_store {w : HistoryWorld} {peer : Nat} {c : HChat} (k : Nat) :
    (missedWorld w peer c k).store peer = { w.store peer with behind := (w.store peer).behind ++ List.range' w.nextId k } :=
  store_setStore_same w peer _

theorem missedWorld_first {w : HistoryWorld} {peer : Nat} {c : HChat} (hc : w.chat? peer = some c)
    (htop : w.nextId ≤ topId) : w.next (.missed peer) = some (missedWorld w peer c 1) := by
  simp only [HistoryWorld.next, hc, Option.bind_some, htop, decide_true, ite_true]
  simp [missedWorld]

theorem missedWorld_succ {w : HistoryWorld} {peer : Nat} {c : HChat} (hc : w.chat? peer = some c) {k : Nat}
    (htop : w.nextId + k ≤ topId) :
    (missedWorld w peer c k).next (.missed peer) = some (missedWorld w peer c (k + 1)) := by
  have hn : (missedWorld w peer c k).nextId = w.nextId + k := rfl
  simp only [HistoryWorld.next, missedWorld_chat hc, Option.bind_some, hn, htop, decide_true, ite_true,
    missedWorld_store]
  cases w
  simp only [missedWorld, HistoryWorld.setStore, HistoryWorld.store, List.find?_cons, beq_self_eq_true, Option.map_some,
    Option.getD_some, List.map_map, List.filter_cons, bne_self_eq_false, Bool.false_eq_true, ite_false,
    List.filter_filter, Bool.and_self, List.range'_concat, Nat.one_mul, List.append_assoc, Nat.add_assoc,
    Option.some.injEq, HistoryWorld.mk.injEq, true_and, and_true]
  apply List.map_congr_left
  intro d _
  simp only [Function.comp]
  split <;> simp_all

theorem missed_chain {w : HistoryWorld} {peer : Nat} {c : HChat} (hc : w.chat? peer = some c) :
    ∀ k, w.nextId + k ≤ topId → HChain w (missedWorld w peer c (k + 1))
  | 0, htop => .step (.missed peer) rfl (missedWorld_first hc (by omega)) (.refl _)
  | k + 1, htop => (missed_chain hc k (by omega)).tail rfl (missedWorld_succ hc htop)

/-- A push of several messages is `missed` for each message, then (onto a chat that owes nothing) a page of all of
them: one `deliverAll` of the fresh ids, the batch the host stores. -/
theorem newMessages_chain {w w' : HistoryWorld} {peer more : Nat} (hn : w.next (.newMessages peer more) = some w') :
    HChain w w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i htop
    have hch := missed_chain hc more (by simpa using htop)
    split at hn
    · rename_i hbe
      have hbe' : (w.store peer).behind = [] := by simpa using hbe
      cases hn
      refine hch.tail (c := .deliverOwed peer more) rfl ?_
      have hb : (missedWorld w peer c (more + 1)).store peer =
          { w.store peer with behind := w.nextId :: List.range' (w.nextId + 1) more } := by
        rw [missedWorld_store, hbe']; rfl
      have htake : (w.nextId :: List.range' (w.nextId + 1) more).take (more + 1) = List.range' w.nextId (more + 1) := by
        rw [List.take_of_length_le (by simp)]; rfl
      have hdrop : (w.nextId :: List.range' (w.nextId + 1) more).drop (more + 1) = [] :=
        List.drop_of_length_le (by simp)
      have hfilter : (List.range' w.nextId (more + 1)).filter
          ({ c with server := c.server ++ List.range' w.nextId (more + 1) } : HChat).server.contains =
          List.range' w.nextId (more + 1) :=
        List.filter_eq_self.mpr fun i hi => by simp [hi]
      simp only [HistoryWorld.next, missedWorld_chat hc, Option.bind_some, hb, htake, hdrop, hfilter]
      have hs : ({ ({ w.store peer with behind := w.nextId :: List.range' (w.nextId + 1) more } : HStore) with
          behind := [] } : HStore) = w.store peer := by
        simp only; exact with_behind_nil hbe'
      rw [hs]
      have hsp : (missedWorld w peer c (more + 1)).spacesOf = w.spacesOf := rfl
      rw [hsp]
      cases w
      simp [missedWorld, HistoryWorld.writeStore, HistoryWorld.setStore, List.filter_filter]
    · cases hn
      exact hch
  · cases hn

theorem hInvAll_next {w w' : HistoryWorld} (h : HInv w ∧ GapsOk w ∧ AnchorOk w) {c : HChoice}
    (hp : c.isPushBatch = false) (hs : w.next c = some w') : HInv w' ∧ GapsOk w' ∧ AnchorOk w' :=
  ⟨h.1.next h.2.1 h.2.2 hp hs, h.2.1.next hs, h.2.2.next h.1 h.2.1 hp hs⟩

theorem hInvAll_chain {w w' : HistoryWorld} (hc : HChain w w') (h : HInv w ∧ GapsOk w ∧ AnchorOk w) :
    HInv w' ∧ GapsOk w' ∧ AnchorOk w' := by
  induction hc with
  | refl => exact h
  | step c hp hs _ ih => exact ih (hInvAll_next h hp hs)

/-- Every step keeps the three; a push of several messages as the moves it equals. -/
theorem hInvAll_step {w w' : HistoryWorld} (h : HInv w ∧ GapsOk w ∧ AnchorOk w) {c : HChoice}
    (hs : w.next c = some w') : HInv w' ∧ GapsOk w' ∧ AnchorOk w' := by
  cases hp : c.isPushBatch
  · exact hInvAll_next h hp hs
  · cases c <;> simp [HChoice.isPushBatch] at hp
    exact hInvAll_chain (newMessages_chain hs) h

theorem hInvAll_always {w : HistoryWorld} (h : HReachable w) : HInv w ∧ GapsOk w ∧ AnchorOk w := by
  induction h with
  | initial chats nextId spaces hn hpos hc =>
    exact ⟨hInv_initial chats nextId spaces hn hpos hc, { records := by simp, requests := by simp },
      anchorOk_initial chats nextId spaces hpos (fun c hc' i hi => ⟨((hc c hc').2 i hi).1, ((hc c hc').2 i hi).2.2⟩)⟩
  | step _ hs ih => exact hInvAll_step ih hs
  | kill _ ih =>
    refine ⟨ih.1.dropRecords rfl rfl rfl rfl rfl (fun r hr => by simp [HistoryWorld.killed] at hr),
      { records := by simp [HistoryWorld.killed], requests := by simp [HistoryWorld.killed] },
      ih.2.2.keep rfl rfl rfl ih.2.2.sent (fun r hr => by simp [HistoryWorld.killed] at hr) rfl⟩
  | launch _ _ ih =>
    exact ⟨ih.1.congr rfl rfl rfl rfl rfl rfl, ih.2.1.of (Nat.le_refl _) (fun r hr => ⟨r, hr, rfl⟩) fun q hq => Or.inl hq,
      ih.2.2.keep rfl rfl rfl ih.2.2.sent (fun r hr => ⟨r, hr, rfl, rfl, rfl, rfl⟩) rfl⟩

/-- G from the invariant's agreement: an id the store neither stores nor holes is not unverified (every unverified id
is stored), so it is owed (`HMatch`), and an owed id the server has is stored, holed or above every stored id. A stored
id outside holes and unverified ids is the server's: a channel's by `ghosts`, a confirming chat's, which owes nothing, by
`HMatch`. -/
theorem hAgrees_server_of {w : HistoryWorld} (hi : HInv w)
    (hunv : ∀ p, ∀ i ∈ (w.store p).unverified, i ∈ (w.store p).stored)
    (howed : ∀ c ∈ w.chats, ∀ b ∈ (w.store c.peer).behind, b ∈ c.server →
      b ∈ (w.store c.peer).stored ∨ (w.store c.peer).hole b ∨ ∀ j ∈ (w.store c.peer).stored, j < b) :
    ∀ c ∈ w.chats, ∀ i ∈ c.server,
      i ∈ (w.store c.peer).stored ∨ (w.store c.peer).hole i ∨ ∀ j ∈ (w.store c.peer).stored, j < i := by
  intro c hc i hi'
  by_cases hs : i ∈ (w.store c.peer).stored
  · exact Or.inl hs
  by_cases hh : (w.store c.peer).hole i
  · exact Or.inr (Or.inl hh)
  have hu : i ∉ (w.store c.peer).unverified := fun h => hs (hunv _ i h)
  by_cases hb : i ∈ (w.store c.peer).behind
  · exact howed c hc i hb hi'
  · have hcl : (c.peer, i) ∉ w.cleared := fun hcl =>
      (hi.clearedOff _ hcl).1 (by show i ∈ w.serverIds c.peer; rw [serverIds_of_mem hi.nodup hc]; exact hi')
    exact absurd ((hi.agrees c hc i hh hu hb hcl).mp hi') hs

theorem hAgrees_of {w : HistoryWorld} (hi : HInv w)
    (hunv : ∀ p, ∀ i ∈ (w.store p).unverified, i ∈ (w.store p).stored)
    (howed : ∀ c ∈ w.chats, ∀ b ∈ (w.store c.peer).behind, b ∈ c.server →
      b ∈ (w.store c.peer).stored ∨ (w.store c.peer).hole b ∨ ∀ j ∈ (w.store c.peer).stored, j < b)
    (hconf : ∀ c ∈ w.chats, c.reconciles = true → ∀ i ∈ (w.store c.peer).stored, i ∉ c.server →
      (w.store c.peer).hole i ∨ i ∈ (w.store c.peer).unverified) : HAgrees w := by
  intro c hc
  constructor
  · exact hAgrees_server_of hi hunv howed c hc
  · intro i hs
    by_cases hh : (w.store c.peer).hole i
    · exact Or.inl hh
    by_cases hu : i ∈ (w.store c.peer).unverified
    · exact Or.inr (Or.inl hu)
    refine Or.inr (Or.inr ?_)
    cases hr : c.reconciles
    · exact Classical.byContradiction fun hns => hu (hi.ghosts c hc hr i hs hns)
    · exact Classical.byContradiction fun hns => (hconf c hc hr i hs hns).elim hh hu

theorem hInv_always {w : HistoryWorld} (h : HReachable w) : HInv w ∧ GapsOk w :=
  ⟨(hInvAll_always h).1, (hInvAll_always h).2.1⟩

set_option maxHeartbeats 1000000 in
theorem HistoryWorld.next_cleared {w w' : HistoryWorld} {c : HChoice} (hn : w.next c = some w') :
    w'.cleared = w.cleared := by
  cases c <;> simp only [HistoryWorld.next] at hn <;>
    (repeat' (first | split at hn | (rw [Option.map_eq_some_iff] at hn; obtain ⟨_, _, hn⟩ := hn) | (rw [Option.bind_eq_some_iff] at hn; obtain ⟨_, _, hn⟩ := hn))) <;>
    first | (subst hn; simp; done) | (rw [← hn]; simp; done) | (injection hn with hn; subst hn; simp; done) | (cases hn; simp; done) | (cases hn; done) | (simp at hn; done)

/-- Reachable worlds keep no history-clear top: the ghost is the one world's, the history world's own moves never
write it. -/
theorem HReachable.cleared {w : HistoryWorld} (h : HReachable w) : w.cleared = [] := by
  induction h with
  | initial => rfl
  | step _ hn ih => rw [HistoryWorld.next_cleared hn, ih]
  | kill _ ih => simpa using ih
  | launch _ _ ih => simpa using ih

/-- G (no hidden gap, the no-hidden-gap design's Goal 2): in every reachable world, every server id a chat's store
neither stores nor holes is above every id it stores, whatever the machine plans. -/
theorem history_agrees_always {w : HistoryWorld} (h : HReachable w) : HAgrees w :=
  let all := hInvAll_always h
  hAgrees_of all.1 all.2.2.unverified (fun c hc b hb hbs => (all.2.2.chat c hc).owed b hb hbs)
    (fun c hc hr i hs hns => ((all.2.2.chat c hc).confGhosts hr i hs hns (Or.inl (by rw [HReachable.cleared h]; simp))).1)

end Model
