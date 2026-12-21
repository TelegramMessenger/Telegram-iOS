import Proofs.One.SpChan
import Proofs.One.HistInv

/-!
P outside the main history of the finer store over the M3 world (phase C4k): `SpInv`, every account chat's and every
channel's `SpOk`, kept by every M3 move (`spInv_next`), as `gInv_next` keeps G's invariant: the same cases, each write's
lemma reading `GInv` before and after it and the fill marks' bound (`MarksOk`) for the server's growth.
-/

namespace Proofs

open Model SyncCore
open SyncCore.History (topId)

/-- P outside the main history of every chat of the finer store `r` beside the M3 world `v`. -/
structure SpInv (v : World) (r : RStore) : Prop where
  acct : AcctSp v.server r
  chan : ChanSp v.server r

theorem chanSp_congr {s : Server} {r r' : RStore} (hc : r'.channels = r.channels) (hs : r'.spaces = r.spaces)
    (g : ChanSp s r) : ChanSp s r' := fun c hc' => by
  rw [channel_eq_of_channels hc, RStore.spacesOf_congr hs]; exact g c hc'

/-- The page's chats are named once. -/
theorem pageTops_nodup {shape : Model.Shape} {sa : Server} (hnd : shape.chats.Nodup) (ha : ServerReachable shape sa)
    (listed : Peer → Bool) : ((pageTops sa listed).map (·.peer)).Nodup := by
  have ga := good_of_reachable ha
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  have notSelf : ∀ c ∈ shape.accountChats, c ≠ .selfUser := fun c hc => shape_chat_not_self hc
  have e : (pageTops sa listed).map (·.peer) = (sa.chats.map (·.peer)).map Peer.toPeerId := by
    unfold pageTops; rw [List.map_map, List.map_map]; rfl
  rw [e, List.nodup_iff_pairwise_ne, List.pairwise_map]
  refine (List.nodup_iff_pairwise_ne.mp hnda).imp_of_mem fun {a b} ha' hb' hne he => hne ?_
  rw [ga.peers] at ha' hb'
  exact toPeerId_inj (notSelf _ ha') (notSelf _ hb') he

/-- A move that leaves the account's histories: the log grew, so P over the chats' server ids now. -/
theorem acctSp_keep {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} (g : GInv v r) (sp : AcctSp v.server r) (hc : r'.chats = r.chats) (hs : r'.spaces = r.spaces) :
    AcctSp v'.server r' := by
  have inv := inv_of_reachable h
  have inv' := inv_of_reachable (h.step ⟨c, hn⟩)
  obtain ⟨_, _, hsr⟩ := inv.shape
  obtain ⟨_, _, hsr'⟩ := inv'.shape
  obtain ⟨more, hmore⟩ := extends_next inv hn
  intro p
  rw [chat_eq_of_chats hc, RStore.spacesOf_congr hs]
  have L₀ := chatLog_account hsr (fits_next inv hn f).1 p
  have L := chatLog_account hsr' f.1 p
  have E := earlier_account hsr hsr' hmore p
  exact ⟨(sp p).1.extend (acctCur_iff _ p) (acctCur_iff _ p) (g.acct p).1 L₀ L E
    (fun e he => by rw [(sp p).2] at he; cases he), (sp p).2⟩

/-- A move that leaves the channels' histories: their logs grew, every fill mark below its log's next id. -/
theorem chanSp_keep {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} (g : GInv v r) (mk : MarksOk v r) (sp : ChanSp v.server r) (hc : r'.channels = r.channels)
    (hs : r'.spaces = r.spaces) : ChanSp v'.server r' := by
  have inv := inv_of_reachable h
  have S := chanServer_of inv (fits_next inv hn f)
  have S' := chanServer_of (inv_of_reachable (h.step ⟨c, hn⟩)) f
  intro c' hc'
  obtain ⟨c0, hc0, hid, more, hmore⟩ := (chanGrows_next hn).1 c' hc'
  have E := earlier_channel (S.good.each c0 hc0) (S'.good.each c' hc') hmore
  rw [channel_eq_of_channels hc, RStore.spacesOf_congr hs, ← hid]
  have hlog : v.server.channelLog c0.id = c0.log := by
    unfold Server.channelLog; rw [channel?_of_mem S.good hc0]; rfl
  exact (sp c0 hc0).extend (chanCur_iff c0) (chanCur_iff c') (g.chan c0 hc0).1.g (S.log hc0) (S'.log hc') E
    fun e he => hlog ▸ mk.2 c0.id e he

/-- Every M3 move keeps P outside the main history of the finer store. -/
theorem spInv_next {v v' : World} (h : Reachable v) {r : RStore} (R : RStore.Refines r v.store) (g : GInv v r)
    (mk : MarksOk v r) (sp : SpInv v r) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server) :
    SpInv v' (r.afterMain v c v') := by
  have inv := inv_of_reachable h
  have ch := chInv_of_reachable h
  have S := chanServer_of inv (fits_next inv hn f)
  have hspc := afterMain_spaces r v c v'
  have keep : (r.afterMain v c v').chats = r.chats → (r.afterMain v c v').channels = r.channels →
      SpInv v' (r.afterMain v c v') := fun h1 h2 =>
    ⟨acctSp_keep h hn f g sp.acct h1 hspc, chanSp_keep h hn f g mk sp.chan h2 hspc⟩
  by_cases hsame : (v'.store == v.store) = true
  · have e : r.afterMain v c v' = r := by unfold RStore.afterMain; rw [ite_eq_left hsame]
    exact keep (by rw [e]) (by rw [e])
  have hne := store_of_beq hsame
  cases c with
  | perform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, rfl⟩ := hn'
    cases e with
    | commit t p =>
      by_cases hg : p.guard.holds v.store.state = true
      · obtain ⟨o, cw, hp⟩ := performEffect_commit { v with effects := v.effects.eraseIdx i } t p
        obtain ⟨_, _, hsr⟩ := inv.shape
        have co := chatsOnly_commitAccount r p
        unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]
        refine ⟨?_, chanSp_keep h hn f g mk sp.chan co.1 (commitAccount_spaces r p)⟩
        rw [hp]
        exact acctSp_commit hsr (fits_next inv hn f).1 (proc_commit_planOk inv.app he) hg g.acct sp.acct
      · exact absurd (performEffect_commit_rejected { v with effects := v.effects.eraseIdx i } t p hg) hne
    | _ =>
      refine keep ?_ ?_ <;> (unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he])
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
      · obtain ⟨_, _, hsr⟩ := inv.shape
        have co := chatsOnly_commitAccount r p
        refine ⟨?_, chanSp_keep h hn f g mk sp.chan co.1 (commitAccount_spaces r p)⟩
        exact acctSp_commit hsr (fits_next inv hn f).1 (proc_commit_planOk inv.ext he) hg g.acct sp.acct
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
        refine ⟨acctSp_keep h hn f g sp.acct parts.1 (commitChannel_spaces r _ p), ?_⟩
        refine chanSp_commit S g.chan sp.chan v.store.channels (ch.plans t p (List.mem_of_getElem? he)) ?_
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
    have hst : v.store.state.isSome = true := by
      cases hs : v.store.state.isSome with
      | true => rfl
      | false => simp only [hs, Bool.false_eq_true, ↓reduceIte] at hv; subst hv; exact absurd rfl hne
    have hserver : v'.server = v.server := by
      subst hv; simp only [hst, ↓reduceIte]
      exact fold_ite_keeps (fun u : World => u.server = v.server) (fun _ _ h => h) _ _ _ rfl
    obtain ⟨_, _, hsr⟩ := inv.shape
    have hA := acctSp_resets hsr (fits_next inv hn f).1 (decide (x.2.1 < v.store.pts)) x.2.2
      (hl ▸ pageTops_nodup hnd hra listed) sp.acct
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
        ChatsOnly r m ∧ m.spaces = r.spaces := by
      have hsp := foldl_spaces _ (fun b t => spaces_resetChat b t (decide (x.2.1 < v.store.pts))) x.2.2 r
      subst hm; split
      · exact ⟨rfl, co, hsp⟩
      · exact ⟨rfl, co.trans ⟨rfl, rfl, rfl, rfl⟩, hsp⟩
    have hk : CKS m v.store.channels := cks_of_chatsOnly hmc.2.1 ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
    have fin := cks_resetChannels v.server (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) hk
    have hsp2 := resetChannels_spaces v.server (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) m
      v.store.channels
    have hfs := foldl_spaces _ (fun b t => spaces_resetChat b t (decide (x.2.1 < v.store.pts))) x.2.2 r
    refine ⟨?_, ?_⟩
    · rw [hserver]
      exact acctSp_congr (fun p => by rw [chat_eq_of_chats (fin.2.1.trans hmc.1)]) (hsp2.trans (hmc.2.2.trans hfs.symm)) hA
    rw [hserver]
    exact chanSp_resetChannels S _ (dialogsOk_of ch x.1) hk (chanG_congr g.chan hmc.2.1.1 hmc.2.1.2.2.1)
      (chanSp_congr hmc.2.1.1 hmc.2.2 sp.chan)
  | commitFirstLaunch i =>
    obtain ⟨x, hx, hyes, hno⟩ := next_commitFirstLaunch_store hn
    have hmem := List.mem_of_getElem? hx
    obtain ⟨shape, sa, hnd, hra, hrs, hext, hle, listed, hl⟩ := inv.resets.firstAnswersOk x hmem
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
    obtain ⟨_, _, hsr⟩ := inv.shape
    have hA := acctSp_resets hsr (fits_next inv hn f).1 false x.2.2 (hl ▸ pageTops_nodup hnd hra listed) sp.acct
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
    have hfs := foldl_spaces _ (fun b t => spaces_resetChat b t false) x.2.2 r
    have hsp2 := resetChannels_spaces v.server (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD [])
      { x.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r with state := some x.2.1 } v.store.channels
    refine ⟨?_, ?_⟩
    · rw [hserver]
      exact acctSp_congr (fun p => by rw [chat_eq_of_chats fin.2.1]) hsp2 hA
    rw [hserver]
    exact chanSp_resetChannels S _ (dialogsOk_of ch x.1) hk (chanG_congr g.chan co'.1 co'.2.2.1)
      (chanSp_congr co'.1 hfs sp.chan)
  | _ =>
    refine keep ?_ ?_ <;> (unfold RStore.afterMain; rw [ite_eq_right hsame])

end Proofs
