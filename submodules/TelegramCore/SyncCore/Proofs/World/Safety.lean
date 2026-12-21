import Proofs.World.Invariant
import Proofs.Account.Extension

/-! The safety theorems (design section 7) over the M2b world, with the notification extension as a second writer and
the account reset: in every reachable world the store agrees with the server outside its holes (`agrees_always`); no
step lowers the stored pts except an account reset's write, which sets it to its reply pts (`pts_monotone`); a step
deletes a stored message only when the server no longer has it, or in a chat's ghost tail by a reset's write
(`deletes_only_known`); the extension never resets (`extension_never_resets`). Only a commit (the app's or the
extension's) and a reset's write change the store (`step_store`). -/

namespace Proofs

open Model SyncCore SyncCore.Account

theorem feed_store (w : World) (i : Input Unit) : (w.feed i).store = w.store := by
  unfold World.feed; split <;> rfl

theorem extFeed_store (w : World) (i : Input Unit) : (w.extFeed i).store = w.store := by
  unfold World.extFeed; split <;> rfl

theorem feed_server (w : World) (i : Input Unit) : (w.feed i).server = w.server := by
  unfold World.feed; split <;> rfl

theorem extFeed_server (w : World) (i : Input Unit) : (w.extFeed i).server = w.server := by
  unfold World.extFeed; split <;> rfl

/-- The account's part of a store: everything but the channels' (`Store.channels`), which no account law reads. -/
def _root_.Model.Store.acct (s : Store) : Store := { s with channels := {} }

theorem chFeed_store (w : World) (i : Channels.Input Unit) : (w.chFeed i).store = w.store := by
  obtain ⟨cw, h⟩ := chFeed_eq w i; rw [h]

theorem chFeed_ext (w : World) (i : Channels.Input Unit) : (w.chFeed i).ext = w.ext ∧
    (w.chFeed i).extEffects = w.extEffects := by
  obtain ⟨cw, h⟩ := chFeed_eq w i; rw [h]; exact ⟨rfl, rfl⟩

theorem chFeed_fold_eq {α : Type} (w : World) (l : List α) (f : α → Channels.Input Unit) :
    ∃ cw, l.foldl (fun w x => w.chFeed (f x)) w = { w with chan := cw } := by
  induction l generalizing w with
  | nil => exact ⟨w.chan, rfl⟩
  | cons x rest ih =>
    obtain ⟨cw, h⟩ := chFeed_eq w (f x)
    obtain ⟨cw', h'⟩ := ih (w.chFeed (f x))
    exact ⟨cw', by simp only [List.foldl_cons]; rw [h', h]⟩

/-- A property no change of the channel machine's part breaks holds after its machine takes an input. -/
theorem chFeed_keeps (P : World → Prop) (hc : ∀ v cw, P v → P { v with chan := cw }) {v : World}
    (i : Channels.Input Unit) (h : P v) : P (v.chFeed i) := by
  obtain ⟨cw, e⟩ := chFeed_eq v i; rw [e]; exact hc v cw h

/-- … and after the reset's channel notices (M8a: the listed channels only). -/
theorem fold_ite_keeps {α : Type} (P : World → Prop) (hc : ∀ v cw, P v → P { v with chan := cw }) (l : List α)
    (p : α → Bool) (f : α → Channels.Input Unit) {v : World} (h : P v) :
    P (l.foldl (fun w x => if p x then w.chFeed (f x) else w) v) := by
  induction l generalizing v with
  | nil => exact h
  | cons x rest ih =>
    simp only [List.foldl_cons]
    split
    · exact ih (chFeed_keeps P hc _ h)
    · exact ih h

/-- … and after the channel machine starts. -/
theorem channelsStarted_keeps (P : World → Prop) (hc : ∀ v cw, P v → P { v with chan := cw }) {v : World}
    (h : P v) : P v.channelsStarted := by
  unfold World.channelsStarted; dsimp only; split
  · exact hc _ _ h
  · exact chFeed_keeps P hc _ (hc _ _ h)

theorem mutated_store (w : World) (m : Mutation) : (w.mutated m).store = w.store ∧ (w.mutated m).ext = w.ext ∧
    (w.mutated m).extEffects = w.extEffects := by
  unfold World.mutated; dsimp only; split
  · split <;> exact ⟨rfl, rfl, rfl⟩
  · exact ⟨rfl, rfl, rfl⟩
  · exact ⟨rfl, rfl, rfl⟩

/-- How a step changes the store's account part: not at all, by a commit of a plan the store may take, or by an
answered reset's write; the last two leave the server as it is. (The channels' part moves by the channel machine's
commits, the coordinator's owed resets and the reset's channel writes.) -/
def StoreChange (w w' : World) : Prop :=
  w'.store.acct = w.store.acct ∨
  (∃ p, PlanOk w.server w.limits p ∧ w'.store.acct = (w.store.commit p).store.acct ∧ w'.server = w.server) ∨
  (∃ x ∈ w.accountResetAnswers, w.store.state.isSome = true ∧
    w'.store.acct = (w.store.accountResetWrite x.2.2 x.2.1).acct ∧ w'.server = w.server) ∨
  (∃ x ∈ w.firstLaunchAnswers, w.store.state = none ∧
    w'.store.acct = (w.store.firstLaunchTo x.2.2 x.2.1).acct ∧ w'.server = w.server)

theorem step_store {w w' : World} (inv : Inv w) (s : Step w w') : StoreChange w w' := by
  obtain ⟨c, h⟩ := s
  have feedOf : ∀ (v : World) (i : Input Unit), v.store = w.store → StoreChange w (v.feed i) :=
    fun v i hv => .inl (by rw [feed_store, hv])
  have extFeedOf : ∀ (v : World) (i : Input Unit), v.store = w.store → StoreChange w (v.extFeed i) :=
    fun v i hv => .inl (by rw [extFeed_store, hv])
  cases c with
  | mutate m => simp only [World.next, Option.some.injEq] at h; subst h; exact .inl (by rw [(mutated_store w m).1])
  | duplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | dropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h; subst h; exact .inl rfl
  | recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact .inl rfl
  | observe i => obtain ⟨p, -, -, -, rfl⟩ := next_observe h; exact .inl (by rw [chFeed_store])
  | deliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact feedOf _ _ rfl
    · cases h
  | deliverReset | deliverCoveredReset =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact feedOf _ _ rfl
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.effects := List.mem_of_getElem? he
    cases e with
    | commit t p =>
      obtain ⟨c, hcore⟩ := core_of_mem inv.app hmem
      obtain ⟨x, cw, hw⟩ := performEffect_commit { w with effects := w.effects.eraseIdx i } t p
      rw [hw]
      exact .inr (.inl ⟨p, ((inv.app.inv c hcore).commitHead t p hmem).2, rfl, rfl⟩)
    | endChain t ev =>
      obtain ⟨b, x, cw, hw⟩ := performEffect_endChain { w with effects := w.effects.eraseIdx i } t ev
      rw [hw]; exact .inl rfl
    | firstLaunchCommit t b st =>
      simp only [World.performEffect]; split <;> exact .inl rfl
    | _ => exact .inl rfl
  | answer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; split <;> exact .inl rfl
    · cases h
  | fail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | deliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact feedOf _ _ rfl
    · cases h
  | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | kill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact .inl rfl
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      unfold World.launched; dsimp only
      split
      · exact channelsStarted_keeps (StoreChange w) (fun _ _ h => h) (feedOf _ _ rfl)
      · exact feedOf _ _ rfl
    · cases h
  | answerAccountReset i | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    split
    · rename_i hst
      exact fold_ite_keeps (StoreChange w) (fun _ _ h => h) _ _ _
        (.inr (.inr (.inl ⟨x, List.mem_of_getElem? hx, hst, rfl, rfl⟩)))
    · exact .inl rfl
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    split
    · rename_i hst
      have hnone : w.store.state = none := Option.isNone_iff_eq_none.mp hst
      refine fold_ite_keeps (StoreChange w) (fun _ _ h => h) _ _ _ ?_
      split
      · exact .inr (.inr (.inr ⟨x, List.mem_of_getElem? hx, hnone, rfl, rfl⟩))
      · exact channelsStarted_keeps (StoreChange w) (fun _ _ h => h)
          (.inr (.inr (.inr ⟨x, List.mem_of_getElem? hx, hnone, rfl, rfl⟩)))
    · exact .inl rfl
  | extLaunch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact extFeedOf _ _ rfl
    · cases h
  | extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact .inl rfl
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.extEffects := List.mem_of_getElem? he
    cases e with
    | commit t p =>
      obtain ⟨c, hext⟩ := core_of_mem inv.ext hmem
      exact .inr (.inl ⟨p, ((inv.ext.inv c hext).commitHead t p hmem).2, rfl, rfl⟩)
    | _ => exact .inl rfl
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
    · cases h
  | extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | extDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact extFeedOf _ _ rfl
    · cases h
  | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | foreground | addCustom | addBarrier | removeBarrier _ | addPrebuilt =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact feedOf _ _ rfl
    · cases h
  | chDuplicatePush _ | chDropPush _ | chFail _ | chFire _ =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
  | chDeliverPush i | chDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl (by rw [chFeed_store])
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled => exact .inl (by show (World.feed _ _).store.acct = _; rw [feed_store])
    | _ => exact .inl rfl
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl rfl
    · cases h
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact .inl (by rw [chFeed_store])
  | watch _ | rejoin _ | openChannel _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact .inl (by rw [chFeed_store])
    · cases h
  | leave _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact .inl rfl
    · cases h

theorem resetTo_pts {store : Store} (hst : store.state.isSome) (tops : List ResetTop) (P : Nat) :
    (store.resetTo tops P).pts = P := by
  obtain ⟨st0, hs0⟩ := Option.isSome_iff_exists.mp hst
  show ((store.state.map fun s => { s with pts := P }).map (·.pts)).getD 0 = P
  rw [hs0]; rfl

/-- The account reset's write keeps a state: at the reply pts, or past its answer at the stored pts (phase C2). -/
theorem accountResetWrite_state {store : Store} (hst : store.state.isSome) (tops : List ResetTop) (P : Nat) :
    (store.accountResetWrite tops P).state.isSome = true ∧
    (store.accountResetWrite tops P).pts = (if P < store.pts then store.pts else P) := by
  obtain ⟨s0, hs0⟩ := Option.isSome_iff_exists.mp hst
  by_cases hpast : P < store.pts
  · have he : store.accountResetWrite tops P = store.resetPastTo tops := if_pos hpast
    rw [he, if_pos hpast]
    refine ⟨?_, resetPastTo_pts store tops⟩
    show ((tops.foldl (fun st t => if t.listed then st.putTop t else st) store).state).isSome = true
    rw [topsFold_listed, topsFold_state, hs0]; rfl
  · have he : store.accountResetWrite tops P = store.resetTo tops P := if_neg hpast
    rw [he, if_neg hpast]
    refine ⟨?_, resetTo_pts hst tops P⟩
    show (store.state.map fun s => { s with pts := P }).isSome = true
    rw [hs0]; rfl

/-- The store agrees with the server outside its holes in every reachable world. -/
theorem agrees_always {w : World} (h : Reachable w) : Agrees w.store w.server :=
  (inv_of_reachable h).agrees

/-- No step lowers the stored pts, except an account reset's write, which sets it to the reset's reply pts. -/
theorem pts_monotone {w w' : World} (h : Reachable w) (s : Step w w') :
    w.store.pts ≤ w'.store.pts ∨
      ∃ x ∈ w.accountResetAnswers, w'.store.acct = (w.store.resetTo x.2.2 x.2.1).acct ∧ w'.store.pts = x.2.1 := by
  have inv := inv_of_reachable h
  obtain ⟨shape, _, hreach⟩ := inv.shape
  rcases step_store inv s with he | ⟨p, hp, he, _⟩ | ⟨x, hx, hst, he, _⟩ | ⟨x, _, hnone, _, _⟩
  · have hpts : w'.store.pts = w.store.pts := by have := congrArg Store.pts he; exact this
    rw [hpts]; exact .inl (Nat.le_refl _)
  · have hpts : w'.store.pts = (w.store.commit p).store.pts := by have := congrArg Store.pts he; exact this
    rw [hpts]; exact .inl (commit_ok hreach inv.store hp).2.2.2.2.1
  · by_cases hpast : x.2.1 < w.store.pts
    · -- Past its answer the write keeps the stored pts (the core path, phase C2).
      have he' : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetPastTo x.2.2 := if_pos hpast
      have hpts : w'.store.pts = (w.store.accountResetWrite x.2.2 x.2.1).pts := by have := congrArg Store.pts he; exact this
      rw [hpts, he', resetPastTo_pts]; exact .inl (Nat.le_refl _)
    · have he' : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetTo x.2.2 x.2.1 := if_neg hpast
      rw [he'] at he
      have hpts : w'.store.pts = (w.store.resetTo x.2.2 x.2.1).pts := by have := congrArg Store.pts he; exact this
      exact .inr ⟨x, hx, he, by rw [hpts]; exact resetTo_pts hst _ _⟩
  · rw [pts_of_none hnone]; exact .inl (Nat.zero_le _)

/-- A step deletes a stored message only when the server no longer has it, or when an account reset's write drops it
from its chat's ghost tail (above the chat's top in the reset's dialogs answer). -/
theorem deletes_only_known {w w' : World} (h : Reachable w) (s : Step w w') (id : Nat) {m : StoredMessage}
    (before : w.store.message id = some m) (after : w'.store.message id = none) :
    w'.server.record id = none ∨
      ∃ x ∈ w.accountResetAnswers, w'.store.acct = (w.store.resetTo x.2.2 x.2.1).acct ∧
        ∃ t ∈ x.2.2, t.peer = m.peer ∧ t.top.all (· < id) = true := by
  have inv := inv_of_reachable h
  obtain ⟨shape, _, hreach⟩ := inv.shape
  rcases step_store inv s with he | ⟨p, hp, he, hs⟩ | ⟨x, hx, _, he, hs⟩ | ⟨x, _, hnone, _, _⟩
  · have hm : w'.store.message id = w.store.message id := by have := congrArg (Store.message · id) he; exact this
    rw [hm, before] at after; cases after
  · have hm : w'.store.message id = (w.store.commit p).store.message id := by have := congrArg (Store.message · id) he; exact this
    rw [hm] at after; rw [hs]
    exact .inl ((commit_ok hreach inv.store hp).2.2.2.2.2 id (by rw [before]; rfl) after)
  · by_cases hpast : x.2.1 < w.store.pts
    · have he' : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetPastTo x.2.2 := if_pos hpast
      have hm : w'.store.message id = (w.store.resetPastTo x.2.2).message id := by
        rw [← he']; have := congrArg (Store.message · id) he; exact this
      obtain ⟨shape', sa, hnd', ha, hs', ⟨more, hmore⟩, _, listed, htops⟩ := inv.resets.answersOk x hx
      rw [hm, htops] at after
      exact .inl (by rw [hs]; exact resetPast_deletes hnd' ha hs' hmore before listed after)
    have he' : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetTo x.2.2 x.2.1 := if_neg hpast
    rw [he'] at he
    have hm : w'.store.message id = (w.store.resetTo x.2.2 x.2.1).message id := by have := congrArg (Store.message · id) he; exact this
    obtain ⟨shape', sa, hnd', ha, hs', ⟨more, hmore⟩, _, listed, htops⟩ := inv.resets.answersOk x hx
    rw [hm, htops] at after
    rcases reset_deletes hnd' ha hs' hmore inv.store.peers inv.store.keys before listed after with hr | ⟨t, ht, hw⟩
    · exact .inl (by rw [hs]; exact hr)
    · obtain ⟨st, hst', rfl⟩ := List.mem_map.mp ht
      exact .inr ⟨x, hx, he, { sa.resetTop st.peer with listed := listed st.peer },
        by rw [htops]; exact List.mem_map.mpr ⟨st, hst', rfl⟩, hw⟩
  · rw [inv.store.agrees.1 hnone id] at before; cases before

/-! ### The notification extension never resets -/

open ExtensionProofs in
/-- In every reachable world the extension's core runs no reset's wait and no reset, and none of its effects is one:
only the app's core starts the account reset that a reset's write finishes. -/
theorem extension_never_resets {w : World} (h : Reachable w) :
    (∀ c, w.ext = some c → RF c) ∧ ∀ e ∈ w.extEffects, e.isReset = false := by
  induction h with
  | initial | fresh => exact ⟨fun c h => (by cases h), fun e he => (by cases he)⟩
  | @step w w' _ s ih =>
    obtain ⟨hrf, heff⟩ := ih
    obtain ⟨c, h⟩ := s
    have keep : ∀ v : World, v.ext = w.ext → (∀ e ∈ v.extEffects, e ∈ w.extEffects) →
        (∀ c, v.ext = some c → RF c) ∧ ∀ e ∈ v.extEffects, e.isReset = false :=
      fun v he hs => ⟨fun c hc => hrf c (he ▸ hc), fun e hm => heff e (hs e hm)⟩
    have feed : ∀ (v : World) (i : Input Unit), (∀ c, v.ext = some c → RF c) →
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
    have appFeed : ∀ (v : World) (i : Input Unit), v.ext = w.ext → v.extEffects = w.extEffects →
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

end Proofs
