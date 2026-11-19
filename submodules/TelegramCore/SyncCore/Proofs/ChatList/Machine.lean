import Proofs.ChatList.Safety

/-!
The chat-list machine's rows as the liveness proof reads them (M4 Task 4): what `start` and each input do to the
running fill, the wanted holes, the backoffs and the effects.
-/

namespace SyncCore.ChatList

variable {H : Type}

@[simp] theorem Stepped.none_state (s : State) : (Stepped.none s : Stepped H).state = s := rfl
@[simp] theorem Stepped.none_effects (s : State) : (Stepped.none s : Stepped H).effects = #[] := rfl
@[simp] theorem Stepped.andThen_state (x : Stepped H) (f : State → Stepped H) :
    (x.andThen f).state = (f x.state).state := rfl
@[simp] theorem Stepped.andThen_effects (x : Stepped H) (f : State → Stepped H) :
    (x.andThen f).effects = x.effects ++ (f x.state).effects := rfl

/-- The state after `start` sent hole `h`'s page. -/
def State.started (s : State) (h : Hole) : State :=
  { s with nextToken := s.nextToken + 1, running := some (.request s.token h (s.failuresOf h)) }

/-- `start` either sends the next hole's page (nothing running) or does nothing. -/
theorem start_cases (s : State) :
    (∃ h, s.running = none ∧ s.nextHole = some h ∧
      (s.start : Stepped H) = { state := s.started h, effects := #[.send s.token h] }) ∨
    ((s.running ≠ none ∨ s.nextHole = none) ∧ (s.start : Stepped H) = Stepped.none s) := by
  unfold State.start
  cases hr : s.running with
  | some r => exact Or.inr ⟨Or.inl (by simp), rfl⟩
  | none =>
    cases hn : s.nextHole with
    | none => exact Or.inr ⟨Or.inr rfl, rfl⟩
    | some h => exact Or.inl ⟨h, rfl, rfl, rfl⟩

theorem highest_mem : ∀ {l : List Hole} {h : Hole}, highest l = some h → h ∈ l
  | [], _, hh => by simp [highest] at hh
  | x :: rest, h, hh => by
    unfold highest at hh
    cases hr : highest rest with
    | none => rw [hr] at hh; simp at hh; subst hh; exact List.mem_cons_self
    | some r =>
      rw [hr] at hh
      simp only at hh
      split at hh
      · simp at hh; subst hh; exact List.mem_cons_of_mem _ (highest_mem hr)
      · simp at hh; subst hh; exact List.mem_cons_self

theorem highest_none : ∀ {l : List Hole}, highest l = none → l = []
  | [], _ => rfl
  | x :: rest, hh => by
    unfold highest at hh
    cases hr : highest rest with
    | none => rw [hr] at hh; simp at hh
    | some r => rw [hr] at hh; simp only at hh; split at hh <;> simp at hh

theorem nextHole_mem {s : State} {h : Hole} (hn : s.nextHole = some h) : h ∈ s.wanted ∧ s.backingOff h = false := by
  have := highest_mem hn
  simp only [List.mem_filter, Bool.not_eq_eq_eq_not, Bool.not_true] at this
  exact this

theorem nextHole_none {s : State} (hn : s.nextHole = none) : ∀ h ∈ s.wanted, s.backingOff h = true := by
  intro h hh
  have := highest_none hn
  have hf : h ∉ s.wanted.filter (fun h => !s.backingOff h) := by rw [this]; simp
  simp only [List.mem_filter, not_and, Bool.not_eq_true'] at hf
  simpa using hf hh

theorem highest_some : ∀ {l : List Hole}, l ≠ [] → ∃ h, highest l = some h
  | [], hl => absurd rfl hl
  | x :: rest, _ => by
    unfold highest
    cases highest rest with
    | none => exact ⟨x, rfl⟩
    | some r => simp only; split <;> exact ⟨_, rfl⟩

/-- None starved (Review Focus 3, D-b): with nothing running, a wanted hole that is not backing off is enough for
`start` to send a page, whatever other holes wait on their backoff. -/
theorem start_sends_of_ready {s : State} (hr : s.running = none) {h : Hole} (hw : h ∈ s.wanted)
    (hb : s.backingOff h = false) :
    ∃ h', h' ∈ s.wanted ∧ s.backingOff h' = false ∧
      (s.start : Stepped H).effects = #[.send s.token h'] := by
  have hne : s.wanted.filter (fun h => !s.backingOff h) ≠ [] := by
    intro he
    have : h ∈ s.wanted.filter (fun h => !s.backingOff h) := List.mem_filter.mpr ⟨hw, by simp [hb]⟩
    rw [he] at this; cases this
  obtain ⟨h', hh'⟩ := highest_some hne
  have hn : s.nextHole = some h' := hh'
  refine ⟨h', (nextHole_mem hn).1, (nextHole_mem hn).2, ?_⟩
  rcases start_cases (H := H) s with ⟨h'', _, hn', he⟩ | ⟨hno, _⟩
  · rw [hn] at hn'; cases hn'; rw [he]
  · rcases hno with h0 | h0
    · exact absurd hr h0
    · rw [hn] at h0; cases h0

/-- What `start` keeps and what it adds, whichever way it goes. -/
structure StartFacts (s : State) (r : Stepped H) : Prop where
  wanted : r.state.wanted = s.wanted
  waiting : r.state.waiting = s.waiting
  token : s.nextToken ≤ r.state.nextToken
  /-- Either nothing changed, or the next hole's page went out under a fresh token. -/
  shape : (r.state = s ∧ r.effects = #[]) ∨
    (∃ h, s.running = none ∧ h ∈ s.wanted ∧ r.state.nextToken = s.nextToken + 1 ∧
      r.state.running = some (.request s.token h (s.failuresOf h)) ∧ r.effects = #[.send s.token h])
  idle : r.state.running = none → r.state.nextHole = none

theorem start_facts (s : State) : StartFacts s (s.start : Stepped H) := by
  rcases start_cases (H := H) s with ⟨h, hr, hn, he⟩ | ⟨hno, he⟩
  · rw [he]
    exact { wanted := rfl, waiting := rfl, token := Nat.le_succ _,
            shape := Or.inr ⟨h, hr, (nextHole_mem hn).1, rfl, rfl, rfl⟩,
            idle := fun h' => by simp [State.started] at h' }
  · rw [he]
    refine { wanted := rfl, waiting := rfl, token := Nat.le_refl _, shape := Or.inl ⟨rfl, rfl⟩, idle := ?_ }
    intro hr
    rcases hno with h | h
    · exact absurd hr h
    · exact h

end SyncCore.ChatList
