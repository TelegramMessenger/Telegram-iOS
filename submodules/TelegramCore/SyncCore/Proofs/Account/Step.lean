import SyncCore.Account.Step

/-! Structural facts about `SyncCore.Account.State.step`: only the head runs (invariant 1), an input for a token the
head does not wait for changes nothing, and every token an effect carries is new. Each handler of `Step.lean` gets one
lemma per fact, in the file's order. -/

namespace Proofs

open SyncCore SyncCore.Account

/-! ### Fresh tokens -/

/-- `st`'s effects carry tokens in `[n, st.state.nextToken)`, and the counter did not go below `n`. -/
def FreshFrom (n : Nat) (st : Stepped H) : Prop :=
  n ≤ st.state.nextToken ∧ ∀ e ∈ st.effects, ∀ t, e.token? = some t → n ≤ t.n ∧ t.n < st.state.nextToken

theorem freshFrom_none (s : State H) : FreshFrom s.nextToken (Stepped.none s) := by
  simp [FreshFrom, Stepped.none]

theorem freshFrom_andThen {n : Nat} {st : Stepped H} {next : State H → Stepped H}
    (h₁ : FreshFrom n st) (h₂ : FreshFrom st.state.nextToken (next st.state)) : FreshFrom n (st.andThen next) := by
  obtain ⟨le₁, f₁⟩ := h₁
  obtain ⟨le₂, f₂⟩ := h₂
  refine ⟨Nat.le_trans le₁ le₂, ?_⟩
  intro e he t ht
  simp only [Stepped.andThen, Array.mem_append] at he ⊢
  rcases he with he | he
  · have := f₁ e he t ht; omega
  · have := f₂ e he t ht; omega

theorem FreshFrom.of_eq {m n : Nat} {st : Stepped H} (h : FreshFrom m st) (e : m = n) : FreshFrom n st := e ▸ h

theorem runHead_nextToken (s : State H) (r : Running H) : (s.runHead r).nextToken = s.nextToken := by
  unfold State.runHead; split <;> rfl

/-- An effect made with the head's new token (or none). -/
def TokenOf (s : State H) (e : Effect H) : Prop := ∀ t, e.token? = some t → t = s.token

theorem freshFrom_effectForHead (s : State H) (r : Running H) (e : Effect H) (he : TokenOf s e) :
    FreshFrom s.nextToken (s.effectForHead r e) := by
  refine ⟨by simp [State.effectForHead, State.bump, runHead_nextToken], ?_⟩
  intro x hx t ht
  simp only [State.effectForHead, Array.mem_singleton] at hx
  subst hx
  have := he t ht
  subst this
  simp [State.token, State.effectForHead, State.bump, runHead_nextToken]

theorem tokenOf_send (s : State H) (r : Request) : TokenOf s (.send s.token r) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_startTimer (s : State H) (m : Nat) : TokenOf s (.startTimer s.token m) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_commit (s : State H) (p : WritePlan H) : TokenOf s (.commit s.token p) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_readPollInputs (s : State H) : TokenOf s (.readPollInputs s.token) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_replayPrebuilt (s : State H) (f : H) : TokenOf s (.replayPrebuilt s.token f) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_waitBeforeReset (s : State H) (n : Nat) : TokenOf s (.waitBeforeReset s.token n) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_firstLaunchCommit (s : State H) (b : Token) (st : AccountState) :
    TokenOf s (.firstLaunchCommit s.token b st) := by
  simp [TokenOf, Effect.token?]

theorem tokenOf_resetAccount (s : State H) (p : Nat) : TokenOf s (.resetAccount s.token p) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_dispatch (s : State H) (ev : Array H) : TokenOf s (.dispatch s.token ev) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_endChain (s : State H) (ev : Array H) : TokenOf s (.endChain s.token ev) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_runCustom (s : State H) (id : Nat) : TokenOf s (.runCustom s.token id) := by
  intro t h; simp [Effect.token?] at h; exact h.symm
theorem tokenOf_probe (s : State H) : TokenOf s (.probe s.token) := by
  intro t h; simp [Effect.token?] at h; exact h.symm

theorem freshFrom_sendForHead (s : State H) (r : Request) (f : Nat) : FreshFrom s.nextToken (s.sendForHead r f) :=
  freshFrom_effectForHead s _ _ (tokenOf_send s r)

theorem freshFrom_timerForHead (s : State H) (m : Nat) : FreshFrom s.nextToken (s.timerForHead m) :=
  freshFrom_effectForHead s _ _ (tokenOf_startTimer s m)

theorem freshFrom_commitForHead (s : State H) (p : WritePlan H) (a : AfterCommit H) :
    FreshFrom s.nextToken (s.commitForHead p a) :=
  freshFrom_effectForHead s _ _ (tokenOf_commit s p)

theorem freshFrom_retryForHead (s : State H) (r : Request) (f : Nat) : FreshFrom s.nextToken (s.retryForHead r f) :=
  freshFrom_effectForHead s _ _ (tokenOf_startTimer s _)

theorem insertEvents_nextToken (s : State H) (ev : Array H) : (s.insertEvents ev).nextToken = s.nextToken := by
  unfold State.insertEvents; split <;> rfl

theorem freshFrom_finish (s : State H) (events : Array H) : FreshFrom s.nextToken (s.finish events) := by
  refine ⟨by simp [State.finish, insertEvents_nextToken], ?_⟩
  intro e he t ht
  simp only [State.finish, Array.mem_singleton] at he
  subst he; simp [Effect.token?] at ht

theorem freshFrom_runPoll (s : State H) : FreshFrom s.nextToken s.runPoll := by
  have h := freshFrom_effectForHead { s with status := .catchingUp } (.readInputs ⟨s.nextToken⟩)
    (.readPollInputs ⟨s.nextToken⟩) (tokenOf_readPollInputs { s with status := .catchingUp })
  obtain ⟨le, f⟩ := h
  refine ⟨le, ?_⟩
  intro e he t ht
  simp only [State.runPoll, Array.mem_append] at he
  rcases he with he | he
  · split at he <;> simp_all [Effect.token?]
  · exact f e he t ht

theorem freshFrom_runBatch (s : State H) (groups : Array (UpdateGroup H)) (sources : Array H) :
    FreshFrom s.nextToken (s.runBatch groups sources) := by
  unfold State.runBatch
  split
  · exact freshFrom_commitForHead s _ _
  · exact (freshFrom_runPoll (s.pop.replaceWith (.fetchDifference #[]))).of_eq rfl

theorem freshFrom_startPlain (s : State H) : FreshFrom s.nextToken s.startPlain := by
  unfold State.startPlain
  split
  · split
    · exact freshFrom_runPoll s
    · exact freshFrom_timerForHead s 0
    · exact freshFrom_timerForHead s _
    · exact freshFrom_runBatch s _ _
    · exact freshFrom_effectForHead s _ _ (tokenOf_dispatch s _)
    · exact freshFrom_effectForHead s _ _ (tokenOf_runCustom s _)
    · exact freshFrom_effectForHead s _ _ (tokenOf_replayPrebuilt s _)
    · exact freshFrom_none s
  · exact freshFrom_none s

theorem freshFrom_start (s : State H) : FreshFrom s.nextToken s.start := by
  unfold State.start
  split
  · split
    · exact freshFrom_effectForHead s _ _ (tokenOf_probe s)
    · exact (freshFrom_startPlain _).of_eq rfl
  · exact freshFrom_startPlain s

theorem freshFrom_finish_start (s : State H) (events : Array H) :
    FreshFrom s.nextToken ((s.finish events).andThen State.start) :=
  freshFrom_andThen (freshFrom_finish s events) (freshFrom_start _)

theorem freshFrom_restart (s : State H) (events : Array H) : FreshFrom s.nextToken (s.restart events) := by
  unfold State.restart
  exact (freshFrom_start _).of_eq (by unfold State.replaceWith; simp [insertEvents_nextToken])

theorem freshFrom_afterBatch (s : State H) (f : FollowUp) : FreshFrom s.nextToken (s.afterBatch f) := by
  unfold State.afterBatch
  split
  · exact freshFrom_start s
  · exact (freshFrom_start (s.append .gapWait)).of_eq rfl
  · exact (freshFrom_start (s.replaceWith (.fetchDifference #[]))).of_eq rfl

theorem freshFrom_endChain (s : State H) (events : Array H) : FreshFrom s.nextToken (s.endChain events) :=
  freshFrom_effectForHead s _ _ (tokenOf_endChain s _)

theorem freshFrom_onApplied (s : State H) (after : AfterCommit H) (events : Option H) (fp : Bool) :
    FreshFrom s.nextToken (s.onApplied after events fp) := by
  unfold State.onApplied
  split
  · exact (freshFrom_afterBatch _ _).of_eq (by simp [insertEvents_nextToken, State.pop])
  · dsimp only
    split
    · exact (freshFrom_start _).of_eq rfl
    · exact (freshFrom_endChain _ _).of_eq rfl
  · exact (freshFrom_start _).of_eq (by simp [insertEvents_nextToken, State.pop])

theorem freshFrom_onNotWritten (s : State H) (after : AfterCommit H) (found : Option AccountState) :
    FreshFrom s.nextToken (s.onNotWritten after found) := by
  unfold State.onNotWritten
  dsimp only
  split
  · exact (freshFrom_restart _ _).of_eq rfl
  · exact (freshFrom_restart _ _).of_eq rfl
  · exact (freshFrom_start _).of_eq rfl

theorem freshFrom_onCommitted (s : State H) (r : CommitResult H) : FreshFrom s.nextToken (s.onCommitted r) := by
  unfold State.onCommitted
  split
  · exact freshFrom_onApplied s _ _ _
  · exact freshFrom_onNotWritten s _ _
  · exact freshFrom_onNotWritten s _ _
  · exact freshFrom_none s

theorem freshFrom_onTooLong (s : State H) (pts : Nat) : FreshFrom s.nextToken (s.onTooLong pts) :=
  (freshFrom_effectForHead _ _ _ (tokenOf_waitBeforeReset _ _)).of_eq rfl

theorem freshFrom_onDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (failures : Nat)
    (a : Answer H) : FreshFrom s.nextToken (s.onDifferenceAnswer basis limit failures a) := by
  unfold State.onDifferenceAnswer
  split
  · exact freshFrom_onTooLong s _
  · split
    · exact freshFrom_commitForHead s _ _
    · split
      · exact (freshFrom_endChain _ _).of_eq rfl
      · exact freshFrom_retryForHead s _ _

theorem freshFrom_onFirstPageAnswer (s : State H) (batch : Token) (failures : Nat) (a : Answer H) :
    FreshFrom s.nextToken (s.onFirstPageAnswer batch failures a) := by
  unfold State.onFirstPageAnswer
  split
  · exact freshFrom_effectForHead s _ _ (tokenOf_firstLaunchCommit s _ _)
  · exact freshFrom_retryForHead s _ _

theorem freshFrom_onAnswered (s : State H) (a : Answer H) : FreshFrom s.nextToken (s.onAnswered a) := by
  unfold State.onAnswered
  split
  · exact freshFrom_onDifferenceAnswer s _ _ _ _
  · exact freshFrom_onFirstPageAnswer s _ _ _
  · exact freshFrom_none s

theorem freshFrom_onPollInputs (s : State H) (i : PollInputs) : FreshFrom s.nextToken (s.onPollInputs i) := by
  unfold State.onPollInputs
  split
  · split
    · exact (freshFrom_sendForHead _ _ _).of_eq rfl
    · exact (freshFrom_sendForHead _ _ _).of_eq rfl
  · exact freshFrom_none s

theorem freshFrom_onTimer (s : State H) : FreshFrom s.nextToken s.onTimer := by
  unfold State.onTimer
  split
  · exact (freshFrom_start _).of_eq rfl
  · exact (freshFrom_start _).of_eq rfl
  · exact freshFrom_sendForHead s _ _
  · exact freshFrom_effectForHead s _ _ (tokenOf_resetAccount s _)
  · exact freshFrom_none s

theorem freshFrom_onFirstLaunchCommitDone (s : State H) (st : Option AccountState) (f : Nat) :
    FreshFrom s.nextToken (s.onFirstLaunchCommitDone st f) := by
  unfold State.onFirstLaunchCommitDone
  split
  · exact (freshFrom_start _).of_eq rfl
  · exact (freshFrom_retryForHead _ _ _).of_eq rfl

theorem freshFrom_onResetDone (s : State H) (st : Option AccountState) : FreshFrom s.nextToken (s.onResetDone st) := by
  unfold State.onResetDone
  split
  · exact (freshFrom_start _).of_eq rfl
  · exact freshFrom_onFirstLaunchCommitDone s _ _
  · exact freshFrom_none s

theorem freshFrom_onChainEnded (s : State H) (taken : Bool) : FreshFrom s.nextToken (s.onChainEnded taken) := by
  unfold State.onChainEnded
  split
  · split
    · split
      · exact (freshFrom_finish_start _ _).of_eq rfl
      · exact (freshFrom_start _).of_eq (by rw [insertEvents_nextToken]; rfl)
    · exact (freshFrom_finish_start _ _).of_eq rfl
  · exact freshFrom_none s

theorem freshFrom_onChannelResetsEnded (s : State H) (ev : Option H) :
    FreshFrom s.nextToken (s.onChannelResetsEnded ev) := by
  unfold State.onChannelResetsEnded
  split
  · exact (freshFrom_none _).of_eq rfl
  · split
    · exact (freshFrom_finish_start _ _).of_eq rfl
    · exact freshFrom_none s

theorem freshFrom_onDispatched (s : State H) (inc : Option H) : FreshFrom s.nextToken (s.onDispatched inc) := by
  unfold State.onDispatched
  split
  · exact (freshFrom_start _).of_eq rfl
  · exact freshFrom_none s

theorem freshFrom_onCustomDone (s : State H) : FreshFrom s.nextToken s.onCustomDone := by
  unfold State.onCustomDone
  split
  · exact (freshFrom_start _).of_eq rfl
  · exact freshFrom_none s

theorem freshFrom_onBarrierAdded (s : State H) (sub : Nat) : FreshFrom s.nextToken (s.onBarrierAdded sub) := by
  unfold State.onBarrierAdded
  split
  · exact (freshFrom_none _).of_eq rfl
  · exact (freshFrom_start _).of_eq rfl

theorem freshFrom_onProbed (s : State H) : FreshFrom s.nextToken s.onProbed := by
  unfold State.onProbed
  split
  · split
    · refine ⟨by simp [State.pop], ?_⟩
      intro e he t ht
      simp only [Array.mem_singleton] at he
      subst he; simp [Effect.token?] at ht
    · exact (freshFrom_start _).of_eq rfl
  · exact freshFrom_none s

theorem freshFrom_step (s : State H) (i : Input H) : FreshFrom s.nextToken (s.step i) := by
  unfold State.step
  split
  · exact (freshFrom_start _).of_eq (by unfold State.replaceWith; rfl)
  · exact (freshFrom_none _).of_eq rfl
  · exact (freshFrom_start _).of_eq rfl
  all_goals first
    | exact freshFrom_onChannelResetsEnded s _
    | exact freshFrom_onBarrierAdded s _
    | exact (freshFrom_none _).of_eq rfl
    | exact (freshFrom_start _).of_eq rfl
    | (split
       · first
          | exact freshFrom_onPollInputs s _
          | exact freshFrom_onAnswered s _
          | exact freshFrom_onCommitted s _
          | exact freshFrom_onTimer s
          | exact freshFrom_onResetDone s _
          | exact freshFrom_onDispatched s _
          | exact freshFrom_onChainEnded s _
          | exact freshFrom_onCustomDone s
          | exact freshFrom_onProbed s
       · exact freshFrom_none s)

/-! ### Only the head runs -/

/-- No entry runs. -/
def Idle (q : List (Entry H)) : Prop := ∀ e ∈ q, e.running = none

/-- Only the first entry may run. -/
def QueueWF : List (Entry H) → Prop
  | [] => True
  | _ :: rest => Idle rest

def WF (s : State H) : Prop := QueueWF s.queue

theorem idle_nil : Idle ([] : List (Entry H)) := by simp [Idle]

theorem idle_queueWF {q : List (Entry H)} (h : Idle q) : QueueWF q := by
  cases q with
  | nil => trivial
  | cons e rest => exact fun x hx => h x (List.mem_cons_of_mem e hx)

theorem idle_cons {e : Entry H} {q : List (Entry H)} (he : e.running = none) (h : Idle q) : Idle (e :: q) := by
  intro x hx
  rcases List.mem_cons.mp hx with rfl | hx
  · exact he
  · exact h x hx

theorem idle_append' {q r : List (Entry H)} (hq : Idle q) (hr : Idle r) : Idle (q ++ r) := by
  intro x hx
  rcases List.mem_append.mp hx with hx | hx
  · exact hq x hx
  · exact hr x hx

theorem idle_append {q : List (Entry H)} {e : Entry H} (h : Idle q) (he : e.running = none) : Idle (q ++ [e]) :=
  idle_append' h (idle_cons he idle_nil)

theorem queueWF_append {q : List (Entry H)} {e : Entry H} (h : QueueWF q) (he : e.running = none) :
    QueueWF (q ++ [e]) := by
  cases q with
  | nil => simp [QueueWF, Idle]
  | cons x rest => exact idle_append h he

theorem queueWF_append' {q r : List (Entry H)} (h : QueueWF q) (hr : Idle r) : QueueWF (q ++ r) := by
  cases q with
  | nil => exact idle_queueWF hr
  | cons x rest => exact idle_append' h hr

theorem idle_filter {q : List (Entry H)} (p : Entry H → Bool) (h : Idle q) : Idle (q.filter p) :=
  fun x hx => h x (List.mem_filter.mp hx).1

/-- A filter that keeps only entries that do not run. -/
theorem idle_filter_queued (q : List (Entry H)) (p : Entry H → Bool) (hp : ∀ e, p e = true → e.running = none) :
    Idle (q.filter p) :=
  fun x hx => hp x (List.mem_filter.mp hx).2

theorem keptQueued_idle (e : Entry H) (h : e.keptQueued = true) : e.running = none := by
  unfold Entry.keptQueued at h; split at h <;> simp_all
theorem queuedPrebuilt_idle (e : Entry H) (h : e.queuedPrebuilt = true) : e.running = none := by
  unfold Entry.queuedPrebuilt at h; split at h <;> simp_all
theorem queuedDispatch_idle (e : Entry H) (h : e.queuedDispatch = true) : e.running = none := by
  unfold Entry.queuedDispatch at h; split at h <;> simp_all
theorem queuedCustom_idle (e : Entry H) (h : e.queuedCustom = true) : e.running = none := by
  unfold Entry.queuedCustom at h; split at h <;> simp_all

theorem idle_keptQueued (q : List (Entry H)) : Idle (q.filter Entry.keptQueued) :=
  idle_filter_queued q _ keptQueued_idle

theorem idle_mergedBarrier (q : List (Entry H)) : Idle (mergedBarrier q) := by
  unfold mergedBarrier
  dsimp only
  split
  · exact idle_nil
  · exact idle_cons rfl idle_nil

theorem filter_running_of_idle {q : List (Entry H)} (h : Idle q) : q.filter (·.running.isSome) = [] := by
  rw [List.filter_eq_nil_iff]
  intro x hx
  simp [h x hx]

/-- Everything a replace puts behind the running entries is idle. -/
theorem idle_replaced_tail (q : List (Entry H)) (op : Op H) :
    Idle (q.filter Entry.keptQueued ++ [{ op, running := none }] ++ mergedBarrier q ++ q.filter Entry.queuedPrebuilt ++
      q.filter Entry.queuedDispatch ++ q.filter Entry.queuedCustom) :=
  idle_append' (idle_append' (idle_append' (idle_append' (idle_append (idle_keptQueued q) rfl) (idle_mergedBarrier q))
    (idle_filter_queued q _ queuedPrebuilt_idle)) (idle_filter_queued q _ queuedDispatch_idle))
    (idle_filter_queued q _ queuedCustom_idle)

theorem wf_replaceWith (s : State H) (op : Op H) (h : WF s) : WF (s.replaceWith op) := by
  unfold WF at h
  unfold WF State.replaceWith
  simp only [List.append_assoc]
  cases hq : s.queue with
  | nil => simp [QueueWF, Idle, mergedBarrier]
  | cons e rest =>
    rw [hq] at h
    have hrest : Idle rest := h
    rw [List.filter_cons, filter_running_of_idle hrest]
    have tail := idle_replaced_tail (e :: rest) op
    simp only [List.append_assoc] at tail
    split
    · simp only [List.singleton_append, QueueWF]
      exact tail
    · simp only [List.nil_append]
      exact idle_queueWF tail

theorem idle_pop (s : State H) (h : WF s) : Idle s.pop.queue := by
  unfold WF at h
  unfold State.pop State.rest
  cases hq : s.queue with
  | nil => simp [Idle]
  | cons e rest =>
    rw [hq] at h
    simp only [List.drop_succ_cons, List.drop_zero]
    exact h

theorem wf_pop (s : State H) (h : WF s) : WF s.pop := idle_queueWF (idle_pop s h)

theorem wf_pushFront_pop (s : State H) (op : Op H) (h : WF s) : WF (s.pop.pushFront op) := idle_pop s h

theorem wf_append (s : State H) (op : Op H) (h : WF s) : WF (s.append op) := queueWF_append h rfl

theorem wf_runHead (s : State H) (r : Running H) (h : WF s) : WF (s.runHead r) := by
  unfold WF State.runHead
  unfold WF at h
  split
  · rename_i e rest hq; rw [hq] at h; exact h
  · exact h

theorem wf_bump (s : State H) (h : WF s) : WF s.bump := h

theorem idle_insertBefore (entry : Entry H) (he : entry.running = none) :
    ∀ q : List (Entry H), Idle q → Idle (insertBefore entry q)
  | [], _ => idle_cons he idle_nil
  | e :: rest, h => by
    have hr : Idle rest := fun x hx => h x (List.mem_cons_of_mem e hx)
    unfold insertBefore
    split
    · exact idle_cons (h e (List.mem_cons_self ..)) (idle_insertBefore entry he rest hr)
    · exact idle_cons he h

theorem queueWF_insertBefore (entry : Entry H) (he : entry.running = none) (q : List (Entry H)) (h : QueueWF q) :
    QueueWF (insertBefore entry q) := by
  cases q with
  | nil => simp [insertBefore, QueueWF, Idle]
  | cons e rest =>
    have hr : Idle rest := h
    unfold insertBefore
    split
    · exact idle_insertBefore entry he rest hr
    · rename_i hp
      have : e.running = none := by
        unfold Entry.passedByEvents at hp
        cases hr' : e.running with
        | none => rfl
        | some _ => simp [hr'] at hp
      exact idle_cons this hr

theorem wf_insertEvents (s : State H) (ev : Array H) (h : WF s) : WF (s.insertEvents ev) := by
  unfold State.insertEvents
  split
  · exact h
  · exact queueWF_insertBefore _ rfl _ h

theorem idle_absorb {q : List (Entry H)} (groups : Array (UpdateGroup H)) (source : H) (h : Idle q) :
    Idle (absorb q groups source) := by
  induction q with
  | nil => simp [absorb, Idle]
  | cons e rest ih =>
    cases rest with
    | nil =>
      have he : e.running = none := h e (List.mem_cons_self ..)
      unfold absorb
      split
      · exact idle_cons he (by simp [Idle])
      · exact h
      · exact idle_cons he (idle_cons rfl (by simp [Idle]))
    | cons e' rest' =>
      have he : e.running = none := h e (List.mem_cons_self ..)
      have hr : Idle (e' :: rest') := fun x hx => h x (List.mem_cons_of_mem e hx)
      simp only [absorb]
      exact idle_cons he (ih hr)

theorem wf_absorb (s : State H) (groups : Array (UpdateGroup H)) (source : H) (h : WF s) :
    WF { s with queue := absorb s.queue groups source } := by
  unfold WF at h ⊢
  simp only
  cases hq : s.queue with
  | nil => simp [absorb, QueueWF, Idle]
  | cons e rest =>
    rw [hq] at h
    have hrest : Idle rest := h
    cases rest with
    | nil =>
      unfold absorb
      split
      · simp [QueueWF, Idle]
      · simp [QueueWF, Idle]
      · simp [QueueWF, Idle]
    | cons e' rest' =>
      simp only [absorb]
      exact idle_absorb groups source hrest

/-- Changing an entry's op and keeping its `running` keeps the queue well formed. -/
theorem queueWF_map (f : Entry H → Entry H) (hf : ∀ e, (f e).running = e.running) (q : List (Entry H))
    (h : QueueWF q) : QueueWF (q.map f) := by
  cases q with
  | nil => trivial
  | cons e rest =>
    intro x hx
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    rw [hf]; exact h y hy

theorem withIncoming_running (inc : Array H) (e : Entry H) : (e.withIncoming inc).running = e.running := by
  unfold Entry.withIncoming; split <;> rfl

theorem withoutSubscriber_running (sub : Nat) (e : Entry H) : (e.withoutSubscriber sub).running = e.running := by
  unfold Entry.withoutSubscriber; split <;> rfl

theorem joinBarrier_wf (sub : Nat) : ∀ (q q' : List (Entry H)), joinBarrier sub q = some q' → QueueWF q → QueueWF q'
  | [], _, h, _ => by simp [joinBarrier] at h
  | e :: rest, q', h, hq => by
    unfold joinBarrier at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact hq
    · cases hj : joinBarrier sub rest with
      | none => simp [hj] at h
      | some r =>
        rw [hj] at h
        simp only [Option.map_some, Option.some.injEq] at h
        subst h
        -- `rest` is idle, and so is what joining a barrier in it gives.
        have hr : Idle rest := hq
        exact joinBarrier_idle sub rest r hj hr
where
  joinBarrier_idle (sub : Nat) : ∀ (q q' : List (Entry H)), joinBarrier sub q = some q' → Idle q → Idle q'
    | [], _, h, _ => by simp [joinBarrier] at h
    | e :: rest, q', h, hq => by
      have he : e.running = none := hq e (List.mem_cons_self ..)
      have hr : Idle rest := fun x hx => hq x (List.mem_cons_of_mem e hx)
      unfold joinBarrier at h
      split at h
      · simp only [Option.some.injEq] at h; subst h; exact idle_cons he hr
      · cases hj : joinBarrier sub rest with
        | none => simp [hj] at h
        | some r =>
          rw [hj] at h
          simp only [Option.map_some, Option.some.injEq] at h
          subst h
          exact idle_cons he (joinBarrier_idle sub rest r hj hr)

theorem wf_andThen {st : Stepped H} {next : State H → Stepped H} (h : WF st.state)
    (hn : ∀ s, WF s → WF (next s).state) : WF (st.andThen next).state := hn _ h

theorem wf_effectForHead (s : State H) (r : Running H) (e : Effect H) (h : WF s) : WF (s.effectForHead r e).state :=
  wf_runHead s _ h

theorem wf_sendForHead (s : State H) (r : Request) (f : Nat) (h : WF s) : WF (s.sendForHead r f).state :=
  wf_runHead s _ h

theorem wf_timerForHead (s : State H) (m : Nat) (h : WF s) : WF (s.timerForHead m).state := wf_runHead s _ h

theorem wf_commitForHead (s : State H) (p : WritePlan H) (a : AfterCommit H) (h : WF s) :
    WF (s.commitForHead p a).state := wf_runHead s _ h

theorem wf_retryForHead (s : State H) (r : Request) (f : Nat) (h : WF s) : WF (s.retryForHead r f).state :=
  wf_runHead s _ h

theorem wf_finish (s : State H) (events : Array H) (h : WF s) : WF (s.finish events).state :=
  wf_insertEvents s events h

theorem wf_runPoll (s : State H) (h : WF s) : WF s.runPoll.state := by
  unfold State.runPoll
  exact wf_effectForHead { s with status := .catchingUp } _ (.readPollInputs ⟨s.nextToken⟩) h

theorem wf_runBatch (s : State H) (groups : Array (UpdateGroup H)) (sources : Array H) (h : WF s) :
    WF (s.runBatch groups sources).state := by
  unfold State.runBatch
  split
  · exact wf_commitForHead s _ _ h
  · exact wf_runPoll _ (wf_replaceWith _ _ (wf_pop s h))

theorem wf_startPlain (s : State H) (h : WF s) : WF s.startPlain.state := by
  unfold State.startPlain
  split
  · split
    · exact wf_runPoll s h
    · exact wf_timerForHead s 0 h
    · exact wf_timerForHead s _ h
    · exact wf_runBatch s _ _ h
    · exact wf_effectForHead s _ _ h
    · exact wf_effectForHead s _ _ h
    · exact wf_effectForHead s _ _ h
    · exact h
  · exact h

theorem wf_start (s : State H) (h : WF s) : WF s.start.state := by
  unfold State.start
  split
  · split
    · exact wf_effectForHead s _ _ h
    · exact wf_startPlain _ (wf_append _ _ (wf_pop s h))
  · exact wf_startPlain s h

theorem wf_finish_start (s : State H) (events : Array H) (h : WF s) : WF ((s.finish events).andThen State.start).state :=
  wf_andThen (wf_finish s events h) wf_start

theorem wf_restart (s : State H) (events : Array H) (h : WF s) : WF (s.restart events).state :=
  wf_start _ (wf_replaceWith _ _ (wf_insertEvents s events h))

theorem wf_afterBatch (s : State H) (f : FollowUp) (h : WF s) : WF (s.afterBatch f).state := by
  unfold State.afterBatch
  split
  · exact wf_start s h
  · exact wf_start _ (wf_append s _ h)
  · exact wf_start _ (wf_replaceWith s _ h)

theorem wf_endChain (s : State H) (events : Array H) (h : WF s) : WF (s.endChain events).state :=
  wf_effectForHead s _ _ h

theorem wf_onApplied (s : State H) (after : AfterCommit H) (events : Option H) (fp : Bool) (h : WF s) :
    WF (s.onApplied after events fp).state := by
  unfold State.onApplied
  split
  · exact wf_afterBatch _ _ (wf_insertEvents _ _ (wf_pop s h))
  · dsimp only
    split
    · exact wf_start _ (wf_pushFront_pop _ _ h)
    · exact wf_endChain _ _ h
  · exact wf_start _ (wf_insertEvents _ _ (wf_pop s h))

theorem wf_onNotWritten (s : State H) (after : AfterCommit H) (found : Option AccountState) (h : WF s) :
    WF (s.onNotWritten after found).state := by
  unfold State.onNotWritten
  dsimp only
  split
  · exact wf_restart _ _ (wf_pop s h)
  · exact wf_restart _ _ (wf_pop s h)
  · exact wf_start _ (wf_pop s h)

theorem wf_onCommitted (s : State H) (r : CommitResult H) (h : WF s) : WF (s.onCommitted r).state := by
  unfold State.onCommitted
  split
  · exact wf_onApplied s _ _ _ h
  · exact wf_onNotWritten s _ _ h
  · exact wf_onNotWritten s _ _ h
  · exact h

theorem wf_onDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (failures : Nat) (a : Answer H)
    (h : WF s) : WF (s.onDifferenceAnswer basis limit failures a).state := by
  unfold State.onDifferenceAnswer
  split
  · exact wf_effectForHead _ _ _ h
  · split
    · exact wf_commitForHead s _ _ h
    · split
      · exact wf_endChain _ _ h
      · exact wf_retryForHead s _ _ h

theorem wf_onFirstPageAnswer (s : State H) (batch : Token) (failures : Nat) (a : Answer H) (h : WF s) :
    WF (s.onFirstPageAnswer batch failures a).state := by
  unfold State.onFirstPageAnswer
  split
  · exact wf_effectForHead s _ _ h
  · exact wf_retryForHead s _ _ h

theorem wf_onAnswered (s : State H) (a : Answer H) (h : WF s) : WF (s.onAnswered a).state := by
  unfold State.onAnswered
  split
  · exact wf_onDifferenceAnswer s _ _ _ _ h
  · exact wf_onFirstPageAnswer s _ _ _ h
  · exact h

theorem wf_onPollInputs (s : State H) (i : PollInputs) (h : WF s) : WF (s.onPollInputs i).state := by
  unfold State.onPollInputs
  split
  · split
    · exact wf_sendForHead _ _ _ h
    · exact wf_sendForHead _ _ _ h
  · exact h

theorem wf_onTimer (s : State H) (h : WF s) : WF s.onTimer.state := by
  unfold State.onTimer
  split
  · exact wf_start _ (wf_pushFront_pop s _ h)
  · exact wf_start _ (wf_replaceWith _ _ (wf_pop s h))
  · exact wf_sendForHead s _ _ h
  · exact wf_effectForHead s _ _ h
  · exact h

theorem wf_onFirstLaunchCommitDone (s : State H) (st : Option AccountState) (f : Nat) (h : WF s) :
    WF (s.onFirstLaunchCommitDone st f).state := by
  unfold State.onFirstLaunchCommitDone
  split
  · exact wf_start _ (wf_pushFront_pop s _ h)
  · exact wf_retryForHead _ _ _ h

theorem wf_onResetDone (s : State H) (st : Option AccountState) (h : WF s) : WF (s.onResetDone st).state := by
  unfold State.onResetDone
  split
  · exact wf_start _ (wf_pushFront_pop s _ h)
  · exact wf_onFirstLaunchCommitDone s _ _ h
  · exact h

theorem wf_onChainEnded (s : State H) (taken : Bool) (h : WF s) : WF (s.onChainEnded taken).state := by
  unfold State.onChainEnded
  split
  · split
    · split
      · exact wf_finish_start _ _ (wf_pop s h)
      · exact wf_start _ (wf_insertEvents _ _ (wf_pop s h))
    · exact wf_finish_start _ _ (wf_pop s h)
  · exact h

theorem wf_onChannelResetsEnded (s : State H) (ev : Option H) (h : WF s) : WF (s.onChannelResetsEnded ev).state := by
  unfold State.onChannelResetsEnded
  split
  · exact h
  · split
    · exact wf_finish_start _ _ h
    · exact h

theorem wf_onDispatched (s : State H) (inc : Option H) (h : WF s) : WF (s.onDispatched inc).state := by
  unfold State.onDispatched
  split
  · exact wf_start _ (queueWF_map _ (withIncoming_running _) _ (wf_pop s h))
  · exact h

theorem wf_onCustomDone (s : State H) (h : WF s) : WF s.onCustomDone.state := by
  unfold State.onCustomDone
  split
  · exact wf_start _ (wf_pop s h)
  · exact h

theorem wf_onBarrierAdded (s : State H) (sub : Nat) (h : WF s) : WF (s.onBarrierAdded sub).state := by
  unfold State.onBarrierAdded
  split
  · rename_i q hq; exact joinBarrier_wf sub s.queue q hq h
  · exact wf_start _ (wf_append s _ h)

theorem wf_onProbed (s : State H) (h : WF s) : WF s.onProbed.state := by
  unfold State.onProbed
  split
  · split
    · exact wf_pop s h
    · exact wf_start _ (wf_append _ _ (wf_pop s h))
  · exact h

theorem wf_step (s : State H) (i : Input H) (h : WF s) : WF (s.step i).state := by
  unfold State.step
  split
  · exact wf_start _ (wf_replaceWith _ _ h)
  · exact h
  · exact wf_start _ (wf_absorb s _ _ h)
  · split
    · exact wf_onPollInputs s _ h
    · exact h
  · split
    · exact wf_onAnswered s _ h
    · exact h
  · split
    · exact wf_onCommitted s _ h
    · exact h
  · split
    · exact wf_onTimer s h
    · exact h
  · split
    · exact wf_onResetDone s _ h
    · exact h
  · split
    · exact wf_onDispatched s _ h
    · exact h
  · split
    · exact wf_onChainEnded s _ h
    · exact h
  · exact wf_onChannelResetsEnded s _ h
  · exact wf_start _ (wf_append s _ h)
  · split
    · exact wf_onCustomDone s h
    · exact h
  · exact wf_onBarrierAdded s _ h
  · exact queueWF_map _ (withoutSubscriber_running _) _ h
  · split
    · exact wf_onProbed s h
    · exact h
  · exact wf_start _ (wf_append s _ h)

/-! ### The theorems -/

/-- Only the head ever runs (invariant 1). -/
def _root_.SyncCore.Account.State.WellFormed (s : State H) : Prop := ∀ e ∈ s.queue.drop 1, e.running = none

theorem wellFormed_iff_wf (s : State H) : s.WellFormed ↔ WF s := by
  unfold State.WellFormed WF
  cases s.queue with
  | nil => simp [QueueWF]
  | cons e rest => simp [QueueWF, Idle]

theorem step_wellFormed (s : State H) (i : Input H) : s.WellFormed → (s.step i).state.WellFormed := by
  intro h
  exact (wellFormed_iff_wf _).mpr (wf_step s i ((wellFormed_iff_wf s).mp h))

/-- An input for a token the head does not wait for changes nothing, whatever the input. -/
theorem step_ignores_unknown_token (s : State H) (t : Token) (h : s.awaits t = false) :
    (∀ i, s.step (.pollInputs t i) = { state := s, effects := #[] }) ∧
    (∀ a, s.step (.answered t a) = { state := s, effects := #[] }) ∧
    (∀ r, s.step (.committed t r) = { state := s, effects := #[] }) ∧
    s.step (.timerFired t) = { state := s, effects := #[] } ∧
    (∀ st, s.step (.resetDone t st) = { state := s, effects := #[] }) ∧
    (∀ inc, s.step (.dispatched t inc) = { state := s, effects := #[] }) ∧
    (∀ taken, s.step (.chainEnded t taken) = { state := s, effects := #[] }) ∧
    s.step (.customDone t) = { state := s, effects := #[] } ∧
    s.step (.probed t) = { state := s, effects := #[] } := by
  refine ⟨fun _ => ?_, fun _ => ?_, fun _ => ?_, ?_, fun _ => ?_, fun _ => ?_, fun _ => ?_, ?_, ?_⟩ <;>
    simp [State.step, h, Stepped.none]

/-- Every token an effect carries is fresh: at least the state's `nextToken`, below the new one. -/
theorem step_tokens_fresh (s : State H) (i : Input H) : ∀ e ∈ (s.step i).effects, ∀ t, e.token? = some t →
    s.nextToken ≤ t.n ∧ t.n < (s.step i).state.nextToken :=
  (freshFrom_step s i).2

end Proofs
