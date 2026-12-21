import Proofs.One.HistTop

/-!
History's commit in the one world (phase C4b.3b-2): the fill's commit, the stale close, the fill to the top and the
revalidation each write one chat of the projection, and keep of it G (`ChatG`) and what the app heard deleted
(`CommitShape`), over the composite lemmas of `ChatCommit`.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- A page's ids not deleted since, as the commit stores them. -/
def commitPage (w : HistoryWorld) (a : PageRec) : List Nat := a.ids.filter fun i => !w.deleted.contains (a.entry.key.peer, i)

/-- The ids a revalidation's confirmation found the server still has, as the commit settles them. -/
def commitFound (w : HistoryWorld) (a : PageRec) : List Nat :=
  (a.found.getD []).filter fun i => !w.deleted.contains (a.entry.key.peer, i) &&
    (w.store a.entry.key.peer).stored.contains i && !(a.gone.getD []).contains i

/-- The three stores a commit writes, before the anchor's raise. -/
inductive CommitKind (w : HistoryWorld) (a : PageRec) (closed : Nat × Nat) : HStore → Prop
  | validate : a.gaps = w.gaps →
      CommitKind w a closed
        (validateStoreAll w.spacesOf (w.store a.entry.key.peer) (commitPage w a) (a.gone.getD []) (commitFound w a))
  | stale : a.gaps ≠ w.gaps → w.staleCloseOk a closed = true →
      CommitKind w a closed (w.fillToTop a (commitPage w a) (staleStoreIn w.spacesOf a.entry.sp
        (!w.reconciles a.entry.key.peer) (w.store a.entry.key.peer) (commitPage w a) (commitPage w a) a.ids closed a.newest))
  | fresh : a.gaps = w.gaps → w.closeOk a closed = true →
      CommitKind w a closed (w.fillToTop a (commitPage w a) ((commitStoreIn w.spacesOf a.entry.sp
        (!w.reconciles a.entry.key.peer) (w.store a.entry.key.peer) (commitPage w a) (a.gone.getD []) a.ids closed
        a.newest).reholeAfter a.entry.sp (!w.reconciles a.entry.key.peer) a.justified closed []))

/-- A commit writes nothing, or one record's chat. -/
theorem commit_cases (w : HistoryWorld) (t : Token) (plan : Plan Token) :
    (w.commit t plan).stores = w.stores ∨
      ∃ a ∈ w.answered, ∃ X, CommitKind w a plan.closed X ∧
        (w.commit t plan).stores = (w.writeStore a.entry.key.peer X).stores := by
  unfold HistoryWorld.commit
  split
  · exact .inl rfl
  · rename_i a ha
    have hm : a ∈ w.answered := by
      obtain ⟨tok, _, hr⟩ := Option.bind_eq_some_iff.mp ha
      exact List.mem_of_find?_eq_some hr
    dsimp only
    split
    · split
      · exact .inl rfl
      · rename_i hg
        exact .inr ⟨a, hm, _, .validate (by simpa using hg), rfl⟩
    · split
      · rename_i hg
        split
        · rename_i hok
          exact .inr ⟨a, hm, _, .stale (by simpa using hg) hok, rfl⟩
        · exact .inl rfl
      · rename_i hg
        split
        · rename_i hok
          exact .inr ⟨a, hm, _, .fresh (by simpa using hg) hok, rfl⟩
        · exact .inl rfl

/-! ### The written chat -/

section
variable {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry} {cur mine cl : Nat → Prop}
  {P : Nat} {conf : Bool}

/-- The fresh commit of a page of the main history keeps G of its chat, whatever range it re-holes (C4k: the store
without its re-holes is the one P outside the main history is read off). -/
theorem commit_freshG (x : ChatCtx v o r c log cur mine cl P conf) (hc : c ∈ oneChats r v.server) {w : HistoryWorld}
    (hdel : ∀ i, w.deleted.contains (c.chat.peer, i) = true ↔
      (c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored ∧ i ∉ c.chat.server)
    (hrcw : w.reconciles c.chat.peer = c.chat.reconciles)
    {a : PageRec} (hk : a.entry.key.peer = c.chat.peer)
    (R : RecG log cur mine cl (OneHistory.Heard o c.peer) P (nextIdOf log) conf c.history r.spacesOf a)
    (hg1 : a.gaps = 1) {closed : Nat × Nat} (hok : w.closeOk a closed = true) (hsp : a.entry.sp = Space.main)
    (F : Nat × Nat) :
    ChatG log cur mine cl P (w.fillToTop a (commitPage w a) ((commitStoreIn w.spacesOf Space.main
      (!w.reconciles a.entry.key.peer) c.history (commitPage w a) (a.gone.getD []) a.ids closed a.newest).reholeAfter
        Space.main (!w.reconciles a.entry.key.peer) F closed [])).raised := by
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
  have hrc : w.reconciles a.entry.key.peer = conf := by rw [hk, hrcw, x.rc]
  have hok' := hok
  simp only [HistoryWorld.closeOk, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hok'
  obtain ⟨⟨⟨⟨⟨⟨⟨hsafe, hb⟩, hJ1⟩, hJ2⟩, hcands⟩, _⟩, hfp⟩, _⟩ := hok'
  have hghost : ∀ i ∈ c.history.stored, Ghost log cur cl P c.history i → closed.1 ≤ i → i ≤ closed.2 →
      i ∈ a.gone.getD [] := by
    intro i hi hgh h1 h2
    cases conf with
    | false =>
      obtain ⟨_, hmark⟩ := x.chan rfl
      obtain ⟨hcu, hs, hu, _⟩ := hgh
      rcases hmark i hi hs with h | h
      · exact absurd h hcu
      · exact absurd h hu
    | true =>
      rw [hrc] at hcands
      cases hcs : a.cands with
      | none => rw [hcs] at hcands; simp at hcands
      | some cs =>
        rw [hcs] at hcands
        simp only [Bool.not_true, Bool.false_or, List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true',
          Bool.and_eq_true, List.contains_iff_mem, Option.isSome_iff_exists] at hcands
        have hJ : inRange a.justified i = true := by
          simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]; omega
        have hin := R.cands hg1 cs hcs i hi (by rw [hsp]; exact RStore.main_mem_spacesOf r i) hgh hJ
        rcases hcands i hin with h | ⟨hb', g', hgo⟩
        · simp only [inRange, Bool.and_eq_false_iff, decide_eq_false_iff_not] at h; omega
        · rw [hgo]; exact R.batch hg1 g' hgo i hb' hgh hi
  have hlow : (!w.reconciles a.entry.key.peer) = true → ∀ i ∈ a.ids, closed.1 ≤ i := by
    intro hch
    simp only [Bool.not_eq_true'] at hch
    simp only [HistoryWorld.fromPage, Bool.or_eq_true, hch, Bool.false_eq_true, false_or, List.all_eq_true,
      decide_eq_true_eq] at hfp
    exact hfp
  have hmark : (!w.reconciles a.entry.key.peer) = true →
      ∀ i ∈ c.history.stored, StillAt log P i → cur i ∨ i ∈ c.history.unverified := by
    intro hch
    rw [hrc, Bool.not_eq_true'] at hch
    exact (x.chan hch).2
  exact ChatG.commitFresh x.g x.L R hg1 ⟨hsafe, hb⟩ hJ1 hJ2 hpg hghost w hsp (by rw [Bool.not_not]) hlow hmark _
    (RStore.main_mem_spacesOf r)

/-- What a commit writes of a chat of the projection: G of it, and what it is of the chat's history. -/
theorem commit_chat (x : ChatCtx v o r c log cur mine cl P conf) (hc : c ∈ oneChats r v.server) {w : HistoryWorld}
    (hst : w.store c.chat.peer = c.history)
    (hdel : ∀ i, w.deleted.contains (c.chat.peer, i) = true ↔
      (c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored ∧ i ∉ c.chat.server)
    (hrcw : w.reconciles c.chat.peer = c.chat.reconciles) (hg : w.gaps = 1)
    {a : PageRec} (ha : a ∈ o.world.answered) (hk : a.entry.key.peer = c.chat.peer)
    (R : RecG log cur mine cl (OneHistory.Heard o c.peer) P (nextIdOf log) conf c.history r.spacesOf a)
    {closed : Nat × Nat} {X : HStore} (K : CommitKind w a closed X) :
    ChatG log cur mine cl P X.raised ∧ ∃ sel, CommitShape log cur (OneHistory.Heard o c.peer) sel P c.history X.raised ∧
      HeardFactU log cur cl (OneHistory.Heard o c.peer) P c.history sel := by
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
  have hS : w.store a.entry.key.peer = c.history := by rw [hk, hst]
  have hrc : w.reconciles a.entry.key.peer = conf := by rw [hk, hrcw, x.rc]
  cases K with
  | validate hg1 =>
    rw [hg] at hg1
    rw [hS]
    have hfd : ∀ j ∈ commitFound w a, j ∈ a.found.getD [] ∧ j ∈ c.history.stored := by
      intro j hj
      simp only [commitFound, hS, List.mem_filter, Bool.and_eq_true, List.contains_iff_mem] at hj
      exact ⟨hj.1, hj.2.1.2⟩
    refine ⟨ChatG.validate x.g x.L R hg1 hpg hfd (x.heard a ha hk hg1) _, _, ?_, x.heard a ha hk hg1⟩
    obtain ⟨fs, fu, fsy, _⟩ := validateStore_facts c.history (commitPage w a) (a.gone.getD []) (commitFound w a)
    have E := validateStoreAll_mainEq w.spacesOf c.history (commitPage w a) (a.gone.getD []) (commitFound w a)
    refine commitShape_validate (G := a.gone.getD []) R hg1 hpg (fun i hi => ?_) hfd (fun i => ?_) (fun i => ?_) (fun h0 => ?_)
    · cases hgo : a.gone with
      | none => rw [hgo] at hi; cases hi
      | some g' => rw [hgo] at hi; exact R.gone hg1 g' hgo i hi
    · rw [raised_stored, E.stored]; exact fs i
    · rw [raised_unverified, E.unverified]; exact fu i
    · rw [← fsy, ← E.synced]; exact raised_synced_none h0
  | stale hg1 hok =>
    rw [hg] at hg1
    by_cases hspm : a.entry.sp ≠ Space.main
    · rw [hS]
      refine ⟨ChatG.staleOtherPage x.g x.L hspm (spacesOf_main w) (fun j hj _ => R.known j (.inl ((hpg j).mp hj).1))
        w _ closed, fun _ => False, ?_, fun _ _ _ h => h.elim⟩
      obtain ⟨fs, fu, fsy⟩ := staleOther_store c.history w hspm (commitPage w a) closed (!w.reconciles a.entry.key.peer)
        w.spacesOf
      refine commitShape_stale (fun j hj hh h0 => ?_) fs fu fsy _
      exact Classical.byContradiction fun hcu => ((hpg j).mp hj).2 ⟨hh, h0, hcu⟩
    have hsp : a.entry.sp = Space.main := Classical.not_not.mp hspm
    simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at hok
    obtain ⟨⟨⟨⟨⟨⟨⟨hnr, hsafe⟩, hb⟩, hJ1⟩, hJ2⟩, _⟩, hcn⟩, hfp⟩ := hok
    have hcf : conf = false := by rw [← hrc]; exact hnr
    subst hcf
    obtain ⟨_, hmark⟩ := x.chan rfl
    have hlow : ∀ i ∈ a.ids, closed.1 ≤ i := by
      simp only [HistoryWorld.fromPage, Bool.or_eq_true, hnr, Bool.false_eq_true, false_or, List.all_eq_true,
        decide_eq_true_eq] at hfp
      exact hfp
    rw [hS, hnr]
    have hpg' : ∀ j ∈ commitPage w a, j ∈ a.ids := fun j hj => ((hpg j).mp hj).1
    have hids : ∀ i ∈ a.ids, cur i → i ∈ commitPage w a := fun i hi hcu => (hpg i).mpr ⟨hi, fun h => h.2.2 hcu⟩
    rw [hsp]
    refine ⟨ChatG.commitStale x.g x.L R ⟨hsafe, hb⟩ hJ1 hJ2 hcn hlow hpg' hids w hsp hmark _ (RStore.main_mem_spacesOf r), fun _ => False, ?_,
      fun _ _ _ h => h.elim⟩
    obtain ⟨fs, fu, fsy⟩ := commitStale_store c.history w a (commitPage w a) closed hsp w.spacesOf
    refine commitShape_stale (fun j hj hh h0 => ?_) fs fu fsy _
    exact Classical.byContradiction fun hcu => ((hpg j).mp hj).2 ⟨hh, h0, hcu⟩
  | fresh hg1 hok =>
    rw [hg] at hg1
    have hGc : ∀ i ∈ a.gone.getD [], ¬ cur i := by
      intro i hi
      cases hgo : a.gone with
      | none => rw [hgo] at hi; cases hi
      | some g' => rw [hgo] at hi; exact R.gone hg1 g' hgo i hi
    by_cases hspm : a.entry.sp ≠ Space.main
    · rw [hS]
      have hpage : ∀ j ∈ commitPage w a, j ∉ c.history.stored → (StillAt log P j → cur j) ∧ (mine j ∧ Made log j) := by
        intro j hj hns
        obtain ⟨hid, hnd⟩ := (hpg j).mp hj
        refine ⟨fun hs => ?_, R.known j (.inl hid)⟩
        rcases R.ids hg1 j hid with h1 | h1 | h1
        · exact h1
        · exact Classical.byContradiction fun hc => hnd ⟨h1, hns, hc⟩
        · exact absurd hs h1
      refine ⟨ChatG.commitOtherPage x.g x.L hspm (spacesOf_main w) hpage hGc w _ closed, _, ?_, x.heard a ha hk hg1⟩
      obtain ⟨fs, fu, fsy⟩ := commitOther_store c.history w hspm (commitPage w a) (a.gone.getD []) closed
        (!w.reconciles a.entry.key.peer) w.spacesOf
      exact commitShape_fresh R hg1 hpg hGc fs fu fsy _
    have hsp : a.entry.sp = Space.main := Classical.not_not.mp hspm
    have G0 := commit_freshG x hc hdel hrcw hk R hg1 hok hsp a.justified
    rw [hS, hsp]
    refine ⟨G0, _, ?_, x.heard a ha hk hg1⟩
    obtain ⟨fs, fu, fsy⟩ := commitFresh_store c.history w a (commitPage w a) (a.gone.getD []) closed hsp
      (!w.reconciles a.entry.key.peer) w.spacesOf
    refine commitShape_fresh R hg1 hpg (fun i hi => ?_) fs fu fsy _
    cases hgo : a.gone with
    | none => rw [hgo] at hi; cases hi
    | some g' => rw [hgo] at hi; exact R.gone hg1 g' hgo i hi

end

/-- On a chat that confirms, a commit marks nothing unverified. -/
theorem commit_unverified {w : HistoryWorld} {a : PageRec} {closed : Nat × Nat} {X : HStore} (K : CommitKind w a closed X)
    (hrc : w.reconciles a.entry.key.peer = true) :
    ∀ i ∈ X.raised.unverified, i ∈ (w.store a.entry.key.peer).unverified := by
  intro i hi
  cases K with
  | validate _ =>
    rw [raised_unverified, (validateStoreAll_mainEq _ _ _ _ _).unverified] at hi
    exact (((validateStore_facts _ _ _ _).2.1 i).mp hi).1
  | stale _ hok =>
    simp only [HistoryWorld.staleCloseOk, hrc, Bool.not_true, Bool.false_and] at hok; cases hok
  | fresh _ _ =>
    by_cases hsp : a.entry.sp = Space.main
    · rw [hsp] at hi
      exact (((commitFresh_store _ w a _ _ closed hsp _ _).2.1 i).mp hi).1
    · exact (((commitOther_store _ w hsp _ _ closed _ _).2.1 i).mp hi).1

/-! ### The finer store after one chat's write -/

theorem CommitShape.refl {log : List LogEntry} {cur heard sel : Nat → Prop} {P : Nat} (h : HStore) :
    CommitShape log cur heard sel P h h :=
  ⟨fun _ hi h0 => absurd hi h0, fun _ _ hi => hi, fun _ _ _ hu hnu _ => absurd hu hnu, id⟩

/-- A move's write of one chat `c0` of the projection: its store `X`; every other chat's unchanged. -/
structure OneWrite (v : World) (o : OneHistory) (r : RStore) (W : HistoryWorld) (c0 : OneChat) (X : HStore) : Prop where
  mem : c0 ∈ oneChats r v.server
  self : W.store c0.chat.peer = X
  other : ∀ d ∈ oneChats r v.server, d ≠ c0 → W.store d.chat.peer = d.history
  chat : ∀ {log : List LogEntry} {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool},
    ChatCtx v o r c0 log cur mine cl P conf →
      ChatG log cur mine cl P X ∧ ∃ sel, CommitShape log cur (OneHistory.Heard o c0.peer) sel P c0.history X ∧
        HeardFactU log cur cl (OneHistory.Heard o c0.peer) P c0.history sel
  unv : c0.chat.reconciles = true → ∀ i ∈ X.unverified, i ∈ c0.history.unverified

section
variable {v : World} {o : OneHistory} {r : RStore} {W : HistoryWorld} {c0 : OneChat} {X : HStore}

theorem OneWrite.histOf (B : OneWrite v o r W c0 X) (q : PeerId) :
    _root_.Proofs.histOf (r.adoptHistories (oneChats r v.server) W) q = _root_.Proofs.histOf r q ∨
      (q = c0.peer ∧ _root_.Proofs.histOf (r.adoptHistories (oneChats r v.server) W) q = X) := by
  rw [adopt_histOf]
  cases hf : (oneChats r v.server).find? (·.peer == q) with
  | none => exact .inl rfl
  | some d =>
    have hd := List.mem_of_find?_eq_some hf
    have hq : d.peer = q := by simpa using List.find?_some hf
    by_cases he : d = c0
    · subst he; exact .inr ⟨hq.symm, B.self⟩
    · left; dsimp only; rw [B.other d hd he, ← hq, oneChats_pre d hd]

theorem histOf_notChannel (x : RStore) {p : PeerId} (hp : ∀ i, p ≠ .channel i) :
    _root_.Proofs.histOf x p = (x.chat p).history := by
  cases p with
  | channel i => exact absurd rfl (hp i)
  | user _ => rfl
  | chat _ => rfl

theorem account_notChannel {shape : Model.Shape} {p : Model.Peer} (hp : p ∈ shape.accountChats) :
    ∀ i, p.toPeerId ≠ .channel i := by
  intro i he
  have := shape_chat_not_self hp
  cases p with
  | user _ => simp [Peer.toPeerId] at he
  | chat _ => simp [Peer.toPeerId] at he
  | channel _ => unfold Shape.accountChats at hp; simp at hp
  | selfUser => exact this rfl

/-- The written chat is the account's chat `p`. -/
theorem OneWrite.acct (B : OneWrite v o r W c0 X) {q : PeerId} (hq : q = c0.peer) (hnc : ∀ i, q ≠ .channel i) :
    ∃ p ∈ v.server.shape.accountChats, c0 = accountChat r v.server p ∧ q = p.toPeerId := by
  rcases oneChats_cases B.mem with ⟨_, p, hp, rfl⟩ | ⟨ch, _, _, rfl⟩
  · exact ⟨p, hp, rfl, hq⟩
  · exact absurd hq (hnc ⟨ch⟩)

/-- The written chat is the channel `ch`. -/
theorem OneWrite.chan (B : OneWrite v o r W c0 X) {ch : Nat} (hq : PeerId.channel ⟨ch⟩ = c0.peer) :
    c0 = channelChat r v.server ch ∧ (r.channelStates.lookup ch).isSome = true := by
  rcases oneChats_cases B.mem with ⟨_, p, hp, rfl⟩ | ⟨ch', _, hl, rfl⟩
  · exact absurd hq.symm (account_notChannel hp ⟨ch⟩)
  · simp only [channelChat, PeerId.channel.injEq, ChannelId.mk.injEq] at hq
    subst hq; exact ⟨rfl, hl⟩

theorem storedPts_adopt (r : RStore) (L : List OneChat) (W : HistoryWorld) (ch : Nat) :
    storedPts (r.adoptHistories L W) ch = storedPts r ch := by
  unfold storedPts; rw [(adoptHistories_same r L W).channelStates]

theorem gInv_write (hv : Reachable v) (f : Fits v.server) (g : GInv v r) (H : HeardOk v o r)
    (B : OneWrite v o r W c0 X) : GInv v (r.adoptHistories (oneChats r v.server) W) := by
  refine ⟨fun p => ?_, fun cs hcs => ?_⟩
  · by_cases hpc : ∃ i, p = .channel i
    · obtain ⟨i, rfl⟩ := hpc
      rw [adopt_chat_channel]; exact g.acct _
    have hnc : ∀ i, p ≠ .channel i := fun i he => hpc ⟨i, he⟩
    rw [← histOf_notChannel _ hnc]
    rcases B.histOf p with h | ⟨hq, h⟩
    · rw [h, histOf_notChannel _ hnc]; exact g.acct p
    · obtain ⟨p', hp', rfl, rfl⟩ := B.acct hq hnc
      obtain ⟨G', _, S, _⟩ := B.chat (chatCtx_account hv f g H hp')
      rw [h]; exact ⟨G', (g.acct _).2.commit S⟩
  · have hst := (adoptHistories_same r (oneChats r v.server) W).channelStates
    show ChanOk cs _ (_root_.Proofs.histOf _ (.channel ⟨cs.id⟩)) ∧
      (_ → (_root_.Proofs.histOf _ (.channel ⟨cs.id⟩)).stored = [])
    rw [storedPts_adopt, hst]
    rcases B.histOf (.channel ⟨cs.id⟩) with h | ⟨hq, h⟩
    · rw [h]; exact g.chan cs hcs
    · obtain ⟨rfl, hl⟩ := B.chan hq
      have x := chatCtx_channel hv f g H hcs
      obtain ⟨G', _, S, Hf⟩ := B.chat x
      obtain ⟨_, hmark⟩ := x.chan rfl
      have o0 := (g.chan cs hcs).1
      rw [h]
      refine ⟨⟨G', fun hs => o0.root (S.synced hs), S.marked Hf hmark⟩, fun hn => ?_⟩
      rw [hn] at hl; cases hl

theorem heardOk_write {o' : OneHistory} (hh : o'.heard = o.heard)
    (hsub : ∀ a ∈ o'.world.answered, a ∈ o.world.answered) (hv : Reachable v) (f : Fits v.server)
    (g : GInv v r) (H : HeardOk v o r) (B : OneWrite v o r W c0 X) :
    HeardOk v o' (r.adoptHistories (oneChats r v.server) W) := by
  refine ⟨fun p hp => ?_, fun a ha hg p hp hk i hi hhd hs hgh => ?_, fun cs hcs i hi => ?_,
    fun p hp i hhd => H.made p hp i (by rw [heard_congr hh] at hhd; exact hhd)⟩
  · have hnc := account_notChannel hp
    rw [← histOf_notChannel _ hnc]
    rcases B.histOf p.toPeerId with h | ⟨hq, h⟩
    · rw [h, histOf_notChannel _ hnc]; exact H.acct p hp
    · obtain ⟨p', hp', rfl, he⟩ := B.acct hq hnc
      rw [h]
      have hu := B.unv rfl
      have h0 : (r.chat p'.toPeerId).history.unverified = [] := H.acct p' hp'
      cases hX : X.unverified with
      | nil => rfl
      | cons j _ =>
        have := hu j (by rw [hX]; exact List.mem_cons_self ..)
        simp only [accountChat, h0] at this; cases this
  · rw [heard_congr hh] at hhd
    have ha' := hsub a ha
    have hnc := account_notChannel hp
    rw [← histOf_notChannel _ hnc] at hs hgh
    rcases B.histOf p.toPeerId with h | ⟨hq, h⟩
    · rw [h, histOf_notChannel _ hnc] at hs hgh; exact H.recs a ha' hg p hp hk i hi hhd hs hgh
    · obtain ⟨p', hp', rfl, he⟩ := B.acct hq hnc
      have x := chatCtx_account hv f g H hp'
      obtain ⟨_, _, S, Hf⟩ := B.chat x
      rw [h] at hs hgh
      rw [he] at hhd hgh hk
      by_cases h0 : i ∈ (r.chat p'.toPeerId).history.stored
      · obtain ⟨_, hgh0⟩ := S.ghost (fun j _ hu => by rw [x.acct rfl] at hu; cases hu) i hs hgh
        exact H.recs a ha' hg p' hp' hk i hi hhd h0 hgh0
      · exact hgh.1 ((S.fresh i hs h0).1 hhd)
  · rw [heard_congr hh] at hi
    obtain ⟨hdel, hrec⟩ := H.chan cs hcs i hi
    refine ⟨hdel, fun a ha hg hk hsel hs hst => ?_⟩
    have ha' := hsub a ha
    rw [storedPts_adopt] at hst
    change i ∈ (_root_.Proofs.histOf _ (.channel ⟨cs.id⟩)).stored at hs
    rcases B.histOf (.channel ⟨cs.id⟩) with h | ⟨hq, h⟩
    · rw [h] at hs; exact hrec a ha' hg hk hsel hs hst
    · obtain ⟨rfl, _⟩ := B.chan hq
      have x := chatCtx_channel hv f g H hcs
      obtain ⟨_, _, S, _⟩ := B.chat x
      rw [h] at hs
      by_cases h0 : i ∈ (r.channel cs.id).history.stored
      · exact hrec a ha' hg hk hsel h0 hst
      · exact x.gone rfl i hi ((S.fresh i hs h0).1 hi)

theorem recordOk_write {o' : OneHistory} (hh : o'.heard = o.heard) (hv : Reachable v) (f : Fits v.server)
    (g : GInv v r) (H : HeardOk v o r) (B : OneWrite v o r W c0 X) {a : PageRec} (K : RecordOk v o r a) :
    RecordOk v o' (r.adoptHistories (oneChats r v.server) W) a := by
  rcases K with ⟨p, hp, hk, R⟩ | ⟨cs, hcs, hk, R⟩
  · refine .inl ⟨p, hp, hk, ?_⟩
    unfold AcctRec at R ⊢
    rw [heard_congr hh, RStore.spacesOf_congr (adoptHistories_spaces ..)]
    have hnc := account_notChannel hp
    rw [← histOf_notChannel _ hnc]
    rcases B.histOf p.toPeerId with h | ⟨hq, h⟩
    · rw [h, histOf_notChannel _ hnc]; exact R
    · obtain ⟨p', hp', rfl, he⟩ := B.acct hq hnc
      have x := chatCtx_account hv f g H hp'
      obtain ⟨_, _, S, Hf⟩ := B.chat x
      rw [h]; rw [he] at R ⊢; exact S.record (fun j _ hu => by rw [x.acct rfl] at hu; cases hu) R
  · refine .inr ⟨cs, hcs, hk, ?_⟩
    unfold ChanRec at R ⊢
    rw [heard_congr hh, storedPts_adopt, RStore.spacesOf_congr (adoptHistories_spaces ..)]
    show RecG _ _ _ _ _ _ _ _ (_root_.Proofs.histOf _ (.channel ⟨cs.id⟩)) _ a
    rcases B.histOf (.channel ⟨cs.id⟩) with h | ⟨hq, h⟩
    · rw [h]; exact R
    · obtain ⟨rfl, _⟩ := B.chan hq
      have x := chatCtx_channel hv f g H hcs
      obtain ⟨_, _, S, Hf⟩ := B.chat x
      rw [h]; exact S.record Hf R

end

/-! ### The page records after a move of history's machine -/

/-- Every record after a move: one before it, its ids, epoch and entry kept, or a page just answered, of server ids. -/
theorem answered_cases {o : OneHistory} {L : List OneChat} {d : HChoice} {W : HistoryWorld}
    (hW : (o.project L).next d = some W) (hm : d.ofMachine = true) :
    ∀ a' ∈ W.answered, (∃ a ∈ o.world.answered, a'.ids = a.ids ∧ a'.gaps = a.gaps ∧ a'.entry = a.entry ∧
        (a'.found = a.found ∨ ∀ j ∈ a'.found.getD [], j ∈ (o.project L).serverIds a'.entry.key.peer)) ∨
      ∃ q ∈ o.world.requests, a'.entry = q.2.1 ∧ (∀ i ∈ a'.ids, i ∈ (o.project L).serverIn q.2.1.key.peer q.2.1.sp) ∧
        a'.found = none := by
  have same : ∀ {W' : HistoryWorld}, (∀ a ∈ W'.answered, a ∈ o.world.answered) → ∀ a' ∈ W'.answered,
      (∃ a ∈ o.world.answered, a'.ids = a.ids ∧ a'.gaps = a.gaps ∧ a'.entry = a.entry ∧
        (a'.found = a.found ∨ ∀ j ∈ a'.found.getD [], j ∈ (o.project L).serverIds a'.entry.key.peer)) ∨
      ∃ q ∈ o.world.requests, a'.entry = q.2.1 ∧ (∀ i ∈ a'.ids, i ∈ (o.project L).serverIn q.2.1.key.peer q.2.1.sp) ∧
        a'.found = none :=
    fun h a' ha' => .inl ⟨a', h a' ha', rfl, rfl, rfl, .inl rfl⟩
  have setR : ∀ {r0 r1 : PageRec}, r0 ∈ o.world.answered → r1.ids = r0.ids → r1.gaps = r0.gaps → r1.entry = r0.entry →
      (r1.found = r0.found ∨ ∀ j ∈ r1.found.getD [], j ∈ (o.project L).serverIds r1.entry.key.peer) →
      ∀ a' ∈ ((o.project L).setRecord r1).answered,
      (∃ a ∈ o.world.answered, a'.ids = a.ids ∧ a'.gaps = a.gaps ∧ a'.entry = a.entry ∧
        (a'.found = a.found ∨ ∀ j ∈ a'.found.getD [], j ∈ (o.project L).serverIds a'.entry.key.peer)) ∨
      ∃ q ∈ o.world.requests, a'.entry = q.2.1 ∧ (∀ i ∈ a'.ids, i ∈ (o.project L).serverIn q.2.1.key.peer q.2.1.sp) ∧
        a'.found = none := by
    intro r0 r1 h0 h1 h2 h3 h4 a' ha'
    rcases setRecord_mem ha' with rfl | ha'
    · exact .inl ⟨r0, h0, h1, h2, h3, h4⟩
    · exact .inl ⟨a', ha', rfl, rfl, rfl, .inl rfl⟩
  cases d with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨x, hx, rfl⟩ := hW
    cases x with
    | send t e b => exact same fun a h => h
    | startTimer t y => exact same fun a h => h
    | cancel t => exact same fun a h => h
    | commit t plan =>
      simp only [HistoryWorld.performEffect]
      exact same fun a h => commit_answered_sub { (o.project L) with effects := (o.project L).effects.eraseIdx i } t plan a h
    | readCandidates t e closed y content =>
      simp only [HistoryWorld.performEffect]
      split
      · rename_i r0 hr
        cases content with
        | none => cases hr
        | some cc => exact setR (List.mem_of_find?_eq_some hr) rfl rfl rfl (.inl rfl)
      · exact same fun a h => h
    | confirm t e batch content =>
      simp only [HistoryWorld.performEffect]
      split
      · rename_i r0 hr
        cases content with
        | none => cases hr
        | some cc => exact setR (List.mem_of_find?_eq_some hr) rfl rfl rfl (.inl rfl)
      · exact same fun a h => h
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨⟨t, e, b, sg⟩, hq, rfl⟩ := hW
    intro a' ha'
    simp only [List.mem_append, List.mem_singleton] at ha'
    rcases ha' with ha' | rfl
    · exact .inl ⟨a', ha', rfl, rfl, rfl, .inl rfl⟩
    · exact .inr ⟨_, List.mem_of_getElem? (filter_some hq).1, rfl, fun j hj => pageOf_sub hj, rfl⟩
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨⟨t, content, peer, batch⟩, hq, rfl⟩ := hW
    dsimp only
    split
    · rename_i r0 hr
      cases content with
      | none => cases hr
      | some cc =>
        refine setR (List.mem_of_find?_eq_some hr) rfl rfl rfl (.inr fun j hj => ?_)
        simp only [Option.getD_some, List.mem_filter] at hj
        rw [hr] at hj
        simpa using hj.2
    · exact same fun a h => h
  | fail i | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨⟨_, _, _, _⟩, _, rfl⟩ := hW
    exact same fun a h => h
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨_, _, rfl⟩ := hW
    exact same fun a h => h
  | deliver i =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hW
      exact same fun a h => by rw [feed_answered] at h; exact h
    · cases hW
  | want peer sp | validate peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · obtain ⟨_, _, hW⟩ := Option.bind_eq_some_iff.mp hW
      split at hW
      · cases hW
      · cases hW; exact same fun a h => by rw [feed_answered] at h; exact h
    · cases hW
  | link peer sp id =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · split at hW
      · cases hW
      · cases hW; exact same fun a h => by rw [feed_answered] at h; exact h
    · cases hW
  | unwant | unvalidate | unlink =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hW
    exact same fun a h => by rw [feed_answered] at h; exact h
  | viewOn peer sp | viewOff peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW <;> cases hW <;> exact same fun a h => h
  | dialogTop peer ns =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨c, _, hW⟩ := Option.bind_eq_some_iff.mp hW
    obtain ⟨top, _, rfl⟩ := Option.map_eq_some_iff.mp hW
    exact same fun a h => h
  | seed peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · cases hW
    · cases hW; exact same fun a h => h
  | retag peer id e =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · cases hW; exact same fun a h => h
    · cases hW
  | _ => simp [HChoice.ofMachine] at hm

/-! ### One move of history's machine -/

theorem HeardOk.congr {v : World} {o o' : OneHistory} {r : RStore} (H : HeardOk v o r) (hh : o'.heard = o.heard)
    (ha : ∀ a ∈ o'.world.answered, a ∈ o.world.answered) : HeardOk v o' r :=
  ⟨H.acct, fun a h hg p hp hk i hi hhd => H.recs a (ha a h) hg p hp hk i hi (by rw [heard_congr hh] at hhd; exact hhd),
    fun c hc i hhd =>
      let ⟨d, k⟩ := H.chan c hc i (by rw [heard_congr hh] at hhd; exact hhd)
      ⟨d, fun a h => k a (ha a h)⟩,
    fun p hp i hhd => H.made p hp i (by rw [heard_congr hh] at hhd; exact hhd)⟩

/-- A channel's id the app heard deleted is none of the server's ids the projection gives its chat. -/
theorem chan_heard_server {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore}
    (g : GInv v r) (H : HeardOk v o r) {cs : ChannelState} (hcs : cs ∈ v.server.channels) {c0 : OneChat}
    (hc0 : c0 ∈ oneChats r v.server) (hk : c0.chat.peer = histKey (.channel ⟨cs.id⟩)) {i : Nat}
    (hh : OneHistory.Heard o (.channel ⟨cs.id⟩) i) (hi : i ∈ c0.chat.server) : False := by
  rcases oneChats_cases hc0 with ⟨_, p, hp, rfl⟩ | ⟨ch, _, _, rfl⟩
  · exact accountKey_ne hp cs.id hk
  · have : ch = cs.id := channelKey_inj hk
    subst this
    have x := chatCtx_channel hv f g H hcs
    exact x.gone rfl i hh ((x.srv i).mp hi)

/-- A move of history's machine that writes no store. -/
theorem heardOk_quiet {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} {d : HChoice}
    (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) {W : HistoryWorld}
    (hW : ((o.at r).project (oneChats r v.server)).next d = some W) (hm : d.ofMachine = true) :
    HeardOk v { o with world := machineOnly W } r := by
  refine ⟨H.acct, fun a' ha' hg p hp hk i hi hhd hs hgh => ?_, fun c hc i hhd => ?_, H.made⟩
  · have onSrv : ∀ c ∈ oneChats r v.server, c.chat.peer = histKey p.toPeerId → i ∈ c.chat.server → False := by
      intro c hc hkp hsi
      rcases oneChats_cases hc with ⟨_, p', hp', rfl⟩ | ⟨ch, _, _, rfl⟩
      · have : p' = p := toPeerId_inj (shape_chat_not_self hp') (shape_chat_not_self hp) (histKey_inj hkp)
        subst this
        exact hgh.1 (((chatCtx_account hv f g H hp').srv i).mp hsi)
      · exact absurd hkp.symm (accountKey_ne hp ch)
    rcases answered_cases hW hm a' ha' with ⟨a, ha, hids, hgs, hen, hfd⟩ | ⟨q, hq, hen, hsrv, hfn⟩
    · rw [hgs] at hg; rw [hen] at hk
      rcases hi with h1 | h1
      · rw [hids] at h1; exact H.recs a ha hg p hp hk i (.inl h1) hhd hs hgh
      rcases hfd with h2 | h2
      · rw [h2] at h1; exact H.recs a ha hg p hp hk i (.inr h1) hhd hs hgh
      · obtain ⟨⟨c0, hc0, hck⟩, _⟩ := M.ans a ha
        have hj := h2 i h1
        rw [hen, ← hck, project_serverIds hc0] at hj
        exact onSrv c0 hc0 (hck.trans hk) hj
    · rcases hi with h1 | h1
      · obtain ⟨⟨c, hc, hck⟩, hsp⟩ := M.req q hq
        have hsi := hsrv i h1
        rw [← hck, project_serverIn_any hc] at hsi; replace hsi := (List.mem_filter.mp hsi).1
        exact onSrv c hc (by rw [hck, ← hen, hk]) hsi
      · rw [hfn] at h1; cases h1
  obtain ⟨hdel, hrec⟩ := H.chan c hc i hhd
  refine ⟨hdel, fun a' ha' hg hk hsel hs hst => ?_⟩
  rcases answered_cases hW hm a' ha' with ⟨a, ha, hids, hgs, hen, hfd⟩ | ⟨q, hq, hen, hsrv, hfn⟩
  · rw [hgs] at hg
    have hk' : a.entry.key.peer = histKey (.channel ⟨c.id⟩) := by rw [← hen]; exact hk
    rcases hsel with h1 | h1
    · rw [hids] at h1; exact hrec a ha hg hk' (.inl h1) hs hst
    rcases hfd with h2 | h2
    · rw [h2] at h1; exact hrec a ha hg hk' (.inr h1) hs hst
    · obtain ⟨⟨c0, hc0, hck⟩, _⟩ := M.ans a ha
      have hj := h2 i h1
      rw [hen, ← hck, project_serverIds hc0] at hj
      exact chan_heard_server hv f g H hc hc0 (hck.trans hk') hhd hj
  · rcases hsel with h1 | h1
    · obtain ⟨⟨c0, hc0, hck⟩, hsp⟩ := M.req q hq
      have hsi := hsrv i h1
      rw [← hck, project_serverIn_any hc0] at hsi; replace hsi := (List.mem_filter.mp hsi).1
      exact chan_heard_server hv f g H hc hc0 (hck.trans (hen.symm ▸ hk)) hhd hsi
    · rw [hfn] at h1; cases h1

theorem chat?_oneChat {r : RStore} {server : Server} {o : OneHistory} {k : Nat} {x : HChat}
    (h : ((o.at r).project (oneChats r server)).chat? k = some x) : ∃ c ∈ oneChats r server, c.chat = x ∧ c.chat.peer = k := by
  simp only [HistoryWorld.chat?, OneHistory.project] at h
  have hm := List.mem_of_find?_eq_some h
  have hk := List.find?_some h
  obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hm
  exact ⟨c, hc, rfl, by simpa using hk⟩

theorem store_congr {w w' : HistoryWorld} (h : w.stores = w'.stores) (q : Nat) : w.store q = w'.store q := by
  simp only [HistoryWorld.store, h]

/-- G, what the app heard deleted and the page records after a move of history's machine but a retag: the finer
store's map as it was (phase C4k; `HistRetag` takes the retag). -/
theorem oneInv_plain {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} {d : HChoice}
    (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r) {W : HistoryWorld}
    (hW : ((o.at r).project (oneChats r v.server)).next d = some W) (hmach : d.ofMachine = true)
    (hnr : ∀ peer id e, d ≠ .retag peer id e) :
    W.spaces = r.spaces ∧ GInv v (r.adoptHistories (oneChats r v.server) W) ∧
      HeardOk v { o with world := machineOnly W } (r.adoptHistories (oneChats r v.server) W) ∧
      RecordsOk v { o with world := machineOnly W } (r.adoptHistories (oneChats r v.server) W) := by
  have quiet : W.stores = ((o.at r).project (oneChats r v.server)).stores →
      GInv v (r.adoptHistories (oneChats r v.server) W) ∧
      HeardOk v { o with world := machineOnly W } (r.adoptHistories (oneChats r v.server) W) ∧
      RecordsOk v { o with world := machineOnly W } (r.adoptHistories (oneChats r v.server) W) := by
    intro hst
    rw [adopt_quiet hst]
    exact ⟨g, heardOk_quiet hv f g H M hW hmach, recordsOk_quiet hv f g H M K hW hmach⟩
  rcases stores_next hmach hW with hst | ⟨i, t, plan, rfl, _, hWe⟩ | ⟨peer, c, top, rfl, hc, ht, rfl⟩ |
      ⟨peer, sp, rfl, hspm, hcs, rfl⟩ | ⟨peer, id, e, rfl, _, _⟩
  · exact ⟨hst.2, quiet hst.1⟩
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
    have sub : ∀ a' ∈ (((o.at r).project (oneChats r v.server)).writeStore peer
        ((((o.at r).project (oneChats r v.server)).store peer).dialogTopAll ((o.at r).project (oneChats r v.server)).spacesOf
          c0.chat.reconciles false top)).answered, a' ∈ o.world.answered := fun a' h' => h'
    refine ⟨rfl, gInv_write hv f g H B, heardOk_write (o := o) rfl sub hv f g H B,
      ⟨fun a' h' => recordOk_write (o := o) rfl hv f g H B (K.each a' (sub a' h')), fun hs => K.started hs⟩⟩
  · obtain ⟨x0, hx0⟩ := Option.isSome_iff_exists.mp hcs
    obtain ⟨c0, hc0, hcc, hpk⟩ := chat?_oneChat hx0
    have hs0 := project_store (o := o) hc0
    have E := seedIn_mainEq c0.history sp
    have B : OneWrite v o r (((o.at r).project (oneChats r v.server)).setStore peer
        ((((o.at r).project (oneChats r v.server)).store peer).seedIn sp)) c0 (c0.history.seedIn sp) := by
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
    exact ⟨rfl, gInv_write hv f g H B, heardOk_write (o := o) rfl (fun a h => h) hv f g H B,
      ⟨fun a' h' => recordOk_write (o := o) rfl hv f g H B (K.each a' h'), fun hs => K.started hs⟩⟩
  · exact absurd rfl (hnr peer id e)
  generalize hw1 : ({ ((o.at r).project (oneChats r v.server)) with
    effects := ((o.at r).project (oneChats r v.server)).effects.eraseIdx i } : HistoryWorld) = w1 at hWe
  subst hWe
  have hsp1 : (w1.commit t plan).spaces = r.spaces := by
    obtain ⟨st, an, y, _, he⟩ := commit_frame w1 t plan
    rw [he, ← hw1]; rfl
  refine ⟨hsp1, ?_⟩
  rcases commit_cases w1 t plan with hst | ⟨a, ha, X, kind, hst⟩
  · exact quiet (by rw [hst, ← hw1])
  have ha' : a ∈ o.world.answered := by rw [← hw1] at ha; exact ha
  obtain ⟨c0, hc0, hk⟩ := (M.ans a ha').1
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
  have sub : ∀ a' ∈ (w1.commit t plan).answered, a' ∈ o.world.answered := fun a' h' => by
    have := commit_answered_sub w1 t plan a' h'
    rw [← hw1] at this; exact this
  refine ⟨gInv_write hv f g H B, heardOk_write (o := o) rfl sub hv f g H B,
    ⟨fun a' h' => recordOk_write (o := o) rfl hv f g H B (K.each a' (sub a' h')), fun hs => ?_⟩⟩
  show (w1.commit t plan).answered = []
  cases hl : (w1.commit t plan).answered with
  | nil => rfl
  | cons b _ =>
    have := sub b (by rw [hl]; exact List.mem_cons_self ..)
    rw [K.started hs] at this; cases this

end Proofs
