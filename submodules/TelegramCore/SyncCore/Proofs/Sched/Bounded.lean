import Proofs.Sched.Progress
import Proofs.Sched.Lease

/-!
The scheduler's bounded liveness (spec §7.2's `sched_bounded`; the one machine's phase A, Task 13, owner's D14): with
no new wants, every run of the environment's moves (an answer of a running job, a timer's fire) with at most `F`
budgeted ones (a transient failure, `again`, a definite answer that pauses or retries) has a length within a bound
linear in `F`; and where no move is left, nothing runs, nothing waits on a timer, and (by `sched_no_deadlock`) nothing
is queued.

The measure `phi`: every want that will still need a job weighs `S + 4` (`S` bounds a job's stages), a running job its
stages still to go, two (its end and the timer it may leave) and one while it runs within its lease, and every timer on
its way one. A move lowers it by at least one, but a budgeted move, which raises it by at most `(2S + 9)(M + 1)` (`M`
bounding a batch); a start never raises it.

Scope (D14): specs whose wants do not persist (`wantsPersist = false`: history's liveness stays its own, D6), stages
that only go forward, within `S`.
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

/-! ### The measure -/

/-- A queued want some running job carries. -/
def State.taken (s : State K W) (x : Queued K W) : Bool := s.running.any fun r => r.members.any (·.key == x.key)

/-- The wants that will still need a job: every queued want where wants leave the queue at their start; the ones no
job carries where they are kept. -/
def State.pendingCount (spec : Spec K W) (s : State K W) : Nat :=
  if spec.keepWants then s.queue.countP (fun x => !s.taken x) else s.queue.length

/-- A job's stages still to go, `S` bounding them. -/
def stageLeft (S : Nat) : Stage → Nat
  | .at m => S + 1 - m
  | .committing => 0

/-- One while a job runs within its lease. -/
def leaseBit (spec : Spec K W) (r : Running K W) : Nat :=
  if !r.expired && (runningPolicy spec r).lease.isSome then 1 else 0

/-- A job's weight: its stages still to go, its end and the timer it may leave, and its lease while it runs within it. -/
def jobWeight (spec : Spec K W) (S : Nat) (r : Running K W) : Nat := stageLeft S r.stage + 2 + leaseBit spec r

def State.timerUnits (s : State K W) : Nat := s.waiting.countP (·.timer.isSome) + s.timers.length

def State.phi (spec : Spec K W) (S : Nat) (s : State K W) : Nat :=
  (S + 4) * s.pendingCount spec + (s.running.map (jobWeight spec S)).sum + s.timerUnits

/-- Every running job's stage is within `S`, its batch within `M` others. -/
def State.JobsOk (S M : Nat) (s : State K W) : Prop :=
  ∀ r ∈ s.running, r.others.length ≤ M ∧ ∀ m, r.stage = .at m → m ≤ S

/-! ### Lists -/

theorem sum_filter_le {α : Type} (f : α → Nat) (p : α → Bool) : ∀ (l : List α), ((l.filter p).map f).sum ≤ (l.map f).sum
  | [] => by simp
  | b :: l => by
    have := sum_filter_le f p l
    by_cases hb : p b = true <;> simp [List.filter_cons, hb] <;> omega

theorem sum_filter_add {α : Type} (f : α → Nat) (p : α → Bool) {a : α} : ∀ {l : List α}, a ∈ l → p a = false →
    ((l.filter p).map f).sum + f a ≤ (l.map f).sum
  | [], h, _ => by simp at h
  | b :: l, h, hp => by
    rcases List.mem_cons.mp h with rfl | h
    · have := sum_filter_le f p l
      simp [List.filter_cons, hp]; omega
    · have := sum_filter_add f p h hp
      by_cases hb : p b = true <;> simp [List.filter_cons, hb] <;> omega

theorem sum_map_le {α : Type} {f g : α → Nat} : ∀ {l : List α}, (∀ x ∈ l, g x ≤ f x) → (l.map g).sum ≤ (l.map f).sum
  | [], _ => by simp
  | b :: l, h => by
    have := sum_map_le (l := l) fun x hx => h x (List.mem_cons_of_mem _ hx)
    have := h b List.mem_cons_self
    simp; omega

theorem sum_map_lt {α : Type} {f g : α → Nat} : ∀ {l : List α}, (∀ x ∈ l, g x ≤ f x) → (∃ x ∈ l, g x < f x) →
    (l.map g).sum < (l.map f).sum
  | [], _, ⟨_, hx, _⟩ => by simp at hx
  | b :: l, h, ⟨x, hx, hlt⟩ => by
    have hle := sum_map_le (l := l) fun y hy => h y (List.mem_cons_of_mem _ hy)
    have hb := h b List.mem_cons_self
    rcases List.mem_cons.mp hx with rfl | hx
    · simp; omega
    · have := sum_map_lt (fun y hy => h y (List.mem_cons_of_mem _ hy)) ⟨x, hx, hlt⟩
      simp; omega

theorem countP_or_le {α : Type} (p q : α → Bool) : ∀ (l : List α),
    l.countP (fun x => p x || q x) ≤ l.countP p + l.countP q
  | [] => by simp
  | b :: l => by
    have := countP_or_le p q l
    simp only [List.countP_cons]
    cases p b <;> cases q b <;> simp <;> omega

/-- Where each key is queued once, at most `ks.length` queued wants have their key among `ks`. -/
theorem countP_keys_le : ∀ {l : List (Queued K W)}, (keysOf l).Nodup → ∀ (ks : List K),
    l.countP (fun x => decide (x.key ∈ ks)) ≤ ks.length
  | [], _, _ => by simp
  | a :: l, h, ks => by
    simp only [keysOf, List.map_cons, List.nodup_cons] at h
    obtain ⟨ha, hl⟩ := h
    rw [List.countP_cons]
    by_cases hk : a.key ∈ ks
    · have hcongr : l.countP (fun x => decide (x.key ∈ ks)) = l.countP (fun x => decide (x.key ∈ ks.erase a.key)) :=
        List.countP_congr fun x hx => by
          have hne : x.key ≠ a.key := fun he => ha (he ▸ List.mem_map_of_mem hx)
          simp [List.mem_erase_of_ne hne]
      have := countP_keys_le hl (ks.erase a.key)
      have hlen := List.length_erase_of_mem hk
      have hpos : 0 < ks.length := List.length_pos_of_mem hk
      simp only [hk, decide_true, ite_true]; omega
    · have := countP_keys_le hl ks
      simp only [hk, decide_false]; simp; omega

/-! ### A start never raises the measure -/

theorem taken_mono {s : State K W} (q : Queued K W) {x : Queued K W} (h : s.taken x = true) :
    (s.started spec q).state.taken x = true := by
  simp only [State.taken, started_running, List.any_append, Bool.or_eq_true] at h ⊢
  exact Or.inl h

theorem started_taken (s : State K W) (q : Queued K W) : (s.started spec q).state.taken q = true := by
  simp only [State.taken, started_running, List.any_append, Bool.or_eq_true]
  right
  simp [startedJob, Running.members]

theorem ready_not_taken {s : State K W} {q : Queued K W} (hk : spec.keepWants = true) (hr : s.ready spec q = true) :
    s.taken q = false := by
  have hb : s.busy spec q.key = false := by
    unfold State.ready at hr
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hr
    have h2 := hr.1.1.1.2
    simp only [hk, Bool.or_true, Bool.true_or, Bool.true_and] at h2
    exact h2
  simp only [State.taken, List.any_eq_false]
  intro r hr' hm
  simp only [State.busy, List.any_eq_false] at hb
  have hbr := hb r hr'
  simp only [List.any_eq_true, beq_iff_eq] at hm
  obtain ⟨m, hm, hmk⟩ := hm
  simp only [Running.members, List.mem_cons] at hm
  rcases hm with rfl | hm
  · apply hbr; simp only at hmk; simp [hmk]
  · apply hbr; simp only [Bool.or_eq_true, List.any_eq_true, beq_iff_eq]; exact Or.inr ⟨m, hm, hmk⟩

theorem started_pending (hwp : spec.wantsPersist = false) {s : State K W} {q : Queued K W}
    (hn : s.nextWant spec = some q) : (s.started spec q).state.pendingCount spec + 1 ≤ s.pendingCount spec := by
  obtain ⟨hq, hr⟩ := nextWant_mem hn
  unfold State.pendingCount
  cases hk : spec.keepWants
  · simp only [started_queue, hk, hwp, Bool.false_or, Bool.false_eq_true, ite_false]
    have := (List.length_filter_lt_length_iff_exists
      (p := fun v => v.key != q.key && !(startedOthers spec s q).any (·.key == v.key))).mpr ⟨q, hq, by simp⟩
    omega
  · simp only [started_queue, hk, Bool.true_or, ite_true]
    have := countP_lt (l := s.queue) (p := fun x => !(s.started spec q).state.taken x) (p' := fun x => !s.taken x)
      (fun x _ hx => by
        cases ht : s.taken x
        · rfl
        · rw [taken_mono q ht] at hx; simp at hx)
      ⟨q, hq, by simp [ready_not_taken hk hr], by simp [started_taken]⟩
    omega

theorem jobWeight_le (S : Nat) (r : Running K W) : jobWeight spec S r ≤ stageLeft S r.stage + 3 := by
  unfold jobWeight leaseBit; split <;> omega

theorem jobWeight_ge (S : Nat) (r : Running K W) : stageLeft S r.stage + 2 ≤ jobWeight spec S r := by
  unfold jobWeight; omega

theorem startedJob_weight (S : Nat) (s : State K W) (q : Queued K W) : jobWeight spec S (startedJob spec s q) ≤ S + 4 := by
  have := jobWeight_le (spec := spec) S (startedJob spec s q)
  simp only [startedJob, stageLeft] at this ⊢; omega

theorem started_phi_le (hwp : spec.wantsPersist = false) (S : Nat) {s : State K W} {q : Queued K W}
    (hn : s.nextWant spec = some q) : (s.started spec q).state.phi spec S ≤ s.phi spec S := by
  have hpend := started_pending hwp hn
  have hjob := startedJob_weight (spec := spec) S s q
  have hsum : ((s.started spec q).state.running.map (jobWeight spec S)).sum =
      (s.running.map (jobWeight spec S)).sum + jobWeight spec S (startedJob spec s q) := by
    rw [started_running]; simp [List.sum_append]
  have htimers : (s.started spec q).state.timerUnits = s.timerUnits := rfl
  unfold State.phi
  rw [hsum, htimers]
  have := Nat.mul_le_mul_left (S + 4) hpend
  rw [Nat.mul_add, Nat.mul_one] at this
  omega

theorem startAll_phi_le (hwp : spec.wantsPersist = false) (S : Nat) :
    ∀ (n : Nat) (s : State K W), (s.startAll spec n).state.phi spec S ≤ s.phi spec S
  | 0, _ => Nat.le_refl _
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i q hq
      simp only [Stepped.andThen]
      exact Nat.le_trans (startAll_phi_le hwp S n _) (started_phi_le hwp S hq)
    · exact Nat.le_refl _

theorem start_phi_le (hwp : spec.wantsPersist = false) (S : Nat) (s : State K W) :
    (s.start spec).state.phi spec S ≤ s.phi spec S :=
  startAll_phi_le hwp S _ s

/-- A started job's batch is within the spec's bound. -/
theorem startedOthers_le {M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M) {s : State K W} (hok : s.QueueOk)
    (q : Queued K W) : (startedOthers spec s q).length ≤ M := by
  unfold startedOthers
  rw [← List.countP_eq_length_filter]
  have h1 := countP_keys_le (nodup_filter (s.ready spec) hok) (spec.batch q.key q.want (s.queue.filter (s.ready spec)))
  have h2 := hM q.key q.want (s.queue.filter (s.ready spec))
  refine Nat.le_trans (Nat.le_trans ?_ h1) h2
  exact List.countP_mono_left fun x _ hx => by
    simp only [Bool.and_eq_true, List.contains_iff_mem] at hx
    simpa using hx.2

theorem started_jobsOk {S M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M) {s : State K W} (hok : s.QueueOk)
    (q : Queued K W) (h : s.JobsOk S M) : (s.started spec q).state.JobsOk S M := by
  intro r hr
  rw [started_running, List.mem_append] at hr
  rcases hr with hr | hr
  · exact h r hr
  · simp only [List.mem_singleton] at hr; subst hr
    refine ⟨startedOthers_le hM hok q, fun m hm => ?_⟩
    simp [startedJob] at hm; omega

theorem startAll_jobsOk {S M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M) :
    ∀ (n : Nat) {s : State K W}, s.QueueOk → s.JobsOk S M → (s.startAll spec n).state.JobsOk S M
  | 0, _, _, h => h
  | n + 1, s, hok, h => by
    unfold State.startAll
    split
    · simp only [Stepped.andThen]
      exact startAll_jobsOk hM n (started_ok _ hok) (started_jobsOk hM hok _ h)
    · exact h

/-! ### A job's end -/

theorem pendingCount_eq {s s' : State K W} (hq : s'.queue = s.queue) (hr : s'.running = s.running) :
    s'.pendingCount spec = s.pendingCount spec := by
  unfold State.pendingCount State.taken; rw [hq, hr]

theorem drop_taken {s : State K W} {t : Token} {x : Queued K W} (h : (s.drop t).taken x = true) : s.taken x = true := by
  simp only [State.taken, State.drop, List.any_eq_true, List.mem_filter] at h ⊢
  obtain ⟨r, ⟨hr, _⟩, hm⟩ := h
  exact ⟨r, hr, hm⟩

/-- A want another job carries stays carried when a job ends. -/
theorem drop_taken_of {s : State K W} (hnd : (s.running.map (·.token)).Nodup) {r : Running K W} (hr : r ∈ s.running)
    {x : Queued K W} (h : s.taken x = true) (hx : r.members.any (·.key == x.key) = false) :
    (s.drop r.token).taken x = true := by
  simp only [State.taken, State.drop, List.any_eq_true, List.mem_filter] at h ⊢
  obtain ⟨j, hj, hm⟩ := h
  refine ⟨j, ⟨hj, ?_⟩, hm⟩
  cases he : j.token == r.token
  · simp [bne, he]
  · have hjr : j = r := eq_of_token hnd hj hr (by simpa using he)
    subst hjr
    obtain ⟨m, hm1, hm2⟩ := hm
    exact absurd hm2 (List.any_eq_false.mp hx m hm1)

/-- A job's end leaves at most its wants newly uncarried. -/
theorem drop_pending_le {s : State K W} (hnd : (s.running.map (·.token)).Nodup) {r : Running K W} (hr : r ∈ s.running)
    {l : List (Queued K W)} (hl : (keysOf l).Nodup) :
    l.countP (fun x => !(s.drop r.token).taken x) ≤ l.countP (fun x => !s.taken x) + r.members.length := by
  have h1 : l.countP (fun x => !(s.drop r.token).taken x) ≤
      l.countP (fun x => !s.taken x || decide (x.key ∈ keysOf r.members)) :=
    List.countP_mono_left fun x _ hx => by
      cases ht : s.taken x
      · simp
      · cases hm : r.members.any (·.key == x.key)
        · rw [drop_taken_of hnd hr ht hm] at hx; simp at hx
        · simp only [List.any_eq_true, beq_iff_eq] at hm
          obtain ⟨m, hm, he⟩ := hm
          simp only [Bool.not_true, Bool.false_or, decide_eq_true_eq, keysOf, List.mem_map]
          exact ⟨m, hm, he⟩
  have h2 := countP_or_le (fun x => !s.taken x) (fun x => decide (x.key ∈ keysOf r.members)) l
  have h3 := countP_keys_le hl (keysOf r.members)
  have h4 : (keysOf r.members).length = r.members.length := by simp [keysOf]
  omega

theorem drop_pendingCount_le {s : State K W} (hok : s.QueueOk) (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) :
    (s.drop r.token).pendingCount spec ≤ s.pendingCount spec + r.members.length := by
  unfold State.pendingCount
  split
  · exact drop_pending_le hnd hr hok
  · show s.queue.length ≤ s.queue.length + _; omega

theorem drop_sum (S : Nat) (s : State K W) {r : Running K W} (hr : r ∈ s.running) :
    ((s.drop r.token).running.map (jobWeight spec S)).sum + jobWeight spec S r ≤ (s.running.map (jobWeight spec S)).sum :=
  sum_filter_add (jobWeight spec S) (fun x => x.token != r.token) hr (by simp)

theorem putBack_countP_le (p : K → Bool) (queue : List (Queued K W)) (q : Queued K W) (last : Bool) :
    (putBack spec queue q last).countP (fun x => p x.key) ≤ queue.countP (fun x => p x.key) + 1 := by
  unfold putBack
  split
  · rw [List.countP_map]
    apply Nat.le_succ_of_le; apply Nat.le_of_eq; apply List.countP_congr
    intro x _; simp only [Function.comp_apply]; split <;> simp
  · split
    · rw [List.countP_append]; have := List.countP_le_length (p := fun x : Queued K W => p x.key) (l := [q])
      simp only [List.length_singleton] at this; omega
    · rw [List.countP_cons]; split <;> omega

theorem foldl_putBack_countP_le (p : K → Bool) (last : Bool) : ∀ (members queue : List (Queued K W)),
    (members.foldl (fun queue q => putBack spec queue q last) queue).countP (fun x => p x.key) ≤
      queue.countP (fun x => p x.key) + members.length
  | [], _ => by simp
  | m :: rest, queue => by
    have h1 := foldl_putBack_countP_le p last rest (putBack spec queue m last)
    have h2 := putBack_countP_le (spec := spec) p queue m last
    simp only [List.foldl_cons, List.length_cons]; omega

theorem requeue_queue_cases (s : State K W) (r : Running K W) : (s.requeue spec r).queue = s.queue ∨
    ∃ last, (s.requeue spec r).queue = r.members.foldl (fun queue q => putBack spec queue q last) s.queue := by
  unfold State.requeue
  split
  · split
    · exact Or.inl rfl
    · exact Or.inr ⟨true, rfl⟩
  · exact Or.inr ⟨false, rfl⟩
  · exact Or.inr ⟨true, rfl⟩
  · exact Or.inr ⟨true, rfl⟩

theorem requeue_countP_le (p : K → Bool) (s : State K W) (r : Running K W) :
    (s.requeue spec r).queue.countP (fun x => p x.key) ≤ s.queue.countP (fun x => p x.key) + r.members.length := by
  rcases requeue_queue_cases (spec := spec) s r with h | ⟨last, h⟩ <;> rw [h]
  · omega
  · exact foldl_putBack_countP_le p last _ _

theorem requeue_pendingCount_le (s : State K W) (r : Running K W) :
    (s.requeue spec r).pendingCount spec ≤ s.pendingCount spec + r.members.length := by
  have hrun := requeue_running (spec := spec) s r
  unfold State.pendingCount
  split
  · have := requeue_countP_le (spec := spec) (fun k => !(s.running.any fun j => j.members.any (·.key == k))) s r
    simp only [State.taken, hrun]; exact this
  · have := requeue_countP_le (spec := spec) (fun _ => true) s r
    simp only [List.countP_true] at this; exact this

theorem countP_filter_le {α : Type} (p q : α → Bool) (l : List α) : (l.filter q).countP p ≤ l.countP p :=
  List.filter_sublist.countP_le

/-- `r`'s wants, each with a timer, over the other records. -/
theorem members_timers_le (r : Running K W) (t : Token) (n : Nat) :
    (r.members.map (fun m => ({ key := m.key, timer := some t, failures := n } : Waiting K))).countP (·.timer.isSome) ≤
      r.members.length := by
  have := List.countP_le_length (p := fun w : Waiting K => w.timer.isSome)
    (l := r.members.map (fun m => ({ key := m.key, timer := some t, failures := n } : Waiting K)))
  simpa using this

theorem backOff_phi (S : Nat) {s : State K W} (hok : s.QueueOk) (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) :
    (s.backOff spec r).state.phi spec S ≤ s.phi spec S + (2 * S + 9) * r.members.length := by
  have hp1 := drop_pendingCount_le (spec := spec) hok hnd hr
  have hp2 := requeue_pendingCount_le (spec := spec) (s.drop r.token) r
  have hsum := drop_sum (spec := spec) S s hr
  have hrun := requeue_running (spec := spec) (s.drop r.token) r
  have hwait := requeue_waiting (spec := spec) (s.drop r.token) r
  have htim := requeue_timers (spec := spec) (s.drop r.token) r
  have hm := members_timers_le r ((s.drop r.token).requeue spec r).token (r.failures + 1)
  have hbut := countP_filter_le (fun w : Waiting K => w.timer.isSome)
    (fun w => !r.members.any fun m => sameWait spec w.key m.key) ((s.drop r.token).requeue spec r).waiting
  have hpe : (s.backOff spec r).state.pendingCount spec = ((s.drop r.token).requeue spec r).pendingCount spec :=
    pendingCount_eq rfl rfl
  unfold State.phi
  rw [hpe]
  have hw : (s.backOff spec r).state.timerUnits ≤ r.members.length + s.timerUnits := by
    have hcount : ((s.drop r.token).requeue spec r).waiting.countP (·.timer.isSome) = s.waiting.countP (·.timer.isSome) := by
      rw [hwait]; rfl
    have htim' : ((s.drop r.token).requeue spec r).timers = s.timers := htim
    unfold State.backOff State.timerUnits State.waitingButJob
    simp only [List.countP_append]
    rw [htim']
    omega
  have hs : ((s.backOff spec r).state.running.map (jobWeight spec S)).sum =
      ((s.drop r.token).running.map (jobWeight spec S)).sum := by
    unfold State.backOff; simp only; rw [hrun]
  rw [hs]
  have := Nat.mul_le_mul_left (S + 4) (Nat.le_trans hp2 (Nat.add_le_add_right hp1 _))
  rw [Nat.mul_add, Nat.mul_add] at this
  have hmul : (2 * S + 9) * r.members.length = (S + 4) * r.members.length + (S + 4) * r.members.length +
      r.members.length := by
    rw [show 2 * S + 9 = (S + 4) + (S + 4) + 1 by omega, Nat.add_mul, Nat.add_mul, Nat.one_mul]
  omega

/-- A definite answer that pauses or retries is budgeted; one that ends the job is not. -/
def definiteBudgeted : OnDefinite → Bool
  | .reject | .rejectAndEnd => false
  | .pause _ | .retry => true

theorem mul_split (S n : Nat) : (2 * S + 9) * n = (S + 4) * n + (S + 4) * n + n := by
  rw [show 2 * S + 9 = (S + 4) + (S + 4) + 1 by omega, Nat.add_mul, Nat.add_mul, Nat.one_mul]

/-- `r` ends with the wants of `r'` (of `r`'s keys) asked again and waiting records with no more timers. -/
theorem requeued_phi (S : Nat) {s : State K W} (hok : s.QueueOk) (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (r' : Running K W) (hlen : r'.members.length = r.members.length)
    (w : List (Waiting K)) (hw : w.countP (·.timer.isSome) ≤ s.waiting.countP (·.timer.isSome)) :
    ({ (s.drop r.token).requeue spec r' with waiting := w } : State K W).phi spec S ≤
      s.phi spec S + (2 * S + 9) * r.members.length := by
  have hp1 := drop_pendingCount_le (spec := spec) hok hnd hr
  have hp2 := requeue_pendingCount_le (spec := spec) (s.drop r.token) r'
  have hsum := drop_sum (spec := spec) S s hr
  have hrun := requeue_running (spec := spec) (s.drop r.token) r'
  have htim := requeue_timers (spec := spec) (s.drop r.token) r'
  have hpe : ({ (s.drop r.token).requeue spec r' with waiting := w } : State K W).pendingCount spec =
      ((s.drop r.token).requeue spec r').pendingCount spec := pendingCount_eq rfl rfl
  unfold State.phi State.timerUnits
  rw [hpe]
  simp only
  rw [hrun, htim]
  have := Nat.mul_le_mul_left (S + 4) (Nat.le_trans hp2 (Nat.add_le_add_right hp1 _))
  rw [Nat.mul_add, Nat.mul_add, hlen] at this
  have := mul_split S r.members.length
  have : (s.drop r.token).timers = s.timers := rfl
  rw [this]
  omega

theorem requeued_phi' (S : Nat) {s : State K W} (hok : s.QueueOk) (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (r' : Running K W) (hlen : r'.members.length = r.members.length) :
    ((s.drop r.token).requeue spec r').phi spec S ≤ s.phi spec S + (2 * S + 9) * r.members.length :=
  requeued_phi S hok hnd hr r' hlen ((s.drop r.token).requeue spec r').waiting
    (Nat.le_of_eq (congrArg (List.countP _) (requeue_waiting (spec := spec) _ _)))

theorem again_phi (S : Nat) {s : State K W} (hok : s.QueueOk) (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (want : Option W) (keep : Bool) :
    (s.again spec r want keep).state.phi spec S ≤ s.phi spec S + (2 * S + 9) * r.members.length := by
  unfold State.again
  cases want <;> cases keep <;> simp only [Stepped.none, Bool.false_eq_true, ite_false, ite_true]
  all_goals first
    | exact requeued_phi S hok hnd hr _ (by simp [Running.members]) _ (countP_filter_le _ _ _)
    | exact requeued_phi' S hok hnd hr _ (by simp [Running.members])

theorem pause_phi (S : Nat) {s : State K W} (hok : s.QueueOk) (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (w : Waiting K) (s₁ : State K W) (h₁ : s₁ = s.drop r.token) :
    ({ s₁ with nextToken := s₁.nextToken + 1, waiting := w :: s₁.waitingBut spec r.key } : State K W).phi spec S ≤
      s.phi spec S + (2 * S + 9) * r.members.length := by
  have hp1 := drop_pendingCount_le (spec := spec) hok hnd hr
  have hsum := drop_sum (spec := spec) S s hr
  rw [← h₁] at hp1 hsum
  have hbut := countP_filter_le (fun w : Waiting K => w.timer.isSome) (fun x => !sameWait spec x.key r.key) s₁.waiting
  have hpe : ({ s₁ with nextToken := s₁.nextToken + 1, waiting := w :: s₁.waitingBut spec r.key } : State K W).pendingCount
      spec = s₁.pendingCount spec := pendingCount_eq rfl rfl
  unfold State.phi State.timerUnits
  rw [hpe]
  simp only [State.waitingBut, List.countP_cons]
  have := Nat.mul_le_mul_left (S + 4) hp1
  rw [Nat.mul_add] at this
  have := mul_split S r.members.length
  have hlen : 1 ≤ r.members.length := by simp [Running.members]
  have h2 : s₁.timers = s.timers := by rw [h₁]; rfl
  have h3 : s₁.waiting = s.waiting := by rw [h₁]; rfl
  rw [h2]; rw [h3] at hbut ⊢
  split <;> omega

theorem onDefinite_phi (S : Nat) {s : State K W} (hok : s.QueueOk) (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (hb : definiteBudgeted (runningPolicy spec r).onDefinite = true) :
    (s.onDefinite spec r).state.phi spec S ≤ s.phi spec S + (2 * S + 9) * r.members.length := by
  unfold State.onDefinite
  split
  · rename_i h; rw [h] at hb; simp [definiteBudgeted] at hb
  · rename_i h; rw [h] at hb; simp [definiteBudgeted] at hb
  · exact backOff_phi S hok hnd hr
  · exact pause_phi S hok hnd hr _ _ rfl

/-! ### The moves that lower the measure -/

/-- Where wants are kept, a job's end removes the wants it carried, so what is pending does not grow. -/
theorem finish_pending_le (hwp : spec.wantsPersist = false) {s : State K W} (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (s' : State K W)
    (hq : s'.queue = if spec.keepWants && !spec.wantsPersist then
      s.queue.filter (fun v => !r.members.any (·.key == v.key)) else s.queue)
    (hrun : s'.running = (s.drop r.token).running) : s'.pendingCount spec ≤ s.pendingCount spec := by
  unfold State.pendingCount
  rw [hq, hwp]
  cases hk : spec.keepWants
  · simp
  · simp only [Bool.not_false, Bool.and_self, ↓reduceIte]
    have ht : ∀ x, s'.taken x = (s.drop r.token).taken x := fun x => by unfold State.taken; rw [hrun]
    refine Nat.le_trans (List.countP_mono_left fun x hx h => ?_) (countP_filter_le _ _ _)
    rw [ht] at h
    cases hs : s.taken x
    · rfl
    · have hany : r.members.any (·.key == x.key) = false := by
        have := (List.mem_filter.mp hx).2; simpa using this
      rw [drop_taken_of hnd hr hs hany] at h; simp at h

/-- A job ends: its weight (at least two) goes, and at most one timer (a cooldown's) comes. -/
theorem ended_phi (hwp : spec.wantsPersist = false) (S : Nat) {s : State K W} (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (s' : State K W)
    (hq : s'.queue = if spec.keepWants && !spec.wantsPersist then
      s.queue.filter (fun v => !r.members.any (·.key == v.key)) else s.queue)
    (hrun : s'.running = (s.drop r.token).running) (htim : s'.timers = s.timers)
    (hw : s'.waiting.countP (·.timer.isSome) ≤ s.waiting.countP (·.timer.isSome) + 1) :
    s'.phi spec S + 1 ≤ s.phi spec S := by
  have hp := finish_pending_le hwp hnd hr s' hq hrun
  have hsum := drop_sum (spec := spec) S s hr
  have hw2 := jobWeight_ge (spec := spec) S r
  unfold State.phi State.timerUnits
  rw [hrun, htim]
  have := Nat.mul_le_mul_left (S + 4) hp
  omega

theorem finish_phi (hwp : spec.wantsPersist = false) (S : Nat) {s : State K W} (hnd : (s.running.map (·.token)).Nodup)
    {r : Running K W} (hr : r ∈ s.running) (o : Outcome W) : (s.finish spec r o).state.phi spec S + 1 ≤ s.phi spec S := by
  have hbut := countP_filter_le (fun w : Waiting K => w.timer.isSome) (fun x => !sameWait spec x.key r.key) s.waiting
  unfold State.finish
  cases hc : (runningPolicy spec r).cooldown with
  | some millis =>
    dsimp only
    refine ended_phi hwp S hnd hr _ rfl rfl rfl ?_
    simp only [List.countP_cons, State.waitingBut]
    have h3 : (s.drop r.token).waiting = s.waiting := rfl
    rw [h3]; split <;> omega
  | none =>
    dsimp only
    refine ended_phi hwp S hnd hr _ rfl rfl rfl ?_
    exact Nat.le_trans (countP_filter_le _ _ _) (Nat.le_succ _)

theorem jobWeight_restage (S : Nat) (r : Running K W) (t : Token) (st : Stage) :
    jobWeight spec S { r with token := t, stage := st } + stageLeft S r.stage = jobWeight spec S r + stageLeft S st := by
  have h : leaseBit spec { r with token := t, stage := st } = leaseBit spec r := rfl
  show stageLeft S st + 2 + leaseBit spec { r with token := t, stage := st } + stageLeft S r.stage =
    stageLeft S r.stage + 2 + leaseBit spec r + stageLeft S st
  rw [h]; omega

theorem advance_taken (s : State K W) (r : Running K W) (st : Stage) (x : Queued K W) :
    (s.advance r st).state.taken x = s.taken x := by
  unfold State.taken State.advance
  simp only [List.any_map, Function.comp_def]
  congr 1; funext j; split <;> rfl

/-- A job moves to a stage with fewer to go. -/
theorem advance_phi (S : Nat) {s : State K W} (hnd : (s.running.map (·.token)).Nodup) {r : Running K W}
    (hr : r ∈ s.running) (st : Stage) (hlt : stageLeft S st < stageLeft S r.stage) :
    (s.advance r st).state.phi spec S + 1 ≤ s.phi spec S := by
  have hpe : (s.advance r st).state.pendingCount spec = s.pendingCount spec := by
    unfold State.pendingCount
    have hq : (s.advance r st).state.queue = s.queue := rfl
    rw [hq]; simp only [advance_taken]
  have hsum : ((s.advance r st).state.running.map (jobWeight spec S)).sum < (s.running.map (jobWeight spec S)).sum := by
    show ((s.running.map fun g => if g.token == r.token then { g with token := s.token, stage := st } else g).map
      (jobWeight spec S)).sum < _
    rw [List.map_map]
    apply sum_map_lt
    · intro x hx
      simp only [Function.comp_apply]
      split
      · rename_i he
        have hxr : x = r := eq_of_token hnd hx hr (by simpa using he)
        subst hxr
        have := jobWeight_restage (spec := spec) S x s.token st
        omega
      · exact Nat.le_refl _
    · refine ⟨r, hr, ?_⟩
      simp only [Function.comp_apply, beq_self_eq_true, ite_true]
      have := jobWeight_restage (spec := spec) S r s.token st
      omega
  have ht : (s.advance r st).state.timerUnits = s.timerUnits := rfl
  unfold State.phi
  rw [hpe, ht]
  omega

/-- A state with the same queue and jobs and fewer timers. -/
theorem phi_lt_of_timers (S : Nat) {s s' : State K W} (hq : s'.queue = s.queue) (hr : s'.running = s.running)
    (ht : s'.timerUnits < s.timerUnits) : s'.phi spec S + 1 ≤ s.phi spec S := by
  unfold State.phi; rw [pendingCount_eq hq hr, hr]; omega

theorem timer_waiting_lt {s : State K W} {t : Token} (hw : s.waiting.any (·.timer == some t) = true) (keep : Bool)
    (q : Waiting K → Bool) :
    (if keep then ((s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).filter
        fun w => !(w.cooldown && w.timer.isNone)).filter q
      else (s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).filter
        fun w => !(w.cooldown && w.timer.isNone)).countP (·.timer.isSome) <
      s.waiting.countP (·.timer.isSome) := by
  have hlt : (s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).countP
      (·.timer.isSome) < s.waiting.countP (·.timer.isSome) := by
    rw [List.countP_map]
    apply countP_lt
    · intro x _ hx
      simp only [Function.comp_apply] at hx
      split at hx
      · simp at hx
      · exact hx
    · obtain ⟨x, hx, hxt⟩ := List.any_eq_true.mp hw
      simp only [beq_iff_eq] at hxt
      exact ⟨x, hx, by simp [hxt], by simp [hxt]⟩
  have h1 := countP_filter_le (fun w : Waiting K => w.timer.isSome) (fun w => !(w.cooldown && w.timer.isNone))
    (s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w)
  cases keep
  · simp only [Bool.false_eq_true, ite_false]; omega
  · simp only [ite_true]
    have h2 := countP_filter_le (fun w : Waiting K => w.timer.isSome) q
      ((s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).filter
        fun w => !(w.cooldown && w.timer.isNone))
    omega

/-- A lease's fire: its job's lease unit goes. -/
theorem expire_phi (S : Nat) {s : State K W} {t : Token}
    (h : s.running.any (fun r => r.token == t && !r.expired && (runningPolicy spec r).lease.isSome) = true) :
    (expireState s t).phi spec S + 1 ≤ s.phi spec S := by
  have hpe : (expireState s t).pendingCount spec = s.pendingCount spec := by
    unfold State.pendingCount State.taken expireState expireAt
    simp only [List.any_map, Function.comp_def]
    have : ∀ j : Running K W, (if j.token == t then { j with expired := true } else j).members = j.members := by
      intro j; split <;> rfl
    simp only [this]
  have hsum : ((expireState s t).running.map (jobWeight spec S)).sum < (s.running.map (jobWeight spec S)).sum := by
    show ((s.running.map fun r => if r.token == t then { r with expired := true } else r).map (jobWeight spec S)).sum < _
    rw [List.map_map]
    apply sum_map_lt
    · intro x _
      simp only [Function.comp_apply]
      split
      · simp only [jobWeight, leaseBit, runningPolicy, Bool.not_true, Bool.false_and, Bool.false_eq_true, ite_false]
        exact Nat.add_le_add_left (Nat.zero_le _) _
      · exact Nat.le_refl _
    · obtain ⟨r, hr, hp⟩ := List.any_eq_true.mp h
      simp only [Bool.and_eq_true, beq_iff_eq, Bool.not_eq_true'] at hp
      refine ⟨r, hr, ?_⟩
      simp only [Function.comp_apply, hp.1.1, beq_self_eq_true, ite_true]
      simp only [jobWeight, leaseBit, runningPolicy, Bool.not_true, Bool.false_and, Bool.false_eq_true, ite_false]
      simp only [runningPolicy] at hp
      simp [hp.1.2, hp.2]
  have ht : (expireState s t).timerUnits = s.timerUnits := rfl
  unfold State.phi
  rw [hpe, ht]
  omega

/-- A live timer's fire lowers the measure. -/
theorem onTimerFired_phi (S : Nat) {s : State K W} {t : Token}
    (hlive : (s.waiting.any (·.timer == some t) || s.timers.any (·.1 == t) ||
      s.running.any fun r => r.token == t && !r.expired && (runningPolicy spec r).lease.isSome) = true) :
    (s.onTimerFired spec t).state.phi spec S + 1 ≤ s.phi spec S := by
  unfold State.onTimerFired
  split
  · rename_i hw
    refine phi_lt_of_timers S rfl rfl ?_
    unfold State.timerUnits
    have := timer_waiting_lt hw spec.keepWants (fun w => w.timer.isSome || s.queued w.key)
    simp only [Stepped.none]
    omega
  · rename_i hw
    split
    · rename_i e he
      obtain ⟨hm, hp⟩ := find_mem he
      refine phi_lt_of_timers S rfl rfl ?_
      unfold State.timerUnits
      have := (List.length_filter_lt_length_iff_exists (p := fun x : Token × K => x.1 != t)).mpr
        ⟨e, hm, by simpa using hp⟩
      simp only
      omega
    · rename_i hn
      split
      · rename_i hl
        exact expire_phi S hl
      · rename_i hl
        have hta : s.timers.any (·.1 == t) = false := by
          rw [List.any_eq_false]; intro e he; exact List.find?_eq_none.mp hn e he
        simp only [Bool.not_eq_true] at hw hl
        rw [hw, hta, hl] at hlive
        simp at hlive

/-! ### The environment's moves -/

/-- What one budgeted move may add. -/
def budget (S M : Nat) : Nat := (2 * S + 9) * (M + 1)

/-- The environment's moves at `s` with stages within `S`, each with whether it is budgeted: an answer of a running
job at its stage (a later stage within `S`, its commit, its end; budgeted: a transient failure, `again`, a definite
answer that pauses or retries), and a live timer's fire (a backoff's, a delay's or a cooldown's, a domain timer, a
lease). -/
inductive Move (spec : Spec K W) (S : Nat) (s : State K W) : Input K W → Bool → Prop
  | next {t : Token} {r : Running K W} {m n : Nat} (hf : s.running.find? (·.token == t) = some r)
      (hs : r.stage = .at m) (hmn : m < n) (hn : n ≤ S) : Move spec S s (.answered t (.at m) (.next n)) false
  | commit {t : Token} {r : Running K W} {m : Nat} (hf : s.running.find? (·.token == t) = some r)
      (hs : r.stage = .at m) : Move spec S s (.answered t (.at m) .commit) false
  | done {t : Token} {r : Running K W} (hf : s.running.find? (·.token == t) = some r) :
      Move spec S s (.answered t r.stage .done) false
  | definite {t : Token} {r : Running K W} (hf : s.running.find? (·.token == t) = some r) :
      Move spec S s (.answered t r.stage .definite) (definiteBudgeted (runningPolicy spec r).onDefinite)
  | transient {t : Token} {r : Running K W} (hf : s.running.find? (·.token == t) = some r) :
      Move spec S s (.answered t r.stage .transient) true
  | again {t : Token} {r : Running K W} {w : Option W} {keep : Bool}
      (hf : s.running.find? (·.token == t) = some r) : Move spec S s (.answered t r.stage (.again w keep)) true
  | timer {t : Token} (hlive : (s.waiting.any (·.timer == some t) || s.timers.any (·.1 == t) ||
      s.running.any fun r => r.token == t && !r.expired && (runningPolicy spec r).lease.isSome) = true) :
      Move spec S s (.timerFired t) false

theorem answered_eq {s : State K W} {t : Token} {r : Running K W} (hf : s.running.find? (·.token == t) = some r)
    (o : Outcome W) : s.apply spec (.answered t r.stage o) = s.onOutcome spec r o := by
  simp only [State.apply, State.onAnswered, hf, beq_self_eq_true, ite_true]

theorem members_le {S M : Nat} {s : State K W} (hj : s.JobsOk S M) {r : Running K W} (hr : r ∈ s.running) :
    (2 * S + 9) * r.members.length ≤ budget S M := by
  unfold budget
  apply Nat.mul_le_mul_left
  have := (hj r hr).1
  simp [Running.members]; omega

theorem move_apply_phi (hwp : spec.wantsPersist = false) {S M : Nat} {s : State K W} (hok : s.QueueOk)
    (htok : s.TokensOk) (hj : s.JobsOk S M) {i : Input K W} {b : Bool} (hm : Move spec S s i b) :
    (s.apply spec i).state.phi spec S + 1 ≤ s.phi spec S + if b then budget S M + 1 else 0 := by
  have hnd := htok.runNodup
  cases hm with
  | next hf hs hmn hn =>
    obtain ⟨hr, _⟩ := find_mem hf
    rw [← hs, answered_eq hf]
    simp only [State.onOutcome, Bool.false_eq_true, ite_false, Nat.add_zero]
    exact advance_phi S hnd hr _ (by rw [hs]; simp only [stageLeft]; omega)
  | commit hf hs =>
    obtain ⟨hr, _⟩ := find_mem hf
    have hm := (hj _ hr).2 _ hs
    rw [← hs, answered_eq hf]
    simp only [State.onOutcome, Bool.false_eq_true, ite_false, Nat.add_zero]
    exact advance_phi S hnd hr _ (by rw [hs]; simp only [stageLeft]; omega)
  | done hf =>
    obtain ⟨hr, _⟩ := find_mem hf
    rw [answered_eq hf]
    simp only [State.onOutcome, Bool.false_eq_true, ite_false, Nat.add_zero]
    exact finish_phi hwp S hnd hr _
  | definite hf =>
    rename_i r
    obtain ⟨hr, _⟩ := find_mem hf
    rw [answered_eq hf]
    simp only [State.onOutcome]
    cases hb : definiteBudgeted (runningPolicy spec r).onDefinite
    · simp only [Bool.false_eq_true, ite_false, Nat.add_zero]
      unfold State.onDefinite
      split
      · exact finish_phi hwp S hnd hr _
      · exact finish_phi hwp S hnd hr _
      · rename_i h; rw [h] at hb; simp [definiteBudgeted] at hb
      · rename_i h; rw [h] at hb; simp [definiteBudgeted] at hb
    · simp only [ite_true]
      have := onDefinite_phi S hok hnd hr hb
      have := members_le hj hr
      omega
  | transient hf =>
    obtain ⟨hr, _⟩ := find_mem hf
    rw [answered_eq hf]
    simp only [State.onOutcome, ite_true]
    have := backOff_phi (spec := spec) S hok hnd hr
    have := members_le hj hr
    omega
  | @again _ _ w keep hf =>
    obtain ⟨hr, _⟩ := find_mem hf
    rw [answered_eq hf]
    simp only [State.onOutcome, ite_true]
    have := again_phi (spec := spec) S hok hnd hr w keep
    have := members_le hj hr
    omega
  | timer hlive =>
    simp only [State.apply, Bool.false_eq_true, ite_false, Nat.add_zero]
    exact onTimerFired_phi S hlive

/-! ### The moves keep every job within its stages and batch -/

theorem finish_running (s : State K W) (r : Running K W) (o : Outcome W) :
    (s.finish spec r o).state.running = (s.drop r.token).running := by
  unfold State.finish; cases (runningPolicy spec r).cooldown <;> rfl

theorem backOff_running (s : State K W) (r : Running K W) :
    (s.backOff spec r).state.running = (s.drop r.token).running :=
  requeue_running (spec := spec) _ _

theorem again_running (s : State K W) (r : Running K W) (want : Option W) (keep : Bool) :
    (s.again spec r want keep).state.running = (s.drop r.token).running := by
  unfold State.again; cases keep <;> exact requeue_running (spec := spec) _ _

theorem onDefinite_running (s : State K W) (r : Running K W) :
    (s.onDefinite spec r).state.running = (s.drop r.token).running := by
  unfold State.onDefinite
  split
  · exact finish_running _ _ _
  · exact finish_running _ _ _
  · exact backOff_running _ _
  · rfl

theorem advance_jobsOk {S M : Nat} {s : State K W} (h : s.JobsOk S M) (r : Running K W) (st : Stage)
    (hst : ∀ m, st = .at m → m ≤ S) : (s.advance r st).state.JobsOk S M := by
  intro x hx
  simp only [State.advance, List.mem_map] at hx
  obtain ⟨y, hy, rfl⟩ := hx
  split
  · exact ⟨(h y hy).1, fun m hm => hst m hm⟩
  · exact h y hy

theorem timer_jobsOk {S M : Nat} {s : State K W} (h : s.JobsOk S M) (t : Token) :
    (s.onTimerFired spec t).state.JobsOk S M := by
  unfold State.onTimerFired
  split
  · exact h
  · split
    · exact h
    · split
      · intro x hx
        simp only [Stepped.none, List.mem_map] at hx
        obtain ⟨y, hy, rfl⟩ := hx
        split
        · exact h y hy
        · exact h y hy
      · exact h

theorem move_apply_jobsOk {S M : Nat} {s : State K W} (hj : s.JobsOk S M) {i : Input K W} {b : Bool}
    (hm : Move spec S s i b) : (s.apply spec i).state.JobsOk S M := by
  have hsub : ∀ {s' : State K W} {t : Token}, s'.running = (s.drop t).running → s'.JobsOk S M :=
    fun he x hx => hj x (List.mem_filter.mp (he ▸ hx)).1
  cases hm with
  | next hf hs hmn hn =>
    rw [← hs, answered_eq hf]
    exact advance_jobsOk hj _ _ fun m hm => by cases hm; exact hn
  | commit hf hs =>
    rw [← hs, answered_eq hf]
    exact advance_jobsOk hj _ _ fun m hm => by cases hm
  | done hf => rw [answered_eq hf]; exact hsub (finish_running _ _ _)
  | definite hf => rw [answered_eq hf]; exact hsub (onDefinite_running _ _)
  | transient hf => rw [answered_eq hf]; exact hsub (backOff_running _ _)
  | again hf => rw [answered_eq hf]; exact hsub (again_running _ _ _ _)
  | timer _ => exact timer_jobsOk hj _

theorem step_state (s : State K W) (i : Input K W) :
    (s.step spec i).state = ((s.apply spec i).state.start spec).state := rfl

theorem move_phi (hwp : spec.wantsPersist = false) {S M : Nat} {s : State K W} (hok : s.QueueOk)
    (htok : s.TokensOk) (hj : s.JobsOk S M) {i : Input K W} {b : Bool} (hm : Move spec S s i b) :
    (s.step spec i).state.phi spec S + 1 ≤ s.phi spec S + if b then budget S M + 1 else 0 := by
  rw [step_state]
  exact Nat.le_trans (Nat.add_le_add_right (start_phi_le hwp S _) 1) (move_apply_phi hwp hok htok hj hm)

theorem move_jobsOk {M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M) {S : Nat} {s : State K W}
    (hok : s.QueueOk) (hj : s.JobsOk S M) {i : Input K W} {b : Bool} (hm : Move spec S s i b) :
    (s.step spec i).state.JobsOk S M := by
  rw [step_state]
  exact startAll_jobsOk hM _ (apply_ok i hok) (move_apply_jobsOk hj hm)

/-! ### Runs -/

/-- A run of the environment's moves from `s` to `s'`: `L` moves, `F` of them budgeted. -/
inductive Run (spec : Spec K W) (S : Nat) : State K W → State K W → Nat → Nat → Prop
  | refl (s : State K W) : Run spec S s s 0 0
  | step {s s' : State K W} {L F : Nat} {i : Input K W} {b : Bool} :
      Run spec S s s' L F → Move spec S s' i b → Run spec S s (s'.step spec i).state (L + 1) (F + if b then 1 else 0)

theorem run_phi (hwp : spec.wantsPersist = false) {M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M) {S : Nat}
    {s₀ s : State K W} {L F : Nat} (hr : Run spec S s₀ s L F) (h₀ : Reaches spec s₀) (hj₀ : s₀.JobsOk S M) :
    Reaches spec s ∧ s.JobsOk S M ∧ s.phi spec S + L ≤ s₀.phi spec S + F * (budget S M + 1) := by
  induction hr with
  | refl => exact ⟨h₀, hj₀, by simp⟩
  | @step s₂ L₁ F₁ i b _ hm ih =>
    obtain ⟨hreach, hj, hphi⟩ := ih
    have hok := queueOk_reaches hreach
    have htok := sched_tokens_fresh hreach
    have hmove := move_phi hwp hok htok hj hm
    refine ⟨Reaches.step _ hreach, move_jobsOk hM hok hj hm, ?_⟩
    cases b
    · simp only [Bool.false_eq_true, ite_false, Nat.add_zero] at hmove ⊢; omega
    · simp only [ite_true] at hmove ⊢; rw [Nat.add_mul, Nat.one_mul]; omega

/-- Bounded liveness (spec §7.2, `sched_bounded`; owner's D14): from a reachable state whose jobs keep within `S`
stages and `M` others, every run of the environment's moves with `F` budgeted ones has at most
`phi + F (budget + 1)` moves, for specs whose wants do not persist and whose batches carry at most `M` others. -/
theorem sched_bounded (hwp : spec.wantsPersist = false) {M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M)
    {S : Nat} {s s' : State K W} (h : Reaches spec s) (hj : s.JobsOk S M) {L F : Nat} (hr : Run spec S s s' L F) :
    L ≤ s.phi spec S + F * (budget S M + 1) := by
  have := (run_phi hwp hM hr h hj).2.2; omega

/-- Where the environment has no move left, nothing runs, nothing waits on a timer, and, where nothing is held and
every group has a slot, nothing is queued. -/
theorem sched_bounded_quiet {S : Nat} {s : State K W} (h : Reaches spec s) (hheld : s.held = [])
    (hlim : ∀ k w, 0 < (spec.policy k w).limit) (hno : ∀ i b, ¬ Move spec S s i b) :
    s.running = [] ∧ (∀ w ∈ s.waiting, w.timer = none) ∧ s.timers = [] ∧ s.queue = [] := by
  have hrun : s.running = [] := by
    cases hr : s.running with
    | nil => rfl
    | cons r rest =>
      have hf : (s.running.find? (·.token == r.token)).isSome :=
        List.find?_isSome.mpr ⟨r, by rw [hr]; exact List.mem_cons_self, by simp⟩
      obtain ⟨r₀, hr₀⟩ := Option.isSome_iff_exists.mp hf
      exact absurd (Move.done hr₀) (hno _ _)
  have hwait : ∀ w ∈ s.waiting, w.timer = none := by
    intro w hw
    cases ht : w.timer with
    | none => rfl
    | some t =>
      refine absurd (Move.timer (t := t) ?_) (hno _ _)
      simp only [Bool.or_eq_true, List.any_eq_true]
      exact Or.inl (Or.inl ⟨w, hw, by simp [ht]⟩)
  have htim : s.timers = [] := by
    cases ht : s.timers with
    | nil => rfl
    | cons e rest =>
      refine absurd (Move.timer (t := e.1) ?_) (hno _ _)
      simp only [Bool.or_eq_true, List.any_eq_true]
      exact Or.inl (Or.inr ⟨e, by rw [ht]; exact List.mem_cons_self, by simp⟩)
  refine ⟨hrun, hwait, htim, ?_⟩
  by_cases hq : s.queue = []
  · exact hq
  · rcases sched_no_deadlock h hheld hlim hq with hm | ⟨w, hw, hs⟩
    · exact absurd hrun hm
    · rw [hwait w hw] at hs; simp at hs

/-! ### Every step keeps the jobs within their stages and batch -/

theorem jobsOk_sub {S M : Nat} {s s' : State K W} (h : s.JobsOk S M) (hsub : ∀ x ∈ s'.running, x ∈ s.running) :
    s'.JobsOk S M := fun x hx => h x (hsub x hx)

theorem enqueue_running (s : State K W) (k : K) (w : W) : (s.enqueue spec k w).state.running = s.running := by
  unfold State.enqueue; simp only; split <;> rfl

/-- An input the domain answers within `S` stages: a later stage it names is at most `S`. -/
def Input.WithinStages (S : Nat) : Input K W → Prop
  | .answered _ _ (.next n) => n ≤ S
  | _ => True

theorem apply_jobsOk {S M : Nat} {s : State K W} (h : s.JobsOk S M) (i : Input K W) (hi : i.WithinStages S) :
    (s.apply spec i).state.JobsOk S M := by
  have drop_mem : ∀ {x : Running K W} {s₁ : State K W} {t : Token}, x ∈ (s₁.drop t).running → x ∈ s₁.running :=
    fun hx => (List.mem_filter.mp hx).1
  cases i with
  | want k w =>
    simp only [State.apply]
    unfold State.onWant
    split
    · exact h
    · split
      · simp only [Stepped.andThen]
        refine jobsOk_sub h fun x hx => ?_
        rw [enqueue_running] at hx
        exact drop_mem hx
      · exact jobsOk_sub h fun x hx => by rw [enqueue_running] at hx; exact hx
  | unwant k =>
    simp only [State.apply]
    unfold State.onUnwant
    simp only
    split
    · split
      · exact h
      · exact h
      · exact jobsOk_sub h fun x hx => drop_mem hx
    · exact h
  | answered t st o =>
    simp only [State.apply]
    unfold State.onAnswered
    split
    · rename_i r hf
      split
      · cases o with
        | next n =>
          refine advance_jobsOk h r _ fun m hm => ?_
          cases hm
          simpa [Input.WithinStages] using hi
        | commit =>
          refine advance_jobsOk h r _ fun m hm => ?_
          cases hm
        | done =>
          refine jobsOk_sub h fun x hx => ?_
          simp only [State.onOutcome] at hx; rw [finish_running] at hx; exact drop_mem hx
        | again w keep =>
          refine jobsOk_sub h fun x hx => ?_
          simp only [State.onOutcome] at hx; rw [again_running] at hx; exact drop_mem hx
        | transient =>
          refine jobsOk_sub h fun x hx => ?_
          simp only [State.onOutcome] at hx; rw [backOff_running] at hx; exact drop_mem hx
        | definite =>
          refine jobsOk_sub h fun x hx => ?_
          simp only [State.onOutcome] at hx; rw [onDefinite_running] at hx; exact drop_mem hx
      · exact h
    · exact h
  | timerFired t => exact timer_jobsOk h t
  | hold c on =>
    simp only [State.apply]; unfold State.onHold; split <;> exact h
  | timer k millis => exact h
  | withdraw k => exact h
  | dropSlot k =>
    simp only [State.apply]
    unfold State.onDropSlot
    simp only
    split
    · split
      · exact h
      · exact h
      · exact jobsOk_sub h fun x hx => drop_mem hx
    · exact h
  | clearCooldown k => exact h

theorem applyAll_jobsOk {S M : Nat} : ∀ (inputs : List (Input K W)) (x : Stepped K W),
    (∀ i ∈ inputs, i.WithinStages S) → x.state.JobsOk S M →
      (inputs.foldl (fun acc i => acc.andThen (·.apply spec i)) x).state.JobsOk S M
  | [], _, _, h => h
  | i :: rest, x, hi, h => applyAll_jobsOk rest _ (fun j hj => hi j (List.mem_cons_of_mem _ hj))
      (by simp only [Stepped.andThen]; exact apply_jobsOk h i (hi i List.mem_cons_self))

/-- Every step keeps the jobs within `S` stages and `M` others, where the domain answers within `S` stages and the
spec's batches are within `M`: so `sched_bounded`'s `JobsOk` holds wherever a run of such steps from `initial` reaches. -/
theorem step_jobsOk {M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M) {S : Nat} {s : State K W}
    (hok : s.QueueOk) (h : s.JobsOk S M) (i : Input K W) (hi : i.WithinStages S) :
    (s.step spec i).state.JobsOk S M := by
  rw [step_state]
  exact startAll_jobsOk hM _ (apply_ok i hok) (apply_jobsOk h i hi)

theorem stepAll_jobsOk {M : Nat} (hM : ∀ k w l, (spec.batch k w l).length ≤ M) {S : Nat} {s : State K W}
    (hok : s.QueueOk) (h : s.JobsOk S M) (inputs : List (Input K W)) (hi : ∀ i ∈ inputs, i.WithinStages S) :
    (s.stepAll spec inputs).state.JobsOk S M := by
  simp only [State.stepAll, Stepped.andThen, State.start]
  exact startAll_jobsOk hM _ (applyAll_ok inputs _ hok) (applyAll_jobsOk inputs _ hi h)

theorem jobsOk_initial (S M : Nat) : (initial : State K W).JobsOk S M := by
  intro r hr; simp [initial] at hr

end SyncCore.Sched
