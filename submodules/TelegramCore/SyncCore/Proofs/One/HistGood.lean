import Proofs.One.HistWellStep
import Proofs.One.HistGaps

/-!
History's projection at a synced one world (phase C4d, Task 3): with the account and every channel synced and no channel
left, every entry of a chat's log is at or below its stored pts (`chatTerm`), so the one world's invariants give each
projected chat what `HGood` asks (`TFacts`), and the projection is `HGood` (`hGood_project`).
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-! ### What the projection is made of -/

section
variable {r : RStore} {server : Server} {o : OneHistory}

theorem le_foldl_max_init (L : List OneChat) (b : Nat) : b ≤ L.foldl (fun n c => max n c.next) b := by
  induction L generalizing b with
  | nil => exact Nat.le_refl _
  | cons y ys ih => simp only [List.foldl_cons]; exact Nat.le_trans (Nat.le_max_left _ _) (ih _)

theorem project_nextPos : 0 < ((o.at r).project (oneChats r server)).nextId :=
  Nat.lt_of_lt_of_le Nat.one_pos (le_foldl_max_init _ 1)

theorem project_next_le {c : OneChat} (hc : c ∈ oneChats r server) :
    c.next ≤ ((o.at r).project (oneChats r server)).nextId :=
  le_foldl_maxNext hc 1

theorem project_cleared_mem {q : Nat × Nat} (hq : q ∈ ((o.at r).project (oneChats r server)).cleared) :
    ∃ c ∈ oneChats r server, q.1 = c.chat.peer ∧ q.2 ∈ c.cleared ∧ 0 < q.2 ∧ q.2 ≤ topId ∧ q.2 < c.next ∧
      q.2 ∉ c.chat.server := by
  simp only [OneHistory.project, List.mem_flatMap, List.mem_map, List.mem_filter, Bool.and_eq_true,
    Bool.not_eq_true', List.contains_eq_mem, decide_eq_true_eq, decide_eq_false_iff_not] at hq
  obtain ⟨c, hc, i, ⟨hi, ⟨⟨⟨h0, ht⟩, hn'⟩, hn⟩⟩, rfl⟩ := hq
  exact ⟨c, hc, rfl, hi, h0, ht, hn', hn⟩

theorem project_cleared_of {c : OneChat} (hc : c ∈ oneChats r server) {i : Nat} (hi : i ∈ c.cleared)
    (h0 : 0 < i) (ht : i ≤ topId) (hn' : i < c.next) (hn : i ∉ c.chat.server) :
    (c.chat.peer, i) ∈ ((o.at r).project (oneChats r server)).cleared := by
  simp only [OneHistory.project, List.mem_flatMap, List.mem_map, List.mem_filter]
  exact ⟨c, hc, i, ⟨hi, by simp [h0, ht, hn', hn]⟩, rfl⟩

theorem project_deleted_mem {d : Nat × Nat} (hd : d ∈ ((o.at r).project (oneChats r server)).deleted) :
    ∃ c ∈ oneChats r server, d.1 = c.chat.peer ∧ d ∈ o.heard ∧ d.2 ∉ c.history.stored ∧ d.2 ∉ c.chat.server := by
  have hd' := hd
  simp only [OneHistory.project, List.mem_filter, Bool.and_eq_true, List.any_eq_true, beq_iff_eq] at hd'
  obtain ⟨hh, ⟨c, hc, hk⟩, -⟩ := hd'
  obtain ⟨d1, d2⟩ := d
  simp only at hk
  subst hk
  have := (project_deleted (o := o) hc d2).mp (List.elem_iff.mpr hd)
  exact ⟨c, hc, rfl, hh, this.2.1, this.2.2⟩

theorem project_store_some {k : Nat} :
    (∀ c ∈ oneChats r server, c.chat.peer ≠ k) ∨ ∃ c ∈ oneChats r server, c.chat.peer = k := by
  by_cases h : ∃ c ∈ oneChats r server, c.chat.peer = k
  · exact .inr h
  · exact .inl fun c hc he => h ⟨c, hc, he⟩

end

/-! ### The projected chats' keys are distinct -/

theorem oneChats_keys_nodup {v : World} (hv : Reachable v) (r : RStore) :
    ((oneChats r v.server).map (·.chat.peer)).Nodup := by
  obtain ⟨shape, hnd, hsr⟩ := (inv_of_reachable hv).shape
  have hsh := reach_shape hsr
  have hchn : v.server.shape.channels.Nodup := by
    rw [hsh, ← reach_ids hsr]
    exact (goodChannels_of_reachable hnd hsr).ids
  have hacn : v.server.shape.accountChats.Nodup := by rw [hsh]; exact Shape.accountChats_nodup hnd
  unfold List.Nodup
  rw [List.pairwise_map]
  unfold oneChats
  rw [List.pairwise_append]
  refine ⟨?_, ?_, ?_⟩
  · split
    · rw [List.pairwise_map]
      refine hacn.imp_of_mem fun {p q} hp hq hne he => hne ?_
      exact toPeerId_inj (shape_chat_not_self hp) (shape_chat_not_self hq) (histKey_inj he)
    · exact List.Pairwise.nil
  · rw [List.pairwise_filterMap]
    refine hchn.imp_of_mem fun {a b} _ _ hne => ?_
    intro x hx y hy he
    cases ha : r.channelStates.lookup a <;> rw [ha] at hx <;> cases hx
    cases hb : r.channelStates.lookup b <;> rw [hb] at hy <;> cases hy
    exact hne (channelKey_inj he)
  · intro x hx y hy he
    split at hx
    · obtain ⟨p, hp, rfl⟩ := List.mem_map.mp hx
      obtain ⟨ch, _, hy'⟩ := List.mem_filterMap.mp hy
      cases hl : r.channelStates.lookup ch <;> rw [hl] at hy' <;> cases hy'
      exact accountKey_ne hp ch he
    · cases hx

/-! ### A chat at a synced world -/

/-- Whether a key is a left channel's: `OneHistory.refused`'s `isLeft` (phase C4f). -/
def leftKey (left : List Nat) (k : Nat) : Bool := left.any fun ch => histKey (.channel ⟨ch⟩) == k

theorem leftKey_nil (k : Nat) : leftKey [] k = false := rfl

theorem not_left_of_leftKey {left : List Nat} {ch : Nat} (h : leftKey left (histKey (.channel ⟨ch⟩)) = false) :
    ch ∉ left := fun hm => by
  have : leftKey left (histKey (.channel ⟨ch⟩)) = true := List.any_eq_true.mpr ⟨ch, hm, by simp⟩
  rw [h] at this; cases this

/-- At a synced world with no channel left, each projected chat's log lies at or below its stored pts, and its
history-clear tops are the projection's. -/
theorem chatTerm {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) (R : r.Refines v.store) (hS : Synced v) (hC : ∀ c ∈ v.server.channels, ChannelSynced v c.id)
    {c : OneChat} (hc : c ∈ oneChats r v.server) (hlive : leftKey v.chan.left c.chat.peer = false) :
    ∃ log cur mine cl P conf, ChatCtx v o r c log cur mine cl P conf ∧ (∀ e ∈ log, e.pts ≤ P) ∧
      (∀ i, cl i → i ∈ c.cleared) ∧ ∀ i, OneHistory.Heard o c.peer i → Made log i := by
  have inv := inv_of_reachable hv
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, hch, hlk, rfl⟩
  · refine ⟨_, _, _, _, _, _, chatCtx_account hv f g H hp, fun e he => ?_, fun i ⟨st, hst, hpe, hi⟩ => ?_,
      fun i hh => H.made p hp i hh⟩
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
    have hmd : ∀ i, OneHistory.Heard o (channelChat r v.server cs.id).peer i → Made cs.log i := fun i hh => by
      obtain ⟨e, he, hd⟩ := (H.chan cs hcs i hh).1
      obtain ⟨e', he', hcr, -⟩ := (S.good.each cs hcs).created e he i (deletes_touches hd)
      exact ⟨e', he', hcr⟩
    refine ⟨_, _, _, _, _, _, chatCtx_channel hv f g H hcs, fun e he => ?_, fun _ h => h.elim, hmd⟩
    have hst := (hC cs hcs (not_left_of_leftKey hlive)).1
    have hP : storedPts r cs.id = cs.pts := by
      unfold storedPts
      rw [R.channelStates, hst]
      simp [Server.channelPts?, channel?_of_mem S.good hcs]
    rw [hP]
    exact ((S.good.each cs hcs).chain.bounds.2 e he).2

/-! ### What each projected chat gives at a synced world -/

/-- A page record of the chat `c` at a synced world, as `RecOk` and `StaleOk` read it. -/
structure RecT (M : Nat → List Space) (o : OneHistory) (c : OneChat) (a : PageRec) : Prop where
  ids : a.gaps = 1 → ∀ i ∈ a.ids, i ∈ c.chat.server ∨ ((c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored)
  found : a.gaps = 1 → ∀ g, a.found = some g → ∀ i ∈ g,
    i ∈ c.chat.server ∨ ((c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored)
  window : PageRec.Shaped a → ∀ i ∈ c.chat.server, a.entry.sp ∈ M i → inRange a.justified i = true → i < a.next →
    i ∈ a.ids
  inJust : PageRec.Shaped a → ∀ i ∈ a.ids, inRange a.justified i = true
  cands : a.gaps = 1 → ∀ cs, a.cands = some cs → ∀ i ∈ c.history.stored, a.entry.sp ∈ M i → i ∉ c.chat.server →
    i ∉ c.history.unverified → inRange a.justified i = true → i ∈ cs
  gone : a.gaps = 1 → ∀ g, a.gone = some g → ∀ i ∈ g, i ∉ c.chat.server ∧ i < c.next
  batch : a.gaps = 1 → ∀ g, a.gone = some g → ∀ i ∈ a.batch, i ∉ c.chat.server → i ∈ c.history.stored →
    i ∉ c.history.unverified → i ∈ g
  after : a.gaps = 1 → ∀ i ∈ c.chat.server, a.next ≤ i → i ∈ c.history.stored
  afterNone : c.chat.reconciles = false → c.history.synced = none → ∀ i ∈ c.chat.server, a.next ≤ i →
    i ∈ c.history.stored
  below : ∀ i ∈ a.ids, i < a.next
  newest : a.newest < a.next
  next : a.next ≤ c.next

/-- The chat `c` at a synced world: G's clauses with every server id made by the stored pts and no entry above it. -/
structure TFacts (M : Nat → List Space) (o : OneHistory) (c : OneChat) : Prop where
  real : ∀ i ∈ c.chat.server, 1 ≤ i ∧ i ≤ topId
  fresh : ∀ i ∈ c.chat.server, i < c.next
  sorted : c.chat.server.Pairwise (· < ·)
  stored : ∀ i ∈ c.history.stored, i < c.next ∧ 1 ≤ i ∧ i ≤ topId
  made : ∀ i ∈ c.chat.server, i ∈ c.history.stored ∨ c.history.hole i
  anchored : ∀ a, c.history.synced = some a → ∀ i ∈ c.chat.server, a < i → i ∈ c.history.stored
  ghost : ∀ i ∈ c.history.stored, i ∉ c.chat.server → i ∈ c.history.unverified ∨ i ∈ c.cleared ∨ c.history.hole i
  above : ∀ a, c.history.synced = some a → ∀ i ∈ c.history.stored, a < i → i ∉ c.chat.server →
    i ∈ c.history.unverified ∨ i ∈ c.cleared
  anchor : c.history.anchor < c.next
  heard : ∀ i, (c.chat.peer, i) ∈ o.heard → i < c.next
  /-- A channel's stored id the server does not have is unverified. -/
  noRec : c.chat.reconciles = false → ∀ i ∈ c.history.stored, i ∉ c.chat.server → i ∈ c.history.unverified
  recs : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → RecT M o c a

theorem tFacts {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry} {cur mine cl : Nat → Prop}
    {P : Nat} {conf : Bool} (x : ChatCtx v o r c log cur mine cl P conf) (hkey : c.chat.peer = histKey c.peer)
    (Rc : RecordsOk v o r) (hall : ∀ e ∈ log, e.pts ≤ P) (hcl : ∀ i, cl i → i ∈ c.cleared)
    (hmade : ∀ i, OneHistory.Heard o c.peer i → Made log i) : TFacts r.spacesOf o c := by
  have still : ∀ i, StillAt log P i := fun i e he hlt => absurd (hall e he) (Nat.not_le_of_lt hlt)
  have mb : ∀ i, cur i → MadeBy log P i := fun i hi => madeBy_of_still (x.L.curMade i hi).2 (still i)
  have lt : ∀ i, Made log i → i < c.next := fun i h => by rw [x.next]; exact lt_nextIdOf h
  have cu : ∀ i, i ∈ c.chat.server → cur i := fun i h => (x.srv i).mp h
  have nc : ∀ i, i ∉ c.chat.server → ¬ cur i := fun i h hc => h ((x.srv i).mpr hc)
  have hh : ∀ i, (c.chat.peer, i) ∈ o.heard ↔ OneHistory.Heard o c.peer i := fun i => by
    unfold OneHistory.Heard; rw [hkey]
  refine { real := fun i hi => x.L.real i (x.L.curMade i (cu i hi)).2,
           fresh := fun i hi => lt i (x.L.curMade i (cu i hi)).2, sorted := x.sorted,
           stored := fun i hi => ⟨lt i (x.g.known i hi).2, x.L.real i (x.g.known i hi).2⟩,
           made := fun i hi => x.g.made i (cu i hi) (mb i (cu i hi)),
           anchored := fun a ha i hi hai => x.g.anchored a ha i (cu i hi) hai (mb i (cu i hi)),
           ghost := ?_, above := ?_, anchor := ?_, heard := fun i h => lt i (hmade i ((hh i).mp h)), noRec := ?_, recs := ?_ }
  · intro i hi hn
    rcases x.g.ghost i hi (still i) with h | h | h | h
    · exact .inl h
    · exact absurd h (nc i hn)
    · exact .inr (.inl (hcl i h))
    · exact .inr (.inr h)
  · intro a ha i hi hai hn
    rcases x.g.above a ha i hi hai (still i) with h | h | h
    · exact .inl h
    · exact absurd h (nc i hn)
    · exact .inr (hcl i h)
  · unfold HStore.anchor
    cases hs : c.history.synced with
    | none => rw [x.next]; unfold nextIdOf; simp
    | some a =>
      obtain ⟨m, hm, hle⟩ := x.g.capped a hs
      exact Nat.lt_of_le_of_lt hle (lt m hm)
  · intro hr i hi hn
    rcases (x.chan (by rw [← x.rc]; exact hr)).2 i hi (still i) with h | h
    · exact absurd h (nc i hn)
    · exact h
  · intro a ha hk
    have R := x.recOf a hk (Rc.each a ha)
    have settle : a.gaps = 1 → ∀ i, (i ∈ a.ids ∨ i ∈ a.found.getD []) →
        (cur i ∨ OneHistory.Heard o c.peer i ∨ ¬ StillAt log P i) →
        i ∈ c.chat.server ∨ ((c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored) := by
      intro hg i hsel h
      rcases h with h | h | h
      · exact .inl ((x.srv i).mpr h)
      · by_cases hs : i ∈ c.history.stored
        · rcases x.ghostIds a ha hk hg i hsel h hs with h' | h'
          · exact .inl ((x.srv i).mpr h')
          · exact absurd (still i) h'
        · exact .inr ⟨(hh i).mpr h, hs⟩
      · exact absurd (still i) h
    refine { ids := fun hg i hi => settle hg i (.inl hi) (R.ids hg i hi),
             found := fun hg g hgo i hi => settle hg i (.inr (by rw [hgo]; exact hi)) (R.found hg g hgo i hi),
             window := fun hsh i hi hm hin hlt => R.window hsh i (cu i hi) hm hin hlt, inJust := R.inJust,
             cands := fun hg cs hcs i hi hm hn hu hin => R.cands hg cs hcs i hi hm ⟨nc i hn, still i, hu, id⟩ hin,
             gone := fun hg g hgo i hi => ⟨fun h => R.gone hg g hgo i hi (cu i h),
               lt i (R.known i (.inr (.inl ⟨g, hgo, hi⟩))).2⟩,
             batch := fun hg g hgo i hb hn hs hu => R.batch hg g hgo i hb ⟨nc i hn, still i, hu, id⟩ hs,
             after := fun hg i hi hle => R.after hg i (cu i hi) hle (mb i (cu i hi)),
             afterNone := fun hr hs i hi hle => R.afterNone (by rw [← x.rc]; exact hr) hs i (cu i hi) hle (mb i (cu i hi)),
             below := R.below, newest := R.newest, next := by rw [x.next]; exact R.next }

/-! ### Every chat's facts, synced or not (phase C4f) -/

/-- What every projected chat gives, synced or not: a left channel's store and page records as `HInv`'s store-wide
clauses, `StaleOk` and `AnchorOk`'s record clauses read them. -/
structure WFacts (o : OneHistory) (c : OneChat) : Prop where
  stored : ∀ i ∈ c.history.stored, i < c.next ∧ 1 ≤ i ∧ i ≤ topId
  anchor : c.history.anchor < c.next
  heard : ∀ i, (c.chat.peer, i) ∈ o.heard → i < c.next
  below : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → ∀ i ∈ a.ids, i < a.next
  real : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → ∀ i ∈ a.ids, 0 < i ∧ i ≤ topId
  inJust : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → PageRec.Shaped a → ∀ i ∈ a.ids,
    inRange a.justified i = true
  newest : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → a.newest < a.next
  next : ∀ a ∈ o.world.answered, a.entry.key.peer = c.chat.peer → a.next ≤ c.next

theorem wFacts {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry} {cur mine cl : Nat → Prop}
    {P : Nat} {conf : Bool} (x : ChatCtx v o r c log cur mine cl P conf) (hkey : c.chat.peer = histKey c.peer)
    (Rc : RecordsOk v o r) (hmade : ∀ i, OneHistory.Heard o c.peer i → Made log i) : WFacts o c := by
  have lt : ∀ i, Made log i → i < c.next := fun i h => by rw [x.next]; exact lt_nextIdOf h
  have hh : ∀ i, (c.chat.peer, i) ∈ o.heard ↔ OneHistory.Heard o c.peer i := fun i => by
    unfold OneHistory.Heard; rw [hkey]
  refine { stored := fun i hi => ⟨lt i (x.g.known i hi).2, x.L.real i (x.g.known i hi).2⟩, anchor := ?_,
           heard := fun i h => lt i (hmade i ((hh i).mp h)),
           below := fun a ha hk => (x.recOf a hk (Rc.each a ha)).below,
           real := fun a ha hk i hi => x.L.real i ((x.recOf a hk (Rc.each a ha)).known i (Or.inl hi)).2,
           inJust := fun a ha hk => (x.recOf a hk (Rc.each a ha)).inJust,
           newest := fun a ha hk => (x.recOf a hk (Rc.each a ha)).newest,
           next := fun a ha hk => by rw [x.next]; exact (x.recOf a hk (Rc.each a ha)).next }
  unfold HStore.anchor
  cases hs : c.history.synced with
  | none => rw [x.next]; unfold nextIdOf; simp
  | some a =>
    obtain ⟨m, hm, hle⟩ := x.g.capped a hs
    exact Nat.lt_of_le_of_lt hle (lt m hm)

/-- Every projected chat, synced or not, has its context and every id heard deleted made. -/
theorem chatCtxOf {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) {c : OneChat} (hc : c ∈ oneChats r v.server) :
    ∃ log cur mine cl P conf, ChatCtx v o r c log cur mine cl P conf ∧
      ∀ i, OneHistory.Heard o c.peer i → Made log i := by
  have inv := inv_of_reachable hv
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, hch, hlk, rfl⟩
  · exact ⟨_, _, _, _, _, _, chatCtx_account hv f g H hp, fun i hh => H.made p hp i hh⟩
  · rw [reach_shape hsr, ← reach_ids hsr] at hch
    obtain ⟨cs, hcs, rfl⟩ := List.mem_map.mp hch
    have S := chanServer_of inv f
    refine ⟨_, _, _, _, _, _, chatCtx_channel hv f g H hcs, fun i hh => ?_⟩
    obtain ⟨e, he, hd⟩ := (H.chan cs hcs i hh).1
    obtain ⟨e', he', hcr, -⟩ := (S.good.each cs hcs).created e he i (deletes_touches hd)
    exact ⟨e', he', hcr⟩

/-! ### The live projection: the left channels' chats left out (phase C4f) -/

/-- The projected chats that are not a left channel's. -/
def liveChats (r : RStore) (server : Server) (left : List Nat) : List OneChat :=
  (oneChats r server).filter fun c => !leftKey left c.chat.peer

/-- History's projection with the left channels' chats left out: their stores and page records stay, history does not
know their chats, and refuses their requests as the one world does. -/
def projLive (o : OneHistory) (r : RStore) (server : Server) (left : List Nat) : HistoryWorld :=
  { (o.at r).project (oneChats r server) with chats := (liveChats r server left).map (·.chat) }

section
variable {o : OneHistory} {r : RStore} {server : Server} {left : List Nat}

theorem mem_liveChats {c : OneChat} :
    c ∈ liveChats r server left ↔ c ∈ oneChats r server ∧ leftKey left c.chat.peer = false := by
  simp [liveChats, List.mem_filter]

theorem projLive_store (k : Nat) : (projLive o r server left).store k = ((o.at r).project (oneChats r server)).store k := rfl

theorem projLive_chat? {c : OneChat} (hc : c ∈ oneChats r server) (hl : leftKey left c.chat.peer = false) :
    (projLive o r server left).chat? c.chat.peer = some c.chat := by
  simp only [HistoryWorld.chat?, projLive, find?_map']
  rw [find_chat (fun _ ha _ hb => oneChats_uniq (mem_liveChats.mp ha).1 (mem_liveChats.mp hb).1)
    (mem_liveChats.mpr ⟨hc, hl⟩)]; rfl

theorem projLive_chat?_none {k : Nat} (hk : ∀ c ∈ oneChats r server, c.chat.peer = k → leftKey left k = true) :
    (projLive o r server left).chat? k = none := by
  have h : ∀ d ∈ liveChats r server left, d.chat.peer ≠ k := fun d hd he => by
    obtain ⟨hd1, hd2⟩ := mem_liveChats.mp hd
    rw [he, hk d hd1 he] at hd2; cases hd2
  simp only [HistoryWorld.chat?, projLive, find?_map']
  rw [find_chat_none h]; rfl

theorem projLive_chat?_left {c : OneChat} (hc : c ∈ oneChats r server) (hl : leftKey left c.chat.peer = true) :
    (projLive o r server left).chat? c.chat.peer = none :=
  projLive_chat?_none fun _ _ _ => hl

theorem projLive_known {k : Nat} (h : ((projLive o r server left).chat? k).isSome = true) :
    ∃ c ∈ oneChats r server, leftKey left c.chat.peer = false ∧ c.chat.peer = k := by
  rcases project_store_some (r := r) (server := server) (k := k) with hn | ⟨c, hc, rfl⟩
  · rw [projLive_chat?_none fun d hd he => absurd he (hn d hd)] at h; cases h
  · cases hl : leftKey left c.chat.peer
    · exact ⟨c, hc, hl, rfl⟩
    · rw [projLive_chat?_left hc hl] at h; cases h

theorem projLive_serverIds {c : OneChat} (hc : c ∈ oneChats r server) (hl : leftKey left c.chat.peer = false) :
    (projLive o r server left).serverIds c.chat.peer = c.chat.server := by
  simp only [HistoryWorld.serverIds, projLive_chat? hc hl]; rfl

theorem projLive_serverIds_sub {c : OneChat} (hc : c ∈ oneChats r server) {i : Nat}
    (h : i ∈ (projLive o r server left).serverIds c.chat.peer) : leftKey left c.chat.peer = false ∧ i ∈ c.chat.server := by
  cases hl : leftKey left c.chat.peer
  · rw [projLive_serverIds hc hl] at h; exact ⟨rfl, h⟩
  · simp [HistoryWorld.serverIds, projLive_chat?_left hc hl] at h

theorem projLive_reconciles {c : OneChat} (hc : c ∈ oneChats r server) (hl : leftKey left c.chat.peer = false) :
    (projLive o r server left).reconciles c.chat.peer = c.chat.reconciles := by
  simp only [HistoryWorld.reconciles, projLive_chat? hc hl]; rfl

theorem projLive_nil : projLive o r server [] = (o.at r).project (oneChats r server) := by
  have : liveChats r server [] = oneChats r server := by
    simp [liveChats, leftKey]
  simp only [projLive, this]; rfl

end

/-! ### The projection is `HGood` -/

section
variable {v : World} {o : OneHistory} {r : RStore}

/-- What the projection's stores are: a projected chat's history, or the empty store. -/
theorem project_store_or (k : Nat) :
    ((o.at r).project (oneChats r v.server)).store k = {} ∨
      ∃ c ∈ oneChats r v.server, c.chat.peer = k ∧ ((o.at r).project (oneChats r v.server)).store k = c.history := by
  rcases project_store_some (r := r) (server := v.server) (k := k) with h | ⟨c, hc, rfl⟩
  · exact .inl (project_store_none h)
  · exact .inr ⟨c, hc, rfl, project_store hc⟩

theorem project_store_main (hv : Reachable v) (wl : r.Well (ChanK v.server)) (k : Nat) :
    MainWell (((o.at r).project (oneChats r v.server)).store k) := by
  rcases project_store_or (o := o) (r := r) (v := v) k with e | ⟨c, hc, -, e⟩
  · rw [e]; exact mainWell_empty
  · rw [e]; exact (oneChats_well hv wl hc).main

theorem project_store_well (hv : Reachable v) (wl : r.Well (ChanK v.server)) (mk : MarksOk v r) (k : Nat) :
    MainWell (((o.at r).project (oneChats r v.server)).store k) ∧
      ∀ e ∈ (((o.at r).project (oneChats r v.server)).store k).marks, e.2 < ((o.at r).project (oneChats r v.server)).nextId := by
  rcases project_store_or (o := o) (r := r) (v := v) k with e | ⟨c, hc, -, e⟩
  · rw [e]; exact ⟨mainWell_empty, fun _ h => by cases h⟩
  · rw [e]
    exact ⟨(oneChats_well hv wl hc).main, fun x hx => Nat.lt_of_lt_of_le (mk.chat hc x hx) (project_next_le hc)⟩

end

/-- At a synced one world, history's live projection (the left channels' chats left out, phase C4f) has every invariant
history's liveness reads. -/
theorem hGood_projLive {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) (Rc : RecordsOk v o r) (M : MachOk v o r) (wl : r.Well (ChanK v.server)) (rw : RecWell o)
    (gw : GapsWell o) (R : r.Refines v.store) (hS : Synced v) (hC : ∀ c ∈ v.server.channels, ChannelSynced v c.id) :
    HGood (projLive o r v.server v.chan.left) := by
  have F : ∀ c ∈ oneChats r v.server, leftKey v.chan.left c.chat.peer = false → TFacts r.spacesOf o c := fun c hc hl => by
    obtain ⟨_, _, _, _, _, _, x, hall, hcl, hmd⟩ := chatTerm hv f g H R hS hC hc hl
    exact tFacts x (oneChat_key hc) Rc hall hcl hmd
  have Wk : ∀ c ∈ oneChats r v.server, WFacts o c := fun c hc => by
    obtain ⟨_, _, _, _, _, _, x, hmd⟩ := chatCtxOf hv f g H hc
    exact wFacts x (oneChat_key hc) Rc hmd
  have WL := fun k => project_store_well (o := o) hv wl M.marks k
  have hN := fun {c} (hc : c ∈ oneChats r v.server) => project_next_le (o := o) hc
  have recOfW : ∀ a ∈ o.world.answered, ∃ c ∈ oneChats r v.server, c.chat.peer = a.entry.key.peer :=
    fun a ha => (M.ans a ha).1
  have chatOf : ∀ c ∈ (projLive o r v.server v.chan.left).chats, ∃ c' ∈ oneChats r v.server,
      leftKey v.chan.left c'.chat.peer = false ∧ c = c'.chat :=
    fun c hc => by
      obtain ⟨c', hc', rfl⟩ := List.mem_map.mp hc
      exact ⟨c', (mem_liveChats.mp hc').1, (mem_liveChats.mp hc').2, rfl⟩
  have inv : HInv (projLive o r v.server v.chan.left) := by
    refine { nodup := ?_, nextPos := project_nextPos (o := o), sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
             deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_, clearedOff := ?_ }
    · have := oneChats_keys_nodup hv r
      simp only [projLive, liveChats, List.map_map]
      exact this.sublist (List.filter_sublist.map _)
    · intro c hc; obtain ⟨c', hc', hl, rfl⟩ := chatOf c hc; exact (F c' hc' hl).sorted
    · intro c hc i hi; obtain ⟨c', hc', hl, rfl⟩ := chatOf c hc; exact (F c' hc' hl).real i hi |>.1
    · intro c hc i hi; obtain ⟨c', hc', hl, rfl⟩ := chatOf c hc
      exact Nat.lt_of_lt_of_le ((F c' hc' hl).fresh i hi) (hN hc')
    · intro k i hi
      rw [projLive_store] at hi
      rcases project_store_or (o := o) (r := r) (v := v) k with e | ⟨c, hc, -, e⟩
      · rw [e] at hi; cases hi
      · rw [e] at hi; exact Nat.lt_of_lt_of_le ((Wk c hc).stored i hi).1 (hN hc)
    · intro k i hd
      obtain ⟨c, hc, hk, hh, hs, hn⟩ := project_deleted_mem (o := o) hd
      simp only at hk hh hs hn
      subst hk
      refine ⟨fun h => hn (projLive_serverIds_sub hc h).2, by rw [projLive_store, project_store hc]; exact hs, ?_⟩
      exact Nat.lt_of_lt_of_le ((Wk c hc).heard i hh) (hN hc)
    · intro c hc i hho hu _ hcl
      obtain ⟨c', hc', hl, rfl⟩ := chatOf c hc
      have T := F c' hc' hl
      rw [projLive_store, project_store hc'] at hho hu ⊢
      constructor
      · intro hi
        rcases T.made i hi with h | h
        · exact h
        · exact absurd h hho
      · intro hi
        by_cases hn : i ∈ c'.chat.server
        · exact hn
        · rcases T.ghost i hi hn with h | h | h
          · exact absurd h hu
          · exact absurd (project_cleared_of (o := o) hc' h (T.stored i hi).2.1 (T.stored i hi).2.2
              (T.stored i hi).1 hn) hcl
          · exact absurd h hho
    · intro c hc hr i hi hn
      obtain ⟨c', hc', hl, rfl⟩ := chatOf c hc
      rw [projLive_store, project_store hc'] at hi ⊢
      exact (F c' hc' hl).noRec hr i hi hn
    · intro a ha hg hkn
      obtain ⟨c, hc, hl, hk⟩ := projLive_known hkn
      have T := (F c hc hl).recs a ha hk.symm
      have hg1 : a.gaps = 1 := hg
      refine { ids := fun i hi => ?_, window := fun h1 h2 i hi hm hin => ?_, cands := fun cs hcs i hi hm hn hu hin => ?_,
               gone := fun g hgo i hi => ?_, batch := fun g hgo i hb hn hs hu => ?_, found := fun g hfo i hi => ?_ }
      all_goals (try rw [← hk] at *)
      all_goals (try rw [projLive_store] at *)
      · rw [projLive_serverIds hc hl]
        rcases T.ids hg1 i hi with h | ⟨hh, hs⟩
        · exact .inl h
        · by_cases hn : i ∈ c.chat.server
          · exact .inl hn
          · exact .inr (List.elem_iff.mp ((project_deleted (o := o) hc i).mpr ⟨hh, hs, hn⟩))
      · rw [projLive_serverIds hc hl] at hi
        rw [project_store hc]
        by_cases hlt : i < a.next
        · exact .inl (T.window ⟨h1, h2⟩ i hi hm hin hlt)
        · exact .inr (.inl (T.after hg1 i hi (Nat.le_of_not_lt hlt)))
      · rw [project_store hc] at hi hu
        rw [projLive_serverIds hc hl] at hn
        exact T.cands hg1 cs hcs i hi hm hn hu hin
      · rw [projLive_serverIds hc hl]
        exact ⟨(T.gone hg1 g hgo i hi).1, Nat.lt_of_lt_of_le (T.gone hg1 g hgo i hi).2 (hN hc)⟩
      · rw [project_store hc] at hs hu
        rw [projLive_serverIds hc hl] at hn
        exact T.batch hg1 g hgo i hb hn hs hu
      · rw [projLive_serverIds hc hl]
        rcases T.found hg1 g hfo i hi with h | ⟨hh, hs⟩
        · exact .inl h
        · by_cases hn : i ∈ c.chat.server
          · exact .inl hn
          · exact .inr (List.elem_iff.mp ((project_deleted (o := o) hc i).mpr ⟨hh, hs, hn⟩))
    · intro a ha
      obtain ⟨c, hc, hk⟩ := recOfW a ha
      have W := Wk c hc
      refine { ids := W.below a ha hk.symm, real := W.real a ha hk.symm, inJust := fun h1 h2 => W.inJust a ha hk.symm ⟨h1, h2⟩,
               next := Nat.le_trans (W.next a ha hk.symm) (hN hc), window := fun h1 h2 i hi hm hlt hin => ?_ }
      rw [← hk] at hi
      obtain ⟨hl, hi⟩ := projLive_serverIds_sub hc hi
      have T := (F c hc hl).recs a ha hk.symm
      rw [← hk, projLive_store, project_store hc]
      exact .inl (T.window ⟨h1, h2⟩ i hi hm hin hlt)
    · intro q hq
      obtain ⟨c, hc, hk, -, h0, ht, hlt, hn⟩ := project_cleared_mem (o := o) hq
      refine ⟨fun h => hn (projLive_serverIds_sub hc (hk ▸ h)).2, Nat.lt_of_lt_of_le hlt (hN hc), h0, ht,
        fun b hb => ?_⟩
      rw [projLive_store, (WL q.1).1.behind] at hb; cases hb
  have anchor : AnchorOk (projLive o r v.server v.chan.left) := by
    refine { chat := ?_, sorted := fun k => (by rw [projLive_store, (WL k).1.behind]; exact List.Pairwise.nil),
             bound := fun k b hb => (by rw [projLive_store, (WL k).1.behind] at hb; cases hb), synced := fun k => ?_,
             unverified := fun k => (WL k).1.unv, sent := fun q hq => ?_, recNewest := fun a ha => ?_,
             after := fun a ha hg => ?_, afterNone := fun a ha hr hs => ?_,
             marks := fun k e he => (by rw [projLive_store] at he; exact (WL k).2 e he) }
    · intro c hc
      obtain ⟨c', hc', hl, rfl⟩ := chatOf c hc
      have T := F c' hc' hl
      have hb := (WL c'.chat.peer).1.behind
      rw [project_store hc'] at hb
      rw [projLive_store, project_store hc']
      refine { r1 := fun i hi _ => T.made i hi, above := fun a ha i hi hai => .inl (T.anchored a ha i hi hai),
               owed := fun b hb' => (by rw [hb] at hb'; cases hb'),
               aboveOwed := fun b hb' => (by rw [hb] at hb'; cases hb'),
               anchorTop := fun a _ _ hb' => (by rw [hb] at hb'; cases hb'),
               ghosts := fun a ha i hi hn => ?_, confGhosts := fun _ i hi hn hex => ?_, top := fun i hi => (T.real i hi).2 }
      · by_cases hle : i ≤ a
        · exact .inr (.inl hle)
        · rcases T.above a ha i hi (Nat.lt_of_not_le hle) hn with h | h
          · exact .inl h
          · exact .inr (.inr (project_cleared_of (o := o) hc' h (T.stored i hi).2.1 (T.stored i hi).2.2
              (T.stored i hi).1 hn))
      · refine ⟨?_, fun _ b hb' => (by rw [hb] at hb'; cases hb')⟩
        rcases T.ghost i hi hn with h | h | h
        · exact .inr h
        · rcases hex with hex | hex
          · exact absurd (project_cleared_of (o := o) hc' h (T.stored i hi).2.1 (T.stored i hi).2.2
              (T.stored i hi).1 hn) hex
          · rw [hb] at hex; cases hex
        · exact .inl h
    · rw [projLive_store]
      rcases project_store_or (o := o) (r := r) (v := v) k with e | ⟨c, hc, -, e⟩
      · rw [e]; exact project_nextPos (o := o)
      · rw [e]; exact Nat.lt_of_lt_of_le (Wk c hc).anchor (hN hc)
    · obtain ⟨c, hc, hl'⟩ := M.sent q hq
      exact Nat.lt_of_lt_of_le hl' (hN hc)
    · obtain ⟨c, hc, hk⟩ := recOfW a ha
      exact (Wk c hc).newest a ha hk.symm
    · obtain ⟨c, hc, hk⟩ := recOfW a ha
      have hg1 : a.gaps = 1 := hg
      intro i hi hle
      rw [← hk] at hi ⊢
      obtain ⟨hl, hi⟩ := projLive_serverIds_sub hc hi
      rw [projLive_store, project_store hc]
      exact .inl (((F c hc hl).recs a ha hk.symm).after hg1 i hi hle)
    · obtain ⟨c, hc, hk⟩ := recOfW a ha
      intro i hi hle
      rw [← hk] at hr hs hi ⊢
      obtain ⟨hl, hi⟩ := projLive_serverIds_sub hc hi
      rw [projLive_reconciles hc hl] at hr
      rw [projLive_store, project_store hc] at hs ⊢
      exact .inl (((F c hc hl).recs a ha hk.symm).afterNone hr hs i hi hle)
  have ho := holesOk_project hv wl rw (recSpaces hv f g H M Rc)
  exact ⟨inv, ⟨fun a ha => gw.1 a ha, fun q hq => gw.2 q hq⟩, anchor, M.hm.congr rfl rfl rfl rfl rfl rfl rfl,
    ⟨ho.holes, ho.stored, ho.ids, ho.idsTop, ho.spaces, ho.recSpaces⟩⟩

/-- At a synced one world with no channel left, history's projection has every invariant history's liveness reads. -/
theorem hGood_project {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) (Rc : RecordsOk v o r) (M : MachOk v o r) (wl : r.Well (ChanK v.server)) (rw : RecWell o)
    (gw : GapsWell o) (R : r.Refines v.store) (hS : Synced v) (hC : ∀ c ∈ v.server.channels, ChannelSynced v c.id)
    (hl : v.chan.left = []) : HGood ((o.at r).project (oneChats r v.server)) := by
  have := hGood_projLive hv f g H Rc M wl rw gw R hS hC
  rwa [hl, projLive_nil] at this

/-- C4d's Task 3: at a reachable one world whose account and channels are synced, with no channel left, history's
projection is `HGood`, the invariant history's liveness reads. -/
theorem sw_hGood_synced {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) (hS : Synced w.main)
    (hC : ∀ c ∈ w.main.server.channels, ChannelSynced w.main c.id) (hl : w.main.chan.left = []) :
    HGood ((w.hist.at w.rstore).project (oneChats w.rstore w.main.server)) := by
  obtain ⟨g, H, Rc, M⟩ := sw_oneInv_always h f
  have S := sw_well_always h f
  exact hGood_project (sw_main_reachable h) f g H Rc M S.store S.recs (sw_gaps_always h) (sw_refines_always h) hS hC hl

/-- Phase C4f: at a reachable one world whose account and channels are synced, a channel left or not, history's live
projection (the left channels' chats left out) is `HGood`. -/
theorem sw_hGood_live {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) (hS : Synced w.main)
    (hC : ∀ c ∈ w.main.server.channels, ChannelSynced w.main c.id) :
    HGood (projLive w.hist w.rstore w.main.server w.main.chan.left) := by
  obtain ⟨g, H, Rc, M⟩ := sw_oneInv_always h f
  have S := sw_well_always h f
  exact hGood_projLive (sw_main_reachable h) f g H Rc M S.store S.recs (sw_gaps_always h) (sw_refines_always h) hS hC

end Proofs
