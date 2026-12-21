import Proofs.History.Spaces

/-!
A confirming chat's ghosts outside the main history (phase C4i): in every reachable world, a confirming chat's stored id
the server does not have and that is not unverified lies under a hole of every space it lies in but the main history
(`ghostsOk_always`). The main history's half is `ChatOk.confGhosts`. Its fills confirm such an id gone when they close
over it, in whatever space they fill; until then it waits under the hole the gap or the reset that left it put in every
space (a thread's above its fill mark, which a confirming chat never raises), in-order delivery clears holes only above
the anchor, which such an id is at or below, and a history's start below such an id finds it unverified.

The invariant also carries what its moves need of a confirming chat: every thread's fill mark is 0, and every stored id is
a real one (`[1, topId]`).
-/

namespace Model

open SyncCore SyncCore.History

/-- A chat's stored ids are real (`[1, topId]`), and a confirming chat's ghosts outside the main history, over its
spaces `m`: its threads' fill marks are 0, and a stored id the server lacks that is not unverified lies under a hole of
every other space it lies in. -/
def GhostsIn (m : Nat → List Space) (c : HChat) (s : HStore) : Prop :=
  (∀ i ∈ s.stored, 0 < i ∧ i ≤ topId) ∧ (c.reconciles = true → (∀ th, s.markOf th = 0) ∧
    ∀ i ∈ s.stored, i ∉ c.server → i ∉ s.unverified → ∀ sp, sp ≠ Space.main → sp ∈ m i → s.holeIn sp i)

def GhostsOk (w : HistoryWorld) : Prop := ∀ c ∈ w.chats, GhostsIn w.spacesOf c (w.store c.peer)

/-- `GhostsIn` across a write: the marks stay 0, a new stored id is the server's, and a ghost afterwards either was one
before, in the same space, with its hole kept, or is under a hole of the space now. -/
theorem GhostsIn.step {m m' : Nat → List Space} {c c' : HChat} {s X : HStore} (h : GhostsIn m c s)
    (hrec : c'.reconciles = c.reconciles) (hreal : ∀ i ∈ c'.server, 0 < i ∧ i ≤ topId)
    (hmk : (∀ th, s.markOf th = 0) → ∀ th, X.markOf th = 0)
    (hnew : ∀ i ∈ X.stored, i ∉ c'.server → i ∈ s.stored)
    (hkeep : c.reconciles = true → (∀ th, s.markOf th = 0) → ∀ i ∈ X.stored, i ∉ c'.server → i ∉ X.unverified →
      0 < i → i ≤ topId → ∀ sp, sp ≠ Space.main → sp ∈ m' i →
      (i ∉ c.server ∧ i ∉ s.unverified ∧ sp ∈ m i ∧ (s.holeIn sp i → X.holeIn sp i)) ∨ X.holeIn sp i) :
    GhostsIn m' c' X := by
  obtain ⟨hreal0, hc⟩ := h
  have hrealX : ∀ i ∈ X.stored, 0 < i ∧ i ≤ topId := fun i hi => by
    by_cases hs : i ∈ c'.server
    · exact hreal i hs
    · exact hreal0 i (hnew i hi hs)
  refine ⟨hrealX, fun hr => ?_⟩
  rw [hrec] at hr
  obtain ⟨hm, hg⟩ := hc hr
  refine ⟨hmk hm, fun i hi hns hnu sp hsp hspi => ?_⟩
  rcases hkeep hr hm i hi hns hnu (hrealX i hi).1 (hrealX i hi).2 sp hsp hspi with ⟨h1, h2, h3, h4⟩ | h'
  · exact h4 (hg i (hnew i hi hns) h1 h2 sp hsp h3)
  · exact h'

/-- A chat that does not confirm keeps only its ids real: a new stored id is the server's. -/
theorem GhostsIn.chan {m m' : Nat → List Space} {c c' : HChat} {s X : HStore} (h : GhostsIn m c s)
    (hrec : c'.reconciles = false) (hreal : ∀ i ∈ c'.server, 0 < i ∧ i ≤ topId)
    (hnew : ∀ i ∈ X.stored, i ∉ c'.server → i ∈ s.stored) : GhostsIn m' c' X :=
  ⟨fun i hi => by
    by_cases hs : i ∈ c'.server
    · exact hreal i hs
    · exact h.1 i (hnew i hi hs), fun hr => absurd (hr.symm.trans hrec) Bool.noConfusion⟩

/-- A chat that does not confirm keeps only its ids real: a new stored id is a real one. -/
theorem GhostsIn.chanReal {m m' : Nat → List Space} {c c' : HChat} {s X : HStore} (h : GhostsIn m c s)
    (hrec : c'.reconciles = false) (hnew : ∀ i ∈ X.stored, i ∈ s.stored ∨ (0 < i ∧ i ≤ topId)) : GhostsIn m' c' X :=
  ⟨fun i hi => (hnew i hi).elim (h.1 i) id, fun hr => absurd (hr.symm.trans hrec) Bool.noConfusion⟩

theorem GhostsOk.write {w w' : HistoryWorld} (h : GhostsOk w) {peer : Nat} {F : HStore}
    (hst : ∀ q, w'.store q = if q = peer then F else w.store q)
    (hsp : ∀ c' ∈ w'.chats, c'.peer ≠ peer → ∀ i ∈ (w.store c'.peer).stored, w'.spacesOf i = w.spacesOf i)
    (hchats : ∀ c' ∈ w'.chats, c'.peer ≠ peer → c' ∈ w.chats)
    (hpeer : ∀ c' ∈ w'.chats, c'.peer = peer → GhostsIn w'.spacesOf c' F) : GhostsOk w' := by
  intro c' hc'
  rw [hst]
  by_cases hp : c'.peer = peer
  · rw [if_pos hp]; exact hpeer c' hc' hp
  · rw [if_neg hp]
    obtain ⟨h0, hg⟩ := h c' (hchats c' hc' hp)
    refine ⟨h0, fun hr => ?_⟩
    obtain ⟨h1, h3⟩ := hg hr
    exact ⟨h1, fun i hi hns hnu sp hsp' hspi => h3 i hi hns hnu sp hsp' (hsp c' hc' hp i hi ▸ hspi)⟩

theorem GhostsOk.congr {w w' : HistoryWorld} (h : GhostsOk w) (hc : w'.chats = w.chats) (hs : w'.stores = w.stores)
    (hsp : w'.spaces = w.spaces := by first | rfl | simp) : GhostsOk w' := by
  intro c' hc'
  have hst : w'.store c'.peer = w.store c'.peer := by simp [HistoryWorld.store, hs]
  rw [show w'.spacesOf = w.spacesOf from funext (spacesOf_congr hsp), hst]
  exact h c' (hc ▸ hc')

theorem GhostsOk.feed {w : HistoryWorld} (h : GhostsOk w) (x : History.Input Token) : GhostsOk (w.feed x) := by
  unfold HistoryWorld.feed; split <;> exact h.congr rfl rfl

/-- The first world stores nothing. -/
theorem ghostsOk_initial (chats : List HChat) (nextId : Nat) (spaces : List (Nat × MsgSpaces)) :
    GhostsOk { chats, nextId, stores := [], spaces } := by
  intro c _
  refine ⟨fun i hi => ?_, fun _ => ⟨fun th => by simp [HistoryWorld.store, HStore.markOf], fun i hi => ?_⟩⟩
  · simp [HistoryWorld.store] at hi
  · simp [HistoryWorld.store] at hi

/-! ### Store facts -/

/-- A space but the main history is a tag's, a thread's own (above a mark of 0) or a thread's tag space: the shape
`addOthersEvery` covers. -/
theorem others_cover_shape {m : Nat → List Space} (hshape : SpacesShape m) {s : HStore} (hm : ∀ th, s.markOf th = 0)
    {i : Nat} (hpos : 0 < i) {sp : Space} (hsp : sp ≠ Space.main) (hspi : sp ∈ m i) :
    sp ∈ tagSpaces ∨ (∃ th, sp = (some th, 0) ∧ s.markOf th < i) ∨ ∃ th, sp ∈ HStore.threadTagSpaces th := by
  rcases hshape i sp hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
  · exact absurd h0 hsp
  · exact Or.inl h0
  · exact Or.inr (Or.inl ⟨th, rfl, by rw [hm th]; exact hpos⟩)
  · exact Or.inr (Or.inr ⟨th, hth⟩)

theorem markOf_of_marks {s t : HStore} (h : t.marks = s.marks) (th : Nat) : t.markOf th = s.markOf th := by
  unfold HStore.markOf; rw [h]

theorem realOf {w' : HistoryWorld} (hi' : HInv w') (ha' : AnchorOk w') {c' : HChat} (hc' : c' ∈ w'.chats) :
    ∀ i ∈ c'.server, 0 < i ∧ i ≤ topId := fun i h => ⟨hi'.pos c' hc' i h, (ha'.chat c' hc').top i h⟩

/-! ### The moves that only add holes or take ghosts away -/

theorem GhostsOk.missed {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer : Nat} (hn : w.next (.missed peer) = some w') : GhostsOk w' := by
  have hn0 := hn
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · cases hn
    refine GhostsOk.write h (peer := peer) (F := { w.store peer with behind := (w.store peer).behind ++ [w.nextId] })
      (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl) hc').1 hp)
      (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hg := h d hd
    rw [hdp] at hg
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm => hm) (fun i hi1 _ => hi1)
      (fun _ _ i _ hns hnu _ _ sp _ hspi => Or.inl ⟨fun h' => hns (List.mem_append_left _ h'), hnu, hspi, id⟩)
  · cases hn

theorem GhostsOk.delete {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer id : Nat} (hn : w.next (.delete peer id) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · cases hn
    let X : HStore := { w.store peer with stored := (w.store peer).stored.filter (· != id),
                                           unverified := (w.store peer).unverified.filter (· != id) }
    refine GhostsOk.write h (peer := peer) (F := X.raised) (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (· != id) }) (fun d => rfl) hc').1 hp)
      (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (· != id) }) (fun d => rfl) hc').2 hp
    have hg := h d hd
    rw [hdp] at hg
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by rw [markOf_raised]; exact hm th)
      (fun i hi1 _ => by rw [raised_stored] at hi1; exact (List.mem_filter.mp hi1).1)
      (fun _ _ i hi1 hns hnu _ _ sp _ hspi => ?_)
    rw [raised_stored] at hi1
    rw [raised_unverified] at hnu
    have hne : i ≠ id := by simpa using (List.mem_filter.mp hi1).2
    refine Or.inl ⟨fun h' => hns (List.mem_filter.mpr ⟨h', by simpa using hne⟩),
      fun h' => hnu (List.mem_filter.mpr ⟨h', by simpa using hne⟩), hspi, fun h' => (holeIn_raised _ _ _).mpr h'⟩
  · cases hn

theorem GhostsOk.foreignWrite {w w' : HistoryWorld} (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer id : Nat} (hn : w.next (.foreignWrite peer id) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · rename_i hcond
    cases hn
    have hid : id ∈ w.serverIds peer := by simp only [Bool.and_eq_true, List.contains_iff_mem] at hcond; exact hcond.1
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hg := h c' hc'
    rw [hp] at hg
    have hme := storeOutAllFresh_mainEq (w.store peer) w.spacesOf id
    have hcs : c'.server = w.serverIds peer := by rw [← hp]; exact (serverIds_of_mem hi'.nodup hc').symm
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
        rw [markOf_raised, markOf_of_marks (storeOutAllFresh_marks _ _ _)]; exact hm th)
      (fun i hi1 hns => ?_) (fun _ _ i hi1 hns hnu _ _ sp hsp hspi => Or.inl ⟨hns, ?_, hspi, fun h' => ?_⟩)
    · rw [raised_stored, hme.stored] at hi1
      rcases List.mem_append.mp hi1 with h' | h'
      · exact h'
      · exact absurd (by rw [hcs, List.mem_singleton.mp h']; exact hid) hns
    · rw [raised_unverified, hme.unverified] at hnu; exact hnu
    · rw [holeIn_raised]
      unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _
        ((holeIn_of_spaceHoles (t := (w.store peer).storeOutFresh id) (s := w.store peer) hsp rfl i).mpr h')
  · cases hn

theorem GhostsOk.sentInPlace {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer : Nat} (hn : w.next (.sentInPlace peer) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl)
        hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] })
      (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hg := h d hd
    rw [hdp] at hg
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by rw [markOf_raised]; exact hm th)
      (fun i hi1 hns => ?_) (fun _ _ i hi1 hns hnu _ _ sp hsp hspi =>
        Or.inl ⟨fun h' => hns (List.mem_append_left _ h'), by simpa [HStore.storeSentInPlace] using hnu, hspi,
          fun h' => (holeIn_raised _ _ _).mpr h'⟩)
    simp only [raised_stored, HStore.storeSentInPlace, List.mem_append, List.mem_singleton] at hi1
    rcases hi1 with h' | h'
    · exact h'
    · exact absurd (List.mem_append_right _ (List.mem_singleton.mpr h')) hns
  · cases hn

theorem GhostsOk.seed {w w' : HistoryWorld} (h : GhostsOk w) {peer : Nat} {sp : Space}
    (hn : w.next (.seed peer sp) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · cases hn
  · cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hg := h c' hc'
    rw [hp] at hg
    have hme := seedIn_mainEq (w.store peer) sp
    refine ⟨fun i hi1 => hg.1 i (hme.stored ▸ hi1), fun hr => ?_⟩
    obtain ⟨h1, h3⟩ := hg.2 hr
    refine ⟨fun th => by rw [markOf_of_marks (seedIn_marks _ _)]; exact h1 th,
      fun i hi1 hns hnu sp' hsp hspi => (holeIn_seedIn _ _ _ _).mpr
        (h3 i (hme.stored ▸ hi1) hns (hme.unverified ▸ hnu) sp' hsp hspi)⟩

theorem GhostsOk.retag {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer id : Nat} {e : MsgSpaces} (hn : w.next (.retag peer id e) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · rename_i hcond
    cases hn
    have hf := retagOk_facts hcond
    have hme := joinSpaces_mainEq w (w.store peer) id e
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun c' hc' hp i hi1 => ?_) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    · exact spacesOf_retag_ne w e (fun he => hf.otherStored c'.peer hp (by rw [← he]; exact hi1)) _ rfl
    · have hg := h c' hc'
      rw [hp] at hg
      have hcs : c'.server = w.serverIds peer := by rw [← hp]; exact (serverIds_of_mem hi.nodup hc').symm
      refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
          rw [markOf_raised, markOf_of_marks (by simp [HStore.joinSpaces] : ((w.store peer).joinSpaces id (w.joinedBy id e)).marks = (w.store peer).marks)]; exact hm th)
        (fun i hi1 _ => by rw [raised_stored, hme.stored] at hi1; exact hi1)
        (fun _ _ i hi1 hns hnu _ _ sp hsp hspi => ?_)
      have hne : i ≠ id := fun he => hns (by rw [hcs, he]; exact hf.server)
      rw [spacesOf_retag_ne w e hne _ rfl] at hspi
      refine Or.inl ⟨hns, by rw [raised_unverified, hme.unverified] at hnu; exact hnu, hspi, fun h' => ?_⟩
      rw [holeIn_raised]; unfold HStore.joinSpaces
      exact holeIn_addFanAllIn_of _ _ _ h'
  · cases hn

theorem GhostsOk.clearedTo {w w' : HistoryWorld} (h : GhostsOk w) {peer top : Nat}
    (hn : w.next (.clearedTo peer top) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ⟨fun i hi1 => ?_, fun _ => ⟨fun th => by simp [HStore.markOf, clearTo_marks], fun i hi1 => ?_⟩⟩)
    · simp [clearTo_stored] at hi1
    · simp [clearTo_stored] at hi1
  · cases hn

theorem GhostsOk.clear {w w' : HistoryWorld} (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w) {peer : Nat}
    {th : Option Nat} (hn : w.next (.clear peer th) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hg := h c' hc'
    rw [hp] at hg
    cases th with
    | none =>
      exact ⟨fun i hi1 => by simp [HStore.clearIn, clearChat_stored] at hi1,
        fun _ => ⟨fun t => by simp [HStore.markOf, HStore.clearIn, clearChat_marks],
        fun i hi1 => by simp [HStore.clearIn, clearChat_stored] at hi1⟩⟩
    | some t =>
      refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm x => ?_)
        (fun i hi1 _ => by
          rw [raised_stored] at hi1
          exact ((mem_clearThread_stored _ _ _ _).mp hi1).1)
        (fun _ _ i hi1 hns hnu _ _ sp hsp hspi => ?_)
      · rw [markOf_raised]
        rcases clearIn_markOf (w.store peer) w.spacesOf (some t) x with h' | h'
        · exact h'
        · rw [h']; exact hm x
      · rw [raised_stored] at hi1
        rw [raised_unverified] at hnu
        have hs := (mem_clearThread_stored _ _ _ _).mp hi1
        refine Or.inl ⟨hns, fun hu => hnu ((mem_clearThread_unverified _ _ _ _).mpr ⟨hu, hs.2⟩), hspi, fun h' => ?_⟩
        rw [holeIn_raised]
        exact holeIn_clearIn_of _ _ (some t) h'
  · cases hn

theorem GhostsOk.historyStart {w w' : HistoryWorld} (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w) {peer : Nat}
    {th : Option Nat} {id : Nat} (hn : w.next (.historyStart peer th id) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next] at hn
  split at hn
  · rename_i hcond; cases hn
    have hf := historyStartOk_facts hcond
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hg := h c' hc'
    rw [hp] at hg
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm x => by
        rw [markOf_raised, markOf_of_marks (startAt_marks _ _ _)]; exact hm x)
      (fun i hi1 _ => by rw [raised_stored, startAt_stored] at hi1; exact hi1)
      (fun _ _ i hi1 hns hnu _ _ sp hsp hspi => ?_)
    rw [raised_stored, startAt_stored] at hi1
    rw [raised_unverified, startAt_unverified] at hnu
    refine Or.inl ⟨hns, hnu, hspi, fun h' => ?_⟩
    rw [holeIn_raised]
    unfold HStore.startAt
    rw [holeIn_removeFanAllIn]
    refine ⟨h', fun ⟨hsps, _, _, h2⟩ => hnu (hf.ghostsIn i hi1 (by omega) (inStartSpace_of_mem w hsps hspi))⟩
  · cases hn

/-! ### In-order delivery and the gap -/

/-- In-order delivery keeps a hole outside the main history of an id at or below the anchor, or, without one, below the
batch's newest: it clears only above the anchor (without one, only from the batch's newest up). -/
theorem holeIn_deliverAll_keep {s : HStore} {m : Nat → List Space} {xs : List Nat} {sp : Space} {i : Nat}
    (hsp : sp ≠ Space.main) (h : s.holeIn sp i) (ha : ∀ a, s.synced = some a → i ≤ a)
    (hn : s.synced = none → ∀ t, listMax xs = some t → i < t) : (s.deliverAll m xs).holeIn sp i := by
  unfold HStore.deliverAll
  split
  · rename_i lo hi _ hhi
    have h0 : (s.deliverInOrder xs).holeIn sp i :=
      (holeIn_of_spaceHoles hsp (deliverInOrder_spaceHoles s xs) i).mpr h
    cases hsy : s.synced with
    | some a =>
      have hia := ha a hsy
      have h1 := holeIn_deliverOthers_le (m := m) (xs := xs) (lo := lo) (hi := hi) hia h0
      by_cases hah : a < hi
      · exact holeIn_clearTagsAboveIf_of h1 (by omega)
      · have : s.clearsAbove hi = false := by simp [HStore.clearsAbove, hsy, hah]
        rw [this]; exact h1
    | none =>
      have h1 : ((s.deliverInOrder xs).deliverOthers m xs none lo hi).holeIn sp i := by
        unfold HStore.deliverOthers; exact holeIn_addOthersEvery_of _ _ _ h0
      exact holeIn_clearTagsAboveIf_of h1 (hn hsy hi hhi)
  · exact h

theorem GhostsOk.newMessage {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (hcl : w.cleared = [])
    (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w) {peer : Nat} (hn : w.next (.newMessage peer) = some w') :
    GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · split at hn
    · cases hn
      refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
        (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl)
          hc').1 hp) (fun c' hc' hp => ?_)
      obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] })
        (fun d => rfl) hc').2 hp
      have hdc := chat_eq hi.nodup hc hd hdp
      subst hdc
      have hg := h d hd
      rw [hdp] at hg
      have hok := ha.chat d hd
      rw [hdp, hcl] at hok
      have hme := deliverAll_mainEq (w.store peer) w.spacesOf [w.nextId]
      refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
          rw [markOf_raised, markOf_of_marks (deliverAll_marks _ _ _)]; exact hm th)
        (fun i hi1 hns => ?_) (fun _ _ i hi1 hns hnu _ _ sp hsp hspi => ?_)
      · rw [raised_stored, hme.stored, deliverInOrder_stored] at hi1
        rcases hi1 with h' | h'
        · exact h'
        · exact absurd (List.mem_append_right _ h') hns
      · rw [raised_stored, hme.stored, deliverInOrder_stored] at hi1
        rw [raised_unverified, hme.unverified, deliverInOrder_unverified] at hnu
        rcases hi1 with hs | h'
        · have hns0 : i ∉ d.server := fun h' => hns (List.mem_append_left _ h')
          refine Or.inl ⟨hns0, hnu, hspi, fun h' => (holeIn_raised _ _ _).mpr (holeIn_deliverAll_keep hsp h' ?_ ?_)⟩
          · intro a hsy
            rcases hok.ghosts a hsy i hs hns0 with h'' | h'' | h''
            · exact absurd h'' hnu
            · exact h''
            · cases h''
          · intro _ t ht
            simp only [listMax_single, Option.some.injEq] at ht
            subst ht
            exact hi.storedFresh peer i hs
        · exact absurd (List.mem_append_right _ h') hns
    · cases hn
      refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
        (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] }) (fun d => rfl)
          hc').1 hp) (fun c' hc' hp => ?_)
      obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := c.server ++ [w.nextId] })
        (fun d => rfl) hc').2 hp
      have hdc := chat_eq hi.nodup hc hd hdp
      subst hdc
      have hg := h d hd
      rw [hdp] at hg
      exact GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm => hm) (fun i hi1 _ => hi1)
        (fun _ _ i _ hns hnu _ _ sp _ hspi => Or.inl ⟨fun h' => hns (List.mem_append_left _ h'), hnu, hspi, id⟩)
  · cases hn

theorem GhostsOk.deliverOwed {w w' : HistoryWorld} (hi : HInv w) (ha : AnchorOk w) (hcl : w.cleared = [])
    (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w) {peer more : Nat}
    (hn : w.next (.deliverOwed peer more) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · cases hn
  · rename_i b rest hbr
    cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    have hg := h c' hc'
    rw [hp] at hg
    have hok := ha.chat c' hc'
    rw [hp, hcl] at hok
    generalize hxs : ((b :: rest).take (more + 1)).filter c'.server.contains = xs
    let t : HStore := { w.store peer with behind := (b :: rest).drop (more + 1) }
    have hme := deliverAll_mainEq t w.spacesOf xs
    have hxsS : ∀ x ∈ xs, x ∈ c'.server := fun x hx => by
      rw [← hxs] at hx; simpa using (List.mem_filter.mp hx).2
    have hxsB : ∀ x ∈ xs, x ∈ (w.store peer).behind := fun x hx => by
      rw [← hxs] at hx; rw [hbr]; exact List.mem_of_mem_take (List.mem_filter.mp hx).1
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
        rw [markOf_raised, markOf_of_marks (deliverAll_marks _ _ _)]; exact hm th)
      (fun i hi1 hns => ?_) (fun hr _ i hi1 hns hnu _ _ sp hsp hspi => ?_)
    · rw [raised_stored, hme.stored, deliverInOrder_stored] at hi1
      rcases hi1 with h' | h'
      · exact h'
      · exact absurd (hxsS i h') hns
    · rw [raised_stored, hme.stored, deliverInOrder_stored] at hi1
      rw [raised_unverified, hme.unverified, deliverInOrder_unverified] at hnu
      rcases hi1 with hs | h'
      · refine Or.inl ⟨hns, hnu, hspi, fun h' => (holeIn_raised _ _ _).mpr (holeIn_deliverAll_keep hsp h' ?_ ?_)⟩
        · intro a hsy
          rcases hok.ghosts a hsy i hs hns with h'' | h'' | h''
          · exact absurd h'' hnu
          · exact h''
          · cases h''
        · intro hsy x hx
          have hcg := (hok.confGhosts hr i hs hns (Or.inl (fun h'' => by cases h''))).2 hsy
          exact hcg x (hxsB x (listMax_mem hx))
      · exact absurd (hxsS i h') hns

/-- A gap's hole in every space covers `[lo, hi]` outside the main history (a thread's above a mark of 0). -/
theorem holeIn_gappedAll_cover {m : Nat → List Space} (hshape : SpacesShape m) (t : HStore) {lo hi next i : Nat}
    (hm : ∀ th, t.markOf th = 0) (hpos : 0 < i) (htop : i ≤ topId) {sp : Space} (hsp : sp ≠ Space.main)
    (hspi : sp ∈ m i) (h1 : lo ≤ i) (h2 : i ≤ hi) : (t.gappedAll lo hi next).holeIn sp i := by
  have hm' : ∀ th, (t.gapped lo hi next).markOf th = 0 := fun th => by
    rw [markOf_of_marks (gapped_marks _ _ _ _)]; exact hm th
  unfold HStore.gappedAll
  refine holeIn_addOthersEvery_cover _ (others_cover_shape hshape hm' hpos hsp hspi) ?_ h2 hpos htop
  split
  · split <;> omega
  · exact h1

theorem holeIn_gappedAll_of (t : HStore) {lo hi next i : Nat} {sp : Space} (hsp : sp ≠ Space.main)
    (h : t.holeIn sp i) : (t.gappedAll lo hi next).holeIn sp i := by
  unfold HStore.gappedAll; dsimp only
  apply holeIn_addOthersEvery_of
  rw [holeIn_of_spaceHoles hsp (gapped_spaceHoles _ _ _ _)]
  exact h

theorem GhostsOk.gap {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer lo hi'' : Nat} {drop : List Nat} (hn : w.next (.gap peer lo hi'' drop) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hcond
    cases hn
    simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at hcond
    obtain ⟨⟨⟨hlo1, _⟩, _⟩, hdrop⟩ := hcond
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
        (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
      (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hg := h d hd
    rw [hdp] at hg
    by_cases hrc : d.reconciles = true
    · refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
          rw [markOf_raised, markOf_of_marks (gappedAll_marks _ _ _ _)]; exact hm th)
        (fun i hi1 _ => by rw [raised_stored, (gappedAll_mainEq _ _ _ _).stored, gapped_stored] at hi1; exact hi1)
        (fun _ hm i hi1 hns hnu hpos htop sp hsp hspi => ?_)
      rw [raised_stored, (gappedAll_mainEq _ _ _ _).stored, gapped_stored] at hi1
      rw [raised_unverified, (gappedAll_mainEq _ _ _ _).unverified, gapped_unverified] at hnu
      try simp only [hrc, ↓reduceIte] at hnu
      by_cases hs : i ∈ d.server
      · -- dropped by the gap: inside its range, under its hole in every space
        have hdi : drop.contains i = true := Classical.byContradiction fun hx =>
          hns (List.mem_filter.mpr ⟨hs, by simpa using hx⟩)
        have hr := hdrop i (by simpa using hdi)
        right
        rw [holeIn_raised]
        refine holeIn_gappedAll_cover (spacesShape w) _ ?_ hpos htop hsp hspi ?_ hr.2
        · exact fun th => hm th
        · split <;> omega
      · exact Or.inl ⟨hs, hnu, hspi, fun h' => (holeIn_raised _ _ _).mpr (holeIn_gappedAll_of _ hsp h')⟩
    · exact hg.chan (Bool.eq_false_iff.mpr hrc) (realOf hi' ha' hc') (fun i hi1 _ => by
        rw [raised_stored, (gappedAll_mainEq _ _ _ _).stored, gapped_stored] at hi1; exact hi1)
  · cases hn

/-! ### The resets -/

/-- Every space but the main history holed from 1 (a thread's above a mark of 0) covers every real id there. -/
theorem holeIn_others_all {m : Nat → List Space} (hshape : SpacesShape m) (t : HStore) (hm : ∀ th, t.markOf th = 0)
    {i : Nat} (hpos : 0 < i) (htop : i ≤ topId) {sp : Space} (hsp : sp ≠ Space.main) (hspi : sp ∈ m i) :
    (t.addOthersEvery 1 topId).holeIn sp i :=
  holeIn_addOthersEvery_cover _ (others_cover_shape hshape hm hpos hsp hspi) hpos htop hpos htop

/-- The account reset (`accountResetStoreAll`) holes every real id below the top in every space but the main history. -/
theorem accountReset_ghost_holeIn {m : Nat → List Space} (hshape : SpacesShape m) {s : HStore} {S : List Nat}
    (hm : ∀ th, s.markOf th = 0) {i : Nat} (hpos : 0 < i) (htop : i ≤ topId) {sp : Space} (hsp : sp ≠ Space.main)
    (hspi : sp ∈ m i) (hlt : ∀ t, listMax S = some t → i < t) : (accountResetStoreAll m s S).holeIn sp i := by
  unfold accountResetStoreAll
  dsimp only
  generalize hA0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } :
    HStore).addOthersEvery 1 topId = A0
  have hcov0 : A0.holeIn sp i := by
    rw [← hA0]
    refine holeIn_others_all hshape _ ?_ hpos htop hsp hspi
    exact fun th => hm th
  split
  · rename_i t ht
    generalize hA1 : (if A0.stored.contains t = true then A0 else A0.storeOutAllFresh m t) = A1
    have h1 : A1.holeIn sp i := by
      rw [← hA1]; split
      · exact hcov0
      · unfold HStore.storeOutAllFresh
        exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh t) (s := A0) hsp rfl i).mpr hcov0)
    rw [holeIn_removeTags]
    refine ⟨(holeIn_of_spaceHoles (s := A1) hsp (by rfl) i).mpr h1, fun ⟨_, h2, _⟩ => ?_⟩
    have := hlt t ht
    omega
  · exact hcov0

/-- The stale-answer reset (`accountResetPastStoreAll`) holes every real id in every space but the main history. -/
theorem accountResetPast_ghost_holeIn {m : Nat → List Space} (hshape : SpacesShape m) {s : HStore} {top : Nat}
    (hm : ∀ th, s.markOf th = 0) {i : Nat} (hpos : 0 < i) (htop : i ≤ topId) {sp : Space} (hsp : sp ≠ Space.main)
    (hspi : sp ∈ m i) : (accountResetPastStoreAll m s top).holeIn sp i := by
  unfold accountResetPastStoreAll
  dsimp only
  generalize hA0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } :
    HStore).addOthersEvery 1 topId = A0
  have hcov0 : A0.holeIn sp i := by
    rw [← hA0]
    refine holeIn_others_all hshape _ ?_ hpos htop hsp hspi
    exact fun th => hm th
  generalize hA1 : (if A0.stored.contains top = true then A0 else A0.storeOutAllFresh m top) = A1
  have h1 : A1.holeIn sp i := by
    rw [← hA1]; split
    · exact hcov0
    · unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (t := A0.storeOutFresh top) (s := A0) hsp rfl i).mpr hcov0)
  exact (holeIn_of_spaceHoles (s := A1) hsp (by rfl) i).mpr h1

theorem accountResetPastNoTop_ghost_holeIn {m : Nat → List Space} (hshape : SpacesShape m) {s : HStore}
    (hm : ∀ th, s.markOf th = 0) {i : Nat} (hpos : 0 < i) (htop : i ≤ topId) {sp : Space} (hsp : sp ≠ Space.main)
    (hspi : sp ∈ m i) : (accountResetPastNoTopAll s).holeIn sp i := by
  unfold accountResetPastNoTopAll
  dsimp only
  generalize hA0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } :
    HStore).addOthersEvery 1 topId = A0
  have hcov0 : A0.holeIn sp i := by
    rw [← hA0]
    refine holeIn_others_all hshape _ ?_ hpos htop hsp hspi
    exact fun th => hm th
  exact (holeIn_of_spaceHoles (s := A0) hsp (by rfl) i).mpr hcov0

theorem GhostsOk.tooLong {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer : Nat} {drop : List Nat} (hn : w.next (.tooLong peer drop) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hrec
    cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
        (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
      (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hg := h _ hd
    rw [hdp] at hg
    refine hg.chan (by simpa using hrec) (realOf hi' ha' hc') (fun i hi1 hns => ?_)
    rw [raised_stored, (tooLongWrite_mainEq _ _ _ _ _).stored, tooLongStore_stored] at hi1
    simp only [tooLongBase, List.mem_append, List.mem_filter] at hi1
    rcases hi1 with h' | ⟨h', _⟩
    · exact h'
    · exact absurd (List.mem_reverse.mp (List.mem_of_mem_take h')) hns
  · rename_i hrec
    cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl)
      (fun c' hc' hp => (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
        (fun d => rfl) hc').1 hp) (fun c' hc' hp => ?_)
    obtain ⟨d, hd, hdp, rfl⟩ := (mem_mapPeer (g := fun d => { d with server := d.server.filter (!drop.contains ·) })
      (fun d => rfl) hc').2 hp
    have hdc := chat_eq hi.nodup hc hd hdp
    subst hdc
    have hg := h d hd
    rw [hdp] at hg
    generalize hS : d.server.filter (!drop.contains ·) = S
    have hSm : ∀ t, listMax S = some t → t ∈ S := fun t ht => listMax_mem ht
    refine GhostsIn.step hg rfl (by rw [← hS]; exact realOf hi' ha' hc') (fun hm th => by
        rw [markOf_raised, markOf_of_marks (accountResetStoreAll_marks _ _ _)]; exact hm th)
      (fun i hi1 hns => ?_) (fun _ hm i hi1 hns _ hpos htop sp hsp hspi => Or.inr ?_)
    · rw [raised_stored] at hi1
      cases ht : listMax S with
      | none => rw [(accountReset_none w.spacesOf (w.store peer) ht).1] at hi1; exact hi1
      | some t =>
        rcases ((accountReset_some w.spacesOf (w.store peer) ht).1 i).mp hi1 with ⟨h' | h', _⟩
        · exact h'
        · exact absurd (show i ∈ S by rw [h']; exact hSm t ht) (by simpa [← hS] using hns)
    · rw [holeIn_raised]
      refine accountReset_ghost_holeIn (spacesShape w) hm hpos htop hsp hspi fun t ht => ?_
      rw [raised_stored] at hi1
      rcases ((accountReset_some w.spacesOf (w.store peer) ht).1 i).mp hi1 with ⟨h' | h', hle⟩
      · exact Nat.lt_of_le_of_ne hle fun he =>
          absurd (show i ∈ S by rw [he]; exact hSm t ht) (by simpa [← hS] using hns)
      · exact absurd (show i ∈ S by rw [h']; exact hSm t ht) (by simpa [← hS] using hns)

theorem GhostsOk.resetPast {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer top : Nat} (hn : w.next (.resetPast peer top) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hcond
    cases hn
    have htopS : top ∈ c.server := by
      simp only [Bool.and_eq_true, List.contains_iff_mem] at hcond; exact hcond.1.2
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    have hg := h c' hc'
    rw [hp] at hg
    obtain ⟨xs, _, _, _, _⟩ := accountResetPast_facts w.spacesOf (w.store peer) top
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
        rw [markOf_raised, markOf_of_marks (accountResetPastStoreAll_marks _ _ _)]; exact hm th)
      (fun i hi1 hns => ?_) (fun _ hm i _ _ _ hpos htop sp hsp hspi => Or.inr ?_)
    · rw [raised_stored, xs] at hi1
      rcases hi1 with h' | h'
      · exact h'
      · exact absurd (h' ▸ htopS) hns
    · rw [holeIn_raised]; exact accountResetPast_ghost_holeIn (spacesShape w) hm hpos htop hsp hspi
  · cases hn

theorem GhostsOk.resetPastNoTop {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w')
    (h : GhostsOk w) {peer : Nat} (hn : w.next (.resetPastNoTop peer) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    have hg := h c' hc'
    rw [hp] at hg
    obtain ⟨xs, _, _, _, _⟩ := accountResetPastNoTop_facts (w.store peer)
    refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
        rw [markOf_raised, markOf_of_marks (accountResetPastNoTopAll_marks _)]; exact hm th)
      (fun i hi1 _ => by rw [raised_stored, xs] at hi1; exact hi1)
      (fun _ hm i _ _ _ hpos htop sp hsp hspi => Or.inr ?_)
    rw [holeIn_raised]; exact accountResetPastNoTop_ghost_holeIn (spacesShape w) hm hpos htop hsp hspi
  · cases hn

theorem GhostsOk.channelReset {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer : Nat}
    {how : ChannelResetHow} (hn : w.next (.channelReset peer how) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
  obtain ⟨c, hc, hn⟩ := hn
  split at hn
  · rename_i hcond
    cases hn
    refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
      (fun c' hc' hp => ?_)
    have hdc := chat_eq hi.nodup hc hc' hp
    subst hdc
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hcond
    have hg := h _ hc'
    rw [hp] at hg
    obtain ⟨_, xn, _, _⟩ := channelResetStoreAll_keeps w.spacesOf (w.store peer) how _ (channelReset_cond hcond.2)
      (realOf hi' ha' hc')
    refine hg.chan hcond.1 (realOf hi' ha' hc') (fun i hi1 hns => ?_)
    rw [raised_stored, (channelResetWrite_mainEq _ _ _ _).stored] at hi1
    rcases xn i hi1 with h' | h'
    · exact h'
    · exact absurd h' hns
  · cases hn

/-! ### A dialog's top -/

/-- A dialog's top keeps every hole outside the main history below it, and every one while a stored id lies above it
(its clear of the holes above runs only when nothing is stored above it). -/
theorem dialogTopAll_keep (s : HStore) (m : Nat → List Space) (cf ns : Bool) (top : Nat) {sp : Space}
    (hsp : sp ≠ Space.main) {i : Nat} (hi : i < top ∨ ∃ j ∈ s.stored, top < j) (h : s.holeIn sp i) :
    (s.dialogTopAll m cf ns top).holeIn sp i := by
  unfold HStore.dialogTopAll
  dsimp only
  generalize hA1 : (if s.stored.contains top = true then s else s.storeOutAllFresh m top) = A1
  have a1h : A1.holeIn sp i := by
    rw [← hA1]; split
    · exact h
    · unfold HStore.storeOutAllFresh
      exact holeIn_addFanAllIn_of _ _ _ ((holeIn_of_spaceHoles (s := s) hsp (by rfl) i).mpr h)
  have a1s : ∀ j ∈ s.stored, j ∈ A1.stored := fun j hj => by
    rw [← hA1]; split
    · exact hj
    · rw [(storeOutAllFresh_mainEq _ _ _).stored]; simp [HStore.storeOutFresh, hj]
  generalize hA2 : (A1.clearAboveIf (s.clearsAbove top) top).clearTagsAboveIf (s.clearsAbove top) top = A2
  have a2h : A2.holeIn sp i := by
    rw [← hA2]
    have hsh : (A1.clearAboveIf (s.clearsAbove top) top).spaceHoles = A1.spaceHoles := by
      unfold HStore.clearAboveIf; split
      · unfold HStore.clearAbove; split <;> rfl
      · rfl
    have h1 : (A1.clearAboveIf (s.clearsAbove top) top).holeIn sp i :=
      (holeIn_of_spaceHoles (s := A1) hsp hsh i).mpr a1h
    unfold HStore.clearTagsAboveIf
    split
    · unfold HStore.clearTagsAbove
      split
      · rename_i hall
        refine (holeIn_removeTags _ _ _ _ _).mpr ⟨h1, fun ⟨_, h2, _⟩ => ?_⟩
        rcases hi with hlt | ⟨j, hj, hjt⟩
        · omega
        · have hj' : j ∈ (A1.clearAboveIf (s.clearsAbove top) top).stored := by
            rw [clearAboveIf_stored]; exact a1s j hj
          have := List.all_eq_true.mp hall j hj'
          simp only [decide_eq_true_eq] at this
          omega
      · exact h1
    · exact h1
  generalize hA3 : (if cf = true then
      match listMin (A2.stored.filter (top < ·)) with
      | some lo => ({ A2 with holes := A2.holes ++ uncovered A2.holes lo topId } : HStore).addAllIn tagSpaces lo topId
      | none => A2
    else A2) = A3
  have a3h : A3.holeIn sp i := by
    rw [← hA3]; split
    · split
      · exact (holeIn_addAllIn _ _ _ _ _ _).mpr (Or.inl ((holeIn_of_spaceHoles (s := A2) hsp (by rfl) i).mpr a2h))
      · exact a2h
    · exact a2h
  split
  · exact (holeIn_of_spaceHoles hsp (by rfl) i).mpr
      (holeIn_addOthersEvery_of _ _ _ ((holeIn_of_spaceHoles (s := A3) hsp (by rfl) i).mpr a3h))
  · exact a3h

theorem GhostsOk.dialogTop {w w' : HistoryWorld} (hi : HInv w) (hi' : HInv w') (ha' : AnchorOk w') (h : GhostsOk w)
    {peer : Nat} {ns : Bool} (hn : w.next (.dialogTop peer ns) = some w') : GhostsOk w' := by
  simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hn
  obtain ⟨c, hc, top, htop, rfl⟩ := hn
  refine GhostsOk.write h (fun q => store_setStore _ _ _ _) (fun _ _ _ _ _ => rfl) (fun c' hc' _ => hc')
    (fun c' hc' hp => ?_)
  have hdc := chat_eq hi.nodup hc hc' hp
  subst hdc
  have hg := h c' hc'
  rw [hp] at hg
  have hme := dialogTopAll_mainEq (w.store peer) w.spacesOf c'.reconciles ns top
  obtain ⟨hXs, hXu, _, _, _⟩ := dialogTopMain_facts (w.store peer) c'.reconciles ns top
  have htm : top ∈ c'.server := listMax_mem htop
  refine GhostsIn.step hg rfl (realOf hi' ha' hc') (fun hm th => by
      rw [markOf_raised, markOf_of_marks (dialogTopAll_marks _ _ _ _ _)]; exact hm th)
    (fun i hi1 hns => ?_) (fun _ _ i hi1 hns hnu _ _ sp hsp hspi => ?_)
  · rw [raised_stored, hme.stored, hXs] at hi1
    rcases hi1 with h' | h'
    · exact h'
    · exact absurd (h' ▸ htm) hns
  · rw [raised_stored, hme.stored, hXs] at hi1
    rw [raised_unverified, hme.unverified, hXu] at hnu
    rcases hi1 with hs | h'
    · have hne : i ≠ top := fun he => hns (he ▸ htm)
      refine Or.inl ⟨hns, hnu, hspi, fun h' => (holeIn_raised _ _ _).mpr (dialogTopAll_keep _ _ _ _ _ hsp ?_ h')⟩
      rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
      · exact Or.inl hlt
      · exact Or.inr ⟨i, hs, hgt⟩
    · exact absurd (h' ▸ htm) hns

end Model
