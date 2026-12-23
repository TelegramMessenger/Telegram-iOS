import SyncCore.Priority.Hold

/-!
The priority machine's own theorems (M7 Task 3; they hold for every input sequence, so they need no world):

- `held_sends_subset` (history, read state, outbox): a held step's effects are among the unheld step's; with `held`
  false, or for an input that is not a background want, it is the step itself (`stepHeld_false`, `stepHeld_unheld`).
- `hold_keeps_wants`: a held background want leaves the machine as it was (nothing it holds is dropped; the host keeps
  the want).
- `chatListCurrent_sound`: a step that reports `chatListCurrent` leaves the machine with the first page current, as
  far as the host told it (`State.current`), and so does a step that moves the phase to it.
- `ext_inert`: the extension's machine never changes and reports nothing.
- `held_timer`: after any step a hold has its cap's timer: the one it had, or one the step starts.
- The inputs the world feeds after a move keep the first page and its channels' work (`step_firstPage`,
  `step_pending`), the cap's timer never moves the phase (`timerFired_phase`), and the policy never changes.
-/

namespace SyncCore.Priority

open SyncCore

variable {H : Type}

/-! ### The hold input -/

theorem History.stepHeld_false (s : History.State H) (x : History.Input H) : s.stepHeld false x = s.step x := by
  simp [History.State.stepHeld]

theorem History.stepHeld_unheld (s : History.State H) (b : Bool) (x : History.Input H)
    (hx : historyInputHeld x = false) : s.stepHeld b x = s.step x := by
  simp [History.State.stepHeld, hx]

theorem History.hold_keeps_wants (s : History.State H) (x : History.Input H) (hx : historyInputHeld x = true) :
    s.stepHeld true x = History.Stepped.none s := by
  simp [History.State.stepHeld, hx]

theorem History.held_sends_subset (s : History.State H) (b : Bool) (x : History.Input H) :
    ∀ e ∈ (s.stepHeld b x).effects, e ∈ (s.step x).effects := by
  intro e he
  unfold History.State.stepHeld at he
  split at he
  · simp [History.Stepped.none] at he
  · exact he

theorem ReadState.stepHeld_false (s : ReadState.State) (x : ReadState.Input H) : s.stepHeld false x = s.step x := by
  simp [ReadState.State.stepHeld]

theorem ReadState.stepHeld_unheld (s : ReadState.State) (b : Bool) (x : ReadState.Input H)
    (hx : readStateInputHeld x = false) : s.stepHeld b x = s.step x := by
  simp [ReadState.State.stepHeld, hx]

theorem ReadState.hold_keeps_wants (s : ReadState.State) (x : ReadState.Input H) (hx : readStateInputHeld x = true) :
    s.stepHeld true x = (ReadState.Stepped.none s : ReadState.Stepped H) := by
  simp [ReadState.State.stepHeld, hx]

theorem ReadState.held_sends_subset (s : ReadState.State) (b : Bool) (x : ReadState.Input H) :
    ∀ e ∈ (s.stepHeld b x).effects, e ∈ (s.step x).effects := by
  intro e he
  unfold ReadState.State.stepHeld at he
  split at he
  · simp [ReadState.Stepped.none] at he
  · exact he

theorem Outbox.stepHeld_false (s : Outbox.State) (x : Outbox.Input H) : s.stepHeld false x = s.step x := by
  simp [Outbox.State.stepHeld]

theorem Outbox.stepHeld_unheld (s : Outbox.State) (b : Bool) (x : Outbox.Input H)
    (hx : outboxInputHeld x = false) : s.stepHeld b x = s.step x := by
  simp [Outbox.State.stepHeld, hx]

theorem Outbox.hold_keeps_wants (s : Outbox.State) (x : Outbox.Input H) (hx : outboxInputHeld x = true) :
    s.stepHeld true x = (Outbox.Stepped.none s : Outbox.Stepped H) := by
  simp [Outbox.State.stepHeld, hx]

theorem Outbox.held_sends_subset (s : Outbox.State) (b : Bool) (x : Outbox.Input H) :
    ∀ e ∈ (s.stepHeld b x).effects, e ∈ (s.step x).effects := by
  intro e he
  unfold Outbox.State.stepHeld at he
  split at he
  · simp [Outbox.Stepped.none] at he
  · exact he

/-- Only a user's change is never held: a read-state push, an outbox edit of a tag not held whole, and every history
want but preload and revalidation step as before. -/
theorem only_background_held :
    (∀ (k : ReadState.Key) (m : Nat), readStateInputHeld (.changed k m : ReadState.Input H) = false) ∧
    (∀ e : Outbox.Entry, outboxTagHeldWhole e.slot.tag = false →
      outboxInputHeld (.added e false : Outbox.Input H) = false) ∧
    (∀ (src : History.Source) (e : History.Entry), historyClass src ≠ .background →
      historyInputHeld (.wanted src e : History.Input H) = false) := by
  refine ⟨fun _ _ => rfl, fun e he => ?_, fun src e hs => ?_⟩
  · simp [outboxInputHeld, outboxEntryHeld, he]
  · simp [historyInputHeld, hs]

/-- `edits_not_held` (launch sync time, Part 4c): an outbox edit (an entry not known as a pull) of a tag not held whole
steps as it would unheld, so a user's edit goes out during a catch-up. -/
theorem edits_not_held (s : Outbox.State) (b : Bool) (e : Outbox.Entry) (he : outboxTagHeldWhole e.slot.tag = false) :
    s.stepHeld b (.added e false : Outbox.Input H) = s.step (.added e false) :=
  Outbox.stepHeld_unheld s b _ (only_background_held.2.1 e he)

/-- `pulls_held` (Part 4c): while held, an outbox pull of any tag is kept (the host gives it again at the release). -/
theorem pulls_held (s : Outbox.State) (e : Outbox.Entry) :
    s.stepHeld true (.added e true : Outbox.Input H) = (Outbox.Stepped.none s : Outbox.Stepped H) :=
  Outbox.hold_keeps_wants s _ (by simp [outboxInputHeld, outboxEntryHeld])

/-! ### The phase and the hold -/

@[simp] theorem release_fields (s : State) (c : Bool) :
    (s.release c).1.held = false ∧ (s.release c).1.phase = s.phase ∧ (s.release c).1.firstPage = s.firstPage ∧
    (s.release c).1.pending = s.pending ∧ (s.release c).1.committed = s.committed ∧ (s.release c).1.known = s.known ∧
    (s.release c).1.holeAbove = s.holeAbove ∧ (s.release c).1.policy = s.policy ∧
    (s.release c).1.timer = (if s.held then none else s.timer) := by
  unfold State.release
  cases h : s.held <;> simp [h]

theorem release_snd (s : State) (c : Bool) : (s.release c).2 = if s.held then #[.release .background c] else #[] := by
  unfold State.release; cases s.held <;> rfl

/-- `settle`, spelled out. -/
theorem settle_eq (s : State) : s.settle =
    if s.phase = .catchingUp ∧ s.current = true then
      { state := (({ s with phase := .chatListCurrent } : State).release false).1,
        effects := #[.status .chatListCurrent] ++ (({ s with phase := .chatListCurrent } : State).release false).2 }
    else Stepped.none s := by
  unfold State.settle
  by_cases h : s.phase = .catchingUp ∧ s.current = true
  · simp [h]
  · rw [if_neg h, if_neg (by simpa using h)]

theorem settle_fields (s : State) :
    s.settle.state.firstPage = s.firstPage ∧ s.settle.state.pending = s.pending ∧
    s.settle.state.committed = s.committed ∧ s.settle.state.known = s.known ∧
    s.settle.state.holeAbove = s.holeAbove ∧ s.settle.state.policy = s.policy ∧
    s.settle.state.current = s.current := by
  rw [settle_eq]; split
  · simp [State.current]
  · simp [Stepped.none]

theorem settle_policy (s : State) : s.settle.state.policy = s.policy := (settle_fields s).2.2.2.2.2.1

theorem ext_inert (s : State) (x : Input) (h : s.policy.kind = .notificationExtension) :
    s.step x = Stepped.none s := by
  simp [State.step, h]

theorem onChainStarted_fields (s : State) :
    s.onChainStarted.state.firstPage = s.firstPage ∧ s.onChainStarted.state.pending = s.pending ∧
    s.onChainStarted.state.policy = s.policy ∧ s.onChainStarted.state.phase = .catchingUp ∧
    s.onChainStarted.state.held = true := by
  unfold State.onChainStarted
  cases hh : s.held <;> by_cases hp : s.phase = .catchingUp <;> simp [hh, hp]

theorem onIdle_fields (s : State) :
    s.onIdle.state.firstPage = s.firstPage ∧ s.onIdle.state.pending = s.pending ∧
    s.onIdle.state.policy = s.policy ∧ s.onIdle.state.phase = .idle ∧ s.onIdle.state.held = false ∧
    s.onIdle.state.timer = (if s.held then none else s.timer) := by
  unfold State.onIdle
  by_cases hp : s.phase = .idle <;> simp [hp]

theorem onTimerFired_fields (s : State) (t : Token) :
    (s.onTimerFired t).state.firstPage = s.firstPage ∧ (s.onTimerFired t).state.pending = s.pending ∧
    (s.onTimerFired t).state.policy = s.policy ∧ (s.onTimerFired t).state.phase = s.phase := by
  unfold State.onTimerFired
  split <;> simp [Stepped.none]

theorem step_policy (s : State) (x : Input) : (s.step x).state.policy = s.policy := by
  unfold State.step
  split
  · cases x with
    | chainStarted => exact (onChainStarted_fields s).2.2.1
    | chainEnded => exact settle_policy _
    | idle => exact (onIdle_fields s).2.2.1
    | firstPage => exact settle_policy _
    | pending => exact settle_policy _
    | timerFired t => exact (onTimerFired_fields s t).2.2.1
  · rfl

/-- The cap's timer never moves the phase. -/
theorem timerFired_phase (s : State) (t : Token) : (s.step (.timerFired t)).state.phase = s.phase := by
  unfold State.step
  split
  · exact (onTimerFired_fields s t).2.2.2
  · rfl

/-- The inputs a move of the world feeds after its read of the first page's work keep the page and that work. -/
theorem step_firstPage (s : State) (x : Input) (hx : x = .chainStarted ∨ x = .chainEnded ∨ x = .idle ∨
    ∃ t, x = .timerFired t) :
    (s.step x).state.firstPage = s.firstPage ∧ (s.step x).state.pending = s.pending := by
  unfold State.step
  split
  · rcases hx with rfl | rfl | rfl | ⟨t, rfl⟩
    · exact ⟨(onChainStarted_fields s).1, (onChainStarted_fields s).2.1⟩
    · exact ⟨(settle_fields _).1, (settle_fields _).2.1⟩
    · exact ⟨(onIdle_fields s).1, (onIdle_fields s).2.1⟩
    · exact ⟨(onTimerFired_fields s t).1, (onTimerFired_fields s t).2.1⟩
  · exact ⟨rfl, rfl⟩

theorem step_pending (s : State) (p : List ChannelId) (h : s.policy.kind = .mainApp) :
    (s.step (.pending p)).state.firstPage = s.firstPage ∧ (s.step (.pending p)).state.pending = p := by
  simp only [State.step, h, State.stepMain]
  exact ⟨(settle_fields _).1, (settle_fields _).2.1⟩

theorem step_firstPageInput (s : State) (cs : List ChannelId) (hole : Bool) (p : List ChannelId)
    (h : s.policy.kind = .mainApp) :
    (s.step (.firstPage cs hole p)).state.firstPage = cs ∧ (s.step (.firstPage cs hole p)).state.pending = p := by
  simp only [State.step, h, State.stepMain]
  exact ⟨(settle_fields _).1, (settle_fields _).2.1⟩

theorem step_main (s : State) (x : Input) (h : s.policy.kind = .mainApp) : s.step x = s.stepMain x := by
  simp [State.step, h]

theorem step_kind (s : State) (x : Input) : s.step x = s.stepMain x ∨ s.step x = Stepped.none s := by
  cases h : s.policy.kind
  · exact Or.inl (step_main s x h)
  · exact Or.inr (ext_inert s x h)

/-- A settle that moves the phase to `chatListCurrent` leaves the first page current. -/
theorem settle_sound (s : State) (h : s.settle.state.phase = .chatListCurrent) (h0 : s.phase ≠ .chatListCurrent) :
    s.settle.state.current = true := by
  rw [(settle_fields s).2.2.2.2.2.2]
  rw [settle_eq] at h
  split at h
  · rename_i hc; exact hc.2
  · exact absurd h h0

theorem stepMain_sound (s : State) (x : Input) (h : (s.stepMain x).state.phase = .chatListCurrent)
    (h0 : s.phase ≠ .chatListCurrent) : (s.stepMain x).state.current = true := by
  cases x with
  | chainStarted => exact absurd ((onChainStarted_fields s).2.2.2.1 ▸ h) (by simp)
  | chainEnded => exact settle_sound _ h h0
  | idle => exact absurd ((onIdle_fields s).2.2.2.1 ▸ h) (by simp)
  | firstPage cs hole p => exact settle_sound _ h h0
  | pending p => exact settle_sound _ h h0
  | timerFired t => exact absurd ((onTimerFired_fields s t).2.2.2 ▸ h) h0

/-- `chatListCurrent_sound`: a step that moves the phase to `chatListCurrent` leaves the first page current. -/
theorem chatListCurrent_sound (s : State) (x : Input) (h : (s.step x).state.phase = .chatListCurrent)
    (h0 : s.phase ≠ .chatListCurrent) : (s.step x).state.current = true := by
  rcases step_kind s x with e | e <;> rw [e] at h ⊢
  · exact stepMain_sound s x h h0
  · exact absurd h h0

theorem settle_reported (q : State) (hq : Effect.status .chatListCurrent ∈ q.settle.effects) :
    q.settle.state.current = true ∧ q.settle.state.phase = .chatListCurrent := by
  rw [(settle_fields q).2.2.2.2.2.2]
  rw [settle_eq] at hq ⊢
  split at hq
  · rename_i hc
    rw [if_pos hc]
    exact ⟨hc.2, (release_fields _ _).2.1⟩
  · simp [Stepped.none] at hq

/-- `chatListCurrent_sound`, by its report: a step whose effects report `chatListCurrent` leaves the page current. -/
theorem chatListCurrent_reported (s : State) (x : Input) (h : Effect.status .chatListCurrent ∈ (s.step x).effects) :
    (s.step x).state.current = true ∧ (s.step x).state.phase = .chatListCurrent := by
  rcases step_kind s x with e | e <;> rw [e] at h ⊢
  · cases x with
    | chainStarted =>
      exfalso; revert h; simp only [State.stepMain]; unfold State.onChainStarted
      cases s.held <;> by_cases hp : s.phase = .catchingUp <;> simp [hp]
    | chainEnded => exact settle_reported _ h
    | idle =>
      exfalso; revert h; simp only [State.stepMain]; unfold State.onIdle
      by_cases hp : s.phase = .idle <;> simp [hp, release_snd] <;> split <;> simp
    | firstPage cs hole p => exact settle_reported _ h
    | pending p => exact settle_reported _ h
    | timerFired t =>
      exfalso; revert h; simp only [State.stepMain, State.onTimerFired]
      split <;> simp [release_snd, Stepped.none] <;> split <;> simp
  · simp [Stepped.none] at h

/-- The phase stays `chatListCurrent` and the page current through a chain's commit. -/
theorem chainEnded_keeps (s : State) (hk : s.policy.kind = .mainApp) (hp : s.phase = .chatListCurrent)
    (hc : s.current = true) :
    (s.step .chainEnded).state.phase = .chatListCurrent ∧ (s.step .chainEnded).state.current = true := by
  rw [step_main _ _ hk]
  simp only [State.stepMain]
  have hc' : ({ s with committed := true } : State).current = true := by
    simp only [State.current] at hc ⊢; simp_all
  rw [settle_eq, if_neg (by simp [hp])]
  exact ⟨hp, hc'⟩

/-- A hold and its cap's timer go together. -/
def State.timerOk (s : State) : Prop := s.held = s.timer.isSome

theorem settle_timerOk (s : State) (h : s.timerOk) : s.settle.state.timerOk := by
  rw [settle_eq]; split
  · unfold State.timerOk
    rw [(release_fields _ _).1, (release_fields _ _).2.2.2.2.2.2.2.2]
    unfold State.timerOk at h
    cases hh : s.held <;> simp_all
  · exact h

theorem stepMain_timerOk (s : State) (x : Input) (h : s.timerOk) : (s.stepMain x).state.timerOk := by
  cases x with
  | chainStarted =>
    simp only [State.stepMain]; unfold State.onChainStarted State.timerOk at *
    cases hh : s.held <;> by_cases hp : s.phase = .catchingUp <;> simp_all
  | chainEnded => exact settle_timerOk _ (by unfold State.timerOk at *; exact h)
  | idle =>
    simp only [State.stepMain]; unfold State.timerOk
    rw [(onIdle_fields s).2.2.2.2.1, (onIdle_fields s).2.2.2.2.2]
    unfold State.timerOk at h; cases hh : s.held <;> simp_all
  | firstPage cs hole p => exact settle_timerOk _ (by unfold State.timerOk at *; exact h)
  | pending p => exact settle_timerOk _ (by unfold State.timerOk at *; exact h)
  | timerFired t =>
    simp only [State.stepMain, State.onTimerFired]
    split
    · unfold State.timerOk
      simp only
      rw [(release_fields _ _).1, (release_fields _ _).2.2.2.2.2.2.2.2]
      rename_i hc; simp at hc; simp [hc]
    · exact h

theorem step_timerOk (s : State) (x : Input) (h : s.timerOk) : (s.step x).state.timerOk := by
  rcases step_kind s x with e | e <;> rw [e]
  · exact stepMain_timerOk s x h
  · exact h

theorem settle_timer (s : State) (t : Token) (h : s.settle.state.timer = some t) : s.timer = some t := by
  rw [settle_eq] at h; split at h
  · rw [(release_fields _ _).2.2.2.2.2.2.2.2] at h; split at h <;> simp_all
  · exact h

/-- A step's cap's timer is the one it had, or one the step starts. -/
theorem step_timer (s : State) (x : Input) (t : Token) (h : (s.step x).state.timer = some t) :
    s.timer = some t ∨ ∃ m, Effect.startTimer t m ∈ (s.step x).effects := by
  rcases step_kind s x with e | e <;> rw [e] at h ⊢
  · cases x with
    | chainStarted =>
      simp only [State.stepMain] at h ⊢; unfold State.onChainStarted at h ⊢
      cases hh : s.held <;> by_cases hp : s.phase = .catchingUp <;> simp_all
    | chainEnded => exact Or.inl (settle_timer ({ s with committed := true } : State) t h)
    | idle =>
      simp only [State.stepMain] at h
      rw [(onIdle_fields s).2.2.2.2.2] at h
      left; split at h <;> simp_all
    | firstPage cs hole p =>
      exact Or.inl (settle_timer ({ s with known := true, firstPage := cs, holeAbove := hole, pending := p } : State) t h)
    | pending p => exact Or.inl (settle_timer ({ s with pending := p } : State) t h)
    | timerFired t' =>
      simp only [State.stepMain, State.onTimerFired] at h
      left; split at h
      · simp only at h; rw [(release_fields _ _).2.2.2.2.2.2.2.2] at h; split at h <;> simp_all
      · exact h
  · exact Or.inl h

/-- The cap's timer `t` fired while it was the hold's: the hold ends. -/
theorem timerFired_releases (s : State) (t : Token) (hk : s.policy.kind = .mainApp) (ht : s.timer = some t)
    (hh : s.held = true) : (s.step (.timerFired t)).state.held = false := by
  rw [step_main _ _ hk]
  simp only [State.stepMain, State.onTimerFired, hh, ht, beq_self_eq_true, Bool.and_self, ite_true]
  exact (release_fields _ _).1

end SyncCore.Priority
