import SyncCore.Channels.Step

/-! The channel machine's tokens are fresh: the counter never goes back, and every effect's token is one the step
drew (`fresh_step`), so a result can only ever answer the request it was made for. -/

namespace SyncCore.Channels

/-- `r` was stepped from `s` with fresh tokens: the counter never goes back, and every effect's token is one it drew. -/
def Fresh (s : State H) (r : Stepped H) : Prop :=
  s.nextToken ≤ r.state.nextToken ∧
    ∀ e ∈ r.effects, ∀ t, e.token? = some t → s.nextToken ≤ t.n ∧ t.n < r.state.nextToken

@[simp] theorem set_nextToken (s : State H) (id : ChannelId) (c : Channel H) : (s.set id c).nextToken = s.nextToken := rfl

theorem fresh_base {s s' : State H} {r : Stepped H} (h : s'.nextToken = s.nextToken) (f : Fresh s' r) :
    Fresh s r := by
  unfold Fresh at *; rw [← h]; exact f

theorem fresh_set {s : State H} {id c} {r : Stepped H} (f : Fresh (s.set id c) r) : Fresh s r := fresh_base rfl f

theorem fresh_none (s s' : State H) (h : s'.nextToken = s.nextToken) : Fresh s (Stepped.none s') := by
  simp [Fresh, Stepped.none, h]

theorem fresh_andThen {s : State H} {r : Stepped H} {next : State H → Stepped H}
    (h1 : Fresh s r) (h2 : Fresh r.state (next r.state)) : Fresh s (r.andThen next) := by
  obtain ⟨m1, e1⟩ := h1
  obtain ⟨m2, e2⟩ := h2
  refine ⟨Nat.le_trans m1 m2, ?_⟩
  intro e he t ht
  simp only [Stepped.andThen, Array.mem_append] at he
  rcases he with he | he
  · have := e1 e he t ht; exact ⟨this.1, Nat.lt_of_lt_of_le this.2 m2⟩
  · have := e2 e he t ht; exact ⟨Nat.le_trans m1 this.1, this.2⟩

theorem fresh_run (s : State H) id c (running : Token → Running) (effect : Token → Effect H)
    (h : ∀ t, ∀ t', (effect t).token? = some t' → t' = t) : Fresh s (s.run id c running effect) := by
  refine ⟨by simp [State.run], ?_⟩
  intro e he t ht
  simp [State.run] at he
  subst he
  have := h _ _ ht
  subst this
  simp [State.run, State.token]

theorem fresh_send (s : State H) id c r b f : Fresh s (s.send id c r b f) :=
  fresh_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)

theorem fresh_poll (s : State H) id c : Fresh s (s.poll id c) :=
  fresh_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)
theorem fresh_reset (s : State H) id c : Fresh s (s.reset id c) :=
  fresh_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)
theorem fresh_onStateRead (s : State H) id c r st : Fresh s (s.onStateRead id c r st) := by
  unfold State.onStateRead; split <;> exact fresh_send ..
theorem fresh_commit (s : State H) id c p a : Fresh s (s.commit id c p a) :=
  fresh_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)
theorem fresh_retry (s : State H) id c r b f : Fresh s (s.retry id c r b f) :=
  fresh_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)

theorem fresh_settle (s : State H) id : Fresh s (s.settle id) := by
  unfold State.settle
  split
  · refine ⟨by simp, ?_⟩
    intro e he t ht
    dsimp only at he
    split at he <;> simp_all [Effect.token?]
  · exact fresh_none _ _ rfl

theorem fresh_viewTimer (s : State H) id c m : Fresh s (s.viewTimer id c m) := by
  unfold State.viewTimer
  split
  · refine ⟨by simp, ?_⟩
    intro e he t ht
    simp at he; subst he; simp [Effect.token?] at ht; subst ht; simp [State.token]
  · exact fresh_none _ _ rfl

theorem fresh_pollOrWait (s : State H) id c : Fresh s (s.pollOrWait id c) := by
  unfold State.pollOrWait; split
  · exact fresh_poll ..
  · exact fresh_viewTimer ..

theorem fresh_sequenceHeld (s : State H) id c : Fresh s (s.sequenceHeld id c) := by
  unfold State.sequenceHeld; split
  · exact fresh_pollOrWait ..
  · dsimp only
    split
    · exact fresh_pollOrWait ..
    · exact fresh_commit ..

theorem fresh_next (s : State H) id c : Fresh s (s.next id c) := by
  unfold State.next
  split
  · exact fresh_none _ _ rfl
  split
  · exact fresh_set (fresh_settle ..)
  split
  · exact fresh_reset ..
  split
  · exact fresh_sequenceHeld ..
  · exact fresh_pollOrWait ..


theorem fresh_exclude (s : State H) id c : Fresh s (s.exclude id c) := fresh_next ..

theorem fresh_onAnswer (s : State H) id c r b f a : Fresh s (s.onAnswer id c r b f a) := by
  unfold State.onAnswer
  dsimp only
  split <;> (try split) <;> (try split) <;> first
    | exact fresh_next .. | exact fresh_commit .. | exact fresh_exclude .. | exact fresh_retry ..

theorem fresh_onCommitted (s : State H) id c p a r : Fresh s (s.onCommitted id c p a r) := by
  unfold State.onCommitted
  split
  all_goals first
    | exact fresh_next ..
    | exact fresh_set (fresh_andThen (fresh_settle ..) (fresh_next ..))

theorem fresh_ite {s : State H} {c : Prop} [Decidable c] {a b : Stepped H} (ha : Fresh s a) (hb : Fresh s b) :
    Fresh s (if c then a else b) := by
  split
  · exact ha
  · exact hb

theorem fresh_settled {s : State H} {r : Stepped H} (f : Fresh s r) :
    Fresh s { r with effects := r.effects.push .resetsSettled } := by
  obtain ⟨m, e⟩ := f
  refine ⟨m, ?_⟩
  intro e' he t ht
  rw [Array.mem_push] at he
  rcases he with he | he
  · exact e e' he t ht
  · subst he; simp [Effect.token?] at ht

theorem fresh_step (s : State H) (i : Input H) : Fresh s (s.step i) := by
  cases i with
  | pushed g src =>
    simp only [State.step, State.onPushed]; cases g <;> exact fresh_next ..
  | resetAsked ids fromAccount =>
    have hfold : ∀ (l : List ChannelId) (acc : Stepped H), Fresh s acc →
        Fresh s (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) := by
      intro l; induction l with
      | nil => intro acc h; exact h
      | cons x xs ih =>
        intro acc h; apply ih; apply fresh_andThen h
        unfold State.askReset; dsimp only; split
        · exact fresh_none _ _ rfl
        · exact fresh_next ..
    simp only [State.step, State.onResetAsked]
    apply fresh_ite
    · apply fresh_settled; apply hfold; exact fresh_none _ _ rfl
    · apply hfold; exact fresh_none _ _ rfl
  | sighted id => simp only [State.step, State.onSighted]; split <;> first | exact fresh_next .. | exact fresh_none _ _ rfl
  | watched id =>
    simp only [State.step]; split
    · simp only [State.onWatched]; split
      · exact fresh_viewTimer ..
      · exact fresh_none _ _ rfl
    · exact fresh_none _ _ rfl
  | unwatched id =>
    simp only [State.step]; split
    · exact fresh_none _ _ rfl
    · exact fresh_none _ _ rfl
  | storeChanged id st =>
    simp only [State.step, State.onStoreChanged]; split
    · exact fresh_none _ _ rfl
    · exact fresh_next ..
  | opened id =>
    simp only [State.step]; split
    · exact fresh_next ..
    · exact fresh_none _ _ rfl
  | stateRead t st =>
    simp only [State.step]; split
    · split
      · split
        · exact fresh_onStateRead ..
        · exact fresh_none _ _ rfl
      · exact fresh_none _ _ rfl
    · exact fresh_none _ _ rfl
  | answered t r a =>
    simp only [State.step]; split
    · split
      · split
        · exact fresh_onAnswer ..
        · exact fresh_none _ _ rfl
      · exact fresh_none _ _ rfl
    · exact fresh_none _ _ rfl
  | committed t r =>
    simp only [State.step]; split
    · split
      · split
        · exact fresh_onCommitted ..
        · exact fresh_none _ _ rfl
      · exact fresh_none _ _ rfl
    · exact fresh_none _ _ rfl
  | timerFired t =>
    simp only [State.step]; split
    · rename_i id c _
      simp only [State.onTimerFired]; split
      · split
        · split
          · exact fresh_next ..
          · exact fresh_send ..
        · exact fresh_none _ _ rfl
      · split
        · (try dsimp only); split
          · exact fresh_next ..
          · exact fresh_none _ _ rfl
        · exact fresh_none _ _ rfl
    · exact fresh_none _ _ rfl
end SyncCore.Channels
