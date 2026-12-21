import Proofs.Sched.Ready

/-!
Inputs naming a token the scheduler does not hold (the one machine's phase A, Task 11; spec §7.2's
`sched_tokens_fresh`, its first half): in every reachable state, an answer for a token no running job holds, and a timer
no waiting record, domain timer or running job holds, change nothing and emit nothing (`sched_unknown_answer`,
`sched_unknown_timer`). Stale results — after a stage change, a cancel, an answer already taken, a dropped key's timer —
are such tokens, so no domain needs its own guard against them.
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

theorem nextWant_idle {s : State K W} (h : ∀ x ∈ s.queue, s.ready spec x = false) : s.nextWant spec = none := by
  rw [nextWant_eq]
  have : s.queue.filter (s.ready spec) = [] := List.filter_eq_nil_iff.mpr fun x hx => by simp [h x hx]
  rw [this]

theorem start_idle {s : State K W} (h : ∀ x ∈ s.queue, s.ready spec x = false) : s.start spec = Stepped.none s := by
  unfold State.start
  cases hq : s.queue.length with
  | zero => rfl
  | succ n => unfold State.startAll; rw [nextWant_idle h]

/-- An answer for a token no running job holds changes nothing and emits nothing. -/
theorem sched_unknown_answer {s : State K W} (h : Reaches spec s) {t : Token} (ht : ∀ r ∈ s.running, r.token ≠ t)
    (stage : Stage) (o : Outcome W) : s.step spec (.answered t stage o) = Stepped.none s := by
  have hf : s.running.find? (·.token == t) = none :=
    List.find?_eq_none.mpr fun r hr => by simpa using ht r hr
  simp only [State.step, State.apply, State.onAnswered, hf, Stepped.andThen, Stepped.none]
  rw [start_idle (none_ready_reaches h)]
  rfl

/-- A timer no waiting record, domain timer or running job's lease holds changes nothing and emits nothing. -/
theorem sched_unknown_timer {s : State K W} (h : Reaches spec s) {t : Token}
    (hw : ∀ w ∈ s.waiting, w.timer ≠ some t) (hd : ∀ e ∈ s.timers, e.1 ≠ t) (hr : ∀ r ∈ s.running, r.token ≠ t) :
    s.step spec (.timerFired t) = Stepped.none s := by
  have h1 : s.waiting.any (·.timer == some t) = false :=
    List.any_eq_false.mpr fun w hw' => by simpa using hw w hw'
  have h2 : s.timers.find? (·.1 == t) = none := List.find?_eq_none.mpr fun e he => by simpa using hd e he
  have h3 : s.running.any (fun r => r.token == t && !r.expired && (runningPolicy spec r).lease.isSome) = false :=
    List.any_eq_false.mpr fun r hr' => by simp [hr r hr']
  simp only [State.step, State.apply, State.onTimerFired, h1, h2, h3, Stepped.andThen, Stepped.none]
  simp only [Bool.false_eq_true, ↓reduceIte]
  rw [start_idle (none_ready_reaches h)]
  rfl

end SyncCore.Sched
