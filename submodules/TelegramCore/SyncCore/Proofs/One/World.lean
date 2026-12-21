import Proofs.One.Observe
import Proofs.One.Status
import Proofs.One.Released
import Proofs.World.FirstLaunch

/-! The theorems on the one step's first world (phase B, Task 10).

- **A world of the shipped step.** The glue the world runs after an M3 move is `State.stepNow`'s after `stepMachine`
  (`stepNow_afterMachine`; by machine, `stepNow_account` and `stepNow_channels`), given the effects the move added to
  the M3 world's lists (a move that steps a machine several times has them read together, the first page's work once:
  a modelling choice), and every other glue move is `One.State.step` itself.
- **The M3 world's safety, as it is.** Every reachable world's `main` keeps `Inv`, `ChInv`, `CL` and `CM` (`sw_inv`),
  so the M3 safety theorems hold of it, pages observed included: `sw_agrees_always`, `sw_pts_monotone`,
  `sw_deletes_only_known`, `sw_extension_never_resets`, `sw_channel_agrees_always`, `sw_channel_pts_monotone`,
  `sw_channel_deletes_only_known` (each the M3 theorem's statement over a `SyncWorld` move). The M3 liveness theorems
  do not transfer (an observation is not an M3 move).
- **The status is the real channels'** (`sw_status_sound`): a move after which the priority machine says
  `chatListCurrent`, which it did not before, leaves the chain committed, the first page read with no hole above it,
  and none of the page's channels with work in the app's channel machine.
- **Silent before the state** (`sw_silent_before_state`): the one step's other machines have not started while the
  store has no state.
- **A kept reset waits at its read** (`Proofs/One/Kept.lean`: `sw_kept_held`, `sw_kept_waits`, `sw_page_hands_back`).
-/

namespace Proofs

open Model SyncCore SyncCore.One

/-! ### A world of the shipped step -/

theorem stepNow_afterMachine {H : Type} (s : One.State H) (x : Sync.Input H) :
    s.stepNow x =
      let before := s.beforeRun x
      let stepped := before.state.stepMachine x
      let a := ({ before.state with sync := stepped.state } : One.State H).afterMachine x stepped.effects
      { state := a.state, effects := before.effects ++ a.effects } := by
  simp only [One.State.stepNow, One.State.afterMachine, Array.append_assoc]

/-- An account input's step is the account machine's own step, then the world's `afterAccount` of its effects. -/
theorem stepNow_account {H : Type} (s : One.State H) (y : Account.Input H) :
    s.stepNow (.account y) =
      ({ s with sync := { s.sync with account := (s.sync.account.stepByPolicy y).state } } : One.State H).afterAccount
        (s.sync.account.stepByPolicy y).effects := by
  rw [stepNow_afterMachine]
  simp only [One.State.beforeRun, One.State.unchanged, One.State.stepMachine, Sync.State.step, Array.empty_append]
  rfl

/-- A channel input's step is the channel machine's own step, then the world's `afterChannels` of its effects. -/
theorem stepNow_channels {H : Type} (s : One.State H) (y : Channels.Input H) :
    s.stepNow (.channels y) =
      ({ s with sync := { s.sync with channels := (s.sync.channels.step y).state } } : One.State H).afterChannels
        (s.sync.channels.step y).effects := by
  rw [stepNow_afterMachine]
  simp only [One.State.beforeRun, One.State.unchanged, One.State.stepMachine, Sync.State.step, Array.empty_append]
  rfl

/-- The main app's account machine steps by `step` (the M3 world's `World.feed`). -/
theorem stepByPolicy_mainApp {H : Type} (a : Account.State H) (y : Account.Input H) (h : a.policy.kind = .mainApp) :
    a.stepByPolicy y = a.step y := by
  unfold Account.State.stepByPolicy; rw [h]

/-! ### The M3 world's safety theorems, over the world's moves -/

theorem sw_agrees_always {w : SyncWorld} (h : SReachable w) : Agrees w.main.store w.main.server :=
  (sw_inv h).inv.agrees

theorem sw_channel_agrees_always {w : SyncWorld} (h : SReachable w) :
    ∀ c ∈ w.main.server.channels, ChannelAgrees w.main.store w.main.server w.main.chan.left c.id := by
  have I := sw_inv h
  exact fun c hc => storeOk_agrees (good_of_inv I.inv) I.chInv.store hc _

/-- A move is an M3 step of `main`, or leaves `main` as it is (phase C3: a page's observation is an M3 step too). -/
theorem sstep_main {w w' : SyncWorld} (s : SStep w w') : Step w.main w'.main ∨ w'.main = w.main :=
  sstep_main' s

/-- The same, read as its store and server. -/
theorem sstep_main_parts {w w' : SyncWorld} (s : SStep w w') :
    Step w.main w'.main ∨ (w'.main.store = w.main.store ∧ w'.main.server = w.main.server) := by
  rcases sstep_main s with st | hm
  · exact .inl st
  · right; rw [hm]; exact ⟨rfl, rfl⟩

/-- No move lowers the stored pts, except an account reset's write, which sets it to the reset's reply pts. -/
theorem sw_pts_monotone {w w' : SyncWorld} (h : SReachable w) (s : SStep w w') :
    w.main.store.pts ≤ w'.main.store.pts ∨
      ∃ x ∈ w.main.accountResetAnswers, w'.main.store.acct = (w.main.store.resetTo x.2.2 x.2.1).acct ∧
        w'.main.store.pts = x.2.1 := by
  have inv := (sw_inv h).inv
  rcases sstep_main_parts s with st | ⟨hs, _⟩
  · obtain ⟨shape, _, hreach⟩ := inv.shape
    rcases step_store inv st with he | ⟨p, hp, he, _⟩ | ⟨x, hx, hst, he, _⟩ | ⟨x, _, hnone, _, _⟩
    · have hpts : w'.main.store.pts = w.main.store.pts := by have := congrArg Store.pts he; exact this
      rw [hpts]; exact .inl (Nat.le_refl _)
    · have hpts : w'.main.store.pts = (w.main.store.commit p).store.pts := by
        have := congrArg Store.pts he; exact this
      rw [hpts]; exact .inl (commit_ok hreach inv.store hp).2.2.2.2.1
    · by_cases hpast : x.2.1 < w.main.store.pts
      · -- Past its answer the write keeps the stored pts (the core path, phase C2).
        have he' : w.main.store.accountResetWrite x.2.2 x.2.1 = w.main.store.resetPastTo x.2.2 := if_pos hpast
        have hpts : w'.main.store.pts = (w.main.store.accountResetWrite x.2.2 x.2.1).pts := by
          have := congrArg Store.pts he; exact this
        rw [hpts, he', resetPastTo_pts]; exact .inl (Nat.le_refl _)
      · have he' : w.main.store.accountResetWrite x.2.2 x.2.1 = w.main.store.resetTo x.2.2 x.2.1 := if_neg hpast
        rw [he'] at he
        have hpts : w'.main.store.pts = (w.main.store.resetTo x.2.2 x.2.1).pts := by
          have := congrArg Store.pts he; exact this
        exact .inr ⟨x, hx, he, by rw [hpts]; exact resetTo_pts hst _ _⟩
    · rw [pts_of_none hnone]; exact .inl (Nat.zero_le _)
  · rw [hs]; exact .inl (Nat.le_refl _)

/-- A move deletes a stored message only when the server no longer has it, or when an account reset's write drops it
from its chat's ghost tail. -/
theorem sw_deletes_only_known {w w' : SyncWorld} (h : SReachable w) (s : SStep w w') (id : Nat) {m : StoredMessage}
    (before : w.main.store.message id = some m) (after : w'.main.store.message id = none) :
    w'.main.server.record id = none ∨
      ∃ x ∈ w.main.accountResetAnswers, w'.main.store.acct = (w.main.store.resetTo x.2.2 x.2.1).acct ∧
        ∃ t ∈ x.2.2, t.peer = m.peer ∧ t.top.all (· < id) = true := by
  have inv := (sw_inv h).inv
  rcases sstep_main_parts s with st | ⟨hs, _⟩
  · obtain ⟨shape, _, hreach⟩ := inv.shape
    rcases step_store inv st with he | ⟨p, hp, he, hs⟩ | ⟨x, hx, _, he, hs⟩ | ⟨x, _, hnone, _, _⟩
    · have hm : w'.main.store.message id = w.main.store.message id := by
        have := congrArg (Store.message · id) he; exact this
      rw [hm, before] at after; cases after
    · have hm : w'.main.store.message id = (w.main.store.commit p).store.message id := by
        have := congrArg (Store.message · id) he; exact this
      rw [hm] at after; rw [hs]
      exact .inl ((commit_ok hreach inv.store hp).2.2.2.2.2 id (by rw [before]; rfl) after)
    · by_cases hpast : x.2.1 < w.main.store.pts
      · have he' : w.main.store.accountResetWrite x.2.2 x.2.1 = w.main.store.resetPastTo x.2.2 := if_pos hpast
        have hm : w'.main.store.message id = (w.main.store.resetPastTo x.2.2).message id := by
          rw [← he']; have := congrArg (Store.message · id) he; exact this
        obtain ⟨shape', sa, hnd', ha, hs', ⟨more, hmore⟩, _, listed, htops⟩ := inv.resets.answersOk x hx
        rw [hm, htops] at after
        exact .inl (by rw [hs]; exact resetPast_deletes hnd' ha hs' hmore before listed after)
      have he' : w.main.store.accountResetWrite x.2.2 x.2.1 = w.main.store.resetTo x.2.2 x.2.1 := if_neg hpast
      rw [he'] at he
      have hm : w'.main.store.message id = (w.main.store.resetTo x.2.2 x.2.1).message id := by
        have := congrArg (Store.message · id) he; exact this
      obtain ⟨shape', sa, hnd', ha, hs', ⟨more, hmore⟩, _, listed, htops⟩ := inv.resets.answersOk x hx
      rw [hm, htops] at after
      rcases reset_deletes hnd' ha hs' hmore inv.store.peers inv.store.keys before listed after with hr | ⟨t, ht, hw⟩
      · exact .inl (by rw [hs]; exact hr)
      · obtain ⟨st, hst', rfl⟩ := List.mem_map.mp ht
        exact .inr ⟨x, hx, he, { sa.resetTop st.peer with listed := listed st.peer },
          by rw [htops]; exact List.mem_map.mpr ⟨st, hst', rfl⟩, hw⟩
    · rw [inv.store.agrees.1 hnone id] at before; cases before
  · rw [hs, before] at after; cases after

open SyncCore.Account.ExtensionProofs in
/-- The extension's part of a world: its core runs no reset's wait and no reset, and none of its effects is one. -/
def ExtClean (w : World) : Prop := (∀ c, w.ext = some c → RF c) ∧ ∀ e ∈ w.extEffects, e.isReset = false

open SyncCore.Account.ExtensionProofs in
/-- Every move keeps the extension's part clean: `extension_never_resets`' step (`Proofs/World/Safety.lean`), copied
here for the world's moves, as the plan leaves existing proof files untouched. -/
theorem extClean_step {w w' : World} (ih : ExtClean w) (s : Step w w') : ExtClean w' := by
  obtain ⟨hrf, heff⟩ := ih
  obtain ⟨c, h⟩ := s
  have keep : ∀ v : World, v.ext = w.ext → (∀ e ∈ v.extEffects, e ∈ w.extEffects) →
      (∀ c, v.ext = some c → RF c) ∧ ∀ e ∈ v.extEffects, e.isReset = false :=
    fun v he hs => ⟨fun c hc => hrf c (he ▸ hc), fun e hm => heff e (hs e hm)⟩
  have feed : ∀ (v : World) (i : Account.Input Unit), (∀ c, v.ext = some c → RF c) →
      (∀ e ∈ v.extEffects, e.isReset = false) →
      (∀ c, (v.extFeed i).ext = some c → RF c) ∧ ∀ e ∈ (v.extFeed i).extEffects, e.isReset = false := by
    intro v i hv hve
    unfold World.extFeed
    split
    · rename_i core hcore
      have hcl := clean_stepExtension core i (hv core hcore)
      refine ⟨fun c' hc' => (by cases hc'; exact hcl.1), fun e he => ?_⟩
      rcases List.mem_append.mp he with he | he
      · exact hve e he
      · exact hcl.2 e (Array.mem_toList_iff.mp he)
    · exact ⟨hv, hve⟩
  have appFeed : ∀ (v : World) (i : Account.Input Unit), v.ext = w.ext → v.extEffects = w.extEffects →
      (∀ c, (v.feed i).ext = some c → RF c) ∧ ∀ e ∈ (v.feed i).extEffects, e.isReset = false := by
    intro v i he hes
    have h1 : (v.feed i).ext = w.ext := by unfold World.feed; split <;> exact he
    have h2 : (v.feed i).extEffects = w.extEffects := by unfold World.feed; split <;> exact hes
    exact keep _ h1 (fun e hm => by rw [h2] at hm; exact hm)
  have same : ∀ v : World, v.ext = w.ext → v.extEffects = w.extEffects →
      (∀ c, v.ext = some c → RF c) ∧ ∀ e ∈ v.extEffects, e.isReset = false :=
    fun v he hes => keep v he (fun e hm => by rw [hes] at hm; exact hm)
  have chSame : ∀ (v : World) (i : Channels.Input Unit), v.ext = w.ext → v.extEffects = w.extEffects →
      (∀ c, (v.chFeed i).ext = some c → RF c) ∧ ∀ e ∈ (v.chFeed i).extEffects, e.isReset = false :=
    fun v i he hes => same _ ((chFeed_ext v i).1.trans he) ((chFeed_ext v i).2.trans hes)
  cases c with
  | extLaunch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact feed _ _ (fun c hc => by cases hc; exact rf_initial _) heff
    · cases h
  | extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨fun c hc => (by cases hc), fun e he => (by cases he)⟩
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e <;> exact keep _ rfl (fun x hx => mem_eraseIdx hx)
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact keep _ rfl (fun x hx => hx)
    · cases h
  | extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact keep _ rfl (fun x hx => hx)
  | extDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact feed _ _ hrf heff
    · cases h
  | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact keep _ rfl (fun x hx => hx)
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    exact same _ (mutated_store w m).2.1 (mutated_store w m).2.2
  | duplicatePush i | dropPush i | fail i | fire i | answerAccountReset i | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact keep _ rfl (fun x hx => hx)
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h; subst h; exact keep _ rfl (fun x hx => hx)
  | recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact keep _ rfl (fun x hx => hx)
  | observe i => obtain ⟨p, -, -, -, rfl⟩ := next_observe h; exact chSame _ _ rfl rfl
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · exact fold_ite_keeps (fun v : World => (∀ c, v.ext = some c → RF c) ∧ ∀ e ∈ v.extEffects, e.isReset = false)
        (fun _ _ h => h) _ _ _ (same _ rfl rfl)
    · exact same _ rfl rfl
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (fun v : World => (∀ c, v.ext = some c → RF c) ∧ ∀ e ∈ v.extEffects, e.isReset = false)
        (fun _ _ h => h) _ _ _ ?_
      split
      · exact same _ rfl rfl
      · exact channelsStarted_keeps
          (fun v : World => (∀ c, v.ext = some c → RF c) ∧ ∀ e ∈ v.extEffects, e.isReset = false)
          (fun _ _ h => h) (same _ rfl rfl)
    · exact same _ rfl rfl
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e with
    | commit t p =>
      obtain ⟨x, cw, hw⟩ := performEffect_commit { w with effects := w.effects.eraseIdx i } t p
      rw [hw]; exact keep _ rfl (fun x hx => hx)
    | endChain t ev =>
      obtain ⟨b, x, cw, hw⟩ := performEffect_endChain { w with effects := w.effects.eraseIdx i } t ev
      rw [hw]; exact keep _ rfl (fun x hx => hx)
    | firstLaunchCommit t b st =>
      simp only [World.performEffect]; split <;> exact keep _ rfl (fun x hx => hx)
    | _ => exact keep _ rfl (fun x hx => hx)
  | answer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h
      split <;> exact keep _ rfl (fun x hx => hx)
    · cases h
  | deliverPush i | deliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact appFeed _ _ rfl rfl
    · cases h
  | kill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact keep _ rfl (fun x hx => hx)
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      unfold World.launched; dsimp only
      have hf := appFeed { w with core := some (Account.initial w.policy) } .launched rfl rfl
      split
      · exact channelsStarted_keeps
          (fun v : World => (∀ c, v.ext = some c → RF c) ∧ ∀ e ∈ v.extEffects, e.isReset = false)
          (fun _ _ h => h) hf
      · exact hf
    · cases h
  | deliverReset | deliverCoveredReset | foreground | addCustom | addBarrier | removeBarrier _ | addPrebuilt =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact appFeed _ _ rfl rfl
    · cases h
  | chDuplicatePush _ | chDropPush _ | chFail _ | chFire _ =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact keep _ rfl (fun x hx => hx)
  | chDeliverPush i | chDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact chSame _ _ rfl rfl
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled => exact appFeed _ _ rfl rfl
    | _ => exact keep _ rfl (fun x hx => hx)
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact keep _ rfl (fun x hx => hx)
    · cases h
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact chSame _ _ rfl rfl
  | watch _ | rejoin _ | openChannel _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact chSame _ _ rfl rfl
    · cases h
  | leave _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact keep _ rfl (fun x hx => hx)
    · cases h

/-- The extension's core runs no reset's wait and no reset, and none of its effects is one. -/
theorem sw_extension_never_resets {w : SyncWorld} (h : SReachable w) : ExtClean w.main := by
  induction h with
  | initial | fresh => exact ⟨fun c h => (by cases h), fun e he => (by cases he)⟩
  | step _ s ih =>
    obtain ⟨c, hn⟩ := s
    rcases next_main hn with ⟨c', hm⟩ | hmain
    · exact extClean_step ih (.next c' hm)
    · rw [hmain]; exact ih

/-- No move lowers a channel's stored pts, except a channel write with a hole and the account reset's channel
write. -/
theorem sw_channel_pts_monotone {w w' : SyncWorld} (h : SReachable w) (s : SStep w w') {c : ChannelState}
    (hc : c ∈ w.main.server.channels) {st : Channels.ChannelState} (hst : w.main.store.channels.state c.id = some st) :
    ∃ st', w'.main.store.channels.state c.id = some st' ∧
      (st.pts ≤ st'.pts ∨
        (∃ t p, Channels.Effect.commit t p ∈ w.main.chan.effects ∧ p.channel.id = c.id ∧ p.hole.isSome ∧ st' = p.state) ∨
        ∃ x ∈ w.main.chan.resetDialogs, ∃ d ∈ x.2, d.1 = c.id ∧ st'.pts = d.2.1) := by
  have I := sw_inv h
  have hg := good_of_inv I.inv
  rcases sstep_main_parts s with stp | ⟨hs, _⟩
  · rcases step_channels stp with ⟨hstates, _⟩ | ⟨t, p, hp, hcs, _⟩ | ⟨x, hx, hcs, _⟩
    · refine ⟨st, ?_, .inl (Nat.le_refl _)⟩
      unfold ChannelStore.state; rw [hstates]; exact hst
    · obtain ⟨st', h1, hor⟩ := commit_pts hg I.chInv.store (I.chInv.plans t p hp) hc hst
      refine ⟨st', by rw [hcs]; exact h1, ?_⟩
      rcases hor with hle | ⟨hch, hh, rfl⟩
      · exact .inl hle
      · exact .inr (.inl ⟨t, p, hp, hch, hh, rfl⟩)
    · obtain ⟨st', h1, hor⟩ := resetDialogs_state w.main.server x.2 _ st hst
      refine ⟨st', by rw [hcs]; exact h1, ?_⟩
      rcases hor with rfl | ⟨d, hd, h3, h4⟩
      · exact .inl (Nat.le_refl _)
      · exact .inr (.inr ⟨x, hx, d, hd, h3, h4⟩)
  · exact ⟨st, by rw [hs]; exact hst, .inl (Nat.le_refl _)⟩

/-- A move deletes a stored channel message only when the server no longer has it, or when a channel write with a
hole or the account reset's channel write drops it from above the channel's top. -/
theorem sw_channel_deletes_only_known {w w' : SyncWorld} (h : SReachable w) (s : SStep w w') {c : ChannelState}
    (hc : c ∈ w.main.server.channels) (id : Nat) {m : StoredMessage}
    (before : w.main.store.channels.message c.id id = some m) (after : w'.main.store.channels.message c.id id = none) :
    w'.main.server.channelRecord c.id id = none ∨
      (∃ t p, Channels.Effect.commit t p ∈ w.main.chan.effects ∧ p.channel.id = c.id ∧
        ∃ top, p.hole = some top ∧ top.all (· < id) = true) ∨
      ∃ x ∈ w.main.chan.resetDialogs, ∃ d ∈ x.2, d.1 = c.id ∧ d.2.2.top.all (· < id) = true := by
  have I := sw_inv h
  have hg := good_of_inv I.inv
  have hb : (w.main.store.channels.message c.id id).isSome := by rw [before]; rfl
  rcases sstep_main_parts s with stp | ⟨hs, _⟩
  · rcases step_channels stp with ⟨_, hmsgs⟩ | ⟨t, p, hp, hcs, hsv⟩ | ⟨x, hx, hcs, _⟩
    · have : w'.main.store.channels.message c.id id = w.main.store.channels.message c.id id := by
        unfold ChannelStore.message; rw [hmsgs]
      rw [this, before] at after; cases after
    · rw [hcs] at after
      rcases commit_deletes hg I.chInv.store (I.chInv.plans t p hp) hc hb after with hf | ⟨hch, top, hh, hall⟩
      · left; rw [hsv, channelRecord_of hg hc, hf]; rfl
      · exact .inr (.inl ⟨t, p, hp, hch, top, hh, hall⟩)
    · rw [hcs] at after
      obtain ⟨d, hd, h3, h4⟩ := resetDialogs_lost w.main.server x.2 _ hb after
      exact .inr (.inr ⟨x, hx, d, hd, h3, h4⟩)
  · rw [hs, before] at after; cases after

/-! ### Silent before the state -/

theorem afterMachine_frame {H : Type} (s : One.State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    (s.afterMachine x effects).state.frame = s.frame := by
  have g3 := preRun_frame s x effects
  have g4 := arrayFoldl_field One.State.frame
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    effects (fun acc e => glueOne_frame acc.state e) ({ state := (s.preRun x effects).state, effects := #[] } : One.Stepped H)
  unfold One.State.afterMachine
  dsimp only
  rw [afterRun_frame, g4]
  exact g3

theorem afterMachine_started {H : Type} (s : One.State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    (s.afterMachine x effects).state.glue.started = s.glue.started := by
  have := afterMachine_frame s x effects
  simp only [One.State.frame, Prod.mk.injEq] at this
  exact this.2.2

theorem afterAccount_started {H : Type} (s : One.State H) (effects : Array (Account.Effect H)) :
    (s.afterAccount effects).state.glue.started = s.glue.started := afterMachine_started _ _ _

theorem afterChannels_started {H : Type} (s : One.State H) (effects : Array (Channels.Effect H)) :
    (s.afterChannels effects).state.glue.started = s.glue.started := afterMachine_started _ _ _

theorem launchGlue_started {H : Type} (s : One.State H) : s.launchGlue.state.glue.started = s.glue.started := by
  unfold One.State.launchGlue; rw [stepNow_started]

theorem then_started {H : Type} (a : One.Stepped H) (b : One.State H → One.Stepped H)
    (hb : ∀ t, (b t).state.glue.started = t.glue.started) : (a.then b).state.glue.started = a.state.glue.started := by
  simp only [One.Stepped.then]; exact hb _

theorem settle_started (w : SyncWorld) (st : One.Stepped Unit) : (w.settle st).glue.started = st.state.glue.started := by
  simp only [SyncWorld.settle, SyncWorld.adopt]
  rw [withWake_started]
  exact absorb_started _ _ _

/-- The host's reads of the first page, a chain end's and the timer, and the inbox's run, leave `started` alone. -/
theorem glueStep_started (s : One.State Unit) (c : One.Clock) (x : One.Input Unit)
    (hx : (∃ es h, x = .host (.firstPage es h)) ∨ (∃ g, x = .host (.firstPageChainEnd g)) ∨ x = .host .wake ∨ x = .run) :
    (s.step c x).state.glue.started = s.glue.started := by
  unfold One.State.step
  dsimp only
  rw [withWake_started, absorb_started]
  rcases hx with ⟨es, h, rfl⟩ | ⟨g, rfl⟩ | rfl | rfl
  · simp only [One.State.stepInput, One.Stepped.then]
    rw [fire_started]
    unfold One.State.onHost; dsimp only
    split
    · rfl
    · rw [post_started]; rfl
  · simp only [One.State.stepInput, One.Stepped.then]
    rw [fire_started]
    unfold One.State.onHost; dsimp only
    split
    · rw [post_started]; rfl
    · rfl
  · simp only [One.State.stepInput, One.Stepped.then]
    rw [fire_started]; rfl
  · simp only [One.State.stepInput]
    rw [run_started]; rfl

/-- The one step's `started` only while the store has a state. -/
def _root_.Model.SyncWorld.StartedOk (w : SyncWorld) : Prop := w.glue.started = true → w.main.store.state.isSome = true

theorem state_some_of_step {v v' : World} (inv : Inv v) (s : Step v v') (h : v.store.state.isSome = true) :
    v'.store.state.isSome = true := by
  cases hn : v'.store.state with
  | some _ => rfl
  | none => rw [state_none_of_step inv s hn] at h; cases h

/-- A move's glue before the other machines start leaves `started` as the world had it. -/
theorem mainGlue_started (w : SyncWorld) (c : Choice) (m : World) : (w.mainGlue c m).state.glue.started = w.glue.started := by
  unfold SyncWorld.mainGlue
  dsimp only
  have hl : (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
      else ({ w with main := m } : SyncWorld).view.unchanged).state.glue.started = w.glue.started := by
    split
    · rw [launchGlue_started]; rfl
    · rfl
  split
  · rw [then_started _ _ (fun t => afterChannels_started _ _), then_started _ _ (fun t => afterAccount_started _ _), hl]
  · rw [then_started _ _ (fun t => afterAccount_started _ _), hl]

theorem startOthers_started (m : World) (st : One.Stepped Unit) (h : (startOthers m st).state.glue.started = true) :
    st.state.glue.started = true ∨ m.chan.core.isSome = true := by
  unfold startOthers at h
  split at h
  · rename_i hc; right; revert hc; cases m.chan.core.isSome <;> simp
  · exact .inl h

theorem startedOk_step {w w' : SyncWorld} (I : SInv w) (hs : w.StartedOk) (s : SStep w w') : w'.StartedOk := by
  have I' := sInv_step I s
  obtain ⟨c, hn⟩ := s
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      have st : Step w.main m := .next c hm
      have hc := I'.cl.cores
      rw [afterMain_main] at hc
      intro hst
      rw [afterMain_main]
      unfold SyncWorld.afterMain at hst
      split at hst
      · cases hst
      · split at hst
        · exact state_some_of_step I.inv st (hs hst)
        · rw [settle_started] at hst
          rcases startOthers_started m _ hst with h1 | h1
          · rw [mainGlue_started] at h1
            exact state_some_of_step I.inv st (hs h1)
          · rw [h1] at hc
            exact (Bool.and_eq_true _ _ |>.mp hc.symm).2
  | firstPage cs hole =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      intro hst
      simp only [SyncWorld.adopt] at hst
      rw [glueStep_started _ _ _ (.inl ⟨_, _, rfl⟩)] at hst
      exact hs hst
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      intro hst
      simp only [SyncWorld.adopt] at hst
      rw [glueStep_started _ _ _ (.inr (.inl ⟨_, rfl⟩))] at hst
      exact hs hst
    · cases hn
  | tick c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      intro hst
      simp only [SyncWorld.adopt] at hst
      rw [glueStep_started _ _ _ (.inr (.inr (.inl rfl)))] at hst
      exact hs hst
    · cases hn
  | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      intro hst
      simp only [SyncWorld.adopt] at hst
      rw [glueStep_started _ _ _ (.inr (.inr (.inr rfl)))] at hst
      exact hs hst
    · cases hn
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    obtain ⟨rfl, -⟩ := next_recordPage hm
    exact hs
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    obtain ⟨p, -, -, -, rfl⟩ := next_observe hm
    intro hst
    simp only [SyncWorld.observed] at hst
    rw [settle_started, afterChannels_started] at hst
    rw [observed_main, chFeed_store]
    exact hs hst
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ => rw [sw_domain_eq rfl hn]; exact hs
  | hs _ => rw [sw_hist_eq hn]; exact hs

theorem startedOk_reaches {w : SyncWorld} (h : SReachable w) : w.StartedOk := by
  induction h with
  | initial | fresh => intro h; cases h
  | step hr s ih => exact startedOk_step (sw_inv hr) ih s

/-- The one step's other machines have not started while the store has no state. -/
theorem sw_silent_before_state {w : SyncWorld} (h : SReachable w) (hn : w.main.store.state = none) :
    w.glue.started = false := by
  cases hg : w.glue.started with
  | false => rfl
  | true => have := startedOk_reaches h hg; rw [hn] at this; cases this

/-! ### The status is the real channels' -/

section Status

/-! ### The priority machine reports the flip -/

theorem prio_flip_report (p : Priority.State) (y : Priority.Input) (hp : (p.step y).state.phase = .chatListCurrent)
    (h0 : p.phase ≠ .chatListCurrent) : Priority.Effect.status .chatListCurrent ∈ (p.step y).effects.toList := by
  unfold Priority.State.step at hp ⊢
  split at hp
  · cases y with
    | chainStarted =>
      exfalso
      simp only [Priority.State.stepMain, Priority.State.onChainStarted] at hp
      split at hp <;> split at hp <;> simp_all
    | chainEnded =>
      simp only [Priority.State.stepMain, Priority.State.settle] at hp ⊢
      split
      · simp
      · rename_i hc; split at hp
        · exact absurd ‹_› hc
        · exact absurd hp h0
    | idle =>
      exfalso
      simp only [Priority.State.stepMain, Priority.State.onIdle, Priority.State.release] at hp
      split at hp <;> split at hp <;> simp_all
    | firstPage cs hole pend =>
      simp only [Priority.State.stepMain, Priority.State.settle] at hp ⊢
      split
      · simp
      · rename_i hc; split at hp
        · exact absurd ‹_› hc
        · exact absurd hp h0
    | pending cs =>
      simp only [Priority.State.stepMain, Priority.State.settle] at hp ⊢
      split
      · simp
      · rename_i hc; split at hp
        · exact absurd ‹_› hc
        · exact absurd hp h0
    | timerFired t =>
      exfalso
      simp only [Priority.State.stepMain, Priority.State.onTimerFired, Priority.State.release] at hp
      split at hp
      · split at hp <;> simp_all
      · exact h0 hp
  · exact absurd hp h0


variable {H : Type}

/-! ### A report among a fold's effects -/

theorem fold_report_keep {α : Type} (l : List α) (f : State H → α → Stepped H) (acc : Stepped H)
    (h : Reported acc.effects) :
    Reported (l.foldl (fun acc x => { state := (f acc.state x).state, effects := acc.effects ++ (f acc.state x).effects })
      acc).effects := by
  induction l generalizing acc with
  | nil => exact h
  | cons x l ih =>
    simp only [List.foldl]
    apply ih
    simp only [Reported, Array.toList_append, List.mem_append] at h ⊢
    exact .inl h

theorem fold_report_mem {α : Type} (l : List α) (f : State H → α → Stepped H) (a : α) (ha : a ∈ l)
    (hf : ∀ t, Reported (f t a).effects) (acc : Stepped H) :
    Reported (l.foldl (fun acc x => { state := (f acc.state x).state, effects := acc.effects ++ (f acc.state x).effects })
      acc).effects := by
  induction l generalizing acc with
  | nil => cases ha
  | cons x l ih =>
    simp only [List.foldl]
    rcases List.mem_cons.mp ha with rfl | hm
    · apply fold_report_keep
      simp only [Reported, Array.toList_append, List.mem_append]
      exact .inr (hf _)
    · exact ih hm _

/-! ### A flip of the priority machine is reported -/

theorem priorityGlue_status (s : State H) : Reported (s.priorityGlue (.status .chatListCurrent)).effects := by
  simp [State.priorityGlue, Reported, reportEffect]

theorem stepPriority_flip (s : State H) (y : Priority.Input)
    (hp : (s.stepPriority y).state.sync.priority.phase = .chatListCurrent) (h0 : s.sync.priority.phase ≠ .chatListCurrent) :
    Reported (s.stepPriority y).effects := by
  rw [stepPriority_sync] at hp
  have hm := prio_flip_report _ _ hp h0
  unfold State.stepPriority
  dsimp only
  rw [← Array.foldl_toList]
  exact fold_report_mem _ (fun t e => t.priorityGlue e) _ hm (fun t => priorityGlue_status t) _

theorem refreshPending_flip (s : State H) (force : Bool)
    (hp : (s.refreshPending force).state.sync.priority.phase = .chatListCurrent)
    (h0 : s.sync.priority.phase ≠ .chatListCurrent) : Reported (s.refreshPending force).effects := by
  unfold State.refreshPending at hp ⊢
  split at hp
  · exact absurd hp h0
  · rename_i hc
    rw [if_neg hc]
    dsimp only at hp ⊢
    split at hp
    · rename_i hq
      rw [if_pos hq]
      exact stepPriority_flip _ _ hp h0
    · rename_i hq
      exact absurd hp h0

/-! ### Glue that cannot flip -/

/-- `t`'s priority machine says `chatListCurrent` only if `s`'s did. -/
def NoFlip (s t : State H) : Prop :=
  t.sync.priority.phase = .chatListCurrent → s.sync.priority.phase = .chatListCurrent

theorem NoFlip.ofSync {s t : State H} (h : t.sync = s.sync) : NoFlip s t := fun hp => h ▸ hp

theorem NoFlip.trans {s t u : State H} (h1 : NoFlip s t) (h2 : NoFlip t u) : NoFlip s u := fun hp => h1 (h2 hp)

theorem prio_noFlip_chainStarted (p : Priority.State) :
    (p.step .chainStarted).state.phase = .chatListCurrent → p.phase = .chatListCurrent := by
  unfold Priority.State.step
  split
  · intro hp
    simp only [Priority.State.stepMain, Priority.State.onChainStarted] at hp
    split at hp <;> split at hp <;> simp_all
  · exact id

theorem prio_noFlip_idle (p : Priority.State) :
    (p.step .idle).state.phase = .chatListCurrent → p.phase = .chatListCurrent := by
  unfold Priority.State.step
  split
  · intro hp
    simp only [Priority.State.stepMain, Priority.State.onIdle, Priority.State.release] at hp
    split at hp <;> split at hp <;> simp_all
  · exact id

theorem stepPriority_noFlip (s : State H) (y : Priority.Input)
    (hy : (s.sync.priority.step y).state.phase = .chatListCurrent → s.sync.priority.phase = .chatListCurrent) :
    NoFlip s (s.stepPriority y).state := by
  intro hp; rw [stepPriority_sync] at hp; exact hy hp

theorem preScan_noFlip (s : State H) (e : Account.Effect H) : NoFlip s (s.preScan e).state := by
  unfold State.preScan
  split
  · exact stepPriority_noFlip _ _ (prio_noFlip_idle _)
  · split
    · exact NoFlip.ofSync rfl
    · unfold State.startChain
      dsimp only
      exact stepPriority_noFlip _ _ (prio_noFlip_chainStarted _)
  · exact NoFlip.ofSync rfl
  · exact NoFlip.ofSync rfl

theorem fold_noFlip {α : Type} (l : List α) (f : State H → α → Stepped H) (hf : ∀ t a, NoFlip t (f t a).state)
    (acc : Stepped H) :
    NoFlip acc.state
      (l.foldl (fun acc x => { state := (f acc.state x).state, effects := acc.effects ++ (f acc.state x).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact NoFlip.ofSync rfl
  | cons x l ih => simp only [List.foldl]; exact (hf acc.state x).trans (ih _)

theorem preScanAll_noFlip (s : State H) (effects : Array (Account.Effect H)) : NoFlip s (s.preScanAll effects).state := by
  unfold State.preScanAll
  rw [← Array.foldl_toList]
  exact fold_noFlip _ (fun t e => t.preScan e) (fun t e => preScan_noFlip t e) _

theorem glueFold_sync (effects : Array (Sync.Effect H)) (acc : Stepped H) :
    (effects.foldl (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
      acc).state.sync = acc.state.sync :=
  arrayFoldl_sync effects
    (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    (fun acc e => glueOne_sync acc.state e) acc

theorem afterAccount_noFlip (s : State H) (effects : Array (Account.Effect H)) : NoFlip s (s.afterAccount effects).state := by
  have h1 : NoFlip s (s.preRun (.account .launched) (effects.map .account)).state := by
    unfold State.preRun
    dsimp only
    split
    · exact preScanAll_noFlip _ _
    · exact NoFlip.ofSync rfl
  have h2 := glueFold_sync (effects.map Sync.Effect.account)
    { state := (s.preRun (.account .launched) (effects.map .account)).state, effects := #[] }
  intro hp
  apply h1
  simp only [State.afterAccount, State.afterMachine, State.afterRun, State.unchanged] at hp
  rw [h2] at hp
  exact hp

theorem launchGlue_noFlip (s : State H) : NoFlip s s.launchGlue.state := by
  intro hp
  simp only [State.launchGlue, State.stepNow, State.beforeRun, State.unchanged, State.stepMachine, Sync.State.step,
    State.preRun, State.afterRun] at hp
  rw [glueFold_sync] at hp
  exact prio_noFlip_chainStarted _ hp

/-! ### A channel step's glue: a flip is the first page's report, and sound -/

theorem afterChannels_sound (s : State H) (effects : Array (Channels.Effect H))
    (hp : (s.afterChannels effects).state.sync.priority.phase = .chatListCurrent)
    (h0 : s.sync.priority.phase ≠ .chatListCurrent) : Sound (s.afterChannels effects).state := by
  unfold State.afterChannels State.afterMachine at hp ⊢
  dsimp only at hp ⊢
  simp only [State.preRun, State.afterRun, State.unchanged] at hp ⊢
  have hs := glueFold_sync (effects.map Sync.Effect.channels) ({ state := s, effects := #[] } : Stepped H)
  apply refreshPending_sound
  apply refreshPending_flip _ _ hp
  rw [hs]; exact h0

/-! ### The machines but the priority machine are as the glue found them -/

theorem Moves.channels {a b : Sync.State H} (h : Moves a b) : b.channels = a.channels := by
  have := congrArg Sync.State.channels h.1; exact this

theorem afterMachine_moves (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    Moves s.sync (s.afterMachine x effects).state.sync := by
  unfold State.afterMachine
  dsimp only
  exact (preRun_moves s x effects).trans
    ((Moves.ofEq (glueFold_sync effects { state := (s.preRun x effects).state, effects := #[] })).trans
      (afterRun_moves _ x))

theorem launchGlue_moves (s : State H) : Moves s.sync s.launchGlue.state.sync := by
  unfold State.launchGlue
  have := stepNow_moves ({ s with glue := { s.glue with launched := true, launchHold := s.isMainApp } } : State H)
    (.priority .chainStarted)
  simpa [runMachine, isPriority] using this

/-! ### Sound through the glue that ends a move -/

theorem Sound.ofSame {s t : State H} (h : Sound s) (hs : t.sync = s.sync) (hp : t.glue.page = s.glue.page) : Sound t := by
  obtain ⟨h1, h2, h3, h4⟩ := h
  exact ⟨hs ▸ h1, hp ▸ h2, hp ▸ h3, fun c hc => hs ▸ h4 c (hp ▸ hc)⟩

theorem absorb_page (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.glue.page = s.glue.page := by
  unfold State.absorb
  apply arrayFoldl_field (fun t : State H => t.glue.page)
  intro acc e
  split
  · split
    · unfold State.absorbOne
      split
      · rfl
      · split <;> rfl
      · split <;> rfl
      · rfl
    · rfl
  · rfl

theorem withWake_page (st : Stepped H) : st.withWake.state.glue.page = st.state.glue.page := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem onStoredStateRead_page (s : State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    (s.onStoredStateRead b holes).state.glue.page = s.glue.page := by
  unfold State.onStoredStateRead; split <;> rfl


theorem startOthers_sync (m : World) (st : One.Stepped Unit) : (startOthers m st).state.sync = st.state.sync := by
  unfold startOthers; split
  · simp only [One.Stepped.then]; exact onStoredStateRead_sync _ _ _
  · rfl

theorem startOthers_page (m : World) (st : One.Stepped Unit) :
    (startOthers m st).state.glue.page = st.state.glue.page := by
  unfold startOthers; split
  · simp only [One.Stepped.then]; exact onStoredStateRead_page _ _ _
  · rfl

theorem settle_prio (w : SyncWorld) (st : One.Stepped Unit) : (w.settle st).prio = st.state.sync.priority := by
  simp only [SyncWorld.settle, SyncWorld.adopt]
  rw [withWake_sync, absorb_sync]

theorem settle_page (w : SyncWorld) (st : One.Stepped Unit) : (w.settle st).glue.page = st.state.glue.page := by
  simp only [SyncWorld.settle, SyncWorld.adopt]
  rw [withWake_page, absorb_page]

theorem work_view (w : SyncWorld) (c : ChannelId) : w.work c = Priority.channelHasWork (w.view.sync.channels.get c) := by
  unfold SyncWorld.work SyncWorld.view
  cases w.main.chan.core with
  | some core => rfl
  | none => simp [One.initial, Channels.initial, Channels.State.get, Priority.channelHasWork]

theorem settle_view_channels (v : SyncWorld) (st : One.Stepped Unit) :
    (v.settle st).view.sync.channels = v.view.sync.channels := rfl

/-- A sound end of a move's glue is the world's `chatListCurrent` definition with the real channels. -/
theorem settle_pageCurrentReal (v : SyncWorld) (st : One.Stepped Unit) (hs : Sound st.state)
    (hch : st.state.sync.channels = v.view.sync.channels) : (v.settle st).pageCurrentReal := by
  obtain ⟨h1, h2, h3, h4⟩ := hs
  refine ⟨by rw [settle_prio]; exact h1, by rw [settle_page]; exact h2, by rw [settle_page]; exact h3, ?_⟩
  intro c hc
  rw [settle_page] at hc
  rw [work_view, settle_view_channels]
  rw [← hch]; exact h4 c hc

/-! ### A main move's glue -/

theorem mainGlue_moves (w : SyncWorld) (c : Choice) (m : World) :
    Moves ({ w with main := m } : SyncWorld).view.sync (w.mainGlue c m).state.sync := by
  unfold SyncWorld.mainGlue
  dsimp only
  have hl : Moves ({ w with main := m } : SyncWorld).view.sync
      (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
        else ({ w with main := m } : SyncWorld).view.unchanged).state.sync := by
    split
    · exact launchGlue_moves _
    · exact Moves.refl _
  split
  · simp only [One.Stepped.then]
    exact (hl.trans (afterMachine_moves _ _ _)).trans (afterMachine_moves _ _ _)
  · simp only [One.Stepped.then]
    exact hl.trans (afterMachine_moves _ _ _)

/-- A main move's glue says `chatListCurrent`, which the world's priority machine did not, only through a channel
step's report of the first page, and then soundly. -/
theorem mainGlue_sound (w : SyncWorld) (c : Choice) (m : World) (h0 : w.prio.phase ≠ .chatListCurrent)
    (hp : (w.mainGlue c m).state.sync.priority.phase = .chatListCurrent) : Sound (w.mainGlue c m).state := by
  unfold SyncWorld.mainGlue at hp ⊢
  dsimp only at hp ⊢
  have hv : ({ w with main := m } : SyncWorld).view.sync.priority.phase ≠ .chatListCurrent := h0
  have hl : NoFlip ({ w with main := m } : SyncWorld).view
      (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
        else ({ w with main := m } : SyncWorld).view.unchanged).state := by
    split
    · exact launchGlue_noFlip _
    · exact NoFlip.ofSync rfl
  split at hp
  · rw [if_pos ‹_›]
    simp only [One.Stepped.then] at hp ⊢
    apply afterChannels_sound _ _ hp
    intro hc
    exact hv (hl (afterAccount_noFlip _ _ hc))
  · exact absurd (hl (afterAccount_noFlip _ _ (by simpa only [One.Stepped.then] using hp))) hv

/-! ### The inbox's run -/

theorem glueOne_status (t : One.State Unit) : Reported (t.glueOne (.priority (.status .chatListCurrent))).effects := by
  show Reported (t.priorityGlue (.status .chatListCurrent)).effects
  exact priorityGlue_status t

/-- `stepNow_priority_report`'s converse: a report before the run, or the priority machine's, reaches the step's
effects. -/
theorem stepNow_priority_reports (t : One.State Unit) (y : Priority.Input)
    (h : Reported (t.beforeRun (.priority y)).effects ∨
      Priority.Effect.status .chatListCurrent ∈ ((t.beforeRun (.priority y)).state.sync.priority.step y).effects) :
    Reported (t.stepNow (.priority y)).effects := by
  unfold One.State.stepNow
  simp only [One.State.preRun, One.State.unchanged]
  rw [← Array.foldl_toList]
  rcases h with h | h
  · simp only [Reported, Array.toList_append, List.mem_append] at h ⊢
    exact .inl (.inl (.inl h))
  · have hm : Sync.Effect.priority (.status .chatListCurrent) ∈
        ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).effects.toList := by
      simp only [One.State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map]
      exact ⟨_, Array.mem_toList_iff.mpr h, rfl⟩
    have hg := fold_report_mem _ (fun u e => u.glueOne e) (Sync.Effect.priority (.status .chatListCurrent)) hm
      glueOne_status
      { state := { (t.beforeRun (.priority y)).state with
          sync := ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).state }, effects := #[] }
    simp only [Reported, Array.toList_append, List.mem_append] at hg ⊢
    exact .inl (.inr hg)

theorem beforeRun_flip (t : One.State Unit) (y : Priority.Input)
    (hp : (t.beforeRun (.priority y)).state.sync.priority.phase = .chatListCurrent)
    (h0 : t.sync.priority.phase ≠ .chatListCurrent) : Reported (t.beforeRun (.priority y)).effects := by
  unfold One.State.beforeRun at hp ⊢
  split at hp
  · exact refreshPending_flip _ _ hp h0
  · exact absurd hp h0

theorem stepNow_priority_flip (t : One.State Unit) (y : Priority.Input)
    (hp : (t.stepNow (.priority y)).state.sync.priority.phase = .chatListCurrent)
    (h0 : t.sync.priority.phase ≠ .chatListCurrent) : Reported (t.stepNow (.priority y)).effects := by
  apply stepNow_priority_reports
  rw [(stepNow_priority_state t y).1] at hp
  by_cases hb : (t.beforeRun (.priority y)).state.sync.priority.phase = .chatListCurrent
  · exact .inl (beforeRun_flip t y hb h0)
  · exact .inr (Array.mem_toList_iff.mp (prio_flip_report _ _ hp hb))

theorem run_flip (s : One.State Unit) (hpri : ∀ p, s.next = some p → ∃ y, p.input = .priority y)
    (hp : s.run.state.sync.priority.phase = .chatListCurrent) (h0 : s.sync.priority.phase ≠ .chatListCurrent) :
    Reported s.run.effects := by
  unfold One.State.run at hp ⊢
  split at hp
  · simp only [One.Stepped.then] at hp
    rw [fire_sync] at hp
    exact absurd hp h0
  · rename_i p hn
    obtain ⟨y, hy⟩ := hpri p hn
    dsimp only at hp ⊢
    have hs : (s.dropNext.fire.state.asRun p.input).1.sync = s.sync := by
      rw [asRun_sync, fire_sync, dropNext_sync]
    have hpr : ∃ z, (s.dropNext.fire.state.asRun p.input).2 = .priority z := by
      rw [hy]; unfold One.State.asRun; split
      · exact ⟨_, rfl⟩
      · exact ⟨_, rfl⟩
      · exact ⟨y, rfl⟩
    obtain ⟨z, hz⟩ := hpr
    rw [hz] at hp ⊢
    have := stepNow_priority_flip _ z hp (by rw [hs]; exact h0)
    simp only [Reported, Array.toList_append, List.mem_append] at this ⊢
    exact .inl (.inr this)


/-! ### The priority machine knows a page only once the glue read one -/

theorem knownOk_of {s t : One.State Unit} (h : KnownOk s) (hp : PK s t) (hc : t.ck = s.ck) : KnownOk t := by
  simp only [One.State.ck, Prod.mk.injEq] at hc
  refine ⟨fun hk => ?_, fun hk => ?_⟩
  · rcases hp hk with h' | h'
    · rw [hc.2.1]; exact h.1 h'
    · rw [hc.2.1]; exact h'
  · simp only [One.State.isMainApp, hc.1]; exact h.2 (by rw [← hc.2.1]; exact hk)

theorem afterMachine_PK (s : One.State Unit) (x : Sync.Input Unit) (effects : Array (Sync.Effect Unit)) :
    PK s (s.afterMachine x effects).state ∧ (s.afterMachine x effects).state.ck = s.ck := by
  have h1 := preRun_PK s x effects
  have c1 := preRun_ck s x effects
  have hs := glueFold_sync effects { state := (s.preRun x effects).state, effects := #[] }
  have hc := arrayFoldl_field One.State.ck
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    effects (fun acc e => glueOne_ck acc.state e) ({ state := (s.preRun x effects).state, effects := #[] } : One.Stepped Unit)
  unfold One.State.afterMachine
  dsimp only
  refine ⟨PK.trans (PK.trans h1 (PK.ofSync (congrArg Sync.State.priority hs)) (congrArg (fun q : Config × Bool × Clock × Nat => q.2.1) c1))
    (afterRun_PK _ x) ?_, ?_⟩
  · have := congrArg (fun q : Config × Bool × Clock × Nat => q.2.1) (hc.trans c1)
    exact this
  · rw [afterRun_ck, hc, c1]

theorem afterChannels_PK (s : One.State Unit) (effects : Array (Channels.Effect Unit)) :
    PK s (s.afterChannels effects).state ∧ (s.afterChannels effects).state.ck = s.ck := afterMachine_PK _ _ _

theorem launchGlue_PK (s : One.State Unit) : PK s s.launchGlue.state ∧ s.launchGlue.state.ck = s.ck := by
  unfold One.State.launchGlue
  refine ⟨PK.trans (PK.ofSync rfl) (stepNow_PK _ _ (fun _ _ _ h => by cases h)) rfl, ?_⟩
  rw [stepNow_ck]; rfl

theorem then_PK {a : One.Stepped Unit} {b : One.State Unit → One.Stepped Unit} {s : One.State Unit}
    (ha : PK s a.state ∧ a.state.ck = s.ck) (hb : ∀ t, PK t (b t).state ∧ (b t).state.ck = t.ck) :
    PK s (a.then b).state ∧ (a.then b).state.ck = s.ck := by
  simp only [One.Stepped.then]
  refine ⟨PK.trans ha.1 (hb _).1 (by have := congrArg (fun q : Config × Bool × Clock × Nat => q.2.1) ha.2; exact this),
    (hb _).2.trans ha.2⟩

theorem mainGlue_PK (w : SyncWorld) (c : Choice) (m : World) :
    PK ({ w with main := m } : SyncWorld).view (w.mainGlue c m).state ∧
      (w.mainGlue c m).state.ck = ({ w with main := m } : SyncWorld).view.ck := by
  unfold SyncWorld.mainGlue
  dsimp only
  have hl : PK ({ w with main := m } : SyncWorld).view
      (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
        else ({ w with main := m } : SyncWorld).view.unchanged).state ∧
      (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
        else ({ w with main := m } : SyncWorld).view.unchanged).state.ck = ({ w with main := m } : SyncWorld).view.ck := by
    split
    · exact launchGlue_PK _
    · exact ⟨PK.ofSync rfl, rfl⟩
  split
  · exact then_PK (then_PK hl (fun t => afterMachine_PK _ _ _)) (fun t => afterMachine_PK _ _ _)
  · exact then_PK hl (fun t => afterMachine_PK _ _ _)

/-- The world's priority machine knows a page only once the glue read one. -/
def _root_.Model.SyncWorld.KnownOkW (w : SyncWorld) : Prop := w.prio.known = true → w.glue.page.known = true

theorem knownOk_view {w : SyncWorld} (h : w.KnownOkW) : KnownOk w.view := ⟨h, fun _ => rfl⟩

theorem knownOkW_of_state {v : SyncWorld} {st : One.Stepped Unit}
    (h : st.state.sync.priority.known = true → st.state.glue.page.known = true) : (v.settle st).KnownOkW := by
  intro hk
  rw [settle_prio] at hk
  rw [settle_page]
  exact h hk

theorem knownOkW_adopt {v : SyncWorld} {st : One.Stepped Unit} (h : KnownOk st.state) : (v.adopt st).KnownOkW :=
  fun hk => h.1 hk

theorem knownOkW_step {w w' : SyncWorld} (hw : w.KnownOkW) (s : SStep w w') : w'.KnownOkW := by
  obtain ⟨c, hn⟩ := s
  have hv := knownOk_view hw
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      unfold SyncWorld.afterMain
      split
      · intro hk; simp [Priority.initial] at hk
      · split
        · exact hw
        · apply knownOkW_of_state
          have hm := mainGlue_PK w c m
          have hk : KnownOk (w.mainGlue c m).state :=
            knownOk_of (s := ({ w with main := m } : SyncWorld).view) hv hm.1 hm.2
          intro h
          rw [startOthers_page]; rw [startOthers_sync] at h; exact hk.1 h
  | firstPage cs hole =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact knownOkW_adopt (knownOk_step _ _ _ hv)
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact fun hk => (knownOk_step w.view _ _ hv).1 hk
    · cases hn
  | tick c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact knownOkW_adopt (knownOk_step _ _ _ hv)
    · cases hn
  | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact knownOkW_adopt (knownOk_step _ _ _ hv)
    · cases hn
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    obtain ⟨rfl, -⟩ := next_recordPage hm
    exact hw
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    apply knownOkW_of_state
    have hk := afterChannels_PK ({ w with main := m } : SyncWorld).view
      ((List.drop w.main.chan.effects.length m.chan.effects).toArray)
    have hv' := knownOk_view (w := { w with main := m }) hw
    exact (knownOk_of hv' hk.1 hk.2).1
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ => rw [sw_domain_eq rfl hn]; exact hw
  | hs _ => rw [sw_hist_eq hn]; exact hw

theorem knownOkW_reaches {w : SyncWorld} (h : SReachable w) : w.KnownOkW := by
  induction h with
  | initial | fresh => intro hk; simp [Priority.initial] at hk
  | step _ s ih => exact knownOkW_step ih s

/-! ### The status theorem -/

theorem hostStep_sync (s : One.State Unit) (c : One.Clock) (x : One.HostInput Unit) :
    (s.step c (.host x)).state.sync = s.sync := by
  unfold One.State.step
  dsimp only
  rw [withWake_sync, absorb_sync]
  simp only [One.State.stepInput]
  rw [then_sync _ _ fire_sync, onHost_sync, takeClock_sync]

theorem step_run_sound (s : One.State Unit) (c : One.Clock) (hk : KnownOk s)
    (hpri : ∀ p, s.next = some p → ∃ y, p.input = .priority y)
    (hp : (s.step c .run).state.sync.priority.phase = .chatListCurrent) (h0 : s.sync.priority.phase ≠ .chatListCurrent) :
    Sound (s.step c .run).state := by
  unfold One.State.step at hp ⊢
  dsimp only at hp ⊢
  rw [withWake_sync, absorb_sync] at hp
  simp only [One.State.stepInput] at hp ⊢
  have hr := run_flip (s.takeClock c) (by rw [next_takeClock]; exact hpri) hp (by rw [takeClock_sync]; exact h0)
  have hs := run_sound (s.takeClock c) hk hr
  apply Sound.ofSame hs
  · rw [withWake_sync, absorb_sync]
  · rw [withWake_page, absorb_page]

theorem afterMain_kill (w : SyncWorld) (m : World) : w.afterMain .kill m = w.domainsAfterMain .kill { main := m } :=
  rfl

theorem afterMain_ext (w : SyncWorld) (c : Choice) (m : World) (hc : c.isExt = true) :
    w.afterMain c m = w.domainsAfterMain c { w with main := m } := by
  unfold SyncWorld.afterMain
  split
  · cases hc
  · rw [if_pos hc]

theorem afterMain_glue (w : SyncWorld) (c : Choice) (m : World) (hk : c ≠ .kill) (hc : c.isExt = false) :
    w.afterMain c m = (w.domainsAfterMain c { w with main := m }).settle (startOthers m (w.mainGlue c m)) := by
  unfold SyncWorld.afterMain
  split
  · exact absurd rfl hk
  · rw [if_neg (by simp [hc])]

/-- A move after which the priority machine says `chatListCurrent`, which it did not before, leaves the chain
committed, the first page read with no hole above it, and none of the page's channels with work in the app's channel
machine. -/
theorem sw_status_sound {w w' : SyncWorld} (h : SReachable w) {c : SChoice} (hn : w.next c = some w')
    (hp : w'.prio.phase = .chatListCurrent) (h0 : w.prio.phase ≠ .chatListCurrent) : w'.pageCurrentReal := by
  have hk := knownOk_view (knownOkW_reaches h)
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      by_cases hkill : c = .kill
      · subst hkill; rw [afterMain_kill] at hp; simp [Priority.initial] at hp
      · cases hext : c.isExt
        · rw [afterMain_glue w c m hkill hext] at hp ⊢
          rw [settle_prio, startOthers_sync] at hp
          have hs := mainGlue_sound w c m h0 hp
          apply settle_pageCurrentReal
          · exact Sound.ofSame hs (startOthers_sync _ _) (startOthers_page _ _)
          · rw [startOthers_sync, Moves.channels (mainGlue_moves w c m)]; rfl
        · rw [afterMain_ext w c m hext] at hp; exact absurd hp h0
  | firstPage cs hole =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      exfalso; simp only [SyncWorld.adopt] at hp; rw [hostStep_sync] at hp; exact h0 hp
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exfalso; simp only [SyncWorld.adopt] at hp; rw [hostStep_sync] at hp; exact h0 hp
    · cases hn
  | tick c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      exfalso; simp only [SyncWorld.adopt] at hp; rw [hostStep_sync] at hp; exact h0 hp
    · cases hn
  | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · rename_i hcond
      cases hn
      have hpri : ∀ p, w.view.next = some p → ∃ y, p.input = .priority y := by
        intro p hp'
        have hr : w.runsPriority = true := by simp only [Bool.and_eq_true] at hcond; exact hcond.2
        unfold SyncWorld.runsPriority at hr
        rw [hp'] at hr
        dsimp only at hr
        split at hr
        · exact ⟨_, ‹_›⟩
        · cases hr
      have hs := step_run_sound w.view w.clock hk hpri hp h0
      obtain ⟨h1, h2, h3, h4⟩ := hs
      refine ⟨h1, h2, h3, fun ch hc => ?_⟩
      rw [work_view]
      have hch : (w.view.step w.clock .run).state.sync.channels = w.view.sync.channels := by
        rw [one_channels_steps]
        simp only [fedChannels, fedOne]
        cases hnx : w.view.next with
        | none => rfl
        | some p =>
          obtain ⟨y, hy⟩ := hpri p hnx
          simp only [Option.map_some, hy]; rfl
      show Priority.channelHasWork (w.view.sync.channels.get ch) = false
      rw [← hch]; exact h4 ch hc
    · cases hn
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact absurd hp h0
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    simp only [SyncWorld.observed] at hp ⊢
    rw [settle_prio] at hp
    have hs := afterChannels_sound _ _ hp h0
    apply settle_pageCurrentReal _ _ hs
    exact Moves.channels (afterMachine_moves _ _ _)
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ => rw [(sw_domain_frame rfl hn).2.2.1] at hp; exact absurd hp h0
  | hs _ => rw [sw_hist_eq hn] at hp; exact absurd hp h0

end Status

end Proofs
