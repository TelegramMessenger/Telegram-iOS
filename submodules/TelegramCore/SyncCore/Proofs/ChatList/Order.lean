import Model.ChatListWorld

/-! The chat list's order (M4 Task 3): `HoleIndex.above` is a strict total order on distinct indexes, and
`highestDialog` finds the dialog above every other it keeps. -/

namespace Model

open SyncCore SyncCore.ChatList

theorem above_irrefl (i : HoleIndex) : i.above i = false := by
  simp [HoleIndex.above]

theorem above_trans {i j k : HoleIndex} (h1 : i.above j = true) (h2 : j.above k = true) : i.above k = true := by
  simp only [HoleIndex.above, Bool.or_eq_true, decide_eq_true_eq, Bool.and_eq_true, beq_iff_eq] at *
  omega

theorem above_total {i j : HoleIndex} (hne : i ≠ j) : i.above j = true ∨ j.above i = true := by
  obtain ⟨a, b, c⟩ := i
  obtain ⟨d, e, f⟩ := j
  simp only [HoleIndex.above, Bool.or_eq_true, decide_eq_true_eq, Bool.and_eq_true, beq_iff_eq]
  have : ¬ (a = d ∧ b = e ∧ c = f) := fun ⟨h1, h2, h3⟩ => hne (by subst h1 h2 h3; rfl)
  omega

theorem above_asymm {i j : HoleIndex} (h : i.above j = true) : j.above i = false := by
  cases hj : j.above i
  · rfl
  · have := above_trans h hj; rw [above_irrefl] at this; exact absurd this (by decide)

/-- A key that names its dialog's peer: distinct peers, distinct keys. -/
theorem key_ne_of_peer_ne {d e : ClDialog} (hd : d.key.peer = d.peer) (he : e.key.peer = e.peer) (h : d.peer ≠ e.peer) :
    d.key ≠ e.key := fun hk => h (by rw [← hd, ← he, hk])

theorem highestDialog_mem {p : ClDialog → Bool} {l : List ClDialog} {r : ClDialog} (h : highestDialog p l = some r) :
    r ∈ l ∧ p r = true := by
  induction l with
  | nil => simp [highestDialog] at h
  | cons d rest ih =>
    simp only [highestDialog] at h
    split at h
    · rename_i r' hr'
      split at h
      · rename_i hc; cases h; exact ⟨List.mem_cons_self .., (Bool.and_eq_true .. ▸ hc).1⟩
      · cases h; have := ih hr'; exact ⟨List.mem_cons_of_mem _ this.1, this.2⟩
    · split at h
      · rename_i hc; cases h; exact ⟨List.mem_cons_self .., hc⟩
      · cases h

/-- The highest dialog `p` keeps is above every other it keeps (distinct peers, keys naming them). -/
theorem highestDialog_spec {p : ClDialog → Bool} {l : List ClDialog} (hn : (l.map (·.peer)).Nodup)
    (hk : ∀ d ∈ l, d.key.peer = d.peer) :
    ∀ d ∈ l, p d = true → ∃ r, highestDialog p l = some r ∧ (d = r ∨ r.key.above d.key = true) := by
  induction l with
  | nil => intro d hd; simp at hd
  | cons e rest ih =>
    intro d hd hp
    have hn' : (rest.map (·.peer)).Nodup := (List.nodup_cons.mp (by simpa using hn)).2
    have hnot : e.peer ∉ rest.map (·.peer) := (List.nodup_cons.mp (by simpa using hn)).1
    have hk' : ∀ d ∈ rest, d.key.peer = d.peer := fun d hd => hk d (List.mem_cons_of_mem _ hd)
    have hke : e.key.peer = e.peer := hk e (List.mem_cons_self ..)
    simp only [highestDialog]
    rcases List.mem_cons.mp hd with rfl | hdr
    · -- d is the head.
      split
      · rename_i r hr
        obtain ⟨hrm, _⟩ := highestDialog_mem hr
        have hpe : d.peer ≠ r.peer := fun h => hnot (h ▸ List.mem_map_of_mem hrm)
        have hne := key_ne_of_peer_ne hke (hk' r hrm) hpe
        split
        · exact ⟨d, rfl, Or.inl rfl⟩
        · rename_i hc
          refine ⟨r, rfl, Or.inr ?_⟩
          rcases above_total hne with h | h
          · exact absurd (by simp [hp, h]) hc
          · exact h
      · simp [hp]
    · obtain ⟨r, hr, hdr'⟩ := ih hn' hk' d hdr hp
      rw [hr]
      by_cases hc : (p e && e.key.above r.key) = true
      · simp only [hc, ↓reduceIte]
        refine ⟨e, rfl, Or.inr ?_⟩
        have hea : e.key.above r.key = true := (Bool.and_eq_true .. ▸ hc).2
        rcases hdr' with rfl | h
        · exact hea
        · exact above_trans hea h
      · simp only [hc, Bool.false_eq_true, ↓reduceIte]
        exact ⟨r, rfl, hdr'⟩

end Model
