import Proofs.TopicList.Safety

/-!
The topic lists' coverage (M5c Task 3, the clause M4's `covered_always` states for the chat list):

- `tl_covered_always` (M4 has `covered_always`): every server topic is stored or below its peer's boundary, always.

The invariant `CovInv`: every answered page is still right for its hole (`TlPageOk`: a topic of its peer below its
boundary is stored, the page's thread, or below the page), through creations, moves and reads (the message domain
stores what they bring), deletions, and other pages' writes (which remove only deleted threads: `TlInv`). The account
reset's commit wipes the store and sets every boundary back to the top, which may be an answered page's hole again;
its page, answered before the reset, would write a boundary below topics the wipe dropped. The host's reset epoch
rules that out, and the world models it (`resetLists` drops the answered pages), so every boundary covers everything
after the reset and no page answered before it commits.
-/

namespace Model

open SyncCore SyncCore.TopicList

/-! ### The store's lists and boundaries -/

theorem lists_iff (s : TopicListStore) (p q : Nat) : s.lists p q = true ↔ ∃ u, s.find p q = some u := by
  unfold TopicListStore.lists; cases s.find p q <;> simp

theorem lists_merge {s : TopicListStore} {p q : Nat} (h : s.lists p q = true) (t : TlTopic) :
    (s.merge t).lists p q = true := by
  obtain ⟨u, hu⟩ := (lists_iff _ _ _).mp h
  obtain ⟨u', hu', _⟩ := find_merge hu t
  exact (lists_iff _ _ _).mpr ⟨u', hu'⟩

theorem lists_merge_self (s : TopicListStore) (t : TlTopic) : (s.merge t).lists t.peer t.thread = true := by
  unfold TopicListStore.merge
  split
  · rename_i old hold
    unfold TopicListStore.lists TopicListStore.find at *
    simp only
    rw [List.find?_map, merge_pred, hold]; rfl
  · rename_i hf
    unfold TopicListStore.lists TopicListStore.find at *
    simp [List.find?_append, hf]

theorem merge_boundaries (s : TopicListStore) (t : TlTopic) : (s.merge t).boundaries = s.boundaries := by
  unfold TopicListStore.merge; split <;> rfl

theorem boundaryOf_merge (s : TopicListStore) (t : TlTopic) (q : Nat) : (s.merge t).boundaryOf q = s.boundaryOf q := by
  unfold TopicListStore.boundaryOf; rw [merge_boundaries]

theorem boundaryOf_setBoundary (s : TopicListStore) (peer : Nat) (b : TlBoundary) (q : Nat) :
    (s.setBoundary peer b).boundaryOf q = if q = peer then b else s.boundaryOf q := by
  unfold TopicListStore.setBoundary TopicListStore.boundaryOf
  simp only [List.find?_cons]
  by_cases hq : q = peer
  · subst hq; simp
  · have hne : (peer == q) = false := by simpa using Ne.symm hq
    simp only [hne, hq, ↓reduceIte]
    rw [List.find?_filter]
    congr 2
    congr 1
    funext x
    by_cases hx : x.1 = q
    · simp [hx, hq]
    · simp [hx]

theorem tl_lists_write {s : TopicListStore} {p q : Nat} (h : s.lists p q = true) (hole : Hole) (page : TlPage)
    (removed : List Nat) (hn : ¬ (p = hole.peer ∧ q ∈ removed)) : (s.write hole page removed).lists p q = true := by
  have hr : (s.remove hole.peer removed).lists p q = true := by
    unfold TopicListStore.lists; rw [find_remove]; split
    · contradiction
    · exact h
  unfold TopicListStore.write
  cases page with
  | none => exact hr
  | some t => exact lists_merge hr t

theorem boundaryOf_write (s : TopicListStore) (hole : Hole) (page : TlPage) (removed : List Nat) (q : Nat) :
    (s.write hole page removed).boundaryOf q =
      if q = hole.peer then (match page with | some t => .at t.key | none => .complete) else s.boundaryOf q := by
  unfold TopicListStore.write
  cases page with
  | none => rw [boundaryOf_setBoundary]; rfl
  | some t => rw [boundaryOf_setBoundary, boundaryOf_merge]; rfl

theorem lists_write_self (s : TopicListStore) (hole : Hole) (p : TlTopic) (removed : List Nat) :
    (s.write hole (some p) removed).lists p.peer p.thread = true :=
  lists_merge_self _ p

/-! ### The invariant -/

/-- A page answered for hole `h` is still right for the server's topics now: each topic of `h`'s peer below `h`'s
boundary is stored, or is the page's topic's thread, or is below it. -/
def TlPageOk (topics : List TlTopic) (s : TopicListStore) (h : Hole) (page : TlPage) : Prop :=
  ∀ t ∈ topics, t.peer = h.peer → h.boundary.covers t.key = true → s.lists t.peer t.thread = true ∨
    ∃ p, page = some p ∧ p.peer = h.peer ∧ (t.thread = p.thread ∨ p.key.above t.key = true)

structure CovInv (w : TopicListWorld) : Prop where
  answered : ∀ e ∈ w.answered, TlPageOk w.topics w.store e.2.1 e.2.2
  covered : TopicListCovered w

theorem tlPageOf_ok {w : TopicListWorld} (hwf : TlTopic.wellFormed w.topics) (s : TopicListStore) (h : Hole) :
    TlPageOk w.topics s h (w.pageOf h) := by
  intro t ht hp hc
  have hk : ∀ a ∈ w.topics, ∀ b ∈ w.topics, (a.peer == h.peer && h.boundary.covers a.key) = true →
      (b.peer == h.peer && h.boundary.covers b.key) = true → a.key = b.key → a = b := by
    intro a ha b hb hpa hpb hkey
    simp only [Bool.and_eq_true, beq_iff_eq] at hpa hpb
    refine eq_of_pairs hwf.1 ha hb (hpa.1.trans hpb.1.symm) ?_
    rw [← hwf.2 a ha, ← hwf.2 b hb, hkey]
  obtain ⟨r, hr, hdr⟩ := highestTopic_spec hk t ht (by simp [hp, hc])
  have hrp := (highestTopic_mem hr).2
  simp only [Bool.and_eq_true, beq_iff_eq] at hrp
  refine Or.inr ⟨r, hr, hrp.1, ?_⟩
  rcases hdr with rfl | habove
  · exact Or.inl rfl
  · exact Or.inr habove

/-- The store keeps every server topic it lists. -/
def Keeps (topics : List TlTopic) (s s' : TopicListStore) : Prop :=
  ∀ t ∈ topics, s.lists t.peer t.thread = true → s'.lists t.peer t.thread = true

theorem TlPageOk.mono {topics : List TlTopic} {s s' : TopicListStore} {h : Hole} {page : TlPage}
    (hp : TlPageOk topics s h page) (hk : Keeps topics s s') : TlPageOk topics s' h page :=
  fun t ht hpe hc => (hp t ht hpe hc).imp_left (hk t ht)

/-- A step whose server topics are stored, or are old ones under their old (peer, thread, key), and whose store keeps
what it listed and its boundaries. -/
theorem CovInv.transfer {w w' : TopicListWorld} (ci : CovInv w)
    (hT : ∀ t' ∈ w'.topics, w'.store.lists t'.peer t'.thread = true ∨
      ∃ u ∈ w.topics, u.peer = t'.peer ∧ u.thread = t'.thread ∧ u.key = t'.key)
    (hK : Keeps w.topics w.store w'.store) (hB : ∀ q, w'.store.boundaryOf q = w.store.boundaryOf q)
    (hA : ∀ e ∈ w'.answered, e ∈ w.answered) : CovInv w' where
  answered := by
    intro e he t' ht' hp hc
    rcases hT t' ht' with hl | ⟨u, hu, hup, hut, huk⟩
    · exact Or.inl hl
    · rcases ci.answered e (hA e he) u hu (hup.trans hp) (huk ▸ hc) with hl | ⟨p, hpg, hpp, hpr⟩
      · left; rw [← hup, ← hut]; exact hK u hu hl
      · exact Or.inr ⟨p, hpg, hpp, by rw [← hut, ← huk]; exact hpr⟩
  covered := by
    intro t' ht'
    rcases hT t' ht' with hl | ⟨u, hu, hup, hut, huk⟩
    · exact Or.inl hl
    · rcases ci.covered u hu with hl | hc
      · left; rw [← hup, ← hut]; exact hK u hu hl
      · right; rw [hB, ← hup, ← huk]; exact hc

/-- The same topics and store. -/
theorem CovInv.same {w w' : TopicListWorld} (ci : CovInv w) (ht : w'.topics = w.topics) (hs : w'.store = w.store)
    (hA : ∀ e ∈ w'.answered, e ∈ w.answered) : CovInv w' :=
  ci.transfer (fun t' h => Or.inr ⟨t', ht ▸ h, rfl, rfl, rfl⟩) (fun t _ h => hs ▸ h) (fun q => by rw [hs]) hA

/-- A guarded commit's write keeps every server topic covered: it removes only deleted threads, and its page is right
for its hole, the store's boundary for the hole's peer. -/
theorem CovInv.write {w : TopicListWorld} (ci : CovInv w) (hi : TlInv w) {k : Token} {hole : Hole} {page : TlPage}
    (he : (k, hole, page) ∈ w.answered) (hb : w.store.boundaryOf hole.peer = hole.boundary) {removed : List Nat}
    (hdel : ∀ x ∈ removed, (hole.peer, x) ∈ w.deleted) (ans : List (Token × Hole × TlPage))
    (hA : ∀ e ∈ ans, e ∈ w.answered) :
    CovInv { w with store := w.store.write hole page removed, answered := ans } := by
  have hK : Keeps w.topics w.store (w.store.write hole page removed) := by
    intro t ht hl
    refine tl_lists_write hl hole page removed fun ⟨hp, hx⟩ => hi.live t ht ?_
    rw [hp]; exact hdel _ hx
  have hpk := ci.answered _ he
  refine { answered := fun e he' => (ci.answered e (hA e he')).mono hK, covered := ?_ }
  intro t ht
  rcases ci.covered t ht with hl | hc
  · exact Or.inl (hK t ht hl)
  · show _ ∨ ((w.store.write hole page removed).boundaryOf t.peer).covers t.key = true
    rw [boundaryOf_write]
    split
    · rename_i hp
      rw [hp, hb] at hc
      rcases hpk t ht hp hc with hl | ⟨p, rfl, hpp, hpr⟩
      · exact Or.inl (hK t ht hl)
      · rcases hpr with hth | habove
        · left; rw [hp, ← hpp, hth]; exact lists_write_self _ _ _ _
        · right; simpa [TlBoundary.covers] using habove
    · exact Or.inr hc

theorem tl_feed_fields (w : TopicListWorld) (x : Input Token) :
    (w.feed x).topics = w.topics ∧ (w.feed x).store = w.store ∧ (w.feed x).answered = w.answered := by
  unfold TopicListWorld.feed; split <;> exact ⟨rfl, rfl, rfl⟩

theorem CovInv.feed {w : TopicListWorld} (ci : CovInv w) (x : Input Token) : CovInv (w.feed x) := by
  obtain ⟨h1, h2, h3⟩ := tl_feed_fields w x
  exact ci.same h1 h2 (fun e he => h3 ▸ he)

theorem CovInv.next {w w' : TopicListWorld} (ci : CovInv w) (hi : TlInv w) {c : TlChoice} (h : w.next c = some w') :
    CovInv w' := by
  cases c with
  | perform i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.effects := List.mem_of_getElem? he
    cases e with
    | commit τ plan =>
      have hrem := hi.effects _ hmem
      simp only [TopicListWorld.performEffect]
      split
      · rename_i k hole page hf
        split
        · rename_i hc
          simp only [Bool.and_eq_true, beq_iff_eq] at hc
          obtain ⟨rfl, hb⟩ := hc
          exact ci.write hi (List.mem_of_find?_eq_some hf) hb hrem _ (fun x hx => (List.mem_filter.mp hx).1)
            |>.same rfl rfl (fun _ h => h)
        · exact ci.same rfl rfl (fun x hx => (List.mem_filter.mp hx).1)
      · exact ci.same rfl rfl (fun x hx => (List.mem_filter.mp hx).1)
    | send => exact ci.same rfl rfl (fun _ h => h)
    | confirm => exact ci.same rfl rfl (fun _ h => h)
    | startTimer => exact ci.same rfl rfl (fun _ h => h)
    | cancel => exact ci.same rfl rfl (fun _ h => h)
  | answer i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    refine { answered := ?_, covered := ci.covered }
    intro e he
    simp only [List.mem_append, List.mem_singleton] at he
    rcases he with he | rfl
    · exact ci.answered e he
    · exact tlPageOf_ok hi.wf _ _
  | fail i | answerConfirm i | failConfirm i | fire i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ci.same rfl rfl (fun _ h => h)
  | deliver i =>
    simp only [TopicListWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact (ci.same rfl rfl (fun _ h => h) : CovInv { w with inbox := w.inbox.eraseIdx i }).feed x
    · cases h
  | want peer =>
    simp only [TopicListWorld.next] at h
    split at h
    · split at h
      · cases h; exact ci.feed _
      · cases h
    · cases h
  | unwant =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ci.feed _
  | viewOn peer | viewOff peer =>
    simp only [TopicListWorld.next] at h
    split at h <;> cases h <;> exact ci.same rfl rfl (fun _ h => h)
  | create peer thread =>
    simp only [TopicListWorld.next, TopicListWorld.brought] at h
    split at h
    · cases h
    · cases h
      refine ci.transfer ?_ (fun t _ hl => lists_merge hl _) (fun q => boundaryOf_merge _ _ _) (fun _ h => h)
      intro t' ht'
      simp only [List.mem_append, List.mem_singleton] at ht'
      rcases ht' with ht' | rfl
      · exact Or.inr ⟨t', ht', rfl, rfl, rfl⟩
      · exact Or.inl (lists_merge_self _ _)
  | move peer thread =>
    simp only [TopicListWorld.next, TopicListWorld.brought, Option.map_eq_some_iff] at h
    obtain ⟨t0, _, rfl⟩ := h
    refine ci.transfer ?_ (fun t _ hl => lists_merge hl _) (fun q => boundaryOf_merge _ _ _) (fun _ h => h)
    intro t' ht'
    obtain ⟨u, hu, rfl⟩ := List.mem_map.mp ht'
    split
    · exact Or.inl (lists_merge_self _ _)
    · exact Or.inr ⟨u, hu, rfl, rfl, rfl⟩
  | read peer thread readId =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    have hT : ∀ t' ∈ w.topics.map (fun u : TlTopic => if u.peer == peer && u.thread == thread then { u with readId }
        else u), ∃ u ∈ w.topics, u.peer = t'.peer ∧ u.thread = t'.thread ∧ u.key = t'.key := by
      intro t' ht'
      obtain ⟨u, hu, rfl⟩ := List.mem_map.mp ht'
      refine ⟨u, hu, ?_⟩
      split <;> exact ⟨rfl, rfl, rfl⟩
    split
    · exact ci.transfer (fun t' ht' => Or.inr (hT t' ht')) (fun t _ hl => lists_merge hl _)
        (fun q => boundaryOf_merge _ _ _) (fun _ h => h)
    · exact ci.transfer (fun t' ht' => Or.inr (hT t' ht')) (fun t _ hl => hl) (fun q => rfl) (fun _ h => h)
  | delete peer thread =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h
      exact ci.transfer (fun t' ht' => Or.inr ⟨t', (List.mem_filter.mp ht').1, rfl, rfl, rfl⟩) (fun t _ hl => hl)
        (fun q => rfl) (fun _ h => h)
    · cases h

theorem CovInv.afterMain {w : TopicListWorld} (ci : CovInv w) (main : World) (c : Choice) :
    CovInv (w.afterMain main c) := by
  unfold TopicListWorld.afterMain
  split
  · exact ci.same rfl rfl (fun e he => by simp [TopicListWorld.killed] at he)
  · split
    · exact ci.same rfl rfl (fun _ h => h)
    · exact ci
  · split
    · refine { answered := fun e he => by simp [TopicListWorld.resetLists] at he, covered := fun t _ => Or.inr ?_ }
      simp [TopicListWorld.resetLists, TopicListStore.boundaryOf, TlBoundary.covers]
    · exact ci
  · split
    · refine { answered := fun e he => ?_, covered := fun t _ => Or.inr ?_ }
      · simp [TopicListWorld.resetLists, TopicListWorld.launched] at he
      · simp [TopicListWorld.resetLists, TopicListWorld.launched, TopicListStore.boundaryOf, TlBoundary.covers]
    · exact ci
  · exact ci

/-! ### The coverage -/

theorem covInv_always {w : TWorld} (h : TReachable w) : CovInv w.tl := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit topics nextDate =>
    exact { answered := fun _ he => by simp at he,
            covered := fun _ _ => Or.inr (by simp [TopicListStore.boundaryOf, TlBoundary.covers]) }
  | fresh shape baseDate limits policy ptsTotalLimit resetPage topics nextDate =>
    exact { answered := fun _ he => by simp at he,
            covered := fun _ _ => Or.inr (by simp [TopicListStore.boundaryOf, TlBoundary.covers]) }
  | step hr hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      exact ih.afterMain _ c
    | tl c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨tl, htl, rfl⟩ := hc
      exact ih.next (tlInv_always hr) htl

/-- Every server topic is stored or below its peer's boundary, always. -/
theorem tl_covered_always {w : TWorld} (h : TReachable w) : TopicListCovered w.tl := (covInv_always h).covered

end Model
