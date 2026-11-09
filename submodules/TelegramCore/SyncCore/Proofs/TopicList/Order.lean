import Model.TopicListWorld

/-! The topic lists' order (M5c Task 3): `TopicIndex.above` is a strict total order on distinct indexes, and
`highestTopic` finds the topic above every other it keeps, when the topics it keeps have distinct keys (a peer's topics
do: a key names its thread). -/

namespace Model

open SyncCore SyncCore.TopicList

/-- The (peer, thread) pairs of a list of topics. -/
def tlPairs (topics : List TlTopic) : List (Nat × Nat) := topics.map fun t => (t.peer, t.thread)

theorem tAbove_irrefl (i : TopicIndex) : i.above i = false := by
  simp [TopicIndex.above]

theorem tAbove_trans {i j k : TopicIndex} (h1 : i.above j = true) (h2 : j.above k = true) : i.above k = true := by
  simp only [TopicIndex.above, Bool.or_eq_true, decide_eq_true_eq, Bool.and_eq_true, beq_iff_eq] at *
  omega

theorem tAbove_total {i j : TopicIndex} (hne : i ≠ j) : i.above j = true ∨ j.above i = true := by
  obtain ⟨a, b, c⟩ := i
  obtain ⟨d, e, f⟩ := j
  simp only [TopicIndex.above, Bool.or_eq_true, decide_eq_true_eq, Bool.and_eq_true, beq_iff_eq]
  have : ¬ (a = d ∧ b = e ∧ c = f) := fun ⟨h1, h2, h3⟩ => hne (by subst h1 h2 h3; rfl)
  omega

/-- Two topics of a list with distinct (peer, thread) pairs and the same pair are the same. -/
theorem eq_of_pairs {l : List TlTopic} (hn : (tlPairs l).Nodup) {a b : TlTopic} (ha : a ∈ l) (hb : b ∈ l)
    (hp : a.peer = b.peer) (ht : a.thread = b.thread) : a = b := by
  induction l with
  | nil => simp at ha
  | cons x rest ih =>
    simp only [tlPairs, List.map_cons, List.nodup_cons] at hn
    have hnot : ∀ y ∈ rest, ¬ (y.peer = x.peer ∧ y.thread = x.thread) := fun y hy ⟨h1, h2⟩ =>
      hn.1 (List.mem_map.mpr ⟨y, hy, by rw [h1, h2]⟩)
    rcases List.mem_cons.mp ha with ha' | ha' <;> rcases List.mem_cons.mp hb with hb' | hb'
    · rw [ha', hb']
    · subst ha'; exact absurd ⟨hp.symm, ht.symm⟩ (hnot b hb')
    · subst hb'; exact absurd ⟨hp, ht⟩ (hnot a ha')
    · exact ih hn.2 ha' hb'

theorem highestTopic_mem {p : TlTopic → Bool} {l : List TlTopic} {r : TlTopic} (h : highestTopic p l = some r) :
    r ∈ l ∧ p r = true := by
  induction l with
  | nil => simp [highestTopic] at h
  | cons d rest ih =>
    simp only [highestTopic] at h
    split at h
    · rename_i r' hr'
      split at h
      · rename_i hc; cases h; exact ⟨List.mem_cons_self .., (Bool.and_eq_true .. ▸ hc).1⟩
      · cases h; have := ih hr'; exact ⟨List.mem_cons_of_mem _ this.1, this.2⟩
    · split at h
      · rename_i hc; cases h; exact ⟨List.mem_cons_self .., hc⟩
      · cases h

/-- The highest topic `p` keeps is above every other it keeps, when the kept ones have distinct keys. -/
theorem highestTopic_spec {p : TlTopic → Bool} {l : List TlTopic}
    (hk : ∀ a ∈ l, ∀ b ∈ l, p a = true → p b = true → a.key = b.key → a = b) :
    ∀ d ∈ l, p d = true → ∃ r, highestTopic p l = some r ∧ (d = r ∨ r.key.above d.key = true) := by
  induction l with
  | nil => intro d hd; simp at hd
  | cons e rest ih =>
    intro d hd hp
    have hk' : ∀ a ∈ rest, ∀ b ∈ rest, p a = true → p b = true → a.key = b.key → a = b :=
      fun a ha b hb => hk a (List.mem_cons_of_mem _ ha) b (List.mem_cons_of_mem _ hb)
    simp only [highestTopic]
    rcases List.mem_cons.mp hd with rfl | hdr
    · split
      · rename_i r hr
        obtain ⟨hrm, hpr⟩ := highestTopic_mem hr
        split
        · exact ⟨d, rfl, Or.inl rfl⟩
        · rename_i hc
          refine ⟨r, rfl, ?_⟩
          by_cases hkey : d.key = r.key
          · exact Or.inl (hk d List.mem_cons_self r (List.mem_cons_of_mem _ hrm) hp hpr hkey)
          · rcases tAbove_total hkey with h | h
            · exact absurd (by simp [hp, h]) hc
            · exact Or.inr h
      · simp [hp]
    · obtain ⟨r, hr, hdr'⟩ := ih hk' d hdr hp
      rw [hr]
      by_cases hc : (p e && e.key.above r.key) = true
      · simp only [hc, ↓reduceIte]
        refine ⟨e, rfl, Or.inr ?_⟩
        have hea : e.key.above r.key = true := (Bool.and_eq_true .. ▸ hc).2
        rcases hdr' with rfl | h
        · exact hea
        · exact tAbove_trans hea h
      · simp only [hc, Bool.false_eq_true, ↓reduceIte]
        exact ⟨r, rfl, hdr'⟩

end Model
