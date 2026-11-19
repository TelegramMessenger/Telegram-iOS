import Proofs.History.Liveness

/-!
Revalidation's liveness (M5b Task 4): from every reachable world whose core runs, quiescent steps reach one where every
viewed chat has no hole and nothing to revalidate (`history_revalidated_reachable`). The measure is lexicographic: the
viewed holes' summed length (`hV`) first, then `vV`, the viewed chats' ids to validate (`HStore.toValidate`) plus twice
what a page sent before a gap can still write (`staleW`: a stale commit marks at most its page unverified, and a
request sent before a gap answers at most its limit). No quiescent step raises the pair; a drain settles; from a settled
world without holes a viewed chat's revalidation fill takes its highest id out of `toValidate`, so `vV` drops.
-/

namespace Model

open SyncCore SyncCore.History

/-! ### Two facts of every reachable world: an unverified id is stored, and a chat is viewed once -/

def UnvOk (w : HistoryWorld) : Prop := ∀ p, ∀ i ∈ (w.store p).unverified, i ∈ (w.store p).stored

theorem UnvOk.congr {w w' : HistoryWorld} (h : UnvOk w) (hs : w'.stores = w.stores) : UnvOk w' := by
  intro p i hi
  have : w'.store p = w.store p := by simp [HistoryWorld.store, hs]
  rw [this] at hi ⊢; exact h p i hi

theorem UnvOk.setStore {w : HistoryWorld} (h : UnvOk w) (p : Nat) {st : HStore}
    (hst : ∀ i ∈ st.unverified, i ∈ st.stored) : UnvOk (w.setStore p st) := by
  intro q i hi
  rw [store_setStore] at hi ⊢
  by_cases hq : q = p
  · simp only [hq, ite_true] at hi ⊢; exact hst i hi
  · simp only [hq, ite_false] at hi ⊢; exact h q i hi

theorem validateStore_unv {s : HStore} (hs : ∀ i ∈ s.unverified, i ∈ s.stored) (page gone found : List Nat) :
    ∀ i ∈ (validateStore s page gone found).unverified, i ∈ (validateStore s page gone found).stored := by
  intro i hi
  simp only [validateStore, List.mem_filter, Bool.and_eq_true, Bool.not_eq_true'] at hi
  simp only [validateStore, List.mem_append, List.mem_filter, Bool.not_eq_true']
  exact Or.inl ⟨hs i hi.1, hi.2.2⟩

theorem staleStore_unv {s : HStore} (hs : ∀ i ∈ s.unverified, i ∈ s.stored) (page : List Nat) (closed : Nat × Nat) :
    ∀ i ∈ (staleStore s page page closed).unverified, i ∈ (staleStore s page page closed).stored := by
  intro i hi
  simp only [staleStore, List.mem_append] at hi ⊢
  rcases hi with hi | hi
  · exact Or.inl (hs i hi)
  · by_cases h : i ∈ s.stored
    · exact Or.inl h
    · exact Or.inr (List.mem_filter.mpr ⟨hi, by simpa using h⟩)

theorem commitStore_unv {s : HStore} (hs : ∀ i ∈ s.unverified, i ∈ s.stored) (page gone : List Nat) (ok : Bool)
    (closed : Nat × Nat) :
    ∀ i ∈ (commitStore s page gone ok closed).unverified, i ∈ (commitStore s page gone ok closed).stored := by
  intro i hi
  simp only [commitStore, List.mem_filter, Bool.not_eq_true'] at hi
  simp only [commitStore, List.mem_append, List.mem_filter, Bool.not_eq_true']
  exact Or.inl ⟨hs i hi.1, hi.2⟩

theorem UnvOk.commit {w : HistoryWorld} (h : UnvOk w) (t : Token) (plan : Plan Token) : UnvOk (w.commit t plan) := by
  unfold HistoryWorld.commit
  split
  · exact h.congr rfl
  · dsimp only
    split
    · split
      · exact h.congr rfl
      · exact (h.setStore _ (validateStore_unv (h _) _ _ _)).congr rfl
    split
    · split
      · exact (h.setStore _ (staleStore_unv (h _) _ _)).congr rfl
      · exact h.congr rfl
    · exact (h.setStore _ (commitStore_unv (h _) _ _ _ _)).congr rfl

theorem UnvOk.perform {w : HistoryWorld} (h : UnvOk w) (e : History.Effect Token) : UnvOk (w.performEffect e) := by
  cases e with
  | commit t plan => exact h.commit t plan
  | readCandidates t entry closed ids content =>
    obtain ⟨an, cs, _, heq⟩ := readCandidates_shape w t entry closed ids content
    rw [heq]; exact h.congr rfl
  | confirm t entry batch content =>
    obtain ⟨an, _, heq⟩ := confirm_shape w t entry batch content
    rw [heq]; exact h.congr rfl
  | send => exact h.congr rfl
  | startTimer => exact h.congr rfl
  | cancel => exact h.congr rfl

theorem UnvOk.feed {w : HistoryWorld} (h : UnvOk w) (x : History.Input Token) : UnvOk (w.feed x) :=
  h.congr (feed_stores w x).1

theorem UnvOk.next {w w' : HistoryWorld} (h : UnvOk w) {c : HChoice} (hn : w.next c = some w') : UnvOk w' := by
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact (h.congr (w' := { w with effects := w.effects.eraseIdx i }) rfl).perform e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases content.bind w.record? <;> exact h.congr rfl
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact (h.congr (w' := { w with inbox := w.inbox.eraseIdx i }) rfl).feed x
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl
  | want peer =>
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
  | validate peer =>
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
  | viewOn peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact h.congr rfl
  | viewOff peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.congr rfl
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c, _, rfl⟩ := hn
    refine (h.setStore peer fun i hi => ?_).congr rfl
    exact List.mem_append.mpr (Or.inl (h peer i hi))
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      refine (h.setStore peer fun i hi => ?_).congr rfl
      simp only [List.mem_filter] at hi ⊢
      exact ⟨h peer i hi.1, hi.2⟩
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
      refine (h.setStore peer fun i hi => ?_).congr rfl
      dsimp only at hi ⊢
      split at hi
      · exact h peer i hi
      · rcases List.mem_append.mp hi with hi | hi
        · exact h peer i hi
        · exact (List.mem_filter.mp hi).1
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
      refine (h.setStore peer fun i hi => ?_).congr rfl
      exact h peer i hi
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      refine (h.setStore peer fun i hi => ?_).congr rfl
      exact List.mem_append.mpr (Or.inl (h peer i hi))
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
      refine (h.setStore peer fun i hi => ?_).congr rfl
      simp only [tooLongStore, List.mem_append] at hi ⊢
      rcases hi with hi | hi
      · exact Or.inl (h peer i hi)
      · exact Or.inl hi
    · cases hn

theorem unvOk_always {w : HistoryWorld} (h : HReachable w) : UnvOk w := by
  induction h with
  | initial chats nextId _ _ _ => intro p i hi; simp [HistoryWorld.store] at hi
  | step _ hs ih => exact ih.next hs
  | kill _ ih => exact ih.congr rfl
  | launch _ _ ih => exact ih.congr rfl

/-- A chat is viewed once. -/
theorem viewing_nodup {w : HistoryWorld} (h : HReachable w) : w.viewing.Nodup := by
  induction h with
  | initial => exact List.nodup_nil
  | @step w c w' hr hs ih =>
    cases c with
    | viewOn peer =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs
      · rename_i hc
        cases hs
        simp only [Bool.or_eq_true, not_or] at hc
        exact List.nodup_cons.mpr ⟨by simpa using hc.1, ih⟩
    | viewOff peer =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih.filter _
      · cases hs
    | fail i =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨_, _, rfl⟩ := hs; exact ih
    | confirmFail i =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨_, _, rfl⟩ := hs; exact ih
    | newMessage peer =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨_, _, rfl⟩ := hs; exact ih
    | delete peer id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | gap peer lo hi' drop =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | missed peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | foreignWrite peer id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | tooLong peer drop =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | _ => rw [(quiescent_holes (holesOk_always hr) rfl hs).2]; exact ih
  | kill _ ih => exact ih
  | launch _ _ ih => exact ih

/-! ### What pages sent before a gap can still write -/

/-- Twice the ids of each token's first record (the one `record?` finds) not sent under the gaps `g`; `seen` holds the
tokens already met. -/
def firstW (g : Nat) : List PageRec → List Token → Nat
  | [], _ => 0
  | r :: rest, seen =>
    (if seen.contains r.token || r.gaps == g then 0 else 2 * r.ids.length) + firstW g rest (r.token :: seen)

/-- Twice the limit of each request sent before a gap: what its answer's page can hold. -/
def reqW (g : Nat) (reqs : List (Token × Entry × Bounds × Nat)) : Nat :=
  (reqs.map fun q => if q.2.2.2 == g then 0 else 2 * q.2.2.1.limit).sum

def staleW (w : HistoryWorld) : Nat := firstW w.gaps w.answered [] + reqW w.gaps w.requests

theorem firstW_congr (g : Nat) : ∀ (l : List PageRec) (seen seen' : List Token),
    (∀ y ∈ l.map (·.token), seen.contains y = seen'.contains y) → firstW g l seen = firstW g l seen'
  | [], _, _, _ => rfl
  | x :: rest, seen, seen', h => by
    simp only [firstW]
    have hx := h x.token (by simp)
    rw [hx, firstW_congr g rest (x.token :: seen) (x.token :: seen') (fun y hy => by
      simp only [List.contains_cons]; rw [h y (by simp only [List.map_cons, List.mem_cons]; exact Or.inr hy)])]

theorem firstW_indep {g : Nat} {l : List PageRec} {t : Token} (ht : t ∉ l.map (·.token)) (seen : List Token) :
    firstW g l (t :: seen) = firstW g l seen :=
  firstW_congr g l _ _ fun y hy => by
    have : y ≠ t := fun h => ht (h ▸ hy)
    simp [this]

/-- A record appended weighs at most its own stale weight. -/
theorem firstW_append (g : Nat) (r : PageRec) : ∀ (l : List PageRec) (seen : List Token),
    firstW g (l ++ [r]) seen ≤ firstW g l seen + (if r.gaps == g then 0 else 2 * r.ids.length)
  | [], seen => by
    simp only [List.nil_append, firstW, Nat.add_zero, Nat.zero_add]
    by_cases h1 : r.gaps = g <;> simp [h1] <;> split <;> omega
  | x :: rest, seen => by
    simp only [List.cons_append, firstW]
    have := firstW_append g r rest (x.token :: seen)
    omega

/-- Records of a token already met weigh nothing, whatever replaces them. -/
theorem firstW_map_seen (g : Nat) (r' : PageRec) : ∀ (l : List PageRec) (seen : List Token),
    r'.token ∈ seen →
    firstW g (l.map fun q => if q.token == r'.token then r' else q) seen = firstW g l seen
  | [], _, _ => rfl
  | x :: rest, seen, hs => by
    simp only [List.map_cons, firstW]
    by_cases hx : x.token = r'.token
    · have hc : seen.contains r'.token = true := by simpa using hs
      simp only [hx, beq_self_eq_true, ite_true, hc, Bool.true_or]
      rw [firstW_map_seen g r' rest _ (List.mem_cons_self), firstW_congr g rest (r'.token :: seen) (x.token :: seen)
        (fun y _ => by simp [hx])]
    · have hne : (x.token == r'.token) = false := by simpa using hx
      simp only [hne, Bool.false_eq_true, ite_false]
      rw [firstW_map_seen g r' rest _ (List.mem_cons_of_mem _ hs)]

/-- `setRecord` keeps the weight when the record it replaces first has its gaps and ids. -/
theorem firstW_map (g : Nat) (r' : PageRec) : ∀ (l : List PageRec) (seen : List Token),
    (∀ q, l.find? (·.token == r'.token) = some q → q.gaps = r'.gaps ∧ q.ids = r'.ids) →
    firstW g (l.map fun q => if q.token == r'.token then r' else q) seen = firstW g l seen
  | [], _, _ => rfl
  | x :: rest, seen, h => by
    simp only [List.map_cons, firstW]
    by_cases hx : x.token = r'.token
    · obtain ⟨hg, hi⟩ := h x (by simp [hx])
      simp only [hx, beq_self_eq_true, ite_true]
      rw [firstW_map_seen g r' rest _ List.mem_cons_self, hg, hi]
    · have hne : (x.token == r'.token) = false := by simpa using hx
      simp only [hne, Bool.false_eq_true, ite_false]
      rw [firstW_map g r' rest _ (fun q hq => h q (by simp [hne, hq]))]

theorem firstW_filter_le (g : Nat) (t : Token) : ∀ (l : List PageRec) (seen : List Token),
    firstW g (l.filter (·.token != t)) seen ≤ firstW g l seen
  | [], _ => Nat.le_refl _
  | x :: rest, seen => by
    by_cases hx : x.token = t
    · have hf : (x.token != t) = false := by simp [hx]
      simp only [List.filter_cons, hf, Bool.false_eq_true, ite_false, firstW]
      have hnot : t ∉ (rest.filter (·.token != t)).map (·.token) := by simp
      rw [← firstW_indep hnot seen]
      have := firstW_filter_le g t rest (t :: seen)
      rw [← hx] at this ⊢
      omega
    · have hf : (x.token != t) = true := by simpa using hx
      simp only [List.filter_cons, hf, ite_true, firstW]
      have := firstW_filter_le g t rest (x.token :: seen)
      omega

/-- Dropping a token's records drops its first record's weight. -/
theorem firstW_filter_lt (g : Nat) (t : Token) : ∀ (l : List PageRec) (seen : List Token) (r : PageRec),
    l.find? (·.token == t) = some r → t ∉ seen → r.gaps ≠ g →
    firstW g (l.filter (·.token != t)) seen + 2 * r.ids.length ≤ firstW g l seen
  | [], _, _, h, _, _ => by simp at h
  | x :: rest, seen, r, h, hs, hg => by
    by_cases hx : x.token = t
    · have hxr : x = r := by simp [hx] at h; exact h
      subst hxr
      have hf : (x.token != t) = false := by simp [hx]
      have hc : seen.contains x.token = false := by simpa [hx] using hs
      have hgb : (x.gaps == g) = false := by simpa using hg
      simp only [List.filter_cons, hf, Bool.false_eq_true, ite_false, firstW, hc, hgb, Bool.false_or]
      have hnot : t ∉ (rest.filter (·.token != t)).map (·.token) := by simp
      rw [← firstW_indep hnot seen]
      have := firstW_filter_le g t rest (t :: seen)
      rw [← hx] at this ⊢
      omega
    · have hf : (x.token != t) = true := by simpa using hx
      have hne : (x.token == t) = false := by simpa using hx
      simp only [List.find?_cons, hne] at h
      simp only [List.filter_cons, hf, ite_true, firstW]
      have := firstW_filter_lt g t rest (x.token :: seen) r h (by simp [List.mem_cons]; exact ⟨fun h' => hx h'.symm, hs⟩) hg
      omega

theorem reqW_filter (g : Nat) (p : Token × Entry × Bounds × Nat → Bool) :
    ∀ l, reqW g (l.filter p) ≤ reqW g l
  | [] => Nat.le_refl _
  | x :: rest => by
    have := reqW_filter g p rest
    simp only [reqW, List.filter_cons] at this ⊢
    split <;> simp only [List.map_cons, List.sum_cons] <;> omega

theorem reqW_eraseIdx (g : Nat) : ∀ (l : List (Token × Entry × Bounds × Nat)) (i : Nat) (q : Token × Entry × Bounds × Nat),
    l[i]? = some q → reqW g (l.eraseIdx i) + (if q.2.2.2 == g then 0 else 2 * q.2.2.1.limit) = reqW g l
  | [], _, _, h => by simp at h
  | x :: rest, 0, q, h => by
    simp at h; subst h
    simp only [reqW, List.eraseIdx_cons_zero, List.map_cons, List.sum_cons]; omega
  | x :: rest, i + 1, q, h => by
    simp only [List.getElem?_cons_succ] at h
    have := reqW_eraseIdx g rest i q h
    simp only [reqW, List.eraseIdx_cons_succ, List.map_cons, List.sum_cons] at this ⊢
    omega

theorem pageOf_length (S : List Nat) (d : Direction) (b : Bounds) : (pageOf S d b).length ≤ b.limit := by
  unfold pageOf
  split
  · split
    · exact List.length_take_le _ _
    · simp only [List.length_reverse]; exact List.length_take_le _ _
  · simp only [List.length_append, List.length_reverse, List.length_take]
    exact Nat.le_trans (Nat.add_le_add (Nat.min_le_left _ _) (Nat.min_le_left _ _)) (by omega)

/-! ### The ids to validate -/

def uCount (s : HStore) : Nat := s.toValidate.length

/-- The viewed chats' ids to validate. -/
def uV (w : HistoryWorld) : Nat := (w.viewing.map fun p => uCount (w.store p)).sum

def vV (w : HistoryWorld) : Nat := uV w + staleW w

theorem filter_mono_sublist {p q : Nat → Bool} : ∀ (l : List Nat), (∀ x ∈ l, p x = true → q x = true) →
    (l.filter p).Sublist (l.filter q)
  | [], _ => List.Sublist.slnil
  | x :: rest, h => by
    have ih := filter_mono_sublist rest (fun y hy => h y (List.mem_cons_of_mem _ hy))
    simp only [List.filter_cons]
    by_cases hp : p x = true
    · simp only [hp, ite_true, h x List.mem_cons_self hp]; exact ih.cons_cons x
    · simp only [hp, Bool.false_eq_true, ite_false]
      split
      · exact ih.cons x
      · exact ih

theorem filter_or_length {p q : Nat → Bool} : ∀ (l : List Nat),
    (l.filter fun x => p x || q x).length ≤ (l.filter p).length + (l.filter q).length
  | [] => Nat.le_refl _
  | x :: rest => by
    have := filter_or_length (p := p) (q := q) rest
    simp only [List.filter_cons]
    by_cases hp : p x = true <;> by_cases hq : q x = true <;> simp [hp, hq] <;> omega

theorem sublist_length_lt {l m : List Nat} (h : l.Sublist m) {x : Nat} (hx : x ∈ m) (hn : x ∉ l) :
    l.length < m.length := by
  rcases Nat.lt_or_eq_of_le h.length_le with h' | h'
  · exact h'
  · exact absurd ((h.eq_of_length h') ▸ hx) hn

/-- A commit that stores its page and deletes some stored ids, drops tags and opens no hole leaves no more to validate,
and less when an id to validate loses its tag. -/
theorem toValidate_sublist {s s' : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored) {page gone : List Nat}
    (hst : s'.stored = (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i)
    (hunv : ∀ i ∈ s'.unverified, i ∈ s.unverified) (hh : ∀ i, s'.inHole i = s.inHole i) :
    s'.toValidate.Sublist s.toValidate := by
  unfold HStore.toValidate
  rw [hst, List.filter_append]
  have hB : (page.filter fun i => !s.stored.contains i).filter
      (fun i => s'.unverified.contains i && !s'.inHole i && decide (0 < i) && decide (i ≤ topId)) = [] := by
    rw [List.filter_eq_nil_iff]
    intro i hi
    have hns : i ∉ s.stored := by simpa using (List.mem_filter.mp hi).2
    have : i ∉ s'.unverified := fun h => hns (hu i (hunv i h))
    simp [this]
  rw [hB, List.append_nil]
  refine (List.Sublist.filter _ List.filter_sublist).trans (filter_mono_sublist _ fun i _ h => ?_)
  simp only [Bool.and_eq_true, List.contains_iff_mem, Bool.not_eq_true', decide_eq_true_eq] at h ⊢
  exact ⟨⟨⟨hunv i h.1.1.1, by rw [← hh i]; exact h.1.1.2⟩, h.1.2⟩, h.2⟩

theorem uCount_le {s s' : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored) {page gone : List Nat}
    (hst : s'.stored = (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i)
    (hunv : ∀ i ∈ s'.unverified, i ∈ s.unverified) (hh : ∀ i, s'.inHole i = s.inHole i) : uCount s' ≤ uCount s :=
  (toValidate_sublist hu hst hunv hh).length_le

theorem uCount_validate {s : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored) (page gone found : List Nat) :
    uCount (validateStore s page gone found) ≤ uCount s :=
  uCount_le hu rfl (fun _ hi => (List.mem_filter.mp hi).1) (fun _ => rfl)

theorem uCount_commit {s : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored) (page gone : List Nat) (ok : Bool)
    (closed : Nat × Nat) (hh : ∀ i, (commitStore s page gone ok closed).inHole i = s.inHole i) :
    uCount (commitStore s page gone ok closed) ≤ uCount s :=
  uCount_le hu rfl (fun _ hi => (List.mem_filter.mp hi).1) hh

/-- A stale page's store adds at most twice its page to what there is to validate. -/
theorem uCount_stale {s : HStore} (hn : s.stored.Nodup) (page : List Nat) (closed : Nat × Nat)
    (hh : ∀ i, (staleStore s page page closed).inHole i = s.inHole i) :
    uCount (staleStore s page page closed) ≤ uCount s + 2 * page.length := by
  unfold uCount HStore.toValidate
  have hsd : (staleStore s page page closed).stored = s.stored ++ page.filter (fun i => !s.stored.contains i) := rfl
  have hud : (staleStore s page page closed).unverified = s.unverified ++ page := rfl
  rw [hsd, List.filter_append, List.length_append]
  have hB := (List.filter_sublist (p := fun i => (staleStore s page page closed).unverified.contains i &&
      !(staleStore s page page closed).inHole i && decide (0 < i) && decide (i ≤ topId))
    (l := page.filter fun i => !s.stored.contains i)).length_le
  have hB' := (List.filter_sublist (p := fun i => !s.stored.contains i) (l := page)).length_le
  have hA := filter_mono_sublist (p := fun i => (staleStore s page page closed).unverified.contains i &&
      !(staleStore s page page closed).inHole i && decide (0 < i) && decide (i ≤ topId))
    (q := fun i => (s.unverified.contains i && !s.inHole i && decide (0 < i) && decide (i ≤ topId)) ||
      page.contains i) s.stored (fun i _ h => by
        rw [hud, hh i] at h
        simp only [Bool.and_eq_true, Bool.or_eq_true, List.contains_iff_mem, List.mem_append, Bool.not_eq_true',
          decide_eq_true_eq] at h ⊢
        rcases h.1.1.1 with h' | h'
        · exact Or.inl ⟨⟨⟨h', h.1.1.2⟩, h.1.2⟩, h.2⟩
        · exact Or.inr h')
  have hor := filter_or_length (p := fun i => s.unverified.contains i && !s.inHole i && decide (0 < i) &&
    decide (i ≤ topId)) (q := fun i => page.contains i) s.stored
  have hpg : (s.stored.filter fun i => page.contains i).length ≤ page.length :=
    List.Nodup.length_le_of_subset (hn.sublist List.filter_sublist) (fun i hi => by
      simpa using (List.mem_filter.mp hi).2)
  have := hA.length_le
  omega

theorem sum_update {f g : Nat → Nat} {p : Nat} (h : ∀ q, q ≠ p → f q = g q) : ∀ (l : List Nat), l.Nodup → p ∈ l →
    (l.map f).sum + g p = (l.map g).sum + f p
  | [], _, hp => by simp at hp
  | x :: rest, hn, hp => by
    simp only [List.map_cons, List.sum_cons]
    obtain ⟨hx, hn'⟩ := List.nodup_cons.mp hn
    by_cases hxp : x = p
    · subst hxp
      have : (rest.map f).sum = (rest.map g).sum :=
        congrArg List.sum (List.map_congr_left fun q hq => h q fun h' => hx (h' ▸ hq))
      omega
    · have := sum_update h rest hn' (by rcases List.mem_cons.mp hp with h' | h'; exact absurd h'.symm hxp; exact h')
      rw [h x hxp]; omega

/-- A step that changes only `p`'s store (its holes shrink), the records and the requests, with the views kept. -/
theorem vV_step {w w' : HistoryWorld} (hn : w.viewing.Nodup) {p : Nat} (hview : w'.viewing = w.viewing)
    (hother : ∀ q, q ≠ p → w'.store q = w.store q)
    (hle : ∀ q, holeLen (w'.store q).holes ≤ holeLen (w.store q).holes)
    (hcase : holeLen (w'.store p).holes < holeLen (w.store p).holes ∨ ∀ i, (w'.store p).inHole i = (w.store p).inHole i)
    (hcount : (∀ i, (w'.store p).inHole i = (w.store p).inHole i) →
      uCount (w'.store p) + staleW w' ≤ uCount (w.store p) + staleW w)
    (hstale : staleW w' ≤ staleW w) :
    hV w' < hV w ∨ vV w' ≤ vV w := by
  by_cases hp : p ∈ w.viewing
  · rcases hcase with hlt | heq
    · exact Or.inl (hV_lt hview hp hle hlt)
    · right
      have hc := hcount heq
      have hs := sum_update (f := fun q => uCount (w'.store q)) (g := fun q => uCount (w.store q)) (p := p)
        (fun q hq => by simp only [hother q hq]) w.viewing hn hp
      unfold vV uV; rw [hview]
      omega
  · right
    have : uV w' = uV w := by
      unfold uV; rw [hview]
      exact congrArg List.sum (List.map_congr_left fun q hq => by rw [hother q fun h => hp (h ▸ hq)])
    unfold vV; omega

theorem vV_congr {w w' : HistoryWorld} (hs : w'.stores = w.stores) (hv : w'.viewing = w.viewing)
    (hst : staleW w' ≤ staleW w) : vV w' ≤ vV w := by
  have : uV w' = uV w := by unfold uV; rw [hv]; simp [HistoryWorld.store, hs]
  unfold vV; omega

/-- Subtracting a range from a store's holes either shortens them or leaves every id's hole as it was. -/
theorem subtract_case {holes : List (Nat × Nat)} (hw : ∀ h ∈ holes, h.1 ≤ h.2) {a b : Nat} (hab : a ≤ b) :
    holeLen (subtractRange holes a b) < holeLen holes ∨
      ∀ i, ((subtractRange holes a b).any fun h => h.1 ≤ i && i ≤ h.2) = holes.any fun h => h.1 ≤ i && i ≤ h.2 := by
  by_cases hx : ∃ h ∈ holes, ∃ i, h.1 ≤ i ∧ i ≤ h.2 ∧ a ≤ i ∧ i ≤ b
  · obtain ⟨h, hm, i, h1, h2, h3, h4⟩ := hx
    exact Or.inl (subtract_len_lt hw hab hm h1 h2 h3 h4)
  · right
    intro i
    have key := inHole_subtract holes a b i
    apply Bool.eq_iff_iff.mpr
    simp only [List.any_eq_true, Bool.and_eq_true, decide_eq_true_eq]
    rw [key]
    constructor
    · exact fun h => h.1
    · intro h
      refine ⟨h, fun hab' => hx ?_⟩
      obtain ⟨g, hg, g1, g2⟩ := h
      exact ⟨g, hg, i, g1, g2, hab'.1, hab'.2⟩

theorem find_of_record {w : HistoryWorld} {t : Token} {r : PageRec} (h : w.record? t = some r) :
    w.answered.find? (·.token == r.token) = some r := by
  have := (record?_mem h).2
  rw [this]; exact h

theorem staleW_filter (w : HistoryWorld) (t : Token) :
    firstW w.gaps (w.answered.filter (·.token != t)) [] ≤ firstW w.gaps w.answered [] :=
  firstW_filter_le _ _ _ _

/-- A commit raises neither measure: it shortens a viewed hole, or leaves no more to validate (a stale page's ids it
marks are paid for by its record's weight). -/
theorem vV_commit {w : HistoryWorld} (hh : HolesOk w) (hu : UnvOk w) (hn : w.viewing.Nodup) (t : Token)
    (plan : Plan Token) : hV (w.commit t plan) < hV w ∨ vV (w.commit t plan) ≤ vV w := by
  have hle := holesLe_commit hh t plan
  revert hle
  unfold HistoryWorld.commit
  split
  · intro _; exact Or.inr (vV_congr rfl rfl (Nat.le_refl _))
  · rename_i r hr
    have hfind := find_of_record (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
    have hw := fun h hm => (hh.holes r.entry.key.peer h hm).2.1
    dsimp only
    split
    · split
      · intro _
        exact Or.inr (vV_congr rfl rfl (Nat.add_le_add_right (staleW_filter w r.token) _))
      · intro hle
        refine vV_step (p := r.entry.key.peer) hn rfl (fun q hq => ?_) hle (Or.inr fun i => ?_) (fun _ => ?_)
          (Nat.add_le_add_right (staleW_filter w r.token) _)
        · show (w.setStore _ _).store q = _
          rw [store_setStore]; simp [hq]
        · show ((w.setStore _ _).store _).inHole i = _
          rw [store_setStore_same]; rfl
        · have := staleW_filter w r.token
          show uCount ((w.setStore _ _).store _) + (firstW w.gaps (w.answered.filter (·.token != r.token)) [] +
            reqW w.gaps w.requests) ≤ _
          rw [store_setStore_same]
          exact Nat.add_le_add (uCount_validate (hu _) _ _ _) (by unfold staleW; omega)
    split
    · split
      · rename_i hgap hok
        simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, decide_eq_true_eq] at hok
        have hab : plan.closed.1 ≤ plan.closed.2 := hok.1.2
        intro hle
        have hlt := firstW_filter_lt w.gaps r.token w.answered [] r hfind (by simp) (by simpa using hgap)
        have hpl : (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)).length ≤ r.ids.length :=
          List.filter_sublist.length_le
        refine vV_step (p := r.entry.key.peer) hn rfl (fun q hq => ?_) hle ?_ (fun heq => ?_) ?_
        · show (w.setStore _ _).store q = _
          rw [store_setStore]; simp [hq]
        · show holeLen ((w.setStore _ _).store _).holes < _ ∨ ∀ i, ((w.setStore _ _).store _).inHole i = _
          rw [store_setStore_same]
          exact subtract_case hw hab
        · have hc := uCount_stale (hh.stored r.entry.key.peer)
            (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) plan.closed
            (fun i => by
              have : ((w.setStore r.entry.key.peer (staleStore (w.store r.entry.key.peer)
                  (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
                  (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) plan.closed)).store
                  r.entry.key.peer).inHole i = (w.store r.entry.key.peer).inHole i := heq i
              rw [store_setStore_same] at this; exact this)
          show uCount ((w.setStore _ _).store _) + (firstW w.gaps (w.answered.filter (·.token != r.token)) [] +
            reqW w.gaps w.requests) ≤ _
          rw [store_setStore_same]
          unfold staleW; omega
        · show firstW w.gaps (w.answered.filter (·.token != r.token)) [] + reqW w.gaps w.requests ≤ _
          unfold staleW; omega
      · intro _
        exact Or.inr (vV_congr rfl rfl (Nat.add_le_add_right (staleW_filter w r.token) _))
    · intro hle
      refine vV_step (p := r.entry.key.peer) hn rfl (fun q hq => ?_) hle ?_ (fun heq => ?_) (Nat.add_le_add_right (staleW_filter w r.token) _)
      · show (w.setStore _ _).store q = _
        rw [store_setStore]; simp [hq]
      · show holeLen ((w.setStore _ _).store _).holes < _ ∨ ∀ i, ((w.setStore _ _).store _).inHole i = _
        rw [store_setStore_same]
        simp only [commitStore, HStore.inHole]
        split
        · rename_i hok
          simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq] at hok
          exact subtract_case hw hok.2
        · exact Or.inr fun i => rfl
      · have := staleW_filter w r.token
        have heq' : ∀ i, ((w.setStore r.entry.key.peer (commitStore (w.store r.entry.key.peer)
            (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD [])
            (w.closeOk r plan.closed) plan.closed)).store r.entry.key.peer).inHole i =
            (w.store r.entry.key.peer).inHole i := heq
        show uCount ((w.setStore _ _).store _) + (firstW w.gaps (w.answered.filter (·.token != r.token)) [] +
          reqW w.gaps w.requests) ≤ _
        rw [store_setStore_same] at heq' ⊢
        exact Nat.add_le_add (uCount_commit (hu _) _ _ _ _ heq') (by unfold staleW; omega)

theorem staleW_setRecord {w : HistoryWorld} {t : Token} {r r' : PageRec} (hr : w.record? t = some r)
    (ht : r'.token = r.token) (hg : r'.gaps = r.gaps) (hi : r'.ids = r.ids) :
    staleW (w.setRecord r') = staleW w := by
  unfold staleW HistoryWorld.setRecord
  dsimp only
  rw [firstW_map]
  intro q hq
  rw [ht, find_of_record hr] at hq
  cases hq
  exact ⟨hg.symm, hi.symm⟩

theorem vV_perform {w : HistoryWorld} (hh : HolesOk w) (hu : UnvOk w) (hn : w.viewing.Nodup)
    (e : History.Effect Token) : hV (w.performEffect e) < hV w ∨ vV (w.performEffect e) ≤ vV w := by
  cases e with
  | commit t plan => exact vV_commit hh hu hn t plan
  | send t entry b =>
    right; refine vV_congr rfl rfl ?_
    simp [staleW, reqW, HistoryWorld.performEffect, List.map_append]
  | startTimer => exact Or.inr (vV_congr rfl rfl (Nat.le_refl _))
  | cancel t =>
    right; refine vV_congr rfl rfl ?_
    simp only [staleW, HistoryWorld.performEffect]
    exact Nat.add_le_add_left (reqW_filter _ _ _) _
  | readCandidates t entry closed ids content =>
    right
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      refine vV_congr rfl rfl (Nat.le_of_eq ?_)
      show staleW (w.setRecord _) = _
      exact staleW_setRecord (Option.bind_eq_some_iff.mp hr |>.choose_spec.2) rfl rfl rfl
    · exact vV_congr rfl rfl (Nat.le_refl _)
  | confirm t entry batch content =>
    right
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      refine vV_congr rfl rfl (Nat.le_of_eq ?_)
      show staleW (w.setRecord _) = _
      exact staleW_setRecord (Option.bind_eq_some_iff.mp hr |>.choose_spec.2) rfl rfl rfl
    · exact vV_congr rfl rfl (Nat.le_refl _)

theorem feed_requests (w : HistoryWorld) (x : History.Input Token) : (w.feed x).requests = w.requests := by
  unfold HistoryWorld.feed; split <;> rfl

theorem vV_feed (w : HistoryWorld) (x : History.Input Token) : vV (w.feed x) ≤ vV w := by
  obtain ⟨_, _, hs, _, hg, ha⟩ := hFeed_fields w x
  refine vV_congr hs (feed_stores w x).2 (Nat.le_of_eq ?_)
  unfold staleW; rw [hg, ha, feed_requests]

/-- No quiescent step raises the pair (`hV`, `vV`). -/
theorem vStep {w w' : HistoryWorld} (hr : HReachable w) {c : HChoice} (hq : c.quiescent = true)
    (hn : w.next c = some w') : hV w' < hV w ∨ vV w' ≤ vV w := by
  have hh := holesOk_always hr
  have hu := unvOk_always hr
  have hnd := viewing_nodup hr
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact vV_perform (w := { w with effects := w.effects.eraseIdx i }) ⟨hh.holes, hh.stored, hh.ids⟩ (hu.congr rfl) hnd e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, entry, b, sent⟩, hqi, rfl⟩ := hn
    right
    refine vV_congr rfl rfl ?_
    unfold staleW
    dsimp only
    have h1 := firstW_append w.gaps { token, gaps := sent, entry, b, ids := pageOf (w.serverIds entry.key.peer) entry.direction b, total := serverTotal (w.serverIds entry.key.peer), offset := serverOffset (w.serverIds entry.key.peer) entry.direction, next := w.nextId } w.answered []
    have h2 := reqW_eraseIdx w.gaps w.requests i _ hqi
    have h3 := pageOf_length (w.serverIds entry.key.peer) entry.direction b
    dsimp only at h1 h2
    by_cases hs : sent = w.gaps
    · subst hs; simp only [beq_self_eq_true, ite_true] at h1 h2; omega
    · have : (sent == w.gaps) = false := by simpa using hs
      simp only [this, Bool.false_eq_true, ite_false] at h1 h2; omega
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨q, hqi, rfl⟩ := hn
    right; refine vV_congr rfl rfl ?_
    unfold staleW
    have := reqW_eraseIdx w.gaps w.requests i q hqi
    dsimp only; omega
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    right
    dsimp only
    cases hrr : content.bind w.record? with
    | none => exact vV_congr rfl rfl (Nat.le_refl _)
    | some r =>
      refine vV_congr rfl rfl (Nat.le_of_eq ?_)
      show staleW (w.setRecord _) = _
      exact staleW_setRecord (Option.bind_eq_some_iff.mp hrr |>.choose_spec.2) rfl rfl rfl
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact Or.inr (vV_congr rfl rfl (Nat.le_refl _))
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact Or.inr (vV_feed { w with inbox := w.inbox.eraseIdx i } x)
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact Or.inr (vV_congr rfl rfl (Nat.le_refl _))
  | want peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact Or.inr (vV_feed w _)
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact Or.inr (vV_feed w _)
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | viewOn => simp [HChoice.quiescent] at hq
  | viewOff => simp [HChoice.quiescent] at hq
  | newMessage => simp [HChoice.quiescent] at hq
  | delete => simp [HChoice.quiescent] at hq
  | gap => simp [HChoice.quiescent] at hq
  | missed => simp [HChoice.quiescent] at hq
  | foreignWrite => simp [HChoice.quiescent] at hq
  | tooLong => simp [HChoice.quiescent] at hq

/-- Along a quiescent run the pair (`hV`, `vV`) never rises. -/
theorem HQRun.lex {w w' : HistoryWorld} (r : HQRun w w') (h : HReachable w) :
    hV w' < hV w ∨ (hV w' = hV w ∧ vV w' ≤ vV w) := by
  induction r with
  | refl => exact Or.inr ⟨rfl, Nat.le_refl _⟩
  | step hq hn rest ih =>
    have h1 := vStep h hq hn
    have hm := (HQRun.single hq hn).measure h
    rcases ih (.step h hn) with h2 | ⟨h2, h3⟩
    · exact Or.inl (by omega)
    · rcases h1 with h1 | h1
      · exact Or.inl (by omega)
      · rcases Nat.lt_or_eq_of_le hm.1 with h4 | h4
        · exact Or.inl (by omega)
        · exact Or.inr ⟨by omega, by omega⟩

/-! ### From a settled world: a revalidation fill starts alone -/

theorem validations_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry} (he : e ∈ w.validations) :
    (Source.validation, e) ∈ s.wanted := by
  simp only [HistoryWorld.validations, hc, Option.map_some, Option.getD_some, List.mem_filterMap] at he
  obtain ⟨⟨src, e'⟩, hm, hx⟩ := he
  split at hx
  · rename_i hs; simp at hs hx; subst hs; subst hx; exact hm
  · cases hx

theorem validations_of_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry}
    (he : (Source.validation, e) ∈ s.wanted) : e ∈ w.validations := by
  simp only [HistoryWorld.validations, hc, Option.map_some, Option.getD_some, List.mem_filterMap]
  exact ⟨(.validation, e), he, by simp⟩

theorem phase_validate {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} (P : Pre w0 w s)
    (hp : p ∈ w.viewing) (hve : w.validationEntry p = some e) (hnw : e ∉ w.validations) :
    ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  have hn : w.next (.validate p) = some (w.feed (.wanted .validation e)) := by
    simp [HistoryWorld.next, P.core, hp, hve, hnw]
  have run := HQRun.single rfl hn
  rw [feed_some _ _ P.core] at run
  have hns : (Source.validation, e) ∉ s.wanted := fun h => hnw (validations_of_mem P.core h)
  let S1 : HState := { s with wanted := (.validation, e) :: s.wanted }
  have hstep : s.step (.wanted .validation e) = S1.start := by
    simp only [State.step, State.onWanted]
    rw [if_neg (by simpa using hns), if_neg (by decide)]
    -- Nothing runs, so nothing gives way to the want.
    have hpre : S1.preempt .validation e = Stepped.none S1 := by
      simp [State.preempt, S1, P.running]
    rw [hpre, hStart_andThen]
    rfl
  have hready : ∀ x ∈ S1.wanted, S1.ready x.1 x.2 = true → x.2 = e := by
    intro x hx hrx
    rcases List.mem_cons.mp hx with rfl | hx
    · rfl
    · have : S1.ready x.1 x.2 = s.ready x.1 x.2 := rfl
      rw [this, not_ready_of_idle m.facts.idle hx] at hrx; cases hrx
  rw [hstep] at run
  rcases start_only hready with ⟨src', hst⟩ | hst
  · rw [hst] at run
    exact ⟨_, run, started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl⟩) P.effects P.requests
      P.confirms P.inbox (fun r hr => m.fresh_a r hr)⟩
  · rw [hst] at run
    have P' : Pre w0 { w with core := some S1, effects := w.effects ++ [] } S1 :=
      { reach := by simpa [Stepped.none] using run.reachable P.reach
        core := rfl
        effects := by simp [P.effects]
        requests := P.requests
        confirms := P.confirms
        inbox := P.inbox
        running := P.running
        same := P.same.trans ⟨rfl, rfl, rfl⟩ }
    have run' : HQRun w { w with core := some S1, effects := w.effects ++ [] } := by simpa [Stepped.none] using run
    have hew : (Source.validation, e) ∈ S1.wanted := List.mem_cons_self
    cases hpe : S1.isPaused e
    · obtain ⟨w', r', hst'⟩ := phase_backoff P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩
    · obtain ⟨w', r', hst'⟩ := phase_pause P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩

/-- From nothing in flight and nothing running, a viewed chat's revalidation fill starts alone. -/
theorem phaseV1 {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} (P : Pre w0 w s) (hp : p ∈ w.viewing)
    (hve : w.validationEntry p = some e) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  by_cases hw : e ∈ w.validations
  · have hew := validations_mem P.core hw
    cases hpe : s.isPaused e
    · exact phase_backoff P hew hpe
    · exact phase_pause P hew hpe
  · exact phase_validate P hp hve hw

/-! ### The revalidation fill's commit takes its highest id out -/

def vEntry (p hi f : Nat) : Entry :=
  { key := { peer := p, thread := none, space := 0 }, direction := .range hi f, count := hCount,
    shape := { implicit := true, reconciles := true, validates := true } }

theorem validationEntry_spec {w : HistoryWorld} {p : Nat} {e : Entry} (h : w.validationEntry p = some e) :
    ∃ hi lo, e = vEntry p hi (lo - 1) ∧ hi ∈ (w.store p).toValidate ∧ lo ≤ hi ∧ 0 < lo ∧ hi ≤ topId := by
  unfold HistoryWorld.validationEntry at h
  dsimp only at h
  cases hmx : listMax (w.store p).toValidate with
  | none => simp [hmx] at h
  | some hi =>
    cases hmn : listMin (w.store p).toValidate with
    | none => simp [hmx, hmn] at h
    | some lo =>
      simp only [hmx, hmn, Option.some.injEq] at h
      have hhi := listMax_mem hmx
      have hlo := listMin_mem hmn
      have hle := listMin_le hmn hi hhi
      have hlo' := (List.mem_filter.mp hlo).2
      have hhi' := (List.mem_filter.mp hhi).2
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hlo' hhi'
      exact ⟨hi, lo, h.symm, hhi, hle, hlo'.1.2, hhi'.2⟩

/-- A revalidation page justifies its whole run, from just below the batch's lowest id up to its highest (`implicit`). -/
theorem justified_v {S : List Nat} {p hi f : Nat} (htop : hi ≤ topId) (hf : f < hi) :
    ∃ x, closedBy (vEntry p hi f) (bounds (.range hi f) hCount)
        (pageOf S (.range hi f) (bounds (.range hi f) hCount)) none none false = (x, hi) ∧ x ≤ hi := by
  have hmin : min hi topId = hi := Nat.min_eq_left htop
  refine ⟨f, ?_, by omega⟩
  unfold closedBy
  split <;> simp [vEntry, bounds, show ¬ hi ≤ f by omega, hmin, show f ≤ hi by omega]

theorem edge_v {x hi f : Nat} (hf : f < hi) : edge (.range hi f) (x, hi) = hi := by
  simp only [edge]; split <;> omega

/-- The revalidation's commit: it settles an id to validate that its page holds, its confirmation found gone, or its
confirmation found still there, and it touches no hole: `hV` stays, `vV` drops. -/
theorem vV_validate_lt {W : HistoryWorld} (hu : UnvOk W) (hn : W.viewing.Nodup) {t : Token} {plan : Plan Token}
    {r : PageRec} (hrec : plan.content.bind W.record? = some r) (hval : r.entry.shape.validates = true)
    (hgap : r.gaps = W.gaps) {p : Nat} (hpeer : r.entry.key.peer = p) (hp : p ∈ W.viewing) {x : Nat}
    (hx : x ∈ (W.store p).toValidate)
    (hset : (x ∈ r.ids ∧ (p, x) ∉ W.deleted) ∨ x ∈ r.gone.getD [] ∨
      (x ∈ r.found.getD [] ∧ (p, x) ∉ W.deleted ∧ x ∈ (W.store p).stored ∧ x ∉ r.gone.getD [])) :
    hV (W.commit t plan) = hV W ∧ vV (W.commit t plan) < vV W := by
  have hc : W.commit t plan = { W.setStore p (validateStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i)) with
      answered := W.answered.filter (·.token != r.token),
      inbox := W.inbox ++ [History.Input.committed t .applied] } := by
    unfold HistoryWorld.commit
    simp only [hrec, hval, ite_true, hgap, bne_self_eq_false, Bool.false_eq_true, ite_false, hpeer]
  rw [hc]
  have hst : ∀ q, q ≠ p → (W.setStore p (validateStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i))).store q = W.store q := fun q hq => by rw [store_setStore]; simp [hq]
  constructor
  · unfold hV
    refine congrArg List.sum (List.map_congr_left fun q _ => ?_)
    show holeLen ((W.setStore _ _).store q).holes = _
    rw [store_setStore]; split
    · rename_i h; subst h; rfl
    · rfl
  · have hsub := toValidate_sublist (s := W.store p) (s' := validateStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i)) (hu p) rfl (fun _ hi => (List.mem_filter.mp hi).1) (fun _ => rfl)
    have hnot : x ∉ (validateStore (W.store p)
        (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
        ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
          !(r.gone.getD []).contains i)).toValidate := by
      intro hm
      have hu' := (List.mem_filter.mp hm).2
      simp only [validateStore, Bool.and_eq_true, List.contains_iff_mem, List.mem_filter, Bool.not_eq_true',
        decide_eq_true_eq] at hu'
      have h3 := hu'.1.1.1.2
      rcases hset with ⟨h1, h2⟩ | h1 | ⟨h1, h2, h4, h5⟩
      · have := h3.1.1; simp [h1, h2] at this
      · have := h3.2; simp [h1] at this
      · have := h3.1.2; simp [h1, h2, h4, h5] at this
    have hlt : uCount (validateStore (W.store p)
        (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
        ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
          !(r.gone.getD []).contains i)) < uCount (W.store p) := sublist_length_lt hsub hx hnot
    have hs := sum_update (f := fun q => uCount ((W.setStore p (validateStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i))).store q)) (g := fun q => uCount (W.store q)) (p := p)
      (fun q hq => by simp only [hst q hq]) W.viewing hn hp
    simp only [store_setStore_same] at hs
    have hw := staleW_filter W r.token
    show (W.viewing.map fun q => uCount ((W.setStore p _).store q)).sum +
      (firstW W.gaps (W.answered.filter (·.token != r.token)) [] + reqW W.gaps W.requests) < _
    unfold vV uV staleW
    omega

/-- The last step of the revalidation fill: its commit performed. -/
theorem finish_validate {w W : HistoryWorld} (run : HQRun w W) (hreach : HReachable w) {t : Token}
    {plan : Plan Token} (heff : W.effects = [.commit t plan]) {r : PageRec} (hcont : plan.content = some r.token)
    (hrec : W.record? r.token = some r) (hval : r.entry.shape.validates = true) (hgap : r.gaps = W.gaps) {p : Nat}
    (hpeer : r.entry.key.peer = p) (hp : p ∈ W.viewing) {x : Nat} (hx : x ∈ (W.store p).toValidate)
    (hset : (x ∈ r.ids ∧ (p, x) ∉ W.deleted) ∨ x ∈ r.gone.getD [] ∨
      (x ∈ r.found.getD [] ∧ (p, x) ∉ W.deleted ∧ x ∈ (W.store p).stored ∧ x ∉ r.gone.getD [])) :
    ∃ w', HQRun w w' ∧ (hV w' < hV w ∨ (hV w' = hV w ∧ vV w' < vV w)) := by
  have hreachW := run.reachable hreach
  have hn := perform_single heff
  have hlex := run.lex hreach
  have hlt := vV_validate_lt (W := { W with effects := [] }) ((unvOk_always hreachW).congr rfl)
    (show ({ W with effects := [] } : HistoryWorld).viewing.Nodup from (viewing_nodup hreachW : W.viewing.Nodup))
    (t := t) (plan := plan) (r := r) (by simp only [hcont, Option.bind_some]; exact hrec) hval hgap hpeer hp hx hset
  refine ⟨_, run.trans (.single rfl hn), ?_⟩
  show hV (({ W with effects := [] } : HistoryWorld).commit t plan) < hV w ∨
    (hV (({ W with effects := [] } : HistoryWorld).commit t plan) = hV w ∧
      vV (({ W with effects := [] } : HistoryWorld).commit t plan) < vV w)
  have h1 : hV ({ W with effects := [] } : HistoryWorld) = hV W := rfl
  have h2 : vV ({ W with effects := [] } : HistoryWorld) = vV W := rfl
  omega

/-- The revalidation fill, started alone: its commit takes the batch's highest id out of what there is to validate. -/
theorem phaseV2 {w0 w : HistoryWorld} {p hi f : Nat} (St : Started w0 w (vEntry p hi f)) (hp : p ∈ w.viewing)
    (hhi : hi ∈ (w.store p).toValidate) (hf : f < hi) (htop : hi ≤ topId) :
    ∃ w', HQRun w w' ∧ (hV w' < hV w ∨ (hV w' = hV w ∧ vV w' < vV w)) := by
  have hh := holesOk_always St.reach
  have hinv := (hInv_always St.reach).1
  have hhs : hi ∈ (w.store p).stored := (List.mem_filter.mp hhi).1
  have hnd : (p, hi) ∉ w.deleted := fun hd => (hinv.deletedOff p hi hd).2.1 hhs
  obtain ⟨s, f', k, hrun, hfe, hk, hnt, hans, hcf0, run⟩ := phase2_prefix St
  obtain ⟨x, hJ, hxh⟩ := justified_v (S := w.serverIds p) (p := p) htop hf
  have hstep : s.step (p2Answer w f'.token (vEntry p hi f)) = s.afterPage f' (some f'.token)
      (x, hi) (p2Ids w (vEntry p hi f)) k := by
    have := step_answered hrun hk f'.token (p2Ids w (vEntry p hi f))
      (serverTotal (w.serverIds (vEntry p hi f).key.peer))
      (serverOffset (w.serverIds (vEntry p hi f).key.peer) (vEntry p hi f).direction)
    rw [hfe, closedBy_range_counts (vEntry p hi f) _ _ _ _ none none rfl] at this
    rw [← hJ]
    exact this
  have hJr : (p2Rec w f'.token (vEntry p hi f)).justified = (x, hi) := by
    unfold PageRec.justified
    rw [closedBy_range_counts (p2Rec w f'.token (vEntry p hi f)).entry _ _ _ _ none none rfl]
    exact hJ
  have hrec : (p2World3 w s f'.token (vEntry p hi f)).record? f'.token = some (p2Rec w f'.token (vEntry p hi f)) :=
    record_app (w := p2World3 w s f'.token (vEntry p hi f)) (r := p2Rec w f'.token (vEntry p hi f))
      (A := w.answered) rfl hans
  have hsame3 : Same w (p2World3 w s f'.token (vEntry p hi f)) := ⟨rfl, rfl, rfl⟩
  have hreach3 := run.reachable St.reach
  have hW3core : (p2World3 w s f'.token (vEntry p hi f)).core =
      some (s.replace f' (.reading (some f'.token) (x, hi) k)) := by
    simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [vEntry]
  have hW3eff : (p2World3 w s f'.token (vEntry p hi f)).effects =
      [.readCandidates s.token (vEntry p hi f) (x, hi) (p2Ids w (vEntry p hi f)) (some f'.token)] := by
    simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [vEntry]
  have hrecV3 : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).record? f'.token =
      some (p2Rec w f'.token (vEntry p hi f)) := hrec
  have h4 := readCandidates_found hrecV3 s.token (vEntry p hi f) (x, hi) (p2Ids w (vEntry p hi f))
  have hn4 : (p2World3 w s f'.token (vEntry p hi f)).next (.perform 0) = some
      (({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).performEffect
        (.readCandidates s.token (vEntry p hi f) (x, hi) (p2Ids w (vEntry p hi f)) (some f'.token))) := by
    simp [HistoryWorld.next, hW3eff]
  rw [h4] at hn4
  have hV3same : Same w ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld) :=
    hsame3.trans ⟨rfl, rfl, rfl⟩
  have hV3ans : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).answered =
      w.answered ++ [p2Rec w f'.token (vEntry p hi f)] := rfl
  have hV3core : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).core =
      some (s.replace f' (.reading (some f'.token) (x, hi) k)) := hW3core
  have hV3gaps : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).gaps = w.gaps := rfl
  have hV3del : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).deleted = w.deleted := rfl
  have hV3inbox : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).inbox = [] := rfl
  have hV3conf : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).confirms = [] := hcf0
  have hV3eff : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).effects = [] := rfl
  have run4 := run.trans (.single rfl hn4)
  generalize ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld) = V3
    at hn4 hV3same hV3ans hV3core hV3gaps hV3del hrecV3 hV3inbox hV3conf hV3eff run4
  generalize hR0 : p2Rec w f'.token (vEntry p hi f) = R0 at hn4 hV3ans hrecV3 hJr run4
  have hR0tok : R0.token = f'.token := by rw [← hR0]; rfl
  have hR0gaps : R0.gaps = w.gaps := by rw [← hR0]; rfl
  have hR0peer : R0.entry.key.peer = p := by rw [← hR0]; rfl
  have hR0val : R0.entry.shape.validates = true := by rw [← hR0]; rfl
  have hR0ids : R0.ids = p2Ids w (vEntry p hi f) := by rw [← hR0]; rfl
  have hans0 : ∀ q ∈ w.answered, q.token ≠ R0.token := fun q hq => by rw [hR0tok]; exact hans q hq
  have hstV3 : (V3.store p).stored.Nodup := by rw [hV3same.store]; exact hh.stored p
  generalize hC : candsOf V3 R0 = C at hn4 run4
  have hCin : ∀ c ∈ C, x ≤ c ∧ c ≤ hi := by
    intro c hc
    rw [← hC] at hc
    simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq] at hc
    exact hc.2.1
  have hCnd : C.Nodup := by
    rw [← hC]; unfold candsOf; rw [hR0peer]; exact hstV3.sublist List.filter_sublist
  have hC' : C.filter (inRange (x, hi)) = C :=
    List.filter_eq_self.mpr (fun c hc => by have := hCin c hc; simp [inRange]; omega)
  rw [hC'] at hn4 run4
  -- the batch's highest id: in the page, or a candidate
  have hhiC : hi ∉ R0.ids → hi ∈ C := by
    intro hni
    rw [← hC]
    simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq, hR0peer,
      Bool.not_eq_true']
    rw [hV3same.store]
    exact ⟨hhs, ⟨hxh, Nat.le_refl _⟩, by simpa using hni⟩
  have hs1 := replace_single hrun (.reading (some f'.token) (x, hi) k)
  have hW4core : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).core = some (s.replace f' (.reading (some f'.token) (x, hi) k)) := hV3core
  have hW4inbox : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).inbox = [.candidates s.token C] := by simp [hV3inbox]
  have hW4ans : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).answered = w.answered ++ [{ R0 with cands := some C }] := setRecord_app hV3ans hans0 rfl
  have hW4same : Same w ({ V3.setRecord { R0 with cands := some C } with
      inbox := V3.inbox ++ [.candidates s.token C] } : HistoryWorld) := hV3same.trans ⟨rfl, rfl, rfl⟩
  have hW4eff : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).effects = [] := hV3eff
  have hW4conf : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).confirms = [] := hV3conf
  have hW4gaps : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).gaps = w.gaps := hV3gaps
  have hW4del : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).deleted = w.deleted := hV3del
  generalize ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld) = W4 at hn4 hW4core hW4inbox hW4ans hW4same hW4eff hW4conf hW4gaps hW4del run4
  have hn5 := deliver_single hW4core hW4inbox
  have hstep5 := step_candidates hs1.1 (rfl : ({ f' with token := s.token, stage := .reading (some f'.token) (x, hi) k } :
    Fill Token).stage = _) C
  have run5 := run4.trans (.single rfl hn5)
  have hsame5 : Same w (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)) :=
    hW4same.trans ⟨rfl, rfl, rfl⟩
  have hdel5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).deleted =
      w.deleted := hW4del
  have hgaps5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).gaps =
      w.gaps := hW4gaps
  cases hCe : C with
  | nil =>
    have hhiR : hi ∈ R0.ids := Classical.byContradiction fun h => by have := hhiC h; rw [hCe] at this; simp at this
    have heff5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token [])).effects =
        [.commit (s.replace f' (.reading (some f'.token) (x, hi) k)).token
          { entry := vEntry p hi f, content := some f'.token, closed := (x, hi), gone := [] }] := by
      simp only [fedWorld]; rw [hCe] at hstep5; rw [hstep5]; simp [State.onCandidates, hW4eff, hfe]
    have hrec5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token [])).record?
        ({ R0 with cands := some [] } : PageRec).token = some { R0 with cands := some [] } := by
      rw [hCe] at hW4ans; exact record_app hW4ans hans0
    rw [hCe] at run5 hsame5 hdel5 hgaps5
    exact finish_validate run5 St.reach heff5 (by simp [hR0tok]) hrec5 hR0val (by rw [hgaps5]; exact hR0gaps)
      hR0peer (by rw [hsame5.viewing]; exact hp) (by rw [hsame5.store]; exact hhi)
      (Or.inl ⟨hhiR, by rw [hdel5]; exact hnd⟩)
  | cons c0 rest =>
    have hCne : C.isEmpty = false := by rw [hCe]; rfl
    generalize hP : confirmPlan (.range hi f) (x, hi) C confirmationLimit = P
    obtain ⟨batch, cut⟩ := P
    have hbatch : batch = (orderByDistance hi C).take (max 1 confirmationLimit) := by
      have := congrArg Prod.fst hP
      simp only [confirmPlan, edge_v hf] at this
      exact this.symm
    have heff5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).effects =
        [.confirm (s.replace f' (.reading (some f'.token) (x, hi) k)).token (vEntry p hi f) batch
          (some f'.token)] := by
      simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hW4eff, hfe, vEntry, hP]
    have hcore5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).core =
        some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)) := by
      simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hfe, vEntry, hP]
    have hans1 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C } : PageRec).token := hans0
    have hrecV5 : ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
        effects := [] } : HistoryWorld).record? f'.token = some { R0 with cands := some C } := by
      have := record_app (w := { fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k))
        (.candidates s.token C) with effects := [] }) hW4ans hans1
      rw [← hR0tok]
      exact this
    have hn6 := perform_single heff5
    rw [confirm_found hrecV5] at hn6
    have run6 := run5.trans (.single rfl hn6)
    generalize hW6 : ({ ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
        effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
        confirms := ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).confirms ++
          [((s.replace f' (.reading (some f'.token) (x, hi) k)).token, some f'.token, (vEntry p hi f).key.peer,
            batch)] } : HistoryWorld) = W6 at hn6 run6
    have hW6conf : W6.confirms = [((s.replace f' (.reading (some f'.token) (x, hi) k)).token, some f'.token, p,
        batch)] := by rw [← hW6]; simp [fedWorld, hW4conf, vEntry]
    have hW6ans : W6.answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := none }] := by
      rw [← hW6]
      exact setRecord_app (w := { fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k))
        (.candidates s.token C) with effects := [] }) hW4ans hans1 rfl
    have hW6core : W6.core = some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
        { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
        (.confirming (some f'.token) cut k)) := by rw [← hW6]; exact hcore5
    have hW6same : Same w W6 := by rw [← hW6]; exact hsame5.trans ⟨rfl, rfl, rfl⟩
    have hW6gaps : W6.gaps = w.gaps := by rw [← hW6]; exact hgaps5
    have hW6del : W6.deleted = w.deleted := by rw [← hW6]; exact hdel5
    have hW6eff : W6.effects = [] := by rw [← hW6]; rfl
    have hW6inbox : W6.inbox = [] := by rw [← hW6]; rfl
    have hans2 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := none } :
        PageRec).token := hans0
    have hrecW6 : W6.record? f'.token = some { R0 with cands := some C, batch := batch, gone := none } := by
      have := record_app hW6ans hans2
      rw [← hR0tok]; exact this
    have hn7 := confirmAnswer_found hrecW6 hW6conf
    have run7 := run6.trans (.single rfl hn7)
    have hGdef : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch =
        batch.filter fun id => !(w.serverIds p).contains id && (w.store p).stored.contains id := by
      simp only [goneOf, hR0peer, HistoryWorld.serverIds, HistoryWorld.chat?, hW6same.chats, HistoryWorld.store,
        hW6same.stores]
    have hFdef : foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch =
        batch.filter fun id => (w.serverIds p).contains id := by
      simp only [foundOf, hR0peer, HistoryWorld.serverIds, HistoryWorld.chat?, hW6same.chats]
    generalize hG : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = G at hn7 run7 hGdef
    generalize hFD : foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = FD at hn7 run7 hFdef
    have hW7core : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).core = some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)) := hW6core
    have hW7inbox : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).inbox = [.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G] := by
      simp [answeredWorld, HistoryWorld.setRecord, hW6inbox]
    have hW7ans : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := some G, found := some FD }] :=
      setRecord_app hW6ans hans2 rfl
    have hW7same : Same w (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G) := hW6same.trans ⟨rfl, rfl, rfl⟩
    have hW7eff : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).effects = [] := hW6eff
    have hW7gaps : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).gaps = w.gaps := hW6gaps
    have hW7del : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).deleted = w.deleted := hW6del
    generalize (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G) = W7 at hn7 run7 hW7core hW7inbox hW7ans hW7same hW7eff hW7gaps hW7del
    have hn8 := deliver_single hW7core hW7inbox
    have run8 := run7.trans (.single rfl hn8)
    have hs2 := replace_single hs1.1 (.confirming (some f'.token) cut k)
    have hstep8 := step_confirmed hs2.1 rfl G
    have heff8 : (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)).effects =
        [.commit ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)).token
          { entry := vEntry p hi f, content := some f'.token, closed := cut, gone := G }] := by
      simp only [fedWorld]; rw [hstep8]; simp [State.onConfirmed, hW7eff, hfe]
    have hans3 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := some G, found := some FD } :
        PageRec).token := hans0
    have hrec8 := record_app (w := fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)) hW7ans hans3
    have hsame8 : Same w (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)) := hW7same.trans ⟨rfl, rfl, rfl⟩
    -- the highest id: the page holds it, or it was asked and found gone or still there
    have hset : (hi ∈ R0.ids ∧ (p, hi) ∉ w.deleted) ∨ hi ∈ G ∨
        (hi ∈ FD ∧ (p, hi) ∉ w.deleted ∧ hi ∈ (w.store p).stored ∧ hi ∉ G) := by
      by_cases hiR : hi ∈ R0.ids
      · exact Or.inl ⟨hiR, hnd⟩
      · have hiC := hhiC hiR
        have hib : hi ∈ batch := by
          rw [hbatch]
          obtain ⟨rest', hr'⟩ := head_orderByDistance hi C hiC
          rw [hr']
          have : max 1 confirmationLimit = (max 1 confirmationLimit - 1) + 1 := by omega
          rw [this, List.take_succ_cons]; exact List.mem_cons_self
        rw [hGdef, hFdef]
        by_cases hsv : hi ∈ w.serverIds p
        · right; right
          refine ⟨List.mem_filter.mpr ⟨hib, by simpa using hsv⟩, hnd, hhs, fun hg => ?_⟩
          have := (List.mem_filter.mp hg).2
          simp [hsv] at this
        · right; left
          exact List.mem_filter.mpr ⟨hib, by simp [hsv, hhs]⟩
    exact finish_validate run8 St.reach heff8 (by simp [hR0tok]) hrec8 hR0val (by exact hR0gaps.trans hW7gaps.symm)
      hR0peer (by rw [hsame8.viewing]; exact hp) (by rw [hsame8.store]; exact hhi)
      (by
        have hd8 : (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
            { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
            (.confirming (some f'.token) cut k))
            (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)).deleted = w.deleted := hW7del
        rw [hd8, hsame8.store]
        simpa using hset)

/-! ### The theorem -/

theorem validationEntry_some {w : HistoryWorld} {p : Nat} (h : (w.store p).toValidate ≠ []) :
    ∃ e, w.validationEntry p = some e := by
  unfold HistoryWorld.validationEntry
  dsimp only
  cases hl : (w.store p).toValidate with
  | nil => exact absurd hl h
  | cons x rest => simp [listMax, listMin]

/-- Every viewed chat without holes, and nothing left to revalidate. -/
def Revalidated (w : HistoryWorld) : Prop :=
  HistorySynced.b w = true ∧ ∀ p ∈ w.viewing, (w.store p).toValidate = []

theorem revalidated_aux : ∀ (a : Nat) (w : HistoryWorld), hV w < a → ∀ (b : Nat), vV w < b → HReachable w →
    w.core.isSome = true → ∃ w', HQRun w w' ∧ Revalidated w'
  | 0, _, ha, _, _, _, _ => absurd ha (Nat.not_lt_zero _)
  | a + 1, w, ha, b, hb, h, hc => by
    induction b generalizing w with
    | zero => exact absurd hb (Nat.not_lt_zero _)
    | succ b ihb =>
      obtain ⟨w1, r1, hset, hc1⟩ := hDrain (tfCount w + 1) w (Nat.lt_succ_self _) (drainW w + 1) (Nat.lt_succ_self _) h hc
      have h1 := r1.reachable h
      have hm1 := r1.measure h
      have lex1 := r1.lex h
      obtain ⟨s1, hcs1⟩ := Option.isSome_iff_exists.mp hc1
      have m := (hmInv_always h1).on s1 hcs1
      have P : Pre w1 w1 s1 := ⟨h1, hcs1, hset.1, hset.2.1, hset.2.2.1, hset.2.2.2.1, settled_running m hset,
        Same.refl w1⟩
      -- whichever round comes next, it ends lower in the pair; recurse on it
      have next : ∀ w3, HQRun w1 w3 → (hV w3 < hV w1 ∨ (hV w3 = hV w1 ∧ vV w3 < vV w1)) →
          ∃ w', HQRun w w' ∧ Revalidated w' := by
        intro w3 r3 hl3
        have r := r1.trans r3
        have h3 := r.reachable h
        have hc3 := r.core hc
        by_cases hlt : hV w3 < hV w
        · obtain ⟨w4, r4, hs4⟩ := revalidated_aux a w3 (by omega) (vV w3 + 1) (Nat.lt_succ_self _) h3 hc3
          exact ⟨w4, r.trans r4, hs4⟩
        · have hv : vV w3 < vV w := by omega
          obtain ⟨w4, r4, hs4⟩ := ihb w3 (by omega) (by omega) h3 hc3
          exact ⟨w4, r.trans r4, hs4⟩
      rcases synced_or_hole w1 with hs | ⟨p, hp, hne⟩
      · by_cases hv : ∃ p ∈ w1.viewing, (w1.store p).toValidate ≠ []
        · obtain ⟨p, hp, hne⟩ := hv
          obtain ⟨e, hve⟩ := validationEntry_some hne
          obtain ⟨hi, lo, rfl, hhi, hle, hlo, htop⟩ := validationEntry_spec hve
          obtain ⟨w2, r2, St⟩ := phaseV1 P hp hve
          obtain ⟨w3, r3, hl3⟩ := phaseV2 St (by rw [St.same.viewing]; exact hp) (by rw [St.same.store]; exact hhi)
            (by omega) htop
          have lex2 := r2.lex h1
          exact next w3 (r2.trans r3) (by omega)
        · refine ⟨w1, r1, hs, fun p hp => ?_⟩
          exact Classical.byContradiction fun hne => hv ⟨p, hp, hne⟩
      · obtain ⟨hs0, hhole, hfh⟩ := firstHole_spec hne
        obtain ⟨w2, r2, St⟩ := phase1 P hp hfh
        obtain ⟨w3, r3, hlt⟩ := phase2 St hp hhole rfl
        exact next w3 (r2.trans r3) (Or.inl hlt)

/-- Revalidation's liveness (M5b Task 4): from every reachable world whose core runs, quiescent steps (performs, answers,
confirmation answers, deliveries, timers and the host's wants, revalidations among them) reach one where every viewed
chat has no hole and no stored id left unverified outside its holes. A gap, a failure, a deletion or a new message is
not needed for it, and no view changes. -/
theorem history_revalidated_reachable {w : HistoryWorld} (h : HReachable w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ Revalidated w' :=
  revalidated_aux (hV w + 1) w (Nat.lt_succ_self _) (vV w + 1) (Nat.lt_succ_self _) h hc

end Model
