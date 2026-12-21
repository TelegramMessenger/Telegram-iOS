import Proofs.Sched.Queue
import Proofs.Sched.Safety

/-!
No ready job is left unstarted (spec §7.2's `sched_none_left_ready`; the one machine's phase A, Task 11): after every
step of a state that queues each key once, no queued want is ready — its slot not backing off, its key free, its class
not held, its group with a slot free. A start never makes another want ready (`started_mono`) and makes the started one
unready, so the ready count falls with every start and `start`'s fuel (the queue's length) is enough.
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

theorem pick_cons (o : Order) (q : Queued K W) (rest : List (Queued K W)) : (pick spec o (q :: rest)).isSome := by
  unfold pick
  split
  · rfl
  · split <;> (try split) <;> rfl

/-- The ready wants, as `nextWant` filters them. -/
theorem nextWant_eq (s : State K W) : s.nextWant spec =
    match s.queue.filter (s.ready spec) with
    | [] => none
    | q :: _ => pick spec (policyOf spec q).order (s.queue.filter (s.ready spec)) := rfl

theorem nextWant_none {s : State K W} (h : s.nextWant spec = none) : ∀ x ∈ s.queue, s.ready spec x = false := by
  intro x hx
  rw [nextWant_eq] at h
  revert h
  generalize hr : s.queue.filter (s.ready spec) = ready
  intro h
  cases ready with
  | nil =>
    have : x ∉ s.queue.filter (s.ready spec) := by rw [hr]; exact List.not_mem_nil
    simpa [List.mem_filter, hx] using this
  | cons y ys =>
    have := pick_cons (spec := spec) ((policyOf spec y).order) y ys
    simp only at h; rw [h] at this; simp at this

theorem nextWant_mem {s : State K W} {q : Queued K W} (h : s.nextWant spec = some q) :
    q ∈ s.queue ∧ s.ready spec q = true := by
  rw [nextWant_eq] at h
  revert h
  generalize hr : s.queue.filter (s.ready spec) = ready
  intro h
  cases ready with
  | nil => simp at h
  | cons x xs =>
    have hm : q ∈ x :: xs := pick_mem spec _ h
    rw [← hr] at hm
    exact List.mem_filter.mp hm

/-! ### What a start changes -/

/-- The others a start's request carries. -/
def startedOthers (spec : Spec K W) (s : State K W) (q : Queued K W) : List (Queued K W) :=
  (s.queue.filter (s.ready spec)).filter fun v =>
    v.key != q.key && (spec.batch q.key q.want (s.queue.filter (s.ready spec))).contains v.key

/-- The job a start runs. -/
def startedJob (spec : Spec K W) (s : State K W) (q : Queued K W) : Running K W :=
  { token := s.token, key := q.key, want := q.want, others := startedOthers spec s q,
    failures := (startedOthers spec s q).foldl (fun n m => max n (s.failuresOf spec m.key)) (s.failuresOf spec q.key),
    stage := .at 0, expired := false }

theorem started_running (s : State K W) (q : Queued K W) :
    (s.started spec q).state.running = s.running ++ [startedJob spec s q] := rfl

theorem started_queue (s : State K W) (q : Queued K W) :
    (s.started spec q).state.queue = if spec.keepWants || spec.wantsPersist then s.queue
      else s.queue.filter fun v => v.key != q.key && !(startedOthers spec s q).any (·.key == v.key) := rfl

theorem started_waiting (s : State K W) (q : Queued K W) : (s.started spec q).state.waiting = s.waiting := rfl

theorem started_heldAll (s : State K W) (q : Queued K W) : (s.started spec q).state.held = s.held := rfl

/-- Two queued wants of one key are one want, where each key is queued once. -/
theorem eq_of_key : ∀ {l : List (Queued K W)}, (keysOf l).Nodup → ∀ {x y : Queued K W}, x ∈ l → y ∈ l →
    x.key = y.key → x = y
  | [], _, _, _, hx, _, _ => by simp at hx
  | a :: l, h, x, y, hx, hy, hk => by
    simp only [keysOf, List.map_cons, List.nodup_cons] at h
    obtain ⟨ha, hl⟩ := h
    rcases List.mem_cons.mp hx with hxa | hx' <;> rcases List.mem_cons.mp hy with hya | hy'
    · rw [hxa, hya]
    · subst hxa
      exact absurd (List.mem_map.mpr ⟨y, hy', hk.symm⟩) ha
    · subst hya
      exact absurd (List.mem_map.mpr ⟨x, hx', hk⟩) ha
    · exact eq_of_key hl hx' hy' hk

theorem busy_mono {s : State K W} {q : Queued K W} {x : K} (h : (s.started spec q).state.busy spec x = false) :
    s.busy spec x = false := by
  simp only [State.busy, started_running, List.any_append, Bool.or_eq_false_iff] at h ⊢
  exact h.1

theorem inFlight_mono (s : State K W) (q : Queued K W) (g : Nat) :
    s.inFlight spec g ≤ (s.started spec q).state.inFlight spec g := by
  simp only [State.inFlight, started_running, List.filter_append, List.length_append]
  omega

theorem foreground_mono {s : State K W} {q : Queued K W} (hok : s.QueueOk) (hq : q ∈ s.queue) {g : Nat}
    (h : s.foreground spec g = true) : (s.started spec q).state.foreground spec g = true := by
  simp only [State.foreground, Bool.or_eq_true, List.any_eq_true] at h ⊢
  rw [started_running]
  rcases h with ⟨x, hx, hp⟩ | ⟨r, hr, hm⟩
  · rw [started_queue]
    split
    · exact Or.inl ⟨x, hx, hp⟩
    · by_cases hkeep : (x.key != q.key && !(startedOthers spec s q).any (·.key == x.key)) = true
      · exact Or.inl ⟨x, List.mem_filter.mpr ⟨hx, hkeep⟩, hp⟩
      · -- `x` left the queue: it is the started want or one it carries, so a member of the new job
        refine Or.inr ⟨startedJob spec s q, List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
        simp only [Running.members, startedJob, List.any_cons, Bool.or_eq_true, List.any_eq_true]
        simp only [Bool.and_eq_true, bne_iff_ne, ne_eq, Bool.not_eq_true', not_and, Decidable.not_not] at hkeep
        by_cases hk : x.key = q.key
        · have := eq_of_key hok hx hq hk
          subst this; exact ⟨_, List.mem_cons_self, hp⟩
        · have hany := hkeep hk
          simp only [Bool.not_eq_false, List.any_eq_true, beq_iff_eq] at hany
          obtain ⟨o, ho, hko⟩ := hany
          have hoq : o ∈ s.queue := by
            simp only [startedOthers, List.mem_filter] at ho; exact ho.1.1
          have := eq_of_key hok hx hoq hko.symm
          subst this; exact ⟨x, List.mem_cons_of_mem _ ho, hp⟩
  · exact Or.inr ⟨r, List.mem_append_left _ hr, hm⟩

/-- A start makes no want ready that was not. -/
theorem ready_mono {s : State K W} {q : Queued K W} (hok : s.QueueOk) (hq : q ∈ s.queue) {x : Queued K W}
    (h : (s.started spec q).state.ready spec x = true) : s.ready spec x = true := by
  have hb : (s.started spec q).state.backingOff spec x.key = s.backingOff spec x.key := by
    simp only [State.backingOff, started_waiting]
  have hh : (s.started spec q).state.isHeld (policyOf spec x).cls = s.isHeld (policyOf spec x).cls := by
    simp only [State.isHeld, started_heldAll]
  unfold State.ready at h ⊢
  simp only [Bool.and_eq_true, decide_eq_true_eq, hb, hh] at h ⊢
  obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := h
  refine ⟨⟨⟨⟨h1, ?_⟩, h3⟩, Nat.lt_of_le_of_lt (inFlight_mono s q _) h4⟩, ?_⟩
  · cases h' : (s.started spec q).state.busy spec x.key
    · rw [busy_mono h']; simp
    · rw [h'] at h2; simp at h2 ⊢; exact Or.inl h2
  · cases hi : (policyOf spec x).idleOnly
    · simp
    · rw [hi] at h5
      simp only [Bool.not_true, Bool.false_or, Bool.not_eq_true'] at h5 ⊢
      cases hf : s.foreground spec (policyOf spec x).group
      · rfl
      · rw [foreground_mono hok hq hf] at h5; cases h5

/-! ### The ready count falls with every start -/

/-- How many queued wants are ready. -/
def State.readyCount (spec : Spec K W) (s : State K W) : Nat := s.queue.countP (s.ready spec)

theorem countP_lt {α : Type} {p p' : α → Bool} : ∀ {l : List α}, (∀ x ∈ l, p x = true → p' x = true) →
    (∃ x ∈ l, p' x = true ∧ p x = false) → l.countP p < l.countP p'
  | [], _, ⟨x, hx, _⟩ => by simp at hx
  | a :: l, hmono, ⟨x, hx, hpx, hnx⟩ => by
    simp only [List.countP_cons]
    have hle : l.countP p ≤ l.countP p' :=
      List.countP_mono_left fun y hy hpy => hmono y (List.mem_cons_of_mem _ hy) hpy
    rcases List.mem_cons.mp hx with rfl | hx'
    · rw [hpx, hnx]; simp; omega
    · have hlt := countP_lt (fun y hy => hmono y (List.mem_cons_of_mem _ hy)) ⟨x, hx', hpx, hnx⟩
      have hpa : p a = true → p' a = true := hmono a List.mem_cons_self
      cases hpa' : p a <;> cases hpa'' : p' a <;> simp_all <;> omega

theorem readyCount_lt {s : State K W} {q : Queued K W} (hok : s.QueueOk) (hn : s.nextWant spec = some q) :
    (s.started spec q).state.readyCount spec < s.readyCount spec := by
  obtain ⟨hq, hr⟩ := nextWant_mem hn
  unfold State.readyCount
  rw [started_queue]
  split
  · rename_i hkeep
    refine countP_lt (fun x _ hx => ready_mono hok hq hx) ⟨q, hq, hr, ?_⟩
    -- the started want's key is busy now, and wants are kept, so it waits for its job
    unfold State.ready
    have hbusy : (s.started spec q).state.busy spec q.key = true := by
      simp [State.busy, started_running, startedJob]
    have hc : ((policyOf spec q).perKey || spec.keepWants || spec.wantsPersist) = true := by
      simp only [Bool.or_eq_true] at hkeep ⊢
      rcases hkeep with h | h
      · exact Or.inl (Or.inr h)
      · exact Or.inr h
    simp only [hbusy, hc, Bool.and_true, Bool.not_true, Bool.and_false, Bool.false_and]
  · rw [List.countP_filter]
    refine countP_lt (fun x _ hx => ready_mono hok hq (by simp only [Bool.and_eq_true] at hx; exact hx.1)) ⟨q, hq, hr, ?_⟩
    simp

/-! ### `sched_none_left_ready` -/

theorem startAll_none_ready : ∀ (n : Nat) (s : State K W), s.QueueOk → s.readyCount spec ≤ n →
    ∀ x ∈ (s.startAll spec n).state.queue, (s.startAll spec n).state.ready spec x = false
  | 0, s, _, hc => by
    intro x hx
    simp only [State.startAll, Stepped.none] at hx ⊢
    simp only [State.readyCount, Nat.le_zero, List.countP_eq_zero] at hc
    exact Bool.eq_false_iff.mpr (hc x hx)
  | n + 1, s, hok, hc => by
    unfold State.startAll
    split
    · rename_i q hq
      simp only [Stepped.andThen]
      exact startAll_none_ready n _ (started_ok q hok) (by have := readyCount_lt hok hq; omega)
    · rename_i hn
      intro x hx
      exact nextWant_none hn x hx

theorem start_none_ready {s : State K W} (hok : s.QueueOk) :
    ∀ x ∈ (s.start spec).state.queue, (s.start spec).state.ready spec x = false :=
  startAll_none_ready _ s hok List.countP_le_length

/-- No ready job is left unstarted (spec §7.2): after a step of a state that queues each key once, no queued want is
ready (its slot backing off or delayed, its key busy, its class held, its group full, or an `idleOnly` want while
something else of its group is queued or running). -/
theorem sched_none_left_ready {s : State K W} (hok : s.QueueOk) (i : Input K W) :
    ∀ x ∈ (s.step spec i).state.queue, (s.step spec i).state.ready spec x = false := by
  simp only [State.step, Stepped.andThen]
  exact start_none_ready (apply_ok i hok)

theorem sched_none_left_ready_all {s : State K W} (hok : s.QueueOk) (inputs : List (Input K W)) :
    ∀ x ∈ (s.stepAll spec inputs).state.queue, (s.stepAll spec inputs).state.ready spec x = false := by
  simp only [State.stepAll, Stepped.andThen]
  exact start_none_ready (applyAll_ok inputs _ hok)

/-- Every reachable state leaves no ready want unstarted. -/
theorem none_ready_reaches {s : State K W} (h : Reaches spec s) : ∀ x ∈ s.queue, s.ready spec x = false := by
  cases h with
  | initial => intro x hx; simp [initial] at hx
  | step i h => exact sched_none_left_ready (queueOk_reaches h) i
  | stepAll inputs h => exact sched_none_left_ready_all (queueOk_reaches h) inputs

end SyncCore.Sched
