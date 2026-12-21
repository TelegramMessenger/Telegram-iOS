import Proofs.One.SpGhostHist
import Proofs.One.SpAgrees
import Proofs.One.HistReval
import Proofs.History.Exact

/-!
Exactness per validated view in the one world (phase C4k): every account chat's `XOk` holds in every reachable one world
(`sw_acctX_always`, kept by M3's moves, `acctX_next`, and history's, `acctX_hs`), and at a synced world revalidated
history is exact in every space the app revalidates (`exactIn_sw`), as `exactIn_of` has it of the standalone world: an
unstored server id of a space outside its holes lies above what the space proves (P, `SpInv`), so above the anchor,
where G's `anchored` has it stored, or, without an anchor, under a hole (`XOk.conf`; a channel without an anchor has
nothing made, `ChanOk.root`); a stored id the server lacks is unverified, a history-clear top, under a main hole, or, on
an account chat, under a hole of every other space it lies in (`XOk.ghost`; a channel's is unverified, `ChanOk.marked`).
So `sw_exact_in_reachable_left` and, with no channel left, `sw_exact_in_reachable`.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- The first world: no server message, nothing stored. -/
theorem acctX_base {v : World} (hm : ∀ st ∈ v.server.chats, st.messages = []) :
    AcctX v.server (RStore.ofStore v.store) v.store.pts := fun p _ =>
  xOk_empty (fun i hi => by
      have h := (acctCur_iff _ _ _).mp hi
      simp only [acctIds, List.mem_flatMap, List.mem_filter, List.mem_map] at h
      obtain ⟨st, ⟨hst, _⟩, m, hmm, _⟩ := h
      rw [hm st hst] at hmm; cases hmm)
    (by simp [RStore.chat, RStore.ofStore])

/-- Every account chat's holes before an anchor and its ghosts outside the main history, in every reachable one world
whose server's ids lie within the holes' range. -/
theorem sw_acctX_always {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    AcctX w.main.server w.rstore w.main.store.pts := by
  have base : ∀ shape : Model.Shape, ∀ baseDate : Nat, ∀ st ∈ (Server.make shape baseDate).chats, st.messages = [] := by
    intro shape baseDate c hc; obtain ⟨_, _, rfl⟩ := List.mem_map.mp hc; rfl
  induction h with
  | initial shape baseDate => exact acctX_base (base shape baseDate)
  | fresh shape baseDate => exact acctX_base (base shape baseDate)
  | @step w0 w1 hr s ih =>
    have hmr := sw_main_reachable hr
    have R := sw_refines_always hr
    rcases sw_one_moves s with ⟨c, hn, hrs, _⟩ | ⟨hm, hrs, _⟩ | ⟨⟨d, hd⟩, hm⟩
    · have f0 := fits_next (inv_of_reachable hmr) hn f
      obtain ⟨g, _, _, _⟩ := sw_oneInv_always hr f0
      rw [hrs]
      exact acctX_next hmr R g (sw_spInv_always hr f0) (ih f0) hn f
    · rw [hm, hrs]; exact ih (hm ▸ f)
    · have f0 : Fits w0.main.server := by rw [← hm]; exact f
      obtain ⟨g, H, K, M⟩ := sw_oneInv_always hr f0
      simp only [SyncWorld.next] at hd
      obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hd
      rw [← hm]
      exact acctX_hs hmr f0 g H M K (ih f0) hx

/-- What each projected chat of a synced world gives (`chatTerm`), with P outside its main history and, on an account
chat, `XOk`, on a channel, nothing made without an anchor. -/
theorem chatTermX {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) (R : r.Refines v.store) (sp : SpInv v r) (xa : AcctX v.server r v.store.pts) (hS : Synced v)
    (hC : ∀ c ∈ v.server.channels, ChannelSynced v c.id)
    {c : OneChat} (hc : c ∈ oneChats r v.server) (hlive : leftKey v.chan.left c.chat.peer = false) :
    ∃ log cur mine cl P conf, ChatCtx v o r c log cur mine cl P conf ∧ (∀ e ∈ log, e.pts ≤ P) ∧
      (∀ i, cl i → i ∈ c.cleared) ∧ SpOk r.spacesOf c.chat.server c.history ∧
      (conf = true → XOk r.spacesOf cur (MadeBy log P) (StillAt log P) cl c.history) ∧
      (conf = false → c.history.synced = none → ∀ i, cur i → ¬ MadeBy log P i) := by
  have inv := inv_of_reachable hv
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, hch, hlk, rfl⟩
  · have x := chatCtx_account hv f g H hp
    have hS' : ∀ i, i ∈ (accountChat r v.server p).chat.server ↔ i ∈ acctIds v.server p.toPeerId := fun i =>
      (x.srv i).trans (acctCur_iff _ _ _)
    refine ⟨_, _, _, _, _, _, x, fun e he => ?_, fun i ⟨st, hst, hpe, hi⟩ => ?_,
      (sp.acct p.toPeerId).1.ofMem fun i => (hS' i).symm, fun _ => xa p.toPeerId (account_notChannel hp),
      fun h => Bool.noConfusion h⟩
    · have hpts : v.store.pts = v.server.pts := by unfold Store.pts; rw [hS.1]; rfl
      rw [hpts]; exact ((log_chain hsr).bounds.2 e he).2
    · have gs := good_of_reachable hsr
      have hsh := reach_shape hsr
      have hndp : (v.server.chats.map (·.peer)).Nodup := by rw [gs.peers]; exact Shape.accountChats_nodup hnd
      have hstp : st.peer ∈ v.server.shape.accountChats := by rw [hsh, ← gs.peers]; exact List.mem_map_of_mem hst
      have he := toPeerId_inj (shape_chat_not_self hstp) (shape_chat_not_self hp) hpe
      simp only [accountChat]
      rw [← he, chat?_of_mem gs.noChannels hndp hst]
      exact hi
  · rw [reach_shape hsr, ← reach_ids hsr] at hch
    obtain ⟨cs, hcs, rfl⟩ := List.mem_map.mp hch
    have S := chanServer_of inv f
    have x := chatCtx_channel hv f g H hcs
    have hS' : ∀ i, i ∈ (channelChat r v.server cs.id).chat.server ↔ i ∈ chanIds cs := fun i =>
      (x.srv i).trans (chanCur_iff _ _)
    refine ⟨_, _, _, _, _, _, x, fun e he => ?_, fun _ h => h.elim,
      (sp.chan cs hcs).ofMem fun i => (hS' i).symm, fun h => Bool.noConfusion h, fun _ => (g.chan cs hcs).1.root⟩
    have hst := (hC cs hcs (not_left_of_leftKey hlive)).1
    have hP : storedPts r cs.id = cs.pts := by
      unfold storedPts
      rw [R.channelStates, hst]
      simp [Server.channelPts?, channel?_of_mem S.good hcs]
    rw [hP]
    exact ((S.good.each cs hcs).chain.bounds.2 e he).2

/-- At a reachable one world whose account and channels are synced, revalidated history is exact in every space the app
revalidates (the one world's `exactIn_of`): every validated view of a live chat stores exactly its server's ids of that
space, but its history-clear tops. -/
theorem exactIn_sw {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) (hS : Synced w.main)
    (hC : ∀ c ∈ w.main.server.channels, ChannelSynced w.main c.id) (hR : RevalidatedK (projL w)) :
    HistoryExactIn (projL w) := by
  obtain ⟨g, H, -, -⟩ := sw_oneInv_always h f
  have hv := sw_main_reachable h
  have Rf := sw_refines_always h
  rintro ⟨k, sp⟩ hvw ch hck
  obtain ⟨hview, -, -⟩ := mem_validatedViewsK.mp hvw
  obtain ⟨c, hc, hl, rfl⟩ := projLive_known (o := w.hist) (r := w.rstore) (server := w.main.server)
    (left := w.main.chan.left) (k := k) (by unfold projL at hck; rw [hck]; rfl)
  have hch : ch = c.chat := by
    have := projLive_chat? (o := w.hist) hc hl; unfold projL at hck; rw [hck] at this; exact Option.some.inj this
  subst hch
  obtain ⟨log, cur, mine, cl, P, conf, X, hb, hcl, sp0, xo, root⟩ :=
    chatTermX hv f g H Rf (sw_spInv_always h f) (sw_acctX_always h f) hS hC hc hl
  have hst : (projL w).store c.chat.peer = c.history := by
    unfold projL; rw [projLive_store]; exact project_store hc
  have hm : (projL w).spacesOf = w.rstore.spacesOf := rfl
  have hholes : c.history.holesIn sp = [] := by
    have := List.all_eq_true.mp hR.1 (c.chat.peer, sp) hview
    simp only [hck, Option.isNone_some, Bool.false_or, List.isEmpty_iff] at this
    rw [hst] at this; exact this
  have nohole : ∀ i, ¬ c.history.holeIn sp i := fun i ⟨x, hx, _⟩ => by rw [hholes] at hx; cases hx
  have mainHole : sp = Space.main → ∀ i, ¬ c.history.hole i := fun hm0 i ⟨x, hx, _⟩ => by
    rw [← holesIn_main, ← hm0, hholes] at hx; cases hx
  have made : ∀ i, Made log i → MadeBy log P i := fun i ⟨e, he, hcr⟩ => ⟨e, he, hb e he, hcr⟩
  have still : ∀ i, StillAt log P i := fun i e he hlt => absurd (hb e he) (Nat.not_le.mpr hlt)
  have real : ∀ i ∈ c.history.stored, 1 ≤ i ∧ i ≤ topId := fun i hi => X.L.real i (X.g.known i hi).2
  have hval := hR.2 (c.chat.peer, sp) hvw
  rw [hst, hm] at hval
  have hunv : ∀ i ∈ c.history.stored, sp ∈ w.rstore.spacesOf i → i ∉ c.history.unverified := fun i hs hspi hu => by
    have hin : i ∈ c.history.toValidateIn w.rstore.spacesOf sp := by
      simp only [HStore.toValidateIn, List.mem_filter, Bool.and_eq_true, List.contains_iff_mem, decide_eq_true_eq,
        Bool.not_eq_true']
      refine ⟨hs, ⟨⟨⟨⟨hu, hspi⟩, ?_⟩, (real i hs).1⟩, (real i hs).2⟩⟩
      cases hh : c.history.inHoleIn sp i
      · rfl
      · exact absurd ((inHoleIn_iff _ _ _).mp hh) (nohole i)
    rw [hval] at hin; cases hin
  have toCl : ∀ i ∈ c.history.stored, i ∉ c.chat.server → cl i → (c.chat.peer, i) ∈ (projL w).cleared :=
    fun i hi hsrv hcl' =>
      project_cleared_of (o := w.hist) hc (hcl i hcl') (by have := (real i hi).1; omega) (real i hi).2
        (by rw [X.next]; exact lt_nextIdOf (X.g.known i hi).2) hsrv
  show ExactIn (projL w) c.chat sp
  unfold ExactIn
  rw [hst, hm]
  refine ⟨hholes, hunv, fun i hi hspi => Classical.byContradiction fun hns => ?_, fun i hs hspi => ?_⟩
  · have hcur := (X.srv i).mp hi
    have hmk := made i (X.L.curMade i hcur).2
    by_cases hm0 : sp = Space.main
    · rcases X.g.made i hcur hmk with h1 | h1
      · exact hns h1
      · exact mainHole hm0 i h1
    cases hsy : c.history.synced with
    | none =>
      cases conf with
      | true => exact nohole i ((xo rfl).conf hsy sp hm0 i hcur hmk hspi hns)
      | false => exact root rfl hsy i hcur hmk
    | some a =>
      have hlt := sp0.p sp hm0 i hi hspi hns (nohole i)
      have hanc : c.history.anchor ≤ c.history.provenIn w.rstore.spacesOf sp := by
        unfold HStore.provenIn; omega
      have ha' : c.history.anchor = a := by simp [HStore.anchor, hsy]
      exact hns (X.g.anchored a hsy i hcur (by omega) hmk)
  · by_cases hsrv : i ∈ c.chat.server
    · exact Or.inl hsrv
    have hnc : ¬ cur i := fun h' => hsrv ((X.srv i).mpr h')
    by_cases hcli : cl i
    · exact Or.inr (toCl i hs hsrv hcli)
    exfalso
    rcases X.g.ghost i hs (still i) with h1 | h1 | h1 | h1
    · exact hunv i hs hspi h1
    · exact hnc h1
    · exact hcli h1
    · by_cases hm0 : sp = Space.main
      · exact mainHole hm0 i h1
      cases conf with
      | true => exact nohole i ((xo rfl).ghost i hs (still i) hnc (hunv i hs hspi) hcli sp hm0 hspi)
      | false =>
        rcases (X.chan rfl).2 i hs (still i) with h2 | h2
        · exact hnc h2
        · exact hunv i hs hspi h2

/-- Exactness per validated view in the one world (phase C4k), a left channel's views excused: from every reachable one
world whose server's ids lie within the holes' range, quiescent moves reach one whose M3 world is synced and terminal,
nothing held or kept, every domain synced, no viewed space of history's live projection with a hole, and every view of
a live chat in a space the app revalidates storing exactly the server's ids of that space: no hole in it, no unverified
id of it, every server id of it stored, and every stored id of it the server's or a history-clear top. -/
theorem sw_exact_in_reachable_left {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced ∧
      HistorySynced.bK (projLive w'.hist w'.rstore w'.main.server w'.main.chan.left) = true ∧
      HistoryExactIn (projLive w'.hist w'.rstore w'.main.server w'.main.chan.left) := by
  obtain ⟨w', r, hS, hC, hv, hk, ht, hd, hR⟩ := sw_revalidated_reachable_left h f
  exact ⟨w', r, hS, hC, hv, hk, ht, hd, hR.1, exactIn_sw (r.reachable h) ((run_keeps r).2 f) hS hC hR⟩

/-- Exactness per validated view in the one world (phase C4k): from every reachable one world with no channel left whose
server's ids lie within the holes' range, quiescent moves reach one where, beside `sw_synced_reachable`'s conclusion,
every view of a known chat in a space the app revalidates stores exactly the server's ids of that space. -/
theorem sw_exact_in_reachable {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) (hl : w.main.chan.left = []) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced ∧
      HistorySynced.b ((w'.hist.at w'.rstore).project (oneChats w'.rstore w'.main.server)) = true ∧
      HistoryExactIn ((w'.hist.at w'.rstore).project (oneChats w'.rstore w'.main.server)) := by
  obtain ⟨w', r, hS, hC, hv, hk, ht, hd, hsyn, hex⟩ := sw_exact_in_reachable_left h f
  have hl' : w'.main.chan.left = [] := (run_keeps r).1.trans hl
  rw [hl', projLive_nil] at hsyn hex
  obtain ⟨-, -, -, M⟩ := sw_oneInv_always (r.reachable h) ((run_keeps r).2 f)
  refine ⟨w', r, hS, hC, hv, hk, ht, hd, synced_of_bK (fun x hx => ?_) hsyn, hex⟩
  obtain ⟨⟨c, hc, he⟩, -⟩ := M.view x hx
  rw [← he, project_chat? hc]; rfl

end Proofs
