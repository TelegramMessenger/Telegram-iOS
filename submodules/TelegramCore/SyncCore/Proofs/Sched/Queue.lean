import SyncCore.Sched.Step

/-!
The scheduler's reachable states and the first invariant the later proofs read (the one machine's phase A, Task 11):
every reachable state queues each key at most once (`queueOk_reaches`).
-/

namespace SyncCore.Sched

variable {K W : Type} [DecidableEq K] (spec : Spec K W)

/-- The states the scheduler reaches from `initial` by its steps. -/
inductive Reaches : State K W → Prop
  | initial : Reaches initial
  | step {s : State K W} (i : Input K W) : Reaches s → Reaches (s.step spec i).state
  | stepAll {s : State K W} (inputs : List (Input K W)) : Reaches s → Reaches (s.stepAll spec inputs).state

def keysOf (l : List (Queued K W)) : List K := l.map (·.key)

/-- Each key queued at most once. -/
def State.QueueOk (s : State K W) : Prop := (keysOf s.queue).Nodup

variable {spec}

theorem nodup_filter {l : List (Queued K W)} (p : Queued K W → Bool) (h : (keysOf l).Nodup) :
    (keysOf (l.filter p)).Nodup :=
  h.sublist ((List.filter_sublist).map _)

theorem keys_map_same (l : List (Queued K W)) (f : Queued K W → Queued K W) (hf : ∀ x, (f x).key = x.key) :
    keysOf (l.map f) = keysOf l := by
  simp only [keysOf, List.map_map]
  exact List.map_congr_left fun x _ => hf x

theorem not_mem_keys {l : List (Queued K W)} {k : K} (h : l.any (·.key == k) = false) : k ∉ keysOf l := by
  intro hk
  simp only [keysOf, List.mem_map] at hk
  obtain ⟨x, hx, rfl⟩ := hk
  have := List.any_eq_false.mp h x hx
  simp at this

theorem nodup_append_new {l : List (Queued K W)} {q : Queued K W} (h : (keysOf l).Nodup)
    (hq : l.any (·.key == q.key) = false) : (keysOf (l ++ [q])).Nodup := by
  simp only [keysOf, List.map_append, List.map_cons, List.map_nil]
  exact List.nodup_append.mpr ⟨h, List.nodup_cons.mpr ⟨List.not_mem_nil, List.nodup_nil⟩, fun a ha b hb => by
    simp at hb; subst hb; intro hab; subst hab; exact not_mem_keys hq ha⟩

theorem nodup_cons_new {l : List (Queued K W)} {q : Queued K W} (h : (keysOf l).Nodup)
    (hq : l.any (·.key == q.key) = false) : (keysOf (q :: l)).Nodup := by
  simp only [keysOf, List.map_cons]
  exact List.nodup_cons.mpr ⟨not_mem_keys hq, h⟩

theorem putBack_ok (queue : List (Queued K W)) (q : Queued K W) (last : Bool) (h : (keysOf queue).Nodup) :
    (keysOf (putBack spec queue q last)).Nodup := by
  unfold putBack
  split
  · rw [keys_map_same]; · exact h
    intro x; split <;> rfl
  · rename_i hn
    have hn : queue.any (·.key == q.key) = false := by simpa using hn
    split
    · exact nodup_append_new h hn
    · exact nodup_cons_new h hn

theorem foldl_putBack_ok (members : List (Queued K W)) (last : Bool) :
    ∀ (queue : List (Queued K W)), (keysOf queue).Nodup →
      (keysOf (members.foldl (fun queue q => putBack spec queue q last) queue)).Nodup := by
  induction members with
  | nil => intro queue h; exact h
  | cons m rest ih => intro queue h; exact ih _ (putBack_ok queue m last h)

theorem requeue_ok {s : State K W} (r : Running K W) (h : s.QueueOk) : (s.requeue spec r).QueueOk := by
  unfold State.requeue State.QueueOk
  split
  · split
    · exact h
    · exact foldl_putBack_ok _ _ _ h
  · exact foldl_putBack_ok _ _ _ h
  · exact foldl_putBack_ok _ _ _ h
  · exact foldl_putBack_ok _ _ _ h

theorem enqueue_ok {s : State K W} (k : K) (w : W) (h : s.QueueOk) : (s.enqueue spec k w).state.QueueOk := by
  have hq : (keysOf (if s.queued k then
      (match (policyOf spec { key := k, want := w }).order with
        | .newestFirst =>
          (s.queue.filter (·.key != k)) ++ (s.queue.filter (·.key == k)).map fun v => { v with want := spec.merge w v.want }
        | _ => s.queue.map fun v => if v.key == k then { v with want := spec.merge w v.want } else v)
      else s.queue ++ [{ key := k, want := w }])).Nodup := by
    split
    · split
      · simp only [keysOf, List.map_append, List.map_map]
        refine List.nodup_append.mpr ⟨?_, ?_, ?_⟩
        · exact nodup_filter _ h
        · have := nodup_filter (fun x : Queued K W => x.key == k) h
          simpa only [keysOf, Function.comp_def] using this
        · intro a ha b hb hab
          simp only [List.mem_map, List.mem_filter, Function.comp_apply] at ha hb
          obtain ⟨x, ⟨_, hx⟩, rfl⟩ := ha
          obtain ⟨y, ⟨_, hy⟩, rfl⟩ := hb
          simp at hx hy; exact hx (hab.trans hy)
      · rw [keys_map_same]; · exact h
        intro x; split <;> rfl
    · rename_i hn
      exact nodup_append_new h (by simpa [State.queued] using hn)
  unfold State.enqueue
  simp only
  split <;> exact hq

theorem onWant_ok {s : State K W} (k : K) (w : W) (h : s.QueueOk) : (s.onWant spec k w).state.QueueOk := by
  dsimp only [State.onWant]
  split
  · exact h
  · split
    · simp only [Stepped.andThen]
      exact enqueue_ok (s := s.drop _) k _ h
    · exact enqueue_ok k w h

theorem onUnwant_ok {s : State K W} (k : K) (h : s.QueueOk) : (s.onUnwant spec k).state.QueueOk := by
  have hf : (keysOf (s.queue.filter (·.key != k))).Nodup := nodup_filter _ h
  dsimp only [State.onUnwant]
  split
  · split <;> exact hf
  · exact hf

theorem finish_ok {s : State K W} (r : Running K W) (o : Outcome W) (h : s.QueueOk) :
    (s.finish spec r o).state.QueueOk := by
  have hq : (keysOf (if spec.keepWants && !spec.wantsPersist then
      s.queue.filter (fun v => !r.members.any (·.key == v.key)) else s.queue)).Nodup := by
    split
    · exact nodup_filter _ h
    · exact h
  dsimp only [State.finish]
  cases (runningPolicy spec r).cooldown <;> exact hq

theorem backOff_ok {s : State K W} (r : Running K W) (h : s.QueueOk) : (s.backOff spec r).state.QueueOk :=
  requeue_ok (s := s.drop r.token) r h

theorem again_ok {s : State K W} (r : Running K W) (want : Option W) (keep : Bool) (h : s.QueueOk) :
    (s.again spec r want keep).state.QueueOk := by
  dsimp only [State.again]
  split <;> exact requeue_ok (s := s.drop r.token) _ h

theorem onOutcome_ok {s : State K W} (r : Running K W) (o : Outcome W) (h : s.QueueOk) :
    (s.onOutcome spec r o).state.QueueOk := by
  cases o <;> simp only [State.onOutcome]
  · exact h
  · exact h
  · exact finish_ok r _ h
  · exact again_ok r _ _ h
  · exact backOff_ok r h
  · unfold State.onDefinite
    split
    · exact finish_ok r _ h
    · exact finish_ok r _ h
    · exact backOff_ok r h
    · exact h

theorem apply_ok {s : State K W} (i : Input K W) (h : s.QueueOk) : (s.apply spec i).state.QueueOk := by
  cases i <;> simp only [State.apply]
  · exact onWant_ok _ _ h
  · exact onUnwant_ok _ h
  · dsimp only [State.onAnswered]
    split
    · split
      · exact onOutcome_ok _ _ h
      · exact h
    · exact h
  · dsimp only [State.onTimerFired]
    split
    · exact h
    · split
      · exact h
      · split <;> exact h
  · unfold State.onHold; split <;> exact h
  · exact h
  · exact nodup_filter _ h
  · dsimp only [State.onDropSlot]
    split
    · split <;> exact h
    · exact h
  · exact h

theorem started_ok {s : State K W} (q : Queued K W) (h : s.QueueOk) : (s.started spec q).state.QueueOk := by
  dsimp only [State.started]
  split
  · exact h
  · exact nodup_filter _ h

theorem startAll_ok : ∀ (n : Nat) {s : State K W}, s.QueueOk → (s.startAll spec n).state.QueueOk
  | 0, _, h => h
  | n + 1, s, h => by
    unfold State.startAll
    split
    · simp only [Stepped.andThen]
      exact startAll_ok n (started_ok _ h)
    · exact h

theorem applyAll_ok : ∀ (inputs : List (Input K W)) (x : Stepped K W), x.state.QueueOk →
    (inputs.foldl (fun acc i => acc.andThen (·.apply spec i)) x).state.QueueOk
  | [], _, h => h
  | i :: rest, x, h => applyAll_ok rest _ (by simp only [Stepped.andThen]; exact apply_ok i h)

theorem step_ok {s : State K W} (i : Input K W) (h : s.QueueOk) : (s.step spec i).state.QueueOk := by
  simp only [State.step, Stepped.andThen, State.start]
  exact startAll_ok _ (apply_ok i h)

theorem stepAll_ok {s : State K W} (inputs : List (Input K W)) (h : s.QueueOk) : (s.stepAll spec inputs).state.QueueOk := by
  simp only [State.stepAll, Stepped.andThen, State.start]
  exact startAll_ok _ (applyAll_ok inputs _ h)

/-- Every reachable state queues each key at most once. -/
theorem queueOk_reaches {s : State K W} (h : Reaches spec s) : s.QueueOk := by
  induction h with
  | initial => exact List.nodup_nil
  | step i _ ih => exact step_ok i ih
  | stepAll inputs _ ih => exact stepAll_ok inputs ih

end SyncCore.Sched
