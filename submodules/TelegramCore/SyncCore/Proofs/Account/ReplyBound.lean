import Proofs.Account.Extension

/-! Every reset the account machine waits for or runs is to a reply pts no larger than a bound `B`, given that every
`differenceTooLong` it is answered carries one (`cb_step`, `cb_stepExtension`). The world takes `B` to be the server's
pts: a reset's write then never installs a pts the server has not reached, which the reset's lemma (`resetH`) needs.
As `Extension.lean`: only `runHead` makes an entry run, so each row has only to say what it starts. -/

namespace SyncCore.Account.ReplyProofs

open SyncCore SyncCore.Account SyncCore.Account.ExtensionProofs

variable {H : Type} {B : Nat}

/-- The reply pts a reset's wait or a reset holds; a first launch's reset, getState's pts it installs (M8a). -/
def _root_.SyncCore.Account.Running.replyPts? : Running H → Option Nat
  | .resetWait _ P | .reset _ P => some P
  | .firstLaunchCommit _ _ st _ => some st.pts
  | _ => none

/-! ### States -/

/-- Every running reset's wait and every running reset holds a reply pts at most `B`. -/
def RB (B : Nat) (s : State H) : Prop := ∀ e ∈ s.queue, ∀ r, e.running = some r → ∀ P, r.replyPts? = some P → P ≤ B

/-- The step's state keeps the bound and every reset it starts is to a pts at most `B`. -/
def CB (B : Nat) (st : Stepped H) : Prop := RB B st.state ∧ ∀ e ∈ st.effects, ∀ t P, e = .resetAccount t P → P ≤ B

theorem rb_covers {s s' : State H} (h : RB B s) (hc : Covers s.queue s'.queue) : RB B s' := by
  intro x hx r hr P hP
  rcases hc x hx with hn | ⟨y, hy, he⟩
  · rw [hn] at hr; cases hr
  · exact h y hy r (he.trans hr) P hP

theorem cb_none (s : State H) (h : RB B s) : CB B (Stepped.none s) := ⟨h, by intro e he; simp [Stepped.none] at he⟩

theorem cb_andThen {st : Stepped H} {next : State H → Stepped H} (h : CB B st)
    (hn : ∀ s, RB B s → CB B (next s)) : CB B (st.andThen next) := by
  refine ⟨(hn _ h.1).1, ?_⟩
  intro e he t P hte
  simp only [Stepped.andThen, Array.mem_append] at he
  rcases he with he | he
  · exact h.2 e he t P hte
  · exact (hn _ h.1).2 e he t P hte

theorem rb_pop (s : State H) (h : RB B s) : RB B s.pop :=
  rb_covers h (covers_sub fun _ hx => List.mem_of_mem_drop hx)

theorem rb_pushFront (s : State H) (op : Op H) (h : RB B s) : RB B (s.pushFront op) := by
  intro x hx r hr P hP
  rcases List.mem_cons.mp hx with rfl | hx
  · cases hr
  · exact h x hx r hr P hP

theorem rb_append (s : State H) (op : Op H) (h : RB B s) : RB B (s.append op) :=
  rb_covers h (covers_append (covers_refl _) (covers_idle _ op))

theorem rb_replaceWith (s : State H) (op : Op H) (h : RB B s) : RB B (s.replaceWith op) := by
  apply rb_covers h
  unfold State.replaceWith
  exact covers_append (covers_append (covers_append (covers_append (covers_append (covers_append
    (covers_filter _ _) (covers_filter _ _)) (covers_idle _ op)) (covers_mergedBarrier _)) (covers_filter _ _))
    (covers_filter _ _)) (covers_filter _ _)

theorem rb_insertEvents (s : State H) (ev : Array H) (h : RB B s) : RB B (s.insertEvents ev) := by
  unfold State.insertEvents
  split
  · exact h
  · exact rb_covers h (covers_insertBefore _ rfl _)

theorem rb_runHead (s : State H) (r : Running H) (hr : ∀ P, r.replyPts? = some P → P ≤ B) (h : RB B s) :
    RB B (s.runHead r) := by
  unfold State.runHead
  split
  · rename_i e rest hq
    intro x hx r' hr' P hP
    rcases List.mem_cons.mp hx with rfl | hx
    · simp at hr'; subst hr'; exact hr P hP
    · have h' : RB B s := h
      unfold RB at h'; rw [hq] at h'; exact h' x (List.mem_cons_of_mem e hx) r' hr' P hP
  · exact h

theorem cb_effectForHead (s : State H) (r : Running H) (e : Effect H) (hr : ∀ P, r.replyPts? = some P → P ≤ B)
    (he : ∀ t P, e = .resetAccount t P → P ≤ B) (h : RB B s) : CB B (s.effectForHead r e) := by
  refine ⟨rb_runHead s r hr h, ?_⟩
  intro x hx
  simp [State.effectForHead] at hx
  subst hx; exact he

theorem cb_sendForHead (s : State H) (r : Request) (f : Nat) (h : RB B s) : CB B (s.sendForHead r f) :=
  cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cb_timerForHead (s : State H) (m : Nat) (h : RB B s) : CB B (s.timerForHead m) :=
  cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cb_commitForHead (s : State H) (p : WritePlan H) (a : AfterCommit H) (h : RB B s) :
    CB B (s.commitForHead p a) := cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cb_retryForHead (s : State H) (r : Request) (f : Nat) (h : RB B s) : CB B (s.retryForHead r f) :=
  cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cb_endChain (s : State H) (ev : Array H) (h : RB B s) : CB B (s.endChain ev) :=
  cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h

theorem cb_finish (s : State H) (ev : Array H) (h : RB B s) : CB B (s.finish ev) := by
  refine ⟨rb_insertEvents s ev h, ?_⟩
  intro x hx t P hx'; simp [State.finish] at hx; subst hx; cases hx'

theorem cb_runPoll (s : State H) (h : RB B s) : CB B s.runPoll := by
  unfold State.runPoll
  have hc := cb_effectForHead { s with status := .catchingUp } (.readInputs ⟨s.nextToken⟩)
    (.readPollInputs ⟨s.nextToken⟩) (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
  refine ⟨hc.1, ?_⟩
  intro x hx t P hxe
  simp only [Array.mem_append] at hx
  rcases hx with hx | hx
  · split at hx
    · simp at hx; subst hx; cases hxe
    · simp at hx
  · exact hc.2 x hx t P hxe

theorem cb_runBatch (s : State H) (groups : Array (UpdateGroup H)) (sources : Array H) (h : RB B s) :
    CB B (s.runBatch groups sources) := by
  unfold State.runBatch
  split
  · exact cb_commitForHead s _ _ h
  · exact cb_runPoll _ (rb_replaceWith _ _ (rb_pop s h))

theorem cb_startPlain (s : State H) (h : RB B s) : CB B s.startPlain := by
  unfold State.startPlain
  split
  · split
    · exact cb_runPoll s h
    · exact cb_timerForHead s 0 h
    · exact cb_timerForHead s _ h
    · exact cb_runBatch s _ _ h
    · exact cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cb_none s h
  · exact cb_none s h

theorem cb_start (s : State H) (h : RB B s) : CB B s.start := by
  unfold State.start
  split
  · split
    · exact cb_effectForHead s _ _ (fun _ hP => by cases hP) (fun _ _ he => by cases he) h
    · exact cb_startPlain _ (rb_append _ _ (rb_pop s h))
  · exact cb_startPlain s h

theorem cb_finish_start (s : State H) (ev : Array H) (h : RB B s) : CB B ((s.finish ev).andThen State.start) :=
  cb_andThen (cb_finish s ev h) cb_start

theorem cb_restart (s : State H) (ev : Array H) (h : RB B s) : CB B (s.restart ev) :=
  cb_start _ (rb_replaceWith _ _ (rb_insertEvents s ev h))

theorem cb_afterBatch (s : State H) (f : FollowUp) (h : RB B s) : CB B (s.afterBatch f) := by
  unfold State.afterBatch
  split
  · exact cb_start s h
  · exact cb_start _ (rb_append _ _ h)
  · exact cb_start _ (rb_replaceWith _ _ h)

/-! ### The rows the extension shares with the app -/

theorem cb_onLaunched (s : State H) (h : RB B s) : CB B s.onLaunched :=
  cb_start _ (rb_replaceWith _ _ h)

theorem cb_onPushed (s : State H) (g : Array (UpdateGroup H)) (src : H) (h : RB B s) : CB B (s.onPushed g src) :=
  cb_start _ (rb_covers h (covers_absorb g src s.queue))

theorem cb_onTimer (s : State H) (h : RB B s) : CB B s.onTimer := by
  unfold State.onTimer
  split
  · exact cb_start _ (rb_pushFront _ _ (rb_pop s h))
  · exact cb_start _ (rb_replaceWith _ _ (rb_pop s h))
  · exact cb_sendForHead s _ _ h
  · rename_i e t pts rest hq
    have hb : pts ≤ B := h _ (hq ▸ List.mem_cons_self ..) _ rfl pts rfl
    exact cb_effectForHead s _ _ (fun P hP => by cases hP; exact hb) (fun _ P he => by cases he; exact hb) h
  · exact cb_none s h

theorem cb_onFirstLaunchCommitDone (s : State H) (st : Option AccountState) (f : Nat) (h : RB B s) :
    CB B (s.onFirstLaunchCommitDone st f) := by
  unfold State.onFirstLaunchCommitDone
  split
  · exact cb_start _ (rb_pushFront _ _ (rb_pop s h))
  · exact cb_retryForHead _ _ _ h

theorem cb_onResetDone (s : State H) (st : Option AccountState) (h : RB B s) : CB B (s.onResetDone st) := by
  unfold State.onResetDone
  split
  · exact cb_start _ (rb_pushFront _ _ (rb_pop s h))
  · exact cb_onFirstLaunchCommitDone s _ _ h
  · exact cb_none s h

/-- A first launch's reset runs to getState's pts, at most `B` when the answer's is. -/
theorem cb_onFirstPageAnswer (s : State H) (b : Token) (f : Nat) (a : Answer H)
    (ha : ∀ st, a = .firstPage st → st.pts ≤ B) (h : RB B s) : CB B (s.onFirstPageAnswer b f a) := by
  unfold State.onFirstPageAnswer
  split
  · rename_i st
    exact cb_effectForHead s _ _ (fun P hP => by cases hP; exact ha st rfl) (fun _ _ he => by cases he) h
  · exact cb_retryForHead s _ _ h

theorem cb_onApplied_shared (s : State H) (after : AfterCommit H) (ev : Option H) (fp : Bool) (h : RB B s) :
    CB B (s.onApplied after ev fp) := by
  unfold State.onApplied
  split
  · exact cb_afterBatch _ _ (rb_insertEvents _ _ (rb_pop s h))
  · split
    · exact cb_start _ (rb_pushFront _ _ (rb_pop _ h))
    · exact cb_endChain _ _ h
  · exact cb_start _ (rb_insertEvents _ _ (rb_pop s h))

theorem cb_onNotWritten (s : State H) (after : AfterCommit H) (st : Option AccountState) (h : RB B s) :
    CB B (s.onNotWritten after st) := by
  unfold State.onNotWritten
  split
  · exact cb_restart _ _ (rb_pop s h)
  · exact cb_restart _ _ (rb_pop s h)
  · exact cb_start _ (rb_pop s h)

theorem cb_onCommitted (s : State H) (r : CommitResult H) (h : RB B s) : CB B (s.onCommitted r) := by
  unfold State.onCommitted
  split
  · exact cb_onApplied_shared s _ _ _ h
  · exact cb_onNotWritten s _ _ h
  · exact cb_onNotWritten s _ _ h
  · exact cb_none s h

theorem cb_onChainEnded (s : State H) (taken : Bool) (h : RB B s) : CB B (s.onChainEnded taken) := by
  unfold State.onChainEnded
  split
  · split
    · split
      · exact cb_finish_start _ _ (rb_pop s h)
      · exact cb_start _ (rb_insertEvents _ _ (rb_pop s h))
    · exact cb_finish_start _ _ (rb_pop s h)
  · exact cb_none s h

theorem cb_onChannelResetsEnded (s : State H) (ev : Option H) (h : RB B s) :
    CB B (s.onChannelResetsEnded ev) := by
  unfold State.onChannelResetsEnded
  split
  · exact cb_none _ h
  · split
    · exact cb_finish_start _ _ h
    · exact cb_none s h

theorem cb_onDispatched (s : State H) (inc : Option H) (h : RB B s) : CB B (s.onDispatched inc) := by
  unfold State.onDispatched
  split
  · apply cb_start
    exact rb_covers (rb_pop s h) (covers_map _ (fun e => by unfold Entry.withIncoming; split <;> rfl) _)
  · exact cb_none s h

theorem cb_onCustomDone (s : State H) (h : RB B s) : CB B s.onCustomDone := by
  unfold State.onCustomDone
  split
  · exact cb_start _ (rb_pop s h)
  · exact cb_none s h

theorem cb_onBarrierAdded (s : State H) (sub : Nat) (h : RB B s) : CB B (s.onBarrierAdded sub) := by
  unfold State.onBarrierAdded
  split
  · rename_i q hq; exact cb_none _ (rb_covers h (covers_joinBarrier sub _ _ hq))
  · exact cb_start _ (rb_append _ _ h)

theorem cb_onProbed (s : State H) (h : RB B s) : CB B s.onProbed := by
  unfold State.onProbed
  split
  · split
    · refine ⟨rb_pop s h, ?_⟩
      intro x hx t P hxe; simp at hx; subst hx; cases hxe
    · exact cb_start _ (rb_append _ _ (rb_pop s h))
  · exact cb_none s h

/-! ### The extension's own rows -/

theorem cb_extensionEnd (s : State H) (h : RB B s) : CB B s.extensionEnd :=
  cb_finish_start _ _ (rb_pop s h)

theorem cb_extensionOnPollInputs (s : State H) (i : PollInputs) (h : RB B s) : CB B (s.extensionOnPollInputs i) := by
  unfold State.extensionOnPollInputs
  split
  · split
    · exact cb_sendForHead _ _ _ h
    · exact cb_extensionEnd _ h
  · exact cb_none s h

theorem cb_extensionOnDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (f : Nat)
    (a : Answer H) (h : RB B s) : CB B (s.extensionOnDifferenceAnswer basis limit f a) := by
  unfold State.extensionOnDifferenceAnswer
  split
  · exact cb_extensionEnd s h
  · split
    · exact cb_commitForHead s _ _ h
    · split
      · exact cb_extensionEnd s h
      · exact cb_retryForHead s _ _ h

theorem cb_extensionOnAnswered (s : State H) (a : Answer H) (h : RB B s) : CB B (s.extensionOnAnswered a) := by
  unfold State.extensionOnAnswered
  split
  · exact cb_extensionOnDifferenceAnswer s _ _ _ _ h
  · exact cb_extensionEnd s h
  · exact cb_none s h

theorem cb_extensionOnCommitted (s : State H) (r : CommitResult H) (h : RB B s) :
    CB B (s.extensionOnCommitted r) := by
  unfold State.extensionOnCommitted
  split
  · split
    · exact cb_start _ (rb_pushFront _ _ (rb_pop _ h))
    · exact cb_extensionEnd _ h
  · exact cb_restart _ _ (rb_pop s h)
  · exact cb_restart _ _ (rb_pop s h)
  · exact cb_onCommitted s _ h

theorem cb_stepExtension (s : State H) (i : Input H) (h : RB B s) : CB B (s.stepExtension i) := by
  cases i with
  | pollInputs t inputs =>
    simp only [State.stepExtension]; split
    · exact cb_extensionOnPollInputs s _ h
    · exact cb_none s h
  | answered t answer =>
    simp only [State.stepExtension]; split
    · exact cb_extensionOnAnswered s _ h
    · exact cb_none s h
  | committed t result =>
    simp only [State.stepExtension]; split
    · exact cb_extensionOnCommitted s _ h
    · exact cb_none s h
  | launched => exact cb_onLaunched s h
  | storeChanged st => exact cb_none _ h
  | pushed g src => exact cb_onPushed s g src h
  | timerFired t =>
    simp only [State.stepExtension, State.step]; split
    · exact cb_onTimer s h
    · exact cb_none s h
  | resetDone t st =>
    simp only [State.stepExtension, State.step]; split
    · exact cb_onResetDone s st h
    · exact cb_none s h
  | dispatched t inc =>
    simp only [State.stepExtension, State.step]; split
    · exact cb_onDispatched s inc h
    · exact cb_none s h
  | chainEnded t taken =>
    simp only [State.stepExtension, State.step]; split
    · exact cb_onChainEnded s taken h
    · exact cb_none s h
  | channelResetsEnded ev => exact cb_onChannelResetsEnded s ev h
  | customAdded id => exact cb_start _ (rb_append _ _ h)
  | customDone t =>
    simp only [State.stepExtension, State.step]; split
    · exact cb_onCustomDone s h
    · exact cb_none s h
  | barrierAdded sub => exact cb_onBarrierAdded s sub h
  | barrierRemoved sub =>
    exact cb_none _ (rb_covers h (covers_map _ (fun e => by unfold Entry.withoutSubscriber; split <;> rfl) _))
  | probed t =>
    simp only [State.stepExtension, State.step]; split
    · exact cb_onProbed s h
    · exact cb_none s h
  | prebuiltAdded f => exact cb_start _ (rb_append _ _ h)


/-! ### The app's rows the extension does not reach -/

theorem cb_onTooLong (s : State H) (pts : Nat) (hb : pts ≤ B) (h : RB B s) : CB B (s.onTooLong pts) := by
  unfold State.onTooLong
  exact cb_effectForHead _ _ _ (fun P hP => by cases hP; exact hb) (fun _ _ he => by cases he) h

theorem cb_onDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (f : Nat) (a : Answer H)
    (ha : ∀ P, a = .differenceTooLong P → P ≤ B) (h : RB B s) : CB B (s.onDifferenceAnswer basis limit f a) := by
  unfold State.onDifferenceAnswer
  split
  · rename_i pts; exact cb_onTooLong s pts (ha pts rfl) h
  · split
    · exact cb_commitForHead s _ _ h
    · split
      · exact cb_endChain _ _ h
      · exact cb_retryForHead s _ _ h

/-- The answer's reply pts is bounded when the head waits for a getDifference. -/
theorem cb_onAnswered (s : State H) (a : Answer H)
    (ha : ∀ P, a = .differenceTooLong P → ∀ t basis limit f,
      (s.queue.head?).bind (·.running) = some (.request t (.getDifference basis limit) f) → P ≤ B)
    (hs : ∀ st, a = .firstPage st → st.pts ≤ B) (h : RB B s) :
    CB B (s.onAnswered a) := by
  unfold State.onAnswered
  split
  · rename_i op t basis limit f rest hq
    exact cb_onDifferenceAnswer s _ _ _ a (fun P hP => ha P hP t basis limit f (by rw [hq]; rfl)) h
  · exact cb_onFirstPageAnswer s _ _ _ hs h
  · exact cb_none s h

theorem cb_onPollInputs (s : State H) (i : PollInputs) (h : RB B s) : CB B (s.onPollInputs i) := by
  unfold State.onPollInputs
  split
  · split
    · exact cb_sendForHead _ _ _ h
    · exact cb_sendForHead _ _ _ h
  · exact cb_none s h

/-- The app's step keeps every reply pts at most `B`, given its too-long answers' and getState answers' are. -/
theorem cb_step (s : State H) (i : Input H)
    (hi : ∀ t P, i = .answered t (.differenceTooLong P) → ∀ t' basis limit f,
      (s.queue.head?).bind (·.running) = some (.request t' (.getDifference basis limit) f) → P ≤ B)
    (hs : ∀ t st, i = .answered t (.firstPage st) → st.pts ≤ B)
    (h : RB B s) : CB B (s.step i) := by
  cases i with
  | pollInputs t inputs =>
    simp only [State.step]; split
    · exact cb_onPollInputs s _ h
    · exact cb_none s h
  | answered t answer =>
    simp only [State.step]; split
    · exact cb_onAnswered s _ (fun P hP => hi t P (by rw [hP])) (fun st hst => hs t st (by rw [hst])) h
    · exact cb_none s h
  | committed t result =>
    simp only [State.step]; split
    · exact cb_onCommitted s _ h
    · exact cb_none s h
  | launched => exact cb_onLaunched s h
  | storeChanged st => exact cb_none _ h
  | pushed g src => exact cb_onPushed s g src h
  | timerFired t =>
    simp only [State.step]; split
    · exact cb_onTimer s h
    · exact cb_none s h
  | resetDone t st =>
    simp only [State.step]; split
    · exact cb_onResetDone s st h
    · exact cb_none s h
  | dispatched t inc =>
    simp only [State.step]; split
    · exact cb_onDispatched s inc h
    · exact cb_none s h
  | chainEnded t taken =>
    simp only [State.step]; split
    · exact cb_onChainEnded s taken h
    · exact cb_none s h
  | channelResetsEnded ev => exact cb_onChannelResetsEnded s ev h
  | customAdded id => exact cb_start _ (rb_append _ _ h)
  | customDone t =>
    simp only [State.step]; split
    · exact cb_onCustomDone s h
    · exact cb_none s h
  | barrierAdded sub => exact cb_onBarrierAdded s sub h
  | barrierRemoved sub =>
    exact cb_none _ (rb_covers h (covers_map _ (fun e => by unfold Entry.withoutSubscriber; split <;> rfl) _))
  | probed t =>
    simp only [State.step]; split
    · exact cb_onProbed s h
    · exact cb_none s h
  | prebuiltAdded f => exact cb_start _ (rb_append _ _ h)

theorem rb_initial (policy : Policy) : RB B (initial policy : State H) := by
  intro x hx; simp [initial] at hx

end SyncCore.Account.ReplyProofs
