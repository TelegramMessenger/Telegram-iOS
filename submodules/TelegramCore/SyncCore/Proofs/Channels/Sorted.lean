import Proofs.Channels.Fresh

/-! The tokens a channel step draws are distinct: its effects carry them in increasing order (`freshS_step`), each at
least the old counter and below the new one. The world reads this to know that no two items on their way share a
token. -/

namespace SyncCore.Channels

/-- The tokens of a step's effects, in order. -/
def tokens (r : Stepped H) : List Nat := r.effects.toList.filterMap fun e => e.token?.map (·.n)

/-- `Fresh`, and the effects' tokens increase. -/
def FreshS (s : State H) (r : Stepped H) : Prop := Fresh s r ∧ (tokens r).Pairwise (· < ·)

theorem mem_tokens {r : Stepped H} {n : Nat} (h : n ∈ tokens r) : ∃ e ∈ r.effects, ∃ t, e.token? = some t ∧ t.n = n := by
  simp only [tokens, List.mem_filterMap, Option.map_eq_some_iff] at h
  obtain ⟨e, he, t, ht, rfl⟩ := h
  exact ⟨e, Array.mem_toList_iff.mp he, t, ht, rfl⟩

theorem freshS_base {s s' : State H} {r : Stepped H} (h : s'.nextToken = s.nextToken) (f : FreshS s' r) :
    FreshS s r := ⟨fresh_base h f.1, f.2⟩

theorem freshS_set {s : State H} {id c} {r : Stepped H} (f : FreshS (s.set id c) r) : FreshS s r := freshS_base rfl f

theorem freshS_none (s s' : State H) (h : s'.nextToken = s.nextToken) : FreshS s (Stepped.none s') :=
  ⟨fresh_none s s' h, by simp [tokens, Stepped.none]⟩

theorem freshS_andThen {s : State H} {r : Stepped H} {next : State H → Stepped H}
    (h1 : FreshS s r) (h2 : FreshS r.state (next r.state)) : FreshS s (r.andThen next) := by
  refine ⟨fresh_andThen h1.1 h2.1, ?_⟩
  have ht : tokens (r.andThen next) = tokens r ++ tokens (next r.state) := by
    simp [tokens, Stepped.andThen, List.filterMap_append]
  rw [ht, List.pairwise_append]
  refine ⟨h1.2, h2.2, fun a ha b hb => ?_⟩
  obtain ⟨e1, he1, t1, ht1, rfl⟩ := mem_tokens ha
  obtain ⟨e2, he2, t2, ht2, rfl⟩ := mem_tokens hb
  have := (h1.1.2 e1 he1 t1 ht1).2
  have := (h2.1.2 e2 he2 t2 ht2).1
  omega

theorem freshS_run (s : State H) id c (running : Token → Running) (effect : Token → Effect H)
    (h : ∀ t, ∀ t', (effect t).token? = some t' → t' = t) : FreshS s (s.run id c running effect) :=
  ⟨fresh_run s id c running effect h, by
    simp only [tokens, State.run]
    generalize effect s.token = e
    cases e <;> simp [Effect.token?]⟩

theorem freshS_send (s : State H) id c r b f : FreshS s (s.send id c r b f) :=
  freshS_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)

theorem freshS_poll (s : State H) id c : FreshS s (s.poll id c) :=
  freshS_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)
theorem freshS_reset (s : State H) id c : FreshS s (s.reset id c) :=
  freshS_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)
theorem freshS_onStateRead (s : State H) id c r st : FreshS s (s.onStateRead id c r st) := by
  unfold State.onStateRead; split <;> exact freshS_send ..
theorem freshS_commit (s : State H) id c p a : FreshS s (s.commit id c p a) :=
  freshS_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)
theorem freshS_retry (s : State H) id c r b f : FreshS s (s.retry id c r b f) :=
  freshS_run _ _ _ _ _ (by intro t t' h; simp [Effect.token?] at h; exact h.symm)

theorem freshS_settle (s : State H) id : FreshS s (s.settle id) := by
  refine ⟨fresh_settle s id, ?_⟩
  unfold State.settle
  split
  · dsimp only; split <;> simp [tokens, Effect.token?]
  · simp [tokens, Stepped.none]

theorem freshS_viewTimer (s : State H) id c m : FreshS s (s.viewTimer id c m) := by
  refine ⟨fresh_viewTimer s id c m, ?_⟩
  unfold State.viewTimer
  split
  · simp [tokens, Effect.token?]
  · simp [tokens, Stepped.none]

theorem freshS_pollOrWait (s : State H) id c : FreshS s (s.pollOrWait id c) := by
  unfold State.pollOrWait; split
  · exact freshS_poll ..
  · exact freshS_viewTimer ..

theorem freshS_sequenceHeld (s : State H) id c : FreshS s (s.sequenceHeld id c) := by
  unfold State.sequenceHeld; split
  · exact freshS_pollOrWait ..
  · dsimp only
    split
    · exact freshS_pollOrWait ..
    · exact freshS_commit ..

theorem freshS_next (s : State H) id c : FreshS s (s.next id c) := by
  unfold State.next
  split
  · exact freshS_none _ _ rfl
  split
  · exact freshS_set (freshS_settle ..)
  split
  · exact freshS_reset ..
  split
  · exact freshS_sequenceHeld ..
  · exact freshS_pollOrWait ..


theorem freshS_exclude (s : State H) id c : FreshS s (s.exclude id c) := freshS_next ..

theorem freshS_onAnswer (s : State H) id c r b f a : FreshS s (s.onAnswer id c r b f a) := by
  unfold State.onAnswer
  dsimp only
  split <;> (try split) <;> (try split) <;> first
    | exact freshS_next .. | exact freshS_commit .. | exact freshS_exclude .. | exact freshS_retry ..

theorem freshS_onCommitted (s : State H) id c p a r : FreshS s (s.onCommitted id c p a r) := by
  unfold State.onCommitted
  split
  all_goals first
    | exact freshS_next ..
    | exact freshS_set (freshS_andThen (freshS_settle ..) (freshS_next ..))

theorem freshS_ite {s : State H} {c : Prop} [Decidable c] {a b : Stepped H} (ha : FreshS s a) (hb : FreshS s b) :
    FreshS s (if c then a else b) := by
  split
  · exact ha
  · exact hb

theorem freshS_settled {s : State H} {r : Stepped H} (f : FreshS s r) :
    FreshS s { r with effects := r.effects.push .resetsSettled } := by
  refine ⟨fresh_settled f.1, ?_⟩
  have : tokens ({ r with effects := r.effects.push .resetsSettled } : Stepped H) = tokens r := by
    simp [tokens, Effect.token?]
  rw [this]; exact f.2

theorem freshS_step (s : State H) (i : Input H) : FreshS s (s.step i) := by
  cases i with
  | pushed g src =>
    simp only [State.step, State.onPushed]; cases g <;> exact freshS_next ..
  | resetAsked ids fromAccount =>
    have hfold : ∀ (l : List ChannelId) (acc : Stepped H), FreshS s acc →
        FreshS s (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) := by
      intro l; induction l with
      | nil => intro acc h; exact h
      | cons x xs ih =>
        intro acc h; apply ih; apply freshS_andThen h
        unfold State.askReset; dsimp only; split
        · exact freshS_none _ _ rfl
        · exact freshS_next ..
    simp only [State.step, State.onResetAsked]
    apply freshS_ite
    · apply freshS_settled; apply hfold; exact freshS_none _ _ rfl
    · apply hfold; exact freshS_none _ _ rfl
  | sighted id => simp only [State.step, State.onSighted]; split <;> first | exact freshS_next .. | exact freshS_none _ _ rfl
  | watched id =>
    simp only [State.step]; split
    · simp only [State.onWatched]; split
      · exact freshS_viewTimer ..
      · exact freshS_none _ _ rfl
    · exact freshS_none _ _ rfl
  | unwatched id =>
    simp only [State.step]; split
    · exact freshS_none _ _ rfl
    · exact freshS_none _ _ rfl
  | storeChanged id st =>
    simp only [State.step, State.onStoreChanged]; split
    · exact freshS_none _ _ rfl
    · exact freshS_next ..
  | opened id =>
    simp only [State.step]; split
    · exact freshS_next ..
    · exact freshS_none _ _ rfl
  | stateRead t st =>
    simp only [State.step]; split
    · split
      · split
        · exact freshS_onStateRead ..
        · exact freshS_none _ _ rfl
      · exact freshS_none _ _ rfl
    · exact freshS_none _ _ rfl
  | answered t r a =>
    simp only [State.step]; split
    · split
      · split
        · exact freshS_onAnswer ..
        · exact freshS_none _ _ rfl
      · exact freshS_none _ _ rfl
    · exact freshS_none _ _ rfl
  | committed t r =>
    simp only [State.step]; split
    · split
      · split
        · exact freshS_onCommitted ..
        · exact freshS_none _ _ rfl
      · exact freshS_none _ _ rfl
    · exact freshS_none _ _ rfl
  | timerFired t =>
    simp only [State.step]; split
    · rename_i id c _
      simp only [State.onTimerFired]; split
      · split
        · split
          · exact freshS_next ..
          · exact freshS_send ..
        · exact freshS_none _ _ rfl
      · split
        · (try dsimp only); split
          · exact freshS_next ..
          · exact freshS_none _ _ rfl
        · exact freshS_none _ _ rfl
    · exact freshS_none _ _ rfl
end SyncCore.Channels
