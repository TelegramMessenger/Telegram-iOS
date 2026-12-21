import Proofs.One.Stored
import Proofs.One.ChatChannel
import Proofs.One.ChatFloor

/-!
G's invariant of the finer store over the M3 world (phase C4b.3b): `GInv`, `AcctG` and `ChanG` at the stored pts, kept by
every M3 move (`gInv_next`). The one world's theorems are `Proofs/One/Agrees.lean`.
-/

namespace Proofs

open Model SyncCore
open SyncCore.History (topId)

/-- Every id the server's logs made lies within the holes' range (`topId`). -/
def Fits (s : Server) : Prop := LogFits s.accountLog ∧ ∀ c ∈ s.channels, LogFits c.log

/-! ### The server moves -/

theorem chanGrows_next {w w' : World} {c : Choice} (h : w.next c = some w') : ChanGrows w.server w'.server := by
  cases c with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; exact chanGrows_mutate _ m
  | answer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      simp only [World.answerOf, Option.map_eq_some_iff] at hans
      obtain ⟨_, _, he⟩ := hans
      simp only [Prod.mk.injEq] at he
      have hm : ChanGrows w.server s' := by rw [← he.1, account_answers_keep_server]; exact ChanGrows.refl _
      split <;> exact hm
    · cases h
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      simp only [World.answerOf, Option.map_eq_some_iff] at hans
      obtain ⟨_, _, he⟩ := hans
      simp only [Prod.mk.injEq] at he
      show ChanGrows w.server s'
      rw [← he.1, account_answers_keep_server]; exact ChanGrows.refl _
    · cases h
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      exact chanGrows_chAnswerOf hans
    · cases h
  | answerAccountReset i | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact chanGrows_setDelivered_listed _ _
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    rcases performEffect_server_cases { w with effects := w.effects.eraseIdx i } e with h | ⟨l, h⟩ <;> rw [h]
    · exact ChanGrows.refl _
    · exact chanGrows_setDelivered_listed _ _
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    split
    · exact fold_ite_keeps (fun v : World => ChanGrows w.server v.server) (fun _ _ h => h) _ _ _ (ChanGrows.refl _)
    · exact ChanGrows.refl _
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (fun v : World => ChanGrows w.server v.server) (fun _ _ h => h) _ _ _ ?_
      split
      · exact ChanGrows.refl _
      · exact channelsStarted_keeps (fun v : World => ChanGrows w.server v.server) (fun _ _ h => h) (ChanGrows.refl _)
    · exact ChanGrows.refl _
  | chDeliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h
      rw [chFeed_server]; exact chanGrows_noteDelivered _ _ _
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
          extPerformEffect_server, chPerformEffect_server, launched_server]; exact ChanGrows.refl _)
      | (subst h; exact ChanGrows.refl _)
      | cases h

theorem extends_next {w w' : World} (inv : Inv w) {c : Choice} (h : w.next c = some w') : Extends w.server w'.server := by
  rcases next_server h with ⟨m, rfl⟩ | hm
  · simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨_, _, hsr⟩ := inv.shape
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; exact extends_mutate hsr m
  · exact ⟨[], by rw [hm.1.log, List.append_nil]⟩

theorem fits_next {w w' : World} (inv : Inv w) {c : Choice} (h : w.next c = some w') (f : Fits w'.server) :
    Fits w.server := by
  refine ⟨logFits_of_extends (extends_next inv h) f.1, fun c hc i hm => ?_⟩
  obtain ⟨c', hc', _, more, hmore⟩ := (chanGrows_next h).2 c hc
  obtain ⟨e, he, hcr⟩ := hm
  exact f.2 c' hc' i ⟨e, by rw [hmore]; exact List.mem_append_left _ he, hcr⟩

theorem chanServer_of {w : World} (inv : Inv w) (f : Fits w.server) : ChanServer w.server := by
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  exact ⟨goodChannels_of_reachable hnd hsr, chOrdered_of_reachable hnd hsr, f.2⟩

/-! ### The floor -/

/-- No move lowers the world's floor. -/
theorem floor_next {w w' : World} (h : Reachable w) {c : Choice} (hn : w.next c = some w') : w.floor ≤ w'.floor := by
  have G := inFlight_of_reachable h
  refine floor_mono ?_ (inFlight_next (inv_of_reachable h) hn G).replies
  rcases pts_monotone h ⟨c, hn⟩ with hle | ⟨x, hx, _, hp⟩
  · exact Nat.le_trans (floor_le_store w) hle
  · rw [hp]; exact (G.answers x hx).1

theorem AcctG.mono {s : Server} {r : RStore} {F F' P : Nat} (g : AcctG s r F P) (h : F ≤ F') : AcctG s r F' P :=
  fun p => ⟨(g p).1, (g p).2.mono h⟩

/-- The server's log grew above the stored pts. -/
theorem Owed.extend {log log₀ more : List LogEntry} {cur cur₀ mine mine₀ : Nat → Prop} {F P R : Nat} {h : HStore}
    (o : Owed log₀ cur₀ F P h) (L₀ : ChatLog log₀ cur₀ mine₀) (L : ChatLog log cur mine)
    (E : EarlierLog log₀ log more mine₀ mine R) (hP : P ≤ R) : Owed log cur F P h := by
  intro i hc hm hn
  refine o i (E.was L₀ L hc (hm.mono hP)) ?_ fun ⟨e, he, hp, hcr⟩ => hn ⟨e, E.eq ▸ List.mem_append_left _ he, hp, hcr⟩
  obtain ⟨e, he, hp, hcr⟩ := hm
  rw [E.eq] at he
  rcases List.mem_append.mp he with he | he
  · exact ⟨e, he, hp, hcr⟩
  · have := E.lt e he; omega

/-! ### One move -/

/-- G's invariant of the finer store `r` beside the M3 world `v`. -/
structure GInv (v : World) (r : RStore) : Prop where
  acct : AcctG v.server r v.floor v.store.pts
  chan : ChanG v.server r

/-- A move that leaves the account's histories and pts. -/
theorem acct_keep {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} (g : GInv v r) (hc : r'.chats = r.chats) (hp : v'.store.pts = v.store.pts) :
    AcctG v'.server r' v'.floor v'.store.pts := by
  have inv := inv_of_reachable h
  have inv' := inv_of_reachable (h.step ⟨c, hn⟩)
  obtain ⟨_, _, hsr⟩ := inv.shape
  obtain ⟨_, _, hsr'⟩ := inv'.shape
  obtain ⟨more, hmore⟩ := extends_next inv hn
  have hmap := clearMap_next hn
  refine AcctG.mono (F := v.floor) (fun p => ?_) (floor_next h hn)
  rw [chat_eq_of_chats hc, hp]
  have L₀ := chatLog_account hsr (fits_next inv hn f).1 p
  have L := chatLog_account hsr' f.1 p
  have E := earlier_account hsr hsr' hmore p
  exact ⟨(g.acct p).1.extend L₀ L E inv.store.ptsLe fun _ hi => hmap.cleared hi,
    (g.acct p).2.extend L₀ L E inv.store.ptsLe⟩

/-- A move that leaves the channels' histories and states. -/
theorem chan_keep {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} (R : RStore.Refines r v.store) (g : GInv v r) (hc : r'.channels = r.channels)
    (hs : r'.channelStates = r.channelStates) : ChanG v'.server r' := by
  have inv := inv_of_reachable h
  have S := chanServer_of inv (fits_next inv hn f)
  refine chanG_congr (chanG_grow S (chanServer_of (inv_of_reachable (h.step ⟨c, hn⟩)) f) (chanGrows_next hn) g.chan ?_) hc hs
  intro c hc
  unfold storedPts; rw [R.channelStates]
  rcases (chInv_of_reachable h).store c hc with ⟨h1, _⟩ | ⟨st, h1, h2, _⟩ <;> rw [h1]
  · exact (S.good.each c hc).chain.bounds.1
  · exact h2

/-- An account plan's commit, the app's or the extension's, its guard holding. -/
theorem gInv_commitAccount {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} (R : RStore.Refines r v.store) (g : GInv v r) {p : Account.WritePlan Unit}
    (hp : PlanOk v.server v.limits p) (hg : p.guard.holds v.store.state = true) (hs : v'.server = v.server)
    (hpts : v'.store.pts = (v.store.apply p).pts) (hc : r'.chats = (r.commitAccount p).chats)
    (hch : r'.channels = (r.commitAccount p).channels) (hst : r'.channelStates = (r.commitAccount p).channelStates) :
    GInv v' r' := by
  have inv := inv_of_reachable h
  obtain ⟨_, _, hsr⟩ := inv.shape
  have co := chatsOnly_commitAccount r p
  refine ⟨?_, chan_keep h hn f R g (hch.trans co.1) (hst.trans co.2.2.1)⟩
  rw [hs, hpts]
  exact (acctG_congr (fun q => by rw [chat_eq_of_chats hc])
    (acctG_commit hsr (fits_next inv hn f).1 hp hg g.acct)).mono (floor_next h hn)

/-- The dialogs an answer's channels take are the server's. -/
theorem dialogsOk_of {v : World} (ch : ChInv v) (t : Token) :
    ∀ d ∈ ((v.chan.resetDialogs.find? (·.1 == t)).map (·.2)).getD [], DialogOk v.server d := by
  intro d hd
  cases hf : v.chan.resetDialogs.find? (·.1 == t) with
  | none => rw [hf] at hd; cases hd
  | some x => rw [hf] at hd; exact ch.dialogs x (List.mem_of_find?_eq_some hf) d hd

/-- Every M3 move keeps G's invariant of the finer store. -/
theorem gInv_next {v v' : World} (h : Reachable v) {r : RStore} (R : RStore.Refines r v.store) (g : GInv v r) {c : Choice}
    (hn : v.next c = some v') (f : Fits v'.server) : GInv v' (r.afterMain v c v') := by
  have inv := inv_of_reachable h
  have ch := chInv_of_reachable h
  have hfloor := floor_next h hn
  have S := chanServer_of inv (fits_next inv hn f)
  have R' := refines_next inv R hn
  have keep : (r.afterMain v c v').chats = r.chats → (r.afterMain v c v').channels = r.channels →
      (r.afterMain v c v').channelStates = r.channelStates → (r.afterMain v c v').state = r.state →
      GInv v' (r.afterMain v c v') := by
    intro h1 h2 h3 h4
    refine ⟨acct_keep h hn f g h1 ?_, chan_keep h hn f R g h2 h3⟩
    unfold Store.pts; rw [← R'.state, h4, R.state]
  by_cases hsame : (v'.store == v.store) = true
  · have e : r.afterMain v c v' = r := by unfold RStore.afterMain; rw [ite_eq_left hsame]
    exact keep (by rw [e]) (by rw [e]) (by rw [e]) (by rw [e])
  have hne := store_of_beq hsame
  cases c with
  | perform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, rfl⟩ := hn'
    cases e with
    | commit t p =>
      unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]
      by_cases hg : p.guard.holds v.store.state = true
      · obtain ⟨o, cw, hp⟩ := performEffect_commit { v with effects := v.effects.eraseIdx i } t p
        have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [ite_eq_left hg]
        refine gInv_commitAccount h hn f R g (proc_commit_planOk inv.app he) hg ?_ ?_ rfl rfl rfl
        · rw [hp]; rfl
        · rw [hp]
          show (v.store.commit p).store.pts = _
          rw [hc]
      · exact absurd (performEffect_commit_rejected { v with effects := v.effects.eraseIdx i } t p hg) hne
    | _ =>
      refine keep ?_ ?_ ?_ ?_ <;>
        (unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he])
  | extPerform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, rfl⟩ := hn'
    cases e with
    | commit t p =>
      have hw : r.afterMain v (.extPerform i)
          (({ v with extEffects := v.extEffects.eraseIdx i } : World).extPerformEffect (.commit t p)) = r.commitAccount p := by
        unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]
      rw [hw]
      by_cases hg : p.guard.holds v.store.state = true
      · have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [ite_eq_left hg]
        refine gInv_commitAccount h hn f R g (proc_commit_planOk inv.ext he) hg rfl ?_ rfl rfl rfl
        show (v.store.commit p).store.pts = _
        rw [hc]
      · exfalso; apply hne
        show (v.store.commit p).store = v.store
        unfold Store.commit; rw [ite_eq_right hg]
    | _ => exact absurd rfl hne
  | chPerform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, rfl⟩ := hn'
    cases e with
    | commit t p =>
      by_cases hg : (v.store.channels.state p.channel.id == p.guard) = true
      · unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]
        have parts := commitChannel_parts r v.store.channels p
        refine ⟨acct_keep h hn f g parts.1 rfl, ?_⟩
        refine chanG_congr (chanG_commit S g.chan v.store.channels (ch.plans t p (List.mem_of_getElem? he)) ?_) rfl rfl
        rw [R.channelStates]; exact beq_iff_eq.mp hg
      · exfalso; apply hne
        show ({ v.store with channels := (v.store.channels.commit p).1 } : Store) = v.store
        unfold ChannelStore.commit; rw [ite_eq_right hg]
    | resetsSettled => exact absurd (by show (World.feed _ _).store = _; rw [feed_store]) hne
    | _ => exact absurd rfl hne
  | commitAccountReset i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨x, hx, hv⟩ := hn'
    have hmem := List.mem_of_getElem? hx
    obtain ⟨shape, sa, hnd, hra, hrs, hext, hle, listed, hl⟩ := inv.resets.answersOk x hmem
    have G := inFlight_reset h hmem
    have hst : v.store.state.isSome = true := by
      cases hs : v.store.state.isSome with
      | true => rfl
      | false => simp only [hs, Bool.false_eq_true, ↓reduceIte] at hv; subst hv; exact absurd rfl hne
    have hserver : v'.server = v.server := by
      subst hv; simp only [hst, ↓reduceIte]
      exact fold_ite_keeps (fun u : World => u.server = v.server) (fun _ _ h => h) _ _ _ rfl
    have hpts : v'.store.pts = if x.2.1 < v.store.pts then v.store.pts else x.2.1 := by
      subst hv; simp only [hst, ↓reduceIte]
      rw [store_fold_chFeed]
      exact (accountResetWrite_state hst x.2.2 x.2.1).2
    have hF : x.2.1 ≤ v'.floor := by
      refine le_floor ?_ (inFlight_commitReset G (.inl hn)).replies
      rw [hpts]; split <;> omega
    have hA := acctG_resets hnd hra hrs hext (fits_next inv hn f).1 hle listed (hl ▸ (G.answers x hmem).2) g.acct
      ((inFlight_of_reachable h).answers x hmem).1 hF
    rw [← hl] at hA
    have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t (decide (x.2.1 < v.store.pts)))
      (fun r t => chatsOnly_resetChat r t _) x.2.2 r
    have hw : r.afterMain v (.commitAccountReset i) v' =
        r.accountReset v x (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) := by
      unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [hx]
    rw [hw]
    unfold RStore.accountReset
    dsimp only
    generalize hm : (if decide (x.2.1 < v.store.pts) = true then
      x.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (x.2.1 < v.store.pts))) r else _ : RStore) = m
    have hmc : m.chats = (x.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (x.2.1 < v.store.pts))) r).chats ∧
        ChatsOnly r m := by
      subst hm; split
      · exact ⟨rfl, co⟩
      · exact ⟨rfl, co.trans ⟨rfl, rfl, rfl, rfl⟩⟩
    have hk : CKS m v.store.channels := cks_of_chatsOnly hmc.2 ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
    have fin := cks_resetChannels v.server (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) hk
    refine ⟨?_, ?_⟩
    · rw [hserver, hpts]
      exact acctG_congr (fun p => by rw [chat_eq_of_chats (fin.2.1.trans hmc.1)]) hA
    · rw [hserver]
      exact chanG_resetChannels S _ (dialogsOk_of ch x.1) hk (chanG_congr g.chan hmc.2.1 hmc.2.2.2.1)
  | commitFirstLaunch i =>
    obtain ⟨x, hx, hyes, hno⟩ := next_commitFirstLaunch_store hn
    have hmem := List.mem_of_getElem? hx
    obtain ⟨shape, sa, hnd, hra, hrs, hext, hle, listed, hl⟩ := inv.resets.firstAnswersOk x hmem
    have G := inFlight_first h hmem
    have hst : v.store.state.isNone = true := by
      cases hs : v.store.state.isNone with
      | true => rfl
      | false => exact absurd (hno hs) hne
    have hserver : v'.server = v.server := by
      have hn' := hn
      simp only [World.next, Option.map_eq_some_iff] at hn'
      obtain ⟨_, _, rfl⟩ := hn'
      simp only [hst, ↓reduceIte]
      refine fold_ite_keeps (fun u : World => u.server = v.server) (fun _ _ h => h) _ _ _ ?_
      split
      · rfl
      · rw [channelsStarted_server]
    have hP : v.store.pts = 0 := pts_of_none (Option.isNone_iff_eq_none.mp hst)
    have hpts : v'.store.pts = x.2.1.pts := by rw [hyes hst]; rfl
    have hF : x.2.1.pts ≤ v'.floor :=
      le_floor (by rw [hpts]; exact Nat.le_refl _) (inFlight_commitReset G (.inr hn)).replies
    have hA := acctG_resets hnd hra hrs hext (fits_next inv hn f).1 hle listed (hl ▸ (G.firstAnswers x hmem).2) g.acct
      ((inFlight_of_reachable h).firstAnswers x hmem).1 hF
    rw [← hl, hP] at hA
    simp only [Nat.not_lt_zero, decide_false, ↓reduceIte] at hA
    have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t false) (fun r t => chatsOnly_resetChat r t _) x.2.2 r
    have hw : r.afterMain v (.commitFirstLaunch i) v' =
        r.firstLaunch v x (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) := by
      unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [hx]
    rw [hw]
    unfold RStore.firstLaunch
    dsimp only
    have co' : ChatsOnly r { x.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r with state := some x.2.1 } :=
      co.trans ⟨rfl, rfl, rfl, rfl⟩
    have hk := cks_of_chatsOnly co' ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
    have fin := cks_resetChannels v.server (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) hk
    refine ⟨?_, ?_⟩
    · rw [hserver, hpts]
      exact acctG_congr (fun p => by rw [chat_eq_of_chats fin.2.1]; rfl) hA
    · rw [hserver]
      exact chanG_resetChannels S _ (dialogsOk_of ch x.1) hk (chanG_congr g.chan co'.1 co'.2.2.1)
  | _ =>
    refine keep ?_ ?_ ?_ ?_ <;> (unfold RStore.afterMain; rw [ite_eq_right hsame])

/-- A server before any mutation, and a store with no history. -/
theorem gInv_base {v : World} (hm : ∀ st ∈ v.server.chats, st.messages = [])
    (hcm : ∀ c ∈ v.server.channels, c.messages = []) : GInv v (RStore.ofStore v.store) := by
  refine ⟨fun p => ⟨chatG_empty ?_, ?_⟩, fun c hc => ⟨⟨chatG_empty ?_, ?_, fun i hi => by cases hi⟩, fun _ => rfl⟩⟩
  · rintro i ⟨st, hst, _, m, hmem, _⟩; rw [hm st hst] at hmem; cases hmem
  · rintro i ⟨st, hst, _, m, hmem, _⟩; rw [hm st hst] at hmem; cases hmem
  · rintro i ⟨m, hmem, _⟩; rw [hcm c hc] at hmem; cases hmem
  · rintro _ i ⟨m, hmem, _⟩; rw [hcm c hc] at hmem; cases hmem

end Proofs
