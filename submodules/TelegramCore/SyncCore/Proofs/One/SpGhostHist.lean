import Proofs.One.SpGhostStore
import Proofs.One.SpHist

/-!
Every account chat's `XOk` kept by history's own moves in the one world (phase C4k), as `spInv_hs` keeps P: a write of
one chat of the projection through the store's lemma (`SpGhostStore`), the page record and its guard giving what the
write's ids are; a retag through its chat's and, for every other chat, the map alike on what the chat has and holds.
-/

namespace Proofs

open Model SyncCore SyncCore.History

theorem XOk.congr {m m' : Nat → List Space} {cur mk un cl : Nat → Prop} {h : HStore} (x : XOk m cur mk un cl h)
    (hm : ∀ i, cur i ∨ i ∈ h.stored → m' i = m i) : XOk m' cur mk un cl h :=
  ⟨fun hsy sp hsp i hc hmk hspi hns => x.conf hsy sp hsp i hc hmk (hm i (Or.inl hc) ▸ hspi) hns,
   fun i hs hun hnc hnu hncl sp hsp hspi => x.ghost i hs hun hnc hnu hncl sp hsp (hm i (Or.inr hs) ▸ hspi)⟩

section
variable {v : World} {o : OneHistory} {r : RStore} {W : HistoryWorld} {c0 : OneChat} {X : HStore}

/-- A write of one chat of the projection, `XOk` kept of it by the store's lemma: `AcctX` after it. -/
theorem acctX_write (hv : Reachable v) (f : Fits v.server) (g : GInv v r) (H : HeardOk v o r)
    (B : OneWrite v o r W c0 X) (xa : AcctX v.server r v.store.pts)
    (hX : ∀ {log : List LogEntry} {cur mine cl : Nat → Prop} {P : Nat},
      ChatCtx v o r c0 log cur mine cl P true → XOk r.spacesOf cur (MadeBy log P) (StillAt log P) cl c0.history →
        XOk r.spacesOf cur (MadeBy log P) (StillAt log P) cl X) :
    AcctX v.server (r.adoptHistories (oneChats r v.server) W) v.store.pts := by
  have hsp := RStore.spacesOf_congr (adoptHistories_spaces r (oneChats r v.server) W)
  intro p hnc
  rw [hsp, ← histOf_notChannel _ hnc]
  rcases B.histOf p with h | ⟨hq, h⟩
  · rw [h, histOf_notChannel _ hnc]; exact xa p hnc
  · obtain ⟨p', hp', rfl, rfl⟩ := B.acct hq hnc
    have x := chatCtx_account hv f g H hp'
    rw [h]
    exact hX x (xa p'.toPeerId hnc)

end

section
variable {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry} {cur mine cl : Nat → Prop}
  {P : Nat}

/-- What a commit writes of an account chat of the projection keeps its `XOk`: a revalidation stores the server's ids or
ids touched above the stored pts and deletes only what the server lacks; a fresh close's ids are stored or on its page,
its ghosts confirmed gone; a stale close is a channel's alone. -/
theorem commit_x (x : ChatCtx v o r c log cur mine cl P true) (hc : c ∈ oneChats r v.server) {w : HistoryWorld}
    (hst : w.store c.chat.peer = c.history)
    (hdel : ∀ i, w.deleted.contains (c.chat.peer, i) = true ↔
      (c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored ∧ i ∉ c.chat.server)
    (hrcw : w.reconciles c.chat.peer = c.chat.reconciles) (hg : w.gaps = 1) (hm : w.spacesOf = r.spacesOf)
    {a : PageRec} (hk : a.entry.key.peer = c.chat.peer)
    (R : RecG log cur mine cl (OneHistory.Heard o c.peer) P (nextIdOf log) true c.history r.spacesOf a)
    {closed : Nat × Nat} {X : HStore} (K : CommitKind w a closed X)
    (xo : XOk r.spacesOf cur (MadeBy log P) (StillAt log P) cl c.history) :
    XOk r.spacesOf cur (MadeBy log P) (StillAt log P) cl X.raised := by
  have hheard : ∀ j, OneHistory.Heard o c.peer j ↔ (c.chat.peer, j) ∈ o.heard := by
    intro j; rw [oneChat_key hc]; rfl
  have hpg : ∀ j, j ∈ commitPage w a ↔ j ∈ a.ids ∧ ¬ (OneHistory.Heard o c.peer j ∧ j ∉ c.history.stored ∧ ¬ cur j) := by
    intro j
    simp only [commitPage, List.mem_filter, Bool.not_eq_true', hk]
    rw [hheard, ← x.srv]
    constructor
    · rintro ⟨h1, h2⟩
      refine ⟨h1, fun h3 => ?_⟩
      rw [(hdel j).mpr h3] at h2; cases h2
    · rintro ⟨h1, h2⟩
      refine ⟨h1, ?_⟩
      cases h4 : w.deleted.contains (c.chat.peer, j)
      · rfl
      · exact absurd ((hdel j).mp h4) h2
  have hu := x.acct rfl
  have hrc : w.reconciles a.entry.key.peer = true := by rw [hk, hrcw, x.rc]
  have hstore : w.store a.entry.key.peer = c.history := by rw [hk, hst]
  have hpage : a.gaps = 1 → ∀ i ∈ commitPage w a, i ∉ c.history.stored → cur i ∨ ¬ StillAt log P i :=
    fun hg1 i hi hs => by
      obtain ⟨hid, hn⟩ := (hpg i).mp hi
      rcases R.ids hg1 i hid with h1 | h1 | h1
      · exact Or.inl h1
      · by_cases hci : cur i
        · exact Or.inl hci
        · exact absurd ⟨h1, hs, hci⟩ hn
      · exact Or.inr h1
  have hgone : a.gaps = 1 → ∀ i, cur i → i ∉ a.gone.getD [] := fun hg1 i hi hgo => by
    cases hgo' : a.gone with
    | none => rw [hgo'] at hgo; cases hgo
    | some g' => rw [hgo'] at hgo; exact R.gone hg1 g' hgo' i hgo hi
  rw [← hm] at xo ⊢
  cases K with
  | validate hg1 =>
    rw [hg] at hg1
    rw [hstore]
    exact xo.validate (hgone hg1) (hpage hg1) hu
  | stale _ hok =>
    simp only [HistoryWorld.staleCloseOk, hrc, Bool.not_true, Bool.false_and] at hok; cases hok
  | fresh hg1 hok =>
    rw [hg] at hg1
    rw [fillToTop_conf hrc, hrc, Bool.not_true, hstore]
    obtain ⟨hsafe, hbnd, hJ1, hJ2, _, _⟩ := closeOk_facts hok
    have hok' := hok
    simp only [HistoryWorld.closeOk, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hok'
    obtain ⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, hcands⟩, _⟩, _⟩, _⟩ := hok'
    refine xo.fresh (threadTagSub w) (spacesOf_main w) hu (hgone hg1) (hpage hg1) ?_ ?_
    · intro i hi hmk hspi h1 h2
      by_cases hlt : i < a.next
      · right
        exact (hpg i).mpr ⟨R.window ⟨hsafe, hbnd⟩ i hi (hm ▸ hspi)
          (by simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]; omega) hlt, fun h' => h'.2.2 hi⟩
      · exact Or.inl (R.after hg1 i hi (by omega) hmk)
    · intro i hi hnc hun hncl hspi h1 h2
      rw [hrc] at hcands
      cases hcs : a.cands with
      | none => rw [hcs] at hcands; simp at hcands
      | some cs =>
        rw [hcs] at hcands
        simp only [Bool.not_true, Bool.false_or, List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true',
          Bool.and_eq_true, List.contains_iff_mem, Option.isSome_iff_exists] at hcands
        have hJ : inRange a.justified i = true := by
          simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]; omega
        have hgh : Ghost log cur cl P c.history i := ⟨hnc, hun, by rw [hu]; exact List.not_mem_nil, hncl⟩
        have hin := R.cands hg1 cs hcs i hi (hm ▸ hspi) hgh hJ
        rcases hcands i hin with h | ⟨hb', g', hgo⟩
        · simp only [inRange, Bool.and_eq_false_iff, decide_eq_false_iff_not] at h; omega
        · rw [hgo]; exact R.batch hg1 g' hgo i hb' hgh hi

end

/-- `AcctX` after a move of history's machine but a retag. -/
theorem acctX_plain {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} {d : HChoice}
    (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r) (xa : AcctX v.server r v.store.pts) {W : HistoryWorld}
    (hW : ((o.at r).project (oneChats r v.server)).next d = some W) (hmach : d.ofMachine = true)
    (hnr : ∀ peer id e, d ≠ .retag peer id e) :
    AcctX v.server (r.adoptHistories (oneChats r v.server) W) v.store.pts := by
  rcases stores_next hmach hW with hst | ⟨i, t, plan, rfl, _, hWe⟩ | ⟨peer, c, top, rfl, hc, ht, rfl⟩ |
      ⟨peer, sp', rfl, hspm, hcs, rfl⟩ | ⟨peer, id, e, rfl, _, _⟩
  · rw [adopt_quiet hst.1]; exact xa
  rotate_left
  · obtain ⟨c0, hc0, hcc, hpk⟩ := chat?_oneChat hc
    subst hcc
    have hs0 := project_store (o := o) hc0
    have B : OneWrite v o r (((o.at r).project (oneChats r v.server)).writeStore peer
        ((((o.at r).project (oneChats r v.server)).store peer).dialogTopAll ((o.at r).project (oneChats r v.server)).spacesOf
          c0.chat.reconciles false top)) c0
        (c0.history.dialogTopAll ((o.at r).project (oneChats r v.server)).spacesOf c0.chat.reconciles false top).raised := by
      refine ⟨hc0, ?_, fun e he hne => ?_, fun x => ?_, fun _ i hi => ?_⟩
      · rw [HistoryWorld.writeStore, store_setStore]; simp only [hpk, ↓reduceIte]; rw [← hpk, hs0]
      · have hne' : ¬ e.chat.peer = peer := fun h => hne (oneChats_uniq he hc0 (h.trans hpk.symm))
        rw [HistoryWorld.writeStore, store_setStore]; simp only [hne', ↓reduceIte]
        exact project_store (o := o) he
      · have htc : _ := (x.srv top).mp (listMax_mem ht)
        refine ⟨x.g.dialogTopAll _ _ htc (fun i hi => listMax_ge ht i ((x.srv i).mpr hi))
          (fun i hi => (x.L.real i (x.L.curMade i hi).2).1) (x.L.curMade top htc) (fun _ h => h.2),
          fun _ => False, commitShape_dialogTop _ _ htc, fun _ _ _ hs _ _ => hs.elim⟩
      · rw [dialogTop_unverified] at hi; exact hi
    refine acctX_write hv f g H B xa (fun x s0 => ?_)
    rw [project_spacesOf]
    exact s0.dialogTop ((x.srv top).mp (listMax_mem ht)) (fun i hi => listMax_ge ht i ((x.srv i).mpr hi)) _
  · obtain ⟨x0, hx0⟩ := Option.isSome_iff_exists.mp hcs
    obtain ⟨c0, hc0, hcc, hpk⟩ := chat?_oneChat hx0
    have hs0 := project_store (o := o) hc0
    have E := seedIn_mainEq c0.history sp'
    have B : OneWrite v o r (((o.at r).project (oneChats r v.server)).setStore peer
        ((((o.at r).project (oneChats r v.server)).store peer).seedIn sp')) c0 (c0.history.seedIn sp') := by
      refine ⟨hc0, ?_, fun e he hne => ?_, fun x => ?_, fun _ i hi => ?_⟩
      · rw [← hpk, store_setStore_same, hs0]
      · have hne' : e.chat.peer ≠ peer := fun h => hne (oneChats_uniq he hc0 (h.trans hpk.symm))
        rw [store_setStore_other _ _ hne']; exact project_store (o := o) he
      · refine ⟨ChatOk.congr x.g E, fun _ => False, ⟨fun i hi h0 => ?_, fun i _ hi => ?_, fun i _ _ hu hnu _ => ?_, ?_⟩,
          fun _ _ _ hs _ _ => hs.elim⟩
        · rw [E.stored] at hi; exact absurd hi h0
        · rw [E.stored]; exact hi
        · rw [E.unverified] at hnu; exact absurd hu hnu
        · rw [E.synced]; exact id
      · rw [E.unverified] at hi; exact hi
    exact acctX_write hv f g H B xa (fun _ s0 => s0.seedIn sp')
  · exact absurd rfl (hnr peer id e)
  generalize hw1 : ({ ((o.at r).project (oneChats r v.server)) with
    effects := ((o.at r).project (oneChats r v.server)).effects.eraseIdx i } : HistoryWorld) = w1 at hWe
  subst hWe
  rcases commit_cases w1 t plan with hst | ⟨a, ha, X, kind, hst⟩
  · rw [adopt_quiet (by rw [hst, ← hw1])]; exact xa
  have ha' : a ∈ o.world.answered := by rw [← hw1] at ha; exact ha
  obtain ⟨c0, hc0, hk⟩ := (M.ans a ha').1
  have hm : w1.spacesOf = r.spacesOf := by rw [← hw1]; rfl
  have B : OneWrite v o r (w1.commit t plan) c0 X.raised := by
    refine ⟨hc0, ?_, fun e he hne => ?_, fun x => ?_, fun hrc i hi => ?_⟩
    · rw [store_congr hst, HistoryWorld.writeStore, store_setStore]; simp only [hk, ↓reduceIte]
    · have hne' : ¬ e.chat.peer = a.entry.key.peer := fun h => hne (oneChats_uniq he hc0 (h.trans hk.symm))
      rw [store_congr hst, HistoryWorld.writeStore, store_setStore]; simp only [hne', ↓reduceIte]
      rw [← hw1]; exact project_store (o := o) he
    · exact commit_chat (w := w1) x hc0 (by rw [← hw1]; exact project_store (o := o) hc0)
        (by rw [← hw1]; exact project_deleted (o := o) hc0)
        (by rw [← hw1]; exact project_reconciles (o := o) hc0) (by rw [← hw1]; rfl)
        ha' hk.symm (x.recOf a hk.symm (K.each a ha')).ofBot kind
    · have hr : w1.reconciles a.entry.key.peer = true := by
        rw [← hk, ← hw1]; exact (project_reconciles (o := o) hc0).trans hrc
      have := commit_unverified kind hr i hi
      rw [← hk, ← hw1] at this; exact (project_store (o := o) hc0) ▸ this
  exact acctX_write hv f g H B xa (fun x s0 => commit_x x hc0 (by rw [← hw1]; exact project_store (o := o) hc0)
      (by rw [← hw1]; exact project_deleted (o := o) hc0) (by rw [← hw1]; exact project_reconciles (o := o) hc0)
      (by rw [← hw1]; rfl) hm hk.symm (x.recOf a hk.symm (K.each a ha')).ofBot kind s0)

/-- `AcctX` after a retag: its chat's by `XOk.retag`, every other chat's with the map alike on what it has and holds. -/
theorem acctX_retag {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore}
    (g : GInv v r) (H : HeardOk v o r) (xa : AcctX v.server r v.store.pts) {peer id : Nat} {e : MsgSpaces}
    {W : HistoryWorld} (hW : ((o.at r).project (oneChats r v.server)).next (.retag peer id e) = some W)
    (hj : o.joinClear r v.server (.retag peer id e) = true) :
    AcctX v.server { r.adoptHistories (oneChats r v.server) W with spaces := W.spaces } v.store.pts := by
  obtain ⟨shape, _, hsr⟩ := (inv_of_reachable hv).shape
  have gs := good_of_reachable hsr
  obtain ⟨hok, rfl⟩ := retag_next hW
  unfold OneHistory.joinClear at hj
  simp only [Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true, beq_iff_eq, Bool.not_eq_true'] at hj
  obtain ⟨⟨⟨⟨_, hj2⟩, _⟩, hj4⟩, _⟩ := hj
  generalize hw : (o.at r).project (oneChats r v.server) = w at hok ⊢
  have hf := retagOk_facts hok
  have hsome : (w.chat? peer).isSome = true := by
    cases hc : w.chat? peer with
    | none => have := hf.server; simp [HistoryWorld.serverIds, hc] at this
    | some _ => rfl
  obtain ⟨x0, hx0⟩ := Option.isSome_iff_exists.mp hsome
  rw [← hw] at hx0
  obtain ⟨c0, hc0, hcc, hpk⟩ := chat?_oneChat hx0
  have hs0 := project_store (o := o) hc0
  have E := joinSpaces_mainEq w c0.history id e
  generalize hW0 : w.writeStore peer ((w.store peer).joinSpaces id (w.joinedBy id e)) = W0
  have B : OneWrite v o r W0 c0 (c0.history.joinSpaces id (w.joinedBy id e)).raised := by
    subst hW0
    refine ⟨hc0, ?_, fun d hd hne => ?_, fun x => ?_, fun _ i hi => ?_⟩
    · rw [HistoryWorld.writeStore, ← hpk, store_setStore_same, ← hw, hs0]
    · have hne' : d.chat.peer ≠ peer := fun h => hne (oneChats_uniq hd hc0 (h.trans hpk.symm))
      rw [HistoryWorld.writeStore, store_setStore_other _ _ hne', ← hw]; exact project_store (o := o) hd
    · refine ⟨ChatG.raised (ChatOk.congr x.g E), fun _ => False,
        ⟨fun i hi h0 => ?_, fun i _ hi => ?_, fun i _ _ hu hnu _ => ?_, fun hs => ?_⟩, fun _ _ _ hs _ _ => hs.elim⟩
      · rw [raised_stored, E.stored] at hi; exact absurd hi h0
      · rw [raised_stored, E.stored]; exact hi
      · rw [raised_unverified, E.unverified] at hnu; exact absurd hu hnu
      · rw [← E.synced]; exact raised_synced_none hs
    · rw [raised_unverified, E.unverified] at hi; exact hi
  have hadopt : r.adoptHistories (oneChats r v.server) { W0 with spaces := (id, e) :: w.spaces } =
      r.adoptHistories (oneChats r v.server) W0 := by
    unfold RStore.adoptHistories; rfl
  have hwsp : w.spaces = r.spaces := by rw [← hw]; rfl
  rw [hadopt]
  generalize hA : r.adoptHistories (oneChats r v.server) W0 = rA
  have hS : rA.spaces = w.spaces := by rw [← hA]; exact (adoptHistories_spaces ..).trans hwsp.symm
  have hM : ∀ i, i ≠ id → ({ rA with spaces := (id, e) :: w.spaces } : RStore).spacesOf i = r.spacesOf i := fun i hi => by
    rw [spacesOf_retag _ hS, if_neg hi, RStore.spacesOf_congr (hS.trans hwsp)]
  have hid : id ∈ c0.history.stored := by
    have := hf.stored; rw [← hpk, ← hw, hs0] at this; exact this
  have hkey : histKey c0.peer = peer := by rw [← oneChat_key hc0, hpk]
  have hH : ∀ q, _root_.Proofs.histOf rA q = if q = c0.peer then (c0.history.joinSpaces id (w.joinedBy id e)).raised
      else _root_.Proofs.histOf r q := fun q => by rw [← hA]; exact B.histOf_eq q
  have hsrv : id ∈ c0.chat.server := by
    have := hf.server
    rw [← hw] at this
    simp only [HistoryWorld.serverIds, hx0, Option.map_some, Option.getD_some] at this
    rw [hcc]; exact this
  intro p hnc
  show XOk _ _ _ _ _ (rA.chat p).history
  rw [← histOf_notChannel _ hnc, hH p]
  by_cases hq : p = c0.peer
  · rw [if_pos hq]
    obtain ⟨p', hp', hc', rfl⟩ := (B.acct hq hnc)
    subst hc'
    have x := chatCtx_account hv f g H hp'
    exact (xa p'.toPeerId hnc).retag hid ((x.srv id).mp hsrv) hM w e
  · rw [if_neg hq, histOf_notChannel _ hnc]
    have hkp : histKey p ≠ peer := fun h => hq (histKey_inj (h.trans hkey.symm))
    refine (xa p hnc).congr fun i hi => ?_
    by_cases hii : i = id
    · subst hii
      rcases hi with hi | hi
      · exact absurd ((acctCur_iff _ _ _).mp hi) (acct_not_server hj2 hkp)
      · exact absurd hi (chat_not_stored hj4 hkp)
    · exact hM i hii

/-- `AcctX` after a move of history's machine. -/
theorem acctX_hs {v : World} (hv : Reachable v) (f : Fits v.server) {o o' : OneHistory} {r r' : RStore}
    {left : List Nat} {d : HChoice} (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r)
    (xa : AcctX v.server r v.store.pts) (hn : o.next r v.server left d = some (o', r')) :
    AcctX v.server r' v.store.pts := by
  obtain ⟨hmach, hjoin, hcase⟩ := oneNext_cases hn
  rcases hcase with ⟨_, rfl⟩ | ⟨W, hW, rfl, rfl⟩
  · exact xa
  by_cases hr : ∃ peer id e, d = .retag peer id e
  · obtain ⟨peer, id, e, rfl⟩ := hr
    exact acctX_retag hv f g H xa hW hjoin
  · have hnr : ∀ peer id e, d ≠ .retag peer id e := fun peer id e he => hr ⟨peer, id, e, he⟩
    rw [(oneInv_plain hv f g H M K hW hmach hnr).1, withSpaces_eq _ (adoptHistories_spaces ..)]
    exact acctX_plain hv f g H M K xa hW hmach hnr

end Proofs
