import Proofs.One.HistRetag

/-!
What the app heard deleted across the M3 world's moves (phase C4b.3b-2): the server's moves, the account's and the
channels' commits, the resets, the kill. An account chat stays without unverified ids; a page asked since its chat's
last gap names no stored ghost the app heard deleted; a channel's id heard deleted stays deleted on the server, and out
of its store while a page asked since the channel's last gap names it, unless something above the stored pts touches it.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-! ### The server's log grows -/

/-- A ghost of the grown log was one of the log before: what the server has now it had, and nothing touches it. -/
theorem Ghost.back {log₀ log more : List LogEntry} {cur₀ cur mine₀ mine cl₀ cl : Nat → Prop} {P R : Nat} {h : HStore}
    {i : Nat} (L₀ : ChatLog log₀ cur₀ mine₀) (L : ChatLog log cur mine) (E : EarlierLog log₀ log more mine₀ mine R)
    (hP : P ≤ R) (hcl : ∀ j, cl₀ j → cl j) (g : Ghost log cur cl P h i) : Ghost log₀ cur₀ cl₀ P h i := by
  obtain ⟨hc, hs, hu, hn⟩ := g
  refine ⟨fun hc₀ => hc (E.cur_now L₀ L hc₀ (hs.mono hP)), fun e he hlt => hs e (E.eq ▸ List.mem_append_left _ he) hlt,
    hu, fun h₀ => hn (hcl i h₀)⟩

theorem StillAt.back {log₀ log more : List LogEntry} {P i : Nat} (hl : log = log₀ ++ more) (hs : StillAt log P i) :
    StillAt log₀ P i :=
  fun e he hlt => hs e (hl ▸ List.mem_append_left _ he) hlt

/-- A move that leaves the finer store's histories, states and pts, the records it keeps since a gap among the old,
nothing heard that was not. -/
theorem heardOk_keep {v v' : World} (h : Reachable v) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server)
    {r r' : RStore} {o o' : OneHistory} (H : HeardOk v o r) (hc : r'.chats = r.chats) (hch : r'.channels = r.channels)
    (hs : r'.channelStates = r.channelStates) (hp : v'.store.pts = v.store.pts)
    (ha : ∀ a ∈ o'.world.answered, a.gaps = 1 → a ∈ o.world.answered) (hh : ∀ x ∈ o'.heard, x ∈ o.heard) :
    HeardOk v' o' r' := by
  have inv := inv_of_reachable h
  have inv' := inv_of_reachable (h.step ⟨c, hn⟩)
  obtain ⟨_, _, hsr⟩ := inv.shape
  obtain ⟨_, _, hsr'⟩ := inv'.shape
  have hsh := shape_next h hn
  refine ⟨fun p hp' => ?_, fun a h' hg p hp' hk i hi hhd hst hgh => ?_, fun c' hc' i hhd => ?_, fun p hp' i hhd => ?_⟩
  · rw [chat_eq_of_chats hc]; exact H.acct p (hsh ▸ hp')
  · rw [chat_eq_of_chats hc] at hst hgh
    rw [hsh] at hp'
    obtain ⟨more, hmore⟩ := extends_next inv hn
    have g0 := Ghost.back (chatLog_account hsr (fits_next inv hn f).1 _) (chatLog_account hsr' f.1 _)
      (earlier_account hsr hsr' hmore _) inv.store.ptsLe (fun _ hj => hj) (hp ▸ hgh)
    exact H.recs a (ha a h' hg) hg p hp' hk i hi (hh _ hhd) hst g0
  · obtain ⟨c0, hc0, hid, more, hmore⟩ := (chanGrows_next hn).1 c' hc'
    have hhd' : OneHistory.Heard o (.channel ⟨c0.id⟩) i := by rw [hid]; exact hh _ hhd
    obtain ⟨⟨e, he, hd⟩, hrec⟩ := H.chan c0 hc0 i hhd'
    refine ⟨⟨e, hmore ▸ List.mem_append_left _ he, hd⟩, fun a h' hg hk hsel hst hsa => ?_⟩
    rw [← hid] at hk hst hsa
    rw [channel_eq_of_channels hch] at hst
    have hP : storedPts r' c0.id = storedPts r c0.id := by unfold storedPts; rw [hs]
    rw [hP] at hsa
    exact hrec a (ha a h' hg) hg hk hsel hst (StillAt.back hmore hsa)
  · obtain ⟨more, hmore⟩ := extends_next inv hn
    obtain ⟨e, he, hce⟩ := H.made p (hsh ▸ hp') i (hh _ hhd)
    exact ⟨e, by rw [hmore]; exact List.mem_append_left _ he, hce⟩

/-! ### The account's commits -/

/-- What an account write hears deleted, its log made: a deletion touches only an id it made. -/
theorem acctMoves_made {s : Server} {r r' : RStore} {P Q : Nat} {D : List Nat} (gl : GoodLog s)
    (M : AcctMoves s r r' P Q D) : ∀ i ∈ D, Made s.accountLog i := fun i hi => by
  obtain ⟨e, he, _, hd⟩ := ((M (.user ⟨0⟩)).2.gone i hi).1
  obtain ⟨c, hc, hcr, _⟩ := gl.created e he i (deletes_touches hd)
  exact ⟨c, hc, hcr⟩

theorem hearAccount_cases {o : OneHistory} {s : Server} {D : List Nat} {k i : Nat}
    (h : (k, i) ∈ (o.hearAccount s D).heard) :
    (k, i) ∈ o.heard ∨ (i ∈ D ∧ ∃ p ∈ s.shape.accountChats, k = histKey p.toPeerId) := by
  rcases List.mem_append.mp h with h | h
  · exact .inl h
  · obtain ⟨p, hp, hm⟩ := List.mem_flatMap.mp h
    obtain ⟨j, hj, he⟩ := List.mem_map.mp hm
    simp only [Prod.mk.injEq] at he
    obtain ⟨rfl, rfl⟩ := he
    exact .inr ⟨hj, p, hp, rfl⟩

/-- A write of the account's chats from the stored pts to `v'`'s, the server unchanged, that hears what it deletes. -/
theorem heardOk_acctWrite {v v' : World} {r r' : RStore} {o o' : OneHistory} {D : List Nat} (H : HeardOk v o r)
    (hsv : v'.server = v.server) (M : AcctMoves v.server r r' v.store.pts v'.store.pts D)
    (hch : r'.channels = r.channels) (hst : r'.channelStates = r.channelStates)
    (ha : ∀ a ∈ o'.world.answered, a.gaps = 1 → a ∈ o.world.answered)
    (hh : ∀ k i, (k, i) ∈ o'.heard → (k, i) ∈ o.heard ∨ (i ∈ D ∧ ∃ p ∈ v.server.shape.accountChats, k = histKey p.toPeerId))
    (hmD : ∀ i ∈ D, Made v.server.accountLog i) :
    HeardOk v' o' r' := by
  refine ⟨fun p hp => ?_, fun a h' hg p hp hk i hi hhd hs hgh => ?_, fun c hc i hhd => ?_, fun p hp i hhd => ?_⟩ <;>
    rw [hsv] at *
  · refine List.eq_nil_iff_forall_not_mem.mpr fun i hi => ?_
    have := (M p.toPeerId).2.unv i hi
    rw [H.acct p hp] at this; cases this
  · rcases hh _ _ hhd with h0 | ⟨hD, _⟩
    · obtain ⟨hs0, g0⟩ := ((M p.toPeerId).1 _).ghost i hs hgh
      exact H.recs a (ha a h' hg) hg p hp hk i hi h0 hs0 g0
    · exact ((M p.toPeerId).2.gone i hD).2 hs
  · have hhd' : OneHistory.Heard o (.channel ⟨c.id⟩) i := by
      rcases hh _ _ hhd with h0 | ⟨_, q, hq, he⟩
      · exact h0
      · exact absurd he.symm (accountKey_ne hq c.id)
    obtain ⟨hdel, hrec⟩ := H.chan c hc i hhd'
    refine ⟨hdel, fun a h' hg hk hsel hs hsa => ?_⟩
    rw [channel_eq_of_channels hch] at hs
    have hP : storedPts r' c.id = storedPts r c.id := by unfold storedPts; rw [hst]
    rw [hP] at hsa
    exact hrec a (ha a h' hg) hg hk hsel hs hsa
  · rcases hh _ _ hhd with h0 | ⟨hD, _⟩
    · exact H.made p hp i h0
    · exact hmD i hD

/-! ### A channel's commit -/

/-- A channel plan's commit, its guard holding: the channel's records are gapped by a hole; the ids its updates delete
heard. -/
theorem heardOk_chanCommit {v v' : World} {r r' : RStore} {o o' : OneHistory} (H : HeardOk v o r)
    (S : ChanServer v.server) (g : ChanG v.server r) (hsv : v'.server = v.server) (hp : v'.store.pts = v.store.pts)
    (cs : ChannelStore) {p : Channels.WritePlan Unit} (hpl : ChPlanOk v.server p)
    (hguard : r.channelStates.lookup p.channel.id = p.guard) (hc : r'.chats = (r.commitChannel cs p).chats)
    (hch : r'.channels = (r.commitChannel cs p).channels)
    (hst : r'.channelStates = (r.commitChannel cs p).channelStates)
    (ha : ∀ a ∈ o'.world.answered, a.gaps = 1 → a ∈ o.world.answered ∧
      (p.hole.isSome = true → a.entry.key.peer ≠ histKey (.channel p.channel)))
    (hh : ∀ k i, (k, i) ∈ o'.heard → (k, i) ∈ o.heard ∨
      (k = histKey (.channel p.channel) ∧ i ∈ p.updates.toList.flatMap delIds)) :
    HeardOk v' o' r' := by
  have parts := commitChannel_parts r cs p
  refine ⟨fun q hq => ?_, fun a h' hg q hq hk i hi hhd hs hgh => ?_, fun c hc i hhd => ?_, fun q hq i hhd => ?_⟩ <;>
    rw [hsv] at *
  · rw [chat_eq_of_chats (hc.trans parts.1)]; exact H.acct q hq
  · have h0 : OneHistory.Heard o q.toPeerId i := by
      rcases hh _ _ hhd with h0 | ⟨he, _⟩
      · exact h0
      · exact absurd he (accountKey_ne hq p.channel.id)
    rw [chat_eq_of_chats (hc.trans parts.1)] at hs hgh
    rw [hp] at hgh
    exact H.recs a (ha a h' hg).1 hg q hq hk i hi h0 hs hgh
  · have hP' : storedPts r' c.id = storedPts (r.commitChannel cs p) c.id := by unfold storedPts; rw [hst]
    have hC' : r'.channel c.id = (r.commitChannel cs p).channel c.id := channel_eq_of_channels hch c.id
    by_cases hid : c.id = p.channel.id
    · have hlk : storedPts r' c.id = p.state.pts := by
        rw [hP']; unfold storedPts; rw [parts.2.2.1, lookup_cons_filter, ite_eq_left hid]; rfl
      have hkey : histKey (.channel ⟨c.id⟩) = histKey (.channel p.channel) := by rw [hid]
      have L := S.log hc
      cases hh0 : p.hole with
      | some top =>
        have hD : p.updates.toList.flatMap delIds = [] := by
          rcases hpl c hc hid with ⟨hn0, _⟩ | ⟨hn0, _⟩ | ⟨hu, _⟩
          · rw [hh0] at hn0; cases hn0
          · rw [hh0] at hn0; cases hn0
          · rw [hu]; rfl
        have h0 : OneHistory.Heard o (.channel ⟨c.id⟩) i := by
          rcases hh _ _ hhd with h0 | ⟨_, hi⟩
          · exact h0
          · rw [hD] at hi; cases hi
        refine ⟨(H.chan c hc i h0).1, fun a h' hg hk _ _ _ => ?_⟩
        exact (ha a h' hg).2 (by rw [hh0]; rfl) (hk.trans hkey)
      | none =>
        have M := chanMoves_commit S g cs hpl hguard hh0 hc hid
        rw [← hid] at M
        rw [hlk]
        rw [hC']
        rcases hh _ _ hhd with h0 | ⟨_, hD⟩
        · obtain ⟨⟨e, he, hd⟩, hrec⟩ := H.chan c hc i h0
          refine ⟨⟨e, he, hd⟩, fun a h' hg hk hsel hs hsa => ?_⟩
          have hle : e.pts ≤ p.state.pts := Nat.le_of_not_lt fun hlt => by
            have := hsa e he hlt; rw [deletes_touches hd] at this; cases this
          by_cases hP : e.pts ≤ storedPts r c.id
          · have hst0 : StillAt c.log (storedPts r c.id) i := fun e' he' hlt =>
              L.deletedLast e he e' he' i hd (by omega)
            exact hrec a (ha a h' hg).1 hg hk hsel (M.2.still i hs hst0) hst0
          · exact M.2.dels e he (by omega) hle i hd trivial hs
        · obtain ⟨⟨e, he, _, hd⟩, hout⟩ := M.2.gone i hD
          exact ⟨⟨e, he, hd⟩, fun _ _ _ _ _ hs _ => hout hs⟩
    · have h0 : OneHistory.Heard o (.channel ⟨c.id⟩) i := by
        rcases hh _ _ hhd with h0 | ⟨he, _⟩
        · exact h0
        · exact absurd (channelKey_inj he) hid
      have h1 : storedPts (r.commitChannel cs p) c.id = storedPts r c.id := by
        unfold storedPts; rw [parts.2.2.1, lookup_cons_filter, ite_eq_right hid]
      have h2 : (r.commitChannel cs p).channel c.id = r.channel c.id := by
        rw [commitChannel_channel, channelUpdates_other _ hid, channelContent_other r cs p hid]
      obtain ⟨hdel, hrec⟩ := H.chan c hc i h0
      refine ⟨hdel, fun a h' hg hk hsel hs hsa => ?_⟩
      rw [hC', h2] at hs
      rw [hP', h1] at hsa
      exact hrec a (ha a h' hg).1 hg hk hsel hs hsa
  · have h0 : OneHistory.Heard o q.toPeerId i := by
      rcases hh _ _ hhd with h0 | ⟨he, _⟩
      · exact h0
      · exact absurd he (accountKey_ne hq p.channel.id)
    exact H.made q hq i h0

/-! ### The resets -/

theorem accountResetStoreAll_unv (m : Nat → List Space) (s : HStore) (server : List Nat) :
    ∀ i ∈ (accountResetStoreAll m s server).unverified, i ∈ s.unverified := by
  intro i hi
  unfold accountResetStoreAll at hi
  cases hl : listMax server with
  | none => simp only [hl] at hi; rw [(addOthersEvery_mainEq _ 1 topId).unverified] at hi; exact hi
  | some top =>
    simp only [hl] at hi
    rw [(removeTags_mainEq _ _ _).unverified] at hi
    have hi := (List.mem_filter.mp hi).1
    split at hi
    · rw [(addOthersEvery_mainEq _ 1 topId).unverified] at hi; exact hi
    · rw [(storeOutAllFresh_mainEq _ _ _).unverified] at hi
      change i ∈ (HStore.addOthersEvery _ 1 topId).unverified at hi
      rw [(addOthersEvery_mainEq _ 1 topId).unverified] at hi; exact hi

theorem RChat.accountReset_unv (m : Nat → List Space) (c : RChat) (t : ResetTop) (past : Bool) :
    ∀ i ∈ (c.accountReset m t past).history.unverified, i ∈ c.history.unverified := by
  intro i hi
  unfold RChat.accountReset at hi
  cases hp : past <;> cases hl : t.listed <;> cases ht : t.top <;>
    simp only [hp, hl, ht, RChat.withHistory, raised_unverified, Bool.false_eq_true, ↓reduceIte] at hi <;>
    first
    | exact accountResetStoreAll_unv _ _ _ i hi
    | (rw [(accountResetPast_facts _ _ _).2.1] at hi; exact hi)
    | (rw [(accountResetPastNoTop_facts _).2.1] at hi; exact hi)

theorem resetChats_unv (past : Bool) (q : PeerId) : ∀ (tops : List ResetTop) (r : RStore),
    ∀ i ∈ ((tops.foldl (fun r t => r.resetChat t past) r).chat q).history.unverified, i ∈ (r.chat q).history.unverified
  | [], _ => fun _ h => h
  | t :: rest, r => fun i hi => by
    have h1 := resetChats_unv past q rest (r.resetChat t past) i hi
    rw [resetChat_history] at h1
    split at h1
    · exact RChat.accountReset_unv _ _ _ _ i h1
    · exact h1

/-- A reset's write: the server unchanged, every record gapped, what is heard the account chats' ids, an account chat's
unverified ids its own before. -/
theorem heardOk_reset {v v' : World} {r r' : RStore} {o o' : OneHistory} (H : HeardOk v o r)
    (hsv : v'.server = v.server)
    (hu : ∀ q, ∀ i ∈ (r'.chat q).history.unverified, i ∈ (r.chat q).history.unverified)
    (ha : ∀ a ∈ o'.world.answered, a.gaps ≠ 1)
    (hh : ∀ k i, (k, i) ∈ o'.heard → (k, i) ∈ o.heard ∨
      ((∃ p ∈ v.server.shape.accountChats, k = histKey p.toPeerId) ∧ Made v.server.accountLog i)) :
    HeardOk v' o' r' := by
  refine ⟨fun q hq => ?_, fun a h' hg _ _ _ _ _ _ _ _ => absurd hg (ha a h'), fun c hc i hhd => ?_,
    fun q hq i hhd => ?_⟩ <;> rw [hsv] at *
  · refine List.eq_nil_iff_forall_not_mem.mpr fun i hi => ?_
    have := hu _ i hi
    rw [H.acct q hq] at this; cases this
  · have h0 : OneHistory.Heard o (.channel ⟨c.id⟩) i := by
      rcases hh _ _ hhd with h0 | ⟨⟨q, hq, he⟩, _⟩
      · exact h0
      · exact absurd he.symm (accountKey_ne hq c.id)
    exact ⟨(H.chan c hc i h0).1, fun a h' hg _ _ _ _ => absurd hg (ha a h')⟩
  · rcases hh _ _ hhd with h0 | ⟨_, hm⟩
    · exact H.made q hq i h0
    · exact hm

/-! ### Every M3 move -/

theorem heard_append_map {o : OneHistory} {key : Nat} {D : List Nat} {k i : Nat}
    (h : (k, i) ∈ o.heard ++ D.map (key, ·)) : (k, i) ∈ o.heard ∨ (k = key ∧ i ∈ D) := by
  rcases List.mem_append.mp h with h | h
  · exact .inl h
  · obtain ⟨j, hj, he⟩ := List.mem_map.mp h
    simp only [Prod.mk.injEq] at he
    obtain ⟨rfl, rfl⟩ := he
    exact .inr ⟨rfl, hj⟩

/-- Every M3 move keeps what the app heard deleted. -/
theorem heardOk_next {v v' : World} (h : Reachable v) {r : RStore} (R : RStore.Refines r v.store) (g : GInv v r)
    {o : OneHistory} (H : HeardOk v o r) (k : RecordsOk v o r) {c : Choice} (hn : v.next c = some v')
    (f : Fits v'.server) :
    HeardOk v' (o.afterMain v c v' r (r.afterMain v c v')) (r.afterMain v c v') := by
  have inv := inv_of_reachable h
  have ch := chInv_of_reachable h
  have S := chanServer_of inv (fits_next inv hn f)
  have R' := refines_next inv R hn
  have keep : (r.afterMain v c v').chats = r.chats → (r.afterMain v c v').channels = r.channels →
      (r.afterMain v c v').channelStates = r.channelStates → (r.afterMain v c v').state = r.state →
      ∀ o' : OneHistory, o'.world.answered = o.world.answered → o'.heard = o.heard →
        HeardOk v' o' (r.afterMain v c v') := by
    intro h1 h2 h3 h4 o' ha hh
    have hp : v'.store.pts = v.store.pts := by unfold Store.pts; rw [← R'.state, h4, R.state]
    exact heardOk_keep h hn f H h1 h2 h3 hp (fun a h' _ => ha ▸ h') fun x hx => hh ▸ hx
  have same : (v'.store == v.store) = true → r.afterMain v c v' = r := fun hs => by
    unfold RStore.afterMain; rw [ite_eq_left hs]
  have stay : (v'.store == v.store) = true → ∀ o' : OneHistory, o'.world.answered = o.world.answered →
      o'.heard = o.heard → HeardOk v' o' (r.afterMain v c v') := fun hs =>
    keep (by rw [same hs]) (by rw [same hs]) (by rw [same hs]) (by rw [same hs])
  cases c with
  | perform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, hv⟩ := hn'
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only [he]; split <;> simp [hsame])
    subst hv
    have hne := store_of_beq hsame
    cases e with
    | commit t p =>
      have ho : o.afterMain v (.perform i) (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p)) r
          (r.afterMain v (.perform i) (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p))) =
          o.hearAccount v.server (deletedIds p.updates) := by
        unfold OneHistory.afterMain; simp only [he]; rw [ite_eq_right hsame]
      have hr : r.afterMain v (.perform i) (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p)) =
          { r.commitAccount p with owed := (World.performEffect { v with effects := v.effects.eraseIdx i }
            (.commit t p)).store.channels.owed } := by
        unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]
      rw [ho, hr]
      by_cases hg : p.guard.holds v.store.state = true
      · obtain ⟨o₁, cw, hp⟩ := performEffect_commit { v with effects := v.effects.eraseIdx i } t p
        have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [ite_eq_left hg]
        obtain ⟨_, _, hsr⟩ := inv.shape
        have co := chatsOnly_commitAccount r p
        have hpts : (World.performEffect { v with effects := v.effects.eraseIdx i } (.commit t p)).store.pts =
            (v.store.apply p).pts := by rw [hp]; show (v.store.commit p).store.pts = _; rw [hc]
        have M := acctMoves_commit hsr (fits_next inv hn f).1 (proc_commit_planOk inv.app he) hg g.acct
        rw [← hpts] at M
        refine heardOk_acctWrite H (by rw [hp]; rfl) (acctMoves_congr (fun _ => rfl) M) co.1 co.2.2.1
          (fun a h' _ => h') (fun k' j hj => ?_) (acctMoves_made (good_of_reachable hsr).toGoodLog M)
        rcases hearAccount_cases hj with h0 | ⟨hD, hq⟩
        · exact .inl h0
        · exact .inr ⟨hD, hq⟩
      · exact absurd (performEffect_commit_rejected { v with effects := v.effects.eraseIdx i } t p hg) hne
    | _ =>
      refine keep (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he])
        (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he])
        (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he])
        (by unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [he]) _
        (by unfold OneHistory.afterMain; simp only [he]) (by unfold OneHistory.afterMain; simp only [he])
  | extPerform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, hv⟩ := hn'
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only [he]; split <;> simp [hsame])
    subst hv
    have hne := store_of_beq hsame
    cases e with
    | commit t p =>
      unfold OneHistory.afterMain RStore.afterMain
      simp only [he]
      rw [ite_eq_right hsame, ite_eq_right hsame]
      by_cases hg : p.guard.holds v.store.state = true
      · have hc : (v.store.commit p).store = v.store.apply p := by unfold Store.commit; rw [ite_eq_left hg]
        obtain ⟨_, _, hsr⟩ := inv.shape
        have co := chatsOnly_commitAccount r p
        have hpts : (({ v with extEffects := v.extEffects.eraseIdx i } : World).extPerformEffect (.commit t p)).store.pts =
            (v.store.apply p).pts := by show (v.store.commit p).store.pts = _; rw [hc]
        have M := acctMoves_commit hsr (fits_next inv hn f).1 (proc_commit_planOk inv.ext he) hg g.acct
        rw [← hpts] at M
        refine heardOk_acctWrite H rfl M co.1 co.2.2.1 (fun a' h' hg' => ?_) (fun k' j hj => .inl hj)
          (acctMoves_made (good_of_reachable hsr).toGoodLog M)
        rw [gapped_answered] at h'
        obtain ⟨a, ha, rfl⟩ := List.mem_map.mp h'
        by_cases hk : (v.server.shape.accountChats.any fun p => histKey p.toPeerId == a.entry.key.peer) = true
        · simp only [hk, ↓reduceIte] at hg'; cases hg'
        · simp only [hk, Bool.false_eq_true, ↓reduceIte]; exact ha
      · exfalso; apply hne
        show (v.store.commit p).store = v.store
        unfold Store.commit; rw [ite_eq_right hg]
    | _ => exact absurd rfl hne
  | chPerform i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨e, he, hv⟩ := hn'
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only [he]; split <;> simp [hsame])
    subst hv
    have hne := store_of_beq hsame
    cases e with
    | commit t p =>
      by_cases hg : (v.store.channels.state p.channel.id == p.guard) = true
      · unfold OneHistory.afterMain RStore.afterMain
        simp only [he]
        rw [ite_eq_right hsame, ite_eq_right hsame]
        have hguard : r.channelStates.lookup p.channel.id = p.guard := by rw [R.channelStates]; exact beq_iff_eq.mp hg
        refine heardOk_chanCommit H S g.chan rfl rfl v.store.channels (ch.plans t p (List.mem_of_getElem? he)) hguard
          rfl rfl rfl (fun a' h' hg' => ?_) fun k' j hj => ?_
        · cases hh0 : p.hole with
          | none =>
            simp only [hh0, Option.isSome_none, Bool.false_eq_true, ↓reduceIte] at h' ⊢
            exact ⟨h', fun h => absurd h (by decide)⟩
          | some top =>
            simp only [hh0, Option.isSome_some, ↓reduceIte] at h' ⊢
            rw [gapped_answered] at h'
            obtain ⟨a, ha, rfl⟩ := List.mem_map.mp h'
            by_cases hk : (a.entry.key.peer == histKey (.channel p.channel)) = true
            · simp only [hk, ↓reduceIte] at hg'; cases hg'
            · simp only [hk, Bool.false_eq_true, ↓reduceIte]; exact ⟨ha, fun _ he' => hk (by rw [he']; exact beq_self_eq_true _)⟩
        · have hj' : (k', j) ∈ o.heard ++ (deletedIds p.updates).map (histKey (.channel p.channel), ·) := by
            cases hh0 : p.hole with
            | none => simp only [hh0, Option.isSome_none, Bool.false_eq_true, ↓reduceIte] at hj; exact hj
            | some top => simp only [hh0, Option.isSome_some, ↓reduceIte] at hj; exact hj
          exact heard_append_map hj'
      · exfalso; apply hne
        show ({ v.store with channels := (v.store.channels.commit p).1 } : Store) = v.store
        unfold ChannelStore.commit; rw [ite_eq_right hg]
    | resetsSettled => exact absurd (by show (World.feed _ _).store = _; rw [feed_store]) hne
    | _ => exact absurd rfl hne
  | kill =>
    have hr : r.afterMain v .kill v' = r := by unfold RStore.afterMain; split <;> rfl
    rw [hr]
    have hp : v'.store.pts = v.store.pts := by
      unfold Store.pts; rw [← R'.state, hr, R.state]
    exact heardOk_keep h hn f H rfl rfl rfl hp (fun a h' _ => by cases h') fun x hx => by cases hx
  | commitAccountReset i =>
    have hn' := hn
    simp only [World.next, Option.map_eq_some_iff] at hn'
    obtain ⟨x, hx, hv⟩ := hn'
    cases hst : v.store.state.isSome with
    | false =>
      have hs : v'.store = v.store := by simp only [hst, Bool.false_eq_true, ↓reduceIte] at hv; subst hv; rfl
      refine stay (by rw [hs]; exact beq_self_eq_true _) _ ?_ ?_ <;>
        (unfold OneHistory.afterMain; simp only [hst, Bool.and_false, Bool.false_eq_true, ↓reduceIte])
    | true =>
      have hserver : v'.server = v.server := by
        subst hv; simp only [hst, ↓reduceIte]
        exact fold_ite_keeps (fun u : World => u.server = v.server) (fun _ _ h => h) _ _ _ rfl
      unfold OneHistory.afterMain
      simp only [hx, hst, Option.isSome_some, Bool.and_self, ↓reduceIte]
      refine heardOk_reset H hserver (fun q j hj => ?_) (fun a' h' => ?_) fun k' j hj => ?_
      · by_cases hsame : (v'.store == v.store) = true
        · rw [same hsame] at hj; exact hj
        have hw : r.afterMain v (.commitAccountReset i) v' =
            r.accountReset v x (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) := by
          unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [hx]
        rw [hw] at hj
        unfold RStore.accountReset at hj
        dsimp only at hj
        generalize hm : (if decide (x.2.1 < v.store.pts) = true then
          x.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (x.2.1 < v.store.pts))) r else _ : RStore) = m at hj
        have hmc : m.chats = (x.2.2.foldl (fun (r : RStore) t => r.resetChat t (decide (x.2.1 < v.store.pts))) r).chats ∧
            ChatsOnly r m := by
          have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t (decide (x.2.1 < v.store.pts)))
            (fun r t => chatsOnly_resetChat r t _) x.2.2 r
          subst hm; split
          · exact ⟨rfl, co⟩
          · exact ⟨rfl, co.trans ⟨rfl, rfl, rfl, rfl⟩⟩
        have hk : CKS m v.store.channels := cks_of_chatsOnly hmc.2 ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
        have fin := cks_resetChannels v.server (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) hk
        rw [chat_eq_of_chats (fin.2.1.trans hmc.1)] at hj
        exact resetChats_unv _ q x.2.2 r j hj
      · rw [gapped_answered] at h'
        obtain ⟨a, _, rfl⟩ := List.mem_map.mp h'
        simp only [↓reduceIte]; decide
      · rcases List.mem_append.mp hj with hj | hj
        · exact .inl hj
        · unfold removedFrom at hj
          obtain ⟨q, hq, hm⟩ := List.mem_flatMap.mp hj
          obtain ⟨j', hj', he⟩ := List.mem_map.mp hm
          simp only [Prod.mk.injEq] at he
          obtain ⟨rfl, rfl⟩ := he
          exact .inr ⟨⟨q, hq, rfl⟩, ((g.acct q.toPeerId).1.known j' (List.mem_filter.mp hj').1).2⟩
  | commitFirstLaunch i =>
    obtain ⟨x, hx, hyes, hno⟩ := next_commitFirstLaunch_store hn
    cases hst : v.store.state.isNone with
    | false =>
      refine stay (by rw [hno hst]; exact beq_self_eq_true _) _ ?_ ?_ <;>
        (unfold OneHistory.afterMain; simp only [hst, Bool.and_false, Bool.false_eq_true, ↓reduceIte])
    | true =>
      have hserver : v'.server = v.server := by
        have hn' := hn
        simp only [World.next, Option.map_eq_some_iff] at hn'
        obtain ⟨_, _, rfl⟩ := hn'
        simp only [hst, ↓reduceIte]
        refine fold_ite_keeps (fun u : World => u.server = v.server) (fun _ _ h => h) _ _ _ ?_
        split
        · rfl
        · rw [channelsStarted_server]
      have hnil := afterMain_nil (k.started (Option.isNone_iff_eq_none.mp hst)) v (.commitFirstLaunch i) v' r
        (r.afterMain v (.commitFirstLaunch i) v')
      refine heardOk_reset H hserver (fun q j hj => ?_) (fun a' h' => by rw [hnil] at h'; cases h') fun k' j hj => ?_
      · by_cases hsame : (v'.store == v.store) = true
        · rw [same hsame] at hj; exact hj
        have hw : r.afterMain v (.commitFirstLaunch i) v' =
            r.firstLaunch v x (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) := by
          unfold RStore.afterMain; rw [ite_eq_right hsame]; simp only [hx]
        rw [hw] at hj
        unfold RStore.firstLaunch at hj
        dsimp only at hj
        have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t false) (fun r t => chatsOnly_resetChat r t _) x.2.2 r
        have co' : ChatsOnly r { x.2.2.foldl (fun (r : RStore) t => r.resetChat t false) r with state := some x.2.1 } :=
          co.trans ⟨rfl, rfl, rfl, rfl⟩
        have hk := cks_of_chatsOnly co' ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
        have fin := cks_resetChannels v.server (((v.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) hk
        rw [chat_eq_of_chats fin.2.1] at hj
        exact resetChats_unv _ q x.2.2 r j hj
      · unfold OneHistory.afterMain at hj
        simp only [hx, hst, Option.isSome_some, Bool.and_self, ↓reduceIte] at hj
        exact .inl hj
  | launch =>
    by_cases hsame : (v'.store == v.store) = true
    · refine stay hsame _ ?_ ?_ <;> (unfold OneHistory.afterMain; simp only []; split <;> rfl)
    · refine keep (by unfold RStore.afterMain; rw [ite_eq_right hsame]) (by unfold RStore.afterMain; rw [ite_eq_right hsame])
        (by unfold RStore.afterMain; rw [ite_eq_right hsame]) (by unfold RStore.afterMain; rw [ite_eq_right hsame]) _
        (by unfold OneHistory.afterMain; simp only []; split <;> rfl) (by unfold OneHistory.afterMain; simp only []; split <;> rfl)
  | _ =>
    by_cases hsame : (v'.store == v.store) = true
    · exact stay hsame _ rfl rfl
    · refine keep ?_ ?_ ?_ ?_ _ rfl rfl <;> (unfold RStore.afterMain; rw [ite_eq_right hsame])

/-! ### The machine's facts across the M3 world's moves -/

theorem made_channelLog_grow {s s' : Server} (g' : GoodChannels s') (hg : ChanGrows s s') {ch i : Nat}
    (h : Made (s.channelLog ch) i) : Made (s'.channelLog ch) i := by
  unfold Server.channelLog at h ⊢
  cases hc : s.channel? ch with
  | none => rw [hc] at h; obtain ⟨e, he, _⟩ := h; cases he
  | some c =>
    rw [hc] at h
    unfold Server.channel? at hc
    have hcm : c ∈ s.channels := List.mem_of_find?_eq_some hc
    have hid : c.id = ch := by simpa using List.find?_some hc
    obtain ⟨c', hc', hid', more, hmore⟩ := hg.2 c hcm
    rw [← hid, ← hid', channel?_of_mem g' hc']
    obtain ⟨e, he, hcr⟩ := h
    exact ⟨e, by simp only [Option.map_some, Option.getD_some]; rw [hmore]; exact List.mem_append_left _ he, hcr⟩

theorem nextIdOf_mono {log log' : List LogEntry} (h : ∀ i, Made log i → Made log' i) : nextIdOf log ≤ nextIdOf log' :=
  nextIdOf_le (nextIdOf_spec _).1 fun i hm => lt_nextIdOf (h i hm)

/-- What a move keeps of the chats the projection has: the shape, the logs grown, a state kept, a channel's state
kept. -/
structure ChatsGrow (r r' : RStore) (s s' : Server) : Prop where
  shape : s'.shape = s.shape
  log : ∀ i, Made s.accountLog i → Made s'.accountLog i
  clog : ∀ ch i, Made (s.channelLog ch) i → Made (s'.channelLog ch) i
  state : r.state.isSome = true → r'.state.isSome = true
  chan : ∀ ch, (r.channelStates.lookup ch).isSome = true → (r'.channelStates.lookup ch).isSome = true

theorem keyOf_grow {r r' : RStore} {s s' : Server} (G : ChatsGrow r r' s s') {k : Nat} (h : KeyOf r s k) :
    KeyOf r' s' k := by
  obtain ⟨c, hc, rfl⟩ := h
  rcases oneChats_cases hc with ⟨hs, p, hp, rfl⟩ | ⟨ch, hchm, hl, rfl⟩
  · refine ⟨accountChat r' s' p, ?_, rfl⟩
    unfold oneChats
    rw [G.state hs]
    exact List.mem_append_left _ (List.mem_map.mpr ⟨p, G.shape ▸ hp, rfl⟩)
  · refine ⟨channelChat r' s' ch, ?_, rfl⟩
    unfold oneChats
    refine List.mem_append_right _ (List.mem_filterMap.mpr ⟨ch, G.shape ▸ hchm, ?_⟩)
    obtain ⟨x, hx⟩ := Option.isSome_iff_exists.mp (G.chan ch hl)
    rw [hx]; rfl

theorem eGood_grow {r r' : RStore} {s s' : Server} (G : ChatsGrow r r' s s') {e : Entry} (h : EGood r s e) :
    EGood r' s' e := ⟨keyOf_grow G h.1, h.2⟩

theorem next_grow {r r' : RStore} {s s' : Server} (G : ChatsGrow r r' s s') {c c' : OneChat} (hc : c ∈ oneChats r s)
    (hc' : c' ∈ oneChats r' s') (hk : c.chat.peer = c'.chat.peer) : c.next ≤ c'.next := by
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, _, _, rfl⟩ <;>
    rcases oneChats_cases hc' with ⟨_, p', hp', rfl⟩ | ⟨ch', _, _, rfl⟩
  · exact nextIdOf_mono G.log
  · exact absurd hk (accountKey_ne hp ch')
  · exact absurd hk.symm (accountKey_ne hp' ch)
  · have : ch = ch' := channelKey_inj hk
    subst this
    exact nextIdOf_mono (G.clog ch)

theorem sent_grow {r r' : RStore} {s s' : Server} (G : ChatsGrow r r' s s') {x : Nat}
    (h : ∃ c ∈ oneChats r s, x < c.next) : ∃ c ∈ oneChats r' s', x < c.next := by
  obtain ⟨c, hc, hl⟩ := h
  obtain ⟨c', hc', hk⟩ := keyOf_grow G ⟨c, hc, rfl⟩
  exact ⟨c', hc', Nat.lt_of_lt_of_le hl (next_grow G hc hc' hk.symm)⟩

/-- The marks' bound across a move: the store's marks are ones it had, and the logs only grow. -/
theorem MarksOk.grow {v v' : World} {r r' : RStore} (mk : MarksOk v r) (hs : MarksSub r' r)
    (G : ChatsGrow r r' v.server v'.server) : MarksOk v' r' :=
  ⟨fun p e he => Nat.lt_of_lt_of_le (mk.1 p e (hs.1 p e he)) (nextIdOf_mono G.log),
   fun ch e he => Nat.lt_of_lt_of_le (mk.2 ch e (hs.2 ch e he)) (nextIdOf_mono (G.clog ch))⟩

theorem MachOk.grow {v v' : World} {o : OneHistory} {r r' : RStore} (M : MachOk v o r)
    (G : ChatsGrow r r' v.server v'.server) (hmk : MarksOk v' r')
    (halive : o.world.core.isSome = true → v'.core.isSome = true ∧ v'.store.state.isSome = true) : MachOk v' o r' where
  hm := M.hm
  alive := halive
  st := fun s h e he => eGood_grow G (M.st s h e he)
  eff := fun x hx e he => eGood_grow G (M.eff x hx e he)
  req := fun q hq => eGood_grow G (M.req q hq)
  ans := fun a ha => eGood_grow G (M.ans a ha)
  view := fun x hx => ⟨keyOf_grow G (M.view x hx).1, (M.view x hx).2⟩
  tcSS := M.tcSS
  tcSR := M.tcSR
  tcRR := M.tcRR
  n1 := fun q hq c' hc' hk => by
    obtain ⟨⟨c0, hc0, hk0⟩, _⟩ := M.req q hq
    exact Nat.lt_of_lt_of_le (M.n1 q hq c0 hc0 hk0) (next_grow G hc0 hc' (hk0.trans hk.symm))
  sent := fun q hq => sent_grow G (M.sent q hq)
  conf := fun q hq => keyOf_grow G (M.conf q hq)
  marks := hmk

theorem MachOk.world_congr {v : World} {o o' : OneHistory} {r : RStore} (M : MachOk v o r) (h : o'.world = o.world) :
    MachOk v o' r := by
  obtain ⟨w, hd⟩ := o
  obtain ⟨w', hd'⟩ := o'
  simp only at h
  subst h
  exact ⟨M.1, M.2, M.3, M.4, M.5, M.6, M.7, M.8, M.9, M.10, M.11, M.12, M.13, M.14⟩

theorem items_gapped (w : HistoryWorld) (on : Nat → Bool) :
    items { w with requests := w.requests.map fun q => if on q.2.1.key.peer then (q.1, q.2.1, q.2.2.1, 0) else q,
                   answered := w.answered.map fun a => if on a.entry.key.peer then { a with gaps := 0 } else a } =
      items w := by
  have h : (w.requests.map fun q => if on q.2.1.key.peer then (q.1, q.2.1, q.2.2.1, 0) else q).map
      (fun q => (q.1.n, 0)) = w.requests.map (fun q => (q.1.n, 0)) := by
    rw [List.map_map]
    apply List.map_congr_left
    intro q _
    simp only [Function.comp]
    split <;> rfl
  unfold items
  dsimp only
  rw [h]

theorem MachOk.gapped {v : World} {o : OneHistory} {r : RStore} (M : MachOk v o r) (on : Nat → Bool) :
    MachOk v (o.gapped on) r := by
  have hreq : ∀ q' ∈ (o.gapped on).world.requests, ∃ q ∈ o.world.requests, q'.1 = q.1 ∧ q'.2.1 = q.2.1 := by
    intro q' hq'
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hq'
    refine ⟨q, hq, ?_⟩
    split <;> exact ⟨rfl, rfl⟩
  have hans : ∀ a' ∈ (o.gapped on).world.answered, ∃ a ∈ o.world.answered, a'.entry = a.entry ∧ a'.token = a.token := by
    intro a' ha'
    obtain ⟨a, ha, rfl⟩ := List.mem_map.mp ha'
    refine ⟨a, ha, ?_⟩
    split <;> exact ⟨rfl, rfl⟩
  have hm : HMInv (o.gapped on).world := by
    have m := M.hm
    refine { off := fun h => ?_, on := fun s h => ?_ }
    · obtain ⟨h1, h2, h3, h4, h5, h6⟩ := m.off h
      refine ⟨h1, ?_, h3, h4, h5, ?_⟩
      · show List.map _ o.world.requests = []; rw [h2]; rfl
      · show List.map _ o.world.answered = []; rw [h6]; rfl
    · have m' := m.on s h
      have hit : items (o.gapped on).world = items o.world := items_gapped o.world on
      exact { facts := m'.facts, fresh := fun it hi => m'.fresh it (hit ▸ hi), fresh_x := m'.fresh_x,
              fresh_a := fun a ha => by obtain ⟨b, hb, _, ht⟩ := hans a ha; rw [ht]; exact m'.fresh_a b hb,
              kinds := m'.kinds, ev_run := fun f hf => hit ▸ m'.ev_run f hf,
              ev_paused := fun p hp => hit ▸ m'.ev_paused p hp, ev_wait := fun y hy t ht => hit ▸ m'.ev_wait y hy t ht,
              cancel_ok := m'.cancel_ok }
  refine ⟨hm, M.alive, M.st, M.eff, fun q hq => ?_, fun a ha => ?_, M.view, M.tcSS, fun t e b he q hq hqt => ?_,
    fun q hq q' hq' he => ?_, fun q hq c hc hk => ?_, M.sent, M.conf, M.marks⟩
  · obtain ⟨q0, hq0, _, h2⟩ := hreq q hq; rw [h2]; exact M.req q0 hq0
  · obtain ⟨a0, ha0, he, _⟩ := hans a ha; rw [he]; exact M.ans a0 ha0
  · obtain ⟨q0, hq0, h1, h2⟩ := hreq q hq; rw [h2]; exact M.tcSR t e b he q0 hq0 (h1 ▸ hqt)
  · obtain ⟨q0, hq0, h1, h2⟩ := hreq q hq
    obtain ⟨q1, hq1, h1', h2'⟩ := hreq q' hq'
    rw [h2, h2']; exact M.tcRR q0 hq0 q1 hq1 (by rw [← h1, ← h1']; exact he)
  · obtain ⟨q0, hq0, h1, h2⟩ := hreq q hq
    rw [h1]; exact M.n1 q0 hq0 c hc (h2 ▸ hk)

/-- A channel with a state in the finer store keeps one across a move. -/
theorem chStates_afterMain {v v' : World} {r : RStore} (R : RStore.Refines r v.store) {c : Choice} (ch : Nat)
    (hs : (r.channelStates.lookup ch).isSome = true) : ((r.afterMain v c v').channelStates.lookup ch).isSome = true := by
  unfold RStore.afterMain
  split
  · exact hs
  have reset : ∀ (m : RStore) (ds : List (Nat × Nat × ResetTop)), ChatsOnly r m →
      ((m.resetChannels v.store.channels v.server ds).channelStates.lookup ch).isSome = true := by
    intro m ds hm
    have hk : CKS m v.store.channels := cks_of_chatsOnly hm ⟨⟨R.channel, R.kept⟩, R.channelStates⟩
    have fin := cks_resetChannels v.server ds hk
    rw [fin.1.2 ch]
    rw [R.channelStates ch] at hs
    obtain ⟨st, hst⟩ := Option.isSome_iff_exists.mp hs
    obtain ⟨st', h', _⟩ := resetDialogs_state v.server ds v.store.channels st hst
    rw [h']; rfl
  cases c with
  | perform i =>
    show ((match v.effects[i]? with | some (.commit _ plan) => r.commitAccount plan | _ => r).channelStates.lookup ch).isSome
      = true
    split
    · rw [(chatsOnly_commitAccount r _).2.2.1]; exact hs
    · exact hs
  | extPerform i =>
    show ((match v.extEffects[i]? with | some (.commit _ plan) => r.commitAccount plan | _ => r).channelStates.lookup
      ch).isSome = true
    split
    · rw [(chatsOnly_commitAccount r _).2.2.1]; exact hs
    · exact hs
  | chPerform i =>
    show ((match v.chan.effects[i]? with | some (.commit _ plan) => r.commitChannel v.store.channels plan | _ => r).channelStates.lookup
      ch).isSome = true
    split
    · rw [(commitChannel_parts r _ _).2.2.1, lookup_cons_filter]
      split
      · rfl
      · exact hs
    · exact hs
  | commitAccountReset i =>
    dsimp only
    split
    · rename_i x _
      unfold RStore.accountReset
      dsimp only
      have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t (decide (x.2.1 < v.store.pts)))
        (fun r t => chatsOnly_resetChat r t _) x.2.2 r
      apply reset
      split
      · exact co
      · exact co.trans ⟨rfl, rfl, rfl, rfl⟩
    · exact hs
  | commitFirstLaunch i =>
    dsimp only
    split
    · rename_i x _
      unfold RStore.firstLaunch
      dsimp only
      have co := chatsOnly_fold (fun (r : RStore) t => r.resetChat t false) (fun r t => chatsOnly_resetChat r t _) x.2.2 r
      exact reset _ _ (co.trans ⟨rfl, rfl, rfl, rfl⟩)
    · exact hs
  | _ => exact hs

theorem chatsGrow_next {v v' : World} (h : Reachable v) {r : RStore} (R : RStore.Refines r v.store) {c : Choice}
    (hn : v.next c = some v') (f : Fits v'.server) : ChatsGrow r (r.afterMain v c v') v.server v'.server := by
  have inv := inv_of_reachable h
  have inv' := inv_of_reachable (h.step ⟨c, hn⟩)
  have R' := refines_next inv R hn
  obtain ⟨more, hmore⟩ := extends_next inv hn
  refine ⟨shape_next h hn, fun i hm => ?_, fun ch i hm => made_channelLog_grow (chanServer_of inv' f).good
    (chanGrows_next hn) hm, fun hs => ?_, fun ch hs => chStates_afterMain R ch hs⟩
  · obtain ⟨e, he, hc⟩ := hm
    exact ⟨e, by rw [hmore]; exact List.mem_append_left _ he, hc⟩
  · rw [R'.state]; rw [R.state] at hs; exact state_some_of_step inv ⟨c, hn⟩ hs

theorem MachOk.killed {v v' : World} {o : OneHistory} {r r' : RStore} (M : MachOk v o r)
    (G : ChatsGrow r r' v.server v'.server) (hmk : MarksOk v' r') :
    MachOk v' { world := o.world.killed, heard := [] } r' where
  hm := { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩, on := fun s hc => by simp [HistoryWorld.killed] at hc }
  alive := fun h => by simp [HistoryWorld.killed] at h
  st := fun s h => by simp [HistoryWorld.killed] at h
  eff := fun x hx => by simp [HistoryWorld.killed] at hx
  req := fun q hq => by simp [HistoryWorld.killed] at hq
  ans := fun a ha => by simp [HistoryWorld.killed] at ha
  view := fun x hx => by
    have hv := M.view x (by simpa [HistoryWorld.killed] using hx)
    exact ⟨keyOf_grow G hv.1, hv.2⟩
  tcSS := fun _ _ _ _ _ h => by simp [HistoryWorld.killed] at h
  tcSR := fun _ _ _ h => by simp [HistoryWorld.killed] at h
  tcRR := fun q hq => by simp [HistoryWorld.killed] at hq
  n1 := fun q hq => by simp [HistoryWorld.killed] at hq
  sent := fun q hq => sent_grow G (M.sent q hq)
  conf := fun q hq => by simp [HistoryWorld.killed] at hq
  marks := hmk

theorem MachOk.launched {v v' : World} {o : OneHistory} {r r' : RStore} (M : MachOk v o r)
    (G : ChatsGrow r r' v.server v'.server) (hmk : MarksOk v' r') (hc : o.world.core = none)
    (halive : v'.core.isSome = true ∧ v'.store.state.isSome = true) :
    MachOk v' { o with world := o.world.launched } r' := by
  obtain ⟨h1, h2, h3, h4, h5, h6⟩ := M.hm.off hc
  have hm : HMInv o.world.launched := by
    refine { off := fun h => by simp [HistoryWorld.launched] at h, on := fun s hs => ?_ }
    simp only [HistoryWorld.launched, Option.some.injEq] at hs
    subst hs
    refine { facts := mfacts_initial, fresh := ?_, fresh_x := ?_, fresh_a := ?_, kinds := ?_, ev_run := ?_,
             ev_paused := ?_, ev_wait := ?_, cancel_ok := ?_ } <;>
      simp [items, HistoryWorld.launched, h1, h2, h3, h4, h5, h6, History.initial]
  refine ⟨hm, fun _ => halive, ?st, ?eff, ?req, ?ans, ?view, ?tcSS, ?tcSR, ?tcRR, ?n1,
    fun q hq => sent_grow G (M.sent q hq), fun q hq => keyOf_grow G (M.conf q hq), hmk⟩
  case st =>
    intro s hs
    simp only [HistoryWorld.launched, Option.some.injEq] at hs
    subst hs
    intro e he
    simp [stEntries, History.initial] at he
  case view =>
    intro x hx
    have hv := M.view x (by simpa [HistoryWorld.launched] using hx)
    exact ⟨keyOf_grow G hv.1, hv.2⟩
  all_goals intros; simp_all [HistoryWorld.launched]

/-- Every M3 move keeps the machine's facts. -/
theorem machOk_next {v v' : World} (h : Reachable v) {r : RStore} (R : RStore.Refines r v.store)
    {o : OneHistory} (M : MachOk v o r) {c : Choice} (hn : v.next c = some v') (f : Fits v'.server) :
    MachOk v' (o.afterMain v c v' r (r.afterMain v c v')) (r.afterMain v c v') := by
  have inv := inv_of_reachable h
  have G := chatsGrow_next h R hn f
  have hmk := M.marks.grow (marksSub_afterMain r v c v') G
  by_cases hk : c = .kill
  · subst hk
    exact M.killed G hmk
  have halive : o.world.core.isSome = true → v'.core.isSome = true ∧ v'.store.state.isSome = true := fun hc =>
    ⟨core_next hn hk (M.alive hc).1, state_some_of_step inv ⟨c, hn⟩ (M.alive hc).2⟩
  have M1 := M.grow G hmk halive
  have off : v.core.isSome = false → o.world.core = none := fun hv => by
    cases hc : o.world.core with
    | none => rfl
    | some _ => have := (M.alive (by rw [hc]; rfl)).1; rw [hv] at this; cases this
  cases c with
  | kill => exact absurd rfl hk
  | launch =>
    simp only [OneHistory.afterMain]
    split
    · rename_i hst
      have hn' := hn
      simp only [World.next] at hn'
      split at hn'
      · rename_i hcv
        cases hn'
        refine M.launched G hmk (off (by simpa using hcv)) ⟨launched_core_isSome v, ?_⟩
        rw [launched_store]; exact hst
      · cases hn'
    · exact M1
  | commitFirstLaunch i =>
    simp only [OneHistory.afterMain]
    split
    · rename_i hc
      simp only [Bool.and_eq_true] at hc
      obtain ⟨x, hx, hnone, _⟩ := next_commitFirstLaunch_store hn
      have hcore : v.core.isSome = true := by
        cases hv : v.core with
        | some _ => rfl
        | none =>
          have := (inv.resets.firstIdle hv).2
          rw [this] at hx; simp at hx
      have hoc : o.world.core = none := by
        cases hc' : o.world.core with
        | none => rfl
        | some _ =>
          have := (M.alive (by rw [hc']; rfl)).2
          rw [Option.isNone_iff_eq_none.mp hc.2] at this; cases this
      refine M.launched G hmk hoc ⟨core_next hn hk hcore, ?_⟩
      rw [hnone hc.2]; rfl
    · exact M1
  | commitAccountReset i =>
    simp only [OneHistory.afterMain]
    split
    · exact (M1.gapped (fun _ => true)).world_congr rfl
    · exact M1
  | perform i =>
    simp only [OneHistory.afterMain]
    split
    · split
      · exact M1
      · exact M1.world_congr rfl
    · exact M1
  | extPerform i =>
    simp only [OneHistory.afterMain]
    split
    · split
      · exact M1
      · exact M1.gapped _
    · exact M1
  | chPerform i =>
    simp only [OneHistory.afterMain]
    split
    · split
      · exact M1
      · split
        · apply MachOk.gapped; exact M1.world_congr rfl
        · exact M1.world_congr rfl
    · exact M1
  | _ => exact M1

end Proofs
