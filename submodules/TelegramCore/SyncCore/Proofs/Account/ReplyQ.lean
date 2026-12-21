import Proofs.Account.ReplyBound

/-! `ReplyBound.lean` over any property `Q` of a reply pts, not only an upper bound: every reset the account machine
waits for or runs is to a reply pts with `Q`, given every `differenceTooLong` it is answered carries one. The liveness
invariant takes `Q` to be `1 ≤ ·` (`cq_step`): a reset never installs a stored pts of 0. A mechanical copy of
`ReplyBound.lean` with `· ≤ B` generalized; the two are kept apart so the safety proofs stay as they are. -/

namespace SyncCore.Account.ReplyQProofs

open SyncCore SyncCore.Account SyncCore.Account.ExtensionProofs SyncCore.Account.ReplyProofs

variable {H : Type} {Q : Nat → Prop}

/-! ### States -/

/-- Every running reset's wait and every running reset holds a reply pts with `Q`. -/
def RQ (Q : Nat → Prop) (s : State H) : Prop := ∀ e ∈ s.queue, ∀ r, e.running = some r → ∀ P, r.replyPts? = some P → Q P

/-- The step's state keeps the property and every reset it starts is to a pts with `Q`. -/
def CQ (Q : Nat → Prop) (st : Stepped H) : Prop := RQ Q st.state ∧ ∀ e ∈ st.effects, ∀ t P, e = .resetAccount t P → Q P

theorem rq_covers {s s' : State H} (h : RQ Q s) (hc : Covers s.queue s'.queue) : RQ Q s' := by
  intro x hx r hr P hP
  rcases hc x hx with hn | ⟨y, hy, he⟩
  · rw [hn] at hr; cases hr
  · exact h y hy r (he.trans hr) P hP

theorem cq_none (s : State H) (h : RQ Q s) : CQ Q (Stepped.none s) := ⟨h, by intro e he; simp [Stepped.none] at he⟩

theorem cq_andThen {st : Stepped H} {next : State H → Stepped H} (h : CQ Q st)
    (hn : ∀ s, RQ Q s → CQ Q (next s)) : CQ Q (st.andThen next) := by
  refine ⟨(hn _ h.1).1, ?_⟩
  intro e he t P hte
  simp only [Stepped.andThen, Array.mem_append] at he
  rcases he with he | he
  · exact h.2 e he t P hte
  · exact (hn _ h.1).2 e he t P hte

theorem rq_pop (s : State H) (h : RQ Q s) : RQ Q s.pop :=
  rq_covers h (covers_sub fun _ hx => List.mem_of_mem_drop hx)

theorem rq_pushFront (s : State H) (op : Op H) (h : RQ Q s) : RQ Q (s.pushFront op) := by
  intro x hx r hr P hP
  rcases List.mem_cons.mp hx with rfl | hx
  · cases hr
  · exact h x hx r hr P hP

theorem rq_append (s : State H) (op : Op H) (h : RQ Q s) : RQ Q (s.append op) :=
  rq_covers h (covers_append (covers_refl _) (covers_idle _ op))

theorem rq_replaceWith (s : State H) (op : Op H) (h : RQ Q s) : RQ Q (s.replaceWith op) := by
  apply rq_covers h
  unfold State.replaceWith
  exact covers_append (covers_append (covers_append (covers_append (covers_append (covers_append
    (covers_filter _ _) (covers_filter _ _)) (covers_idle _ op)) (covers_mergedBarrier _)) (covers_filter _ _))
    (covers_filter _ _)) (covers_filter _ _)

theorem rq_insertEvents (s : State H) (ev : Array H) (h : RQ Q s) : RQ Q (s.insertEvents ev) := by
  unfold State.insertEvents
  split
  · exact h
  · exact rq_covers h (covers_insertBefore _ rfl _)

theorem rq_runHead (s : State H) (r : Running H) (hr : ∀ P, r.replyPts? = some P → Q P) (h : RQ Q s) :
    RQ Q (s.runHead r) := by
  unfold State.runHead
  split
  · rename_i e rest hq
    intro x hx r' hr' P hP
    rcases List.mem_cons.mp hx with rfl | hx
    · simp at hr'; subst hr'; exact hr P hP
    · have h' : RQ Q s := h
      unfold RQ at h'; rw [hq] at h'; exact h' x (List.mem_cons_of_mem e hx) r' hr' P hP
  · exact h

theorem cq_effectForHead (s : State H) (r : Running H) (e : Effect H) (hr : ∀ P, r.replyPts? = some P → Q P)
    (he : ∀ t P, e = .resetAccount t P → Q P) (h : RQ Q s) : CQ Q (s.effectForHead r e) := by
  refine ⟨rq_runHead s r hr h, ?_⟩
  intro x hx
  simp [State.effectForHead] at hx
  subst hx; exact he

theorem cq_sendForHead (s : State H) (r : Request) (f : Nat) (h : RQ Q s) : CQ Q (s.sendForHead r f) :=
  cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cq_timerForHead (s : State H) (m : Nat) (h : RQ Q s) : CQ Q (s.timerForHead m) :=
  cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cq_commitForHead (s : State H) (p : WritePlan H) (a : AfterCommit H) (h : RQ Q s) :
    CQ Q (s.commitForHead p a) := cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cq_retryForHead (s : State H) (r : Request) (f : Nat) (h : RQ Q s) : CQ Q (s.retryForHead r f) :=
  cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cq_endChain (s : State H) (ev : Array H) (h : RQ Q s) : CQ Q (s.endChain ev) :=
  cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cq_finish (s : State H) (ev : Array H) (h : RQ Q s) : CQ Q (s.finish ev) := by
  refine ⟨rq_insertEvents s ev h, ?_⟩
  intro x hx t P hx'; simp [State.finish] at hx; subst hx; cases hx'

theorem cq_runPoll (s : State H) (h : RQ Q s) : CQ Q s.runPoll := by
  unfold State.runPoll
  have hc := cq_effectForHead { s with status := .catchingUp } (.readInputs ⟨s.nextToken⟩)
    (.readPollInputs ⟨s.nextToken⟩) (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
  refine ⟨hc.1, ?_⟩
  intro x hx t P hxe
  simp only [Array.mem_append] at hx
  rcases hx with hx | hx
  · split at hx
    · simp at hx; subst hx; cases hxe
    · simp at hx
  · exact hc.2 x hx t P hxe

theorem cq_runBatch (s : State H) (groups : Array (UpdateGroup H)) (sources : Array H) (h : RQ Q s) :
    CQ Q (s.runBatch groups sources) := by
  unfold State.runBatch
  split
  · exact cq_commitForHead s _ _ h
  · exact cq_runPoll _ (rq_replaceWith _ _ (rq_pop s h))

theorem cq_startPlain (s : State H) (h : RQ Q s) : CQ Q s.startPlain := by
  unfold State.startPlain
  split
  · split
    · exact cq_runPoll s h
    · exact cq_timerForHead s 0 h
    · exact cq_timerForHead s _ h
    · exact cq_runBatch s _ _ h
    · exact cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cq_none s h
  · exact cq_none s h

theorem cq_start (s : State H) (h : RQ Q s) : CQ Q s.start := by
  unfold State.start
  split
  · split
    · exact cq_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cq_startPlain _ (rq_append _ _ (rq_pop s h))
  · exact cq_startPlain s h

theorem cq_finish_start (s : State H) (ev : Array H) (h : RQ Q s) : CQ Q ((s.finish ev).andThen State.start) :=
  cq_andThen (cq_finish s ev h) cq_start

theorem cq_restart (s : State H) (ev : Array H) (h : RQ Q s) : CQ Q (s.restart ev) :=
  cq_start _ (rq_replaceWith _ _ (rq_insertEvents s ev h))

theorem cq_afterBatch (s : State H) (f : FollowUp) (h : RQ Q s) : CQ Q (s.afterBatch f) := by
  unfold State.afterBatch
  split
  · exact cq_start s h
  · exact cq_start _ (rq_append _ _ h)
  · exact cq_start _ (rq_replaceWith _ _ h)

/-! ### The rows the extension shares with the app -/

theorem cq_onLaunched (s : State H) (h : RQ Q s) : CQ Q s.onLaunched :=
  cq_start _ (rq_replaceWith _ _ h)

theorem cq_onPushed (s : State H) (g : Array (UpdateGroup H)) (src : H) (h : RQ Q s) : CQ Q (s.onPushed g src) :=
  cq_start _ (rq_covers h (covers_absorb g src s.queue))

theorem cq_onTimer (s : State H) (h : RQ Q s) : CQ Q s.onTimer := by
  unfold State.onTimer
  split
  · exact cq_start _ (rq_pushFront _ _ (rq_pop s h))
  · exact cq_start _ (rq_replaceWith _ _ (rq_pop s h))
  · exact cq_sendForHead s _ _ h
  · rename_i e t pts rest hq
    have hb : Q pts := h _ (hq ▸ List.mem_cons_self ..) _ rfl pts rfl
    exact cq_effectForHead s _ _ (fun P hP => by cases hP; exact hb) (fun _ P he => by cases he; exact hb) h
  · exact cq_none s h

theorem cq_onFirstLaunchCommitDone (s : State H) (st : Option AccountState) (f : Nat) (h : RQ Q s) :
    CQ Q (s.onFirstLaunchCommitDone st f) := by
  unfold State.onFirstLaunchCommitDone
  split
  · exact cq_start _ (rq_pushFront _ _ (rq_pop s h))
  · exact cq_retryForHead _ _ _ h

theorem cq_onResetDone (s : State H) (st : Option AccountState) (h : RQ Q s) : CQ Q (s.onResetDone st) := by
  unfold State.onResetDone
  split
  · exact cq_start _ (rq_pushFront _ _ (rq_pop s h))
  · exact cq_onFirstLaunchCommitDone s _ _ h
  · exact cq_none s h

/-- A first launch's reset runs to getState's pts, of which `Q` holds when it holds of the answer's. -/
theorem cq_onFirstPageAnswer (s : State H) (b : Token) (f : Nat) (a : Answer H)
    (ha : ∀ st, a = .firstPage st → Q st.pts) (h : RQ Q s) : CQ Q (s.onFirstPageAnswer b f a) := by
  unfold State.onFirstPageAnswer
  split
  · rename_i st
    exact cq_effectForHead s _ _ (fun P hP => by cases hP; exact ha st rfl) (fun _ _ he => by cases he) h
  · exact cq_retryForHead s _ _ h

theorem cq_onApplied_shared (s : State H) (after : AfterCommit H) (ev : Option H) (fp : Bool) (h : RQ Q s) :
    CQ Q (s.onApplied after ev fp) := by
  unfold State.onApplied
  split
  · exact cq_afterBatch _ _ (rq_insertEvents _ _ (rq_pop s h))
  · split
    · exact cq_start _ (rq_pushFront _ _ (rq_pop _ h))
    · exact cq_endChain _ _ h
  · exact cq_start _ (rq_insertEvents _ _ (rq_pop s h))

theorem cq_onNotWritten (s : State H) (after : AfterCommit H) (st : Option AccountState) (h : RQ Q s) :
    CQ Q (s.onNotWritten after st) := by
  unfold State.onNotWritten
  split
  · exact cq_restart _ _ (rq_pop s h)
  · exact cq_restart _ _ (rq_pop s h)
  · exact cq_start _ (rq_pop s h)

theorem cq_onCommitted (s : State H) (r : CommitResult H) (h : RQ Q s) : CQ Q (s.onCommitted r) := by
  unfold State.onCommitted
  split
  · exact cq_onApplied_shared s _ _ _ h
  · exact cq_onNotWritten s _ _ h
  · exact cq_onNotWritten s _ _ h
  · exact cq_none s h

theorem cq_onChainEnded (s : State H) (taken : Bool) (h : RQ Q s) : CQ Q (s.onChainEnded taken) := by
  unfold State.onChainEnded
  split
  · split
    · split
      · exact cq_finish_start _ _ (rq_pop s h)
      · exact cq_start _ (rq_insertEvents _ _ (rq_pop s h))
    · exact cq_finish_start _ _ (rq_pop s h)
  · exact cq_none s h

theorem cq_onChannelResetsEnded (s : State H) (ev : Option H) (h : RQ Q s) :
    CQ Q (s.onChannelResetsEnded ev) := by
  unfold State.onChannelResetsEnded
  split
  · exact cq_none _ h
  · split
    · exact cq_finish_start _ _ h
    · exact cq_none s h

theorem cq_onDispatched (s : State H) (inc : Option H) (h : RQ Q s) : CQ Q (s.onDispatched inc) := by
  unfold State.onDispatched
  split
  · apply cq_start
    exact rq_covers (rq_pop s h) (covers_map _ (fun e => by unfold Entry.withIncoming; split <;> rfl) _)
  · exact cq_none s h

theorem cq_onCustomDone (s : State H) (h : RQ Q s) : CQ Q s.onCustomDone := by
  unfold State.onCustomDone
  split
  · exact cq_start _ (rq_pop s h)
  · exact cq_none s h

theorem cq_onBarrierAdded (s : State H) (sub : Nat) (h : RQ Q s) : CQ Q (s.onBarrierAdded sub) := by
  unfold State.onBarrierAdded
  split
  · rename_i q hq; exact cq_none _ (rq_covers h (covers_joinBarrier sub _ _ hq))
  · exact cq_start _ (rq_append _ _ h)

theorem cq_onProbed (s : State H) (h : RQ Q s) : CQ Q s.onProbed := by
  unfold State.onProbed
  split
  · split
    · refine ⟨rq_pop s h, ?_⟩
      intro x hx t P hxe; simp at hx; subst hx; cases hxe
    · exact cq_start _ (rq_append _ _ (rq_pop s h))
  · exact cq_none s h

/-! ### The extension's own rows -/

theorem cq_extensionEnd (s : State H) (h : RQ Q s) : CQ Q s.extensionEnd :=
  cq_finish_start _ _ (rq_pop s h)

theorem cq_extensionOnPollInputs (s : State H) (i : PollInputs) (h : RQ Q s) : CQ Q (s.extensionOnPollInputs i) := by
  unfold State.extensionOnPollInputs
  split
  · split
    · exact cq_sendForHead _ _ _ h
    · exact cq_extensionEnd _ h
  · exact cq_none s h

theorem cq_extensionOnDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (f : Nat)
    (a : Answer H) (h : RQ Q s) : CQ Q (s.extensionOnDifferenceAnswer basis limit f a) := by
  unfold State.extensionOnDifferenceAnswer
  split
  · exact cq_extensionEnd s h
  · split
    · exact cq_commitForHead s _ _ h
    · split
      · exact cq_extensionEnd s h
      · exact cq_retryForHead s _ _ h

theorem cq_extensionOnAnswered (s : State H) (a : Answer H) (h : RQ Q s) : CQ Q (s.extensionOnAnswered a) := by
  unfold State.extensionOnAnswered
  split
  · exact cq_extensionOnDifferenceAnswer s _ _ _ _ h
  · exact cq_extensionEnd s h
  · exact cq_none s h

theorem cq_extensionOnCommitted (s : State H) (r : CommitResult H) (h : RQ Q s) :
    CQ Q (s.extensionOnCommitted r) := by
  unfold State.extensionOnCommitted
  split
  · split
    · exact cq_start _ (rq_pushFront _ _ (rq_pop _ h))
    · exact cq_extensionEnd _ h
  · exact cq_restart _ _ (rq_pop s h)
  · exact cq_restart _ _ (rq_pop s h)
  · exact cq_onCommitted s _ h

theorem cq_stepExtension (s : State H) (i : Input H) (h : RQ Q s) : CQ Q (s.stepExtension i) := by
  cases i with
  | pollInputs t inputs =>
    simp only [State.stepExtension]; split
    · exact cq_extensionOnPollInputs s _ h
    · exact cq_none s h
  | answered t answer =>
    simp only [State.stepExtension]; split
    · exact cq_extensionOnAnswered s _ h
    · exact cq_none s h
  | committed t result =>
    simp only [State.stepExtension]; split
    · exact cq_extensionOnCommitted s _ h
    · exact cq_none s h
  | launched => exact cq_onLaunched s h
  | storeChanged st => exact cq_none _ h
  | pushed g src => exact cq_onPushed s g src h
  | timerFired t =>
    simp only [State.stepExtension, State.step]; split
    · exact cq_onTimer s h
    · exact cq_none s h
  | resetDone t st =>
    simp only [State.stepExtension, State.step]; split
    · exact cq_onResetDone s st h
    · exact cq_none s h
  | dispatched t inc =>
    simp only [State.stepExtension, State.step]; split
    · exact cq_onDispatched s inc h
    · exact cq_none s h
  | chainEnded t taken =>
    simp only [State.stepExtension, State.step]; split
    · exact cq_onChainEnded s taken h
    · exact cq_none s h
  | channelResetsEnded ev => exact cq_onChannelResetsEnded s ev h
  | customAdded id => exact cq_start _ (rq_append _ _ h)
  | customDone t =>
    simp only [State.stepExtension, State.step]; split
    · exact cq_onCustomDone s h
    · exact cq_none s h
  | barrierAdded sub => exact cq_onBarrierAdded s sub h
  | barrierRemoved sub =>
    exact cq_none _ (rq_covers h (covers_map _ (fun e => by unfold Entry.withoutSubscriber; split <;> rfl) _))
  | probed t =>
    simp only [State.stepExtension, State.step]; split
    · exact cq_onProbed s h
    · exact cq_none s h
  | prebuiltAdded f => exact cq_start _ (rq_append _ _ h)


/-! ### The app's rows the extension does not reach -/

theorem cq_onTooLong (s : State H) (pts : Nat) (hb : Q pts) (h : RQ Q s) : CQ Q (s.onTooLong pts) := by
  unfold State.onTooLong
  exact cq_effectForHead _ _ _ (fun P hP => by cases hP; exact hb) (fun _ _ he => by cases he) h

theorem cq_onDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (f : Nat) (a : Answer H)
    (ha : ∀ P, a = .differenceTooLong P → Q P) (h : RQ Q s) : CQ Q (s.onDifferenceAnswer basis limit f a) := by
  unfold State.onDifferenceAnswer
  split
  · rename_i pts; exact cq_onTooLong s pts (ha pts rfl) h
  · split
    · exact cq_commitForHead s _ _ h
    · split
      · exact cq_endChain _ _ h
      · exact cq_retryForHead s _ _ h

/-- The answer's reply pts is bounded when the head waits for a getDifference. -/
theorem cq_onAnswered (s : State H) (a : Answer H)
    (ha : ∀ P, a = .differenceTooLong P → ∀ t basis limit f,
      (s.queue.head?).bind (·.running) = some (.request t (.getDifference basis limit) f) → Q P)
    (hs : ∀ st, a = .firstPage st → Q st.pts) (h : RQ Q s) :
    CQ Q (s.onAnswered a) := by
  unfold State.onAnswered
  split
  · rename_i op t basis limit f rest hq
    exact cq_onDifferenceAnswer s _ _ _ a (fun P hP => ha P hP t basis limit f (by rw [hq]; rfl)) h
  · exact cq_onFirstPageAnswer s _ _ _ hs h
  · exact cq_none s h

theorem cq_onPollInputs (s : State H) (i : PollInputs) (h : RQ Q s) : CQ Q (s.onPollInputs i) := by
  unfold State.onPollInputs
  split
  · split
    · exact cq_sendForHead _ _ _ h
    · exact cq_sendForHead _ _ _ h
  · exact cq_none s h

/-- The app's step keeps every reply pts with `Q`, given its too-long answers' have it. -/
theorem cq_step (s : State H) (i : Input H)
    (hi : ∀ t P, i = .answered t (.differenceTooLong P) → ∀ t' basis limit f,
      (s.queue.head?).bind (·.running) = some (.request t' (.getDifference basis limit) f) → Q P)
    (hs : ∀ t st, i = .answered t (.firstPage st) → Q st.pts)
    (h : RQ Q s) : CQ Q (s.step i) := by
  cases i with
  | pollInputs t inputs =>
    simp only [State.step]; split
    · exact cq_onPollInputs s _ h
    · exact cq_none s h
  | answered t answer =>
    simp only [State.step]; split
    · exact cq_onAnswered s _ (fun P hP => hi t P (by rw [hP])) (fun st hst => hs t st (by rw [hst])) h
    · exact cq_none s h
  | committed t result =>
    simp only [State.step]; split
    · exact cq_onCommitted s _ h
    · exact cq_none s h
  | launched => exact cq_onLaunched s h
  | storeChanged st => exact cq_none _ h
  | pushed g src => exact cq_onPushed s g src h
  | timerFired t =>
    simp only [State.step]; split
    · exact cq_onTimer s h
    · exact cq_none s h
  | resetDone t st =>
    simp only [State.step]; split
    · exact cq_onResetDone s st h
    · exact cq_none s h
  | dispatched t inc =>
    simp only [State.step]; split
    · exact cq_onDispatched s inc h
    · exact cq_none s h
  | chainEnded t taken =>
    simp only [State.step]; split
    · exact cq_onChainEnded s taken h
    · exact cq_none s h
  | channelResetsEnded ev => exact cq_onChannelResetsEnded s ev h
  | customAdded id => exact cq_start _ (rq_append _ _ h)
  | customDone t =>
    simp only [State.step]; split
    · exact cq_onCustomDone s h
    · exact cq_none s h
  | barrierAdded sub => exact cq_onBarrierAdded s sub h
  | barrierRemoved sub =>
    exact cq_none _ (rq_covers h (covers_map _ (fun e => by unfold Entry.withoutSubscriber; split <;> rfl) _))
  | probed t =>
    simp only [State.step]; split
    · exact cq_onProbed s h
    · exact cq_none s h
  | prebuiltAdded f => exact cq_start _ (rq_append _ _ h)

theorem rq_initial (policy : Policy) : RQ Q (initial policy : State H) := by
  intro x hx; simp [initial] at hx

end SyncCore.Account.ReplyQProofs
