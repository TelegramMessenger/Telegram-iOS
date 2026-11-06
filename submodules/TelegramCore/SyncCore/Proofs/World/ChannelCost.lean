import Proofs.World.ChannelBound
import Proofs.Channels.Watch
import Proofs.Channels.Plans

/-! What one channel's step costs (M3 Task 4): the measure's part for the channel `id` a core step touches (`pot`: its
entry, its new effects, the context's asked channels) against what it was. `next` on an idle channel costs at most
what its wants and its being behind did, one less when it wanted something (`pot_next`). -/

namespace Proofs

open Model SyncCore Channels

def locC (E : Env) (F : Token → Facts) (c : Channel Unit) : Nat := entC E F c + behC E c

def pot (E : Env) (F : Token → Facts) (id : ChannelId) (r : Stepped Unit) : Nat :=
  locC E F (r.state.get id) + (r.effects.toList.map (effC E)).sum + r.state.accountAsked.length

/-- An idle channel that wants nothing: behind or not. -/
def Lb (E : Env) : Nat := if E.mem && decide (E.stPts < E.S) then Lc else 0

def hasFlag (c : Channel Unit) : Bool := c.wantPoll || c.wantReset || !c.held.isEmpty

/-- The run a step starts has nothing on its way for its token but its own effect. -/
def FreshF (E : Env) (F : Token → Facts) (s : State Unit) (r : Stepped Unit) : Prop :=
  (F s.token).rs = false ∧ (F s.token).ca = false ∧
    ∀ p, Effect.commit s.token p ∈ r.effects → (F s.token).cs = (p.guard != E.st)

theorem pot_run (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (running : Token → Running) (effect : Token → Effect Unit) :
    pot E F id (s.run id c running effect) =
      flagC E c + runC E F (running s.token) + effC E (effect s.token) + s.accountAsked.length := by
  unfold pot State.run
  rw [get_set]
  simp only [↓reduceIte, locC, entC, behC, Channel.idle, Option.isNone_some, Bool.false_and, Bool.and_false,
    Option.map_some, Option.getD_some, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
  simp [State.set, flagC]

theorem pot_set (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit) :
    pot E F id (Stepped.none (s.set id c)) = locC E F c + s.accountAsked.length := by
  unfold pot Stepped.none; rw [get_set]; simp [State.set]

theorem pot_setN (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit) (n : Nat) :
    pot E F id (Stepped.none (({ s with nextToken := n } : State Unit).set id c)) = locC E F c + s.accountAsked.length := by
  unfold pot Stepped.none; rw [get_set]; simp [State.set]

theorem locC_idle (E : Env) (F : Token → Facts) (c : Channel Unit) (h : c.running = none) :
    locC E F c = flagC E c + behC E c := by
  simp [locC, entC, h]

theorem behC_flag (E : Env) (c : Channel Unit) (h : hasFlag c = true) : behC E c = 0 := by
  simp only [hasFlag, Bool.or_eq_true, Bool.not_eq_true'] at h
  unfold behC
  rcases h with (h | h) | h <;> simp [h]

theorem behC_le (E : Env) (c : Channel Unit) : behC E c ≤ Lb E := by
  unfold behC Lb
  by_cases h : (E.mem && decide (E.stPts < E.S)) = true
  · simp only [h, ↓reduceIte]; split <;> simp [Lc]
  · simp only [Bool.and_eq_true, decide_eq_true_eq, not_and] at h
    by_cases hm : E.mem = true
    · have := h hm; simp [hm, this]
    · simp at hm; simp [hm]

theorem behC_noFlag (E : Env) (c : Channel Unit) (hi : c.running = none) (h : hasFlag c = false) :
    behC E c = Lb E := by
  simp only [hasFlag, Bool.or_eq_false_iff, Bool.not_eq_false'] at h
  obtain ⟨⟨h1, h2⟩, h3⟩ := h
  simp [behC, Lb, Channel.idle, hi, h1, h2, h3]

theorem flagC_noFlag (E : Env) (c : Channel Unit) (h : hasFlag c = false) : flagC E c = 0 := by
  simp only [hasFlag, Bool.or_eq_false_iff, Bool.not_eq_false'] at h
  obtain ⟨⟨h1, h2⟩, h3⟩ := h
  simp [flagC, h1, h2, h3]

theorem pot_poll (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hp : c.wantPoll = true) (hrs : (F s.token).rs = false) :
    pot E F id (s.poll id c) + 3 ≤ flagC E c + s.accountAsked.length := by
  unfold State.poll; rw [pot_run]
  simp [runC, effC, hrs, flagC, hp, Qc]
  omega

theorem pot_reset (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hr : c.wantReset = true) (hrs : (F s.token).rs = false) :
    pot E F id (s.reset id c) + 3 ≤ flagC E c + s.accountAsked.length := by
  unfold State.reset; rw [pot_run]
  simp [runC, effC, hrs, flagC, hr, Rc]
  omega

theorem pot_viewTimer (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hw : c.watchers = 0) (m : Nat) : pot E F id (s.viewTimer id c m) = locC E F c + s.accountAsked.length := by
  unfold State.viewTimer
  simp only [hw, gt_iff_lt, Nat.lt_irrefl, decide_false, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
  exact pot_set ..

theorem pot_pollOrWait_poll (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hp : c.wantPoll = true) (hreach : c.reachable = true) (hx : c.excluded = false) (hrs : (F s.token).rs = false) :
    pot E F id (s.pollOrWait id c) + 3 ≤ flagC E c + s.accountAsked.length := by
  unfold State.pollOrWait
  rw [if_pos (by simp [hp, hreach, hx])]
  exact pot_poll E F s id c hp hrs

theorem locC_congr (E : Env) (F : Token → Facts) {c c' : Channel Unit} (h1 : c'.running = c.running)
    (h2 : c'.wantPoll = c.wantPoll) (h3 : c'.wantReset = c.wantReset) (h4 : c'.held = c.held) :
    locC E F c' = locC E F c := by
  simp [locC, entC, flagC, behC, Channel.idle, h1, h2, h3, h4]

theorem pot_pollOrWait_wait (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hw : c.watchers = 0) (hc : (c.wantPoll && c.reachable && !c.excluded) = false) :
    pot E F id (s.pollOrWait id c) = locC E F { c with wantPoll := false } + s.accountAsked.length := by
  unfold State.pollOrWait
  rw [if_neg (by rw [hw]; simpa using hc)]
  rw [pot_viewTimer E F s id { c with wantPoll := false, viewWant := false } hw (c.timeout * 1000)]
  rw [locC_congr E F (c := { c with wantPoll := false }) (c' := { c with wantPoll := false, viewWant := false })
    rfl rfl rfl rfl]

theorem Lb_le (E : Env) : Lb E ≤ Lc := by unfold Lb; split <;> simp [Lc]

/-- An idle channel that wants nothing costs at most its being behind. -/
theorem locC_quiet (E : Env) (F : Token → Facts) (c : Channel Unit) (hi : c.running = none)
    (hr : c.wantReset = false) (hh : c.held.isEmpty = true) : locC E F { c with wantPoll := false } ≤ Lb E := by
  rw [locC_idle E F { c with wantPoll := false } hi]
  have : flagC E { c with wantPoll := false } = 0 := by simp [flagC, hr, hh]
  rw [this, Nat.zero_add]; exact behC_le ..

theorem flagC_le_Q (E : Env) (c : Channel Unit) (hr : c.wantReset = false) (hh : c.held.isEmpty = true) :
    flagC E c ≤ Qc := by
  simp only [flagC, hr, hh, Bool.false_eq_true, ↓reduceIte, Nat.add_zero]; split <;> simp [Qc]

theorem ite_zero_le (p : Prop) [Decidable p] (a : Nat) : (if p then a else 0) ≤ a := by split <;> omega

theorem runC_push_le (E : Env) (F : Token → Facts) (t : Token) (pl : Channels.ChannelState) (poll : Bool) :
    runC E F (.commit t pl (.push poll)) ≤ Qc + E.z + Lc := by
  simp only [runC]
  have h3 : (if (decide (After.push poll = .difference true) && ((F t).ca || decide (E.S = 0))) = true then Qc else 0)
    = 0 := by simp
  have := Nat.add_le_add (Nat.add_le_add (Nat.add_le_add (ite_zero_le (After.push poll = .push true) Qc)
    (ite_zero_le ((F t).cs = true) E.z)) (Nat.le_of_eq h3))
    (ite_zero_le ((finalAfter (After.push poll) && decide ((if (F t).ca = true then E.stPts else pl.pts) < E.S)) = true) Lc)
  omega

/-- `pollOrWait` on an idle channel that holds nothing and wants no reset costs at most a channel behind. -/
theorem pot_pollOrWait_le (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hi : c.running = none) (hr : c.wantReset = false) (hh : c.held.isEmpty = true) (hw : c.watchers = 0)
    (hreach : c.reachable = true) (hx : c.excluded = false) (hrs : (F s.token).rs = false) :
    pot E F id (s.pollOrWait id c) ≤ Lc + s.accountAsked.length := by
  cases hp : c.wantPoll
  · rw [pot_pollOrWait_wait E F s id c hw (by simp [hp])]
    have := locC_quiet E F c hi hr hh
    have := Lb_le E
    omega
  · have := pot_pollOrWait_poll E F s id c hp hreach hx hrs
    have := flagC_le_Q E c hr hh
    simp only [Qc, Lc] at *; omega

theorem pot_commit_push (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (plan : WritePlan Unit) (poll : Bool) (ho : plan.origin = .push) (hf : flagC E c ≤ Qc) :
    pot E F id (s.commit id c plan (.push poll)) ≤ 2 * Qc + E.z + Lc + 2 + s.accountAsked.length := by
  unfold State.commit; rw [pot_run]
  have := runC_push_le E F s.token plan.state poll
  simp only [effC, ho, reduceCtorEq, ↓reduceIte, Nat.add_zero]
  omega

theorem pot_sequenceHeld (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hi : c.running = none) (hreach : c.reachable = true) (hx : c.excluded = false) (hw : c.watchers = 0)
    (hrs : (F s.token).rs = false) (hr : c.wantReset = false) (hh : c.held.isEmpty = false) :
    pot E F id (s.sequenceHeld id c) + 1 ≤ locC E F c + s.accountAsked.length := by
  have hfl : Hh + E.z ≤ flagC E c := by simp [flagC, hr, hh]
  rw [locC_idle E F c hi]
  simp only [Hh] at hfl
  unfold State.sequenceHeld
  dsimp only
  split
  · refine Nat.le_trans (Nat.add_le_add_right (pot_pollOrWait_le E F s id _ ?_ ?_ ?_ ?_ ?_ ?_ hrs) 1) ?_
    · exact hi
    · exact hr
    · rfl
    · exact hw
    · exact hreach
    · exact hx
    · omega
  · split
    · refine Nat.le_trans (Nat.add_le_add_right (pot_pollOrWait_le E F s id _ ?_ ?_ ?_ ?_ ?_ ?_ hrs) 1) ?_
      · exact hi
      · exact hr
      · rfl
      · exact hw
      · exact hreach
      · exact hx
      · omega
    · refine Nat.le_trans (Nat.add_le_add_right (pot_commit_push E F s id _ _ _ rfl ?_) 1) ?_
      · exact flagC_le_Q E _ hr rfl
      · omega

theorem length_filter_lt {l : List ChannelId} {id : ChannelId} (h : l.contains id = true) :
    (l.filter (· != id)).length < l.length := by
  induction l with
  | nil => simp at h
  | cons x rest ih =>
    by_cases hx : x = id
    · subst hx; simp only [List.filter_cons, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte, List.length_cons]
      exact Nat.lt_succ_of_le (List.length_filter_le _ _)
    · have hr : rest.contains id = true := by
        simp only [List.contains_cons, Bool.or_eq_true, beq_iff_eq] at h
        rcases h with h | h
        · exact absurd h.symm hx
        · exact h
      have hne : (x != id) = true := by simpa using hx
      simp only [List.filter_cons, hne, ↓reduceIte, List.length_cons]
      exact Nat.succ_lt_succ (ih hr)

/-- Settling the context: the asked channel goes, and the context's end replaces the last one. -/
theorem pot_settle (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit) :
    pot E F id ((s.set id c).settle id) ≤ locC E F c + s.accountAsked.length := by
  unfold State.settle
  have ha : (s.set id c).accountAsked = s.accountAsked := rfl
  split
  · rename_i h
    rw [ha] at h
    have hlt := length_filter_lt h
    have hg : (s.set id c).get id = c := by rw [get_set]; simp
    unfold pot
    change locC E F ((s.set id c).get id) + _ + _ ≤ _
    rw [hg]
    cases he : (List.filter (fun x => x != id) (s.set id c).accountAsked).isEmpty <;>
      simp only [ha] at he ⊢ <;> simp [he, effC] <;> omega
  · rw [pot_set]; exact Nat.le_refl _

/-- An excluded idle entry after `next`: nothing wanted, nothing held. -/
def exclCleared (c : Channel Unit) : Channel Unit :=
  { stored := c.stored, reachable := c.reachable, watchers := c.watchers, viewWant := c.viewWant, viewOnly := c.viewOnly,
    timeout := c.timeout, viewTimer := c.viewTimer, excluded := true }

theorem flag_gt_Lb (E : Env) (c : Channel Unit) (h : hasFlag c = true) : Lb E < flagC E c := by
  unfold Lb flagC
  simp only [hasFlag, Bool.or_eq_true, Bool.not_eq_true'] at h
  have hl : (if (E.mem && decide (E.stPts < E.S)) = true then Lc else 0) ≤ Lc := ite_zero_le _ _
  rcases h with (h | h) | h
  · simp only [h, ↓reduceIte]; simp only [Qc, Lc] at *; omega
  · simp only [h, ↓reduceIte]
    by_cases hs : E.S = 0
    · have : (if (E.mem && decide (E.stPts < E.S)) = true then Lc else 0) = 0 := by simp [hs]
      simp only [Rc] at *; omega
    · have : 1 ≤ E.S := Nat.pos_of_ne_zero hs
      simp only [Rc, Kp, Lc] at *; omega
  · simp only [h, ↓reduceIte, Bool.false_eq_true]; simp only [Hh, Lc] at *; omega

/-- `next` on an idle channel costs at most what it did, one less when it wanted something; on a busy one, the same. -/
theorem pot_next (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hreach : c.reachable = true) (hw : c.watchers = 0) (hrs : (F s.token).rs = false) :
    pot E F id (s.next id c) + (if c.running.isNone && hasFlag c then 1 else 0) ≤ locC E F c + s.accountAsked.length := by
  unfold State.next
  cases hi : c.running with
  | some ρ =>
    simp only [Channel.idle, hi, Option.isNone_some, Bool.not_false, ↓reduceIte, Bool.false_and]
    rw [pot_set]; simp
  | none =>
    simp only [Channel.idle, hi, Option.isNone_none, Bool.not_true, Bool.false_eq_true, ↓reduceIte, Bool.true_and]
    cases hx : c.excluded
    · simp only [Bool.false_eq_true, ↓reduceIte]
      cases hr : c.wantReset
      · simp only [Bool.false_eq_true, ↓reduceIte]
        cases hh : c.held.isEmpty
        · simp only [Bool.not_false, ↓reduceIte]
          have := pot_sequenceHeld E F s id c hi hreach hx hw hrs hr hh
          split <;> omega
        · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
          cases hp : c.wantPoll
          · have hc : ({ c with wantPoll := false } : Channel Unit) = c := by
              cases c; simp only at hp; subst hp; rfl
            rw [pot_pollOrWait_wait E F s id c hw (by simp [hp]), hc]
            simp [hasFlag, hp, hr, hh]
          · have := pot_pollOrWait_poll E F s id c hp hreach hx hrs
            rw [locC_idle E F c hi]
            simp only [hasFlag, hp, Bool.true_or, ↓reduceIte]
            omega
      · simp only [↓reduceIte]
        have := pot_reset E F s id c hr hrs
        rw [locC_idle E F c hi]
        split <;> omega
    · simp only [↓reduceIte]
      have h1 := pot_settle E F s id (exclCleared c)
      have h2 := locC_quiet E F (exclCleared c) rfl rfl rfl
      rw [locC_idle E F c hi]
      cases hf : hasFlag c
      · rw [behC_noFlag E c hi hf, flagC_noFlag E c hf]
        simp only [Bool.false_eq_true, ↓reduceIte, Nat.add_zero, Nat.zero_add]
        exact Nat.le_trans h1 (Nat.add_le_add_right h2 _)
      · have := flag_gt_Lb E c hf
        simp only [↓reduceIte]
        have h1' : pot E F id ((s.set id (exclCleared c)).settle id) ≤ Lb E + s.accountAsked.length :=
          Nat.le_trans h1 (Nat.add_le_add_right h2 _)
        refine Nat.le_trans (Nat.add_le_add_right h1' 1) ?_
        omega

/-! ### The inputs a running channel takes -/

theorem runC_fresh_commit (E : Env) (F : Token → Facts) (t : Token) (pl : Channels.ChannelState) (after : Channels.After)
    (hca : (F t).ca = false) :
    runC E F (.commit t pl after) = (if after = .push true then Qc else 0) + (if (F t).cs then E.z else 0) +
      (if after = .difference true && decide (E.S = 0) then Qc else 0) +
      (if finalAfter after && decide (pl.pts < E.S) then Lc else 0) := by
  simp [runC, hca]

theorem pot_commit (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (plan : WritePlan Unit) (after : Channels.After) (hca : (F s.token).ca = false) (hcs : (F s.token).cs = (plan.guard != E.st)) :
    pot E F id (s.commit id c plan after) = flagC E c + (if after = .push true then Qc else 0) +
      (if plan.guard != E.st then E.z else 0) + (if after = .difference true && decide (E.S = 0) then Qc else 0) +
      (if finalAfter after && decide (plan.state.pts < E.S) then Lc else 0) +
      2 + (if plan.origin = .reset then Kp * E.S else 0) + s.accountAsked.length := by
  unfold State.commit; rw [pot_run, runC_fresh_commit E F _ _ _ hca, hcs]
  simp only [effC]
  omega

/-- The read state arrives: the request goes out, guarded by it. -/
theorem pot_onStateRead (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (reset : Bool) (st : Option Channels.ChannelState) (t : Token) (G : Token → Facts) (hrs : (G t).rs = (st != E.st))
    (hpos : 0 < E.S → ∀ x, E.st = some x → 1 ≤ x.pts) :
    pot E F id (s.onStateRead id c reset st) + 1 ≤ flagC E c + runC E G (.read t reset) + 6 + s.accountAsked.length := by
  unfold State.onStateRead State.send
  dsimp only
  cases reset
  · simp only [Bool.false_eq_true, ↓reduceIte]
    rw [pot_run]
    simp only [runC, effC, reserve, hrs, Bool.false_eq_true, ↓reduceIte, Nat.zero_add, flagC]
    cases hst : (st != E.st)
    · simp only [Bool.false_eq_true, ↓reduceIte, Nat.add_zero]
      have hz : zeroP E (.difference id ((st.map (·.pts)).getD 1) s.policy.limit) = 0 := by
        have hse : st = E.st := by simpa using hst
        unfold zeroP
        split
        · rename_i hP
          split
          · rename_i hS
            exfalso
            cases hx : st with
            | none => rw [hx] at hP; simp at hP
            | some x =>
              rw [hx] at hP; simp at hP
              have := hpos hS x (by rw [← hse, hx]); omega
          · rfl
        · rfl
      rw [hz]; omega
    · simp only [↓reduceIte]
      have : zeroP E (.difference id ((st.map (·.pts)).getD 1) s.policy.limit) ≤ Lc := by
        unfold zeroP; split
        · exact ite_zero_le _ _
        · exact Nat.zero_le _
      omega
  · simp only [↓reduceIte]
    rw [pot_run]
    simp only [runC, effC, reserve, zeroP, hrs, ↓reduceIte, flagC]
    cases (st != E.st) <;> simp <;> omega

theorem pot_next_idle (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hi : c.running = none) (hreach : c.reachable = true) (hw : c.watchers = 0) (hrs : (F s.token).rs = false) :
    pot E F id (s.next id c) ≤ flagC E c + Lb E + s.accountAsked.length := by
  have h1 := pot_next E F s id c hreach hw hrs
  have h2 := behC_le E c
  rw [locC_idle E F c hi] at h1
  omega

theorem Lb_mem (E : Env) : Lb E ≤ if E.mem then Lc else 0 := by
  unfold Lb; cases E.mem <;> simp <;> exact ite_zero_le _ _

theorem z_ge_L (E : Env) : Lc ≤ E.z := by simp only [Env.z, Qc, Rc, Lc]; omega

/-- A difference that does not move the stored pts: the channel left behind is what the answer's extra paid. -/
theorem Lb_unmoved (E : Env) (basis : Option Channels.ChannelState) (hb : basis = E.st) (P pts : Nat) (final : Bool)
    (hP : P = (basis.map (·.pts)).getD 1) (hle : ¬ (basis.map (·.pts)).getD 0 < pts) :
    Lb E ≤ if final then (if pts < E.S then Lc else 0) else (if pts ≤ P then Lc else 0) + (if E.S = 0 then Qc else 0) := by
  have hst : E.stPts = (basis.map (·.pts)).getD 0 := by rw [hb]; rfl
  cases final
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have : pts ≤ P := by
      cases hb' : basis with
      | none => rw [hb'] at hle hP; simp at hle hP; omega
      | some x => rw [hb'] at hle hP; simp at hle hP; omega
    simp only [this, ↓reduceIte]; have := Lb_le E; omega
  · simp only [↓reduceIte]
    split
    · exact Lb_le E
    · unfold Lb; rw [hst]; simp; omega

/-- The answer to the running request: its write, a retry, the channel excluded, or nothing to write. -/
theorem pot_onAnswer (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (req : Request) (basis : Option Channels.ChannelState) (f : Nat) (a : Answer Unit)
    (hreach : c.reachable = true) (hw : c.watchers = 0) (hrs : (F s.token).rs = false) (hca : (F s.token).ca = false)
    (hcs : ∀ p, Effect.commit s.token p ∈ (s.onAnswer id c req basis f a).effects → (F s.token).cs = (p.guard != E.st))
    (hreq : ReqOk id req basis) :
    pot E F id (s.onAnswer id c req basis f a) + 1 ≤
      flagC E c + reserve E req + (if basis != E.st then E.z else 0) + 3 + chAnsExtra E req a + s.accountAsked.length := by
  have hz := z_ge_L E
  have hL := Lb_le E
  have hLm := Lb_mem E
  -- nothing to write: the next work
  have hnext : ∀ (c' : Channel Unit), c'.running = none → c'.reachable = true → c'.watchers = 0 →
      flagC E c' = flagC E c → pot E F id (s.next id c') ≤ flagC E c + Lb E + s.accountAsked.length := by
    intro c' h1 h2 h3 hf
    have := pot_next_idle E F s id c' h1 h2 h3 hrs
    rw [hf] at this; exact this
  -- the retry, or a view poll no view watches dropped
  have hretry : ∀ (c' : Channel Unit), c'.running = none → c'.reachable = true → c'.watchers = 0 →
      flagC E c' = flagC E c →
      pot E F id (if (c'.viewOnly && c'.watchers == 0) = true then s.next id { c' with viewOnly := false }
        else s.retry id c' req basis (f + 1)) + 1 ≤
        flagC E c + reserve E req + (if basis != E.st then E.z else 0) + 3 + retryX E req + s.accountAsked.length := by
    intro c' h1 h2 h3 hf
    split
    · refine Nat.le_trans (Nat.add_le_add_right (hnext { c' with viewOnly := false } h1 h2 h3 hf) 1) ?_
      have := Lb_le E
      simp only [retryX, Tc, Lc] at *
      omega
    · unfold State.retry; rw [pot_run, hf]
      simp only [runC, effC, retryX]
      omega
  cases req with
  | difference ch P lim =>
    have hP : P = (basis.map (·.pts)).getD 1 := hreq.2
    cases a with
    | difference pts final timeout msgs upd content =>
      simp only [State.onAnswer] at hcs ⊢
      split
      · rename_i hlt
        rw [if_pos hlt] at hcs
        rw [pot_commit E F s id _ _ _ hca (hcs _ (by simp [State.commit, State.run]))]
        simp only [flagC, differencePlan, chAnsExtra, reserve, finalAfter]
        cases final <;> by_cases hps : pts < E.S <;> simp [hps] <;> omega
      · rename_i hle
        refine Nat.le_trans (Nat.add_le_add_right (hnext _ rfl (by exact hreach) (by exact hw) (by simp [flagC])) 1) ?_
        simp only [chAnsExtra, reserve]
        cases hb : (basis != E.st)
        · have := Lb_unmoved E basis (by simpa using hb) P pts final hP (by simpa using hle)
          simp only [Bool.false_eq_true, ↓reduceIte]; omega
        · simp only [↓reduceIte]; omega
    | tooLong dp top timeout msgs content =>
      cases dp with
      | some pts =>
        simp only [State.onAnswer] at hcs ⊢
        rw [pot_commit E F s id _ _ _ hca (hcs _ (by simp [State.commit, State.run]))]
        simp only [flagC, tooLongPlan, chAnsExtra, reserve, finalAfter]
        by_cases hps : pts < E.S <;> simp [hps] <;> omega
      | none =>
        simp only [State.onAnswer]
        exact hretry { c with running := none } rfl (by exact hreach) (by exact hw) (by simp [flagC])
    | dialog dp top msgs content =>
      cases dp <;> simp only [State.onAnswer] <;> exact hretry { c with running := none } rfl (by exact hreach) (by exact hw) (by simp [flagC])
    | unavailable =>
      simp only [State.onAnswer, State.exclude]
      refine Nat.le_trans (Nat.add_le_add_right (hnext _ rfl (by exact hreach) (by exact hw) (by simp [flagC])) 1) ?_
      simp only [chAnsExtra, reserve]
      omega
    | failed e =>
      simp only [State.onAnswer]
      exact hretry { c with running := none } rfl (by exact hreach) (by exact hw) (by simp [flagC])
  | dialog ch =>
    cases a with
    | difference pts final timeout msgs upd content =>
      simp only [State.onAnswer]
      exact hretry { c with running := none } rfl (by exact hreach) (by exact hw) (by simp [flagC])
    | tooLong dp top timeout msgs content =>
      cases dp <;> simp only [State.onAnswer] <;> exact hretry { c with running := none } rfl (by exact hreach) (by exact hw) (by simp [flagC])
    | dialog dp top msgs content =>
      cases dp with
      | some pts =>
        simp only [State.onAnswer] at hcs ⊢
        rw [pot_commit E F s id _ _ _ hca (hcs _ (by simp [State.commit, State.run]))]
        simp only [flagC, resetPlan, chAnsExtra, reserve, finalAfter]
        by_cases hps : pts < E.S <;> simp [hps] <;> omega
      | none =>
        simp only [State.onAnswer, State.exclude]
        refine Nat.le_trans (Nat.add_le_add_right (hnext _ rfl (by exact hreach) (by exact hw) (by simp [flagC])) 1) ?_
        simp only [chAnsExtra, reserve]
        omega
    | unavailable =>
      simp only [State.onAnswer, State.exclude]
      refine Nat.le_trans (Nat.add_le_add_right (hnext _ rfl (by exact hreach) (by exact hw) (by simp [flagC])) 1) ?_
      simp only [chAnsExtra, reserve]
      omega
    | failed e =>
      simp only [State.onAnswer]
      exact hretry { c with running := none } rfl (by exact hreach) (by exact hw) (by simp [flagC])

/-- An applied reset settles the context, then the channel's next work. -/
theorem pot_settle_next (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hreach : c.reachable = true) (hw : c.watchers = 0) (hrs : (F s.token).rs = false) :
    pot E F id (((s.set id c).settle id).andThen fun s => s.next id c) +
        (if c.running.isNone && hasFlag c then 1 else 0) ≤ locC E F c + s.accountAsked.length := by
  have hn := (settle_channels (s.set id c) id).2
  have htok : ((s.set id c).settle id).state.token = s.token := by
    show (⟨_⟩ : Token) = ⟨_⟩; rw [hn]; rfl
  have h1 := pot_next E F ((s.set id c).settle id).state id c hreach hw (by rw [htok]; exact hrs)
  have h2 := pot_settle E F s id c
  unfold pot at h1 h2 ⊢
  simp only [Stepped.andThen, Array.toList_append, List.map_append, List.sum_append] at h1 h2 ⊢
  have hg : ((s.set id c).settle id).state.get id = c := by
    unfold State.get; rw [(settle_channels (s.set id c) id).1]; exact (get_set (s := s) id c id).trans (by simp)
  rw [hg] at h2
  omega

def _root_.SyncCore.Channels.CommitResult.applied? : CommitResult → Bool
  | .applied => true
  | .rejected _ => false

/-- `next` on an entry whose run has just ended: its wants, or its being behind and one. -/
theorem pot_next_ended (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hi : c.running = none) (hreach : c.reachable = true) (hw : c.watchers = 0) (hrs : (F s.token).rs = false) :
    pot E F id (s.next id c) + 1 ≤ flagC E c + (if hasFlag c then 0 else Lb E + 1) + s.accountAsked.length := by
  have h1 := pot_next E F s id c hreach hw hrs
  rw [locC_idle E F c hi] at h1
  cases hf : hasFlag c
  · have := behC_le E c
    simp only [hi, hf, Option.isNone_none, Bool.and_false, Bool.false_eq_true, ↓reduceIte] at h1 ⊢
    omega
  · rw [behC_flag E c hf] at h1
    simp only [hi, hf, Option.isNone_none, Bool.and_self, ↓reduceIte] at h1 ⊢
    omega

theorem Lb_cond (E : Env) : Lb E ≤ if decide (E.stPts < E.S) then Lc else 0 := by
  unfold Lb; cases E.mem <;> simp

/-- The running commit's result: the stored state it wrote, and the next work; or the rejection's re-poll or
re-reset. -/
theorem pot_onCommitted (E : Env) (F G : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (t : Token) (planned : Channels.ChannelState) (after : Channels.After) (result : CommitResult)
    (hreach : c.reachable = true) (hw : c.watchers = 0) (hrs : (F s.token).rs = false)
    (hca : (G t).ca = result.applied?) (hcs : (G t).cs = !result.applied?) :
    pot E F id (s.onCommitted id c planned after result) + 1 ≤
      flagC E c + runC E G (.commit t planned after) + 1 + s.accountAsked.length := by
  have hz := z_ge_L E
  have hLc := Lb_cond E
  have hLL := Lb_le E
  have hS : ∀ c', c'.running = none → c'.reachable = true → c'.watchers = 0 →
      pot E F id (s.next id c') + 1 ≤ flagC E c' + (if hasFlag c' then 0 else Lb E + 1) + s.accountAsked.length :=
    fun c' h1 h2 h3 => pot_next_ended E F s id c' h1 h2 h3 hrs
  unfold State.onCommitted
  dsimp only
  cases result with
  | applied =>
    simp only [CommitResult.applied?] at hca hcs
    cases after with
    | push poll =>
      have h := hS { c with running := none, stored := some planned, wantPoll := c.wantPoll || poll } rfl
        (by exact hreach) (by exact hw)
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag] at h ⊢
      cases poll <;> cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;>
        simp_all <;> omega
    | difference again =>
      have h := hS { c with running := none, stored := some planned, wantPoll := c.wantPoll || again } rfl
        (by exact hreach) (by exact hw)
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag] at h ⊢
      cases again <;> cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;>
        simp_all <;> omega
    | tooLong =>
      have h := hS { c with running := none, stored := some planned } rfl (by exact hreach) (by exact hw)
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag] at h ⊢
      cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;> simp_all <;> omega
    | reset =>
      have h := pot_settle_next E F s id { c with running := none, stored := some planned } (by exact hreach)
        (by exact hw) hrs
      rw [locC_idle E F _ rfl] at h
      have hb := behC_le E { c with running := none, stored := some planned }
      have hbf := behC_flag E { c with running := none, stored := some planned }
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag, Option.isNone_none, Bool.true_and] at h hbf ⊢
      have hLb := Lb_cond E
      cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;> simp_all <;> omega
  | rejected found =>
    simp only [CommitResult.applied?] at hca hcs
    cases after with
    | reset =>
      have h := hS { c with running := none, stored := found, wantReset := true } rfl (by exact hreach) (by exact hw)
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag] at h ⊢
      simp only [Env.z] at hz h ⊢
      cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;> simp_all <;> omega
    | push poll =>
      have h := hS { c with running := none, stored := found, wantPoll := true } rfl (by exact hreach) (by exact hw)
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag] at h ⊢
      simp only [Env.z] at hz h ⊢
      cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;> simp_all <;> omega
    | difference again =>
      have h := hS { c with running := none, stored := found, wantPoll := true } rfl (by exact hreach) (by exact hw)
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag] at h ⊢
      simp only [Env.z] at hz h ⊢
      cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;> simp_all <;> omega
    | tooLong =>
      have h := hS { c with running := none, stored := found, wantPoll := true } rfl (by exact hreach) (by exact hw)
      simp only [runC, hca, hcs, finalAfter, flagC, hasFlag] at h ⊢
      simp only [Env.z] at hz h ⊢
      cases hp : c.wantPoll <;> cases hr : c.wantReset <;> cases hh : c.held.isEmpty <;> simp_all <;> omega

/-- A wanted poll on an idle channel that wants nothing else: the read goes out. -/
theorem pot_next_poll (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hi : c.running = none) (hx : c.excluded = false) (hreach : c.reachable = true) (hp : c.wantPoll = true)
    (hr : c.wantReset = false) (hh : c.held.isEmpty = true) (hrs : (F s.token).rs = false) :
    pot E F id (s.next id c) + 3 ≤ flagC E c + s.accountAsked.length := by
  unfold State.next
  simp only [Channel.idle, hi, Option.isNone_none, Bool.not_true, Bool.false_eq_true, ↓reduceIte, hx, hr, hh,
    Bool.not_true]
  exact pot_pollOrWait_poll E F s id c hp hreach hx hrs

/-- A timer fires: a retry's request goes out; a view poll is wanted. -/
theorem pot_onTimerFired (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (t : Token) (hc : s.get id = c) (hreach : c.reachable = true) (hw : c.watchers = 0)
    (hrs : (F s.token).rs = false) :
    pot E F id (s.onTimerFired id c t) + 1 ≤ locC E F c + (Tc + 1) + s.accountAsked.length := by
  have hnone : pot E F id (Stepped.none s) = locC E F c + s.accountAsked.length := by
    simp [pot, Stepped.none, hc]
  unfold State.onTimerFired
  split
  · rename_i token req basis f hrun
    split
    · split
      · refine Nat.le_trans (pot_next_ended E F s id { c with running := none, viewOnly := false } rfl hreach hw hrs) ?_
        have := Lb_le E
        have hf : flagC E { c with running := none, viewOnly := false } = flagC E c := by simp [flagC]
        rw [hf]
        simp only [locC, entC, behC, Channel.idle, hrun, Option.isNone_some, Bool.false_and, Bool.and_false,
          Bool.false_eq_true, ↓reduceIte, Option.map_some, Option.getD_some]
        simp only [Tc, Lc] at *
        split <;> omega
      · unfold State.send; rw [pot_run]
        simp only [locC, entC, behC, Channel.idle, hrun, Option.isNone_some, Bool.false_and, Bool.and_false,
          Bool.false_eq_true, ↓reduceIte, Option.map_some, Option.getD_some, runC, effC, Tc]
        omega
    · rw [hnone]; simp only [Tc]; omega
  · split
    · dsimp only
      split
      · have h := pot_next E F s id { c with viewTimer := none, viewWant := true } hreach hw hrs
        rw [locC_congr E F (c := c) (c' := { c with viewTimer := none, viewWant := true }) rfl rfl rfl rfl] at h
        refine Nat.le_trans (Nat.add_le_add_right (Nat.le_trans (Nat.le_add_right _ _) h) 1) ?_
        simp only [Tc]; omega
      · rw [pot_set]
        simp only [locC, entC, flagC, behC, Channel.idle]
        simp only [Qc, Tc]
        split <;> simp_all <;> omega
    · rw [hnone]; simp only [Tc]; omega

/-- A pushed update: held while the channel runs, sequenced now otherwise. -/
theorem pot_onPushed (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (st : Option Channels.ChannelState)
    (recs : Array (UpdateRecord Unit)) (src : Unit) (hw : (s.get id).watchers = 0) (hrs : (F s.token).rs = false) :
    pot E F id (s.onPushed (.updates id st true recs) src) + 1 ≤ locC E F (s.get id) + pushC E + s.accountAsked.length := by
  unfold State.onPushed
  simp only [ChannelGroup.channel]
  have hz := z_ge_L E
  have key : ∀ c' : Channel Unit, c'.reachable = true → c'.watchers = 0 → c'.running = (s.get id).running →
      flagC E c' ≤ flagC E (s.get id) + Qc + Hh + E.z →
      pot E F id (s.next id c') + 1 ≤ locC E F (s.get id) + pushC E + s.accountAsked.length := by
    intro c' h1 h2 h3 h4
    have h := pot_next E F s id c' h1 h2 hrs
    have hb := behC_le E c'
    have hL := Lb_le E
    have hloc : locC E F c' ≤ flagC E c' + ((s.get id).running.map (runC E F)).getD 0 + behC E c' := by
      simp [locC, entC, h3]
    have hold : flagC E (s.get id) + ((s.get id).running.map (runC E F)).getD 0 ≤ locC E F (s.get id) := by
      simp [locC, entC]
    simp only [pushC] at *
    split at h <;> omega
  have fb : ∀ c' : Channel Unit, flagC E c' ≤ Qc + (if c'.wantReset then Rc + Kp * E.S else 0) + (Hh + E.z) := by
    intro c'; unfold flagC; have := ite_zero_le (c'.wantPoll = true) Qc
    have : (if c'.held.isEmpty = true then 0 else Hh + E.z) ≤ Hh + E.z := by split <;> omega
    omega
  have fr : (if (s.get id).wantReset then Rc + Kp * E.S else 0) ≤ flagC E (s.get id) := by unfold flagC; omega
  by_cases hx : (s.get id).excluded = true
  · simp only [hx, ↓reduceIte]
    refine key _ rfl ?_ rfl ?_
    · exact hw
    · refine Nat.le_trans (fb _) ?_
      simp only; omega
  · simp only [hx, Bool.false_eq_true, ↓reduceIte]
    refine key _ rfl ?_ rfl ?_
    · exact hw
    · refine Nat.le_trans (fb _) ?_
      simp only; omega

/-- A chat opened on an idle channel that is behind: its poll. -/
theorem pot_onOpened (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) (c : Channel Unit)
    (hc : s.get id = c) (hi : c.running = none) (hreach : c.reachable = true) (hp : c.wantPoll = false)
    (hr : c.wantReset = false) (hh : c.held.isEmpty = true) (hb : behC E c = Lc) (hrs : (F s.token).rs = false) :
    pot E F id (s.onOpened id) + 1 ≤ locC E F c + s.accountAsked.length := by
  unfold State.onOpened
  rw [hc]
  have h := pot_next_poll E F s id { c with excluded := false, wantPoll := true } hi rfl hreach rfl hr hh hrs
  rw [locC_idle E F c hi, hb]
  simp only [flagC, hr, hh, ↓reduceIte, Bool.false_eq_true] at h ⊢
  simp only [hp, Bool.false_eq_true, ↓reduceIte] 
  simp only [Qc, Lc] at h ⊢
  omega

/-- A view stops watching: nothing the measure counts changes. -/
theorem pot_onUnwatched (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) :
    pot E F id (s.onUnwatched id) = locC E F (s.get id) + s.accountAsked.length := by
  unfold State.onUnwatched
  rw [pot_set]
  simp only [locC, entC, flagC, behC, Channel.idle]; rfl

/-! ### A channel's step touches its own entry only -/

/-- The channel an effect's cost reads, if any. -/
def effFor : Effect Unit → Option ChannelId
  | .send _ req => some req.channel
  | .commit _ p => some p.channel
  | _ => none

theorem effC_indep {e : Effect Unit} (h : effFor e = none) (E E' : Env) : effC E e = effC E' e := by
  cases e <;> simp_all [effFor, effC]

/-- `r` changes no entry but `id`'s, and its effects whose cost reads a channel are `id`'s. -/
def Local (s : State Unit) (id : ChannelId) (r : Stepped Unit) : Prop :=
  r.state.channels.filter (·.1 != id) = s.channels.filter (·.1 != id) ∧
    ∀ e ∈ r.effects, ∀ n, effFor e = some n → n = id

theorem local_none (s : State Unit) (id : ChannelId) : Local s id (Stepped.none s) :=
  ⟨rfl, fun e he => by simp [Stepped.none] at he⟩

theorem filter_set' (l : List (ChannelId × Channel Unit)) (id : ChannelId) (c : Channel Unit) :
    ((id, c) :: l.filter (·.1 != id)).filter (·.1 != id) = l.filter (·.1 != id) := by
  simp [List.filter_cons, List.filter_filter]

theorem local_set (s : State Unit) (id : ChannelId) (c : Channel Unit) (n : Nat) :
    Local s id (Stepped.none (({ s with nextToken := n } : State Unit).set id c)) :=
  ⟨filter_set' _ _ _, fun e he => by simp [Stepped.none] at he⟩

theorem local_set' (s : State Unit) (id : ChannelId) (c : Channel Unit) : Local s id (Stepped.none (s.set id c)) :=
  local_set s id c s.nextToken

theorem local_run (s : State Unit) (id : ChannelId) (c : Channel Unit) (running : Token → Running)
    (effect : Token → Effect Unit) (h : ∀ n, effFor (effect s.token) = some n → n = id) :
    Local s id (s.run id c running effect) :=
  ⟨filter_set' _ _ _, fun e he n hn => by simp [State.run] at he; subst he; exact h n hn⟩

theorem local_andThen {s : State Unit} {id : ChannelId} {r : Stepped Unit} {next : State Unit → Stepped Unit}
    (h1 : Local s id r) (h2 : Local r.state id (next r.state)) : Local s id (r.andThen next) := by
  refine ⟨h2.1.trans h1.1, fun e he n hn => ?_⟩
  simp only [Stepped.andThen, Array.mem_append] at he
  rcases he with he | he
  · exact h1.2 e he n hn
  · exact h2.2 e he n hn

theorem local_settle (s : State Unit) (id : ChannelId) : Local s id (s.settle id) := by
  unfold State.settle; split
  · refine ⟨rfl, fun e he n hn => ?_⟩
    dsimp only at he
    split at he <;> simp_all [effFor]
  · exact local_none s id

theorem local_settle_set (s : State Unit) (id : ChannelId) (c : Channel Unit) : Local s id ((s.set id c).settle id) :=
  let h := local_settle (s.set id c) id
  ⟨h.1.trans (filter_set' _ _ _), h.2⟩

theorem local_viewTimer (s : State Unit) (id : ChannelId) (c : Channel Unit) (m : Nat) :
    Local s id (s.viewTimer id c m) := by
  unfold State.viewTimer; split
  · exact ⟨filter_set' _ _ _, fun e he n hn => by simp at he; subst he; simp [effFor] at hn⟩
  · exact local_set' s id c

theorem local_poll (s : State Unit) (id : ChannelId) (c : Channel Unit) : Local s id (s.poll id c) :=
  local_run _ _ _ _ _ (fun n h => by simp [effFor] at h)

theorem local_reset (s : State Unit) (id : ChannelId) (c : Channel Unit) : Local s id (s.reset id c) :=
  local_run _ _ _ _ _ (fun n h => by simp [effFor] at h)

theorem local_send (s : State Unit) (id : ChannelId) (c : Channel Unit) (req : Request) (b : Option Channels.ChannelState)
    (f : Nat) (hr : req.channel = id) : Local s id (s.send id c req b f) :=
  local_run _ _ _ _ _ (fun n h => by simp [effFor] at h; rw [← h, hr])

theorem local_retry (s : State Unit) (id : ChannelId) (c : Channel Unit) (req : Request) (b : Option Channels.ChannelState)
    (f : Nat) : Local s id (s.retry id c req b f) :=
  local_run _ _ _ _ _ (fun n h => by simp [effFor] at h)

theorem local_commit (s : State Unit) (id : ChannelId) (c : Channel Unit) (p : WritePlan Unit) (a : Channels.After)
    (hp : p.channel = id) : Local s id (s.commit id c p a) :=
  local_run _ _ _ _ _ (fun n h => by simp [effFor] at h; rw [← h, hp])

theorem local_pollOrWait (s : State Unit) (id : ChannelId) (c : Channel Unit) : Local s id (s.pollOrWait id c) := by
  unfold State.pollOrWait; split
  · exact local_poll ..
  · exact local_viewTimer ..

theorem local_sequenceHeld (s : State Unit) (id : ChannelId) (c : Channel Unit) : Local s id (s.sequenceHeld id c) := by
  unfold State.sequenceHeld; split
  · exact local_pollOrWait ..
  · dsimp only; split
    · exact local_pollOrWait ..
    · exact local_commit _ _ _ _ _ rfl

theorem local_next (s : State Unit) (id : ChannelId) (c : Channel Unit) : Local s id (s.next id c) := by
  unfold State.next
  split
  · exact local_set' ..
  split
  · exact local_settle_set ..
  split
  · exact local_reset ..
  split
  · exact local_sequenceHeld ..
  · exact local_pollOrWait ..

theorem local_onStateRead (s : State Unit) (id : ChannelId) (c : Channel Unit) (reset : Bool)
    (st : Option Channels.ChannelState) : Local s id (s.onStateRead id c reset st) := by
  unfold State.onStateRead; dsimp only; split
  · exact local_send _ _ _ _ _ _ rfl
  · exact local_send _ _ _ _ _ _ rfl

theorem local_onAnswer (s : State Unit) (id : ChannelId) (c : Channel Unit) (req : Request)
    (b : Option Channels.ChannelState) (f : Nat) (a : Answer Unit) : Local s id (s.onAnswer id c req b f a) := by
  unfold State.onAnswer State.exclude; dsimp only; split
  · split
    · exact local_commit _ _ _ _ _ rfl
    · exact local_next ..
  · exact local_commit _ _ _ _ _ rfl
  · exact local_commit _ _ _ _ _ rfl
  · exact local_next ..
  · exact local_next ..
  · split
    · exact local_next ..
    · exact local_retry ..

theorem local_onCommitted (s : State Unit) (id : ChannelId) (c : Channel Unit) (pl : Channels.ChannelState)
    (a : Channels.After) (res : CommitResult) : Local s id (s.onCommitted id c pl a res) := by
  unfold State.onCommitted; dsimp only; split
  any_goals exact local_next ..
  exact local_andThen (local_settle_set ..) (local_next ..)

theorem local_onTimerFired (s : State Unit) (id : ChannelId) (c : Channel Unit) (t : Token)
    (hr : ∀ token req b f, c.running = some (.retry token req b f) → req.channel = id) :
    Local s id (s.onTimerFired id c t) := by
  unfold State.onTimerFired; split
  · rename_i token req b f hrun
    split
    · split
      · exact local_next ..
      · exact local_send _ _ _ _ _ _ (hr _ _ _ _ hrun)
    · exact local_none ..
  · split
    · dsimp only; split
      · exact local_next ..
      · exact local_set' ..
    · exact local_none ..

theorem local_onPushed (s : State Unit) (g : ChannelGroup Unit) (src : Unit) :
    Local s g.channel (s.onPushed g src) := by
  unfold State.onPushed; cases g <;> exact local_next ..

theorem local_onOpened (s : State Unit) (id : ChannelId) : Local s id (s.onOpened id) := local_next ..

theorem local_onUnwatched (s : State Unit) (id : ChannelId) : Local s id (s.onUnwatched id) := local_set' ..

end Proofs
