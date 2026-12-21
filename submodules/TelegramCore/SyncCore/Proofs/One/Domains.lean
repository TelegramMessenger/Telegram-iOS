import Proofs.One.Kept
import Proofs.ChatList.Link
import Proofs.ChatList.Safety
import Proofs.TopicList.Safety
import Proofs.TopicList.Coverage
import Proofs.ReadState.Safety
import Proofs.Outbox.Safety
import Proofs.Refs.Safety
import Proofs.Refs.Live
import Proofs.Refresh.Safety
import Proofs.Counters.Safety
import Proofs.Counters.Agree
import Proofs.Counters.Exact

/-! The queue domains in the one world (phase C3, Task 2, O2). Each domain's world is a projection of `SyncWorld`
(`cWorld` … `uWorld`), and a move of the one world is a move of each projection or leaves it as it was (`sw_cStep` …
`sw_uStep`): an M3 move, a page's record and its observation among them, is each projection's `.main` move; a domain's
own move is its world's; every other move is a stutter. So every reachable one world projects to a reachable domain
world (`sw_cReachable` … `sw_uReachable`), and each domain's theorems hold of the one world's domains: `sw_` and the
theorem's name. -/

namespace Proofs

open Model SyncCore

/-! ### The moves' parts -/

theorem afterMain_cl (w : SyncWorld) (c : Choice) (m : World) : (w.afterMain c m).cl = w.cl.afterMain w.main c := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

theorem afterMain_tl (w : SyncWorld) (c : Choice) (m : World) : (w.afterMain c m).tl = w.tl.afterMain w.main c := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

theorem afterMain_rs (w : SyncWorld) (c : Choice) (m : World) : (w.afterMain c m).rs = w.rs.afterMain w.main c := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

theorem afterMain_ob (w : SyncWorld) (c : Choice) (m : World) : (w.afterMain c m).ob = w.ob.afterMain w.main c := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

theorem afterMain_rf (w : SyncWorld) (c : Choice) (m : World) : (w.afterMain c m).rf = w.rf.afterMain w.main c := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

theorem afterMain_rx (w : SyncWorld) (c : Choice) (m : World) : (w.afterMain c m).rx = w.rx.afterMain w.main c := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

theorem afterMain_ct (w : SyncWorld) (c : Choice) (m : World) :
    (w.afterMain c m).ct = w.ct.noteStats (w.ct.afterMain w.main c) := by
  unfold SyncWorld.afterMain; split
  · rfl
  · split <;> rfl

/-- The host's stats view over a step that changed nothing: nothing to tell again. -/
theorem noteStats_self (x : CounterWorld) : x.noteStats x = x := by
  have h : x.told.filter (fun e => x.confirmedOf e.1 == x.confirmedOf e.1) = x.told :=
    List.filter_eq_self.mpr fun _ _ => beq_self_eq_true _
  simp only [CounterWorld.noteStats, h]

/-- A glue step keeps `main` and every domain (`st` kept opaque: comparing the worlds whole would unfold the step). -/
theorem adopt_domains (v : SyncWorld) (st : One.Stepped Unit) :
    (v.adopt st).main = v.main ∧ (v.adopt st).cl = v.cl ∧ (v.adopt st).tl = v.tl ∧ (v.adopt st).rs = v.rs ∧
      (v.adopt st).ob = v.ob ∧ (v.adopt st).rf = v.rf ∧ (v.adopt st).rx = v.rx ∧ (v.adopt st).ct = v.ct :=
  ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- A move of the one world as its queue domains see it: an M3 move `c`, every domain as its own world's `.main c` step
sets it; or `main` unchanged and each domain unchanged or moved by its own world's move. -/
theorem sw_moves {w w' : SyncWorld} (s : SStep w w') :
    (∃ c, w.main.next c = some w'.main ∧ w'.cl = w.cl.afterMain w.main c ∧ w'.tl = w.tl.afterMain w.main c ∧
        w'.rs = w.rs.afterMain w.main c ∧ w'.ob = w.ob.afterMain w.main c ∧ w'.rf = w.rf.afterMain w.main c ∧
        w'.rx = w.rx.afterMain w.main c ∧ w'.ct = w.ct.noteStats (w.ct.afterMain w.main c)) ∨
    (w'.main = w.main ∧ (w'.cl = w.cl ∨ ∃ d, w.cl.next d = some w'.cl) ∧ (w'.tl = w.tl ∨ ∃ d, w.tl.next d = some w'.tl) ∧
      (w'.rs = w.rs ∨ ∃ d, w.rs.next d = some w'.rs) ∧ (w'.ob = w.ob ∨ ∃ d, w.ob.next d = some w'.ob) ∧
      (w'.rf = w.rf ∨ ∃ d, w.rf.next d = some w'.rf) ∧ (w'.rx = w.rx ∨ ∃ d, w.rx.next d = some w'.rx) ∧
      (w'.ct = w.ct ∨ ∃ d, w.ct.move d = some w'.ct)) := by
  obtain ⟨c, hn⟩ := s
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact .inl ⟨c, by rw [afterMain_main]; exact hm, afterMain_cl .., afterMain_tl .., afterMain_rs ..,
        afterMain_ob .., afterMain_rf .., afterMain_rx .., afterMain_ct ..⟩
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inl ⟨.recordPage ch, hm, rfl, rfl, rfl, rfl, rfl, rfl, (noteStats_self _).symm⟩
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inl ⟨.observe i, hm, rfl, rfl, rfl, rfl, rfl, rfl, (noteStats_self _).symm⟩
  | firstPage cs hole | tick c | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := adopt_domains w _
      exact .inr ⟨h1, .inl h2, .inl h3, .inl h4, .inl h5, .inl h6, .inl h7, .inl h8⟩
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := adopt_domains ({ w with chainEnds := w.chainEnds.eraseIdx i } : SyncWorld) _
      exact .inr ⟨h1, .inl h2, .inl h3, .inl h4, .inl h5, .inl h6, .inl h7, .inl h8⟩
    · cases hn
  | cl d =>
    simp only [SyncWorld.next] at hn
    obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr ⟨rfl, .inr ⟨d, hx⟩, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl⟩
  | tl d =>
    simp only [SyncWorld.next] at hn
    obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr ⟨rfl, .inl rfl, .inr ⟨d, hx⟩, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl⟩
  | rs d =>
    simp only [SyncWorld.next] at hn
    obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr ⟨rfl, .inl rfl, .inl rfl, .inr ⟨d, hx⟩, .inl rfl, .inl rfl, .inl rfl, .inl rfl⟩
  | ob d =>
    simp only [SyncWorld.next] at hn
    obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr ⟨rfl, .inl rfl, .inl rfl, .inl rfl, .inr ⟨d, hx⟩, .inl rfl, .inl rfl, .inl rfl⟩
  | rf d =>
    simp only [SyncWorld.next] at hn
    obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr ⟨rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inr ⟨d, hx⟩, .inl rfl, .inl rfl⟩
  | rx d =>
    simp only [SyncWorld.next] at hn
    obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr ⟨rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inr ⟨d, hx⟩, .inl rfl⟩
  | ct d =>
    simp only [SyncWorld.next] at hn
    obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inr ⟨rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inr ⟨d, hx⟩⟩
  | hs d =>
    rw [sw_hist_eq hn]
    exact .inr ⟨rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl, .inl rfl⟩

/-! ### Each projection steps with the one world -/

theorem sw_cStep {w w' : SyncWorld} (s : SStep w w') : CStep w.cWorld w'.cWorld ∨ w'.cWorld = w.cWorld := by
  rcases sw_moves s with ⟨c, hm, h, -⟩ | ⟨hm, h | ⟨d, h⟩, -⟩
  · exact .inl (.next (.main c) (by simp [CWorld.next, SyncWorld.cWorld, hm, h]))
  · exact .inr (by simp [SyncWorld.cWorld, hm, h])
  · exact .inl (.next (.cl d) (by simp [CWorld.next, SyncWorld.cWorld, hm, h]))

theorem sw_tStep {w w' : SyncWorld} (s : SStep w w') : TStep w.tWorld w'.tWorld ∨ w'.tWorld = w.tWorld := by
  rcases sw_moves s with ⟨c, hm, -, h, -⟩ | ⟨hm, -, h | ⟨d, h⟩, -⟩
  · exact .inl (.next (.main c) (by simp [TWorld.next, SyncWorld.tWorld, hm, h]))
  · exact .inr (by simp [SyncWorld.tWorld, hm, h])
  · exact .inl (.next (.tl d) (by simp [TWorld.next, SyncWorld.tWorld, hm, h]))

theorem sw_rStep {w w' : SyncWorld} (s : SStep w w') : RStep w.rWorld w'.rWorld ∨ w'.rWorld = w.rWorld := by
  rcases sw_moves s with ⟨c, hm, -, -, h, -⟩ | ⟨hm, -, -, h | ⟨d, h⟩, -⟩
  · exact .inl (.next (.main c) (by simp [RWorld.next, SyncWorld.rWorld, hm, h]))
  · exact .inr (by simp [SyncWorld.rWorld, hm, h])
  · exact .inl (.next (.rs d) (by simp [RWorld.next, SyncWorld.rWorld, hm, h]))

theorem sw_oStep {w w' : SyncWorld} (s : SStep w w') : OStep w.oWorld w'.oWorld ∨ w'.oWorld = w.oWorld := by
  rcases sw_moves s with ⟨c, hm, -, -, -, h, -⟩ | ⟨hm, -, -, -, h | ⟨d, h⟩, -⟩
  · exact .inl (.next (.main c) (by simp [OWorld.next, SyncWorld.oWorld, hm, h]))
  · exact .inr (by simp [SyncWorld.oWorld, hm, h])
  · exact .inl (.next (.ob d) (by simp [OWorld.next, SyncWorld.oWorld, hm, h]))

theorem sw_fStep {w w' : SyncWorld} (s : SStep w w') : FStep w.fWorld w'.fWorld ∨ w'.fWorld = w.fWorld := by
  rcases sw_moves s with ⟨c, hm, -, -, -, -, h, -⟩ | ⟨hm, -, -, -, -, h | ⟨d, h⟩, -⟩
  · exact .inl (.next (.main c) (by simp [FWorld.next, SyncWorld.fWorld, hm, h]))
  · exact .inr (by simp [SyncWorld.fWorld, hm, h])
  · exact .inl (.next (.rf d) (by simp [FWorld.next, SyncWorld.fWorld, hm, h]))

theorem sw_rxStep {w w' : SyncWorld} (s : SStep w w') : RXStep w.rxWorld w'.rxWorld ∨ w'.rxWorld = w.rxWorld := by
  rcases sw_moves s with ⟨c, hm, -, -, -, -, -, h, -⟩ | ⟨hm, -, -, -, -, -, h | ⟨d, h⟩, -⟩
  · exact .inl (.next (.main c) (by simp [RXWorld.next, SyncWorld.rxWorld, hm, h]))
  · exact .inr (by simp [SyncWorld.rxWorld, hm, h])
  · exact .inl (.next (.rx d) (by simp [RXWorld.next, SyncWorld.rxWorld, hm, h]))

theorem sw_uStep {w w' : SyncWorld} (s : SStep w w') : UStep w.uWorld w'.uWorld ∨ w'.uWorld = w.uWorld := by
  rcases sw_moves s with ⟨c, hm, -, -, -, -, -, -, h⟩ | ⟨hm, -, -, -, -, -, -, h | ⟨d, h⟩⟩
  · exact .inl (.next (.main c) (by simp [UWorld.next, SyncWorld.uWorld, hm, h]))
  · exact .inr (by simp [SyncWorld.uWorld, hm, h])
  · exact .inl (.next (.ct d) (by simp [UWorld.next, SyncWorld.uWorld, hm, h]))

/-! ### Each projection of a reachable one world is reachable -/

theorem sw_cReachable {w : SyncWorld} (h : SReachable w) : CReachable w.cWorld := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit d hnd hd hlim hok =>
    exact .initial shape baseDate limits policy ptsTotalLimit d.dialogs d.nextDate d.pinned hnd hd hlim hok.dialogs
      hok.dates hok.pinnedNodup hok.pinnedListed
  | fresh shape baseDate limits policy ptsTotalLimit resetPage d hnd hd hlim hok =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage d.dialogs d.nextDate d.pinned hnd hd hlim
      hok.dialogs hok.dates hok.pinnedNodup hok.pinnedListed
  | step _ s ih =>
    rcases sw_cStep s with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

theorem sw_tReachable {w : SyncWorld} (h : SReachable w) : TReachable w.tWorld := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit d hnd hd hlim hok =>
    exact .initial shape baseDate limits policy ptsTotalLimit d.topics d.topicsNextDate hnd hd hlim hok.topics
      hok.topicDates
  | fresh shape baseDate limits policy ptsTotalLimit resetPage d hnd hd hlim hok =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage d.topics d.topicsNextDate hnd hd hlim
      hok.topics hok.topicDates
  | step _ s ih =>
    rcases sw_tStep s with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

theorem sw_rReachable {w : SyncWorld} (h : SReachable w) : RReachable w.rWorld := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit d hnd hd hlim hok =>
    exact .initial shape baseDate limits policy ptsTotalLimit d.rsChats hnd hd hlim hok.rsKeys hok.rsOwed
  | fresh shape baseDate limits policy ptsTotalLimit resetPage d hnd hd hlim hok =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage d.rsChats hnd hd hlim hok.rsKeys hok.rsOwed
  | step _ s ih =>
    rcases sw_rStep s with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

theorem sw_oReachable {w : SyncWorld} (h : SReachable w) : OReachable w.oWorld := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit d hnd hd hlim hok =>
    exact .initial shape baseDate limits policy ptsTotalLimit hnd hd hlim
  | fresh shape baseDate limits policy ptsTotalLimit resetPage d hnd hd hlim hok =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage hnd hd hlim
  | step _ s ih =>
    rcases sw_oStep s with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

theorem sw_fReachable {w : SyncWorld} (h : SReachable w) : FReachable w.fWorld := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit d hnd hd hlim hok =>
    exact .initial shape baseDate limits policy ptsTotalLimit d.refKeys hnd hd hlim hok.refKeys
  | fresh shape baseDate limits policy ptsTotalLimit resetPage d hnd hd hlim hok =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage d.refKeys hnd hd hlim hok.refKeys
  | step _ s ih =>
    rcases sw_fStep s with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

theorem sw_rxReachable {w : SyncWorld} (h : SReachable w) : RXReachable w.rxWorld := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit d hnd hd hlim hok =>
    exact .initial shape baseDate limits policy ptsTotalLimit hnd hd hlim
  | fresh shape baseDate limits policy ptsTotalLimit resetPage d hnd hd hlim hok =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage hnd hd hlim
  | step _ s ih =>
    rcases sw_rxStep s with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

theorem sw_uReachable {w : SyncWorld} (h : SReachable w) : UReachable w.uWorld := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit d hnd hd hlim hok =>
    exact .initial shape baseDate limits policy ptsTotalLimit d.ctChats hnd hd hlim hok.ctKeys hok.ctInitial
  | fresh shape baseDate limits policy ptsTotalLimit resetPage d hnd hd hlim hok =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage d.ctChats hnd hd hlim hok.ctKeys hok.ctInitial
  | step _ s ih =>
    rcases sw_uStep s with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

/-! ### A move of one domain is its world's move -/

theorem sw_main_cWorld {w w' : SyncWorld} {c : Choice} (hn : w.next (.main c) = some w') :
    w.cWorld.next (.main c) = some w'.cWorld := by
  simp only [SyncWorld.next] at hn
  split at hn
  · cases hn
  · obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    simp [CWorld.next, SyncWorld.cWorld, hm, afterMain_main, afterMain_cl]

theorem sw_tl_next {w w' : SyncWorld} {c : TlChoice} (hn : w.next (.tl c) = some w') :
    w.tWorld.next (.tl c) = some w'.tWorld := by
  simp only [SyncWorld.next] at hn
  obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
  simp [TWorld.next, SyncWorld.tWorld, hx]

theorem sw_rx_next {w w' : SyncWorld} {c : RxChoice} (hn : w.next (.rx c) = some w') :
    w.rxWorld.next (.rx c) = some w'.rxWorld := by
  simp only [SyncWorld.next] at hn
  obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hn
  simp [RXWorld.next, SyncWorld.rxWorld, hx]

/-! ### The chat list's theorems (M4, M8a) -/

theorem sw_covered_always {w : SyncWorld} (h : SReachable w) : ChatListCovered w.cl := covered_always (sw_cReachable h)

theorem sw_cl_first_launch_lists_page {w w' : SyncWorld} (h : SReachable w) {i : Nat}
    (hn : w.next (.main (.commitFirstLaunch i)) = some w') (hs : w.main.store.state = none) :
    w'.cl.core.isSome = true ∧ w'.cl.dialogs = w.cl.dialogs ∧
      PageAfter w'.cl.dialogs w'.cl.pinned w'.cl.store w.main.resetPage :=
  cl_first_launch_lists_page (sw_cReachable h) (sw_main_cWorld hn) hs

theorem sw_cl_silent_before_state {w : SyncWorld} (h : SReachable w) : w.main.store.state = none → w.cl.core = none :=
  cl_silent_before_state (sw_cReachable h)

/-! ### The topic lists' theorems (M5c) -/

theorem sw_tlInv_always {w : SyncWorld} (h : SReachable w) : TlInv w.tl := tlInv_always (sw_tReachable h)

theorem sw_removes_only_deleted {w w' : SyncWorld} (h : SReachable w) {c : TlChoice} (hs : w.next (.tl c) = some w') :
    ∀ t ∈ w.tl.store.topics, w'.tl.store.find t.peer t.thread = none → (t.peer, t.thread) ∈ w.tl.deleted :=
  removes_only_deleted (sw_tReachable h) (sw_tl_next hs)

theorem sw_read_never_lowered {w w' : SyncWorld} (h : SReachable w) {c : TlChoice} (hs : w.next (.tl c) = some w') :
    ∀ t ∈ w.tl.store.topics, ∀ u, w'.tl.store.find t.peer t.thread = some u → t.readId ≤ u.readId :=
  read_never_lowered (sw_tReachable h) (sw_tl_next hs)

theorem sw_tl_covered_always {w : SyncWorld} (h : SReachable w) : TopicListCovered w.tl :=
  tl_covered_always (sw_tReachable h)

theorem sw_tl_silent_before_state {w : SyncWorld} (h : SReachable w) : w.main.store.state = none → w.tl.core = none :=
  tl_silent_before_state (sw_tReachable h)

/-! ### The read state's theorems (M6a) -/

theorem sw_rsInv_always {w : SyncWorld} (h : SReachable w) : RsInv w.rs := rsInv_always (sw_rReachable h)

theorem sw_rs_local_never_lowered {w w' : SyncWorld} (s : SStep w w') (k : ReadState.Key) :
    w.rs.localOf k ≤ w'.rs.localOf k := by
  rcases sw_rStep s with hs | he
  · exact rs_local_never_lowered hs k
  · have h : w'.rs = w.rs := congrArg RWorld.rs he
    rw [h]; exact Nat.le_refl _

theorem sw_rs_server_never_lowered {w w' : SyncWorld} (s : SStep w w') (k : ReadState.Key) :
    w.rs.serverOf k ≤ w'.rs.serverOf k := by
  rcases sw_rStep s with hs | he
  · exact rs_server_never_lowered hs k
  · have h : w'.rs = w.rs := congrArg RWorld.rs he
    rw [h]; exact Nat.le_refl _

theorem sw_rs_commit_never_below_local (w : SyncWorld) (t : Token) (p : ReadState.Plan Token) (k : ReadState.Key) :
    (w.rs.performEffect (.commit t p)).localOf k = w.rs.localOf k ∨
      (k = p.key ∧ w.rs.localOf k ≤ p.mark ∧ (w.rs.performEffect (.commit t p)).localOf k = p.mark) :=
  rs_commit_never_below_local w.rs t p k

theorem sw_rs_owed_always {w : SyncWorld} (h : SReachable w) : ∀ c ∈ w.rs.chats, c.owed := rs_owed_always (sw_rReachable h)

theorem sw_rs_silent_before_state {w : SyncWorld} (h : SReachable w) : w.main.store.state = none → w.rs.core = none :=
  rs_silent_before_state (sw_rReachable h)

/-! ### The outbox's theorems (M6b) -/

theorem sw_obInv_always {w : SyncWorld} (h : SReachable w) : ObInv w.ob := obInv_always (sw_oReachable h)

theorem sw_ob_no_lost_change {w : SyncWorld} (h : SReachable w) :
    ∀ c ∈ w.ob.localChanges, w.ob.inOutbox c ∨ w.ob.serverReflects c ∨ w.ob.superseded c ∨ w.ob.definitelyRejected c :=
  ob_no_lost_change (sw_oReachable h)

theorem sw_ob_change_kept {w : SyncWorld} (h : SReachable w) :
    ∀ c ∈ w.ob.changes, w.ob.inOutbox c ∨ w.ob.serverReflects c ∨ w.ob.definitelyRejected c :=
  ob_change_kept (sw_oReachable h)

theorem sw_ob_silent_before_state {w : SyncWorld} (h : SReachable w) : w.main.store.state = none → w.ob.core = none :=
  ob_silent_before_state (sw_oReachable h)

/-! ### The follow-ups' theorems (M7b) -/

theorem sw_refs_registered {w : SyncWorld} (h : SReachable w) :
    ∀ c ∈ w.rf.chats, c.settled < c.gen → c.pending.isSome = true :=
  refs_registered (sw_fReachable h)

theorem sw_refs_never_resurrect {w : SyncWorld} (h : SReachable w) :
    ∀ c ∈ w.rf.chats, ∀ t ∈ c.targets, t.deleted = true → t.stored = none :=
  refs_never_resurrect (sw_fReachable h)

theorem sw_refs_no_overwrite (w : SyncWorld) (e : Refs.Effect Token) : RfKeepsAll w.rf (w.rf.performEffect e) :=
  refs_no_overwrite w.rf e

theorem sw_rf_silent_before_state {w : SyncWorld} (h : SReachable w) : w.main.store.state = none → w.rf.core = none :=
  rf_silent_before_state (sw_fReachable h)

/-! ### The refresh machine's theorems (launch sync time, Part 4a) -/

theorem sw_rx_slots_reachable {w : SyncWorld} (h : SReachable w) : ∀ s, w.rx.core = some s → s.slotsOk :=
  rx_slots_reachable (sw_rxReachable h)

theorem sw_rx_held_sends_subset {w w' : SyncWorld} (h : SReachable w) (hh : w.rx.held = true) {i : Nat}
    (hn : w.next (.rx (.perform i)) = some w') : w'.rx.requests = w.rx.requests :=
  rx_held_sends_subset (sw_rxReachable h) hh (sw_rx_next hn)

theorem sw_rx_silent_before_state {w : SyncWorld} (h : SReachable w) : w.main.store.state = none → w.rx.core = none :=
  rx_silent_before_state (sw_rxReachable h)

/-! ### The unread counters' theorems -/

theorem sw_counters_consistent_always {w : SyncWorld} (h : SReachable w) :
    ∀ c ∈ w.ct.chats, ∀ i, c.index = some i → i.Inv :=
  counters_consistent_always (sw_uReachable h)

theorem sw_counters_agree_always {w : SyncWorld} (h : SReachable w) : ∀ c ∈ w.ct.chats, ∀ i, c.index = some i →
    c.readAll = none → ∀ id, i.known id = true → ¬ w.ct.exempt c id → (id ∈ i.members ↔ id ∈ c.server) :=
  counters_agree_always (sw_uReachable h)

theorem sw_counters_confirmed_exact {w : SyncWorld} (h : SReachable w) : ∀ c ∈ w.ct.chats, ∀ i, c.index = some i →
    i.confirmed = true → w.ct.Exact c → i.count = c.server.length :=
  counters_confirmed_exact (sw_uReachable h)

theorem sw_ct_silent_before_state {w : SyncWorld} (h : SReachable w) : w.main.store.state = none → w.ct.core = none :=
  ct_silent_before_state (sw_uReachable h)

end Proofs
