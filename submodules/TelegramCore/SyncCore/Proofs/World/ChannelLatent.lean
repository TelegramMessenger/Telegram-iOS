import SyncCore.Account.Step

/-! The account core's channel-reset context (M3 Task 4): only the chain's end and the context's end change it
(`cr_step`). The world's measure keeps a latent unit while the core awaits the context, which the chain's end taken
pays and the context's end spends on its status effect. -/

namespace SyncCore.Account

variable {H : Type}

/-- `r` leaves the channel-reset context as `s` had it. -/
def CR (s : State H) (r : Stepped H) : Prop := r.state.channelResets = s.channelResets

theorem cr_none (s : State H) : CR s (Stepped.none s) := rfl

theorem cr_base {s s' : State H} {r : Stepped H} (h : s'.channelResets = s.channelResets) (hr : CR s' r) : CR s r :=
  hr.trans h

theorem cr_andThen {s : State H} {r : Stepped H} {next : State H → Stepped H} (h1 : CR s r)
    (h2 : CR r.state (next r.state)) : CR s (r.andThen next) := h2.trans h1

theorem runHead_cr (s : State H) (r : Running H) : (s.runHead r).channelResets = s.channelResets := by
  unfold State.runHead; split <;> rfl

theorem cr_effectForHead (s : State H) (r : Running H) (e : Effect H) : CR s (s.effectForHead r e) :=
  runHead_cr s r

theorem pop_cr (s : State H) : s.pop.channelResets = s.channelResets := rfl
theorem pushFront_cr (s : State H) (op : Op H) : (s.pushFront op).channelResets = s.channelResets := rfl
theorem append_cr (s : State H) (op : Op H) : (s.append op).channelResets = s.channelResets := rfl
theorem replaceWith_cr (s : State H) (op : Op H) : (s.replaceWith op).channelResets = s.channelResets := rfl
theorem insertEvents_cr (s : State H) (ev : Array H) : (s.insertEvents ev).channelResets = s.channelResets := by
  unfold State.insertEvents; split <;> rfl

theorem cr_finish (s : State H) (ev : Array H) : CR s (s.finish ev) := insertEvents_cr s ev

theorem cr_runPoll (s : State H) : CR s s.runPoll := runHead_cr _ _

theorem cr_runBatch (s : State H) (g : Array (UpdateGroup H)) (src : Array H) : CR s (s.runBatch g src) := by
  unfold State.runBatch; split
  · exact cr_effectForHead ..
  · exact cr_runPoll _

theorem cr_startPlain (s : State H) : CR s s.startPlain := by
  unfold State.startPlain; split
  · split
    · exact cr_runPoll _
    · exact cr_effectForHead ..
    · exact cr_effectForHead ..
    · exact cr_runBatch ..
    · exact cr_effectForHead ..
    · exact cr_effectForHead ..
    · exact cr_effectForHead ..
    · exact cr_none _
  · exact cr_none _

theorem cr_start (s : State H) : CR s s.start := by
  unfold State.start; split
  · split
    · exact cr_effectForHead ..
    · exact cr_startPlain _
  · exact cr_startPlain _

theorem cr_onLaunched (s : State H) : CR s s.onLaunched := cr_start _

theorem cr_onPushed (s : State H) (g : Array (UpdateGroup H)) (src : H) : CR s (s.onPushed g src) := cr_start _

theorem cr_onPollInputs (s : State H) (i : PollInputs) : CR s (s.onPollInputs i) := by
  unfold State.onPollInputs; split
  · split
    · exact cr_effectForHead ..
    · exact cr_effectForHead ..
  · exact cr_none _

theorem cr_onTimer (s : State H) : CR s s.onTimer := by
  unfold State.onTimer; split
  · exact cr_start _
  · exact cr_start _
  · exact cr_effectForHead ..
  · exact cr_effectForHead ..
  · exact cr_none _

theorem cr_endChain (s : State H) (ev : Array H) : CR s (s.endChain ev) := cr_effectForHead ..

theorem cr_onDifferenceAnswer (s : State H) (b : AccountState) (l : Option Nat) (f : Nat) (a : Answer H) :
    CR s (s.onDifferenceAnswer b l f a) := by
  unfold State.onDifferenceAnswer State.onTooLong; split
  · exact cr_effectForHead ..
  · split
    · exact cr_effectForHead ..
    · split
      · exact cr_endChain ..
      · exact cr_effectForHead ..

theorem cr_onFirstPageAnswer (s : State H) (b : Token) (f : Nat) (a : Answer H) :
    CR s (s.onFirstPageAnswer b f a) := by
  unfold State.onFirstPageAnswer; split
  · exact cr_effectForHead ..
  · exact cr_effectForHead ..

theorem cr_onAnswered (s : State H) (a : Answer H) : CR s (s.onAnswered a) := by
  unfold State.onAnswered; split
  · exact cr_onDifferenceAnswer ..
  · exact cr_onFirstPageAnswer ..
  · exact cr_none _

theorem cr_onFirstLaunchCommitDone (s : State H) (st : Option AccountState) (f : Nat) :
    CR s (s.onFirstLaunchCommitDone st f) := by
  unfold State.onFirstLaunchCommitDone; split
  · exact cr_start _
  · exact cr_effectForHead ..

theorem cr_onResetDone (s : State H) (st : Option AccountState) : CR s (s.onResetDone st) := by
  unfold State.onResetDone; split
  · exact cr_start _
  · exact cr_onFirstLaunchCommitDone ..
  · exact cr_none _

theorem cr_restart (s : State H) (ev : Array H) : CR s (s.restart ev) :=
  cr_base (insertEvents_cr s ev) (cr_start _)

theorem cr_afterBatch (s : State H) (f : FollowUp) : CR s (s.afterBatch f) := by
  unfold State.afterBatch; split <;> exact cr_start _

theorem cr_onApplied (s : State H) (a : AfterCommit H) (ev : Option H) (fp : Bool) : CR s (s.onApplied a ev fp) := by
  cases a with
  | batch f st => simp only [State.onApplied]; apply Eq.trans (cr_afterBatch _ _); exact insertEvents_cr _ _
  | difference isSlice gathered st =>
    cases isSlice
    · simp only [State.onApplied, Bool.false_eq_true, ↓reduceIte]
      exact cr_endChain ({ s with stored := some st, resets := 0 } : State H) _
    · simp only [State.onApplied, ↓reduceIte]; exact cr_start _
  | prebuilt => simp only [State.onApplied]; apply Eq.trans (cr_start _); exact insertEvents_cr _ _

theorem cr_onNotWritten (s : State H) (a : AfterCommit H) (st : Option AccountState) : CR s (s.onNotWritten a st) := by
  cases a with
  | batch => simp only [State.onNotWritten]; apply Eq.trans (cr_restart _ _); rfl
  | difference => simp only [State.onNotWritten]; apply Eq.trans (cr_restart _ _); rfl
  | prebuilt => simp only [State.onNotWritten]; apply Eq.trans (cr_start _); rfl

theorem cr_onCommitted (s : State H) (r : CommitResult H) : CR s (s.onCommitted r) := by
  unfold State.onCommitted; split
  · exact cr_onApplied ..
  · exact cr_onNotWritten ..
  · exact cr_onNotWritten ..
  · exact cr_none _

theorem cr_onDispatched (s : State H) (inc : Option H) : CR s (s.onDispatched inc) := by
  unfold State.onDispatched; split
  · exact cr_start _
  · exact cr_none _

theorem cr_onCustomDone (s : State H) : CR s s.onCustomDone := by
  unfold State.onCustomDone; split
  · exact cr_start _
  · exact cr_none _

theorem cr_onBarrierAdded (s : State H) (sub : Nat) : CR s (s.onBarrierAdded sub) := by
  unfold State.onBarrierAdded; split
  · exact cr_none _
  · exact cr_start _

theorem cr_onProbed (s : State H) : CR s s.onProbed := by
  unfold State.onProbed; split
  · split
    · rfl
    · exact cr_start _
  · exact cr_none _

/-- Only the chain's end and the context's end change the channel-reset context. -/
theorem cr_step (s : State H) (i : Input H) (h1 : ∀ t tk, i ≠ .chainEnded t tk) (h2 : ∀ e, i ≠ .channelResetsEnded e) :
    CR s (s.step i) := by
  cases i with
  | launched => exact cr_onLaunched s
  | storeChanged st => rfl
  | pushed g src => exact cr_onPushed ..
  | pollInputs t inp => simp only [State.step]; split; exact cr_onPollInputs ..; exact cr_none _
  | answered t a => simp only [State.step]; split; exact cr_onAnswered ..; exact cr_none _
  | committed t r => simp only [State.step]; split; exact cr_onCommitted ..; exact cr_none _
  | timerFired t => simp only [State.step]; split; exact cr_onTimer ..; exact cr_none _
  | resetDone t st => simp only [State.step]; split; exact cr_onResetDone ..; exact cr_none _
  | dispatched t inc => simp only [State.step]; split; exact cr_onDispatched ..; exact cr_none _
  | chainEnded t tk => exact absurd rfl (h1 t tk)
  | channelResetsEnded e => exact absurd rfl (h2 e)
  | customAdded id => exact cr_start _
  | customDone t => simp only [State.step]; split; exact cr_onCustomDone ..; exact cr_none _
  | barrierAdded sub => exact cr_onBarrierAdded ..
  | barrierRemoved sub => rfl
  | probed t => simp only [State.step]; split; exact cr_onProbed ..; exact cr_none _
  | prebuiltAdded st => exact cr_start _

end SyncCore.Account
