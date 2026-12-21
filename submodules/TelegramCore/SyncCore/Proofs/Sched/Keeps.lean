import Proofs.Sched.Ready
import Proofs.Sched.Fresh

/-!
What a step does to a running job (spec §7.2's `sched_no_give_up` and the plan's `sched_committing_untouched`; the one
machine's phase A, Task 11). In every reachable state:
- a job leaves only by an answer for its own token, or by a withdrawal of its key (`unwant`, `dropSlot`) or a newer want
  superseding or preempting it, and never while it commits (`sched_job_kept`, `sched_committing_untouched`);
- a transient failure leaves its key backing off on a timer, with one more failure (`sched_no_give_up`).
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

/-- `r` (by its token) is still running, at its stage. -/
def State.keeps (s : State K W) (r : Running K W) : Prop := ∃ r' ∈ s.running, r'.token = r.token ∧ r'.stage = r.stage

/-- Inputs that may end a job other than by its own answer: a withdrawal of a key, a slot's drop, a newer want. -/
def Input.mayCancel : Input K W → Bool
  | .unwant .. | .dropSlot .. | .want .. => true
  | _ => false

theorem keeps_of_mem {s : State K W} {r : Running K W} (h : r ∈ s.running) : s.keeps r := ⟨r, h, rfl, rfl⟩

theorem keeps_drop {s : State K W} {r : Running K W} (h : s.keeps r) {t : Token} (ht : t ≠ r.token) :
    (s.drop t).keeps r := by
  obtain ⟨r', hr', htk, hst⟩ := h
  exact ⟨r', List.mem_filter.mpr ⟨hr', by simp [htk, Ne.symm ht]⟩, htk, hst⟩

theorem start_keeps {s : State K W} {r : Running K W} (h : s.keeps r) : (s.start spec).state.keeps r := by
  unfold State.start
  generalize s.queue.length = n
  induction n generalizing s with
  | zero => exact h
  | succ n ih =>
    unfold State.startAll
    split
    · simp only [Stepped.andThen]
      apply ih
      obtain ⟨r', hr', htk, hst⟩ := h
      exact ⟨r', by rw [started_running]; exact List.mem_append_left _ hr', htk, hst⟩
    · exact h

/-- Two running jobs with one token are one job, where tokens are distinct. -/
theorem eq_of_token : ∀ {l : List (Running K W)}, (l.map (·.token)).Nodup → ∀ {a b : Running K W}, a ∈ l → b ∈ l →
    a.token = b.token → a = b
  | [], _, _, _, ha, _, _ => by simp at ha
  | x :: l, hn, a, b, ha, hb, he => by
    simp only [List.map_cons, List.nodup_cons] at hn
    rcases List.mem_cons.mp ha with hax | ha' <;> rcases List.mem_cons.mp hb with hbx | hb'
    · rw [hax, hbx]
    · subst hax; exact absurd (List.mem_map.mpr ⟨b, hb', he.symm⟩) hn.1
    · subst hbx; exact absurd (List.mem_map.mpr ⟨a, ha', he⟩) hn.1
    · exact eq_of_token hn.2 ha' hb' he

/-- A job of `s` at another stage than `r` has another token. -/
theorem token_ne_of_stage {s : State K W} (htok : s.TokensOk) {r r₂ : Running K W} (hr : r ∈ s.running)
    (hr₂ : r₂ ∈ s.running) (hne : r₂.stage ≠ r.stage) : r₂.token ≠ r.token := fun he =>
  hne (by rw [eq_of_token htok.runNodup hr₂ hr he])

theorem keeps_same {s s' : State K W} {r : Running K W} (h : s.keeps r) (hs : s'.running = s.running) : s'.keeps r := by
  rw [State.keeps, hs]; exact h

theorem keeps_enqueue {s : State K W} {r : Running K W} (h : s.keeps r) (k : K) (w : W) :
    (s.enqueue spec k w).state.keeps r := by
  unfold State.enqueue; simp only; split <;> exact keeps_same h rfl

theorem keeps_requeue {s : State K W} {r : Running K W} (h : s.keeps r) (r₂ : Running K W) :
    (s.requeue spec r₂).keeps r := keeps_same h (requeue_running _ _)

/-- An outcome for another job keeps `r`. -/
theorem keeps_outcome {s : State K W} {r r₂ : Running K W} (h : s.keeps r) (hne : r₂.token ≠ r.token) (o : Outcome W) :
    (s.onOutcome spec r₂ o).state.keeps r := by
  have hd : (s.drop r₂.token).keeps r := keeps_drop h hne
  cases o <;> simp only [State.onOutcome]
  · obtain ⟨r', hr', htk, hst⟩ := h
    have hne' : (r'.token == r₂.token) = false := by simp [htk, Ne.symm hne]
    refine ⟨r', ?_, htk, hst⟩
    simp only [State.advance]
    exact List.mem_map.mpr ⟨r', hr', by simp [hne']⟩
  · obtain ⟨r', hr', htk, hst⟩ := h
    have hne' : (r'.token == r₂.token) = false := by simp [htk, Ne.symm hne]
    refine ⟨r', ?_, htk, hst⟩
    simp only [State.advance]
    exact List.mem_map.mpr ⟨r', hr', by simp [hne']⟩
  · dsimp only [State.finish]; cases (runningPolicy spec r₂).cooldown <;> exact keeps_same hd rfl
  · unfold State.again; simp only [Stepped.none]
    split <;> split <;>
      first | exact keeps_requeue (spec := spec) hd _ | exact keeps_same (keeps_requeue (spec := spec) hd _) rfl
  · unfold State.backOff; simp only; exact keeps_same (keeps_requeue (spec := spec) hd _) rfl
  · unfold State.onDefinite
    split
    · dsimp only [State.finish]; cases (runningPolicy spec r₂).cooldown <;> exact keeps_same hd rfl
    · dsimp only [State.finish]; cases (runningPolicy spec r₂).cooldown <;> exact keeps_same hd rfl
    · unfold State.backOff; simp only; exact keeps_same (keeps_requeue (spec := spec) hd _) rfl
    · exact keeps_same hd rfl

theorem find_mem {α : Type} {p : α → Bool} {l : List α} {a : α} (h : l.find? p = some a) : a ∈ l ∧ p a = true :=
  ⟨List.mem_of_find?_eq_some h, List.find?_some h⟩

/-- An input keeps every job it does not answer, and a committing one whatever it withdraws. -/
theorem apply_keeps {s : State K W} (htok : s.TokensOk) {r : Running K W} (hr : r ∈ s.running) (i : Input K W)
    (hown : ∀ st o, i ≠ .answered r.token st o) (hc : r.stage = .committing ∨ i.mayCancel = false) :
    (s.apply spec i).state.keeps r := by
  have h0 : s.keeps r := keeps_of_mem hr
  cases i with
  | want k w =>
    have hcom : r.stage = .committing := by rcases hc with hc | hc; exact hc; simp [Input.mayCancel] at hc
    simp only [State.apply]; dsimp only [State.onWant]
    split
    · exact h0
    · split
      · rename_i r₂ hsup
        simp only [Stepped.andThen]
        apply keeps_enqueue
        unfold State.superseding at hsup
        split at hsup
        · obtain ⟨hm, hp⟩ := find_mem hsup
          simp only [Bool.and_eq_true, bne_iff_ne, ne_eq] at hp
          exact keeps_drop h0 (token_ne_of_stage htok hr hm (by rw [hcom]; exact hp.2))
        · obtain ⟨hm, hp⟩ := find_mem hsup
          simp only [Bool.and_eq_true, bne_iff_ne, ne_eq] at hp
          exact keeps_drop h0 (token_ne_of_stage htok hr hm (by rw [hcom]; exact hp.2))
        · simp at hsup
      · exact keeps_enqueue h0 _ _
  | unwant k =>
    have hcom : r.stage = .committing := by rcases hc with hc | hc; exact hc; simp [Input.mayCancel] at hc
    simp only [State.apply]; dsimp only [State.onUnwant]
    split
    · rename_i r₂ hf
      have hm := (find_mem hf).1
      split
      · exact keeps_same h0 rfl
      · exact keeps_same h0 rfl
      · rename_i hst _
        exact keeps_drop (keeps_same h0 rfl) (token_ne_of_stage htok hr hm (by rw [hcom]; exact hst))
    · exact keeps_same h0 rfl
  | answered t st o =>
    simp only [State.apply]; dsimp only [State.onAnswered]
    split
    · rename_i r₂ hf
      have ht : r₂.token ≠ r.token := by
        have := (find_mem hf).2; simp at this; rw [this]
        intro he; exact hown st o (by rw [he])
      split
      · exact keeps_outcome h0 ht o
      · exact h0
    · exact h0
  | timerFired t =>
    simp only [State.apply]; dsimp only [State.onTimerFired, Stepped.none]
    split
    · exact keeps_same h0 rfl
    · split
      · exact keeps_same h0 rfl
      · split
        · obtain ⟨r', hr', htk, hst⟩ := h0
          exact ⟨_, List.mem_map.mpr ⟨r', hr', rfl⟩, by split <;> simp [htk], by split <;> simp [hst]⟩
        · exact h0
  | hold c on => simp only [State.apply]; unfold State.onHold; split <;> exact keeps_same h0 rfl
  | timer k millis => exact keeps_same h0 rfl
  | withdraw k => exact keeps_same h0 rfl
  | dropSlot k =>
    have hcom : r.stage = .committing := by rcases hc with hc | hc; exact hc; simp [Input.mayCancel] at hc
    simp only [State.apply]; dsimp only [State.onDropSlot]
    split
    · rename_i r₂ hf
      have hm := (find_mem hf).1
      split
      · exact keeps_same h0 rfl
      · exact keeps_same h0 rfl
      · rename_i hst _
        exact keeps_drop (keeps_same h0 rfl) (token_ne_of_stage htok hr hm (by rw [hcom]; exact hst))
    · exact keeps_same h0 rfl
  | clearCooldown k => exact keeps_same h0 rfl

/-- A job leaves only by an answer for its own token, or by an input that may cancel (a withdrawal of a key, a slot's
drop, a newer want), and never while it commits (spec §7.2's `sched_no_give_up`, its first half). -/
theorem sched_job_kept {s : State K W} (h : Reaches spec s) {r : Running K W} (hr : r ∈ s.running) (i : Input K W)
    (hown : ∀ st o, i ≠ .answered r.token st o) (hc : r.stage = .committing ∨ i.mayCancel = false) :
    (s.step spec i).state.keeps r := by
  simp only [State.step, Stepped.andThen]
  exact start_keeps (apply_keeps (sched_tokens_fresh h) hr i hown hc)

/-- A committing job is touched by no input but its own answer. -/
theorem sched_committing_untouched {s : State K W} (h : Reaches spec s) {r : Running K W} (hr : r ∈ s.running)
    (hcom : r.stage = .committing) (i : Input K W) (hown : ∀ st o, i ≠ .answered r.token st o) :
    (s.step spec i).state.keeps r :=
  sched_job_kept h hr i hown (Or.inl hcom)

theorem find_token {l : List (Running K W)} (hn : (l.map (·.token)).Nodup) {r : Running K W} (hr : r ∈ l) :
    l.find? (·.token == r.token) = some r := by
  cases hf : l.find? (·.token == r.token) with
  | none => exact absurd (List.find?_eq_none.mp hf r hr) (by simp)
  | some x =>
    obtain ⟨hx, hp⟩ := find_mem hf
    simp at hp
    rw [eq_of_token hn hx hr hp]

theorem start_waiting (s : State K W) : (s.start spec).state.waiting = s.waiting := by
  unfold State.start
  generalize s.queue.length = n
  induction n generalizing s with
  | zero => rfl
  | succ n ih =>
    unfold State.startAll
    split
    · simp only [Stepped.andThen]; rw [ih]; rfl
    · rfl

/-- A transient failure leaves its key backing off on a timer, with one more failure (spec §7.2's `sched_no_give_up`,
its second half): nothing gives up on an error. -/
theorem sched_no_give_up {s : State K W} (h : Reaches spec s) {r : Running K W} (hr : r ∈ s.running) :
    ∃ w ∈ (s.step spec (.answered r.token r.stage .transient)).state.waiting,
      w.key = r.key ∧ w.timer.isSome ∧ w.failures = r.failures + 1 := by
  have hf := find_token (sched_tokens_fresh h).runNodup hr
  simp only [State.step, Stepped.andThen, start_waiting, State.apply, State.onAnswered, hf, beq_self_eq_true,
    ↓reduceIte, State.onOutcome, State.backOff]
  refine ⟨_, List.mem_append_left _ (List.mem_map.mpr ⟨{ key := r.key, want := r.want }, List.mem_cons_self, rfl⟩), ?_⟩
  simp

/-! ### The want comes back -/

theorem putBack_has (queue : List (Queued K W)) (q : Queued K W) (last : Bool) :
    (putBack spec queue q last).any (·.key == q.key) = true := by
  unfold putBack
  split
  · rename_i h
    obtain ⟨v, hv, hk⟩ := List.any_eq_true.mp h
    exact List.any_eq_true.mpr ⟨_, List.mem_map.mpr ⟨v, hv, rfl⟩, by simp at hk ⊢; split <;> simp_all⟩
  · split <;> simp

theorem putBack_keeps (queue : List (Queued K W)) (q : Queued K W) (last : Bool) {k : K}
    (h : queue.any (·.key == k) = true) : (putBack spec queue q last).any (·.key == k) = true := by
  obtain ⟨v, hv, hk⟩ := List.any_eq_true.mp h
  unfold putBack
  split
  · exact List.any_eq_true.mpr ⟨_, List.mem_map.mpr ⟨v, hv, rfl⟩, by simp at hk ⊢; split <;> simp_all⟩
  · split
    · exact List.any_eq_true.mpr ⟨v, List.mem_append_left _ hv, hk⟩
    · exact List.any_eq_true.mpr ⟨v, List.mem_cons_of_mem _ hv, hk⟩

theorem foldl_putBack_keeps (last : Bool) : ∀ (members : List (Queued K W)) (queue : List (Queued K W)) {k : K},
    queue.any (·.key == k) = true → (members.foldl (fun queue q => putBack spec queue q last) queue).any (·.key == k) = true
  | [], _, _, h => h
  | x :: rest, queue, _, h => foldl_putBack_keeps last rest _ (putBack_keeps queue x last h)

theorem foldl_putBack_has (last : Bool) : ∀ (members : List (Queued K W)) (queue : List (Queued K W)),
    ∀ m ∈ members, (members.foldl (fun queue q => putBack spec queue q last) queue).any (·.key == m.key) = true
  | [], _, m, hm => by simp at hm
  | x :: rest, queue, m, hm => by
    rcases List.mem_cons.mp hm with rfl | hm
    · exact foldl_putBack_keeps last rest _ (putBack_has queue m last)
    · exact foldl_putBack_has last rest _ m hm

/-- A queued want whose slot backs off stays queued through a start: nothing ready is of its slot. -/
theorem start_keeps_queued {s : State K W} {k : K} (hb : s.backingOff spec k = true) (hq : s.queued k = true) :
    (s.start spec).state.queued k = true := by
  unfold State.start
  generalize s.queue.length = n
  induction n generalizing s with
  | zero => exact hq
  | succ n ih =>
    unfold State.startAll
    split
    · rename_i q hn
      simp only [Stepped.andThen]
      apply ih
      · simpa only [State.backingOff, started_waiting] using hb
      · obtain ⟨hqm, hqr⟩ := nextWant_mem hn
        have hqb : s.backingOff spec q.key = false := by
          unfold State.ready at hqr; simp only [Bool.and_eq_true, Bool.not_eq_true'] at hqr; exact hqr.1.1.1.1
        obtain ⟨v, hv, hvk⟩ := List.any_eq_true.mp hq
        simp only [beq_iff_eq] at hvk
        simp only [State.queued, started_queue]
        split
        · exact List.any_eq_true.mpr ⟨v, hv, by simp [hvk]⟩
        · refine List.any_eq_true.mpr ⟨v, List.mem_filter.mpr ⟨hv, ?_⟩, by simp [hvk]⟩
          simp only [Bool.and_eq_true, bne_iff_ne, ne_eq, Bool.not_eq_true']
          refine ⟨fun he => ?_, ?_⟩
          · rw [← he, hvk] at hqb; rw [hqb] at hb; cases hb
          · refine List.any_eq_false.mpr fun o ho hoe => ?_
            simp only [startedOthers, List.mem_filter] at ho
            have hor : s.ready spec o = true := ho.1.2
            unfold State.ready at hor; simp only [Bool.and_eq_true, Bool.not_eq_true'] at hor
            simp only [beq_iff_eq] at hoe
            have := hor.1.1.1.1; rw [hoe, hvk] at this; rw [this] at hb; cases hb
    · exact hq

/-- After a transient failure, every want the job carried is queued again (spec §7.2's `sched_no_give_up`, the want
itself), where the spec keeps no wants (they left at the start) or where it was still queued: nothing gives up. -/
theorem sched_retry_queued {s : State K W} (h : Reaches spec s) {r : Running K W} (hr : r ∈ s.running)
    {m : Queued K W} (hm : m ∈ r.members)
    (hc : (spec.keepWants || spec.wantsPersist) = false ∨ s.queued m.key = true) :
    (s.step spec (.answered r.token r.stage .transient)).state.queued m.key = true := by
  have hf := find_token (sched_tokens_fresh h).runNodup hr
  simp only [State.step, Stepped.andThen, State.apply, State.onAnswered, hf, beq_self_eq_true, ↓reduceIte,
    State.onOutcome]
  apply start_keeps_queued
  · simp only [State.backOff, State.backingOff]
    refine List.any_eq_true.mpr ⟨_, List.mem_append_left _ (List.mem_map.mpr ⟨m, hm, rfl⟩), ?_⟩
    simp [sameWait]
  · simp only [State.backOff, State.queued]
    unfold State.requeue
    split
    · split
      · rename_i hk
        rcases hc with hc | hc
        · rw [hc] at hk; cases hk
        · exact hc
      · exact foldl_putBack_has _ _ _ m hm
    · exact foldl_putBack_has _ _ _ m hm
    · exact foldl_putBack_has _ _ _ m hm
    · exact foldl_putBack_has _ _ _ m hm

end SyncCore.Sched
