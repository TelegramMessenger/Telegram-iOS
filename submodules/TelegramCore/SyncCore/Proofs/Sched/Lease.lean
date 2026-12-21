import Proofs.Sched.Slots
import Proofs.Sched.Keeps
import Proofs.Sched.Tokens

/-!
The lease (spec §7.2's `sched_lease`; the one machine's phase A, Task 12; refresh's Part 4e generalised to every group
with a lease). In a reachable state, the fire of a leased job's token, an input that answers no request:
- keeps the job running, past its lease (`sched_lease_keeps`);
- and, where a want of its group was queued and blocked only by the group's full slots, starts a want of that group
  (`sched_lease_starts`).
So requests that never end cannot stop a leased group: each lease that runs out sends one more of its wants.
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

/-- The running jobs with `r`'s token past their lease. -/
def expireAt (t : Token) (running : List (Running K W)) : List (Running K W) :=
  running.map fun r => if r.token == t then { r with expired := true } else r

/-- `s` with `t`'s running job past its lease. -/
def expireState (s : State K W) (t : Token) : State K W := { s with running := expireAt t s.running }

theorem lease_branch {s : State K W} (htok : s.TokensOk) {r : Running K W} (hr : r ∈ s.running) (hre : r.expired = false)
    (hl : (runningPolicy spec r).lease.isSome) :
    (s.apply spec (.timerFired r.token)).state = expireState s r.token ∧
      (s.apply spec (.timerFired r.token)).effects = #[] := by
  have h1 : s.waiting.any (·.timer == some r.token) = false :=
    List.any_eq_false.mpr fun w hw => by simpa using htok.runWait r hr w hw
  have h2 : s.timers.find? (·.1 == r.token) = none :=
    List.find?_eq_none.mpr fun e he => by simpa using htok.runTimer r hr e he
  have h3 : s.running.any (fun x => x.token == r.token && !x.expired && (runningPolicy spec x).lease.isSome) = true :=
    List.any_eq_true.mpr ⟨r, hr, by simp [hre, hl]⟩
  simp only [State.apply, State.onTimerFired, h1, h2, h3, Stepped.none, Bool.false_eq_true, ↓reduceIte]
  refine ⟨?_, ?_⟩ <;> first | trivial | rfl | simp [expireAt, expireState]

/-- A lease's fire keeps its job running, past its lease. -/
theorem sched_lease_keeps {s : State K W} (h : Reaches spec s) {r : Running K W} (hr : r ∈ s.running)
    (hre : r.expired = false) (hl : (runningPolicy spec r).lease.isSome) :
    ∃ r' ∈ (s.step spec (.timerFired r.token)).state.running, r'.token = r.token ∧ r'.stage = r.stage ∧ r'.expired := by
  have hb := lease_branch (sched_tokens_fresh h) hr hre hl
  simp only [State.step, Stepped.andThen, hb.1]
  refine ⟨{ r with expired := true }, ?_, rfl, rfl, rfl⟩
  apply startAll_running_grows'
  simp only [expireState, expireAt]
  exact List.mem_map.mpr ⟨r, hr, by simp⟩
where
  startAll_running_grows' {s : State K W} {x : Running K W} (hx : x ∈ s.running) : x ∈ (s.start spec).state.running := by
    unfold State.start
    generalize s.queue.length = n
    induction n generalizing s with
    | zero => exact hx
    | succ n ih =>
      unfold State.startAll
      split
      · simp only [Stepped.andThen]; exact ih (by rw [started_running]; exact List.mem_append_left _ hx)
      · exact hx

/-! ### What an expiry changes: one job's slot -/

theorem expireAt_key (t : Token) (x : Running K W) :
    (if x.token == t then { x with expired := true } else x).key = x.key ∧
    (if x.token == t then { x with expired := true } else x).want = x.want ∧
    (if x.token == t then { x with expired := true } else x).others = x.others := by
  split <;> exact ⟨rfl, rfl, rfl⟩

theorem expire_busy (s : State K W) (t : Token) (k : K) :
    (expireState s t).busy spec k = s.busy spec k := by
  simp only [expireState, State.busy, expireAt, List.any_map]
  congr 1; funext x
  simp only [Function.comp_apply]
  obtain ⟨h1, _, h3⟩ := expireAt_key t x
  rw [h1, h3]

theorem expire_foreground (s : State K W) (t : Token) (g : Nat) :
    (expireState s t).foreground spec g = s.foreground spec g := by
  simp only [expireState, State.foreground, expireAt, List.any_map]
  congr 1; congr 1; funext x
  simp only [Function.comp_apply, Running.members]
  obtain ⟨h1, h2, h3⟩ := expireAt_key t x
  rw [h1, h2, h3]

theorem expire_inFlight_lt {s : State K W} {r : Running K W} (hr : r ∈ s.running) (hre : r.expired = false) :
    (expireState s r.token).inFlight spec (runningPolicy spec r).group <
      s.inFlight spec (runningPolicy spec r).group := by
  simp only [expireState, State.inFlight, expireAt, ← List.countP_eq_length_filter, List.countP_map]
  refine countP_lt (fun x _ hx => ?_) ⟨r, hr, by simp [hre], by simp⟩
  simp only [Function.comp_apply] at hx
  split at hx
  · simp at hx
  · exact hx

theorem expire_inFlight_other {s : State K W} (htok : s.TokensOk) {r : Running K W} (hr : r ∈ s.running) {g : Nat}
    (hg : g ≠ (runningPolicy spec r).group) :
    (expireState s r.token).inFlight spec g = s.inFlight spec g := by
  simp only [expireState, State.inFlight, expireAt, ← List.countP_eq_length_filter, List.countP_map]
  apply List.countP_congr
  intro x hm
  simp only [Function.comp_apply]
  split
  · rename_i hx
    simp only [beq_iff_eq] at hx
    rw [eq_of_token htok.runNodup hm hr hx]
    simp only [runningPolicy] at hg ⊢
    simp [Ne.symm hg]
  · exact Iff.rfl

/-! ### A lease's fire sends a want of its group -/

/-- In a reachable state, the fire of a leased job's token, where a want of its group was queued and blocked only by
the group's full slots, sends a want of that group: requests that never end starve no group. -/
theorem sched_lease_starts (hgl : GroupLimits spec) {s : State K W} (h : Reaches spec s) {r : Running K W}
    (hr : r ∈ s.running) (hre : r.expired = false) (hl : (runningPolicy spec r).lease.isSome) {q : Queued K W}
    (hq : q ∈ s.queue) (hgq : (policyOf spec q).group = (runningPolicy spec r).group)
    (hfree : s.backingOff spec q.key = false ∧
      (((policyOf spec q).perKey || spec.keepWants || spec.wantsPersist) && s.busy spec q.key) = false ∧
      s.isHeld (policyOf spec q).cls = false ∧ (!(policyOf spec q).idleOnly || !s.foreground spec (policyOf spec q).group) = true) :
    ∃ t k w o, Effect.send t k w o ∈ (s.step spec (.timerFired r.token)).effects.toList ∧
      (spec.policy k w).group = (runningPolicy spec r).group := by
  have htok := sched_tokens_fresh h
  have hb := lease_branch htok hr hre hl
  -- `q` is ready once the slot is free
  have hslots := sched_slots hgl h r hr hre
  have hq1 : (expireState s r.token).ready spec q = true := by
    have hlt := expire_inFlight_lt (spec := spec) hr hre
    have hlim : (policyOf spec q).limit = (runningPolicy spec r).limit := hgl _ _ _ _ hgq
    unfold State.ready
    obtain ⟨h1, h2, h3, h4⟩ := hfree
    simp only [Bool.and_eq_true, decide_eq_true_eq, Bool.not_eq_true']
    refine ⟨⟨⟨⟨h1, ?_⟩, h3⟩, ?_⟩, ?_⟩
    · rw [expire_busy]; exact h2
    · rw [hgq, hlim]; omega
    · rw [expire_foreground]; exact h4
  -- what the start sends first is ready in `s1`, so of `r`'s group: other groups did not change
  have hnone := none_ready_reaches h
  have hn : (expireState s r.token).nextWant spec ≠ none := fun hn => by
    have := nextWant_none hn q hq; rw [hq1] at this; cases this
  obtain ⟨x, hx⟩ := Option.ne_none_iff_exists'.mp hn
  obtain ⟨hxq, hxr⟩ := nextWant_mem hx
  have hxg : (policyOf spec x).group = (runningPolicy spec r).group := by
    by_cases hne : (policyOf spec x).group = (runningPolicy spec r).group
    · exact hne
    exfalso
    have : s.ready spec x = true := by
      unfold State.ready at hxr ⊢
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hxr ⊢
      obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := hxr
      refine ⟨⟨⟨⟨h1, ?_⟩, h3⟩, ?_⟩, ?_⟩
      · rw [expire_busy] at h2; exact h2
      · rw [expire_inFlight_other htok hr hne] at h4; exact h4
      · rw [expire_foreground] at h5; exact h5
    rw [hnone x hxq] at this; cases this
  refine ⟨(expireState s r.token).token, x.key, x.want, startedOthers spec (expireState s r.token) x, ?_, hxg⟩
  simp only [State.step, Stepped.andThen, hb.1, hb.2, Array.toList_append, List.mem_append]
  right
  have hlen : (expireState s r.token).queue.length = ((expireState s r.token).queue.length - 1) + 1 := by
    have : 0 < (expireState s r.token).queue.length := List.length_pos_of_mem hq
    omega
  simp only [State.start]
  rw [hlen]
  unfold State.startAll
  rw [hx]
  simp only [Stepped.andThen, Array.toList_append, List.mem_append]
  left
  simp only [State.started, Array.toList_append, List.mem_append]
  left
  simp [startedOthers]

end SyncCore.Sched
