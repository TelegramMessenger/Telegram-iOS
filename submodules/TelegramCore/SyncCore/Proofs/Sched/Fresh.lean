import Proofs.Sched.Queue

/-!
The scheduler's tokens (spec §7.2's `sched_tokens_fresh`, its second half; the one machine's phase A, Task 11): in every
reachable state the running jobs' tokens are distinct, the domain timers' too, no running job's token is a backoff's or a
domain timer's, no backoff's is a domain timer's, and every token is below the counter. So a token names at most one
thing, and a new one names nothing yet. (A batch's backoff is one timer for all its wants: its records share it.)
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

structure State.TokensOk (s : State K W) : Prop where
  runNodup : (s.running.map (·.token)).Nodup
  timersNodup : (s.timers.map (·.1)).Nodup
  runWait : ∀ r ∈ s.running, ∀ w ∈ s.waiting, w.timer ≠ some r.token
  runTimer : ∀ r ∈ s.running, ∀ e ∈ s.timers, e.1 ≠ r.token
  waitTimer : ∀ w ∈ s.waiting, ∀ e ∈ s.timers, w.timer ≠ some e.1
  runFresh : ∀ r ∈ s.running, r.token.n < s.nextToken
  waitFresh : ∀ w ∈ s.waiting, ∀ t, w.timer = some t → t.n < s.nextToken
  timerFresh : ∀ e ∈ s.timers, e.1.n < s.nextToken

/-- `s'` keeps the invariant when each token it holds is one `s` held in the same place, or the one fresh token
`⟨s.nextToken⟩` (which `s'` counts past), held in one place only (several backoff records may share it). -/
theorem tokensOk_of {s s' : State K W} (h : s.TokensOk) (fresh : Bool)
    (hn : s'.nextToken = s.nextToken + (if fresh then 1 else 0))
    (hrun : ∀ r ∈ s'.running, (∃ r0 ∈ s.running, r0.token = r.token) ∨ (fresh ∧ r.token = s.token))
    (hrunNodup : (s'.running.map (·.token)).Nodup)
    (hwait : ∀ w ∈ s'.waiting, ∀ t, w.timer = some t → (∃ w0 ∈ s.waiting, w0.timer = some t) ∨ (fresh ∧ t = s.token))
    (htim : ∀ e ∈ s'.timers, (∃ e0 ∈ s.timers, e0.1 = e.1) ∨ (fresh ∧ e.1 = s.token))
    (htimNodup : (s'.timers.map (·.1)).Nodup)
    (hrw : ∀ r ∈ s'.running, r.token = s.token → ∀ w ∈ s'.waiting, w.timer ≠ some s.token)
    (hrt : ∀ r ∈ s'.running, r.token = s.token → ∀ e ∈ s'.timers, e.1 ≠ s.token)
    (hwt : ∀ w ∈ s'.waiting, w.timer = some s.token → ∀ e ∈ s'.timers, e.1 ≠ s.token) : s'.TokensOk := by
  have old_lt : ∀ {t : Token}, t.n < s.nextToken → t ≠ s.token := fun ht he => by
    subst he; simp [State.token] at ht
  refine ⟨hrunNodup, htimNodup, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro r hr w hw heq
    rcases hrun r hr with ⟨r0, hr0, hrt0⟩ | ⟨_, hrs⟩
    · rcases hwait w hw r.token heq with ⟨w0, hw0, hwt0⟩ | ⟨_, hws⟩
      · exact h.runWait r0 hr0 w0 hw0 (hrt0 ▸ hwt0)
      · exact old_lt (h.runFresh r0 hr0) (hrt0.trans hws)
    · exact hrw r hr hrs w hw (hrs ▸ heq)
  · intro r hr e he heq
    rcases hrun r hr with ⟨r0, hr0, hrt0⟩ | ⟨_, hrs⟩
    · rcases htim e he with ⟨e0, he0, het0⟩ | ⟨_, hes⟩
      · exact h.runTimer r0 hr0 e0 he0 (het0.trans (heq.trans hrt0.symm))
      · exact old_lt (h.runFresh r0 hr0) (hrt0.trans (heq.symm.trans hes))
    · exact hrt r hr hrs e he (heq.trans hrs)
  · intro w hw e he heq
    rcases htim e he with ⟨e0, he0, het0⟩ | ⟨_, hes⟩
    · rcases hwait w hw e.1 heq with ⟨w0, hw0, hwt0⟩ | ⟨_, hws⟩
      · exact h.waitTimer w0 hw0 e0 he0 (het0 ▸ hwt0)
      · exact old_lt (h.timerFresh e0 he0) (het0.trans hws)
    · exact hwt w hw (hes ▸ heq) e he hes
  · intro r hr
    rcases hrun r hr with ⟨r0, hr0, hrt0⟩ | ⟨hf, hrs⟩
    · have := h.runFresh r0 hr0; rw [hn, ← hrt0]; split <;> omega
    · rw [hn, hrs]; simp [hf, State.token]
  · intro w hw t ht
    rcases hwait w hw t ht with ⟨w0, hw0, hwt0⟩ | ⟨hf, hts⟩
    · have := h.waitFresh w0 hw0 t hwt0; rw [hn]; split <;> omega
    · rw [hn, hts]; simp [hf, State.token]
  · intro e he
    rcases htim e he with ⟨e0, he0, het0⟩ | ⟨hf, hes⟩
    · have := h.timerFresh e0 he0; rw [hn, ← het0]; split <;> omega
    · rw [hn, hes]; simp [hf, State.token]

/-! ### Old tokens are not the fresh one -/

theorem State.TokensOk.run_ne {s : State K W} (h : s.TokensOk) : ∀ r ∈ s.running, r.token ≠ s.token := fun r hr he => by
  have := h.runFresh r hr; rw [he] at this; simp [State.token] at this

theorem State.TokensOk.wait_ne {s : State K W} (h : s.TokensOk) : ∀ w ∈ s.waiting, w.timer ≠ some s.token := fun w hw he => by
  have := h.waitFresh w hw _ he; simp [State.token] at this

theorem State.TokensOk.timer_ne {s : State K W} (h : s.TokensOk) : ∀ e ∈ s.timers, e.1 ≠ s.token := fun e he hq => by
  have := h.timerFresh e he; rw [hq] at this; simp [State.token] at this

/-- Nothing new: every token `s'` holds `s` held in the same place, and the counter stands. -/
theorem tokensOk_shrink {s s' : State K W} (h : s.TokensOk) (hn : s'.nextToken = s.nextToken)
    (hrun : (s'.running.map (·.token)).Sublist (s.running.map (·.token)))
    (hwait : ∀ w ∈ s'.waiting, ∀ t, w.timer = some t → ∃ w0 ∈ s.waiting, w0.timer = some t)
    (htim : (s'.timers.map (·.1)).Sublist (s.timers.map (·.1))) : s'.TokensOk := by
  have hrun' : ∀ r ∈ s'.running, ∃ r0 ∈ s.running, r0.token = r.token := fun r hr => by
    have := hrun.subset (List.mem_map_of_mem hr)
    simpa using this
  have htim' : ∀ e ∈ s'.timers, ∃ e0 ∈ s.timers, e0.1 = e.1 := fun e he => by
    have := htim.subset (List.mem_map_of_mem (f := (·.1)) he)
    simpa using this
  refine tokensOk_of h false (by simp [hn]) (fun r hr => Or.inl (hrun' r hr)) (h.runNodup.sublist hrun)
    (fun w hw t ht => Or.inl (hwait w hw t ht)) (fun e he => Or.inl (htim' e he)) (h.timersNodup.sublist htim)
    ?_ ?_ ?_
  · intro r hr hrs; obtain ⟨r0, hr0, he⟩ := hrun' r hr; exact absurd (he.trans hrs) (h.run_ne r0 hr0)
  · intro r hr hrs; obtain ⟨r0, hr0, he⟩ := hrun' r hr; exact absurd (he.trans hrs) (h.run_ne r0 hr0)
  · intro w hw hws; obtain ⟨w0, hw0, he⟩ := hwait w hw _ hws; exact absurd he (h.wait_ne w0 hw0)

theorem sub_filter_map {α β : Type} (f : α → β) (p : α → Bool) (l : List α) : ((l.filter p).map f).Sublist (l.map f) :=
  (List.filter_sublist).map f

/-! ### Each handler keeps the tokens apart -/

theorem drop_ok {s : State K W} (h : s.TokensOk) (t : Token) : (s.drop t).TokensOk :=
  tokensOk_shrink h rfl (sub_filter_map _ _ _) (fun w hw t ht => ⟨w, hw, ht⟩) (List.Sublist.refl _)

/-- A fresh running job. -/
theorem addRun_ok {s : State K W} (h : s.TokensOk) (s' : State K W) (j : Running K W)
    (hn : s'.nextToken = s.nextToken + 1) (hr : s'.running = s.running ++ [j]) (hj : j.token = s.token)
    (hw : s'.waiting = s.waiting) (ht : s'.timers = s.timers) : s'.TokensOk := by
  refine tokensOk_of h true (by simp [hn]) ?_ ?_ ?_ ?_ ?_ ?_ ?_ ?_
  · intro r hr'; rw [hr] at hr'
    rcases List.mem_append.mp hr' with hr' | hr'
    · exact Or.inl ⟨r, hr', rfl⟩
    · simp at hr'; subst hr'; exact Or.inr ⟨rfl, hj⟩
  · rw [hr, List.map_append]
    refine List.nodup_append.mpr ⟨h.runNodup, by simp, ?_⟩
    intro a ha b hb hab; simp at hb; subst hb
    obtain ⟨r, hr', rfl⟩ := List.mem_map.mp ha
    exact h.run_ne r hr' (hab.trans hj)
  · intro w hw' t ht'; rw [hw] at hw'; exact Or.inl ⟨w, hw', ht'⟩
  · intro e he; rw [ht] at he; exact Or.inl ⟨e, he, rfl⟩
  · rw [ht]; exact h.timersNodup
  · intro _ _ _ w hw'; rw [hw] at hw'; exact h.wait_ne w hw'
  · intro _ _ _ e he; rw [ht] at he; exact h.timer_ne e he
  · intro w hw' hws; rw [hw] at hw'; exact absurd hws (h.wait_ne w hw')

/-- Fresh waiting records (a backoff, a delay, a cooldown, a pause: a batch's records share one timer). -/
theorem addWait_ok {s : State K W} (h : s.TokensOk) (s' : State K W) (fresh : List (Waiting K))
    (kept : List (Waiting K)) (hn : s'.nextToken = s.nextToken + 1) (hw : s'.waiting = fresh ++ kept)
    (hfresh : ∀ w ∈ fresh, w.timer = some s.token) (hkept : ∀ w ∈ kept, w ∈ s.waiting)
    (hr : (s'.running.map (·.token)).Sublist (s.running.map (·.token))) (ht : s'.timers = s.timers) :
    s'.TokensOk := by
  have hrun' : ∀ r ∈ s'.running, ∃ r0 ∈ s.running, r0.token = r.token := fun r hr' => by
    have := hr.subset (List.mem_map_of_mem hr'); simpa using this
  refine tokensOk_of h true (by simp [hn]) (fun r hr' => Or.inl (hrun' r hr')) (h.runNodup.sublist hr) ?_ ?_ ?_ ?_ ?_ ?_
  · intro w hw' t ht'; rw [hw] at hw'
    rcases List.mem_append.mp hw' with hw' | hw'
    · exact Or.inr ⟨rfl, Option.some.inj ((hfresh w hw').symm.trans ht').symm⟩
    · exact Or.inl ⟨w, hkept w hw', ht'⟩
  · intro e he; rw [ht] at he; exact Or.inl ⟨e, he, rfl⟩
  · rw [ht]; exact h.timersNodup
  · intro r hr' hrs; obtain ⟨r0, hr0, he⟩ := hrun' r hr'; exact absurd (he.trans hrs) (h.run_ne r0 hr0)
  · intro r hr' hrs; obtain ⟨r0, hr0, he⟩ := hrun' r hr'; exact absurd (he.trans hrs) (h.run_ne r0 hr0)
  · intro _ _ _ e he; rw [ht] at he; exact h.timer_ne e he

/-- A fresh domain timer. -/
theorem addTimer_ok {s : State K W} (h : s.TokensOk) (k : K) :
    ({ s with nextToken := s.nextToken + 1, timers := s.timers ++ [(s.token, k)] } : State K W).TokensOk := by
  refine tokensOk_of h true (by simp) (fun r hr => Or.inl ⟨r, hr, rfl⟩) h.runNodup
    (fun w hw t ht => Or.inl ⟨w, hw, ht⟩) ?_ ?_ ?_ ?_ ?_
  · intro e he
    rcases List.mem_append.mp he with he | he
    · exact Or.inl ⟨e, he, rfl⟩
    · simp at he; subst he; exact Or.inr ⟨rfl, rfl⟩
  · simp only [List.map_append, List.map_cons, List.map_nil]
    refine List.nodup_append.mpr ⟨h.timersNodup, by simp, ?_⟩
    intro a ha b hb hab; simp at hb; subst hb
    obtain ⟨e, he, rfl⟩ := List.mem_map.mp ha
    exact h.timer_ne e he hab
  · intro r hr hrs; exact absurd hrs (h.run_ne r hr)
  · intro r hr hrs; exact absurd hrs (h.run_ne r hr)
  · intro w hw hws; exact absurd hws (h.wait_ne w hw)

theorem map_replace_nodup {α : Type} [DecidableEq α] {a b : α} : ∀ {l : List α}, l.Nodup → b ∉ l →
    (l.map fun t => if t == a then b else t).Nodup
  | [], _, _ => List.nodup_nil
  | x :: l, hl, hb => by
    simp only [List.nodup_cons, List.mem_cons, not_or] at hl hb
    obtain ⟨hx, hl⟩ := hl
    simp only [List.map_cons, List.nodup_cons]
    refine ⟨?_, map_replace_nodup hl hb.2⟩
    intro hm
    obtain ⟨y, hy, hyeq⟩ := List.mem_map.mp hm
    by_cases hya : y = a
    · by_cases hxa : x = a
      · subst hya; subst hxa; exact hx hy
      · simp [hya, hxa] at hyeq; exact hb.1 (by first | exact hyeq | exact hyeq.symm)
    · by_cases hxa : x = a
      · simp [hya, hxa] at hyeq; subst hyeq; exact hb.2 hy
      · simp [hya, hxa] at hyeq; subst hyeq; exact hx hy

theorem advance_ok {s : State K W} (h : s.TokensOk) (r : Running K W) (stage : Stage) :
    (s.advance r stage).state.TokensOk := by
  simp only [State.advance]
  refine tokensOk_of h true (by simp) ?_ ?_ (fun w hw t ht => Or.inl ⟨w, hw, ht⟩) (fun e he => Or.inl ⟨e, he, rfl⟩)
    h.timersNodup ?_ ?_ ?_
  · intro g hg
    obtain ⟨g0, hg0, rfl⟩ := List.mem_map.mp hg
    split
    · exact Or.inr ⟨rfl, rfl⟩
    · exact Or.inl ⟨g0, hg0, rfl⟩
  · have : (s.running.map fun g => if g.token == r.token then { g with token := s.token, stage } else g).map (·.token) =
        (s.running.map (·.token)).map fun t => if t == r.token then s.token else t := by
      simp only [List.map_map]
      exact List.map_congr_left fun g _ => by simp only [Function.comp_apply]; split <;> simp_all
    rw [this]
    exact map_replace_nodup h.runNodup fun hm => by
      obtain ⟨g, hg, he⟩ := List.mem_map.mp hm; exact h.run_ne g hg he
  · intro _ _ _ w hw; exact h.wait_ne w hw
  · intro _ _ _ e he; exact h.timer_ne e he
  · intro w hw hws; exact absurd hws (h.wait_ne w hw)

theorem sameFields_ok {s s' : State K W} (h : s.TokensOk) (hn : s'.nextToken = s.nextToken)
    (hr : s'.running = s.running) (hw : s'.waiting = s.waiting) (ht : s'.timers = s.timers) : s'.TokensOk :=
  tokensOk_shrink h hn (by rw [hr]; exact List.Sublist.refl _) (fun w hw' t ht' => ⟨w, hw ▸ hw', ht'⟩)
    (by rw [ht]; exact List.Sublist.refl _)

theorem waitSub_ok {s s' : State K W} (h : s.TokensOk) (hn : s'.nextToken = s.nextToken)
    (hr : (s'.running.map (·.token)).Sublist (s.running.map (·.token)))
    (hw : ∀ w ∈ s'.waiting, w ∈ s.waiting) (ht : s'.timers = s.timers) : s'.TokensOk :=
  tokensOk_shrink h hn hr (fun w hw' t ht' => ⟨w, hw w hw', ht'⟩) (by rw [ht]; exact List.Sublist.refl _)

theorem requeue_fields (s : State K W) (r : Running K W) : (s.requeue spec r).running = s.running ∧
    (s.requeue spec r).waiting = s.waiting ∧ (s.requeue spec r).timers = s.timers ∧
    (s.requeue spec r).nextToken = s.nextToken := by
  unfold State.requeue; split <;> (try split) <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem requeue_running (s : State K W) (r : Running K W) : (s.requeue spec r).running = s.running :=
  (requeue_fields s r).1
theorem requeue_waiting (s : State K W) (r : Running K W) : (s.requeue spec r).waiting = s.waiting :=
  (requeue_fields s r).2.1
theorem requeue_timers (s : State K W) (r : Running K W) : (s.requeue spec r).timers = s.timers :=
  (requeue_fields s r).2.2.1
theorem requeue_nextToken (s : State K W) (r : Running K W) : (s.requeue spec r).nextToken = s.nextToken :=
  (requeue_fields s r).2.2.2

theorem enqueue_tok {s : State K W} (h : s.TokensOk) (k : K) (w : W) : (s.enqueue spec k w).state.TokensOk := by
  unfold State.enqueue
  simp only
  split
  · exact addWait_ok h _ [_] _ rfl rfl (by simp [State.token]) (fun x hx => (List.mem_filter.mp hx).1)
      (List.Sublist.refl _) rfl
  · exact sameFields_ok h rfl rfl rfl rfl

theorem onWant_tok {s : State K W} (h : s.TokensOk) (k : K) (w : W) : (s.onWant spec k w).state.TokensOk := by
  dsimp only [State.onWant]
  split
  · exact h
  · split
    · simp only [Stepped.andThen]
      exact enqueue_tok (drop_ok h _) _ _
    · exact enqueue_tok h _ _

theorem onUnwant_tok {s : State K W} (h : s.TokensOk) (k : K) : (s.onUnwant spec k).state.TokensOk := by
  dsimp only [State.onUnwant]
  split
  · split
    · exact waitSub_ok h rfl (List.Sublist.refl _) (fun x hx => (List.mem_filter.mp hx).1) rfl
    · exact waitSub_ok h rfl (List.Sublist.refl _) (fun x hx => (List.mem_filter.mp hx).1) rfl
    · exact waitSub_ok h rfl (sub_filter_map _ _ _) (fun x hx => (List.mem_filter.mp hx).1) rfl
  · exact waitSub_ok h rfl (List.Sublist.refl _) (fun x hx => (List.mem_filter.mp hx).1) rfl

theorem finish_tok {s : State K W} (h : s.TokensOk) (r : Running K W) (o : Outcome W) :
    (s.finish spec r o).state.TokensOk := by
  dsimp only [State.finish]
  cases hc : (runningPolicy spec r).cooldown <;> simp only
  · exact waitSub_ok h rfl (sub_filter_map _ _ _) (fun x hx => (List.mem_filter.mp hx).1) rfl
  · exact addWait_ok h _ [_] _ rfl rfl (by simp [State.drop, State.token]) (fun x hx => (List.mem_filter.mp hx).1)
      (sub_filter_map _ _ _) rfl

theorem backOff_tok {s : State K W} (h : s.TokensOk) (r : Running K W) : (s.backOff spec r).state.TokensOk := by
  unfold State.backOff
  simp only [requeue_running, requeue_waiting, requeue_timers, requeue_nextToken, State.drop, State.waitingButJob,
    State.token]
  refine addWait_ok h _ _ _ (by simp) rfl ?_ (fun x hx => (List.mem_filter.mp hx).1) (sub_filter_map _ _ _) rfl
  intro x hx; simp at hx; obtain ⟨m, _, rfl⟩ := hx; simp [State.token]

theorem again_tok {s : State K W} (h : s.TokensOk) (r : Running K W) (want : Option W) (keep : Bool) :
    (s.again spec r want keep).state.TokensOk := by
  unfold State.again
  simp only [Stepped.none]
  split <;> split <;>
    simp only [requeue_running, requeue_waiting, requeue_timers, requeue_nextToken, State.drop, State.waitingButJob] <;>
    first
    | exact waitSub_ok h (by simp [requeue_nextToken]) (by rw [requeue_running]; exact sub_filter_map _ _ _)
        (fun x hx => by rw [requeue_waiting] at hx; exact hx) (by simp [requeue_timers])
    | exact waitSub_ok h (by simp [requeue_nextToken]) (by simp only [requeue_running]; exact sub_filter_map _ _ _)
        (fun x hx => (List.mem_filter.mp hx).1) (by simp [requeue_timers])

theorem onOutcome_tok {s : State K W} (h : s.TokensOk) (r : Running K W) (o : Outcome W) :
    (s.onOutcome spec r o).state.TokensOk := by
  cases o <;> simp only [State.onOutcome]
  · exact advance_ok h r _
  · exact advance_ok h r _
  · exact finish_tok h r _
  · exact again_tok h r _ _
  · exact backOff_tok h r
  · unfold State.onDefinite
    split
    · exact finish_tok h r _
    · exact finish_tok h r _
    · exact backOff_tok h r
    · exact addWait_ok h _ [_] _ rfl rfl (by simp [State.drop, State.token]) (fun x hx => (List.mem_filter.mp hx).1)
        (sub_filter_map _ _ _) rfl

theorem onTimerFired_tok {s : State K W} (h : s.TokensOk) (t : Token) : (s.onTimerFired spec t).state.TokensOk := by
  dsimp only [State.onTimerFired, Stepped.none]
  split
  · dsimp only
    refine tokensOk_shrink h rfl (List.Sublist.refl _) ?_ (List.Sublist.refl _)
    intro w hw t' ht'
    have hw1 : w ∈ (s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).filter
        fun w => !(w.cooldown && w.timer.isNone) := by
      split at hw
      · exact (List.mem_filter.mp hw).1
      · exact hw
    obtain ⟨w0, hw0, rfl⟩ := List.mem_map.mp (List.mem_filter.mp hw1).1
    refine ⟨w0, hw0, ?_⟩
    split at ht'
    · simp at ht'
    · exact ht'
  · split
    · dsimp only
      exact tokensOk_shrink h rfl (List.Sublist.refl _) (fun w hw t ht => ⟨w, hw, ht⟩) (sub_filter_map _ _ _)
    · split
      · dsimp only
        refine tokensOk_shrink h rfl ?_ (fun w hw t ht => ⟨w, hw, ht⟩) (List.Sublist.refl _)
        have : (s.running.map fun r => if r.token == t then { r with expired := true } else r).map (·.token) =
            s.running.map (·.token) := by
          simp only [List.map_map]
          exact List.map_congr_left fun r _ => by simp only [Function.comp_apply]; split <;> rfl
        rw [this]; exact List.Sublist.refl _
      · exact h

theorem onDropSlot_tok {s : State K W} (h : s.TokensOk) (k : K) : (s.onDropSlot spec k).state.TokensOk := by
  dsimp only [State.onDropSlot]
  have h1 := waitSub_ok (s := s) (s' := { s with waiting := s.waiting.filter fun w =>
      !(w.key == k || spec.sameSlot w.key k || spec.sameSlot k w.key) || w.cooldown }) h rfl (List.Sublist.refl _)
    (fun x hx => (List.mem_filter.mp hx).1) rfl
  split
  · split
    · exact h1
    · exact h1
    · exact drop_ok h1 _
  · exact h1

theorem apply_tok {s : State K W} (h : s.TokensOk) (i : Input K W) : (s.apply spec i).state.TokensOk := by
  cases i <;> simp only [State.apply]
  · exact onWant_tok h _ _
  · exact onUnwant_tok h _
  · dsimp only [State.onAnswered]
    split
    · split
      · exact onOutcome_tok h _ _
      · exact h
    · exact h
  · exact onTimerFired_tok h _
  · unfold State.onHold; split <;> exact sameFields_ok h rfl rfl rfl rfl
  · exact addTimer_ok h _
  · exact sameFields_ok h rfl rfl rfl rfl
  · exact onDropSlot_tok h _
  · exact waitSub_ok h rfl (List.Sublist.refl _) (fun x hx => (List.mem_filter.mp hx).1) rfl

theorem started_tok {s : State K W} (h : s.TokensOk) (q : Queued K W) : (s.started spec q).state.TokensOk :=
  addRun_ok h _ _ rfl rfl rfl rfl rfl

theorem startAll_tok : ∀ (n : Nat) {s : State K W}, s.TokensOk → (s.startAll spec n).state.TokensOk
  | 0, _, h => h
  | n + 1, s, h => by
    unfold State.startAll
    split
    · simp only [Stepped.andThen]; exact startAll_tok n (started_tok h _)
    · exact h

theorem applyAll_tok : ∀ (inputs : List (Input K W)) (x : Stepped K W), x.state.TokensOk →
    (inputs.foldl (fun acc i => acc.andThen (·.apply spec i)) x).state.TokensOk
  | [], _, h => h
  | i :: rest, x, h => applyAll_tok rest _ (by simp only [Stepped.andThen]; exact apply_tok h i)

/-- Every reachable state keeps its tokens apart and below the counter (spec §7.2, `sched_tokens_fresh`). -/
theorem sched_tokens_fresh {s : State K W} (h : Reaches spec s) : s.TokensOk := by
  induction h with
  | initial => exact ⟨List.nodup_nil, List.nodup_nil, by simp [initial], by simp [initial], by simp [initial],
      by simp [initial], by simp [initial], by simp [initial]⟩
  | step i _ ih =>
    simp only [State.step, Stepped.andThen, State.start]; exact startAll_tok _ (apply_tok ih i)
  | stepAll inputs _ ih =>
    simp only [State.stepAll, Stepped.andThen, State.start]; exact startAll_tok _ (applyAll_tok inputs _ ih)

end SyncCore.Sched
