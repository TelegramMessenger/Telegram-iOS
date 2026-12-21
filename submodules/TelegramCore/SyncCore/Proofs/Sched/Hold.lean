import Proofs.Sched.Ready
import Proofs.Sched.Slots

/-!
The hold keeps every want (spec §7.2's `sched_hold_keeps_wants`; the one machine's phase A, Task 11): a hold step removes
no want, each stays queued or goes into a running job. Today's machines drop a held input and trust the host to feed it
again at the release (`Priority/Hold.lean`); the scheduler keeps it. And one job per key where the policy says so
(`sched_per_key`, the second half of `sched_slots`), given that a key's wants agree on it (`PerKeyByKey`).
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] {spec : Spec K W}

/-- A start keeps every queued want: queued still, or carried by the job it runs. -/
theorem started_keeps_want {s : State K W} {q : Queued K W} (hok : s.QueueOk) (hq : q ∈ s.queue) {x : Queued K W}
    (hx : x ∈ s.queue) : x ∈ (s.started spec q).state.queue ∨ x ∈ (startedJob spec s q).members := by
  rw [started_queue]
  split
  · exact Or.inl hx
  · by_cases hkeep : (x.key != q.key && !(startedOthers spec s q).any (·.key == x.key)) = true
    · exact Or.inl (List.mem_filter.mpr ⟨hx, hkeep⟩)
    · right
      simp only [Running.members, startedJob, List.mem_cons]
      simp only [Bool.and_eq_true, bne_iff_ne, ne_eq, Bool.not_eq_true', not_and, Decidable.not_not] at hkeep
      by_cases hk : x.key = q.key
      · left; rw [eq_of_key hok hx hq hk]
      · have hany := hkeep hk
        simp only [Bool.not_eq_false, List.any_eq_true, beq_iff_eq] at hany
        obtain ⟨o, ho, hko⟩ := hany
        have hoq : o ∈ s.queue := by simp only [startedOthers, List.mem_filter] at ho; exact ho.1.1
        right; rw [eq_of_key hok hx hoq hko.symm]; exact ho

theorem startAll_running_grows : ∀ (n : Nat) (s : State K W) {r : Running K W}, r ∈ s.running →
    r ∈ (s.startAll spec n).state.running
  | 0, _, _, h => h
  | n + 1, s, r, h => by
    unfold State.startAll
    split
    · simp only [Stepped.andThen]
      exact startAll_running_grows n _ (by rw [started_running]; exact List.mem_append_left _ h)
    · exact h

/-- A start keeps every queued want, through all its starts. -/
theorem startAll_keeps_wants : ∀ (n : Nat) (s : State K W), s.QueueOk → ∀ x ∈ s.queue,
    x ∈ (s.startAll spec n).state.queue ∨ ∃ r ∈ (s.startAll spec n).state.running, x ∈ r.members
  | 0, _, _, x, hx => Or.inl hx
  | n + 1, s, hok, x, hx => by
    unfold State.startAll
    split
    · rename_i q hq
      simp only [Stepped.andThen]
      rcases started_keeps_want hok (nextWant_mem hq).1 hx with hx' | hm
      · exact startAll_keeps_wants n _ (started_ok q hok) x hx'
      · right
        exact ⟨startedJob spec s q,
          startAll_running_grows n _ (by rw [started_running]; exact List.mem_append_right _ (List.mem_singleton_self _)),
          hm⟩
    · exact Or.inl hx

/-- A hold removes no want (spec §7.2): every want queued before a hold step is queued after it, or carried by a
running job. -/
theorem sched_hold_keeps_wants {s : State K W} (hok : s.QueueOk) (c : Class) (on : Bool) :
    ∀ x ∈ s.queue, x ∈ (s.step spec (.hold c on)).state.queue ∨
      ∃ r ∈ (s.step spec (.hold c on)).state.running, x ∈ r.members := by
  intro x hx
  simp only [State.step, Stepped.andThen, State.start]
  have happ : (s.apply spec (.hold c on)).state.queue = s.queue := by
    simp only [State.apply, State.onHold]; split <;> rfl
  exact startAll_keeps_wants _ _ (apply_ok _ hok) x (happ ▸ hx)

/-! ### One job per key where the policy says so -/

/-- A key's wants agree on whether it runs one job at a time. -/
def PerKeyByKey (spec : Spec K W) : Prop := ∀ k w w', (spec.policy k w).perKey = (spec.policy k w').perKey

/-- No two running jobs share a key where the policy is per key. -/
def State.PerKeyOk (spec : Spec K W) (s : State K W) : Prop :=
  ∀ a ∈ s.running, ∀ b ∈ s.running, a.key = b.key → (runningPolicy spec a).perKey = true → a = b

theorem perKey_sub {s s' : State K W} (h : s.PerKeyOk spec) (f : Running K W → Running K W)
    (hf : ∀ r, (f r).key = r.key ∧ (f r).want = r.want) (hs : ∀ r' ∈ s'.running, ∃ r ∈ s.running, r' = f r)
    (hinj : ∀ a ∈ s.running, ∀ b ∈ s.running, a = b → f a = f b) : s'.PerKeyOk spec := by
  intro a ha b hb hk hp
  obtain ⟨a0, ha0, rfl⟩ := hs a ha
  obtain ⟨b0, hb0, rfl⟩ := hs b hb
  have hk0 : a0.key = b0.key := by rw [← (hf a0).1, ← (hf b0).1]; exact hk
  have hp0 : (runningPolicy spec a0).perKey = true := by
    simp only [runningPolicy] at hp ⊢; rw [← (hf a0).1, ← (hf a0).2]; exact hp
  exact hinj a0 ha0 b0 hb0 (h a0 ha0 b0 hb0 hk0 hp0)

theorem perKey_same {s s' : State K W} (h : s.PerKeyOk spec) (hs : s'.running = s.running) : s'.PerKeyOk spec :=
  perKey_sub h id (fun _ => ⟨rfl, rfl⟩) (fun r hr => ⟨r, hs ▸ hr, rfl⟩) (fun _ _ _ _ he => he)

theorem perKey_filter {s s' : State K W} (h : s.PerKeyOk spec) (p : Running K W → Bool)
    (hs : s'.running = s.running.filter p) : s'.PerKeyOk spec :=
  perKey_sub h id (fun _ => ⟨rfl, rfl⟩) (fun r hr => ⟨r, (List.mem_filter.mp (hs ▸ hr)).1, rfl⟩) (fun _ _ _ _ he => he)

theorem perKey_map {s s' : State K W} (h : s.PerKeyOk spec) (f : Running K W → Running K W)
    (hf : ∀ r, (f r).key = r.key ∧ (f r).want = r.want) (hs : s'.running = s.running.map f) : s'.PerKeyOk spec :=
  perKey_sub h f hf (fun r hr => by rw [hs] at hr; obtain ⟨r0, hr0, rfl⟩ := List.mem_map.mp hr; exact ⟨r0, hr0, rfl⟩)
    (fun _ _ _ _ he => he ▸ rfl)

theorem apply_perKey {s : State K W} (h : s.PerKeyOk spec) (i : Input K W) : (s.apply spec i).state.PerKeyOk spec := by
  have hfin : ∀ (s : State K W), s.PerKeyOk spec → ∀ r o, (s.finish spec r o).state.PerKeyOk spec := fun s h r o => by
    dsimp only [State.finish]; cases (runningPolicy spec r).cooldown <;> exact perKey_filter h _ rfl
  have hback : ∀ (s : State K W), s.PerKeyOk spec → ∀ r, (s.backOff spec r).state.PerKeyOk spec := fun s h r => by
    unfold State.backOff; simp only [requeue_running, State.drop]; exact perKey_filter h _ rfl
  have hadv : ∀ (s : State K W), s.PerKeyOk spec → ∀ r st, (s.advance r st).state.PerKeyOk spec := fun s h r st =>
    perKey_map h _ (fun g => by split <;> exact ⟨rfl, rfl⟩) rfl
  have henq : ∀ (s : State K W), s.PerKeyOk spec → ∀ k w, (s.enqueue spec k w).state.PerKeyOk spec := fun s h k w => by
    unfold State.enqueue; simp only; split <;> exact perKey_same h rfl
  cases i <;> simp only [State.apply]
  · dsimp only [State.onWant]
    split
    · exact h
    · split
      · simp only [Stepped.andThen]; exact henq _ (perKey_filter h _ rfl) _ _
      · exact henq _ h _ _
  · dsimp only [State.onUnwant]
    split
    · split
      · exact perKey_same h rfl
      · exact perKey_same h rfl
      · exact perKey_filter h _ rfl
    · exact perKey_same h rfl
  · dsimp only [State.onAnswered]
    split
    · rename_i r₂ _
      split
      · cases ‹Outcome W› <;> simp only [State.onOutcome]
        · exact hadv _ h _ _
        · exact hadv _ h _ _
        · exact hfin _ h _ _
        · unfold State.again; simp only [Stepped.none]
          split <;> split <;>
            exact perKey_filter h (fun x => x.token != r₂.token) (by simp [requeue_running, State.drop])
        · exact hback _ h _
        · unfold State.onDefinite
          split
          · exact hfin _ h _ _
          · exact hfin _ h _ _
          · exact hback _ h _
          · exact perKey_filter h _ rfl
      · exact h
    · exact h
  · dsimp only [State.onTimerFired, Stepped.none]
    split
    · dsimp only; exact perKey_same h rfl
    · split
      · dsimp only; exact perKey_same h rfl
      · split
        · dsimp only; exact perKey_map h _ (fun g => by split <;> exact ⟨rfl, rfl⟩) rfl
        · exact h
  · unfold State.onHold; split <;> exact perKey_same h rfl
  · exact perKey_same h rfl
  · exact perKey_same h rfl
  · dsimp only [State.onDropSlot]
    split
    · split
      · exact perKey_same h rfl
      · exact perKey_same h rfl
      · exact perKey_filter h _ rfl
    · exact perKey_same h rfl
  · exact perKey_same h rfl

theorem started_perKey (hk : PerKeyByKey spec) {s : State K W} {q : Queued K W} (hr : s.ready spec q = true)
    (h : s.PerKeyOk spec) : (s.started spec q).state.PerKeyOk spec := by
  have hfree : (policyOf spec q).perKey = true → ∀ b ∈ s.running, b.key ≠ q.key := by
    intro hp b hb hbk
    unfold State.ready at hr
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hr
    have hbusy := hr.1.1.1.2
    simp only [hp, Bool.true_or, Bool.true_and] at hbusy
    simp only [State.busy, List.any_eq_false] at hbusy
    exact absurd (by simp [hbk]) (hbusy b hb)
  intro a ha b hb hab hp
  rw [started_running] at ha hb
  rcases List.mem_append.mp ha with ha | ha <;> rcases List.mem_append.mp hb with hb | hb
  · exact h a ha b hb hab hp
  · simp at hb; subst hb
    have hp' : (policyOf spec q).perKey = true := by
      have := hk q.key a.want q.want
      simp only [runningPolicy, startedJob] at hab hp
      simp only [policyOf]; rw [← this, ← hab]; exact hp
    exact absurd hab (hfree hp' a ha)
  · simp at ha; subst ha
    have hp' : (policyOf spec q).perKey = true := by simpa [runningPolicy, startedJob, policyOf] using hp
    exact absurd hab.symm (hfree hp' b hb)
  · simp at ha hb; rw [ha, hb]

theorem startAll_perKey (hk : PerKeyByKey spec) : ∀ (n : Nat) {s : State K W}, s.PerKeyOk spec →
    (s.startAll spec n).state.PerKeyOk spec
  | 0, _, h => h
  | n + 1, s, h => by
    unfold State.startAll
    split
    · rename_i q hq
      simp only [Stepped.andThen]
      exact startAll_perKey hk n (started_perKey hk (nextWant_mem hq).2 h)
    · exact h

theorem applyAll_perKey : ∀ (inputs : List (Input K W)) (x : Stepped K W), x.state.PerKeyOk spec →
    (inputs.foldl (fun acc i => acc.andThen (·.apply spec i)) x).state.PerKeyOk spec
  | [], _, h => h
  | i :: rest, x, h => applyAll_perKey rest _ (by simp only [Stepped.andThen]; exact apply_perKey h i)

/-- Every reachable state runs one job per key where the policy is per key (spec §7.2, `sched_slots`' second half). -/
theorem sched_per_key (hk : PerKeyByKey spec) {s : State K W} (h : Reaches spec s) : s.PerKeyOk spec := by
  induction h with
  | initial => intro a ha; simp [initial] at ha
  | step i _ ih =>
    simp only [State.step, Stepped.andThen, State.start]; exact startAll_perKey hk _ (apply_perKey ih i)
  | stepAll inputs _ ih =>
    simp only [State.stepAll, Stepped.andThen, State.start]; exact startAll_perKey hk _ (applyAll_perKey inputs _ ih)

end SyncCore.Sched
