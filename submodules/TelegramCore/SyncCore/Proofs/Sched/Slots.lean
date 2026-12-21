import Proofs.Sched.Ready
import Proofs.Sched.Fresh

/-!
The scheduler's slots (spec §7.2's `sched_slots`; the one machine's phase A, Task 11): in every reachable state, a group
runs at most its limit of jobs within their lease (`sched_slots`), given that a group's wants share one limit
(`GroupLimits`, true of every domain's policy row: history's preloader is a group of three of its own).
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

/-- The wants of one group share its limit. -/
def GroupLimits (spec : Spec K W) : Prop :=
  ∀ k w k' w', (spec.policy k w).group = (spec.policy k' w').group → (spec.policy k w).limit = (spec.policy k' w').limit

/-- Every group's jobs within their lease are within its limit. -/
def State.SlotsOk (spec : Spec K W) (s : State K W) : Prop :=
  ∀ r ∈ s.running, r.expired = false → s.inFlight spec (runningPolicy spec r).group ≤ (runningPolicy spec r).limit

/-- `s'` runs no new job: fewer jobs in flight in every group, each unexpired one an unexpired one of `s` with its
policy. -/
structure RunSub (spec : Spec K W) (s s' : State K W) : Prop where
  fewer : ∀ g, s'.inFlight spec g ≤ s.inFlight spec g
  from_old : ∀ r' ∈ s'.running, r'.expired = false →
    ∃ r ∈ s.running, r.expired = false ∧ runningPolicy spec r = runningPolicy spec r'

theorem RunSub.slots {s s' : State K W} (hs : RunSub spec s s') (h : s.SlotsOk spec) : s'.SlotsOk spec := by
  intro r' hr' he
  obtain ⟨r, hr, hre, hp⟩ := hs.from_old r' hr' he
  rw [← hp]
  exact Nat.le_trans (hs.fewer _) (h r hr hre)

theorem RunSub.refl (s : State K W) : RunSub spec s s := ⟨fun _ => Nat.le_refl _, fun r hr he => ⟨r, hr, he, rfl⟩⟩

theorem RunSub.trans {s₁ s₂ s₃ : State K W} (h₁ : RunSub spec s₁ s₂) (h₂ : RunSub spec s₂ s₃) : RunSub spec s₁ s₃ :=
  ⟨fun g => Nat.le_trans (h₂.fewer g) (h₁.fewer g), fun r hr he => by
    obtain ⟨r₂, hr₂, he₂, hp₂⟩ := h₂.from_old r hr he
    obtain ⟨r₁, hr₁, he₁, hp₁⟩ := h₁.from_old r₂ hr₂ he₂
    exact ⟨r₁, hr₁, he₁, hp₁.trans hp₂⟩⟩

theorem runSub_of_running {s s' : State K W} (h : s'.running = s.running) : RunSub spec s s' :=
  ⟨fun g => by simp [State.inFlight, h], fun r hr he => ⟨r, h ▸ hr, he, rfl⟩⟩

theorem runSub_filter {s s' : State K W} (p : Running K W → Bool) (h : s'.running = s.running.filter p) :
    RunSub spec s s' := by
  refine ⟨fun g => ?_, fun r hr he => ⟨r, (List.mem_filter.mp (h ▸ hr)).1, he, rfl⟩⟩
  simp only [State.inFlight, h, ← List.countP_eq_length_filter, List.countP_filter]
  exact List.countP_mono_left fun x _ hx => by
    simp only [Bool.and_eq_true] at hx ⊢; exact hx.1

/-- A map that keeps each job's policy and never brings one back into its lease. -/
theorem runSub_map {s s' : State K W} (f : Running K W → Running K W) (h : s'.running = s.running.map f)
    (hp : ∀ r, runningPolicy spec (f r) = runningPolicy spec r) (he : ∀ r, (f r).expired = false → r.expired = false) :
    RunSub spec s s' := by
  refine ⟨fun g => ?_, fun r' hr' hre => ?_⟩
  · simp only [State.inFlight, h, ← List.countP_eq_length_filter, List.countP_map]
    exact List.countP_mono_left fun x _ hx => by
      simp only [Function.comp_apply, Bool.and_eq_true, Bool.not_eq_true'] at hx ⊢
      exact ⟨he x hx.1, by rw [← hp x]; exact hx.2⟩
  · rw [h] at hr'
    obtain ⟨r, hr, rfl⟩ := List.mem_map.mp hr'
    exact ⟨r, hr, he r hre, (hp r).symm⟩

theorem drop_runSub (s : State K W) (t : Token) : RunSub spec s (s.drop t) := runSub_filter _ rfl

theorem enqueue_runSub (s : State K W) (k : K) (w : W) : RunSub spec s (s.enqueue spec k w).state := by
  unfold State.enqueue; simp only; split <;> exact runSub_of_running rfl

theorem finish_runSub (s : State K W) (r : Running K W) (o : Outcome W) : RunSub spec s (s.finish spec r o).state := by
  dsimp only [State.finish]
  cases (runningPolicy spec r).cooldown <;> exact runSub_filter _ rfl

theorem backOff_runSub (s : State K W) (r : Running K W) : RunSub spec s (s.backOff spec r).state := by
  unfold State.backOff
  simp only [requeue_running, State.drop]
  exact runSub_filter _ rfl

theorem again_runSub (s : State K W) (r : Running K W) (want : Option W) (keep : Bool) :
    RunSub spec s (s.again spec r want keep).state := by
  unfold State.again
  simp only [Stepped.none]
  split <;> split <;> exact runSub_filter (fun x => x.token != r.token) (by simp [requeue_running, State.drop])

theorem advance_runSub (s : State K W) (r : Running K W) (stage : Stage) : RunSub spec s (s.advance r stage).state :=
  runSub_map _ rfl (fun g => by split <;> rfl) (fun g h => by split at h <;> exact h)

theorem apply_runSub (s : State K W) (i : Input K W) : RunSub spec s (s.apply spec i).state := by
  cases i <;> simp only [State.apply]
  · dsimp only [State.onWant]
    split
    · exact RunSub.refl _
    · split
      · simp only [Stepped.andThen]; exact (drop_runSub s _).trans (enqueue_runSub _ _ _)
      · exact enqueue_runSub _ _ _
  · dsimp only [State.onUnwant]
    split
    · split
      · exact runSub_of_running rfl
      · exact runSub_of_running rfl
      · exact runSub_filter _ rfl
    · exact runSub_of_running rfl
  · dsimp only [State.onAnswered]
    split
    · split
      · rename_i r _ _
        cases ‹Outcome W› <;> simp only [State.onOutcome]
        · exact advance_runSub _ _ _
        · exact advance_runSub _ _ _
        · exact finish_runSub _ _ _
        · exact again_runSub _ _ _ _
        · exact backOff_runSub _ _
        · unfold State.onDefinite
          split
          · exact finish_runSub _ _ _
          · exact finish_runSub _ _ _
          · exact backOff_runSub _ _
          · exact runSub_filter _ rfl
      · exact RunSub.refl _
    · exact RunSub.refl _
  · dsimp only [State.onTimerFired, Stepped.none]
    split
    · dsimp only; exact runSub_of_running rfl
    · split
      · dsimp only; exact runSub_of_running rfl
      · split
        · dsimp only
          exact runSub_map _ rfl (fun g => by split <;> rfl) (fun g h => by split at h <;> simp_all)
        · exact RunSub.refl _
  · unfold State.onHold; split <;> exact runSub_of_running rfl
  · exact runSub_of_running rfl
  · exact runSub_of_running rfl
  · dsimp only [State.onDropSlot]
    split
    · split
      · exact runSub_of_running rfl
      · exact runSub_of_running rfl
      · exact runSub_filter _ rfl
    · exact runSub_of_running rfl
  · exact runSub_of_running rfl

/-- A start stays within its group's limit. -/
theorem started_slots (hg : GroupLimits spec) {s : State K W} {q : Queued K W} (hr : s.ready spec q = true)
    (h : s.SlotsOk spec) : (s.started spec q).state.SlotsOk spec := by
  have hlim : s.inFlight spec (policyOf spec q).group < (policyOf spec q).limit := by
    unfold State.ready at hr
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hr
    exact hr.1.2
  have hcount : ∀ g, (s.started spec q).state.inFlight spec g =
      s.inFlight spec g + (if (policyOf spec q).group == g then 1 else 0) := by
    intro g
    simp only [State.inFlight, started_running, List.filter_append, List.length_append]
    congr 1
    simp only [List.filter_cons, List.filter_nil, startedJob, runningPolicy, policyOf, Bool.not_false, Bool.true_and]
    split <;> simp_all
  intro r hr' he
  rw [hcount]
  rw [started_running] at hr'
  rcases List.mem_append.mp hr' with hr' | hr'
  · by_cases hgq : (policyOf spec q).group = (runningPolicy spec r).group
    · simp only [hgq, beq_self_eq_true, ↓reduceIte]
      have := hg q.key q.want r.key r.want hgq
      simp only [policyOf, runningPolicy] at this hgq hlim ⊢
      rw [← this, ← hgq]; omega
    · have : ((policyOf spec q).group == (runningPolicy spec r).group) = false := by simpa using hgq
      rw [this]; simpa using h r hr' he
  · simp at hr'; subst hr'
    simp only [startedJob, runningPolicy, policyOf, beq_self_eq_true, ↓reduceIte] at hlim ⊢
    omega

theorem startAll_slots (hg : GroupLimits spec) : ∀ (n : Nat) {s : State K W}, s.SlotsOk spec →
    (s.startAll spec n).state.SlotsOk spec
  | 0, _, h => h
  | n + 1, s, h => by
    unfold State.startAll
    split
    · rename_i q hq
      simp only [Stepped.andThen]
      exact startAll_slots hg n (started_slots hg (nextWant_mem hq).2 h)
    · exact h

theorem applyAll_runSub : ∀ (inputs : List (Input K W)) (x : Stepped K W),
    RunSub spec x.state (inputs.foldl (fun acc i => acc.andThen (·.apply spec i)) x).state
  | [], _ => RunSub.refl _
  | i :: rest, x => (apply_runSub x.state i).trans (by
      have := applyAll_runSub rest (x.andThen (·.apply spec i)); simpa [Stepped.andThen] using this)

/-- Every reachable state runs, in each group, at most its limit of jobs within their lease (spec §7.2). -/
theorem sched_slots (hg : GroupLimits spec) {s : State K W} (h : Reaches spec s) : s.SlotsOk spec := by
  induction h with
  | initial => intro r hr; simp [initial] at hr
  | step i _ ih =>
    simp only [State.step, Stepped.andThen, State.start]
    exact startAll_slots hg _ ((apply_runSub _ i).slots ih)
  | stepAll inputs _ ih =>
    simp only [State.stepAll, Stepped.andThen, State.start]
    exact startAll_slots hg _ ((applyAll_runSub inputs (Stepped.none _)).slots ih)

end SyncCore.Sched
