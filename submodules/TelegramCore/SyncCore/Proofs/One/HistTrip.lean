import Proofs.One.HistAlive
import Proofs.One.HistChats
import Proofs.One.HistSame
import Proofs.One.SwDomains

/-!
History's run in the one world (phase C4d, Task 4; phase C4f): at a synced, terminal one world, history's quiescent run
from its projection without the left channels' chats (`projL`) is a run of `.hs` moves, each landing on a world whose
projection is the run's next world but for how its stores are listed (`HSame`), until a commit takes a heard id out of a
store; then it starts again from that world, with fewer heard ids left to take out. A refusal of a chat the projection
does not know is the one world's refusal of a left channel's; any other move is the full projection's (`next_chats`).
Then `sw_synced_reachable_left`, and `sw_synced_reachable` with no channel left.
-/

namespace Proofs

open Model SyncCore SyncCore.History

theorem keeps_m3 {v v' : World} {c : Choice} (hm : v.next c = some v') (hmu : ∀ m, c ≠ .mutate m)
    (hl : ∀ i, c ≠ .leave i) (hr : ∀ i, c ≠ .rejoin i) :
    v'.chan.left = v.chan.left ∧ (Fits v.server → Fits v'.server) :=
  ⟨left_next hm hl hr, fun f => fits_next_fwd hm hmu f⟩

/-- A quiescent move of the one world keeps the channels left and the server's ids within the holes' range. -/
theorem sq_keeps {w w' : SyncWorld} (s : SQuiescentStep w w') :
    w'.main.chan.left = w.main.chan.left ∧ (Fits w.main.server → Fits w'.main.server) := by
  obtain ⟨c, hq, -, hn⟩ := s
  have same : w'.main = w.main → w'.main.chan.left = w.main.chan.left ∧ (Fits w.main.server → Fits w'.main.server) :=
    fun he => ⟨by rw [he], fun f => he ▸ f⟩
  cases c with
  | main c =>
    simp only [SChoice.quiescent] at hq
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      rw [afterMain_main]
      exact keeps_m3 hm (by rintro _ rfl; simp [Choice.quiescent] at hq)
        (by rintro _ rfl; simp [Choice.quiescent] at hq) (by rintro _ rfl; simp [Choice.quiescent] at hq)
  | answerPage ch => simp [SChoice.quiescent] at hq
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    rw [observed_main]
    exact keeps_m3 hm (by simp) (by simp) (by simp)
  | firstPage cs hole | tick c | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact same (adopt_rstore w _).2
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact same (adopt_rstore ({ w with chainEnds := w.chainEnds.eraseIdx i } : SyncWorld) _).2
    · cases hn
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ =>
    exact same (by rw [sw_domain_eq rfl hn])
  | hs d => exact same (by rw [sw_hist_eq hn])

/-! ### The projection after a move of history's machine -/

theorem filterMap_congr_mem {α β : Type} {f g : α → Option β} : ∀ {l : List α}, (∀ x ∈ l, f x = g x) →
    l.filterMap f = l.filterMap g
  | [], _ => rfl
  | x :: l, h => by
    simp only [List.filterMap_cons, h x (List.mem_cons_self ..),
      filterMap_congr_mem (l := l) fun y hy => h y (List.mem_cons_of_mem _ hy)]

/-- The chats after a move: each with the history the move left. -/
theorem oneChats_adopt (r : RStore) (server : Server) (y : HistoryWorld) :
    oneChats (r.adoptHistories (oneChats r server) y) server =
      (oneChats r server).map fun c => { c with history := y.store c.chat.peer } := by
  have S := adoptHistories_same r (oneChats r server) y
  have acc : ∀ p ∈ server.shape.accountChats, r.state.isSome = true →
      accountChat (r.adoptHistories (oneChats r server) y) server p =
        { accountChat r server p with history := y.store (accountChat r server p).chat.peer } := by
    intro p hp hs
    have hm : accountChat r server p ∈ oneChats r server := by
      unfold oneChats; rw [if_pos hs]; exact List.mem_append_left _ (List.mem_map_of_mem hp)
    have hq : ∀ i, p.toPeerId ≠ .channel i := fun i he => by
      have := shape_chat_not_self hp
      cases p <;> simp_all [Peer.toPeerId, Shape.accountChats]
    have e := adopt_chat (r := r) (server := server) y p.toPeerId hq
    have hf : (oneChats r server).find? (·.peer == p.toPeerId) = some (accountChat r server p) := find_peer hm
    rw [hf] at e
    unfold accountChat at e ⊢
    rw [e]
  have chn : ∀ ch ∈ server.shape.channels, (r.channelStates.lookup ch).isSome = true →
      channelChat (r.adoptHistories (oneChats r server) y) server ch =
        { channelChat r server ch with history := y.store (channelChat r server ch).chat.peer } := by
    intro ch hch hl
    have hm : channelChat r server ch ∈ oneChats r server := by
      unfold oneChats
      refine List.mem_append_right _ (List.mem_filterMap.mpr ⟨ch, hch, ?_⟩)
      cases hx : r.channelStates.lookup ch with
      | none => rw [hx] at hl; cases hl
      | some _ => rfl
    have e := adopt_channel (r := r) (server := server) y ch
    have hf : (oneChats r server).find? (·.peer == .channel ⟨ch⟩) = some (channelChat r server ch) := find_peer hm
    rw [hf] at e
    unfold channelChat at e ⊢
    rw [e]
  generalize r.adoptHistories (oneChats r server) y = R at acc chn S ⊢
  have hO : oneChats r server = (if r.state.isSome then server.shape.accountChats.map (accountChat r server) else []) ++
      server.shape.channels.filterMap fun c => (r.channelStates.lookup c).map fun _ => channelChat r server c := rfl
  unfold oneChats
  rw [← hO, S.state, S.channelStates, hO, List.map_append]
  congr 1
  · split
    · rename_i hs
      rw [List.map_map]
      exact List.map_congr_left fun p hp => acc p hp hs
    · rfl
  · rw [List.map_filterMap]
    apply filterMap_congr_mem
    intro ch hch
    cases hx : r.channelStates.lookup ch with
    | none => rfl
    | some _ => simp only [Option.map_some, Option.some.injEq]; exact chn ch hch (by rw [hx]; rfl)

theorem find_keys (g : Nat → HStore) (k : Nat) : ∀ L : List Nat,
    (((L.map fun x => (x, g x)).find? (·.1 == k)).map (·.2)).getD {} = if k ∈ L then g k else {}
  | [] => by simp
  | x :: L => by
    simp only [List.map_cons, List.find?_cons, List.mem_cons]
    by_cases hx : x = k
    · subst hx; simp
    · have : (x == k) = false := by simpa using hx
      rw [this]
      simp only [find_keys g k L]
      by_cases hk : k ∈ L
      · simp [hk]
      · simp [hk, Ne.symm hx]

/-- The projection after a move of history's machine that reached `y` from the projection. -/
def afterHs (o : OneHistory) (r : RStore) (server : Server) (y : HistoryWorld) : HistoryWorld :=
  (({ o with world := machineOnly y } : OneHistory).at (r.adoptHistories (oneChats r server) y)).project
    (oneChats (r.adoptHistories (oneChats r server) y) server)

/-- The projection after a move of history's machine from it is the world the move reached, but for how its stores
are listed, while the move took no heard id out of a store. -/
theorem project_after {o : OneHistory} {r : RStore} {server : Server} {d : HChoice} {y : HistoryWorld}
    (hq : d.quiescent = true) (hn : ((o.at r).project (oneChats r server)).next d = some y)
    (hw : ∀ k, (∀ c ∈ oneChats r server, c.chat.peer ≠ k) → y.store k = {})
    (hdel : (afterHs o r server y).deleted = ((o.at r).project (oneChats r server)).deleted) :
    HSame y (afterHs o r server y) := by
  have F := qframe_next hq hn
  unfold afterHs at hdel ⊢
  rw [oneChats_adopt] at hdel ⊢
  generalize oneChats r server = L at hn hw hdel F
  refine ⟨?_, fun k => ?_⟩
  · obtain ⟨hc, hn', hg, hs, hcl, hd⟩ := F
    generalize y.store = g at hdel ⊢
    simp only [OneHistory.project, OneHistory.at, machineOnly, adoptHistories_spaces] at hdel hc hn' hg hs hcl hd ⊢
    clear hn hw
    cases y
    simp only at hc hn' hg hs hcl hd hdel ⊢
    simp only [HistoryWorld.mk.injEq, List.map_map]
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
    all_goals first | trivial | (rw [hc]; rfl) | (rw [hn', List.foldl_map]) | (rw [hdel, hd]) | (rw [hg]) |
      (rw [hcl, List.flatMap_map]) | (rw [hs]) | (rw [hs]; rfl) | skip
  · have e : ((({ o with world := machineOnly y } : OneHistory).at (r.adoptHistories L y)).project
        (L.map fun c => { c with history := y.store c.chat.peer })).stores =
        (L.map (·.chat.peer)).map (fun x => (x, y.store x)) := by
      simp only [OneHistory.project, List.map_map]; rfl
    show (((_ : HistoryWorld).stores.find? (·.1 == k)).map (·.2)).getD {} = y.store k
    rw [e, find_keys]
    split
    · rfl
    · rename_i hk
      exact (hw k fun c hc he => hk (List.mem_map.mpr ⟨c, hc, he⟩)).symm

/-! ### What the app's process deleted only grows -/

theorem filter_len_mono {α : Type} {p q : α → Bool} : ∀ {l : List α}, (∀ x ∈ l, p x = true → q x = true) →
    (l.filter p).length ≤ (l.filter q).length
  | [], _ => Nat.le_refl _
  | x :: l, h => by
    have ih := filter_len_mono (l := l) fun y hy => h y (List.mem_cons_of_mem _ hy)
    have hx := h x (List.mem_cons_self ..)
    simp only [List.filter_cons]
    cases hp : p x <;> cases hq : q x <;> simp_all <;> omega

theorem filter_eq_of_len {α : Type} {p q : α → Bool} : ∀ {l : List α}, (∀ x ∈ l, p x = true → q x = true) →
    (l.filter p).length = (l.filter q).length → l.filter p = l.filter q
  | [], _, _ => rfl
  | x :: l, h, he => by
    have h' : ∀ y ∈ l, p y = true → q y = true := fun y hy => h y (List.mem_cons_of_mem _ hy)
    have hm := filter_len_mono h'
    have hx := h x (List.mem_cons_self ..)
    simp only [List.filter_cons] at he ⊢
    cases hp : p x <;> cases hq : q x <;> simp only [hp, hq, Bool.false_eq_true, ↓reduceIte, List.length_cons] at he ⊢
    · exact filter_eq_of_len h' he
    · have := filter_len_mono (l := l) (p := p) (q := q) h'; omega
    · simp [hp, hq] at hx
    · rw [filter_eq_of_len h' (by omega)]

/-- A quiescent move from the projection keeps out of the stores what the app's process deleted. -/
theorem deleted_grow {o : OneHistory} {L : List OneChat} {cs : List HChat} {d : HChoice} {y : HistoryWorld}
    (hg : HGood { o.project L with chats := cs }) (hq : d.quiescent = true)
    (hn : ({ o.project L with chats := cs } : HistoryWorld).next d = some y) :
    ∀ x ∈ o.heard, (L.any (·.chat.peer == x.1) && L.all fun c =>
        c.chat.peer != x.1 || !(c.history.stored.contains x.2 || c.chat.server.contains x.2)) = true →
      ((L.map fun c => { c with history := y.store c.chat.peer }).any (·.chat.peer == x.1) &&
        (L.map fun c => { c with history := y.store c.chat.peer }).all fun c =>
          c.chat.peer != x.1 || !(c.history.stored.contains x.2 || c.chat.server.contains x.2)) = true := by
  intro x hx hp
  have hi : HInv y := HInv.next hg.inv hg.gaps hg.anchor (by cases d <;> simp_all [HChoice.quiescent, HChoice.isPushBatch]) hn
  have hdel : x ∈ y.deleted := by
    rw [(qframe_next hq hn).deleted]
    show x ∈ o.heard.filter _
    exact List.mem_filter.mpr ⟨hx, hp⟩
  have hoff := (hi.deletedOff x.1 x.2 hdel).2.1
  simp only [Bool.and_eq_true, List.any_map, List.all_map, List.any_eq_true, List.all_eq_true, Function.comp_apply] at hp ⊢
  refine ⟨hp.1, fun c hc => ?_⟩
  have h1 := hp.2 c hc
  simp only [Bool.or_eq_true, bne_iff_ne, ne_eq, Bool.not_eq_true', Bool.or_eq_false_iff] at h1 ⊢
  rcases h1 with h1 | ⟨-, h2⟩
  · exact .inl h1
  · by_cases he : c.chat.peer = x.1
    · refine .inr ⟨?_, h2⟩
      rw [he]
      simpa using hoff
    · exact .inl he

/-! ### A move of history's machine from the projection is the one world's -/

theorem refused_none (o : OneHistory) (d : HChoice) : o.refused [] d = none := by
  unfold OneHistory.refused
  split
  · split <;> simp
  · split <;> simp
  · rfl

/-- A quiescent move but a refusal of history's world from the one world's projection is the machine's. -/
theorem ofMachine_of_project {W : SyncWorld} (h : SReachable W) (f : Fits W.main.server) {d : HChoice}
    (hq : d.quiescent = true) (hnr : ∀ i, d ≠ .refuse i ∧ d ≠ .refuseConfirm i) {y : HistoryWorld}
    (hn : ((W.hist.at W.rstore).project (oneChats W.rstore W.main.server)).next d = some y) : d.ofMachine = true := by
  obtain ⟨-, -, -, M⟩ := sw_oneInv_always h f
  have S := sw_well_always h f
  have hview : ∀ p sp, (p, sp) ∈ W.hist.world.viewing → sp.valid = true := fun p sp hm => (M.view _ hm).2
  cases d <;> simp only [HChoice.quiescent, Bool.false_eq_true] at hq <;> simp only [HChoice.ofMachine]
  case refuse i => exact absurd rfl (hnr i).1
  case refuseConfirm i => exact absurd rfl (hnr i).2
  case want p sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hc
      simp only [Bool.and_eq_true, List.contains_iff_mem] at hc
      simp [hview p sp hc.2]
    · cases hn
  case validate p sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hc
      simp only [Bool.and_eq_true, List.contains_iff_mem] at hc
      simp [hview p sp hc.1.2]
    · cases hn
  case deliverOwed p more =>
    exfalso
    simp only [HistoryWorld.next] at hn
    have hb := (project_store_main (o := W.hist) (sw_main_reachable h) S.store p).behind
    cases hc : ((W.hist.at W.rstore).project (oneChats W.rstore W.main.server)).chat? p with
    | none => rw [hc] at hn; cases hn
    | some c =>
      rw [hc] at hn
      simp only [Option.bind_some] at hn
      split at hn
      · cases hn
      · rename_i b rest hbr
        rw [hb] at hbr; cases hbr

/-- The one world after a move of history's machine that reached `y` from its projection. -/
def hsAfter (v : SyncWorld) (y : HistoryWorld) : SyncWorld :=
  let hist : OneHistory := { v.hist with world := machineOnly y }
  { v with hist, rstore := v.rstore.adoptHistories (oneChats v.rstore v.main.server) y }

theorem joinClear_of_quiescent {o : OneHistory} {r : RStore} {server : Server} {d : HChoice} (hq : d.quiescent = true) :
    o.joinClear r server d = true := by
  cases d <;> simp_all [HChoice.quiescent, OneHistory.joinClear]

/-- The one world's move of history's machine, a move but a refusal that the one world does not refuse. -/
theorem hs_step {v : SyncWorld} (h : SReachable v) (f : Fits v.main.server) {d : HChoice} (hq : d.quiescent = true)
    (hnr : ∀ i, d ≠ .refuse i ∧ d ≠ .refuseConfirm i) {y : HistoryWorld}
    (hn : ((v.hist.at v.rstore).project (oneChats v.rstore v.main.server)).next d = some y)
    (hr : v.hist.refused v.main.chan.left d = none) :
    v.next (.hs d) = some (hsAfter v y) := by
  have hj : v.hist.joinClear v.rstore v.main.server d = true := joinClear_of_quiescent hq
  have hsp : y.spaces = v.rstore.spaces := (qframe_next hq hn).spaces
  simp only [SyncWorld.next, OneHistory.next, ofMachine_of_project h f hq hnr hn, hj, Bool.true_and, ↓reduceIte, hr, hn,
    Option.map_some]
  rw [hsp, withSpaces_eq _ (adoptHistories_spaces _ _ _)]
  rfl

/-! ### History's run in the one world -/

/-- History's projection of a one world. -/
def projW (v : SyncWorld) : HistoryWorld := (v.hist.at v.rstore).project (oneChats v.rstore v.main.server)

/-- History's projection of a one world without its left channels' chats (phase C4f): the world history's run starts
from. -/
def projL (v : SyncWorld) : HistoryWorld := projLive v.hist v.rstore v.main.server v.main.chan.left

/-- A left channel's chat confirms nothing. -/
theorem oneChats_left_rec {r : RStore} {server : Server} {left : List Nat} {c : OneChat} (hc : c ∈ oneChats r server)
    (hl : leftKey left c.chat.peer = true) : c.chat.reconciles = false := by
  obtain ⟨ch, -, he⟩ := List.any_eq_true.mp hl
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch', _, _, rfl⟩
  · exact absurd (beq_iff_eq.mp he).symm (accountKey_ne hp ch)
  · rfl

/-- The projection without the left channels' chats is the projection but for its chats. -/
theorem projL_chats (v : SyncWorld) : HChats (projW v) (projL v) where
  eq := rfl
  recs := fun k => by
    rcases project_store_some (r := v.rstore) (server := v.main.server) (k := k) with hn | ⟨c, hc, rfl⟩
    · simp only [HistoryWorld.reconciles]
      unfold projL projW
      rw [projLive_chat?_none (fun d hd he => absurd he (hn d hd)), project_chat?_none hn]
    · cases hl : leftKey v.main.chan.left c.chat.peer
      · simp only [HistoryWorld.reconciles]
        unfold projL projW
        rw [projLive_chat? hc hl, project_chat? hc]
      · simp only [HistoryWorld.reconciles]
        unfold projL projW
        rw [projLive_chat?_left hc hl, project_chat? hc]
        simp [oneChats_left_rec hc hl]
  sub := fun k x h => by
    have hk : ((projL v).chat? k).isSome = true := by rw [h]; rfl
    obtain ⟨c, hc, hl, rfl⟩ := projLive_known hk
    unfold projL at h
    rw [projLive_chat? hc hl] at h
    cases h
    exact project_chat? hc

theorem left_of_unknown {v : SyncWorld} {k : Nat} (hk : KeyOf v.rstore v.main.server k)
    (hn : ((projL v).chat? k).isNone = true) : leftKey v.main.chan.left k = true := by
  obtain ⟨c, hc, rfl⟩ := hk
  cases hl : leftKey v.main.chan.left c.chat.peer
  · unfold projL at hn; rw [projLive_chat? hc hl] at hn; cases hn
  · rfl

/-- The chat a confirmation's answer reads is one the projection has. -/
theorem keyOf_confirmChat {v : World} {o : OneHistory} {r : RStore} (M : MachOk v o r)
    {q : Token × Option Token × Nat × List Nat} (hq : q ∈ o.world.confirms) : KeyOf r v.server (o.world.confirmChat q) := by
  unfold HistoryWorld.confirmChat
  cases hr : q.2.1.bind o.world.record? with
  | none => exact M.conf q hq
  | some a =>
    obtain ⟨t, _, ha⟩ := Option.bind_eq_some_iff.mp hr
    exact (M.ans a (List.mem_of_find?_eq_some ha)).1

/-- A move but a refusal from the projection without the left channels' chats answers no left channel's. -/
theorem refused_live {v : SyncWorld} {d : HChoice} {y : HistoryWorld} (hn : (projL v).next d = some y) :
    v.hist.refused v.main.chan.left d = none := by
  cases d with
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨q, hq, -⟩ := hn
    obtain ⟨hq1, hk⟩ := filter_some hq
    obtain ⟨c, hc, hl, he⟩ := projLive_known hk
    have hq1' : v.hist.world.requests[i]? = some q := hq1
    unfold OneHistory.refused
    simp only [hq1']
    unfold leftKey at hl
    rw [← he]; simp [hl]
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨q, hq, -⟩ := hn
    obtain ⟨hq1, hk⟩ := filter_some hq
    obtain ⟨c, hc, hl, he⟩ := projLive_known hk
    have hq1' : v.hist.world.confirms[i]? = some q := hq1
    have hcc : (projL v).confirmChat q = v.hist.world.confirmChat q := rfl
    unfold OneHistory.refused
    simp only [hq1']
    unfold leftKey at hl
    rw [← hcc, ← he]; simp [hl]
  | _ => rfl

/-- The ids the app's process heard deleted that a store still holds or the server has: a commit only takes them out. -/
def heardLeft (v : SyncWorld) : Nat := v.hist.heard.length - (projW v).deleted.length

/-- `v'` is `v` but for history's machine and the finer store. -/
def HsMoved (v v' : SyncWorld) : Prop := v' = { v with hist := v'.hist, rstore := v'.rstore }

theorem HsMoved.refl (v : SyncWorld) : HsMoved v v := rfl

theorem HsMoved.trans {a b c : SyncWorld} (h1 : HsMoved a b) (h2 : HsMoved b c) : HsMoved a c := by
  unfold HsMoved at *; rw [h2, h1]

theorem HsMoved.main {v v' : SyncWorld} (h : HsMoved v v') : v'.main = v.main := by rw [h]

theorem hsAfter_moved (v : SyncWorld) (y : HistoryWorld) : HsMoved v (hsAfter v y) := rfl

/-- A refusal from the projection without the left channels' chats is the one world's refusal of a left channel's
request. -/
theorem refuse_step {v : SyncWorld} (h : SReachable v) (f : Fits v.main.server) {i : Nat} {y : HistoryWorld}
    (hn : (projL v).next (.refuse i) = some y) :
    ∃ v', v.next (.hs (.answer i)) = some v' ∧ HsMoved v v' ∧ heardLeft v' = heardLeft v ∧ projL v' = y := by
  obtain ⟨-, -, -, M⟩ := sw_oneInv_always h f
  simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
  obtain ⟨⟨t, e, b, g⟩, hq, rfl⟩ := hn
  obtain ⟨hq1, hk⟩ := filter_some hq
  have hq1' : v.hist.world.requests[i]? = some (t, e, b, g) := hq1
  have hl := left_of_unknown (M.req _ (List.mem_of_getElem? hq1')).1 hk
  unfold leftKey at hl
  refine ⟨{ v with hist := { v.hist with world :=
      { v.hist.world with requests := v.hist.world.requests.eraseIdx i,
                          inbox := v.hist.world.inbox ++ [.answered t (.failed leftError)] } } }, ?_, rfl, rfl, rfl⟩
  simp only [SyncWorld.next, OneHistory.next, HChoice.ofMachine, OneHistory.joinClear, Bool.and_self, ↓reduceIte,
    OneHistory.refused, hq1', hl, Option.map_some]

/-- A refusal of a confirmation from the projection without the left channels' chats is the one world's refusal of a
left channel's. -/
theorem refuseConfirm_step {v : SyncWorld} (h : SReachable v) (f : Fits v.main.server) {i : Nat} {y : HistoryWorld}
    (hn : (projL v).next (.refuseConfirm i) = some y) :
    ∃ v', v.next (.hs (.confirmAnswer i)) = some v' ∧ HsMoved v v' ∧ heardLeft v' = heardLeft v ∧ projL v' = y := by
  obtain ⟨-, -, -, M⟩ := sw_oneInv_always h f
  simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
  obtain ⟨⟨t, c, p, b⟩, hq, rfl⟩ := hn
  obtain ⟨hq1, hk⟩ := filter_some hq
  have hq1' : v.hist.world.confirms[i]? = some (t, c, p, b) := hq1
  have hl := left_of_unknown (keyOf_confirmChat M (List.mem_of_getElem? hq1')) hk
  unfold leftKey at hl
  refine ⟨{ v with hist := { v.hist with world :=
      { v.hist.world with confirms := v.hist.world.confirms.eraseIdx i,
                          inbox := v.hist.world.inbox ++ [.confirmFailed t leftError] } } }, ?_, rfl, rfl, rfl⟩
  simp only [SyncWorld.next, OneHistory.next, HChoice.ofMachine, OneHistory.joinClear, Bool.and_self, ↓reduceIte,
    OneHistory.refused, hq1', hl, Option.map_some]

/-- A synced terminal one world whose server's ids lie within the holes' range. -/
structure HsReady (v : SyncWorld) : Prop where
  reach : SReachable v
  fits : Fits v.main.server
  synced : Synced v.main
  chans : ∀ c ∈ v.main.server.channels, ChannelSynced v.main c.id
  term : Terminal v.main

theorem HsReady.moved {v v' : SyncWorld} (R : HsReady v) (hm : HsMoved v v') (hr : SReachable v') : HsReady v' := by
  have e := hm.main
  exact ⟨hr, e ▸ R.fits, e ▸ R.synced, e ▸ R.chans, e ▸ R.term⟩

theorem HsReady.core {v : SyncWorld} (R : HsReady v) : (projL v).core.isSome = true := by
  have hst : v.main.store.state.isSome = true := by
    have := R.synced.1
    cases hs : v.main.store.state with
    | none => rw [hs] at this; cases this
    | some _ => rfl
  have hco : v.main.core.isSome = true := by
    cases hc : v.main.core with
    | some _ => rfl
    | none =>
      exfalso
      refine R.term v.main.launched (.next .launch rfl (.inl (terminal_watches R.term)) ?_)
      simp [World.next, hc]
  exact sw_hist_alive R.reach hco hst

theorem HsReady.good {v : SyncWorld} (R : HsReady v) : HGood (projL v) :=
  sw_hGood_live R.reach R.fits R.synced R.chans

theorem project_store_off {v : SyncWorld} (R : HsReady v) {d : HChoice} (hq : d.quiescent = true) {y : HistoryWorld}
    (hn : (projW v).next d = some y) (k : Nat) (hk : ∀ c ∈ oneChats v.rstore v.main.server, c.chat.peer ≠ k) :
    y.store k = {} := by
  obtain ⟨-, -, -, M⟩ := sw_oneInv_always R.reach R.fits
  have hw : ¬ WritesAt (projW v) k := by
    rintro (⟨a, ha, he⟩ | hc)
    · obtain ⟨c, hc, hck⟩ := (M.ans a ha).1
      exact hk c hc (hck.trans he)
    · unfold projW at hc; rw [project_chat?_none hk] at hc; cases hc
  rw [store_next_other hq hn hw]
  exact project_store_none hk

theorem HSame.withChats {a b : HistoryWorld} (h : HSame a b) (cs : List HChat) :
    HSame { a with chats := cs } { b with chats := cs } := by
  obtain ⟨hw, hk⟩ := h
  refine ⟨?_, hk⟩
  cases a; cases b; cases hw; rfl

theorem HSame.syncedK {a b : HistoryWorld} (h : HSame a b) : HistorySynced.bK b = HistorySynced.bK a := by
  unfold HistorySynced.bK
  have hv : b.viewing = a.viewing := by rw [h.1]
  have hc : b.chat? = a.chat? := by rw [h.1]; rfl
  simp only [hv, hc, h.2]

/-- A move of history's machine keeps the chats history knows. -/
theorem projL_hsAfter (v : SyncWorld) (y : HistoryWorld) :
    projL (hsAfter v y) = { projW (hsAfter v y) with chats := (projL v).chats } := by
  show ({ projW (hsAfter v y) with chats := (liveChats (hsAfter v y).rstore v.main.server v.main.chan.left).map (·.chat) }
    : HistoryWorld) = _
  congr 1
  simp only [hsAfter, liveChats, oneChats_adopt, projL, projLive, List.filter_map, List.map_map]
  rfl

/-- From a ready one world, history's quiescent run from its projection without the left channels' chats is run by the
one world's `.hs` moves, for any end `P` such a run reaches that does not read how the stores are listed (phase C4g:
`HistorySynced.bK`, `hs_run`; `RevalidatedK`, `hs_runK`). -/
theorem hs_runP (P : HistoryWorld → Prop) (hP : ∀ a b, HSame a b → P a → P b)
    (src : ∀ V, HsReady V → ∃ xe, HQRun (projL V) xe ∧ P xe) : ∀ n, ∀ v : SyncWorld, heardLeft v = n → HsReady v →
    ∃ v', SQuiescentRun v v' ∧ HsMoved v v' ∧ P (projL v') := by
  intro n
  induction n using Nat.strongRecOn with
  | ind n IH =>
  intro W hn R
  obtain ⟨xe, run, hsyn⟩ := src W R
  suffices inner : ∀ x, HQRun x xe → P xe → ∀ V, HsReady V → HsMoved W V → SQuiescentRun W V →
      HSame x (projL V) → heardLeft V = heardLeft W →
      ∃ v', SQuiescentRun W v' ∧ HsMoved W v' ∧ P (projL v') from
    inner _ run hsyn W R (.refl W) (.refl W) (.refl _) rfl
  intro x hr
  clear run hsyn
  induction hr with
  | refl x =>
    intro hsyn V RV hm hrun hs _
    exact ⟨V, hrun, hm, hP _ _ hs hsyn⟩
  | @step x x1 _ d hq hnx _ ih =>
    intro hsyn V RV hm hrun hs hh
    obtain ⟨y, hy, hs1⟩ := next_same hs hq hnx
    -- A refusal: the one world refuses the left channel's request or confirmation.
    have refusal : ∀ d' : SChoice, ∀ V', V.next d' = some V' → d'.quiescent = true → HsMoved V V' →
        heardLeft V' = heardLeft V → projL V' = y →
        ∃ v', SQuiescentRun W v' ∧ HsMoved W v' ∧ P (projL v') := by
      intro d' V' hV' hq' hm' hh' hp'
      have hstep : SQuiescentStep V V' := .next d' hq' (.inl (terminal_watches RV.term)) hV'
      exact ih hsyn V' (RV.moved hm' (.step RV.reach hstep.step)) (hm.trans hm') (hrun.trans (.step hstep (.refl _)))
        (by rw [hp']; exact hs1) (hh'.trans hh)
    by_cases hrf : ∃ i, d = .refuse i
    · obtain ⟨i, rfl⟩ := hrf
      obtain ⟨V', hV', hm', hh', hp'⟩ := refuse_step RV.reach RV.fits hy
      exact refusal _ V' hV' rfl hm' hh' hp'
    by_cases hrc : ∃ i, d = .refuseConfirm i
    · obtain ⟨i, rfl⟩ := hrc
      obtain ⟨V', hV', hm', hh', hp'⟩ := refuseConfirm_step RV.reach RV.fits hy
      exact refusal _ V' hV' rfl hm' hh' hp'
    have hnr : ∀ i, d ≠ .refuse i ∧ d ≠ .refuseConfirm i := fun i => ⟨fun e => hrf ⟨i, e⟩, fun e => hrc ⟨i, e⟩⟩
    -- Any other move: the projection's, its chats the live ones.
    obtain ⟨yW, hyW, rfl⟩ := next_chats (projL_chats V) hq hnr hy
    have hstep : SQuiescentStep V (hsAfter V yW) :=
      .next (.hs d) hq (.inl (terminal_watches RV.term)) (hs_step RV.reach RV.fits hq hnr hyW (refused_live hy))
    have R1 : HsReady (hsAfter V yW) := RV.moved (hsAfter_moved V yW) (.step RV.reach hstep.step)
    have hm1 : HsMoved W (hsAfter V yW) := hm.trans (hsAfter_moved V yW)
    have hrun1 : SQuiescentRun W (hsAfter V yW) := hrun.trans (.step hstep (.refl _))
    have hgrow := deleted_grow (o := V.hist.at V.rstore) (L := oneChats V.rstore V.main.server) (cs := (projL V).chats) RV.good hq hy
    have hdV : (projW V).deleted = V.hist.heard.filter (fun x =>
        (oneChats V.rstore V.main.server).any (·.chat.peer == x.1) && (oneChats V.rstore V.main.server).all fun c =>
          c.chat.peer != x.1 || !(c.history.stored.contains x.2 || c.chat.server.contains x.2)) := rfl
    have hd1 : (projW (hsAfter V yW)).deleted = V.hist.heard.filter (fun x =>
        ((oneChats V.rstore V.main.server).map fun c => { c with history := yW.store c.chat.peer }).any
          (·.chat.peer == x.1) &&
        ((oneChats V.rstore V.main.server).map fun c => { c with history := yW.store c.chat.peer }).all fun c =>
          c.chat.peer != x.1 || !(c.history.stored.contains x.2 || c.chat.server.contains x.2)) := by
      show (afterHs V.hist V.rstore V.main.server yW).deleted = _
      unfold afterHs; rw [oneChats_adopt]; rfl
    have hle := filter_len_mono hgrow
    by_cases he : (projW (hsAfter V yW)).deleted.length = (projW V).deleted.length
    · have hdel : (projW (hsAfter V yW)).deleted = (projW V).deleted := by
        rw [hd1, hdV]; exact (filter_eq_of_len hgrow (by have e := he.symm; rw [hd1, hdV] at e; exact e)).symm
      have hsame : HSame yW (projW (hsAfter V yW)) :=
        project_after hq hyW (project_store_off RV hq hyW) hdel
      have hsameL : HSame { yW with chats := (projL V).chats } (projL (hsAfter V yW)) := by
        rw [projL_hsAfter]; exact hsame.withChats _
      exact ih hsyn (hsAfter V yW) R1 hm1 hrun1 (hs1.trans hsameL) (by
        rw [← hh]; unfold heardLeft; rw [he]; rfl)
    · have hlt : heardLeft (hsAfter V yW) < n := by
        rw [← hn, ← hh]
        unfold heardLeft
        have h1 : (projW (hsAfter V yW)).deleted.length ≤ V.hist.heard.length := by
          rw [hd1]; exact List.length_filter_le _ _
        have h2 : (projW V).deleted.length ≤ (projW (hsAfter V yW)).deleted.length := by
          rw [hd1, hdV]; exact hle
        show V.hist.heard.length - _ < V.hist.heard.length - _
        omega
      obtain ⟨v', r', hm', hs'⟩ := IH _ hlt (hsAfter V yW) rfl R1
      exact ⟨v', hrun1.trans r', hm1.trans hm', hs'⟩

theorem hs_run : ∀ n, ∀ v : SyncWorld, heardLeft v = n → HsReady v →
    ∃ v', SQuiescentRun v v' ∧ HsMoved v v' ∧ HistorySynced.bK (projL v') = true :=
  hs_runP (fun x => HistorySynced.bK x = true) (fun _ _ hs h => by rw [hs.syncedK]; exact h)
    (fun _ R => history_synced_good R.good R.core)

theorem run_keeps {w w' : SyncWorld} (r : SQuiescentRun w w') :
    w'.main.chan.left = w.main.chan.left ∧ (Fits w.main.server → Fits w'.main.server) := by
  induction r with
  | refl => exact ⟨rfl, id⟩
  | step s _ ih =>
    obtain ⟨l1, f1⟩ := sq_keeps s
    exact ⟨ih.1.trans l1, fun f => ih.2 (f1 f)⟩

/-- Every domain and history synced in the one world, a left channel's views excused (phase C4f): from every reachable
one world whose server's ids lie within the holes' range, quiescent moves reach one whose M3 world is synced and terminal,
nothing held or kept, every domain synced and every chat history's open view with no hole, but a left channel's. -/
theorem sw_synced_reachable_left {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced ∧
      HistorySynced.bK (projLive w'.hist w'.rstore w'.main.server w'.main.chan.left) = true := by
  obtain ⟨W1, r1, hS, hC, hv, hk, ht, hd⟩ := sw_m3_domains_synced h
  obtain ⟨_, hf1⟩ := run_keeps r1
  have R : HsReady W1 := ⟨r1.reachable h, hf1 f, hS, hC, ht⟩
  obtain ⟨W2, r2, hm, hsyn⟩ := hs_run _ W1 rfl R
  have e := hm.main
  refine ⟨W2, r1.trans r2, e ▸ hS, e ▸ hC, ?_, ?_, e ▸ ht, ?_, hsyn⟩
  · rw [hm]; exact hv
  · rw [hm]; exact hk
  · rw [hm]; exact hd

/-- Every domain and history synced in the one world: from every reachable one world with no channel left whose server's
ids lie within the holes' range, quiescent moves reach one whose M3 world is synced and terminal, nothing held or kept,
every domain synced and every chat history's open view with no hole. -/
theorem sw_synced_reachable {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) (hl : w.main.chan.left = []) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced ∧
      HistorySynced.b ((w'.hist.at w'.rstore).project (oneChats w'.rstore w'.main.server)) = true := by
  obtain ⟨w', r, hS, hC, hv, hk, ht, hd, hsyn⟩ := sw_synced_reachable_left h f
  refine ⟨w', r, hS, hC, hv, hk, ht, hd, ?_⟩
  have hl' : w'.main.chan.left = [] := (run_keeps r).1.trans hl
  rw [hl', projLive_nil] at hsyn
  obtain ⟨-, -, -, M⟩ := sw_oneInv_always (r.reachable h) ((run_keeps r).2 f)
  refine synced_of_bK (fun x hx => ?_) hsyn
  obtain ⟨⟨c, hc, he⟩, -⟩ := M.view x hx
  rw [← he, project_chat? hc]; rfl

end Proofs
