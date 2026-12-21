import Proofs.ChatList.Live
import Proofs.World.Liveness

/-!
The chat list's core runs exactly when the app's does and the store has a state (M4 Task 4, M8a): only an M3 kill or
launch moves the app's core and only a first launch's write gives the store a state, and they move the chat list's with
them.
-/

namespace Model

open SyncCore

theorem feed_core_isSome (w : World) (i : Account.Input Unit) : (w.feed i).core.isSome = w.core.isSome := by
  unfold World.feed; split <;> simp_all

theorem chFeed_core (w : World) (i : Channels.Input Unit) : (w.chFeed i).core = w.core := by
  rw [Proofs.chFeed_acct]

theorem chPerform_isSome (w : World) (e : Channels.Effect Unit) :
    (w.chPerformEffect e).core.isSome = w.core.isSome := by
  cases e <;> simp only [World.chPerformEffect] <;> (try split) <;> simp [feed_core_isSome]

theorem extFeed_core (w : World) (i : Account.Input Unit) : (w.extFeed i).core = w.core := by
  unfold World.extFeed; split <;> rfl

theorem extPerform_core (w : World) (e : Account.Effect Unit) : (w.extPerformEffect e).core = w.core := by
  cases e <;> simp [World.extPerformEffect] <;> (try split) <;> simp_all

theorem mutated_core (w : World) (m : Mutation) : (w.mutated m).core = w.core := by
  unfold World.mutated
  simp only
  split
  · split <;> rfl
  · rfl
  · rfl

/-- The account reset's write leaves the app's core (the channel machine hears about the listed channels). -/
theorem commitAccountReset_core {w w' : World} {i : Nat} (h : w.next (.commitAccountReset i) = some w') :
    w'.core = w.core := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  split
  · exact Proofs.fold_ite_keeps (fun v : World => v.core = w.core) (fun _ _ h => h) _ _ _ rfl
  · rfl

/-- So does a first launch's (M8a), the channel machine started first. -/
theorem commitFirstLaunch_core {w w' : World} {i : Nat} (h : w.next (.commitFirstLaunch i) = some w') :
    w'.core = w.core := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  split
  · refine Proofs.fold_ite_keeps (fun v : World => v.core = w.core) (fun _ _ h => h) _ _ _ ?_
    split
    · rfl
    · exact Proofs.channelsStarted_keeps (fun v : World => v.core = w.core) (fun _ _ h => h) rfl
  · rfl

/-- Every M3 step but a kill and a launch leaves whether the app's core runs. -/
theorem next_core_isSome {w w' : World} {c : Choice} (h : w.next c = some w') (hk : c ≠ .kill) (hl : c ≠ .launch) :
    w'.core.isSome = w.core.isSome := by
  cases c
  case commitAccountReset i => rw [commitAccountReset_core h]
  case commitFirstLaunch i => rw [commitFirstLaunch_core h]
  case answer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h
      split at h <;> (subst h; rfl)
    · cases h
  all_goals (simp only [World.next] at h <;> (repeat (split at h)) <;>
    (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;> (try obtain ⟨_, _, h⟩ := h) <;>
    (try subst h) <;> (try contradiction))
  all_goals simp [mutated_core, feed_core_isSome, chFeed_core, chPerform_isSome, extFeed_core, extPerform_core,
    World.extKilled, Proofs.chFeed_fold_core, Proofs.perform_core]

/-- Every M3 step but a first launch's write leaves whether the store has a state (M8a): a commit writes a state only
over one (`commit_isSome`), the account reset's write keeps it (`accountResetWrite_isSome`), nothing else writes it. -/
theorem next_state_isSome {w w' : World} (inv : Proofs.Inv w) {c : Choice} (h : w.next c = some w')
    (hf : ∀ i, c ≠ .commitFirstLaunch i) : w'.store.state.isSome = w.store.state.isSome := by
  cases c with
  | commitFirstLaunch i => exact absurd rfl (hf i)
  | mutate m => simp only [World.next, Option.some.injEq] at h; subst h; rw [(Proofs.mutated_store w m).1]
  | duplicatePush i | dropPush i | fail i | fire i | answerAccountReset i | answerFirstPages i | extFail i
    | extFire i | chDuplicatePush _ | chDropPush _ | chFail _ | chFire _ =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; rfl
  | dropOther i => simp only [World.next, Option.some.injEq] at h; subst h; rfl
  | recordPage _ => obtain ⟨rfl, -⟩ := Proofs.next_recordPage h; rfl
  | observe _ => obtain ⟨p, -, -, -, rfl⟩ := Proofs.next_observe h; rw [Proofs.chFeed_store]
  | deliverPush i | deliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; rw [Proofs.feed_store]
    · cases h
  | deliverReset | deliverCoveredReset | foreground | addCustom | addBarrier | removeBarrier _ | addPrebuilt =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; rw [Proofs.feed_store]
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.effects := List.mem_of_getElem? he
    cases e with
    | commit t p =>
      obtain ⟨c, hcore⟩ := Proofs.core_of_mem inv.app hmem
      obtain ⟨x, cw, hw⟩ := Proofs.performEffect_commit { w with effects := w.effects.eraseIdx i } t p
      rw [hw]
      exact Proofs.commit_isSome ((inv.app.inv c hcore).commitHead t p hmem).2 w.store
    | endChain t ev =>
      obtain ⟨b, x, cw, hw⟩ := Proofs.performEffect_endChain { w with effects := w.effects.eraseIdx i } t ev
      rw [hw]
    | firstLaunchCommit t b st =>
      obtain ⟨tops, ps, s', rd, _, hw⟩ :=
        Proofs.performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
      rw [hw]
    | _ => rfl
  | answer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h
      split at h <;> (subst h; rfl)
    · cases h
  | extAnswer i | chAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; rfl
    · cases h
  | kill | extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; rfl
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; rw [Proofs.launched_store]
    · cases h
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · exact Proofs.fold_ite_keeps (fun v : World => v.store.state.isSome = w.store.state.isSome) (fun _ _ h => h)
        _ _ _ (Proofs.accountResetWrite_isSome w.store x.2.2 x.2.1)
    · rfl
  | extLaunch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; rw [Proofs.extFeed_store]
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.extEffects := List.mem_of_getElem? he
    cases e with
    | commit t p =>
      obtain ⟨c, hext⟩ := Proofs.core_of_mem inv.ext hmem
      exact Proofs.commit_isSome ((inv.ext.inv c hext).commitHead t p hmem).2 w.store
    | _ => rfl
  | extDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; rw [Proofs.extFeed_store]
    · cases h
  | chDeliverPush i | chDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; rw [Proofs.chFeed_store]
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled => show (World.feed _ _).store.state.isSome = _; rw [Proofs.feed_store]
    | _ => rfl
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; first | rfl | rw [Proofs.chFeed_store]
  | watch _ | rejoin _ | openChannel _ | leave _ =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; first | rfl | rw [Proofs.chFeed_store]
    · cases h

/-- What the app's core and the store's state say together (M8a): the domain machines run when both are there. -/
theorem next_link {w w' : World} (inv : Proofs.Inv w) {c : Choice} (h : w.next c = some w') (hk : c ≠ .kill)
    (hl : c ≠ .launch) (hf : ∀ i, c ≠ .commitFirstLaunch i) :
    (w'.core.isSome && w'.store.state.isSome) = (w.core.isSome && w.store.state.isSome) := by
  rw [next_core_isSome h hk hl, next_state_isSome inv h hf]

/-! ### What a chat-list step keeps -/

theorem perform_frame (w : ChatListWorld) (e : ChatList.Effect Token) :
    (w.performEffect e).core = w.core ∧ (w.performEffect e).dialogs = w.dialogs ∧
      (w.performEffect e).nextDate = w.nextDate ∧ (∀ a ∈ (w.performEffect e).answered, a ∈ w.answered) ∧
      (w.performEffect e).viewing = w.viewing := by
  cases e with
  | send t h => exact ⟨rfl, rfl, rfl, fun a ha => ha, rfl⟩
  | startTimer t m => exact ⟨rfl, rfl, rfl, fun a ha => ha, rfl⟩
  | cancel t => exact ⟨rfl, rfl, rfl, fun a ha => (List.mem_filter.mp ha).1, rfl⟩
  | commit t plan =>
    obtain ⟨_, _, _, _, han, _, hc⟩ := perform_commit_shape w t plan
    refine ⟨hc, ?_, ?_, han, ?_⟩ <;>
    · cases hpc : plan.content with
      | none => simp [ChatListWorld.performEffect, hpc]
      | some ct =>
        cases hf : w.answered.find? (·.1 == ct) with
        | none => simp [ChatListWorld.performEffect, hpc, hf]
        | some entry =>
          obtain ⟨_, hole, page⟩ := entry
          by_cases hg : (hole == plan.hole && w.store.holes.contains plan.hole.index) = true
          · simp only [ChatListWorld.performEffect, hpc, hf, hg, ite_true]
          · simp only [ChatListWorld.performEffect, hpc, hf, hg, Bool.false_eq_true, ite_false]

/-- A chat-list step keeps whether the core runs and the view; it answers a page or moves a dialog, or neither. -/
theorem cl_next_frame {w w' : ChatListWorld} {c : ClChoice} (h : w.next c = some w') :
    w'.core.isSome = w.core.isSome ∧
      (∀ e ∈ w'.answered, e ∈ w.answered ∨ ∃ r ∈ w.requests, e = (r.1, r.2, w.pageOf r.2.index)) ∧
      ((w'.dialogs = w.dialogs ∧ w'.nextDate = w.nextDate ∧ (c.quiescent = true → w'.viewing = w.viewing)) ∨
        ∃ peer, c = .move peer ∧ w' = w.moved peer ∧ w.dialogs.any (·.peer == peer) = true) := by
  cases c with
  | perform i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    obtain ⟨h1, h2, h3, h4, h5⟩ := perform_frame { w with effects := w.effects.eraseIdx i } e
    exact ⟨by rw [h1], fun a ha => Or.inl (h4 a ha), Or.inl ⟨h2, h3, fun _ => h5⟩⟩
  | answer i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    refine ⟨rfl, fun a ha => ?_, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
    simp only [List.mem_append, List.mem_singleton] at ha
    rcases ha with ha | rfl
    · exact Or.inl ha
    · exact Or.inr ⟨r, List.mem_of_getElem? hr, rfl⟩
  | fail i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
  | deliver i =>
    simp only [ChatListWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      obtain ⟨s, hc⟩ := Option.isSome_iff_exists.mp hsome
      have hc1 : ({ w with inbox := w.inbox.eraseIdx i } : ChatListWorld).core = some s := hc
      obtain ⟨h1, h2, h3, h4, -⟩ := feed_fields { w with inbox := w.inbox.eraseIdx i } x
      refine ⟨by rw [feed_core _ x hc1, hc]; rfl, fun a ha => Or.inl (by rw [h3] at ha; exact ha),
        Or.inl ⟨h1, h4, fun _ => ?_⟩⟩
      unfold ChatListWorld.feed; rw [hc1]
    · cases h
  | fire i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, _, rfl⟩ := h
    exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
  | want =>
    simp only [ChatListWorld.next] at h
    split at h
    · split at h
      · cases h
        rename_i core _ hc _ _
        obtain ⟨h1, h2, h3, h4, -⟩ := feed_fields w (.wanted (ChatListWorld.root _))
        refine ⟨by rw [feed_core _ _ hc, hc]; rfl, fun a ha => Or.inl (by rw [h3] at ha; exact ha),
          Or.inl ⟨h1, h4, fun _ => ?_⟩⟩
        unfold ChatListWorld.feed; rw [hc]
      · cases h
    · cases h
  | unwant =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨hh, hs, rfl⟩ := h
    obtain ⟨h1, h2, h3, h4, -⟩ := feed_fields w (.unwanted hh)
    have hv : (w.feed (.unwanted hh)).viewing = w.viewing := by unfold ChatListWorld.feed; split <;> rfl
    rcases Option.eq_none_or_eq_some w.core with hc | ⟨s, hc⟩
    · rw [feed_none w _ hc]; exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun _ => rfl⟩⟩
    · exact ⟨by rw [feed_core _ _ hc, hc]; rfl, fun a ha => Or.inl (by rw [h3] at ha; exact ha),
        Or.inl ⟨h1, h4, fun _ => hv⟩⟩
  | viewOn =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h
    · cases h; exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun hq => by simp [ClChoice.quiescent] at hq⟩⟩
  | viewOff =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h; exact ⟨rfl, fun a ha => Or.inl ha, Or.inl ⟨rfl, rfl, fun hq => by simp [ClChoice.quiescent] at hq⟩⟩
    · cases h
  | move peer =>
    simp only [ChatListWorld.next] at h
    split at h
    · rename_i hany
      cases h; exact ⟨rfl, fun a ha => Or.inl ha, Or.inr ⟨peer, rfl, rfl, hany⟩⟩
    · cases h

/-! ### Every reachable world -/

/-- Every dialog's date is positive and below the next one a move gives. -/
def KeysOk (w : ChatListWorld) : Prop := ∀ d ∈ w.dialogs, 0 < d.key.timestamp ∧ d.key.timestamp < w.nextDate

/-- An answered page's dialog is below its hole, with a positive date. -/
def PagesBelow (w : ChatListWorld) : Prop :=
  ∀ e ∈ w.answered, ∀ p, e.2.2 = some p → e.2.1.index.covers p.key = true ∧ 0 < p.key.timestamp

structure CInv (w : CWorld) : Prop where
  cl : ClInv w.cl
  m : MInv w.cl
  link : w.cl.core.isSome = (w.main.core.isSome && w.main.store.state.isSome)
  keys : KeysOk w.cl
  pages : PagesBelow w.cl

theorem KeysOk.moved {w : ChatListWorld} (k : KeysOk w) {peer : Nat} (hp : w.dialogs.any (·.peer == peer) = true) :
    KeysOk (w.moved peer) := by
  obtain ⟨d0, hd0, _⟩ := List.any_eq_true.mp hp
  have hpos : 0 < w.nextDate := Nat.lt_of_le_of_lt (Nat.zero_le _) (k d0 hd0).2
  intro d hd
  simp only [ChatListWorld.moved, List.mem_map] at hd
  obtain ⟨d1, hd1, rfl⟩ := hd
  split
  · simp only [ClDialog.movedTo, ChatListWorld.moved]; omega
  · have := k d1 hd1; simp only [ChatListWorld.moved]; omega

theorem pageOf_below {w : ChatListWorld} (k : KeysOk w) (h : ChatList.HoleIndex) :
    ∀ p, w.pageOf h = some p → h.covers p.key = true ∧ 0 < p.key.timestamp := by
  intro p hp
  obtain ⟨hm, hc⟩ := highestDialog_mem hp
  exact ⟨((Bool.and_eq_true _ _).mp hc).1, (k p hm).1⟩

theorem MInv.killed (w : ChatListWorld) : MInv w.killed :=
  { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => by simp [ChatListWorld.killed] at hs }

theorem MInv.launched {w : ChatListWorld} (mi : MInv w) (hc : w.core = none) : MInv w.launched := by
  obtain ⟨he, hr, ha, hi, ht⟩ := mi.off hc
  refine { off := fun h0 => by simp [ChatListWorld.launched] at h0, on := fun s hs => ?_ }
  simp only [ChatListWorld.launched, Option.some.injEq] at hs; subst hs
  exact { fresh_e := by simp [ChatListWorld.launched, he], fresh_r := by simp [ChatListWorld.launched, hr],
          fresh_a := by simp [ChatListWorld.launched, ha], fresh_run := by simp [ChatList.initial],
          kinds := by simp [ChatListWorld.launched, hi],
          ev_req := by simp [ChatList.initial], ev_commit := by simp [ChatList.initial],
          ev_wait := by simp [ChatList.initial], cancel_lt := by simp [ChatListWorld.launched, he],
          idle := fun _ => rfl }

theorem MInv.resetHoles {w : ChatListWorld} (mi : MInv w) : MInv w.resetHoles :=
  { off := mi.off, on := fun s hs => (mi.on s hs).congr rfl rfl (fun _ h => h) rfl rfl }

/-- The reset's write with its page moves the store only. -/
theorem fillTopTimes_eq (w : ChatListWorld) : ∀ n, ∃ s, w.fillTopTimes n = { w with store := s }
  | 0 => ⟨w.store, rfl⟩
  | n + 1 => by
    obtain ⟨s, hs⟩ := fillTopTimes_eq w n
    show ∃ s', (w.fillTopTimes n).fillTop = _
    rw [hs]
    unfold ChatListWorld.fillTop
    split
    · exact ⟨_, rfl⟩
    · exact ⟨s, rfl⟩

theorem closeIfComplete_eq (w : ChatListWorld) : ∃ s, w.closeIfComplete = { w with store := s } := by
  unfold ChatListWorld.closeIfComplete
  split
  · split
    · obtain ⟨s, hs⟩ := fillTopTimes_eq w 1
      exact ⟨s, hs⟩
    · exact ⟨w.store, rfl⟩
  · exact ⟨w.store, rfl⟩

theorem resetToPage_eq (w : ChatListWorld) (page : Nat) : ∃ s, w.resetToPage page = { w with store := s } := by
  obtain ⟨s, hs⟩ := fillTopTimes_eq w.resetHoles page
  obtain ⟨s', hs'⟩ := closeIfComplete_eq (w.resetHoles.fillTopTimes page)
  exact ⟨s', by unfold ChatListWorld.resetToPage; rw [hs', hs]; rfl⟩

theorem MInv.resetToPage {w : ChatListWorld} (mi : MInv w) (page : Nat) : MInv (w.resetToPage page) := by
  obtain ⟨s, hs⟩ := resetToPage_eq w page
  rw [hs]
  exact { off := mi.off, on := fun s hs => (mi.on s hs).congr rfl rfl (fun _ h => h) rfl rfl }

/-- A first launch's commit (M8a): it is there to take, it writes a state into a store without one, and over a store
with one it writes nothing. -/
theorem commitFirstLaunch_state {w w' : World} {i : Nat} (h : w.next (.commitFirstLaunch i) = some w') :
    (w.firstLaunchAnswers[i]?).isSome = true ∧ (w.store.state = none → w'.store.state.isSome = true) ∧
      (w.store.state ≠ none → w'.store.state = w.store.state) := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, hx, rfl⟩ := h
  refine ⟨by simp [hx], fun hn => ?_, fun hn => ?_⟩
  · split
    · refine Proofs.fold_ite_keeps (fun v : World => v.store.state.isSome = true) (fun _ _ h => h) _ _ _ ?_
      split
      · rfl
      · exact Proofs.channelsStarted_keeps (fun v : World => v.store.state.isSome = true) (fun _ _ h => h) rfl
    · rename_i hns; simp [hn] at hns
  · split
    · rename_i hns; exact absurd (Option.isNone_iff_eq_none.mp hns) hn
    · rfl

theorem channelsStarted_core (w : World) : w.channelsStarted.core = w.core :=
  Proofs.channelsStarted_keeps (fun v : World => v.core = w.core) (fun _ _ h => h) rfl

theorem launched_core_isSome (w : World) : w.launched.core.isSome = true := by
  unfold World.launched
  simp only
  split
  · rw [channelsStarted_core, feed_core_isSome]; rfl
  · rw [feed_core_isSome]; rfl

theorem CInv.step {w w' : CWorld} (ci : CInv w) (inv : Proofs.Inv w.main) (hs : CStep w w') : CInv w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [CWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    have hcl := ci.cl.afterMain w.main c
    by_cases hk : c = .kill
    · subst hk
      simp only [World.next] at hm
      split at hm
      · cases hm
        exact { cl := hcl, m := MInv.killed _, link := by simp [ChatListWorld.afterMain, ChatListWorld.killed, World.killed],
                keys := ci.keys, pages := fun e he => by simp [ChatListWorld.afterMain, ChatListWorld.killed] at he }
      · cases hm
    · by_cases hl : c = .launch
      · subst hl
        simp only [World.next] at hm
        split at hm
        · rename_i hnone
          cases hm
          have hcn' : w.main.core = none := Option.isNone_iff_eq_none.mp hnone
          have hcn : w.cl.core = none := by
            have := ci.link; rw [hcn'] at this; simpa using this
          by_cases hst : w.main.store.state.isSome = true
          · have hafter : w.cl.afterMain w.main .launch = w.cl.launched := by simp [ChatListWorld.afterMain, hst]
            rw [hafter] at hcl ⊢
            exact { cl := hcl, m := ci.m.launched hcn,
                    link := by simp [ChatListWorld.launched, launched_core_isSome, Proofs.launched_store, hst],
                    keys := ci.keys, pages := ci.pages }
          · have hafter : w.cl.afterMain w.main .launch = w.cl := by simp [ChatListWorld.afterMain, hst]
            rw [hafter] at hcl ⊢
            exact { cl := hcl, m := ci.m, link := by simp [hcn, Proofs.launched_store, hst],
                    keys := ci.keys, pages := ci.pages }
        · cases hm
      · by_cases hfl : ∃ i, c = .commitFirstLaunch i
        · obtain ⟨i, rfl⟩ := hfl
          obtain ⟨hx, hwr, hskip⟩ := commitFirstLaunch_state hm
          have hcore' := commitFirstLaunch_core hm
          by_cases hn : w.main.store.state = none
          · -- the first launch's write: the chat list starts over its page
            have hcm : w.main.core.isSome = true := by
              cases hco : w.main.core with
              | some _ => rfl
              | none =>
                have := (inv.resets.firstIdle hco).2
                rw [this] at hx; simp at hx
            have hcn : w.cl.core = none := by have := ci.link; rw [hn] at this; simpa using this
            have hafter : w.cl.afterMain w.main (.commitFirstLaunch i) =
                (w.cl.resetToPage w.main.resetPage).launched := by
              simp [ChatListWorld.afterMain, hx, hn]
            rw [hafter] at hcl ⊢
            obtain ⟨s0, hs0⟩ := resetToPage_eq w.cl w.main.resetPage
            have hcn2 : (w.cl.resetToPage w.main.resetPage).core = none := by rw [hs0]; exact hcn
            exact { cl := hcl, m := (ci.m.resetToPage _).launched hcn2,
                    link := by simp [ChatListWorld.launched, hcore', hcm, hwr hn],
                    keys := by rw [hs0]; exact ci.keys, pages := by rw [hs0]; exact ci.pages }
          · -- a state stored first: nothing written, the chat list as it was
            have hafter : w.cl.afterMain w.main (.commitFirstLaunch i) = w.cl := by
              simp [ChatListWorld.afterMain, hn]
            rw [hafter] at hcl ⊢
            exact { cl := hcl, m := ci.m, link := by rw [hcore', hskip hn]; exact ci.link, keys := ci.keys,
                    pages := ci.pages }
        · have hafter : w.cl.afterMain w.main c = w.cl ∨ ∃ page, w.cl.afterMain w.main c = w.cl.resetToPage page := by
            unfold ChatListWorld.afterMain
            split
            · exact absurd rfl hk
            · exact absurd rfl hl
            · split
              · exact Or.inr ⟨_, rfl⟩
              · exact Or.inl rfl
            · exact absurd ⟨_, rfl⟩ hfl
            · exact Or.inl rfl
          have hlink := next_link inv hm hk hl (fun i h => hfl ⟨i, h⟩)
          rcases hafter with he | ⟨page, he⟩ <;> rw [he] at hcl ⊢
          · exact { cl := hcl, m := ci.m, link := by rw [hlink]; exact ci.link, keys := ci.keys, pages := ci.pages }
          · obtain ⟨s0, hs0⟩ := resetToPage_eq w.cl page
            exact { cl := hcl, m := ci.m.resetToPage page, link := by rw [hlink, hs0]; exact ci.link,
                    keys := by rw [hs0]; exact ci.keys, pages := by rw [hs0]; exact ci.pages }
  | cl c =>
    simp only [CWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨cl, hcl, rfl⟩ := hc
    obtain ⟨h1, h2, h3⟩ := cl_next_frame hcl
    refine { cl := ci.cl.next hcl, m := ci.m.next hcl, link := by rw [h1]; exact ci.link, keys := ?_, pages := ?_ }
    · rcases h3 with ⟨hd, hn, _⟩ | ⟨peer, _, rfl, hp⟩
      · intro d hd'; rw [hd] at hd'; rw [hn]; exact ci.keys d hd'
      · exact ci.keys.moved hp
    · intro e he p hp
      rcases h2 e he with he | ⟨r, _, rfl⟩
      · exact ci.pages e he p hp
      · exact pageOf_below ci.keys _ p hp

theorem cInv_always {w : CWorld} (h : CReachable w) : CInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit dialogs nextDate pinned _ _ _ hwf hkeys hpn hps =>
    exact { cl := clInv_always (CReachable.initial shape baseDate limits policy ptsTotalLimit dialogs nextDate pinned
              ‹_› ‹_› ‹_› hwf hkeys hpn hps),
            m := { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => by simp at hs },
            link := by simp [World.initial],
            keys := hkeys, pages := fun e he => by simp at he }
  | fresh shape baseDate limits policy ptsTotalLimit resetPage dialogs nextDate pinned _ _ _ hwf hkeys hpn hps =>
    exact { cl := clInv_always (CReachable.fresh shape baseDate limits policy ptsTotalLimit resetPage dialogs nextDate
              pinned ‹_› ‹_› ‹_› hwf hkeys hpn hps),
            m := { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => by simp at hs },
            link := by simp [World.fresh, World.initial],
            keys := hkeys, pages := fun e he => by simp at he }
  | step hr hs ih => exact ih.step (Proofs.inv_of_reachable (main_reachable hr)) hs

/-- The chat list's machine has not started while the store has no state (M8a): it starts at the first launch's write. -/
theorem cl_silent_before_state {w : CWorld} (h : CReachable w) : w.main.store.state = none → w.cl.core = none := by
  intro hn
  have := (cInv_always h).link
  rw [hn] at this
  simpa using this

/-! ### A first launch's page (M8a, with the pinned chats M8b) -/

/-- The dialogs the pages list (M8b): the ones not pinned. -/
abbrev unpinnedOf (P : List Nat) (ds : List ClDialog) : List ClDialog := ds.filter (fun d => !P.contains d.peer)

/-- The inclusions that are not pinned chats. -/
abbrev unpinnedIn (P : List Nat) (l : List Nat) : List Nat := l.filter (fun p => !P.contains p)

/-- What the reset's page leaves after `k` fills of the top hole over the dialogs `ds` with the pinned chats `P`: the
unpinned chats included are as many as the fills (or all), each above every unpinned chat left out; every pinned chat
is included after the first fill (before it, only the top hole is open); and one hole covers exactly the unpinned
chats left out (none once every chat is included). -/
structure PageAfter (ds : List ClDialog) (P : List Nat) (s : ChatListStore) (k : Nat) : Prop where
  nodup : s.included.Nodup
  sub : ∀ p ∈ s.included, p ∈ ds.map (·.peer)
  count : (unpinnedIn P s.included).length = min k (unpinnedOf P ds).length
  order : ∀ d ∈ ds, ∀ d' ∈ ds, P.contains d.peer = false → P.contains d'.peer = false → d.peer ∈ s.included →
    d'.peer ∉ s.included → d.key.above d'.key = true
  pinned : (∀ p ∈ P, p ∈ s.included) ∨ (k = 0 ∧ ChatList.topIndex ∈ s.holes)
  hole : (s.holes = [] ∧ ∀ d ∈ ds, d.peer ∈ s.included) ∨
    ∃ h, s.holes = [h] ∧ ∀ d ∈ ds, P.contains d.peer = false → (h.covers d.key = true ↔ d.peer ∉ s.included)

theorem eq_of_peer_eq : ∀ {ds : List ClDialog}, (ds.map (·.peer)).Nodup → ∀ {d e : ClDialog}, d ∈ ds → e ∈ ds →
    d.peer = e.peer → d = e
  | [], _, _, _, hd, _, _ => by cases hd
  | a :: rest, hn, d, e, hd, he, h => by
    simp only [List.map_cons, List.nodup_cons] at hn
    rcases List.mem_cons.mp hd with hd' | hd' <;> rcases List.mem_cons.mp he with he' | he'
    · rw [hd', he']
    · subst hd'; exact (hn.1 (by rw [h]; exact List.mem_map_of_mem he')).elim
    · subst he'; exact (hn.1 (by rw [← h]; exact List.mem_map_of_mem hd')).elim
    · exact eq_of_peer_eq hn.2 hd' he' h

/-- Every unpinned chat included: as many unpinned inclusions as unpinned chats. -/
theorem unpinned_included_length {ds : List ClDialog} (hwf : ClDialog.wellFormed ds) {P : List Nat}
    {s : ChatListStore} (hn : s.included.Nodup) (hsub : ∀ p ∈ s.included, p ∈ ds.map (·.peer))
    (hall : ∀ d ∈ ds, P.contains d.peer = false → d.peer ∈ s.included) :
    (unpinnedIn P s.included).length = (unpinnedOf P ds).length := by
  have hnf : (unpinnedIn P s.included).Nodup := hn.filter _
  have h1 : (unpinnedIn P s.included).length ≤ ((unpinnedOf P ds).map (·.peer)).length := by
    apply hnf.length_le_of_subset
    intro p hp
    simp only [List.mem_filter] at hp
    obtain ⟨hpi, hpn⟩ := hp
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp (hsub p hpi)
    exact List.mem_map_of_mem (List.mem_filter.mpr ⟨hd, hpn⟩)
  have h2 : ((unpinnedOf P ds).map (·.peer)).length ≤ (unpinnedIn P s.included).length := by
    apply List.Nodup.length_le_of_subset
    · exact hwf.1.sublist (List.Sublist.map _ List.filter_sublist)
    · intro p hp
      obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hp
      obtain ⟨hdm, hdp⟩ := List.mem_filter.mp hd
      exact List.mem_filter.mpr ⟨hall d hdm (by simpa using hdp), hdp⟩
  simp only [List.length_map] at h1 h2
  omega

/-- An unpinned chat left out: fewer unpinned inclusions than unpinned chats. -/
theorem unpinned_included_lt {ds : List ClDialog} (hwf : ClDialog.wellFormed ds) {P : List Nat}
    {s : ChatListStore} (hn : s.included.Nodup) (hsub : ∀ p ∈ s.included, p ∈ ds.map (·.peer)) {r : ClDialog}
    (hrm : r ∈ ds) (hrp : P.contains r.peer = false) (hrn : r.peer ∉ s.included) :
    (unpinnedIn P s.included).length < (unpinnedOf P ds).length := by
  have hru : r ∈ unpinnedOf P ds := List.mem_filter.mpr ⟨hrm, by simpa using hrp⟩
  have hnf : (unpinnedIn P s.included).Nodup := hn.filter _
  have := hnf.length_le_of_subset
    (l₂ := ((unpinnedOf P ds).map (·.peer)).erase r.peer) (fun p hpm => by
      simp only [List.mem_filter] at hpm
      obtain ⟨hpi, hpn⟩ := hpm
      have hne : p ≠ r.peer := fun h' => hrn (h' ▸ hpi)
      obtain ⟨d, hd, rfl⟩ := List.mem_map.mp (hsub p hpi)
      exact (List.mem_erase_of_ne hne).mpr (List.mem_map_of_mem (List.mem_filter.mpr ⟨hd, hpn⟩)))
  rw [List.length_erase_of_mem (List.mem_map_of_mem hru), List.length_map] at this
  have : 0 < (unpinnedOf P ds).length := List.length_pos_of_mem hru
  omega

theorem unpinnedIn_snoc {P l : List Nat} {x : Nat} (hx : P.contains x = false) :
    (unpinnedIn P (l ++ [x])).length = (unpinnedIn P l).length + 1 := by
  have hs : List.filter (fun p => !P.contains p) [x] = [x] := by
    show (match !P.contains x with | true => [x] | false => []) = [x]
    rw [hx]; rfl
  show (List.filter (fun p => !P.contains p) (l ++ [x])).length = (List.filter (fun p => !P.contains p) l).length + 1
  rw [List.filter_append, List.length_append, hs, List.length_singleton]

theorem mem_write_included (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) {q : Nat}
    (hq : q ∈ s.included) : q ∈ (s.write h page).included := by
  unfold ChatListStore.write; cases page <;> simp [hq]

theorem mem_writePinned_of (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) (P : List Nat) {q : Nat}
    (hq : q ∈ (s.write h page).included) : q ∈ (s.writePinned h page P).included := by
  unfold ChatListStore.writePinned; split
  · exact List.mem_append_right _ hq
  · exact hq

theorem mem_writePinned_top (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) (P : List Nat)
    (htop : h = ChatList.topIndex) {q : Nat} (hq : q ∈ P) : q ∈ (s.writePinned h page P).included := by
  unfold ChatListStore.writePinned
  rw [if_pos (by simp [htop])]
  by_cases hin : (s.write h page).included.contains q = true
  · exact List.mem_append_right _ (List.contains_iff_mem.mp hin)
  · exact List.mem_append_left _ (List.mem_filter.mpr ⟨hq, by simpa using hin⟩)

theorem mem_writePinned_inv (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) (P : List Nat) (q : Nat)
    (hq : q ∈ (s.writePinned h page P).included) : q ∈ (s.write h page).included ∨ q ∈ P := by
  unfold ChatListStore.writePinned at hq
  dsimp only at hq
  split at hq
  · rcases List.mem_append.mp hq with h1 | h1
    · exact Or.inr (List.mem_filter.mp h1).1
    · exact Or.inl h1
  · exact Or.inl hq

theorem nodup_writePinned (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) (P : List Nat)
    (hn : (s.write h page).included.Nodup) (hP : P.Nodup) : (s.writePinned h page P).included.Nodup := by
  unfold ChatListStore.writePinned; dsimp only; split
  · refine List.nodup_append.mpr ⟨hP.filter _, hn, fun a ha b hb hab => ?_⟩
    have := (List.mem_filter.mp ha).2
    subst hab
    rw [List.contains_iff_mem.mpr hb] at this
    cases this
  · exact hn

theorem unpinned_writePinned (s : ChatListStore) (h : ChatList.HoleIndex) (page : Page) (P : List Nat) :
    unpinnedIn P (s.writePinned h page P).included = unpinnedIn P (s.write h page).included := by
  unfold ChatListStore.writePinned; split
  · simp only [unpinnedIn, List.filter_append]
    have hnil : (P.filter (fun p => !(s.write h page).included.contains p)).filter (fun p => !P.contains p) = [] := by
      apply List.eq_nil_iff_forall_not_mem.mpr
      intro a ha
      have h1 := (List.mem_filter.mp (List.mem_filter.mp ha).1).1
      have h2 := (List.mem_filter.mp ha).2
      rw [List.contains_iff_mem.mpr h1] at h2
      cases h2
    rw [hnil, List.nil_append]
  · rfl

theorem pageAfter_zero (w : ChatListWorld) : PageAfter w.dialogs w.pinned w.resetHoles.store 0 :=
  { nodup := by simp [ChatListWorld.resetHoles], sub := fun _ h => by simp [ChatListWorld.resetHoles] at h,
    count := by simp [ChatListWorld.resetHoles],
    order := fun _ _ _ _ _ _ h => by simp [ChatListWorld.resetHoles] at h,
    pinned := .inr ⟨rfl, by simp [ChatListWorld.resetHoles]⟩,
    hole := .inr ⟨ChatList.topIndex, rfl, fun d _ _ => by simp [ChatListWorld.resetHoles, covers_top]⟩ }

/-- One fill of the top hole: the highest unpinned chat left out is included and the hole moves below it; the top's
own fill includes every pinned chat. -/
theorem pageAfter_fillTop {ds : List ClDialog} {P : List Nat} (hwf : ClDialog.wellFormed ds)
    (hpos : ∀ d ∈ ds, 0 < d.key.timestamp) (hPn : P.Nodup) (hPs : ∀ p ∈ P, p ∈ ds.map (·.peer))
    {W : ChatListWorld} (hd : W.dialogs = ds) (hP : W.pinned = P) {k : Nat} (hp : PageAfter ds P W.store k) :
    PageAfter ds P W.fillTop.store (k + 1) := by
  rcases hp.hole with ⟨hnil, hall⟩ | ⟨h, hh, hcov⟩
  · -- every chat included: nothing is left to fill
    have hW : W.fillTop = W := by simp [ChatListWorld.fillTop, ChatListWorld.firstHole, hnil]
    rw [hW]
    have hlen := unpinned_included_length hwf hp.nodup hp.sub (P := P) (fun d hd _ => hall d hd)
    have hpin : ∀ q ∈ P, q ∈ W.store.included := by
      rcases hp.pinned with hin | ⟨-, ht⟩
      · exact hin
      · rw [hnil] at ht; cases ht
    exact { hp with count := by have := hp.count; omega, pinned := .inl hpin }
  · have hW : W.fillTop = { W with store := W.store.writePinned h (W.pageOf h) W.pinned } := by
      simp [ChatListWorld.fillTop, ChatListWorld.firstHole, hh]
    rw [hW]
    show PageAfter ds P (W.store.writePinned h (W.pageOf h) W.pinned) (k + 1)
    -- after the write every pinned chat is included: the top's write includes them, any other finds them included
    have hpin_after : ∀ page : Page, ∀ q ∈ P, q ∈ (W.store.writePinned h page P).included := by
      intro page q hq
      by_cases htop : h = ChatList.topIndex
      · exact mem_writePinned_top W.store h page P htop hq
      · rcases hp.pinned with hin | ⟨-, ht⟩
        · exact mem_writePinned_of W.store h page P (mem_write_included W.store h page (hin q hq))
        · rw [hh] at ht; simp at ht; exact absurd ht.symm htop
    unfold ChatListWorld.pageOf
    rw [hd, hP]
    cases hpg : highestDialog (fun d => h.covers d.key && !P.contains d.peer) ds with
    | none =>
      -- nothing unpinned below the hole: every unpinned chat included, the hole closed
      have hall : ∀ d ∈ ds, P.contains d.peer = false → d.peer ∈ W.store.included := by
        intro d hdm hdp
        apply Classical.byContradiction
        intro hni
        obtain ⟨r, hr, _⟩ := highestDialog_spec (p := fun d => h.covers d.key && !P.contains d.peer) hwf.1 hwf.2 d
          hdm (by rw [Bool.and_eq_true]; exact ⟨(hcov d hdm hdp).mpr hni, by rw [hdp]; rfl⟩)
        rw [hpg] at hr; cases hr
      have hlen := unpinned_included_length hwf hp.nodup hp.sub hall
      refine { nodup := nodup_writePinned W.store h none P hp.nodup hPn, sub := ?_, count := ?_, order := ?_,
               pinned := .inl (hpin_after none), hole := .inl ⟨?_, ?_⟩ }
      · intro q hq
        rcases mem_writePinned_inv W.store h none P q hq with hq | hq
        · exact hp.sub q hq
        · exact hPs q hq
      · rw [unpinned_writePinned]
        show (unpinnedIn P W.store.included).length = min (k + 1) (unpinnedOf P ds).length
        have := hp.count; omega
      · intro d hdm d' hd' hdp hd'p h1 h2
        have h1' : d.peer ∈ W.store.included := by
          rcases mem_writePinned_inv W.store h none P d.peer h1 with h | h
          · exact h
          · rw [List.contains_iff_mem.mpr h] at hdp; cases hdp
        have h2' : d'.peer ∉ W.store.included := fun h' => h2 (mem_writePinned_of W.store h none P h')
        exact hp.order d hdm d' hd' hdp hd'p h1' h2'
      · rw [writePinned_holes]; simp [ChatListStore.write, hh]
      · intro d hdm
        by_cases hdp : P.contains d.peer = true
        · exact hpin_after none d.peer (List.contains_iff_mem.mp hdp)
        · exact mem_writePinned_of W.store h none P (hall d hdm (by simpa using hdp))
    | some r =>
      obtain ⟨hrm, hrc⟩ := highestDialog_mem hpg
      obtain ⟨hrh, hrp'⟩ := (Bool.and_eq_true _ _).mp hrc
      have hrp : P.contains r.peer = false := by simpa using hrp'
      have hrn : r.peer ∉ W.store.included := (hcov r hrm hrp).mp hrh
      -- the highest unpinned chat left out is above every other unpinned chat left out
      have hhigh : ∀ e ∈ ds, P.contains e.peer = false → e.peer ∉ W.store.included → e = r ∨ r.key.above e.key = true := by
        intro e he hep hne
        obtain ⟨r', hr', hor⟩ := highestDialog_spec (p := fun d => h.covers d.key && !P.contains d.peer) hwf.1 hwf.2
          e he (by rw [Bool.and_eq_true]; exact ⟨(hcov e he hep).mpr hne, by rw [hep]; rfl⟩)
        rw [hpg] at hr'; cases hr'; exact hor
      have hlt := unpinned_included_lt hwf hp.nodup hp.sub hrm hrp hrn
      have hnotop : r.key ≠ ChatList.topIndex := by
        intro h'; have := hpos r hrm; rw [h'] at this; simp [ChatList.topIndex] at this
      have hcovr : ∀ e : ClDialog, r.key.covers e.key = r.key.above e.key := by
        intro e; simp [ChatList.HoleIndex.covers, hnotop]
      have hwinc : (W.store.write h (some r)).included = W.store.included ++ [r.peer] := rfl
      have hwnd : (W.store.write h (some r)).included.Nodup := by
        rw [hwinc]
        exact List.nodup_append.mpr ⟨hp.nodup, by simp, fun a ha b hb => by
          simp only [List.mem_singleton] at hb; subst hb; exact fun h' => hrn (h' ▸ ha)⟩
      have hin_new : ∀ q, q ∈ W.store.included ++ [r.peer] → q ∈ (W.store.writePinned h (some r) P).included :=
        fun q hq => mem_writePinned_of W.store h (some r) P (by rw [hwinc]; exact hq)
      have hin_inv : ∀ q, q ∈ (W.store.writePinned h (some r) P).included → P.contains q = false →
          q ∈ W.store.included ++ [r.peer] := by
        intro q hq hqp
        rcases mem_writePinned_inv W.store h (some r) P q hq with h | h
        · rwa [hwinc] at h
        · rw [List.contains_iff_mem.mpr h] at hqp; cases hqp
      refine { nodup := nodup_writePinned W.store h (some r) P hwnd hPn, sub := ?_, count := ?_, order := ?_,
               pinned := .inl (hpin_after (some r)), hole := .inr ⟨r.key, ?_, ?_⟩ }
      · intro q hq
        rcases mem_writePinned_inv W.store h (some r) P q hq with hq | hq
        · rw [hwinc] at hq
          rcases List.mem_append.mp hq with hq | hq
          · exact hp.sub q hq
          · simp only [List.mem_singleton] at hq; subst hq; exact List.mem_map_of_mem hrm
        · exact hPs q hq
      · rw [unpinned_writePinned, hwinc, unpinnedIn_snoc hrp]
        have := hp.count; omega
      · intro d hdm d' hd' hdp hd'p h1 h2
        have h1w := hin_inv d.peer h1 hdp
        have h2' : d'.peer ∉ W.store.included := fun h' => h2 (hin_new _ (List.mem_append_left _ h'))
        have hd'r : d'.peer ≠ r.peer := fun h' => h2 (hin_new _ (by rw [h']; simp))
        rcases List.mem_append.mp h1w with h1 | h1
        · exact hp.order d hdm d' hd' hdp hd'p h1 h2'
        · simp only [List.mem_singleton] at h1
          have hdr : d = r := eq_of_peer_eq hwf.1 hdm hrm h1
          subst hdr
          rcases hhigh d' hd' hd'p h2' with he | he
          · exact absurd (by rw [he]) hd'r
          · exact he
      · rw [writePinned_holes]; simp [ChatListStore.write, hh]
      · intro e he hep
        rw [hcovr]
        constructor
        · intro habove hin
          rcases List.mem_append.mp (hin_inv e.peer hin hep) with hin | hin
          · have := hp.order e he r hrm hep hrp hin hrn
            rw [above_asymm habove] at this; cases this
          · simp only [List.mem_singleton] at hin
            have her : e = r := eq_of_peer_eq hwf.1 he hrm hin
            subst her; rw [above_irrefl] at habove; cases habove
        · intro hni
          have hni' : e.peer ∉ W.store.included := fun h' => hni (hin_new _ (List.mem_append_left _ h'))
          have her : e.peer ≠ r.peer := fun h' => hni (hin_new _ (by rw [h']; simp))
          rcases hhigh e he hep hni' with h' | h'
          · exact absurd (by rw [h']) her
          · exact h'

theorem pageAfter_fillTopTimes {w : ChatListWorld} (hwf : ClDialog.wellFormed w.dialogs)
    (hpos : ∀ d ∈ w.dialogs, 0 < d.key.timestamp) (hPn : w.pinned.Nodup)
    (hPs : ∀ p ∈ w.pinned, p ∈ w.dialogs.map (·.peer)) :
    ∀ n, PageAfter w.dialogs w.pinned (w.resetHoles.fillTopTimes n).store n
  | 0 => pageAfter_zero w
  | n + 1 => by
    obtain ⟨s, hs⟩ := fillTopTimes_eq w.resetHoles n
    have hd : (w.resetHoles.fillTopTimes n).dialogs = w.dialogs := by rw [hs]; rfl
    have hP : (w.resetHoles.fillTopTimes n).pinned = w.pinned := by rw [hs]; rfl
    exact pageAfter_fillTop hwf hpos hPn hPs hd hP (pageAfter_fillTopTimes hwf hpos hPn hPs n)

/-- Closing a hole nothing unpinned is below keeps the page: the unpinned inclusions stay, and every chat is
included. -/
theorem pageAfter_closeIfComplete {ds : List ClDialog} {P : List Nat} (hwf : ClDialog.wellFormed ds)
    (hpos : ∀ d ∈ ds, 0 < d.key.timestamp) (hPn : P.Nodup) (hPs : ∀ p ∈ P, p ∈ ds.map (·.peer))
    {W : ChatListWorld} (hd : W.dialogs = ds) (hP : W.pinned = P) {k : Nat} (hp : PageAfter ds P W.store k) :
    PageAfter ds P W.closeIfComplete.store k := by
  cases hf : W.firstHole with
  | none => simp only [ChatListWorld.closeIfComplete, hf]; exact hp
  | some h =>
    cases hpg : W.pageOf h with
    | some r => simp only [ChatListWorld.closeIfComplete, hf, hpg, Option.isNone_some]; exact hp
    | none =>
      have hW : W.closeIfComplete = W.fillTop := by
        simp only [ChatListWorld.closeIfComplete, hf, hpg, Option.isNone_none, ite_true]
      have hW2 : W.fillTop = { W with store := W.store.writePinned h none W.pinned } := by
        simp only [ChatListWorld.fillTop, hf, hpg]
      have hnext := pageAfter_fillTop hwf hpos hPn hPs hd hP hp
      have hc : (unpinnedIn P (W.store.writePinned h none W.pinned).included).length =
          min k (unpinnedOf P ds).length := by
        rw [hP, unpinned_writePinned]
        exact hp.count
      rw [hW, hW2]
      rw [hW2] at hnext
      have hpin : ∀ q ∈ P, q ∈ (W.store.writePinned h none W.pinned).included := by
        rcases hnext.pinned with hin | ⟨hk, -⟩
        · exact hin
        · exact absurd hk (Nat.succ_ne_zero k)
      exact { hnext with count := hc, pinned := .inl hpin }

theorem pageAfter_resetToPage {w : ChatListWorld} (hwf : ClDialog.wellFormed w.dialogs)
    (hpos : ∀ d ∈ w.dialogs, 0 < d.key.timestamp) (hPn : w.pinned.Nodup)
    (hPs : ∀ p ∈ w.pinned, p ∈ w.dialogs.map (·.peer)) (page : Nat) :
    PageAfter w.dialogs w.pinned (w.resetToPage page).store page := by
  obtain ⟨s, hs⟩ := fillTopTimes_eq w.resetHoles page
  have hd : (w.resetHoles.fillTopTimes page).dialogs = w.dialogs := by rw [hs]; rfl
  have hP : (w.resetHoles.fillTopTimes page).pinned = w.pinned := by rw [hs]; rfl
  exact pageAfter_closeIfComplete hwf hpos hPn hPs hd hP (pageAfter_fillTopTimes hwf hpos hPn hPs page)

/-- A first launch's write lists the reset's page (M8a, with its pinned chats M8b): right after it the chat list's
machine runs; every pinned chat is included (when `resetPage` is positive), and the unpinned chats included are the
`resetPage` highest (all, if fewer), each above every unpinned chat left out, under one hole that covers exactly those,
and none when every chat is included. -/
theorem cl_first_launch_lists_page {w w' : CWorld} (h : CReachable w) {i : Nat}
    (hn : w.next (.main (.commitFirstLaunch i)) = some w') (hs : w.main.store.state = none) :
    w'.cl.core.isSome = true ∧ w'.cl.dialogs = w.cl.dialogs ∧
      PageAfter w'.cl.dialogs w'.cl.pinned w'.cl.store w.main.resetPage := by
  have ci := cInv_always h
  simp only [CWorld.next, Option.map_eq_some_iff] at hn
  obtain ⟨m, hm, rfl⟩ := hn
  obtain ⟨hx, -, -⟩ := commitFirstLaunch_state hm
  have hafter : w.cl.afterMain w.main (.commitFirstLaunch i) = (w.cl.resetToPage w.main.resetPage).launched := by
    simp [ChatListWorld.afterMain, hx, hs]
  obtain ⟨s0, hs0⟩ := resetToPage_eq w.cl w.main.resetPage
  have hd : (w.cl.resetToPage w.main.resetPage).dialogs = w.cl.dialogs := by rw [hs0]
  have hP : (w.cl.resetToPage w.main.resetPage).pinned = w.cl.pinned := by rw [hs0]
  refine ⟨by simp [hafter, ChatListWorld.launched], by rw [hafter]; exact hd, ?_⟩
  rw [hafter]
  show PageAfter (w.cl.resetToPage w.main.resetPage).dialogs (w.cl.resetToPage w.main.resetPage).pinned
    (w.cl.resetToPage w.main.resetPage).store w.main.resetPage
  rw [hd, hP]
  exact pageAfter_resetToPage ci.cl.wf (fun d hd => (ci.keys d hd).1) ci.cl.pinnedWf.1 ci.cl.pinnedWf.2
    w.main.resetPage

end Model
