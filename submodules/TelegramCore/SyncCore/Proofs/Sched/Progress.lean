import Proofs.Sched.Ready

/-!
No deadlock (the one machine's phase A, Task 13's first part): in every reachable state where no class is held and every
group has a slot, queued work always has something on its way that will move it — a running job, or a backoff's,
delay's or cooldown's timer (`sched_no_deadlock`). So the scheduler never sits with work queued and nothing in flight.
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

/-- Something is on its way: a running job, or a waiting record's timer. -/
def State.moving (s : State K W) : Prop := s.running ≠ [] ∨ ∃ w ∈ s.waiting, w.timer.isSome

/-- Why a want is not ready. -/
theorem notReady_cases {s : State K W} {x : Queued K W} (hx : s.ready spec x = false) :
    s.backingOff spec x.key = true ∨ s.busy spec x.key = true ∨ s.isHeld (policyOf spec x).cls = true ∨
      (policyOf spec x).limit ≤ s.inFlight spec (policyOf spec x).group ∨
      ((policyOf spec x).idleOnly = true ∧ s.foreground spec (policyOf spec x).group = true) := by
  unfold State.ready at hx
  cases h1 : s.backingOff spec x.key
  · cases h2 : s.busy spec x.key
    · cases h3 : s.isHeld (policyOf spec x).cls
      · by_cases h4 : s.inFlight spec (policyOf spec x).group < (policyOf spec x).limit
        · cases h5 : (policyOf spec x).idleOnly
          · simp [h1, h2, h3, h4, h5] at hx
          · cases h6 : s.foreground spec (policyOf spec x).group
            · simp [h1, h2, h3, h4, h5, h6] at hx
            · exact Or.inr (Or.inr (Or.inr (Or.inr ⟨rfl, rfl⟩)))
        · exact Or.inr (Or.inr (Or.inr (Or.inl (Nat.le_of_not_lt h4))))
      · exact Or.inr (Or.inr (Or.inl rfl))
    · exact Or.inr (Or.inl rfl)
  · exact Or.inl rfl

theorem moving_of_basic {s : State K W} (hheld : s.held = []) (hlim : ∀ k w, 0 < (spec.policy k w).limit)
    {x : Queued K W} (h : s.backingOff spec x.key = true ∨ s.busy spec x.key = true ∨
      s.isHeld (policyOf spec x).cls = true ∨ (policyOf spec x).limit ≤ s.inFlight spec (policyOf spec x).group) :
    s.moving := by
  rcases h with hb | hbusy | hh | hf
  · obtain ⟨w, hw, hp⟩ := List.any_eq_true.mp hb
    simp only [Bool.and_eq_true] at hp
    exact Or.inr ⟨w, hw, hp.2⟩
  · obtain ⟨r, hr, _⟩ := List.any_eq_true.mp hbusy
    exact Or.inl (List.ne_nil_of_mem hr)
  · simp [State.isHeld, hheld] at hh
  · left
    intro hnil
    have h0 : s.inFlight spec (policyOf spec x).group = 0 := by simp [State.inFlight, hnil]
    have := hlim x.key x.want
    simp only [policyOf] at hf h0 this
    omega

/-- In a reachable state where nothing is held and every group has a slot, queued work has something on its way. -/
theorem sched_no_deadlock {s : State K W} (h : Reaches spec s) (hheld : s.held = [])
    (hlim : ∀ k w, 0 < (spec.policy k w).limit) (hq : s.queue ≠ []) : s.moving := by
  have hnone := none_ready_reaches h
  obtain ⟨x, hx⟩ := List.exists_mem_of_ne_nil _ hq
  rcases notReady_cases (hnone x hx) with hb | hbusy | hh | hf | ⟨_, hfg⟩
  · exact moving_of_basic hheld hlim (Or.inl hb)
  · exact moving_of_basic hheld hlim (Or.inr (Or.inl hbusy))
  · exact moving_of_basic hheld hlim (Or.inr (Or.inr (Or.inl hh)))
  · exact moving_of_basic hheld hlim (Or.inr (Or.inr (Or.inr hf)))
  · -- an idle-only want waits on a want of its group that is not: queued (and not ready) or running
    simp only [State.foreground, Bool.or_eq_true, List.any_eq_true, Bool.and_eq_true, beq_iff_eq,
      Bool.not_eq_true'] at hfg
    rcases hfg with ⟨y, hy, _, hyi⟩ | ⟨r, hr, _⟩
    · rcases notReady_cases (hnone y hy) with hb | hbusy | hh | hf | ⟨hyi', _⟩
      · exact moving_of_basic hheld hlim (Or.inl hb)
      · exact moving_of_basic hheld hlim (Or.inr (Or.inl hbusy))
      · exact moving_of_basic hheld hlim (Or.inr (Or.inr (Or.inl hh)))
      · exact moving_of_basic hheld hlim (Or.inr (Or.inr (Or.inr hf)))
      · rw [hyi] at hyi'; cases hyi'
    · exact Or.inl (List.ne_nil_of_mem hr)

end SyncCore.Sched
