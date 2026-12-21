import Proofs.One.SpCommit

/-!
P outside the main history after a move of history's machine in the one world (phase C4k): `SpInv`, every account chat's
and every channel's, kept by each move (`spInv_hs`) as `oneInv_hs` keeps G: a write of one chat of the projection
(`OneWrite`) through the chat's own lemma, a retag through its chat's and, for every other chat, the map alike on what
the chat has and holds (`OneHistory.joinClear`: the id is no other chat's).
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- A chat that does not confirm alone raises a thread's fill mark. -/
theorem markAfter_false (s' s : HStore) (m : Nat → List Space) (sp : Space) (answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) : s'.markAfter s m sp false answer closed n₀ = s' := by
  unfold HStore.markAfter; split <;> simp

/-- A commit on a chat that confirms keeps its fill marks. -/
theorem commit_marks_conf {w : HistoryWorld} {a : PageRec} {closed : Nat × Nat} {X : HStore} (K : CommitKind w a closed X)
    (hrc : w.reconciles a.entry.key.peer = true) : X.raised.marks = (w.store a.entry.key.peer).marks := by
  rw [raised_marks]
  cases K with
  | validate _ => exact validateStoreAll_marks _ _ _ _ _
  | stale _ hok => simp only [HistoryWorld.staleCloseOk, hrc, Bool.not_true, Bool.false_and] at hok; cases hok
  | fresh _ _ =>
    rw [fillToTop_marks, reholeAfter_marks, hrc]
    unfold commitStoreIn; dsimp only
    rw [Bool.not_true, markAfter_false, closeFillIn_marks]; simp

/-- P over the same ids, listed otherwise. -/
theorem SpOk.ofMem {m : Nat → List Space} {S S' : List Nat} {h : HStore} (sp : SpOk m S h) (hS : ∀ i, i ∈ S ↔ i ∈ S') :
    SpOk m S' h :=
  ⟨fun sp' hsp i hi => sp.p sp' hsp i ((hS i).mpr hi),
    fun th => (sp.marks th).imp id (Or.imp id fun h1 h2 => h1 ((hS _).mpr h2))⟩

theorem ChatCtx.real {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry}
    {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool} (x : ChatCtx v o r c log cur mine cl P conf) :
    ∀ i ∈ c.chat.server, 0 < i ∧ i ≤ topId := fun i hi => by
  have := x.L.real i (x.L.curMade i ((x.srv i).mp hi)).2; omega

section
variable {v : World} {o : OneHistory} {r : RStore} {W : HistoryWorld} {c0 : OneChat} {X : HStore}

/-- A write of one chat of the projection, P kept of it by its own lemma: `SpInv` after it. -/
theorem spInv_write (hv : Reachable v) (f : Fits v.server) (g : GInv v r) (H : HeardOk v o r)
    (B : OneWrite v o r W c0 X) (sp : SpInv v r)
    (hX : ∀ {log : List LogEntry} {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool},
      ChatCtx v o r c0 log cur mine cl P conf → SpOk r.spacesOf c0.chat.server c0.history →
        SpOk r.spacesOf c0.chat.server X)
    (hmk : c0.chat.reconciles = true → X.marks = c0.history.marks) :
    SpInv v (r.adoptHistories (oneChats r v.server) W) := by
  have hsp := RStore.spacesOf_congr (adoptHistories_spaces r (oneChats r v.server) W)
  refine ⟨fun p => ?_, fun cs hcs => ?_⟩
  · rw [hsp]
    by_cases hpc : ∃ i, p = .channel i
    · obtain ⟨i, rfl⟩ := hpc
      rw [adopt_chat_channel]; exact sp.acct _
    have hnc : ∀ i, p ≠ .channel i := fun i he => hpc ⟨i, he⟩
    rw [← histOf_notChannel _ hnc]
    rcases B.histOf p with h | ⟨hq, h⟩
    · rw [h, histOf_notChannel _ hnc]; exact sp.acct p
    · obtain ⟨p', hp', rfl, rfl⟩ := B.acct hq hnc
      have x := chatCtx_account hv f g H hp'
      have hS : ∀ i, i ∈ (accountChat r v.server p').chat.server ↔ i ∈ acctIds v.server p'.toPeerId := fun i =>
        (x.srv i).trans (acctCur_iff _ _ _)
      obtain ⟨s0, m0⟩ := sp.acct p'.toPeerId
      rw [h]
      refine ⟨(hX x (s0.ofMem fun i => (hS i).symm)).ofMem hS, ?_⟩
      rw [hmk x.rc]; exact m0
  · rw [hsp]
    show SpOk _ _ (_root_.Proofs.histOf _ (.channel ⟨cs.id⟩))
    rcases B.histOf (.channel ⟨cs.id⟩) with h | ⟨hq, h⟩
    · rw [h]; exact sp.chan cs hcs
    · obtain ⟨rfl, _⟩ := B.chan hq
      have x := chatCtx_channel hv f g H hcs
      have hS : ∀ i, i ∈ (channelChat r v.server cs.id).chat.server ↔ i ∈ chanIds cs := fun i =>
        (x.srv i).trans (chanCur_iff _ _)
      rw [h]
      exact (hX x ((sp.chan cs hcs).ofMem fun i => (hS i).symm)).ofMem hS

end

/-- `SpInv` after a move of history's machine but a retag. -/
theorem spInv_plain {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} {d : HChoice}
    (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r) (sp : SpInv v r) {W : HistoryWorld}
    (hW : ((o.at r).project (oneChats r v.server)).next d = some W) (hmach : d.ofMachine = true)
    (hnr : ∀ peer id e, d ≠ .retag peer id e) :
    SpInv v (r.adoptHistories (oneChats r v.server) W) := by
  rcases stores_next hmach hW with hst | ⟨i, t, plan, rfl, _, hWe⟩ | ⟨peer, c, top, rfl, hc, ht, rfl⟩ |
      ⟨peer, sp', rfl, hspm, hcs, rfl⟩ | ⟨peer, id, e, rfl, _, _⟩
  · rw [adopt_quiet hst.1]; exact sp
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
    refine spInv_write hv f g H B sp (fun x s0 => ?_) (fun _ => by simp)
    rw [project_spacesOf]
    exact s0.dialogTop (RStore.spacesShape r) ht (fun i hi => (x.real i hi).1) (fun i hi => (x.real i hi).2)
      (fun i hi hle => (B.chat x).1.r1 ((x.srv i).mp hi) (x.real i hi).1 hle)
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
    exact spInv_write hv f g H B sp (fun _ s0 => s0.seedIn sp') (fun _ => seedIn_marks _ _)
  · exact absurd rfl (hnr peer id e)
  generalize hw1 : ({ ((o.at r).project (oneChats r v.server)) with
    effects := ((o.at r).project (oneChats r v.server)).effects.eraseIdx i } : HistoryWorld) = w1 at hWe
  subst hWe
  rcases commit_cases w1 t plan with hst | ⟨a, ha, X, kind, hst⟩
  · rw [adopt_quiet (by rw [hst, ← hw1])]; exact sp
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
  refine spInv_write hv f g H B sp (fun x s0 => commit_sp (w := w1) x hc0 (by rw [← hw1]; exact project_store (o := o) hc0)
      (by rw [← hw1]; exact project_deleted (o := o) hc0) (by rw [← hw1]; exact project_reconciles (o := o) hc0)
      (by rw [← hw1]; rfl) hm ha' hk.symm (x.recOf a hk.symm (K.each a ha')).ofBot kind s0) (fun hrc => ?_)
  have hr : w1.reconciles a.entry.key.peer = true := by
    rw [← hk, ← hw1]; exact (project_reconciles (o := o) hc0).trans hrc
  rw [commit_marks_conf kind hr, ← hk, ← hw1]
  exact congrArg HStore.marks (project_store (o := o) hc0)

/-! ### A retag -/

theorem lookup_mem_of {β : Type} {l : List (PeerId × β)} {a : PeerId} {b : β} (h : l.lookup a = some b) : (a, b) ∈ l := by
  induction l with
  | nil => cases h
  | cons x rest ih =>
    obtain ⟨k, y⟩ := x
    by_cases hk : a = k
    · subst hk; simp only [List.lookup, beq_self_eq_true] at h; cases h; exact List.mem_cons_self ..
    · have : (a == k) = false := by simpa using hk
      simp only [List.lookup, this] at h
      exact List.mem_cons_of_mem _ (ih h)

theorem lookup_mem_of_nat {β : Type} {l : List (Nat × β)} {a : Nat} {b : β} (h : l.lookup a = some b) : (a, b) ∈ l := by
  induction l with
  | nil => cases h
  | cons x rest ih =>
    obtain ⟨k, y⟩ := x
    by_cases hk : a = k
    · subst hk; simp only [List.lookup, beq_self_eq_true] at h; cases h; exact List.mem_cons_self ..
    · have : (a == k) = false := by simpa using hk
      simp only [List.lookup, this] at h
      exact List.mem_cons_of_mem _ (ih h)

/-- A chat's history the finer store holds no id of whose entry says so. -/
theorem chat_not_stored {r : RStore} {peer id : Nat}
    (hj : ∀ x ∈ r.chats, histKey x.1 = peer ∨ x.2.history.stored.contains id = false) {p : PeerId} (hp : histKey p ≠ peer) :
    id ∉ (r.chat p).history.stored := by
  unfold RStore.chat
  cases hl : r.chats.lookup p with
  | none => simp
  | some c =>
    rcases hj _ (lookup_mem_of hl) with h | h
    · exact absurd h hp
    · simpa using h

theorem channel_not_stored {r : RStore} {peer id : Nat}
    (hj : ∀ x ∈ r.channels, histKey (.channel ⟨x.1⟩) = peer ∨ x.2.history.stored.contains id = false) {ch : Nat}
    (hp : histKey (.channel ⟨ch⟩) ≠ peer) : id ∉ (r.channel ch).history.stored := by
  unfold RStore.channel
  cases hl : r.channels.lookup ch with
  | none => simp
  | some c =>
    rcases hj _ (lookup_mem_of_nat hl) with h | h
    · exact absurd h hp
    · simpa using h

theorem acct_not_server {s : Server} {peer id : Nat}
    (hj : ∀ st ∈ s.chats, histKey st.peer.toPeerId = peer ∨ (st.messages.any fun m => m.id == id) = false) {p : PeerId}
    (hp : histKey p ≠ peer) : id ∉ acctIds s p := by
  intro h
  simp only [acctIds, List.mem_flatMap, List.mem_filter, List.mem_map, beq_iff_eq] at h
  obtain ⟨st, ⟨hst, rfl⟩, m, hm, rfl⟩ := h
  rcases hj st hst with h | h
  · exact hp h
  · simp only [List.any_eq_false, beq_iff_eq] at h; exact h m hm rfl

theorem chan_not_server {s : Server} {peer id : Nat}
    (hj : ∀ c ∈ s.channels, histKey (.channel ⟨c.id⟩) = peer ∨ (c.messages.any fun m => m.id == id) = false)
    {c : ChannelState} (hc : c ∈ s.channels) (hp : histKey (.channel ⟨c.id⟩) ≠ peer) : id ∉ chanIds c := by
  intro h
  simp only [chanIds, List.mem_map] at h
  obtain ⟨m, hm, rfl⟩ := h
  rcases hj c hc with h | h
  · exact hp h
  · simp only [List.any_eq_false, beq_iff_eq] at h; exact h m hm rfl

/-- No account chat's id is a channel's. -/
theorem acctIds_channel {shape : Model.Shape} {s : Server} (g : Good shape s) (i : ChannelId) (x : Nat) :
    x ∉ acctIds s (.channel i) := by
  intro h
  simp only [acctIds, List.mem_flatMap, List.mem_filter, List.mem_map, beq_iff_eq] at h
  obtain ⟨st, ⟨hst, hp⟩, _⟩ := h
  have := g.noChannels st hst
  cases hq : st.peer <;> simp_all [Peer.toPeerId, Peer.isChannel]

section
variable {v : World} {o : OneHistory} {r : RStore} {W : HistoryWorld} {c0 : OneChat} {X : HStore}

/-- A write of one chat of the projection: the chat's history the write's, every other's as it was. -/
theorem OneWrite.histOf_eq (B : OneWrite v o r W c0 X) (q : PeerId) :
    _root_.Proofs.histOf (r.adoptHistories (oneChats r v.server) W) q =
      if q = c0.peer then X else _root_.Proofs.histOf r q := by
  rw [adopt_histOf]
  by_cases hq : q = c0.peer
  · subst hq; rw [find_peer B.mem, if_pos rfl]; exact B.self
  · rw [if_neg hq]
    cases hf : (oneChats r v.server).find? (·.peer == q) with
    | none => rfl
    | some d =>
      have hd := List.mem_of_find?_eq_some hf
      have hpq : d.peer = q := by simpa using List.find?_some hf
      have hne : d ≠ c0 := fun he => hq (he ▸ hpq.symm)
      dsimp only; rw [B.other d hd hne, ← hpq, oneChats_pre d hd]

end

/-- `SpInv` after a retag: its chat's by `SpOk.retag`, every other chat's with the map alike on what it has and holds. -/
theorem spInv_retag {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore}
    (g : GInv v r) (H : HeardOk v o r) (sp : SpInv v r) {peer id : Nat} {e : MsgSpaces}
    {W : HistoryWorld} (hW : ((o.at r).project (oneChats r v.server)).next (.retag peer id e) = some W)
    (hj : o.joinClear r v.server (.retag peer id e) = true) :
    SpInv v { r.adoptHistories (oneChats r v.server) W with spaces := W.spaces } := by
  obtain ⟨shape, _, hsr⟩ := (inv_of_reachable hv).shape
  have gs := good_of_reachable hsr
  obtain ⟨hok, rfl⟩ := retag_next hW
  unfold OneHistory.joinClear at hj
  simp only [Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true, beq_iff_eq, Bool.not_eq_true'] at hj
  obtain ⟨⟨⟨⟨_, hj2⟩, hj3⟩, hj4⟩, hj5⟩ := hj
  generalize hw : (o.at r).project (oneChats r v.server) = w at hok ⊢
  have hf := retagOk_facts hok
  have hsome : (w.chat? peer).isSome = true := by
    cases hc : w.chat? peer with
    | none => have := hf.server; simp [HistoryWorld.serverIds, hc] at this
    | some _ => rfl
  obtain ⟨x0, hx0⟩ := Option.isSome_iff_exists.mp hsome
  rw [← hw] at hx0
  obtain ⟨c0, hc0, _, hpk⟩ := chat?_oneChat hx0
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
  have hMid : ({ rA with spaces := (id, e) :: w.spaces } : RStore).spacesOf id = e.spaces := by
    rw [spacesOf_retag _ hS, if_pos rfl]
  have hjoin : ∀ sp' ∈ ({ rA with spaces := (id, e) :: w.spaces } : RStore).spacesOf id, sp' ∉ r.spacesOf id →
      sp' ∈ w.joinedBy id e := fun sp' h1 h2 => by
    rw [hMid] at h1
    have h2' : sp' ∉ w.spacesOf id := by rw [← hw]; exact h2
    simp only [HistoryWorld.joinedBy, List.mem_filter]
    exact ⟨h1, by simpa using h2'⟩
  have hid : id ∈ c0.history.stored := by
    have := hf.stored; rw [← hpk, ← hw, hs0] at this; exact this
  have hkey : histKey c0.peer = peer := by rw [← oneChat_key hc0, hpk]
  have hH : ∀ q, _root_.Proofs.histOf rA q = if q = c0.peer then (c0.history.joinSpaces id (w.joinedBy id e)).raised
      else _root_.Proofs.histOf r q := fun q => by rw [← hA]; exact B.histOf_eq q
  -- the retagged chat's P, from its own
  have own : ∀ {log : List LogEntry} {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool},
      ChatCtx v o r c0 log cur mine cl P conf → SpOk r.spacesOf c0.chat.server c0.history →
        SpOk ({ rA with spaces := (id, e) :: w.spaces } : RStore).spacesOf c0.chat.server
          (c0.history.joinSpaces id (w.joinedBy id e)).raised := fun x s0 =>
    s0.retag (fun i hi => (x.real i hi).1) (fun i hi => (x.real i hi).2) hid hM hjoin E
      (fun i hi hle => (B.chat x).1.r1 ((x.srv i).mp hi) (x.real i hi).1 hle)
  refine ⟨fun p => ?_, fun cs hcs => ?_⟩
  · show SpOk _ _ (rA.chat p).history ∧ (rA.chat p).history.marks = []
    by_cases hpc : ∃ i, p = .channel i
    · obtain ⟨i, rfl⟩ := hpc
      rw [← hA, adopt_chat_channel]
      exact ⟨spOk_nil.ofMem fun x => ⟨fun h => absurd h List.not_mem_nil, fun h => absurd h (acctIds_channel gs i x)⟩,
        (sp.acct _).2⟩
    have hnc : ∀ i, p ≠ .channel i := fun i he => hpc ⟨i, he⟩
    rw [← histOf_notChannel _ hnc, hH p]
    by_cases hq : p = c0.peer
    · rw [if_pos hq]
      obtain ⟨p', hp', hc', rfl⟩ := (B.acct hq hnc)
      subst hc'
      have x := chatCtx_account hv f g H hp'
      have hS' : ∀ i, i ∈ (accountChat r v.server p').chat.server ↔ i ∈ acctIds v.server p'.toPeerId := fun i =>
        (x.srv i).trans (acctCur_iff _ _ _)
      obtain ⟨s0, m0⟩ := sp.acct p'.toPeerId
      refine ⟨(own x (s0.ofMem fun i => (hS' i).symm)).ofMem hS', ?_⟩
      simp only [raised_marks, HStore.joinSpaces]; simp only [addFanAllIn_marks]; exact m0
    · rw [if_neg hq, histOf_notChannel _ hnc]
      have hkp : histKey p ≠ peer := fun h => hq (histKey_inj (h.trans hkey.symm))
      obtain ⟨s0, m0⟩ := sp.acct p
      refine ⟨s0.congr fun i hi => ?_, m0⟩
      by_cases hii : i = id
      · subst hii
        rcases hi with hi | hi
        · exact absurd hi (acct_not_server hj2 hkp)
        · exact absurd hi (chat_not_stored hj4 hkp)
      · exact hM i hii
  · show SpOk _ _ (_root_.Proofs.histOf rA (.channel ⟨cs.id⟩))
    rw [hH]
    by_cases hq : PeerId.channel ⟨cs.id⟩ = c0.peer
    · rw [if_pos hq]
      obtain ⟨rfl, _⟩ := B.chan hq
      have x := chatCtx_channel hv f g H hcs
      have hS' : ∀ i, i ∈ (channelChat r v.server cs.id).chat.server ↔ i ∈ chanIds cs := fun i =>
        (x.srv i).trans (chanCur_iff _ _)
      exact (own x ((sp.chan cs hcs).ofMem fun i => (hS' i).symm)).ofMem hS'
    · rw [if_neg hq]
      have hkp : histKey (.channel ⟨cs.id⟩) ≠ peer := fun h => hq (histKey_inj (h.trans hkey.symm))
      refine (sp.chan cs hcs).congr fun i hi => ?_
      by_cases hii : i = id
      · subst hii
        rcases hi with hi | hi
        · exact absurd hi (chan_not_server hj3 hcs hkp)
        · exact absurd hi (channel_not_stored hj5 hkp)
      · exact hM i hii

/-- `SpInv` after a move of history's machine. -/
theorem spInv_hs {v : World} (hv : Reachable v) (f : Fits v.server) {o o' : OneHistory} {r r' : RStore}
    {left : List Nat} {d : HChoice} (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r)
    (sp : SpInv v r) (hn : o.next r v.server left d = some (o', r')) : SpInv v r' := by
  obtain ⟨hmach, hjoin, hcase⟩ := oneNext_cases hn
  rcases hcase with ⟨_, rfl⟩ | ⟨W, hW, rfl, rfl⟩
  · exact sp
  by_cases hr : ∃ peer id e, d = .retag peer id e
  · obtain ⟨peer, id, e, rfl⟩ := hr
    exact spInv_retag hv f g H sp hW hjoin
  · have hnr : ∀ peer id e, d ≠ .retag peer id e := fun peer id e he => hr ⟨peer, id, e, he⟩
    rw [(oneInv_plain hv f g H M K hW hmach hnr).1, withSpaces_eq _ (adoptHistories_spaces ..)]
    exact spInv_plain hv f g H M K sp hW hmach hnr

end Proofs
