import Proofs.One.SpGhost

/-!
Every account chat's `XOk` at the stored pts, kept by every M3 move (phase C4k): `AcctX`. A commit is the chain
`acctG_commit` walks, every step a `Writes` (`XOk.writes`); the account reset and the first launch write each listed
chat in one of the four forms `xOk_reset` takes, its listed top read off G after the write; the server's growth is
`XOk.extend`.
-/

namespace Proofs

open Model SyncCore SyncCore.History SyncCore.Account

/-- Every account chat's holes before an anchor and its ghosts, outside the main history, at the stored pts `P` (a channel's key, never an account chat's, left out). -/
def AcctX (s : Server) (r : RStore) (P : Nat) : Prop :=
  ∀ p, (∀ i, p ≠ .channel i) → XOk r.spacesOf (AcctCur s p) (MadeBy s.accountLog P) (StillAt s.accountLog P) (AcctCleared s p) (r.chat p).history

theorem acctX_congr {s : Server} {r r' : RStore} {P : Nat} (hc : ∀ p, (r'.chat p).history = (r.chat p).history)
    (hs : r'.spaces = r.spaces) (x : AcctX s r P) : AcctX s r' P := fun p hnc => by
  rw [hc p, RStore.spacesOf_congr hs]; exact x p hnc

/-- A write of every chat as a batch of the log, `AcctG` before it. -/
theorem AcctX.writes {shape : Model.Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    {r r' : RStore} {F P Q : Nat} (x : AcctX s r P) (g : AcctG s r F P) (hs : r'.spaces = r.spaces) {D : List Nat}
    (W : ∀ p, Writes r.spacesOf s.accountLog (AcctCur s p) (AcctMine s p) P Q (r.chat p).history (r'.chat p).history D) :
    AcctX s r' Q := fun p hnc => by
  rw [RStore.spacesOf_congr hs]
  exact (x p hnc).writes (chatLog_account h fit p) (g p).1 (W p)

/-- The run so far keeps every chat's invariant at the run's pts. -/
theorem acctX_run {shape : Model.Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog) {r : RStore}
    {F : Nat} : ∀ (l : List (Spanned Unit)), (∀ x ∈ l, GenuineSpanned s x) → ∀ run : Run Unit,
      AcctG s (run.collected.toList.foldl RStore.applyAccountUpdate r) F run.value →
      AcctX s (run.collected.toList.foldl RStore.applyAccountUpdate r) run.value →
      AcctX s ((l.foldl Run.ptsStep run).collected.toList.foldl RStore.applyAccountUpdate r) (l.foldl Run.ptsStep run).value
  | [], _, _, _, x => x
  | y :: rest, hl, run, g, x => by
    simp only [List.foldl_cons]
    obtain ⟨e, he, hspan, hup⟩ := hl y (List.mem_cons_self ..)
    have step : AcctG s ((Run.ptsStep run y).collected.toList.foldl RStore.applyAccountUpdate r) F (Run.ptsStep run y).value ∧
        AcctX s ((Run.ptsStep run y).collected.toList.foldl RStore.applyAccountUpdate r) (Run.ptsStep run y).value := by
      unfold Run.ptsStep
      rw [hspan, hup]
      match hcl : classify run.value run.afterHole ⟨e.pts, e.ptsCount⟩ with
      | .alreadyApplied =>
        simp only [keptWhenApplied, update_not_webPage, Bool.false_eq_true, ↓reduceIte, Array.append_empty]
        exact ⟨g, x⟩
      | .apply =>
        have happly := classify_apply_spec hcl
        simp only [Run.applySpan, Option.toArray_some, Array.toList_append, List.foldl_append, List.foldl_cons,
          List.foldl_nil]
        generalize run.collected.toList.foldl RStore.applyAccountUpdate r = r0 at g x
        exact ⟨acctG_entry h fit g he happly, x.writes h fit g (applyAccountUpdate_spaces r0 _)
          (acct_entry_writes h fit r0 he happly)⟩
      | .gap => exact ⟨g, x⟩
    exact acctX_run h fit rest (fun z hz => hl z (List.mem_cons_of_mem _ hz)) _ step.1 step.2

/-- An account plan's commit, its guard holding: every chat's invariant at the pts it leaves. -/
theorem acctX_commit {shape : Model.Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    {store : Store} {limits : Limits} {p : WritePlan Unit} (hp : PlanOk s limits p)
    (hh : p.guard.holds store.state = true) {r : RStore} {F : Nat} (g : AcctG s r F store.pts)
    (x : AcctX s r store.pts) : AcctX s (r.commitAccount p) (store.apply p).pts := by
  have hsp := commitAccount_spaces r p
  rcases hp with ⟨st, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hpl, ha⟩
  · have hshape := ptsRun_shape (st := st) hg
    have hplanEq : batchPlan st gs src =
        { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
          merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected, updatesDate := none,
          state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
      unfold batchPlan; rw [sequence_genuine hg]
    cases hadv : (ptsRun st gs).advanced
    · have hcol := hshape.2 hadv
      rw [apply_same (by rw [hplanEq]) (by rw [hplanEq, hcol]) (by rw [hplanEq, hadv]; rfl)]
      refine acctX_congr (fun q => ?_) hsp x
      rw [hplanEq, hcol, hadv]; rfl
    · have hst : store.state = some st := by
        rw [hplanEq, hadv] at hh; simpa [StateGuard.holds] using hh
      have hpts : (store.apply (batchPlan st gs src)).pts = (ptsRun st gs).value := by
        unfold Store.pts; rw [apply_state, hplanEq, hadv]; rfl
      rw [hpts]
      have g0 : AcctG s r F st.pts := by rw [← pts_of_state hst]; exact g
      have x0 : AcctX s r st.pts := by rw [← pts_of_state hst]; exact x
      have hrun := acctX_run h fit (r := r) (ptsSpans gs) (ptsSpans_genuine hg) (Run.start st.pts st.date) g0 x0
      refine acctX_congr (fun q => ?_) ?_ hrun
      · rw [hplanEq]
        unfold RStore.commitAccount
        simp only [← Array.foldl_toList]
        split <;> rfl
      · rw [hsp]
        exact (foldl_spaces _ (fun b u => applyAccountUpdate_spaces b u) _ r).symm
  · have hq : ∃ q, differencePlan basis a = some q ∧ p.messages = q.messages ∧ p.updates = q.updates ∧
        (∀ st', q.state = some st' → (store.apply p).pts = st'.pts) ∧ q.guard = p.guard := by
      rcases hpl with hpl | hpl
      · exact ⟨p, hpl, rfl, rfl, fun st' hs => by unfold Store.pts; rw [apply_state, hs]; rfl, rfl⟩
      · obtain ⟨q, hq, rfl⟩ := extensionDifferencePlan_eq hpl
        refine ⟨q, hq, rfl, rfl, fun st' hs => ?_, rfl⟩
        rw [(apply_redate store q basis.date basis.seq).2.1]
        unfold Store.pts; rw [apply_state, hs]; rfl
    obtain ⟨q, hq, hqm, hqu, hqp, hqg⟩ := hq
    have hst : store.state = some basis := by
      rw [← hqg, differencePlan_guard hq] at hh; simpa [StateGuard.holds] using hh
    have hcong : ∀ c, ((r.commitAccount p).chat c).history = ((r.commitAccount q).chat c).history := by
      intro c
      unfold RStore.commitAccount
      rw [hqm, hqu]
      cases p.state <;> cases q.state <;> rfl
    have hsp' : (r.commitAccount p).spaces = (r.commitAccount q).spaces := by
      rw [hsp, commitAccount_spaces]
    rw [pts_of_state hst] at g x
    rcases ha with (⟨e, rfl⟩ | ⟨_, rfl⟩) | ⟨shape0, s₀, hr0, hext, hans⟩
    · simp [differencePlan] at hq
    · simp [differencePlan] at hq
    · have hans := difference_limit_free hans hq
      by_cases hle : basis.pts ≤ s₀.pts
      · obtain ⟨st', hs, W⟩ := acct_difference_writes hr0 h hext fit r hle hans hq
        rw [hqp st' hs]
        exact acctX_congr hcong hsp' (x.writes h fit g (commitAccount_spaces r q) W)
      · have ha : a = .differenceEmpty s₀.date s₀.seq () := by
          unfold Server.difference at hans
          rw [ite_true_of (by omega)] at hans
          simp [WireAnswer.toAnswer] at hans; exact hans.symm
        subst ha
        simp only [differencePlan, Option.some.injEq] at hq
        subst hq
        rw [hqp _ rfl]
        exact acctX_congr hcong hsp' x

/-- A chat without server ids that stores nothing keeps `XOk` at any pts. -/
theorem xOk_empty {m : Nat → List Space} {cur mk un cl : Nat → Prop} {h : HStore} (hc : ∀ i, ¬ cur i)
    (hs : h.stored = []) : XOk m cur mk un cl h :=
  ⟨fun _ _ _ i hi => absurd hi (hc i), fun i hi => by rw [hs] at hi; cases hi⟩

/-- The account reset's write of every chat of its page, at the pts it leaves, G after it read for the listed tops. -/
theorem acctX_resets {shape : Model.Shape} {sa s : Server} (hnd : shape.chats.Nodup) (ha : ServerReachable shape sa)
    (h : ServerReachable shape s) (fit : LogFits s.accountLog) (past : Bool) (listed : Peer → Bool) {r : RStore}
    {F P : Nat} (sp : AcctSp s r)
    (g' : AcctG s ((pageTops sa listed).foldl (fun r t => r.resetChat t past) r) F P) :
    AcctX s ((pageTops sa listed).foldl (fun r t => r.resetChat t past) r) P := by
  intro p _
  have gs := good_of_reachable h
  have ga := good_of_reachable ha
  have L := chatLog_account h fit p
  have hsp : ((pageTops sa listed).foldl (fun r t => r.resetChat t past) r).spaces = r.spaces :=
    foldl_spaces _ (fun b t => spaces_resetChat b t past) _ r
  have g1 := (g' p).1
  rw [RStore.spacesOf_congr hsp]
  rcases resets_history past p _ r (pageTops_nodup hnd ha listed) with ⟨t, _, hp, hh⟩ | ⟨hno, hh⟩
  · rw [hh] at g1 ⊢
    obtain ⟨X, hX, hforms⟩ := accountReset_forms r.spacesOf (r.chat p) t past
    rw [hX] at g1 ⊢
    have hreal : ∀ i, AcctCur s p i ∨ i ∈ X.stored → 1 ≤ i ∧ i ≤ topId := by
      rintro i (hc | hi)
      · exact L.real i (L.curMade i hc).2
      · exact L.real i (g1.known i (by rw [raised_stored]; exact hi)).2
    refine xOk_reset r.spacesShape (sp p).2 hreal ?_
    rcases hforms with e | ⟨top, e⟩ | e | e
    · exact .inl e
    · refine .inr (.inl ⟨top, e, fun hu => ?_⟩)
      have htop : top ∈ X.raised.stored := by
        rw [raised_stored, e]; exact ((accountReset_some _ _ (listMax_single top)).1 top).mpr ⟨.inr rfl, Nat.le_refl _⟩
      rcases g1.ghost top htop hu with h' | h' | h' | h'
      · exact .inl (by rwa [raised_unverified] at h')
      · exact .inr (.inl h')
      · exact .inr (.inr h')
      · exfalso
        have hr := hreal top (.inr (by rwa [raised_stored] at htop))
        rw [HStore.hole, raised_holes, ← HStore.hole, e] at h'
        exact accountReset_top_not_hole _ _ hr.2 h'
    · exact .inr (.inr (.inl e))
    · exact .inr (.inr (.inr e))
  · rw [hh] at g1 ⊢
    have hout : ∀ c ∈ shape.accountChats, c.toPeerId ≠ p := by
      intro c hc e
      rw [← ga.peers] at hc
      obtain ⟨st, hst, rfl⟩ := List.mem_map.mp hc
      exact hno _ (List.mem_map_of_mem hst) e
    refine xOk_empty (fun i ⟨st, hst, hp, _⟩ => hout _ (by rw [← gs.peers]; exact List.mem_map_of_mem hst) hp) ?_
    refine List.eq_nil_iff_forall_not_mem.mpr fun i hi => ?_
    obtain ⟨⟨c, hc, hp⟩, _⟩ := g1.known i hi
    obtain ⟨e, he, _, m, hev, hch⟩ := creation_entry hc
    exact hout c (hch ▸ logPeers_of_reachable h e he m hev) hp

/-- A move that leaves the account's histories and pts: the log grew. -/
theorem acctX_keep {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} (x : AcctX v.server r v.store.pts) (hc : r'.chats = r.chats) (hs : r'.spaces = r.spaces)
    (hp : v'.store.pts = v.store.pts) : AcctX v'.server r' v'.store.pts := by
  have inv := inv_of_reachable h
  have inv' := inv_of_reachable (h.step ⟨c, hn⟩)
  obtain ⟨_, _, hsr⟩ := inv.shape
  obtain ⟨_, _, hsr'⟩ := inv'.shape
  obtain ⟨more, hmore⟩ := extends_next inv hn
  have hmap := clearMap_next hn
  intro p hnc
  rw [chat_eq_of_chats hc, RStore.spacesOf_congr hs, hp]
  have L₀ := chatLog_account hsr (fits_next inv hn f).1 p
  have L := chatLog_account hsr' f.1 p
  have E := earlier_account hsr hsr' hmore p
  exact (x p hnc).extend L₀ L E inv.store.ptsLe fun _ hi => hmap.cleared hi

/-- Every M3 move keeps every account chat's `XOk` at the stored pts. -/
theorem acctX_next {v v' : World} (h : Reachable v) {r : RStore} (R : RStore.Refines r v.store) (g : GInv v r)
    (sp : SpInv v r) (x : AcctX v.server r v.store.pts) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server) :
    AcctX v'.server (r.afterMain v c v') v'.store.pts := by
  have inv := inv_of_reachable h
  have R' := refines_next inv R hn
  have g' := gInv_next h R g hn f
  have hspc := afterMain_spaces r v c v'
  have keep : (r.afterMain v c v').chats = r.chats → (r.afterMain v c v').state = r.state →
      AcctX v'.server (r.afterMain v c v') v'.store.pts := fun h1 h4 =>
    acctX_keep h hn f x h1 hspc (by unfold Store.pts; rw [← R'.state, h4, R.state])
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
        have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [ite_eq_left hg]
        unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]
        rw [hp]
        show AcctX v.server _ (v.store.commit p).store.pts
        rw [hc]
        exact acctX_commit hsr (fits_next inv hn f).1 (proc_commit_planOk inv.app he) hg g.acct x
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
        have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [ite_eq_left hg]
        show AcctX v.server _ (v.store.commit p).store.pts
        rw [hc]
        exact acctX_commit hsr (fits_next inv hn f).1 (proc_commit_planOk inv.ext he) hg g.acct x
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
        exact acctX_keep h hn f x parts.1 (commitChannel_spaces r _ p) rfl
      · exfalso; apply hne
        show ({ v.store with channels := (v.store.channels.commit p).1 } : Store) = v.store
        unfold ChannelStore.commit; rw [ite_eq_right hg]
    | resetsSettled => exact absurd (by show (World.feed _ _).store = _; rw [feed_store]) hne
    | _ => exact absurd rfl hne
  | commitAccountReset i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨y, hy, hv⟩ := hn'
    have hmem := List.mem_of_getElem? hy
    obtain ⟨shape, sa, hnd, hra, hrs, hext, hle, listed, hl⟩ := inv.resets.answersOk y hmem
    have hst : v.store.state.isSome = true := by
      cases hs : v.store.state.isSome with
      | true => rfl
      | false => simp only [hs, Bool.false_eq_true, ↓reduceIte] at hv; subst hv; exact absurd rfl hne
    have hserver : v'.server = v.server := by
      subst hv; simp only [hst, ↓reduceIte]
      exact fold_ite_keeps (fun u : World => u.server = v.server) (fun _ _ h => h) _ _ _ rfl
    obtain ⟨_, _, hsr⟩ := inv.shape
    have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t (decide (y.2.1 < v.store.pts)))
      (fun r t => chatsOnly_resetChat r t _) y.2.2 r
    have hw : r.afterMain v (.commitAccountReset i) v' =
        r.accountReset v y (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD []) := by
      unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [hy]
    rw [hw] at g' ⊢
    unfold RStore.accountReset at g' ⊢
    dsimp only at g' ⊢
    generalize hm : (if decide (y.2.1 < v.store.pts) = true then
      y.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (y.2.1 < v.store.pts))) r else _ : RStore) = m at g' ⊢
    have hmc : m.chats = (y.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (y.2.1 < v.store.pts))) r).chats ∧
        ChatsOnly r m := by
      subst hm; split
      · exact ⟨rfl, co⟩
      · exact ⟨rfl, co.trans ⟨rfl, rfl, rfl, rfl⟩⟩
    have hk : CKS m v.store.channels := cks_of_chatsOnly hmc.2 ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
    have fin := cks_resetChannels v.server (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD []) hk
    have hsp2 := resetChannels_spaces v.server (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD []) m
      v.store.channels
    have hfs := foldl_spaces _ (fun b t => spaces_resetChat b t (decide (y.2.1 < v.store.pts))) y.2.2 r
    have hms : m.spaces = r.spaces := by
      subst hm; split
      · exact hfs
      · exact hfs
    have hch : ∀ p, ((m.resetChannels v.store.channels v.server
        (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD [])).chat p).history =
        ((y.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (y.2.1 < v.store.pts))) r).chat p).history :=
      fun p => by rw [chat_eq_of_chats (fin.2.1.trans hmc.1)]
    have gA0 := g'.acct
    rw [hserver] at gA0 ⊢
    have gA := acctG_congr (fun p => (hch p).symm) gA0
    rw [hl] at gA
    have hA := acctX_resets hnd hra hrs (fits_next inv hn f).1 _ listed sp.acct gA
    rw [← hl] at hA
    exact acctX_congr hch (hsp2.trans (hms.trans hfs.symm)) hA
  | commitFirstLaunch i =>
    obtain ⟨y, hy, hyes, hno⟩ := next_commitFirstLaunch_store hn
    have hmem := List.mem_of_getElem? hy
    obtain ⟨shape, sa, hnd, hra, hrs, hext, hle, listed, hl⟩ := inv.resets.firstAnswersOk y hmem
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
    have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t false) (fun r t => chatsOnly_resetChat r t _) y.2.2 r
    have hw : r.afterMain v (.commitFirstLaunch i) v' =
        r.firstLaunch v y (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD []) := by
      unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [hy]
    rw [hw] at g' ⊢
    unfold RStore.firstLaunch at g' ⊢
    dsimp only at g' ⊢
    have co' : ChatsOnly r { y.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r with state := some y.2.1 } :=
      co.trans ⟨rfl, rfl, rfl, rfl⟩
    have hk := cks_of_chatsOnly co' ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
    have fin := cks_resetChannels v.server (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD []) hk
    have hsp2 := resetChannels_spaces v.server (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD [])
      { y.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r with state := some y.2.1 } v.store.channels
    generalize hM : ({ y.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r with state := some y.2.1 } : RStore) = M
      at g' ⊢ hk fin hsp2
    have hch : ∀ p, ((M.resetChannels v.store.channels v.server
        (((v.chan.resetDialogs.find? (·.1 == y.1)).map (·.2)).getD [])).chat p).history =
        ((y.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r).chat p).history :=
      fun p => by rw [chat_eq_of_chats fin.2.1, ← hM]; rfl
    have gA0 := g'.acct
    rw [hserver] at gA0 ⊢
    have gA := acctG_congr (fun p => (hch p).symm) gA0
    rw [hl] at gA
    have hA := acctX_resets hnd hra hrs (fits_next inv hn f).1 false listed sp.acct gA
    rw [← hl] at hA
    exact acctX_congr hch (hsp2.trans (by rw [← hM])) hA
  | _ =>
    refine keep ?_ ?_ <;> (unfold RStore.afterMain; rw [ite_eq_right hsame])

end Proofs
