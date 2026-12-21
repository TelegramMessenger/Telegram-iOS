import SyncCore.Sched.Step

/-!
The scheduler's safety, proved once for every domain (spec §7.2, layer S; the one machine's phase A, Task 11). Over any
key and want types and any `Spec`: a step starts no job of a held class (`sched_held_sends_nothing`; every send is
`start`'s, of a ready want: `apply_noSend`, `startAll_sends_unheld`).
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] (spec : Spec K W)

/-! ### Where sends come from: only `start`, and only ready wants -/

def Effect.isSend : Effect K W → Bool
  | .send .. => true
  | _ => false

theorem pick_mem (o : Order) : ∀ {l : List (Queued K W)} {q : Queued K W}, pick spec o l = some q → q ∈ l
  | [], _, h => by simp [pick] at h
  | x :: rest, q, h => by
    unfold pick at h
    split at h
    · cases h; exact List.mem_cons_self
    · rename_i b hb
      have hbm : b ∈ rest := pick_mem o hb
      split at h <;> (try split at h) <;> cases h <;> first | exact List.mem_cons_self | exact List.mem_cons_of_mem _ hbm

theorem nextWant_ready {s : State K W} {q : Queued K W} (h : s.nextWant spec = some q) : s.ready spec q = true := by
  unfold State.nextWant at h
  simp only at h
  revert h
  generalize hr : s.queue.filter (s.ready spec) = ready
  intro h
  cases ready with
  | nil => simp at h
  | cons x xs =>
    have hm : q ∈ x :: xs := pick_mem spec _ h
    rw [← hr] at hm
    exact (List.mem_filter.mp hm).2

/-- A send `started` emits is of the started want. -/
theorem started_sends {s : State K W} {q : Queued K W} {e : Effect K W} (he : e ∈ (s.started spec q).effects.toList)
    {t : Token} {k : K} {w : W} {o : List (Queued K W)} (hs : e = .send t k w o) : k = q.key ∧ w = q.want := by
  subst hs
  simp only [State.started, Array.toList_append, List.mem_append] at he
  rcases he with he | he
  · simp at he
    first | exact ⟨he.2.1, he.2.2.1⟩ | exact ⟨he.2.1.symm, he.2.2.1.symm⟩
  · cases hl : (policyOf spec q).lease <;> simp [hl] at he

theorem started_held (s : State K W) (q : Queued K W) : (s.started spec q).state.held = s.held := rfl

theorem startAll_held : ∀ (n : Nat) (s : State K W), (s.startAll spec n).state.held = s.held
  | 0, s => rfl
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i q hq
      simp only [Stepped.andThen]
      rw [startAll_held n]; rfl
    · rfl

theorem start_held (s : State K W) : (s.start spec).state.held = s.held := startAll_held spec _ s

/-- Every send `start` emits is of a want whose class `s` does not hold. -/
theorem startAll_sends_unheld : ∀ (n : Nat) (s : State K W) (e : Effect K W), e ∈ (s.startAll spec n).effects.toList →
    ∀ t k w o, e = .send t k w o → s.isHeld (spec.policy k w).cls = false
  | 0, s, e, he, _, _, _, _, _ => by simp [State.startAll, Stepped.none] at he
  | n + 1, s, e, he, t, k, w, o, hs => by
    unfold State.startAll at he
    split at he
    · rename_i q hq
      simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
      rcases he with he | he
      · obtain ⟨hk, hw⟩ := started_sends spec he hs
        have hr := nextWant_ready spec hq
        simp only [State.ready, Bool.and_eq_true, Bool.not_eq_true'] at hr
        subst hk; subst hw
        exact hr.1.1.2
      · have := startAll_sends_unheld n _ e he t k w o hs
        simpa only [State.isHeld, started_held] using this
    · simp [Stepped.none] at he

/-! ### `apply` sends nothing: every send is `start`'s -/

def Stepped.noSend (st : Stepped K W) : Prop := ∀ e ∈ st.effects.toList, e.isSend = false

theorem noSend_none (s : State K W) : (Stepped.none s).noSend := by intro e he; simp [Stepped.none] at he

theorem noSend_andThen {x : Stepped K W} {f : State K W → Stepped K W} (hx : x.noSend) (hf : ∀ s, (f s).noSend) :
    (x.andThen f).noSend := by
  intro e he
  simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
  rcases he with he | he
  · exact hx e he
  · exact hf _ e he

theorem noSend_of (s : State K W) (effects : Array (Effect K W)) (h : ∀ e ∈ effects.toList, e.isSend = false) :
    ({ state := s, effects } : Stepped K W).noSend := h

macro "no_send" : tactic => `(tactic| (apply noSend_of; intro e he; simp at he; rcases he with he | he <;> subst he <;> rfl))

theorem enqueue_noSend (s : State K W) (k : K) (w : W) : (s.enqueue spec k w).noSend := by
  dsimp only [State.enqueue]
  split
  · apply noSend_of; intro e he; simp at he; subst he; rfl
  · exact noSend_none _

theorem onWant_noSend (s : State K W) (k : K) (w : W) : (s.onWant spec k w).noSend := by
  dsimp only [State.onWant]
  split
  · exact noSend_none _
  · split
    · apply noSend_andThen
      · apply noSend_of; intro e he; simp at he; subst he; rfl
      · intro s'; exact enqueue_noSend spec _ _ _
    · exact enqueue_noSend spec _ _ _

theorem onUnwant_noSend (s : State K W) (k : K) : (s.onUnwant spec k).noSend := by
  dsimp only [State.onUnwant]
  split
  · split
    · exact noSend_none _
    · exact noSend_none _
    · apply noSend_of; intro e he; simp at he; subst he; rfl
  · exact noSend_none _

theorem finish_noSend (s : State K W) (r : Running K W) (o : Outcome W) : (s.finish spec r o).noSend := by
  dsimp only [State.finish]
  cases hc : (runningPolicy spec r).cooldown <;> simp only [hc]
  · apply noSend_of; intro e he; simp at he; subst he; rfl
  · no_send

theorem backOff_noSend (s : State K W) (r : Running K W) : (s.backOff spec r).noSend := by
  unfold State.backOff
  apply noSend_of; intro e he; simp at he; subst he; rfl

theorem onOutcome_noSend (s : State K W) (r : Running K W) (o : Outcome W) : (s.onOutcome spec r o).noSend := by
  cases o <;> simp only [State.onOutcome]
  · apply noSend_of; intro e he; simp [State.advance] at he; subst he; rfl
  · apply noSend_of; intro e he; simp [State.advance] at he; subst he; rfl
  · exact finish_noSend spec _ _ _
  · simp only [State.again]; exact noSend_none _
  · exact backOff_noSend spec _ _
  · unfold State.onDefinite
    split
    · exact finish_noSend spec _ _ _
    · exact finish_noSend spec _ _ _
    · exact backOff_noSend spec _ _
    · no_send

theorem onAnswered_noSend (s : State K W) (t : Token) (stage : Stage) (o : Outcome W) :
    (s.onAnswered spec t stage o).noSend := by
  dsimp only [State.onAnswered]
  split
  · split
    · exact onOutcome_noSend spec _ _ _
    · exact noSend_none _
  · exact noSend_none _

theorem onTimerFired_noSend (s : State K W) (t : Token) : (s.onTimerFired spec t).noSend := by
  dsimp only [State.onTimerFired]
  split
  · exact noSend_none _
  · split
    · apply noSend_of; intro e he; simp at he; subst he; rfl
    · split
      · exact noSend_none _
      · exact noSend_none _

theorem onDropSlot_noSend (s : State K W) (k : K) : (s.onDropSlot spec k).noSend := by
  dsimp only [State.onDropSlot]
  split
  · split
    · exact noSend_none _
    · exact noSend_none _
    · apply noSend_of; intro e he; simp at he; subst he; rfl
  · exact noSend_none _

theorem apply_noSend (s : State K W) (i : Input K W) : (s.apply spec i).noSend := by
  cases i <;> simp only [State.apply]
  · exact onWant_noSend spec _ _ _
  · exact onUnwant_noSend spec _ _
  · exact onAnswered_noSend spec _ _ _ _
  · exact onTimerFired_noSend spec _ _
  · unfold State.onHold; split <;> exact noSend_none _
  · apply noSend_of; intro e he; simp [State.onTimer] at he; subst he; rfl
  · exact noSend_none _
  · exact onDropSlot_noSend spec _ _
  · exact noSend_none _

theorem applyAll_noSend : ∀ (inputs : List (Input K W)) (x : Stepped K W), x.noSend →
    (inputs.foldl (fun acc i => acc.andThen (·.apply spec i)) x).noSend
  | [], _, h => h
  | i :: rest, x, h => applyAll_noSend rest _ (noSend_andThen h fun s => apply_noSend spec s i)

/-! ### `sched_held_sends_nothing` -/

/-- After `x` (which sends nothing), `start` sends only wants whose class the final state does not hold. -/
theorem sends_unheld_after {x : Stepped K W} (hx : x.noSend) :
    ∀ e ∈ (x.andThen (State.start spec)).effects.toList, ∀ t k w o, e = .send t k w o →
      (x.andThen (State.start spec)).state.isHeld (spec.policy k w).cls = false := by
  intro e he t k w o hs
  simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he ⊢
  rcases he with he | he
  · have := hx e he; subst hs; simp [Effect.isSend] at this
  · have := startAll_sends_unheld spec _ _ e he t k w o hs
    simpa only [State.isHeld, State.start, startAll_held] using this

/-- A step starts no job of a held class (spec §7.2): every send it emits is of a want whose class the state after the
step does not hold. -/
theorem sched_held_sends_nothing (s : State K W) (i : Input K W) :
    ∀ e ∈ (s.step spec i).effects.toList, ∀ t k w o, e = .send t k w o →
      (s.step spec i).state.isHeld (spec.policy k w).cls = false :=
  sends_unheld_after spec (apply_noSend spec s i)

theorem sched_held_sends_nothing_all (s : State K W) (inputs : List (Input K W)) :
    ∀ e ∈ (s.stepAll spec inputs).effects.toList, ∀ t k w o, e = .send t k w o →
      (s.stepAll spec inputs).state.isHeld (spec.policy k w).cls = false :=
  sends_unheld_after spec (applyAll_noSend spec inputs _ (noSend_none s))

end SyncCore.Sched
