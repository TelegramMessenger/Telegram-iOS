import Proofs.One.HistMach

/-!
The page records across a move of history's machine that writes no history (phase C4b.3b-2): a page answered is born of
its chat's server ids (`RecG.born`, the window as `HInv.freshWindow` has it); the candidates read, the batch asked and
the confirmation answered are of the history as it is (`RecG.read`, `RecG.askAgain`, `RecG.confirm`).
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-! ### Only a commit writes a history -/

theorem feed_stores (w : HistoryWorld) (x : History.Input Token) : (w.feed x).stores = w.stores := by
  unfold HistoryWorld.feed; split <;> rfl

theorem feed_answered (w : HistoryWorld) (x : History.Input Token) : (w.feed x).answered = w.answered := by
  unfold HistoryWorld.feed; split <;> rfl

theorem feed_spaces (w : HistoryWorld) (x : History.Input Token) : (w.feed x).spaces = w.spaces := by
  unfold HistoryWorld.feed; split <;> rfl

/-- What a move of the machine writes: nothing of the stores and the spaces, a commit, a dialog's top, a space seeded,
or a retag (phase C4k). -/
theorem stores_next {w W : HistoryWorld} {d : HChoice} (hm : d.ofMachine = true) (h : w.next d = some W) :
    (W.stores = w.stores ∧ W.spaces = w.spaces) ∨ (∃ i t plan, d = .perform i ∧ w.effects[i]? = some (.commit t plan) ∧
      W = ({ w with effects := w.effects.eraseIdx i } : HistoryWorld).commit t plan) ∨
    (∃ peer c top, d = .dialogTop peer false ∧ w.chat? peer = some c ∧ listMax c.server = some top ∧
      W = w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles false top)) ∨
    (∃ peer sp, d = .seed peer sp ∧ sp ≠ Space.main ∧ (w.chat? peer).isSome = true ∧
      W = w.setStore peer ((w.store peer).seedIn sp)) ∨
    ∃ peer id e, d = .retag peer id e ∧ w.retagOk peer id e = true ∧
      W = { w.writeStore peer ((w.store peer).joinSpaces id (w.joinedBy id e)) with spaces := (id, e) :: w.spaces } := by
  cases d with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    cases x with
    | commit t plan => exact .inr (.inl ⟨i, t, plan, rfl, hx, rfl⟩)
    | readCandidates => left; simp only [HistoryWorld.performEffect]; constructor <;> split <;> rfl
    | confirm => left; simp only [HistoryWorld.performEffect]; constructor <;> split <;> rfl
    | _ => exact .inl ⟨rfl, rfl⟩
  | answer i | fail i | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨_, _, _, _⟩, _, rfl⟩ := h
    exact .inl ⟨rfl, rfl⟩
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨_, _, _, _⟩, _, rfl⟩ := h
    left; dsimp only; constructor <;> split <;> rfl
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact .inl ⟨rfl, rfl⟩
  | deliver i =>
    simp only [HistoryWorld.next] at h
    split at h
    · obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp h; exact .inl ⟨feed_stores _ _, feed_spaces _ _⟩
    · cases h
  | want peer sp | validate peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · obtain ⟨_, _, h⟩ := Option.bind_eq_some_iff.mp h
      split at h
      · cases h
      · cases h; exact .inl ⟨feed_stores _ _, feed_spaces _ _⟩
    · cases h
  | link peer sp id =>
    simp only [HistoryWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h; exact .inl ⟨feed_stores _ _, feed_spaces _ _⟩
    · cases h
  | unwant | unvalidate | unlink =>
    simp only [HistoryWorld.next] at h
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp h; exact .inl ⟨feed_stores _ _, feed_spaces _ _⟩
  | viewOn peer sp | viewOff peer sp =>
    simp only [HistoryWorld.next] at h
    split at h <;> cases h <;> exact .inl ⟨rfl, rfl⟩
  | dialogTop peer ns =>
    simp only [HChoice.ofMachine, Bool.not_eq_true'] at hm
    subst hm
    simp only [HistoryWorld.next] at h
    obtain ⟨c, hc, h⟩ := Option.bind_eq_some_iff.mp h
    obtain ⟨top, ht, rfl⟩ := Option.map_eq_some_iff.mp h
    exact .inr (.inr (.inl ⟨peer, c, top, rfl, hc, ht, rfl⟩))
  | seed peer sp =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h
    · rename_i hc
      cases h
      refine .inr (.inr (.inr (.inl ⟨peer, sp, rfl, fun he => ?_, ?_, rfl⟩)))
      · subst he; simp [Space.threadTag, Space.main] at hc
      · simp only [Bool.or_eq_true, Bool.not_eq_true', not_or, Bool.not_eq_false] at hc
        simpa [Option.isNone_iff_eq_none, Option.isSome_iff_ne_none] using hc.1.1
  | retag peer id e =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hok
      cases h; exact .inr (.inr (.inr (.inr ⟨peer, id, e, rfl, hok, rfl⟩)))
    · cases h
  | _ => simp [HChoice.ofMachine] at hm

theorem adopt_quiet {o : OneHistory} {r : RStore} {server : Server} {W : HistoryWorld}
    (hst : W.stores = ((o.at r).project (oneChats r server)).stores) : r.adoptHistories (oneChats r server) W = r :=
  adoptHistories_self W _ r fun c hc => by
    rw [show W.store c.chat.peer = ((o.at r).project (oneChats r server)).store c.chat.peer by
      simp only [HistoryWorld.store, hst], project_store hc]

/-! ### A record's own chat -/

theorem RecordOk.heard {v : World} {o o' : OneHistory} {r : RStore} {a : PageRec} (h : o'.heard = o.heard)
    (k : RecordOk v o r a) : RecordOk v o' r a := by
  unfold RecordOk AcctRec ChanRec at *
  simp only [heard_congr h]; exact k

theorem recCtx {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r) {a : PageRec} (ha : a ∈ o.world.answered) :
    ∃ c ∈ oneChats r v.server, c.chat.peer = a.entry.key.peer ∧ a.entry.sp.valid = true ∧
      ∃ log cur mine cl P conf, ChatCtx v o r c log cur mine cl P conf ∧
        RecG log cur mine (fun _ => False) (OneHistory.Heard o c.peer) P (nextIdOf log) conf c.history r.spacesOf a := by
  obtain ⟨⟨c, hc, hk⟩, hsp⟩ := M.ans a ha
  obtain ⟨log, cur, mine, cl, P, conf, x⟩ := chatCtx hv f g H hc
  exact ⟨c, hc, hk, hsp, log, cur, mine, cl, P, conf, x, x.recOf a hk.symm (K.each a ha)⟩

/-! ### A fresh page's window -/

/-- A fresh page holds every server id of what it justifies (`HInv.freshWindow`, of any sorted positive ids). -/
theorem freshWindow_of {S : List Nat} (hsort : S.Pairwise (· < ·)) (hpos : ∀ j ∈ S, 0 < j) (a : PageRec)
    (hids : a.ids = pageOf S a.entry.direction a.b) (htot : a.total = serverTotal S)
    (hoff : a.offset = serverOffset S a.entry.direction) :
    safeShape a.entry = true → a.b = bounds a.entry.direction a.entry.count →
      ∀ i ∈ S, inRange a.justified i = true → i ∈ a.ids := by
  intro hs hb i hiS hin
  simp only [safeShape, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hs
  obtain ⟨⟨himp, hcount⟩, hdir⟩ := hs
  unfold PageRec.justified at hin
  rw [hids, hb] at hin ⊢
  generalize hd : a.entry.direction = d at hdir hin hoff ⊢
  cases d with
  | around x =>
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hdir
    rw [htot, hoff] at hin
    simp only [serverTotal, serverOffset] at hin
    simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
    exact window_around hsort a.entry hd himp hdir.1 hdir.2 i hiS hin.1 hin.2
  | range start finish =>
    rw [closedBy_range_counts a.entry _ _ a.total a.offset none none hd] at hin
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hdir
    obtain ⟨h1, hdir⟩ := hdir
    simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
    split at hdir
    · rename_i hle
      exact window_up hsort h1 hle (by simpa using hdir) hcount a.entry hd himp i hiS hin.1 hin.2
    · rename_i hgt
      simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hdir
      obtain ⟨rfl, htop⟩ := hdir
      exact window_down hsort hpos (by omega) htop hcount a.entry hd himp i hiS hin.1 hin.2

/-! ### The records across a move that writes no history -/

/-- No state: nothing in flight. -/
theorem MachOk.stateOf {v : World} {o : OneHistory} {r : RStore} (M : MachOk v o r) (h : v.store.state = none) :
    o.world.requests = [] ∧ o.world.answered = [] := by
  cases hc : o.world.core with
  | none => obtain ⟨_, h2, _, _, _, h6⟩ := M.hm.off hc; exact ⟨h2, h6⟩
  | some s => have := (M.alive (by rw [hc]; rfl)).2; rw [h] at this; cases this

theorem recordsOk_sub {v : World} {o o' : OneHistory} {r : RStore} (K : RecordsOk v o r) (hh : o'.heard = o.heard)
    (sub : ∀ a ∈ o'.world.answered, a ∈ o.world.answered) : RecordsOk v o' r where
  each := fun a ha => (K.each a (sub a ha)).heard hh
  started := fun h => by
    have h0 := K.started h
    cases hl : o'.world.answered with
    | nil => rfl
    | cons a _ => have := sub a (by rw [hl]; exact List.mem_cons_self ..); rw [h0] at this; cases this

theorem recordsOk_setRecord {v : World} {o o' : OneHistory} {r : RStore} (K : RecordsOk v o r)
    (hh : o'.heard = o.heard) {w : HistoryWorld} (hw : w.answered = o.world.answered) {r1 : PageRec}
    (ha : o'.world.answered = (w.setRecord r1).answered) (h1 : RecordOk v o' r r1) : RecordsOk v o' r where
  each := fun a h => by
    rw [ha] at h
    rcases setRecord_mem h with rfl | h
    · exact h1
    · exact (K.each a (hw ▸ h)).heard hh
  started := fun h => by
    rw [ha]; simp only [HistoryWorld.setRecord, hw, K.started h, List.map_nil]

/-- The candidates the host reads: every stored ghost the page justifies that it does not hold (an id of the page is the
server's, heard deleted, or touched above the stored pts, and a stored one heard deleted is the server's or a cleared
top). -/
theorem cands_ghost {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry}
    {cur mine cl : Nat → Prop} {P : Nat} {conf : Bool} (x : ChatCtx v o r c log cur mine cl P conf) {a : PageRec}
    (R : RecG log cur mine (fun _ => False) (OneHistory.Heard o c.peer) P (nextIdOf log) conf c.history r.spacesOf a)
    (hg : a.gaps = 1) (ha : a ∈ o.world.answered) (hk : a.entry.key.peer = c.chat.peer)
    {i : Nat} (hi : i ∈ c.history.stored) (hgh : Ghost log cur (fun _ => False) P c.history i) : i ∉ a.ids := by
  intro hid
  rcases R.ids hg i hid with h | h | h
  · exact hgh.1 h
  · exact (x.ghostIds a ha hk hg i (.inl hid) h hi).elim hgh.1 fun hn => hn hgh.2.1
  · exact h hgh.2.1

theorem commit_answered_sub (w : HistoryWorld) (t : Token) (plan : Plan Token) :
    ∀ a ∈ (w.commit t plan).answered, a ∈ w.answered := by
  obtain ⟨st, an, y, han, he⟩ := commit_frame w t plan
  rw [he]; exact han

theorem recordsOk_quiet {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} {d : HChoice}
    (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r) {W : HistoryWorld}
    (hW : ((o.at r).project (oneChats r v.server)).next d = some W)
    (hm : d.ofMachine = true) : RecordsOk v { o with world := machineOnly W } r := by
  have same : ∀ {W' : HistoryWorld}, W'.answered = o.world.answered →
      RecordsOk v { o with world := machineOnly W' } r :=
    fun h => recordsOk_sub K rfl fun a ha => by simp only [machineOnly] at ha; rw [h] at ha; exact ha
  cases d with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨x, hx, rfl⟩ := hW
    cases x with
    | send t e b => exact same rfl
    | startTimer t y => exact same rfl
    | cancel t => exact same rfl
    | commit t plan =>
      refine recordsOk_sub K rfl fun a ha => ?_
      simp only [machineOnly, HistoryWorld.performEffect] at ha
      exact commit_answered_sub { ((o.at r).project (oneChats r v.server)) with effects := ((o.at r).project (oneChats r v.server)).effects.eraseIdx i } t plan a ha
    | readCandidates t e closed y content =>
      simp only [HistoryWorld.performEffect]
      split
      · rename_i r0 hr
        cases content with
        | none => cases hr
        | some cc =>
          have hr0 : r0 ∈ o.world.answered := List.mem_of_find?_eq_some hr
          obtain ⟨c, hc, hk, hsp, log, cur, mine, cl, P, conf, x, R⟩ := recCtx hv f g H M K hr0
          refine recordsOk_setRecord K rfl rfl rfl (x.build _ rfl _ hk.symm (R.read fun hg j hj hjsp hgh hin => ?_))
          refine List.mem_filter.mpr ⟨?_, ?_⟩
          · show j ∈ (((o.at r).project (oneChats r v.server)).store r0.entry.key.peer).stored
            rw [← hk, project_store hc]; exact hj
          · have := cands_ghost x R hg hr0 hk.symm hj hgh
            simp only [hin]
            simp only [Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem, decide_eq_true_eq,
              decide_eq_false_iff_not]
            refine ⟨?_, by simpa using this⟩
            simpa [HistoryWorld.spacesOf, RStore.spacesOf, OneHistory.project, OneHistory.at] using hjsp
      · exact same rfl
    | confirm t e batch content =>
      simp only [HistoryWorld.performEffect]
      split
      · rename_i r0 hr
        cases content with
        | none => cases hr
        | some cc =>
          have hr0 : r0 ∈ o.world.answered := List.mem_of_find?_eq_some hr
          obtain ⟨c, hc, hk, hsp, log, cur, mine, cl, P, conf, x, R⟩ := recCtx hv f g H M K hr0
          exact recordsOk_setRecord K rfl rfl rfl (x.build _ rfl _ hk.symm (R.askAgain batch))
      · exact same rfl
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨⟨t, e, b, sg⟩, hq, rfl⟩ := hW
    have hqm : (t, e, b, sg) ∈ o.world.requests := List.mem_of_getElem? (filter_some hq).1
    obtain ⟨⟨c, hc, hk⟩, hsp⟩ := M.req _ hqm
    obtain ⟨log, cur, mine, cl, P, conf, x⟩ := chatCtx hv f g H hc
    have hnx : ((o.at r).project (oneChats r v.server)).nextFor e.key.peer ((o.world.sentNewest.lookup t).getD 0 + 1) =
        c.next := by
      rw [← hk]
      exact project_nextFor hc (M.n1 _ hqm c hc hk) fun j hj => x.lt_next ((x.srv j).mp hj)
    have hS : ((o.at r).project (oneChats r v.server)).serverIn e.key.peer e.sp =
        c.chat.server.filter fun i => (r.spacesOf i).contains e.sp := by
      rw [← hk]; exact project_serverIn_any hc _
    have hsort : (c.chat.server.filter fun i => (r.spacesOf i).contains e.sp).Pairwise (· < ·) := x.sorted.filter _
    have hmemS : ∀ j, j ∈ (c.chat.server.filter fun i => (r.spacesOf i).contains e.sp) ↔ cur j ∧ e.sp ∈ r.spacesOf j := by
      intro j; rw [List.mem_filter, x.srv]; simp
    have hstate : v.store.state ≠ none := fun h => by rw [(M.stateOf h).1] at hqm; cases hqm
    refine ⟨fun a ha => ?_, fun h => absurd h hstate⟩
    simp only [machineOnly, List.mem_append, List.mem_singleton] at ha
    rcases ha with ha | rfl
    · exact (K.each a ha).heard rfl
    refine x.build _ rfl _ hk.symm (RecG.born ?_ ?_ ?_ ?_ x.L.curMade ?_ ?_ ?_ rfl rfl rfl)
    · intro j hj; simp only [hS] at hj; exact ((hmemS j).mp (pageOf_sub hj)).1
    · intro hsh j hj hjsp hin
      exact freshWindow_of hsort (fun j hj => (x.L.real j (x.L.curMade j ((hmemS j).mp hj).1).2).1)
        _ (by simp only [hS]) (by simp only [hS]) (by simp only [hS]) hsh.1 hsh.2 j ((hmemS j).mpr ⟨hj, hjsp⟩) hin
    · intro j hj; simp only [hS] at hj; exact ((hmemS j).mp (pageOf_sub hj)).2
    · intro hsh j hj
      have hb : b = bounds e.direction e.count := hsh.2
      simp only [PageRec.justified, hS, hb] at hj ⊢
      exact pageOf_inJust (fun k hk => x.L.real k (x.L.curMade k ((hmemS k).mp hk).1).2) e hsh.1 _ _ j hj
    · intro j hj; rw [← x.next]; exact x.lt_next hj
    · exact hnx.trans x.next
    · rw [← x.next]
      exact M.n1 _ hqm c hc hk
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨⟨t, content, peer, batch⟩, hq, rfl⟩ := hW
    dsimp only
    split
    · rename_i r0 hr
      cases content with
      | none => cases hr
      | some cc =>
        have hr0 : r0 ∈ o.world.answered := List.mem_of_find?_eq_some hr
        obtain ⟨c, hc, hk, hsp, log, cur, mine, cl, P, conf, x, R⟩ := recCtx hv f g H M K hr0
        have hchat : ((some cc).bind ((o.at r).project (oneChats r v.server)).record? |>.map (·.entry.key.peer)).getD peer =
            c.chat.peer := by rw [hr, hk]; rfl
        refine recordsOk_setRecord K rfl rfl rfl (x.build _ rfl _ hk.symm ?_)
        simp only [hchat, project_serverIds hc, project_store hc]
        refine R.confirm (fun j hj => x.g.known j hj) x.L (fun j hj => ?_) (fun j hj hcj hsj => ?_) (fun j hj => ?_)
        · simp only [List.mem_filter, Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem,
            decide_eq_false_iff_not, decide_eq_true_eq] at hj
          exact ⟨fun h => hj.2.1 ((x.srv j).mpr h), hj.2.2⟩
        · simp only [List.mem_filter, Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem,
            decide_eq_false_iff_not, decide_eq_true_eq]
          exact ⟨hj, fun h => hcj ((x.srv j).mp h), hsj⟩
        · simp only [List.mem_filter, List.contains_eq_mem, decide_eq_true_eq] at hj
          exact (x.srv j).mp hj.2
    · exact same rfl
  | fail i | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨⟨_, _, _, _⟩, _, rfl⟩ := hW
    exact same rfl
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hW
    obtain ⟨_, _, rfl⟩ := hW
    exact same rfl
  | deliver i =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hW; exact same (feed_answered _ _)
    · cases hW
  | want peer sp | validate peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · obtain ⟨_, _, hW⟩ := Option.bind_eq_some_iff.mp hW
      split at hW
      · cases hW
      · cases hW; exact same (feed_answered _ _)
    · cases hW
  | link peer sp id =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · split at hW
      · cases hW
      · cases hW; exact same (feed_answered _ _)
    · cases hW
  | unwant | unvalidate | unlink =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp hW; exact same (feed_answered _ _)
  | viewOn peer sp | viewOff peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW <;> cases hW <;> exact same rfl
  | dialogTop peer ns =>
    simp only [HistoryWorld.next] at hW
    obtain ⟨c, _, hW⟩ := Option.bind_eq_some_iff.mp hW
    obtain ⟨top, _, rfl⟩ := Option.map_eq_some_iff.mp hW
    exact same rfl
  | seed peer sp =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · cases hW
    · cases hW; exact same rfl
  | retag peer id e =>
    simp only [HistoryWorld.next] at hW
    split at hW
    · cases hW; exact same rfl
    · cases hW
  | _ => simp [HChoice.ofMachine] at hm

end Proofs
