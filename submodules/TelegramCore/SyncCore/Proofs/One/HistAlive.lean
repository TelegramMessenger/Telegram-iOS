import Proofs.One.HistGood

/-!
History's machine runs whenever the app runs with a state (phase C4d, Task 4): it starts with the first stored state, at
the app's launch or its first launch's commit, and only a kill stops it, the app's with it.
-/

namespace Proofs

set_option linter.unusedSimpArgs false

open Model SyncCore SyncCore.History

/-- A move but a launch starts no machine. -/
theorem core_none_next {v v' : World} {c : Choice} (hn : v.next c = some v') (hl : c ≠ .launch)
    (h : v.core.isSome = false) : v'.core.isSome = false := by
  have fc : ∀ (l : List (Nat × Nat × ResetTop)) (x : World) (g : Nat → Option Channels.ChannelState) , (l.foldl (fun w d =>
      if d.2.2.listed = true then w.chFeed (.storeChanged ⟨d.1⟩ (g d.1)) else w) x).core = x.core :=
    fun l x g => foldl_core _ (fun w d => by split <;> simp [chFeed_core]) l x
  cases c <;> simp only [World.next] at hn
  all_goals (try simp only [h, ↓reduceIte, Bool.false_and, Bool.false_eq_true, reduceCtorEq] at hn)
  all_goals (try simp only [Option.map_eq_some_iff] at hn)
  case launch => exact absurd rfl hl
  case commitAccountReset =>
    obtain ⟨_, _, rfl⟩ := hn
    split
    · rw [fc]; exact h
    · exact h
  case commitFirstLaunch =>
    obtain ⟨_, _, rfl⟩ := hn
    split
    · rw [fc]; split
      · exact h
      · rw [channelsStarted_core]; exact h
    · exact h
  all_goals clear fc
  all_goals (try (split at hn <;> (try cases hn)))
  all_goals (try simp only [Option.map_eq_some_iff, Option.bind_eq_some_iff, Option.some.injEq] at hn)
  all_goals (try (obtain ⟨_, _, _, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, _, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  all_goals (try (obtain ⟨_, rfl⟩ := hn))
  all_goals (try subst hn)
  all_goals (try (split <;> (try split)))
  all_goals (try simp only [feed_core, chFeed_core, extFeed_core, channelsStarted_core, World.withChannelsOf,
    performEffect_core, extPerformEffect_core, chPerformEffect_core, mutated_core, World.extKilled, World.killed])
  all_goals (try exact h)
  case observe.isTrue =>
    split at hn
    · split at hn
      · cases hn; rw [chFeed_core]; exact h
      · cases hn
    · cases hn

/-- No move but a first launch's commit gives a store without a state one. -/
theorem state_none_next {w w' : World} (inv : Inv w) {c : Choice} (h : w.next c = some w')
    (hf : ∀ i, c ≠ .commitFirstLaunch i) (hn : w.store.state = none) : w'.store.state = none := by
  have same : ∀ v : World, v.store = w.store → v.store.state = none := fun v hv => by rw [hv]; exact hn
  cases c with
  | commitFirstLaunch i => exact absurd rfl (hf i)
  | mutate m => simp only [World.next, Option.some.injEq] at h; subst h; exact same _ (mutated_store w m).1
  | recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact hn
  | observe i => obtain ⟨p, -, -, -, rfl⟩ := next_observe h; exact same _ (chFeed_store _ _)
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.effects := List.mem_of_getElem? he
    cases e with
    | commit t p =>
      obtain ⟨c, hcore⟩ := core_of_mem inv.app hmem
      obtain ⟨x, cw, hw⟩ := performEffect_commit { w with effects := w.effects.eraseIdx i } t p
      rw [hw]
      exact commit_state_none ((inv.app.inv c hcore).commitHead t p hmem).2 hn
    | endChain t ev =>
      obtain ⟨b, x, cw, hw⟩ := performEffect_endChain { w with effects := w.effects.eraseIdx i } t ev
      rw [hw]; exact hn
    | firstLaunchCommit t b st =>
      simp only [World.performEffect]; split <;> exact hn
    | _ => exact hn
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.extEffects := List.mem_of_getElem? he
    cases e with
    | commit t p =>
      obtain ⟨c, hext⟩ := core_of_mem inv.ext hmem
      exact commit_state_none ((inv.ext.inv c hext).commitHead t p hmem).2 hn
    | _ => exact hn
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    split
    · rename_i hst; rw [hn] at hst; cases hst
    · exact hn
  | launch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      unfold World.launched; dsimp only
      split
      · exact channelsStarted_keeps (fun v : World => v.store.state = none) (fun _ _ h => h) (same _ (feed_store _ _))
      · exact same _ (feed_store _ _)
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled => exact same _ (feed_store _ _)
    | _ => exact hn
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; exact hn)
      | (subst h; exact same _ (feed_store _ _))
      | (subst h; exact same _ (extFeed_store _ _))
      | (subst h; exact same _ (chFeed_store _ _))
      | cases h

theorem afterMain_core (o : OneHistory) (before after : World) (c : Choice) (r r' : RStore) (hk : c ≠ .kill)
    (hl : c ≠ .launch) (hf : ∀ i, c ≠ .commitFirstLaunch i) :
    (o.afterMain before c after r r').world.core = o.world.core := by
  cases c <;> simp only [OneHistory.afterMain]
  all_goals first
    | exact absurd rfl hk | exact absurd rfl hl | exact absurd rfl (hf _)
    | rfl
    | (repeat' split) <;> rfl

theorem hFeed_isSome (w : HistoryWorld) (x : History.Input Token) (h : w.core.isSome = true) :
    (w.feed x).core.isSome = true := by
  cases hc : w.core with
  | none => rw [hc] at h; cases h
  | some c => simp [HistoryWorld.feed, hc]

theorem hPerformEffect_core (w : HistoryWorld) (e : History.Effect Token) : (w.performEffect e).core = w.core := by
  cases e <;> simp only [HistoryWorld.performEffect]
  all_goals first
    | rfl
    | (repeat' split) <;> rfl
    | (unfold HistoryWorld.commit; (repeat' split) <;> rfl)

/-- History's machine's moves keep it running. -/
theorem hnext_core {w v : HistoryWorld} {d : HChoice} (hd : d.ofMachine = true) (hn : w.next d = some v)
    (h : w.core.isSome = true) : v.core.isSome = true := by
  cases d <;> simp only [HChoice.ofMachine, Bool.false_eq_true] at hd <;> simp only [HistoryWorld.next] at hn
  all_goals (try simp only [Option.map_eq_some_iff] at hn)
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  all_goals (try (split at hn <;> (try cases hn)))
  all_goals (try simp only [Option.map_eq_some_iff, Option.bind_eq_some_iff, Option.some.injEq] at hn)
  all_goals (try (obtain ⟨_, _, rfl⟩ := hn))
  all_goals (try (rw [hPerformEffect_core]; exact h))
  all_goals (try exact hFeed_isSome _ _ h)
  all_goals (try exact h)
  all_goals (try (split <;> exact h))
  all_goals (try (obtain ⟨_, _, hn⟩ := hn
                  split at hn
                  · cases hn
                  · cases hn; exact hFeed_isSome _ _ h))
  all_goals (try (cases hn; exact hFeed_isSome _ _ h))
  all_goals (try (cases hn; exact h))
  all_goals (try (obtain ⟨_, _, _, _, rfl⟩ := hn; exact h))
  all_goals (try (split at hn
                  · cases hn
                  · cases hn; exact hFeed_isSome _ _ h))

theorem oneNext_core {o o' : OneHistory} {r r' : RStore} {server : Server} {left : List Nat} {d : HChoice}
    (hn : o.next r server left d = some (o', r')) (h : o.world.core.isSome = true) : o'.world.core.isSome = true := by
  unfold OneHistory.next at hn
  split at hn
  · rename_i hd
    split at hn
    · rename_i x hx
      simp only [Option.some.injEq, Prod.mk.injEq] at hn
      obtain ⟨rfl, -⟩ := hn
      rcases (refused_cases hx).2 with ⟨_, _, _, _, he⟩ | ⟨_, _, _, _, he⟩ <;> rw [he] <;> exact h
    · obtain ⟨y, hy, he⟩ := Option.map_eq_some_iff.mp hn
      simp only [Prod.mk.injEq] at he
      obtain ⟨rfl, -⟩ := he
      exact hnext_core (w := (o.at r).project (oneChats r server)) (v := y) (Bool.and_eq_true_iff.mp hd).1 hy h
  · cases hn

/-- History's machine runs whenever the app runs with a state. -/
def HistAlive (w : SyncWorld) : Prop :=
  w.main.core.isSome = true → w.main.store.state.isSome = true → w.hist.world.core.isSome = true

theorem sw_hist_alive {w : SyncWorld} (h : SReachable w) : HistAlive w := by
  induction h with
  | initial => intro hc; cases hc
  | fresh => intro hc; cases hc
  | @step w0 w1 hr s ih =>
    have inv := inv_of_reachable (sw_main_reachable hr)
    rcases sw_one_moves s with ⟨c, hn, -, hhs⟩ | ⟨hm, -, hhs⟩ | ⟨⟨d, hd⟩, hm⟩
    · intro hc hst
      rw [hhs]
      by_cases hk : c = .kill
      · subst hk
        simp only [World.next] at hn
        split at hn
        · simp only [Option.some.injEq] at hn
          rw [← hn] at hc; simp [World.killed] at hc
        · cases hn
      by_cases hl : c = .launch
      · subst hl
        have hs0 : w0.main.store.state.isSome = true := by
          cases hs0 : w0.main.store.state with
          | none => have := state_none_next inv hn (fun i => by simp) hs0; rw [this] at hst; cases hst
          | some _ => rfl
        simp only [OneHistory.afterMain, hs0, ↓reduceIte]
        rfl
      by_cases hf : ∃ i, c = .commitFirstLaunch i
      · obtain ⟨i, rfl⟩ := hf
        have hc0 : w0.main.core.isSome = true := by
          cases hc0 : w0.main.core.isSome
          · have := core_none_next hn (by simp) hc0; rw [this] at hc; cases hc
          · rfl
        have ha : (w0.main.firstLaunchAnswers[i]?).isSome = true := by
          simp only [World.next] at hn
          cases ha : w0.main.firstLaunchAnswers[i]? with
          | none => rw [ha] at hn; cases hn
          | some _ => rfl
        cases hs0 : w0.main.store.state with
        | none => simp only [OneHistory.afterMain, ha, hs0, Option.isNone_none, Bool.and_self, ↓reduceIte]; rfl
        | some _ =>
          simp only [OneHistory.afterMain, hs0, Option.isNone_some, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
          exact ih hc0 (by rw [hs0]; rfl)
      · have hf' : ∀ i, c ≠ .commitFirstLaunch i := fun i he => hf ⟨i, he⟩
        rw [afterMain_core _ _ _ _ _ _ hk hl hf']
        refine ih ?_ ?_
        · cases hc0 : w0.main.core.isSome
          · have := core_none_next hn hl hc0; rw [this] at hc; cases hc
          · rfl
        · cases hs0 : w0.main.store.state with
          | none => have := state_none_next inv hn hf' hs0; rw [this] at hst; cases hst
          | some _ => rfl
    · intro hc hst; rw [hhs]; rw [hm] at hc hst; exact ih hc hst
    · intro hc hst
      rw [hm] at hc hst
      simp only [SyncWorld.next] at hd
      obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hd
      exact oneNext_core hx (ih hc hst)

/-! ### Only a mutation writes the server's logs -/

/-- The channels' ids and logs. -/
def chanLogs (s : Server) : List (Nat × List LogEntry) := s.channels.map fun c => (c.id, c.log)

theorem chanLogs_update (s : Server) (id : Nat) (f : ChannelState → ChannelState)
    (hf : ∀ c, (f c).id = c.id ∧ (f c).log = c.log) : chanLogs (s.updateChannel id f) = chanLogs s := by
  unfold chanLogs Server.updateChannel
  simp only [List.map_map]
  congr 1; funext c
  simp only [Function.comp_apply]
  split
  · rw [(hf c).1, (hf c).2]
  · rfl

theorem chanLogs_setDelivered (s : Server) (c p : Nat) : chanLogs (s.setDelivered c p) = chanLogs s :=
  chanLogs_update s c _ fun _ => ⟨rfl, rfl⟩

theorem chanLogs_noteDelivered (s : Server) (c p : Nat) : chanLogs (s.noteDelivered c p) = chanLogs s :=
  chanLogs_update s c _ fun _ => ⟨rfl, rfl⟩

theorem chanLogs_setDelivered_listed (s : Server) (l : List (Nat × Nat × ResetTop)) :
    chanLogs (l.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) s) =
      chanLogs s := by
  induction l generalizing s with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.foldl_cons]
    split
    · rw [ih, chanLogs_setDelivered]
    · exact ih s

theorem chanLogs_dialog (s : Server) (chat : Peer) (top : Nat) : chanLogs (s.dialog chat top).server = chanLogs s := by
  unfold Server.dialog
  dsimp only
  split
  · exact chanLogs_setDelivered _ _ _
  · rfl

theorem chanLogs_dialogsOf (s : Server) (chats : List Peer) : chanLogs (s.dialogsOf chats).server = chanLogs s := by
  unfold Server.dialogsOf
  suffices ∀ (acc : Dialogs), chanLogs acc.server = chanLogs s → chanLogs (chats.foldl Dialogs.add acc).server =
      chanLogs s from this _ rfl
  induction chats with
  | nil => intro acc h; exact h
  | cons c rest ih =>
    intro acc h
    apply ih
    unfold Dialogs.add
    split
    · exact h
    · rw [chanLogs_dialog]; exact h

theorem chanLogs_chAnswerOf {w : World} {r : Channels.Request} {s' : Server} {a : Channels.Answer Unit}
    (h : w.chAnswerOf r = some (s', a)) : chanLogs s' = chanLogs w.server := by
  have hans : chanLogs (w.server.answer w.limits r.wire).1 = chanLogs w.server := by
    cases r with
    | difference c p k =>
      show chanLogs (w.server.channelDifference w.limits c.id p k).server = _
      unfold Server.channelDifference
      dsimp only
      split
      · exact chanLogs_setDelivered _ _ _
      · split
        · exact chanLogs_dialog _ _ 0
        · exact chanLogs_noteDelivered _ _ _
    | dialog c => exact chanLogs_dialogsOf _ _
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; rfl
  · split at h
    · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; exact hans
    · split at h
      · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h
        rw [chanLogs_setDelivered]; exact hans
      · cases h

/-- No move but a mutation writes a channel's log. -/
theorem chanLogs_next {w w' : World} {c : Choice} (h : w.next c = some w') (hm : ∀ m, c ≠ .mutate m) :
    chanLogs w'.server = chanLogs w.server := by
  cases c with
  | mutate m => exact absurd rfl (hm m)
  | answer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      simp only [World.answerOf, Option.map_eq_some_iff] at hans
      obtain ⟨_, _, he⟩ := hans
      simp only [Prod.mk.injEq] at he
      have hs : s' = w.server := by rw [← he.1, account_answers_keep_server]
      split <;> (show chanLogs s' = _; rw [hs])
    · cases h
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      simp only [World.answerOf, Option.map_eq_some_iff] at hans
      obtain ⟨_, _, he⟩ := hans
      simp only [Prod.mk.injEq] at he
      show chanLogs s' = _
      rw [← he.1, account_answers_keep_server]
    · cases h
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      exact chanLogs_chAnswerOf hans
    · cases h
  | answerAccountReset i | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact chanLogs_setDelivered_listed _ _
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    rcases performEffect_server_cases { w with effects := w.effects.eraseIdx i } e with h | ⟨l, h⟩ <;> rw [h]
    exact chanLogs_setDelivered_listed _ _
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    split
    · exact fold_ite_keeps (fun v : World => chanLogs v.server = chanLogs w.server) (fun _ _ h => h) _ _ _ rfl
    · rfl
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (fun v : World => chanLogs v.server = chanLogs w.server) (fun _ _ h => h) _ _ _ ?_
      split
      · rfl
      · exact channelsStarted_keeps (fun v : World => chanLogs v.server = chanLogs w.server) (fun _ _ h => h) rfl
    · rfl
  | chDeliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h
      rw [chFeed_server]; exact chanLogs_noteDelivered _ _ _
    · cases h
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; simp only [feed_server, extFeed_server, chFeed_server,
          extPerformEffect_server, chPerformEffect_server, launched_server])
      | (subst h; rfl)
      | cases h

theorem logFits_congr {l l' : List LogEntry} (he : l' = l) (f : LogFits l) : LogFits l' := he ▸ f

/-- A move but a mutation keeps the server's ids within the holes' range. -/
theorem fits_next_fwd {w w' : World} {c : Choice} (h : w.next c = some w') (hm : ∀ m, c ≠ .mutate m)
    (f : Fits w.server) : Fits w'.server := by
  have hl : w'.server.accountLog = w.server.accountLog := by
    rcases next_server h with ⟨m, rfl⟩ | hk
    · exact absurd rfl (hm m)
    · exact hk.1.log
  refine ⟨logFits_congr hl f.1, fun c' hc' => ?_⟩
  have hmem : (c'.id, c'.log) ∈ chanLogs w.server := by
    rw [← chanLogs_next h hm]; exact List.mem_map.mpr ⟨c', hc', rfl⟩
  obtain ⟨c, hc, he⟩ := List.mem_map.mp hmem
  simp only [Prod.mk.injEq] at he
  exact logFits_congr he.2.symm (f.2 c hc)

/-! ### What a quiescent move of the one world keeps -/

theorem chFeed_left (w : World) (i : Channels.Input Unit) : (w.chFeed i).chan.left = w.chan.left := by
  unfold World.chFeed; split <;> rfl

theorem feed_left (w : World) (i : Account.Input Unit) : (w.feed i).chan = w.chan := by
  unfold World.feed; split <;> rfl

theorem extFeed_left (w : World) (i : Account.Input Unit) : (w.extFeed i).chan = w.chan := by
  unfold World.extFeed; split <;> rfl

theorem askNamedResets_left (w : World) : w.askNamedResets.chan.left = w.chan.left := by
  unfold World.askNamedResets; split
  · rfl
  · rw [chFeed_left]

theorem performEffect_left (w : World) (e : Account.Effect Unit) : (w.performEffect e).chan.left = w.chan.left := by
  cases e <;> simp only [World.performEffect]
  all_goals first
    | rfl
    | (split <;> rfl)
    | (show (World.askAfterCommit _ _ _).chan.left = _
       unfold World.askAfterCommit; split
       · split
         · rw [askNamedResets_left]
         · rfl
       · rfl)
    | (show (World.askNamedResets _).chan.left = _; rw [askNamedResets_left])

theorem chPerformEffect_left (w : World) (e : Channels.Effect Unit) : (w.chPerformEffect e).chan.left = w.chan.left := by
  cases e <;> simp only [World.chPerformEffect]
  all_goals first | rfl | rw [feed_left]

theorem channelsStarted_left (w : World) : w.channelsStarted.chan.left = w.chan.left := by
  unfold World.channelsStarted; dsimp only; split
  · rfl
  · rw [chFeed_left]

theorem launched_left (w : World) : w.launched.chan.left = w.chan.left := by
  unfold World.launched; dsimp only; split
  · rw [channelsStarted_left, feed_left]
  · rw [feed_left]

theorem extPerformEffect_left (w : World) (e : Account.Effect Unit) :
    (w.extPerformEffect e).chan = w.chan := by
  cases e <;> rfl

theorem mutated_left (w : World) (m : Mutation) : (w.mutated m).chan.left = w.chan.left := by
  unfold World.mutated; dsimp only; repeat' split
  all_goals rfl

/-- Only a leave or a rejoin changes the channels left. -/
theorem left_next {w w' : World} {c : Choice} (h : w.next c = some w') (hl : ∀ i, c ≠ .leave i)
    (hr : ∀ i, c ≠ .rejoin i) : w'.chan.left = w.chan.left := by
  have fc : ∀ (l : List (Nat × Nat × ResetTop)) (x : World) (g : Nat → Option Channels.ChannelState), (l.foldl (fun w d =>
      if d.2.2.listed = true then w.chFeed (.storeChanged ⟨d.1⟩ (g d.1)) else w) x).chan.left = x.chan.left := by
    intro l x g
    induction l generalizing x with
    | nil => rfl
    | cons d rest ih =>
      simp only [List.foldl_cons]
      split
      · rw [ih, chFeed_left]
      · exact ih x
  cases c <;> simp only [World.next] at h
  all_goals (try (exact absurd rfl (hl _)))
  all_goals (try (exact absurd rfl (hr _)))
  all_goals (repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h))
  all_goals first
    | (cases h; done)
    | (subst h; rfl)
    | (subst h; simp only [fc, feed_left, extFeed_left, chFeed_left, performEffect_left, chPerformEffect_left,
        launched_left, channelsStarted_left, mutated_left, extPerformEffect_left]; done)
    | (subst h; (repeat' split) <;> simp only [fc, feed_left, extFeed_left, chFeed_left, performEffect_left,
        chPerformEffect_left, launched_left, channelsStarted_left, mutated_left, extPerformEffect_left]; done)

end Proofs
