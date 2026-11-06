import SyncCore.Account.Step

/-! The notification extension's machine never resets (the machine's half of `extension_never_resets`, design
section 7; the world's half is in `Proofs/World/`). Under `Policy.notificationExtension` no step emits
`waitBeforeReset` or `resetAccount`, and no entry ever runs a reset's wait or the reset, from `initial` on.

Only `runHead` makes an entry run; every other queue operation keeps, moves or drops entries, or adds idle ones
(`Covers`). So a queue with no reset running keeps none (`NoReset`), and each row only has to say which effect it
emits. -/

namespace SyncCore.Account.ExtensionProofs

open SyncCore SyncCore.Account

variable {H : Type}

def _root_.SyncCore.Account.Running.isReset : Running H → Bool
  | .resetWait .. | .reset .. => true
  | _ => false

def _root_.SyncCore.Account.Effect.isReset : Effect H → Bool
  | .waitBeforeReset .. | .resetAccount .. => true
  | _ => false

/-- No entry runs a reset's wait or the reset. -/
def NoReset (q : List (Entry H)) : Prop := ∀ e ∈ q, ∀ r, e.running = some r → r.isReset = false

/-- Every running entry of `q'` runs as some entry of `q` does. -/
def Covers (q q' : List (Entry H)) : Prop := ∀ x ∈ q', x.running = none ∨ ∃ y ∈ q, y.running = x.running

theorem noReset_of_covers {q q' : List (Entry H)} (h : NoReset q) (hc : Covers q q') : NoReset q' := by
  intro x hx r hr
  rcases hc x hx with hn | ⟨y, hy, he⟩
  · rw [hn] at hr; cases hr
  · exact h y hy r (he.trans hr)

theorem covers_refl (q : List (Entry H)) : Covers q q := fun x hx => .inr ⟨x, hx, rfl⟩

theorem covers_sub {q q' : List (Entry H)} (h : ∀ x ∈ q', x ∈ q) : Covers q q' := fun x hx => .inr ⟨x, h x hx, rfl⟩

theorem covers_append {q a b : List (Entry H)} (ha : Covers q a) (hb : Covers q b) : Covers q (a ++ b) := by
  intro x hx
  rcases List.mem_append.mp hx with hx | hx
  · exact ha x hx
  · exact hb x hx

theorem covers_idle (q : List (Entry H)) (op : Op H) : Covers q [{ op, running := none }] := by
  intro x hx; simp at hx; subst hx; exact .inl rfl

theorem covers_filter (q : List (Entry H)) (p : Entry H → Bool) : Covers q (q.filter p) :=
  covers_sub fun _ hx => (List.mem_filter.mp hx).1

theorem covers_mergedBarrier (q : List (Entry H)) : Covers q (mergedBarrier q) := by
  unfold mergedBarrier
  dsimp only
  split
  · intro x hx; cases hx
  · exact covers_idle q _

theorem covers_trans {a b c : List (Entry H)} (hab : Covers a b) (hbc : Covers b c) : Covers a c := by
  intro x hx
  rcases hbc x hx with hn | ⟨y, hy, he⟩
  · exact .inl hn
  · rcases hab y hy with hn | ⟨z, hz, he'⟩
    · exact .inl (he ▸ hn)
    · exact .inr ⟨z, hz, he'.trans he⟩

theorem covers_insertBefore (entry : Entry H) (he : entry.running = none) :
    ∀ q : List (Entry H), Covers q (insertBefore entry q)
  | [] => covers_idle [] entry.op |> fun h => by
      intro x hx; simp [insertBefore] at hx; subst hx; exact .inl he
  | e :: rest => by
    unfold insertBefore
    split
    · intro x hx
      rcases List.mem_cons.mp hx with rfl | hx
      · exact .inr ⟨x, List.mem_cons_self .., rfl⟩
      · rcases covers_insertBefore entry he rest x hx with hn | ⟨y, hy, hyx⟩
        · exact .inl hn
        · exact .inr ⟨y, List.mem_cons_of_mem e hy, hyx⟩
    · intro x hx
      rcases List.mem_cons.mp hx with rfl | hx
      · exact .inl he
      · exact .inr ⟨x, hx, rfl⟩

theorem covers_absorb (groups : Array (UpdateGroup H)) (source : H) :
    ∀ q : List (Entry H), Covers q (absorb q groups source)
  | [] => by intro x hx; simp [absorb] at hx; subst hx; exact .inl rfl
  | [e] => by
    unfold absorb
    split
    · intro x hx; simp at hx; subst hx; exact .inr ⟨e, List.mem_singleton_self e, rfl⟩
    · exact covers_refl _
    · intro x hx
      simp at hx
      rcases hx with rfl | rfl
      · exact .inr ⟨x, List.mem_singleton_self x, rfl⟩
      · exact .inl rfl
  | e :: f :: rest => by
    unfold absorb
    intro x hx
    rcases List.mem_cons.mp hx with rfl | hx
    · exact .inr ⟨x, List.mem_cons_self .., rfl⟩
    · rcases covers_absorb groups source (f :: rest) x hx with hn | ⟨y, hy, hyx⟩
      · exact .inl hn
      · exact .inr ⟨y, List.mem_cons_of_mem e hy, hyx⟩

theorem covers_map (f : Entry H → Entry H) (hf : ∀ e, (f e).running = e.running) (q : List (Entry H)) :
    Covers q (q.map f) := by
  intro x hx
  rcases List.mem_map.mp hx with ⟨y, hy, rfl⟩
  exact .inr ⟨y, hy, (hf y).symm⟩

theorem covers_joinBarrier (sub : Nat) : ∀ (q q' : List (Entry H)), joinBarrier sub q = some q' → Covers q q'
  | [], _, h => by simp [joinBarrier] at h
  | e :: rest, q', h => by
    unfold joinBarrier at h
    split at h
    · cases h
      intro x hx
      rcases List.mem_cons.mp hx with rfl | hx
      · exact .inr ⟨e, List.mem_cons_self .., rfl⟩
      · exact .inr ⟨x, List.mem_cons_of_mem e hx, rfl⟩
    · cases hj : joinBarrier sub rest with
      | none => simp [hj] at h
      | some r =>
        simp [hj] at h
        subst h
        intro x hx
        rcases List.mem_cons.mp hx with rfl | hx
        · exact .inr ⟨x, List.mem_cons_self .., rfl⟩
        · rcases covers_joinBarrier sub rest r hj x hx with hn | ⟨y, hy, hyx⟩
          · exact .inl hn
          · exact .inr ⟨y, List.mem_cons_of_mem e hy, hyx⟩

/-! ### States -/

def RF (s : State H) : Prop := NoReset s.queue

/-- The step's state has no reset running and it emits no reset. -/
def Clean (st : Stepped H) : Prop := RF st.state ∧ ∀ e ∈ st.effects, e.isReset = false

theorem rf_covers {s s' : State H} (h : RF s) (hc : Covers s.queue s'.queue) : RF s' := noReset_of_covers h hc

theorem clean_none (s : State H) (h : RF s) : Clean (Stepped.none s) := ⟨h, by simp [Stepped.none]⟩

theorem clean_andThen {st : Stepped H} {next : State H → Stepped H} (h : Clean st)
    (hn : ∀ s, RF s → Clean (next s)) : Clean (st.andThen next) := by
  refine ⟨(hn _ h.1).1, ?_⟩
  intro e he
  simp only [Stepped.andThen, Array.mem_append] at he
  rcases he with he | he
  · exact h.2 e he
  · exact (hn _ h.1).2 e he

theorem rf_pop (s : State H) (h : RF s) : RF s.pop :=
  rf_covers h (covers_sub fun _ hx => List.mem_of_mem_drop hx)

theorem rf_pushFront (s : State H) (op : Op H) (h : RF s) : RF (s.pushFront op) := by
  intro x hx r hr
  rcases List.mem_cons.mp hx with rfl | hx
  · cases hr
  · exact h x hx r hr

theorem rf_append (s : State H) (op : Op H) (h : RF s) : RF (s.append op) :=
  rf_covers h (covers_append (covers_refl _) (covers_idle _ op))

theorem rf_replaceWith (s : State H) (op : Op H) (h : RF s) : RF (s.replaceWith op) := by
  apply rf_covers h
  unfold State.replaceWith
  exact covers_append (covers_append (covers_append (covers_append (covers_append (covers_append
    (covers_filter _ _) (covers_filter _ _)) (covers_idle _ op)) (covers_mergedBarrier _)) (covers_filter _ _))
    (covers_filter _ _)) (covers_filter _ _)

theorem rf_insertEvents (s : State H) (ev : Array H) (h : RF s) : RF (s.insertEvents ev) := by
  unfold State.insertEvents
  split
  · exact h
  · exact rf_covers h (covers_insertBefore _ rfl _)

theorem rf_runHead (s : State H) (r : Running H) (hr : r.isReset = false) (h : RF s) : RF (s.runHead r) := by
  unfold State.runHead
  split
  · rename_i e rest hq
    intro x hx r' hr'
    rcases List.mem_cons.mp hx with rfl | hx
    · simp at hr'; subst hr'; exact hr
    · have h' : NoReset s.queue := h
      rw [hq] at h'; exact h' x (List.mem_cons_of_mem e hx) r' hr'
  · exact h

theorem clean_effectForHead (s : State H) (r : Running H) (e : Effect H) (hr : r.isReset = false)
    (he : e.isReset = false) (h : RF s) : Clean (s.effectForHead r e) := by
  refine ⟨rf_runHead s r hr h, ?_⟩
  intro x hx
  simp [State.effectForHead] at hx
  subst hx; exact he

theorem clean_sendForHead (s : State H) (r : Request) (f : Nat) (h : RF s) : Clean (s.sendForHead r f) :=
  clean_effectForHead s _ _ rfl rfl h

theorem clean_timerForHead (s : State H) (m : Nat) (h : RF s) : Clean (s.timerForHead m) :=
  clean_effectForHead s _ _ rfl rfl h

theorem clean_commitForHead (s : State H) (p : WritePlan H) (a : AfterCommit H) (h : RF s) :
    Clean (s.commitForHead p a) := clean_effectForHead s _ _ rfl rfl h

theorem clean_retryForHead (s : State H) (r : Request) (f : Nat) (h : RF s) : Clean (s.retryForHead r f) :=
  clean_effectForHead s _ _ rfl rfl h

theorem clean_endChain (s : State H) (ev : Array H) (h : RF s) : Clean (s.endChain ev) :=
  clean_effectForHead s _ _ rfl rfl h

theorem clean_finish (s : State H) (ev : Array H) (h : RF s) : Clean (s.finish ev) := by
  refine ⟨rf_insertEvents s ev h, ?_⟩
  intro x hx; simp [State.finish] at hx; subst hx; rfl

theorem clean_runPoll (s : State H) (h : RF s) : Clean s.runPoll := by
  unfold State.runPoll
  have hc := clean_effectForHead { s with status := .catchingUp } (.readInputs ⟨s.nextToken⟩)
    (.readPollInputs ⟨s.nextToken⟩) rfl rfl h
  refine ⟨hc.1, ?_⟩
  intro x hx
  simp only [Array.mem_append] at hx
  rcases hx with hx | hx
  · split at hx
    · simp at hx; subst hx; rfl
    · simp at hx
  · exact hc.2 x hx

theorem clean_runBatch (s : State H) (groups : Array (UpdateGroup H)) (sources : Array H) (h : RF s) :
    Clean (s.runBatch groups sources) := by
  unfold State.runBatch
  split
  · exact clean_commitForHead s _ _ h
  · exact clean_runPoll _ (rf_replaceWith _ _ (rf_pop s h))

theorem clean_startPlain (s : State H) (h : RF s) : Clean s.startPlain := by
  unfold State.startPlain
  split
  · split
    · exact clean_runPoll s h
    · exact clean_timerForHead s 0 h
    · exact clean_timerForHead s _ h
    · exact clean_runBatch s _ _ h
    · exact clean_effectForHead s _ _ rfl rfl h
    · exact clean_effectForHead s _ _ rfl rfl h
    · exact clean_effectForHead s _ _ rfl rfl h
    · exact clean_none s h
  · exact clean_none s h

theorem clean_start (s : State H) (h : RF s) : Clean s.start := by
  unfold State.start
  split
  · split
    · exact clean_effectForHead s _ _ rfl rfl h
    · exact clean_startPlain _ (rf_append _ _ (rf_pop s h))
  · exact clean_startPlain s h

theorem clean_finish_start (s : State H) (ev : Array H) (h : RF s) : Clean ((s.finish ev).andThen State.start) :=
  clean_andThen (clean_finish s ev h) clean_start

theorem clean_restart (s : State H) (ev : Array H) (h : RF s) : Clean (s.restart ev) :=
  clean_start _ (rf_replaceWith _ _ (rf_insertEvents s ev h))

theorem clean_afterBatch (s : State H) (f : FollowUp) (h : RF s) : Clean (s.afterBatch f) := by
  unfold State.afterBatch
  split
  · exact clean_start s h
  · exact clean_start _ (rf_append _ _ h)
  · exact clean_start _ (rf_replaceWith _ _ h)

/-! ### The rows the extension shares with the app -/

theorem clean_onLaunched (s : State H) (h : RF s) : Clean s.onLaunched :=
  clean_start _ (rf_replaceWith _ _ h)

theorem clean_onPushed (s : State H) (g : Array (UpdateGroup H)) (src : H) (h : RF s) : Clean (s.onPushed g src) :=
  clean_start _ (rf_covers h (covers_absorb g src s.queue))

theorem clean_onTimer (s : State H) (h : RF s) : Clean s.onTimer := by
  unfold State.onTimer
  split
  · exact clean_start _ (rf_pushFront _ _ (rf_pop s h))
  · exact clean_start _ (rf_replaceWith _ _ (rf_pop s h))
  · exact clean_sendForHead s _ _ h
  · rename_i e pts _ rest hq
    exact absurd (h _ (hq ▸ List.mem_cons_self ..) _ rfl) (by simp [Running.isReset])
  · exact clean_none s h

theorem clean_onResetDone (s : State H) (st : Option AccountState) (h : RF s) : Clean (s.onResetDone st) := by
  unfold State.onResetDone
  split
  · rename_i hq
    exact absurd (h _ (hq ▸ List.mem_cons_self ..) _ rfl) (by simp [Running.isReset])
  · exact clean_none s h

theorem clean_onGetStateAnswer (s : State H) (f : Nat) (a : Answer H) (h : RF s) : Clean (s.onGetStateAnswer f a) := by
  unfold State.onGetStateAnswer
  split
  · exact clean_commitForHead s _ _ h
  · exact clean_retryForHead s _ _ h

theorem clean_onApplied_shared (s : State H) (after : AfterCommit H) (ev : Option H) (fp : Bool) (h : RF s) :
    Clean (s.onApplied after ev fp) := by
  unfold State.onApplied
  split
  · exact clean_afterBatch _ _ (rf_insertEvents _ _ (rf_pop s h))
  · split
    · exact clean_start _ (rf_pushFront _ _ (rf_pop _ h))
    · exact clean_endChain _ _ h
  · exact clean_restart _ _ (rf_pop s h)
  · exact clean_start _ (rf_insertEvents _ _ (rf_pop s h))

theorem clean_onNotWritten (s : State H) (after : AfterCommit H) (st : Option AccountState) (h : RF s) :
    Clean (s.onNotWritten after st) := by
  unfold State.onNotWritten
  split
  · exact clean_restart _ _ (rf_pop s h)
  · exact clean_restart _ _ (rf_pop s h)
  · exact clean_restart _ _ (rf_pop s h)
  · exact clean_start _ (rf_pop s h)

theorem clean_onCommitted (s : State H) (r : CommitResult H) (h : RF s) : Clean (s.onCommitted r) := by
  unfold State.onCommitted
  split
  · exact clean_onApplied_shared s _ _ _ h
  · exact clean_onNotWritten s _ _ h
  · exact clean_onNotWritten s _ _ h
  · exact clean_none s h

theorem clean_onChainEnded (s : State H) (taken : Bool) (h : RF s) : Clean (s.onChainEnded taken) := by
  unfold State.onChainEnded
  split
  · split
    · split
      · exact clean_finish_start _ _ (rf_pop s h)
      · exact clean_start _ (rf_pop s h)
    · exact clean_finish_start _ _ (rf_pop s h)
  · exact clean_none s h

theorem clean_onChannelResetsEnded (s : State H) (ev : Option H) (h : RF s) :
    Clean (s.onChannelResetsEnded ev) := by
  unfold State.onChannelResetsEnded
  split
  · exact clean_none _ h
  · split
    · exact clean_finish_start _ _ h
    · exact clean_none s h

theorem clean_onDispatched (s : State H) (inc : Option H) (h : RF s) : Clean (s.onDispatched inc) := by
  unfold State.onDispatched
  split
  · apply clean_start
    exact rf_covers (rf_pop s h) (covers_map _ (fun e => by unfold Entry.withIncoming; split <;> rfl) _)
  · exact clean_none s h

theorem clean_onCustomDone (s : State H) (h : RF s) : Clean s.onCustomDone := by
  unfold State.onCustomDone
  split
  · exact clean_start _ (rf_pop s h)
  · exact clean_none s h

theorem clean_onBarrierAdded (s : State H) (sub : Nat) (h : RF s) : Clean (s.onBarrierAdded sub) := by
  unfold State.onBarrierAdded
  split
  · rename_i q hq; exact clean_none _ (rf_covers h (covers_joinBarrier sub _ _ hq))
  · exact clean_start _ (rf_append _ _ h)

theorem clean_onProbed (s : State H) (h : RF s) : Clean s.onProbed := by
  unfold State.onProbed
  split
  · split
    · refine ⟨rf_pop s h, ?_⟩
      intro x hx; simp at hx; subst hx; rfl
    · exact clean_start _ (rf_append _ _ (rf_pop s h))
  · exact clean_none s h

/-! ### The extension's own rows -/

theorem clean_extensionEnd (s : State H) (h : RF s) : Clean s.extensionEnd :=
  clean_finish_start _ _ (rf_pop s h)

theorem clean_extensionOnPollInputs (s : State H) (i : PollInputs) (h : RF s) : Clean (s.extensionOnPollInputs i) := by
  unfold State.extensionOnPollInputs
  split
  · split
    · exact clean_sendForHead _ _ _ h
    · exact clean_extensionEnd _ h
  · exact clean_none s h

theorem clean_extensionOnDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (f : Nat)
    (a : Answer H) (h : RF s) : Clean (s.extensionOnDifferenceAnswer basis limit f a) := by
  unfold State.extensionOnDifferenceAnswer
  split
  · exact clean_extensionEnd s h
  · split
    · exact clean_commitForHead s _ _ h
    · split
      · exact clean_extensionEnd s h
      · exact clean_retryForHead s _ _ h

theorem clean_extensionOnAnswered (s : State H) (a : Answer H) (h : RF s) : Clean (s.extensionOnAnswered a) := by
  unfold State.extensionOnAnswered
  split
  · exact clean_extensionOnDifferenceAnswer s _ _ _ _ h
  · exact clean_onGetStateAnswer s _ _ h
  · exact clean_none s h

theorem clean_extensionOnCommitted (s : State H) (r : CommitResult H) (h : RF s) :
    Clean (s.extensionOnCommitted r) := by
  unfold State.extensionOnCommitted
  split
  · split
    · exact clean_start _ (rf_pushFront _ _ (rf_pop _ h))
    · exact clean_extensionEnd _ h
  · exact clean_restart _ _ (rf_pop s h)
  · exact clean_restart _ _ (rf_pop s h)
  · exact clean_onCommitted s _ h

theorem clean_stepExtension (s : State H) (i : Input H) (h : RF s) : Clean (s.stepExtension i) := by
  cases i with
  | pollInputs t inputs =>
    simp only [State.stepExtension]; split
    · exact clean_extensionOnPollInputs s _ h
    · exact clean_none s h
  | answered t answer =>
    simp only [State.stepExtension]; split
    · exact clean_extensionOnAnswered s _ h
    · exact clean_none s h
  | committed t result =>
    simp only [State.stepExtension]; split
    · exact clean_extensionOnCommitted s _ h
    · exact clean_none s h
  | launched => exact clean_onLaunched s h
  | storeChanged st => exact clean_none _ h
  | pushed g src => exact clean_onPushed s g src h
  | timerFired t =>
    simp only [State.stepExtension, State.step]; split
    · exact clean_onTimer s h
    · exact clean_none s h
  | resetDone t st =>
    simp only [State.stepExtension, State.step]; split
    · exact clean_onResetDone s st h
    · exact clean_none s h
  | dispatched t inc =>
    simp only [State.stepExtension, State.step]; split
    · exact clean_onDispatched s inc h
    · exact clean_none s h
  | chainEnded t taken =>
    simp only [State.stepExtension, State.step]; split
    · exact clean_onChainEnded s taken h
    · exact clean_none s h
  | channelResetsEnded ev => exact clean_onChannelResetsEnded s ev h
  | customAdded id => exact clean_start _ (rf_append _ _ h)
  | customDone t =>
    simp only [State.stepExtension, State.step]; split
    · exact clean_onCustomDone s h
    · exact clean_none s h
  | barrierAdded sub => exact clean_onBarrierAdded s sub h
  | barrierRemoved sub =>
    exact clean_none _ (rf_covers h (covers_map _ (fun e => by unfold Entry.withoutSubscriber; split <;> rfl) _))
  | probed t =>
    simp only [State.stepExtension, State.step]; split
    · exact clean_onProbed s h
    · exact clean_none s h
  | prebuiltAdded f => exact clean_start _ (rf_append _ _ h)

theorem rf_initial (policy : Policy) : RF (initial policy : State H) := by
  intro x hx; simp [initial] at hx

/-- Under the extension's policy, no step emits a reset's wait or the reset, and none starts one. -/
theorem extension_step_never_resets (s : State H) (i : Input H) (hp : s.policy.kind = .notificationExtension)
    (h : RF s) : RF (s.stepByPolicy i).state ∧ ∀ e ∈ (s.stepByPolicy i).effects, e.isReset = false := by
  unfold State.stepByPolicy
  rw [hp]
  exact clean_stepExtension s i h

end SyncCore.Account.ExtensionProofs
