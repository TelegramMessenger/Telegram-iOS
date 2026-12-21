import Proofs.World.ChannelSafety

/-! # The first launch (M8a)

A fresh login's store holds nothing until the first launch's reset writes getState's state with the page in one
transaction: every reachable store without a state holds no message, no chat-list hole and nothing of channels but the
resets owed to them (`first_launch_atomic`); the channel machine has not started (`channel_silent_before_state`); and
the notification extension never installs a state (`ext_never_installs_state`). -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-! ### What an account write leaves alone -/

theorem store_content_frame (store : Store) (p : Account.WritePlan Unit) :
    (p.updates.foldl Store.applyUpdate (p.messages.foldl Store.put store)).holes = store.holes ∧
      (p.updates.foldl Store.applyUpdate (p.messages.foldl Store.put store)).state = store.state := by
  have hput : ∀ (rs : List (MessageRecord Unit)) (y : Store),
      (rs.foldl Store.put y).holes = y.holes ∧ (rs.foldl Store.put y).state = y.state := by
    intro rs; induction rs with
    | nil => intro y; exact ⟨rfl, rfl⟩
    | cons r rest ih => intro y; simp only [List.foldl_cons]; rw [(ih _).1, (ih _).2]; exact ⟨rfl, rfl⟩
  have hupd : ∀ (us : List (UpdateRecord Unit)) (y : Store),
      (us.foldl Store.applyUpdate y).holes = y.holes ∧ (us.foldl Store.applyUpdate y).state = y.state := by
    intro us; induction us with
    | nil => intro y; exact ⟨rfl, rfl⟩
    | cons u rest ih =>
      intro y; simp only [List.foldl_cons]; rw [(ih _).1, (ih _).2]
      unfold Store.applyUpdate
      split
      · exact ⟨rfl, rfl⟩
      · unfold Store.edit; split <;> exact ⟨rfl, rfl⟩
      · rw [← Array.foldl_toList]
        generalize (‹Array Nat›).toList = l
        induction l generalizing y with
        | nil => exact ⟨rfl, rfl⟩
        | cons i rest ih' => simp only [List.foldl_cons]; exact ih' _
      · exact ⟨rfl, rfl⟩
      · exact ⟨rfl, rfl⟩
  rw [← Array.foldl_toList, (hupd _ _).1, (hupd _ _).2, ← Array.foldl_toList, (hput _ _).1, (hput _ _).2]
  exact ⟨rfl, rfl⟩

theorem store_apply_frame (store : Store) (p : Account.WritePlan Unit) :
    (store.apply p).holes = store.holes ∧ ((store.apply p).state = none → store.state = none) := by
  have hc := store_content_frame store p
  unfold Store.apply
  dsimp only
  split
  · exact ⟨hc.1, fun h => by cases h⟩
  · exact ⟨hc.1, fun h => hc.2 ▸ h⟩

/-- An account commit leaves the chat-list holes, and never clears a state. -/
theorem store_commit_frame (store : Store) (p : Account.WritePlan Unit) :
    (store.commit p).store.holes = store.holes ∧ ((store.commit p).store.state = none → store.state = none) := by
  unfold Store.commit; split
  · exact store_apply_frame store p
  · exact ⟨rfl, id⟩

/-- A plan the invariant allows writes no state into a store without one: a difference's is guarded by a state, and a
batch that applied nothing carries none. -/
theorem commit_state_none {s : Server} {limits : Limits} {p : Account.WritePlan Unit} (hp : PlanOk s limits p)
    {store : Store} (hn : store.state = none) : (store.commit p).store.state = none := by
  unfold Store.commit
  split
  · rename_i hg
    have keep : p.state = none → (store.apply p).state = none := by
      intro hs
      unfold Store.apply
      dsimp only
      split
      · rename_i st hst; rw [hs] at hst; cases hst
      · rw [(store_content_frame store p).2]; exact hn
    rcases hp with ⟨st, gs, src, rfl, _⟩ | ⟨basis, limit, a, hd, _⟩
    · apply keep
      unfold batchPlan at hg ⊢
      dsimp only at hg ⊢
      split
      · rename_i hadv
        rw [if_pos hadv] at hg
        simp [StateGuard.holds, hn] at hg
      · rfl
    · exfalso
      have hgd : p.guard = .state basis := by
        rcases hd with hd | hd
        · unfold differencePlan at hd
          split at hd <;> first | (cases hd; rfl) | cases hd
        · unfold extensionDifferencePlan differencePlan at hd
          split at hd <;> first | (cases hd; rfl) | cases hd
      rw [hgd] at hg
      simp [StateGuard.holds, hn] at hg
  · exact hn

/-- A commit keeps whether the store has a state (M8a: from none it writes none, `commit_state_none`). -/
theorem commit_isSome {s : Server} {limits : Limits} {p : Account.WritePlan Unit} (hp : PlanOk s limits p) (store : Store) :
    (store.commit p).store.state.isSome = store.state.isSome := by
  cases hn : store.state with
  | none => rw [commit_state_none hp hn]
  | some s0 =>
    cases hc' : (store.commit p).store.state with
    | some _ => rfl
    | none => have := (store_commit_frame store p).2 hc'; rw [hn] at this; cases this

/-- The account reset's write keeps whether the store has a state. -/
theorem resetTo_isSome (store : Store) (tops : List ResetTop) (P : Nat) :
    (store.resetTo tops P).state.isSome = store.state.isSome := by
  show (store.state.map fun s => { s with pts := P }).isSome = store.state.isSome
  cases store.state <;> rfl

/-- So does its write past its answer, which keeps the state (phase C2). -/
theorem accountResetWrite_isSome (store : Store) (tops : List ResetTop) (P : Nat) :
    (store.accountResetWrite tops P).state.isSome = store.state.isSome := by
  by_cases hpast : P < store.pts
  · have he : store.accountResetWrite tops P = store.resetPastTo tops := if_pos hpast
    rw [he]
    show ((tops.foldl (fun st t => if t.listed then st.putTop t else st) store).state).isSome = _
    rw [topsFold_listed, topsFold_state]
  · have he : store.accountResetWrite tops P = store.resetTo tops P := if_neg hpast
    rw [he]; exact resetTo_isSome store tops P

/-! ### A store without a state -/

/-- A step leaves the store without a state only from one without a state. -/
theorem state_none_of_step {w w' : World} (inv : Inv w) (s : Step w w') (hn' : w'.store.state = none) :
    w.store.state = none := by
  rcases step_store inv s with he | ⟨p, _, he, _⟩ | ⟨x, _, hst, he, _⟩ | ⟨x, _, hnone, _, _⟩
  · have hst : w'.store.state = w.store.state := by have := congrArg Store.state he; exact this
    rw [← hst]; exact hn'
  · have hst : w'.store.state = (w.store.commit p).store.state := by have := congrArg Store.state he; exact this
    rw [hst] at hn'; exact (store_commit_frame w.store p).2 hn'
  · have hst' : w'.store.state = (w.store.accountResetWrite x.2.2 x.2.1).state := by
      have := congrArg Store.state he; exact this
    obtain ⟨st0, hs0⟩ := Option.isSome_iff_exists.mp hst
    -- Either write keeps a state: the reset's sets its pts, the one past its answer keeps it (phase C2).
    have hr : (w.store.accountResetWrite x.2.2 x.2.1).state.isSome = true := by
      unfold Store.accountResetWrite
      split
      · show ((x.2.2.foldl (fun st t => if t.listed then st.putTop t else st) w.store).state).isSome = true
        rw [topsFold_listed, topsFold_state, hs0]; rfl
      · show (w.store.state.map fun s => { s with pts := x.2.1 }).isSome = true
        rw [hs0]; rfl
    rw [hst'] at hn'; rw [hn'] at hr; cases hr
  · exact hnone

/-- What a first launch's reset writes and the channel machine are untouched: the machine not started, no channel effect
on its way, no chat-list hole and nothing of channels (their owed resets aside). -/
def Silent (w : World) : Prop :=
  w.chan.core = none ∧ w.chan.effects = [] ∧ w.store.holes = [] ∧ w.store.channels.states = [] ∧
    w.store.channels.messages = [] ∧ w.store.channels.holes = []

theorem chFeed_of_none {w : World} (h : w.chan.core = none) (i : Channels.Input Unit) : w.chFeed i = w := by
  unfold World.chFeed
  split
  · rename_i c hc; cases (hc.symm.trans h)
  · rfl

theorem silent_chFeed {v : World} (hs : Silent v) (i : Channels.Input Unit) : Silent (v.chFeed i) := by
  rw [chFeed_of_none hs.1]; exact hs

theorem silent_askNamedResets {v : World} (hs : Silent v) : Silent v.askNamedResets := by
  unfold World.askNamedResets
  split
  · exact hs
  · apply silent_chFeed
    exact hs

theorem silent_askAfterCommit {v : World} (hs : Silent v) (p : Account.WritePlan Unit)
    (r : Account.CommitResult Unit) : Silent (v.askAfterCommit p r) := by
  unfold World.askAfterCommit
  split
  · split
    · exact silent_askNamedResets hs
    · exact hs
  · exact hs

theorem silent_withChannelsOf {w v : World} (hw : w.store.holes = []) (hv : Silent v) : Silent (w.withChannelsOf v) :=
  ⟨hv.1, hv.2.1, hw, hv.2.2.2⟩

theorem silent_feed {v : World} (hs : Silent v) (i : Account.Input Unit) : Silent (v.feed i) := by
  obtain ⟨_, hst, hch, _⟩ := feed_parts v i
  unfold Silent; rw [hst, hch]; exact hs

theorem silent_extFeed {v : World} (hs : Silent v) (i : Account.Input Unit) : Silent (v.extFeed i) := by
  obtain ⟨_, hst, hch, _⟩ := extFeed_parts v i
  unfold Silent; rw [hst, hch]; exact hs

theorem silent_commit {v : World} (hs : Silent v) (p : Account.WritePlan Unit) :
    Silent { v with store := (v.store.commit p).store } := by
  refine ⟨hs.1, hs.2.1, ?_, ?_⟩
  · show (v.store.commit p).store.holes = []
    rw [(store_commit_frame v.store p).1]; exact hs.2.2.1
  · show (v.store.commit p).store.channels.states = [] ∧ (v.store.commit p).store.channels.messages = [] ∧
      (v.store.commit p).store.channels.holes = []
    rw [store_commit_channels]; exact hs.2.2.2

/-- A step from a store without a state keeps every part a first launch's reset writes untouched, unless it writes the
state. -/
theorem silent_step {w w' : World} (hs : Silent w) (hn : w.store.state = none) (hn' : w'.store.state = none)
    (s : Step w w') : Silent w' := by
  obtain ⟨c, h⟩ := s
  cases c with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨_, hst, hch⟩ := mutated_parts w m
    unfold Silent; rw [hst]
    rcases hch with hch | ⟨_, _, _, _, hch⟩ <;> rw [hch] <;> exact hs
  | duplicatePush _ | dropPush _ | fail _ | fire _ | answerAccountReset _ | answerFirstPages _ | extFail _
    | extFire _ | chDuplicatePush _ | chDropPush _ | chFail _ | chFire _ =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact hs
  | dropOther _ => simp only [World.next, Option.some.injEq] at h; subst h; exact hs
  | recordPage _ => obtain ⟨rfl, -⟩ := next_recordPage h; exact hs
  | observe _ =>
    obtain ⟨p, -, -, hc, -⟩ := next_observe h
    rw [hs.1] at hc; cases hc
  | answer _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; split <;> exact hs
    · cases h
  | extAnswer _ | chAnswer _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact hs
    · cases h
  | deliverPush _ | deliver _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; apply silent_feed; exact hs
    · cases h
  | deliverReset | deliverCoveredReset | foreground | addCustom | addBarrier | removeBarrier _ | addPrebuilt =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; apply silent_feed; exact hs
    · cases h
  | extLaunch | extDeliver _ =>
    simp only [World.next] at h
    split at h
    · first
      | (simp only [Option.some.injEq] at h; subst h; apply silent_extFeed; exact hs)
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; apply silent_extFeed; exact hs)
    · cases h
  | extKill | kill | leave _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      first | exact hs | exact ⟨rfl, rfl, hs.2.2⟩
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      rw [performEffect_commit_def]
      exact silent_withChannelsOf (w := { w with effects := w.effects.eraseIdx i }.commitMoved t p)
        (v := ({ w with effects := w.effects.eraseIdx i }.commitMoved t p).askAfterCommit p (w.store.commit p).result)
        ((store_commit_frame w.store p).1.trans hs.2.2.1)
        (silent_askAfterCommit (v := { w with effects := w.effects.eraseIdx i }.commitMoved t p)
          (silent_commit (v := { w with effects := w.effects.eraseIdx i }) hs p) _ _)
    | endChain t ev =>
      rw [performEffect_endChain_def]
      exact silent_withChannelsOf (w := { w with effects := w.effects.eraseIdx i })
        (v := { w with effects := w.effects.eraseIdx i }.askNamedResets) hs.2.2.1
        (silent_askNamedResets (v := { w with effects := w.effects.eraseIdx i }) hs)
    | firstLaunchCommit t b st =>
      show Silent (World.performEffect _ (.firstLaunchCommit t b st))
      simp only [World.performEffect]; split <;> exact hs
    | _ => exact hs
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p => exact silent_commit (v := { w with extEffects := w.extEffects.eraseIdx i }) hs p
    | _ => exact hs
  | launch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      unfold World.launched; dsimp only
      split
      · rename_i hsome; rw [hn] at hsome; cases hsome
      · apply silent_feed; exact hs
    · cases h
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · rename_i hsome; rw [hn] at hsome; cases hsome
    · exact hs
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    by_cases hc : w.store.state.isNone = true
    · exfalso
      rw [if_pos hc] at hn'
      revert hn'
      refine fold_ite_keeps (fun v : World => v.store.state ≠ none) (fun _ _ h => h) _ _ _ ?_
      split
      · exact fun h => by cases h
      · exact channelsStarted_keeps (fun v : World => v.store.state ≠ none) (fun _ _ h => h) (fun h => by cases h)
    · rw [if_neg hc]; exact hs
  | chDeliverPush _ | chDeliver _ | watch _ | openChannel _ =>
    simp only [World.next] at h
    split at h
    · rename_i hc
      first
      | (rw [hs.1] at hc; cases hc)
      | (simp only [Bool.and_eq_true] at hc; rw [hs.1] at hc; cases hc.1)
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, _⟩ := h
    rw [hs.2.1] at he; simp at he
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    apply silent_chFeed; exact hs
  | rejoin _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; apply silent_chFeed; exact hs
    · cases h

theorem silent_of_reachable {w : World} (h : Reachable w) : w.store.state = none → Silent w := by
  induction h with
  | initial => intro h; simp [World.initial] at h
  | fresh => intro _; exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
  | @step w w' hr s ih =>
    intro hn'
    have hn := state_none_of_step (inv_of_reachable hr) s hn'
    exact silent_step (ih hn) hn hn' s

/-! ### The theorems -/

/-- Every reachable store is empty or has a state: before a first launch's reset writes, the store holds no message,
no chat-list hole and nothing of channels but the resets owed to them. -/
theorem first_launch_atomic {w : World} (h : Reachable w) (hn : w.store.state = none) :
    w.store.messages = [] ∧ w.store.holes = [] ∧ w.store.channels.states = [] ∧ w.store.channels.messages = [] ∧
      w.store.channels.holes = [] := by
  have hs := silent_of_reachable h hn
  have hm := (inv_of_reachable h).store.agrees.1 hn
  refine ⟨?_, hs.2.2⟩
  cases hms : w.store.messages with
  | nil => rfl
  | cons q rest =>
    have := hm q.1
    simp [Store.message, hms] at this

/-- The channel machine has not started while the store has no state (M8a: it starts at the first state). -/
theorem channel_silent_before_state {w : World} (h : Reachable w) (hn : w.store.state = none) : w.chan.core = none :=
  (silent_of_reachable h hn).1

/-- The extension's moves. -/
def _root_.Model.Choice.extension : Choice → Bool
  | .extLaunch | .extKill | .extPerform _ | .extAnswer _ | .extFail _ | .extDeliver _ | .extFire _ => true
  | _ => false

/-- The notification extension never installs a state: from a store without one, none of its moves writes one. -/
theorem ext_never_installs_state {w w' : World} (h : Reachable w) {c : Choice} (hc : c.extension = true)
    (hw : w.next c = some w') (hn : w.store.state = none) : w'.store.state = none := by
  have inv := inv_of_reachable h
  cases c <;> simp only [Choice.extension, Bool.false_eq_true] at hc
  case extLaunch =>
    simp only [World.next] at hw
    split at hw
    · simp only [Option.some.injEq] at hw; subst hw; rw [extFeed_store]; exact hn
    · cases hw
  case extKill =>
    simp only [World.next] at hw
    split at hw
    · simp only [Option.some.injEq] at hw; subst hw; exact hn
    · cases hw
  case extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at hw
    obtain ⟨e, he, rfl⟩ := hw
    cases e with
    | commit t p =>
      obtain ⟨c, hext⟩ := core_of_mem inv.ext (List.mem_of_getElem? he)
      exact commit_state_none ((inv.ext.inv c hext).commitHead t p (List.mem_of_getElem? he)).2 hn
    | _ => exact hn
  case extAnswer i =>
    simp only [World.next] at hw
    split at hw
    · simp only [Option.map_eq_some_iff] at hw; obtain ⟨_, _, rfl⟩ := hw; exact hn
    · cases hw
  case extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at hw; obtain ⟨_, _, rfl⟩ := hw; exact hn
  case extDeliver i =>
    simp only [World.next] at hw
    split at hw
    · simp only [Option.map_eq_some_iff] at hw; obtain ⟨_, _, rfl⟩ := hw; rw [extFeed_store]; exact hn
    · cases hw
  case extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at hw; obtain ⟨_, _, rfl⟩ := hw; exact hn

end Proofs
