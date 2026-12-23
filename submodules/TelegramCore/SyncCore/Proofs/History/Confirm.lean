import Proofs.History.Window

/-!
The confirmation's cut (M5 Task 3): every candidate inside the range a confirmation closes was in its batch (so no
unconfirmed stored message is revealed), and the cut lies inside what the page closed.
-/

namespace Model

open SyncCore SyncCore.History

theorem mem_insertByDistance {e x y : Nat} : ∀ {l : List Nat}, x ∈ insertByDistance e y l ↔ x = y ∨ x ∈ l
  | [] => by simp [insertByDistance]
  | z :: rest => by
    unfold insertByDistance
    split
    · simp
    · simp only [List.mem_cons]
      rw [mem_insertByDistance]
      constructor
      · rintro (h | h | h)
        · exact Or.inr (Or.inl h)
        · exact Or.inl h
        · exact Or.inr (Or.inr h)
      · rintro (h | h | h)
        · exact Or.inr (Or.inl h)
        · exact Or.inl h
        · exact Or.inr (Or.inr h)

theorem mem_orderByDistance {e x : Nat} : ∀ {l : List Nat}, x ∈ orderByDistance e l ↔ x ∈ l
  | [] => by simp [orderByDistance]
  | y :: rest => by
    simp only [orderByDistance, List.foldr_cons] at *
    rw [mem_insertByDistance, List.mem_cons]
    have := @mem_orderByDistance e x rest
    simp only [orderByDistance] at this
    rw [this]

/-- The cut over a list of left-over ids: it only narrows, and excludes each of them. -/
theorem cut_fold {e : Nat} : ∀ (L : List Nat) (r : Nat × Nat),
    let r' := L.foldl (fun (r : Nat × Nat) id => if id < e then (max r.1 (id + 1), r.2) else (r.1, min r.2 (id - 1))) r
    r.1 ≤ r'.1 ∧ r'.2 ≤ r.2 ∧ ∀ id ∈ L, 0 < id → (id < r'.1 ∨ r'.2 < id)
  | [], r => by simp
  | id :: rest, r => by
    simp only [List.foldl_cons]
    split
    · rename_i hlt
      obtain ⟨h1, h2, h3⟩ := cut_fold rest (max r.1 (id + 1), r.2)
      refine ⟨Nat.le_trans (Nat.le_max_left _ _) h1, h2, ?_⟩
      intro x hx hpos
      rcases List.mem_cons.mp hx with rfl | hx
      · left; have := Nat.le_max_right r.1 (x + 1); omega
      · exact h3 x hx hpos
    · rename_i hge
      obtain ⟨h1, h2, h3⟩ := cut_fold rest (r.1, min r.2 (id - 1))
      refine ⟨h1, Nat.le_trans h2 (Nat.min_le_left _ _), ?_⟩
      intro x hx hpos
      rcases List.mem_cons.mp hx with rfl | hx
      · right; have := Nat.min_le_right r.2 (x - 1); omega
      · exact h3 x hx hpos

/-- No unconfirmed candidate is revealed: a positive candidate inside the cut is in the batch; the cut lies inside the
page's closed range. -/
theorem confirmPlan_safe (direction : Direction) (closed : Nat × Nat) (cands : List Nat) (limit : Nat)
    (hpos : ∀ c ∈ cands, 0 < c) :
    let plan := confirmPlan direction closed cands limit
    closed.1 ≤ plan.2.1 ∧ plan.2.2 ≤ closed.2 ∧
      ∀ c ∈ cands, plan.2.1 ≤ c → c ≤ plan.2.2 → c ∈ plan.1 := by
  simp only [confirmPlan]
  have hmem : ∀ c, c ∈ orderByDistance (edge direction closed) cands ↔ c ∈ cands := fun _ => mem_orderByDistance
  generalize orderByDistance (edge direction closed) cands = O at hmem
  obtain ⟨h1, h2, h3⟩ := cut_fold (e := edge direction closed) (O.drop (max 1 limit)) closed
  refine ⟨h1, h2, fun c hc hlo hhi => ?_⟩
  have hcO := (hmem c).mpr hc
  rw [← List.take_append_drop (max 1 limit) O] at hcO
  rcases List.mem_append.mp hcO with h | h
  · exact h
  · rcases h3 c h (hpos c hc) with h' | h' <;> omega

end Model
