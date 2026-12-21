import Proofs.One.ChatReset

/-!
G's invariant of every channel of the finer store (phase C4b.3b): kept by a channel plan's commit (`chanG_commit`: a
pushed prefix, a difference, a too-long answer's or a reset's hole) and by the account reset's channel rows
(`chanG_resetChannels`). A channel without a state stands at pts 1, below every log entry, and stores nothing.
-/

namespace Proofs

open Model SyncCore
open SyncCore.History (topId listMin listMax)

variable {mp : Nat → List Space}

/-! ### One channel -/

/-- A chat's invariant holds at any lower pts too: a too-long answer's pts may lie below the store's. -/
theorem ChatG.lower {log : List LogEntry} {cur mine cl : Nat → Prop} {h : HStore} {P Q : Nat}
    (g : ChatG log cur mine cl P h) (hle : Q ≤ P) : ChatG log cur mine cl Q h := by
  refine ⟨fun i hc hm => g.made i hc (hm.mono hle), fun i hc hm => ?_, fun i hi hu => g.ghost i hi (hu.mono hle),
    fun a ha i hc hl hm => g.anchored a ha i hc hl (hm.mono hle), fun a ha i hi hl hu => g.above a ha i hi hl (hu.mono hle),
    g.known, g.capped, g.top⟩
  by_cases hP : MadeBy log P i
  · rcases g.made i hc hP with h1 | h1
    · exact .inl h1
    · exact .inr (.inl h1)
  · exact g.later i hc hP

/-- One channel's history at its stored pts `P`: G's invariant, and no id of the channel made by then while it has no
anchor (`root`). -/
structure ChanOk (c : ChannelState) (P : Nat) (h : HStore) : Prop where
  g : ChatG c.log (ChanCur c) (fun _ => True) (fun _ => False) P h
  root : h.synced = none → ∀ i, ChanCur c i → ¬ MadeBy c.log P i
  /-- A stored id the server lacks is unverified, under a hole too, or touched above the stored pts (the runs' `marked`):
  a channel has no candidates, so a fill's close must not uncover a ghost. -/
  marked : ∀ i ∈ h.stored, StillAt c.log P i → ChanCur c i ∨ i ∈ h.unverified

theorem ChanOk.lower {c : ChannelState} {P Q : Nat} {h : HStore} (o : ChanOk c P h) (hle : Q ≤ P) : ChanOk c Q h :=
  ⟨o.g.lower hle, fun hs i hc hm => o.root hs i hc (hm.mono hle), fun i hi hs => o.marked i hi (hs.mono hle)⟩

theorem raised_none {h : HStore} (hs : h.raised.synced = none) : h.synced = none := raised_synced_none hs

theorem ChanOk.raised {c : ChannelState} {P : Nat} {h : HStore} (o : ChanOk c P h) : ChanOk c P h.raised :=
  ⟨ChatG.raised o.g, fun hs => o.root (raised_none hs), fun i hi hs => by
    rw [raised_stored] at hi; rw [raised_unverified]; exact o.marked i hi hs⟩

/-- A channel without a state: at pts 1 the log has made nothing. -/
theorem not_madeBy_one {c : ChannelState} (gc : GoodChan c) (i : Nat) : ¬ MadeBy c.log 1 i := by
  rintro ⟨e, he, hp, _⟩
  have := ((gc.chain : LogChain 1 c.log c.pts).bounds.2 e he).1; omega

abbrev ChanLog (c : ChannelState) : Prop := ChatLog c.log (ChanCur c) (fun _ => True)

/-- A batch keeps `marked`: an old id left alone after `Q` was left alone after `P` or is gone with the batch's
deletions; a new one was made after `P`. -/
theorem ChanOk.batchMarked {c : ChannelState} {P Q : Nat} {h t d : HStore} (o : ChanOk c P h) (L : ChanLog c)
    {xs D : List Nat} (B : Batch c.log (ChanCur c) (fun _ => True) P Q xs D)
    (hd : d = (h.deliverAll mp xs).raised ∨ (xs = [] ∧ d = h)) (D' : Dropped d t D) :
    ∀ i ∈ t.stored, StillAt c.log Q i → ChanCur c i ∨ i ∈ t.unverified := by
  intro i hi hs
  obtain ⟨hd', hnD⟩ := (D'.stored i).mp hi
  have hdu : ∀ j, j ∈ d.unverified → j ∈ h.unverified := by
    rcases hd with rfl | ⟨_, rfl⟩
    · intro j hj; rw [raised_unverified, (deliverAll_mainEq h mp xs).unverified, deliverInOrder_unverified] at hj
      exact hj
    · exact fun _ hj => hj
  have hdu' : ∀ j, j ∈ h.unverified → j ∈ d.unverified := by
    rcases hd with rfl | ⟨_, rfl⟩
    · intro j hj; rw [raised_unverified, (deliverAll_mainEq h mp xs).unverified, deliverInOrder_unverified]
      exact hj
    · exact fun _ hj => hj
  have hds : i ∈ h.stored ∨ i ∈ xs := by
    rcases hd with rfl | ⟨_, rfl⟩
    · rw [raised_stored, (deliverAll_mainEq h mp xs).stored, deliverInOrder_stored] at hd'; exact hd'
    · exact .inl hd'
  rcases hds with hh | hx
  · obtain ⟨_, hm⟩ := o.g.known i hh
    rcases B.still L trivial hm hs with h1 | h1 | h1
    · exact (o.marked i hh h1).imp id fun hu => (D'.unverified i).mpr ⟨hdu' i hu, hnD⟩
    · exact .inl h1
    · exact absurd h1 hnD
  · obtain ⟨_, hQ, hP⟩ := B.made i hx
    rcases B.still L trivial hQ.made hs with h1 | h1 | h1
    · exact absurd (madeBy_of_still hQ.made h1) hP
    · exact .inl h1
    · exact absurd h1 hnD

theorem ChanOk.batch {c : ChannelState} {P Q : Nat} {h t d : HStore} (o : ChanOk c P h) (L : ChanLog c) {xs D : List Nat}
    (B : Batch c.log (ChanCur c) (fun _ => True) P Q xs D)
    (hd : d = (h.deliverAll mp xs).raised ∨ (xs = [] ∧ d = h)) (D' : Dropped d t D) : ChanOk c Q t := by
  refine ⟨ChatG.batch o.g L B hd D'.stored D'.unverified D'.holes D'.synced, fun hs i hc hm => ?_,
    o.batchMarked L B hd D'⟩
  rw [D'.synced] at hs
  have hnil : xs = [] → False := by
    intro hx; subst hx
    have hsy : h.synced = none := by
      rcases hd with rfl | ⟨_, rfl⟩
      · exact raised_none hs
      · exact hs
    rcases B.all i hc hm with h1 | h1
    · exact o.root hsy i hc h1
    · cases h1
  rcases hd with rfl | ⟨hx, _⟩
  · have h1 := raised_none hs
    rw [(deliverAll_mainEq h mp xs).synced] at h1
    cases hlo : listMin xs with
    | none => exact hnil (listMin_none hlo)
    | some lo =>
      obtain ⟨hi, hhi⟩ := listMax_some_of_min hlo
      rw [deliverInOrder_synced hlo hhi] at h1; cases h1
  · exact hnil hx

theorem ChanOk.writes {m : Nat → List Space} {c : ChannelState} {P Q : Nat} {h t : HStore} {D : List Nat} (o : ChanOk c P h) (L : ChanLog c)
    (W : Writes m c.log (ChanCur c) (fun _ => True) P Q h t D) : ChanOk c Q t :=
  let ⟨_, _, B, hd, D'⟩ := W
  o.batch L B hd D'

/-- A channel's earlier record, as an answer read it. -/
theorem earlier_channel {c₀ c : ChannelState} (gc₀ : GoodChan c₀) (gc : GoodChan c) {more : List LogEntry}
    (hmore : c.log = c₀.log ++ more) : EarlierLog c₀.log c.log more (fun _ => True) (fun _ => True) c₀.pts :=
  ⟨hmore, fun e he => ((gc₀.chain : LogChain 1 c₀.log c₀.pts).bounds.2 e he).2,
    more_aboveL (lawful_asServer gc₀) (lawful_asServer gc) hmore, fun _ _ => Iff.rfl⟩

theorem chanLog_earlier {c₀ c : ChannelState} (gc₀ : GoodChan c₀) {more : List LogEntry} (hmore : c.log = c₀.log ++ more)
    {n : Nat} (o : LogOrdered c.log n) (fit : LogFits c.log) : ChanLog c₀ := by
  have sub : ∀ e ∈ c₀.log, e ∈ c.log := fun e he => by rw [hmore]; exact List.mem_append_left _ he
  refine chatLog_channel gc₀ (n := n) ⟨o.pos, fun e he => o.ids e (sub e he), fun e he e' he' =>
    o.order e (sub e he) e' (sub e' he')⟩ ?_
  rintro i ⟨e, he, hc⟩; exact fit i ⟨e, sub e he, hc⟩

/-! ### The finer store's channel updates -/

theorem channel_unkeep (r : RStore) (ch id q : Nat) : (r.unkeep ch id).channel q = r.channel q := rfl

theorem applyChannelUpdate_other (r : RStore) (ch : Nat) (u : UpdateRecord Unit) {q : Nat} (hq : q ≠ ch) :
    (r.applyChannelUpdate ch u).channel q = r.channel q := by
  unfold RStore.applyChannelUpdate
  cases u.kind with
  | newMessage m => simp only []; rw [channel_unkeep, channel_setChannel, ite_eq_right hq]
  | edit m => simp only []; rw [channel_setChannel, ite_eq_right hq]
  | delete ids =>
    simp only []
    rw [← Array.foldl_toList]
    generalize ids.toList = l
    induction l generalizing r with
    | nil => rfl
    | cons i rest ih => simp only [List.foldl_cons]; rw [ih, channel_unkeep, channel_setChannel, ite_eq_right hq]
  | webPage => rfl
  | other => rfl

theorem channelUpdates_other (ch : Nat) {q : Nat} (hq : q ≠ ch) : ∀ (us : List (UpdateRecord Unit)) (r : RStore),
    ((us.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel q) = r.channel q
  | [], _ => rfl
  | u :: rest, r => by
    simp only [List.foldl_cons]; rw [channelUpdates_other ch hq rest, applyChannelUpdate_other r ch u hq]

theorem dropped_channelUpdate (r : RStore) (ch : Nat) {u : UpdateRecord Unit} (hn : ∀ m, u.kind ≠ .newMessage m) :
    Dropped (r.channel ch).history ((r.applyChannelUpdate ch u).channel ch).history (delIds u) := by
  unfold RStore.applyChannelUpdate delIds
  cases hk : u.kind with
  | newMessage m => exact absurd hk (hn m)
  | edit m =>
    simp only []
    rw [channel_setChannel, ite_eq_left rfl]
    unfold RChat.edit; split <;> exact Dropped.refl _
  | delete ids =>
    simp only []
    rw [← Array.foldl_toList]
    generalize ids.toList = l
    induction l generalizing r with
    | nil => exact Dropped.refl _
    | cons i rest ih =>
      simp only [List.foldl_cons]
      have h1 : Dropped (r.channel ch).history
          (((r.setChannel ch ((r.channel ch).delete i)).unkeep ch i).channel ch).history [i] := by
        rw [channel_unkeep, channel_setChannel, ite_eq_left rfl]
        exact ⟨fun j => by simp [RChat.delete], fun j => by simp [RChat.delete], rfl, rfl, rfl, rfl⟩
      exact h1.trans (ih _)
  | webPage => exact Dropped.refl _
  | other => exact Dropped.refl _

theorem dropped_channelUpdates (ch : Nat) : ∀ (us : List (UpdateRecord Unit)) (r : RStore),
    (∀ u ∈ us, ∀ m, u.kind ≠ .newMessage m) →
    Dropped (r.channel ch).history ((us.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history
      (us.flatMap delIds)
  | [], _, _ => Dropped.refl _
  | u :: rest, r, hn => by
    simp only [List.foldl_cons, List.flatMap_cons]
    exact (dropped_channelUpdate r ch (hn u (List.mem_cons_self ..))).trans
      (dropped_channelUpdates ch rest _ fun v hv => hn v (List.mem_cons_of_mem _ hv))

/-! ### A pushed prefix -/

/-- One log entry, the next after the stored pts, as the channel's batch. -/
theorem chan_entry_writes {c : ChannelState} (gc : GoodChan c) (L : ChanLog c) (ch : Nat) {P : Nat} (r : RStore)
    {e : LogEntry} (he : e ∈ c.log) (hP : P + e.ptsCount = e.pts) :
    Writes r.spacesOf c.log (ChanCur c) (fun _ => True) P e.pts (r.channel ch).history
      ((r.applyChannelUpdate ch e.update).channel ch).history (delIds e.update) := by
  have hch : LogChain 1 c.log c.pts := gc.chain
  have hT : ∀ x, x ∈ [e] ↔ x ∈ c.log ∧ P < x.pts ∧ x.pts ≤ e.pts := by
    intro x
    rw [List.mem_singleton]
    constructor
    · rintro rfl; exact ⟨he, by have := hch.count_pos he; omega, Nat.le_refl _⟩
    · rintro ⟨hx, h1, h2⟩
      by_cases hlt : x.pts < e.pts
      · have := hch.gap he hx hlt; omega
      · exact hch.same he hx (by omega)
  have hle : P ≤ e.pts := by omega
  cases hev : e.event with
  | newMessage m =>
    have hk : e.update.kind = .newMessage m.wire.record := by simp [LogEntry.update, LogEvent.kind, hev]
    have hnil : delIds e.update = [] := by simp [delIds, hk]
    rw [hnil]
    refine ⟨[m.id], ((r.applyChannelUpdate ch e.update).channel ch).history, batch_of L hle hT ?_ ?_ (by simp) ?_, .inl ?_,
      Dropped.refl _⟩
    · intro i hi
      rw [List.mem_singleton] at hi; subst hi
      exact ⟨trivial, e, List.mem_singleton.mpr rfl, by simp [LogEntry.creates, hev]⟩
    · rintro i _ ⟨x, hx, hxc⟩
      rw [List.mem_singleton] at hx; subst hx
      have : m.id = i := by simpa [LogEntry.creates, hev] using hxc
      exact List.mem_singleton.mpr this.symm
    · intro x hx i hd
      rw [List.mem_singleton] at hx; subst hx; simp [LogEntry.deletes, hev] at hd
    · unfold RStore.applyChannelUpdate; rw [hk]
      simp only []
      rw [channel_unkeep, channel_setChannel, ite_eq_left rfl]; rfl
  | edit m =>
    have hk : ∀ x, e.update.kind ≠ .newMessage x := fun x => by simp [LogEntry.update, LogEvent.kind, hev]
    have hd : delIds e.update = [] := by simp [delIds, LogEntry.update, LogEvent.kind, hev]
    have D := dropped_channelUpdate r ch hk
    rw [hd] at D
    rw [hd]
    refine ⟨[], _, batch_of (xs := []) (D := []) L hle hT (by simp) ?_ (by simp) ?_, .inr ⟨rfl, rfl⟩, D⟩
    · rintro i _ ⟨x, hx, hxc⟩
      rw [List.mem_singleton] at hx; subst hx; simp [LogEntry.creates, hev] at hxc
    · intro x hx i hxd
      rw [List.mem_singleton] at hx; subst hx; simp [LogEntry.deletes, hev] at hxd
  | delete c' ids =>
    have hk : ∀ x, e.update.kind ≠ .newMessage x := fun x => by simp [LogEntry.update, LogEvent.kind, hev]
    have hd : delIds e.update = ids.toList := by simp [delIds, LogEntry.update, LogEvent.kind, hev]
    have D := dropped_channelUpdate r ch hk
    rw [hd] at D
    rw [hd]
    refine ⟨[], _, batch_of (xs := []) (D := ids.toList) L hle hT (by simp) ?_ ?_ ?_, .inr ⟨rfl, rfl⟩, D⟩
    · rintro i _ ⟨x, hx, hxc⟩
      rw [List.mem_singleton] at hx; subst hx; simp [LogEntry.creates, hev] at hxc
    · intro i hi
      exact ⟨e, List.mem_singleton.mpr rfl, by simpa [LogEntry.deletes, hev] using hi⟩
    · intro x hx i hxd
      rw [List.mem_singleton] at hx; subst hx; simpa [LogEntry.deletes, hev] using hxd

/-- One log entry, the next after the stored pts. -/
theorem chanOk_entry {c : ChannelState} (gc : GoodChan c) (L : ChanLog c) {ch P : Nat} {r : RStore}
    (o : ChanOk c P (r.channel ch).history) {e : LogEntry} (he : e ∈ c.log) (hP : P + e.ptsCount = e.pts) :
    ChanOk c e.pts ((r.applyChannelUpdate ch e.update).channel ch).history :=
  o.writes L (chan_entry_writes gc L ch r he hP)

theorem chanOk_sequenced {c : ChannelState} (gc : GoodChan c) (L : ChanLog c) {ch : Nat} {r : RStore} :
    ∀ (l : List (UpdateRecord Unit)), (∀ u ∈ l, ∃ e ∈ c.log, u = e.update) → ∀ sq : Channels.Sequenced Unit,
      ChanOk c sq.pts ((sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history →
      ChanOk c (l.foldl Channels.Sequenced.add sq).pts
        (((l.foldl Channels.Sequenced.add sq).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel
          ch).history
  | [], _, _, o => o
  | u :: rest, hl, sq, o => by
    simp only [List.foldl_cons]
    refine chanOk_sequenced gc L rest (fun v hv => hl v (List.mem_cons_of_mem _ hv)) _ ?_
    obtain ⟨e, he, rfl⟩ := hl u (List.mem_cons_self ..)
    unfold Channels.Sequenced.add
    simp only [LogEntry.update]
    match hcl : classify sq.pts sq.afterHole ⟨e.pts, e.ptsCount⟩ with
    | .alreadyApplied => exact o
    | .apply =>
      simp only [Array.toList_push, List.foldl_append, List.foldl_cons, List.foldl_nil]
      exact chanOk_entry gc L o he (classify_apply_spec hcl)
    | .gap => exact o

/-- The stored pts a pushed plan leaves, and its records. -/
theorem chanOk_push {c : ChannelState} (gc : GoodChan c) (L : ChanLog c) {ch P : Nat} {r : RStore}
    (o : ChanOk c P (r.channel ch).history) {recs : Array (UpdateRecord Unit)} (hrecs : ∀ u ∈ recs, ∃ e ∈ c.log, u = e.update) :
    ChanOk c (Channels.sequenceRecords P recs).pts
      (((Channels.sequenceRecords P recs).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel
        ch).history := by
  have hnone : recs.filter (·.span.isNone) = #[] := by
    apply Array.filter_eq_empty_iff.mpr
    intro u hu
    obtain ⟨e, _, rfl⟩ := hrecs u hu
    simp [LogEntry.update]
  unfold Channels.sequenceRecords
  rw [hnone]
  refine chanOk_sequenced gc L _ (fun u hu => ?_) _ o
  exact hrecs u (Array.mem_toList_iff.mp (List.mem_filter.mp (List.mem_mergeSort.mp hu)).1)

/-! ### A difference -/

/-- The entries a difference took are exactly those between its basis and the pts it reaches. -/
theorem takenFrom_iff {c₀ : ChannelState} (gc₀ : GoodChan c₀) {P k Q : Nat}
    (hQ : Q = ((takenFrom c₀ P k).getLast?.map (·.pts)).getD P) :
    P ≤ Q ∧ ∀ e, e ∈ takenFrom c₀ P k ↔ e ∈ c₀.log ∧ P < e.pts ∧ e.pts ≤ Q := by
  have hsorted := (gc₀.chain : LogChain 1 c₀.log c₀.pts).pairwise
  unfold takenFrom at *
  generalize hE : c₀.log.filter (fun x => decide (x.pts > P)) = E at *
  have inE : ∀ e, e ∈ E ↔ e ∈ c₀.log ∧ P < e.pts := by
    intro e; rw [← hE]; simp [List.mem_filter]
  have hsortedE : E.Pairwise (fun a b => a.pts < b.pts) := hE ▸ hsorted.filter _
  generalize hTk : E.take k = T at *
  have inT : ∀ e ∈ T, e ∈ E := fun e he => by rw [← hTk] at he; exact List.mem_of_mem_take he
  have hsortedT : T.Pairwise (fun a b => a.pts < b.pts) := hTk ▸ hsortedE.sublist (List.take_sublist _ _)
  obtain htl | ⟨y, htl⟩ : T.getLast? = none ∨ ∃ y, T.getLast? = some y := by cases T.getLast? <;> simp
  · rw [htl] at hQ
    have hnil := List.getLast?_eq_none_iff.mp htl
    simp only [Option.map_none, Option.getD_none] at hQ
    subst hQ
    refine ⟨Nat.le_refl _, fun e => ?_⟩
    rw [hnil]; simp only [List.not_mem_nil, false_iff]; rintro ⟨_, h1, h2⟩; omega
  · rw [htl] at hQ
    simp only [Option.map_some, Option.getD_some] at hQ
    subst hQ
    have hyE := (inE y).mp (inT y (List.mem_of_getLast? htl))
    refine ⟨Nat.le_of_lt hyE.2, fun e => ⟨fun he => ⟨((inE e).mp (inT e he)).1, ((inE e).mp (inT e he)).2,
      le_last hsortedT he htl⟩, ?_⟩⟩
    rintro ⟨he, h1, h2⟩
    rw [← hTk]
    exact mem_take_of_le_last hsortedE ((inE e).mpr ⟨he, h1⟩) (by rw [hTk]; exact htl) h2

/-- A difference's messages delivered, then its deletions, as the channel's batch. -/
theorem chan_difference_writes {c₀ c : ChannelState} (gc₀ : GoodChan c₀) (gc : GoodChan c) {more : List LogEntry}
    (hmore : c.log = c₀.log ++ more) (L₀ : ChanLog c₀) (L : ChanLog c) {P k Q : Nat} {h t : HStore}
    (hlt : P < c₀.pts) {msgs : Array (MessageRecord Unit)} {upd : Array (UpdateRecord Unit)}
    (hQ : Q = ((takenFrom c₀ P k).getLast?.map (·.pts)).getD P)
    (hm : msgs = (gatheredOf c₀.asServer (takenFrom c₀ P k)).newMessages.map WireMessage.record)
    (hu : upd = (gatheredOf c₀.asServer (takenFrom c₀ P k)).otherUpdates.map WireUpdate.record)
    (D : (∀ u ∈ upd.toList, ∀ m, u.kind ≠ .newMessage m) →
      Dropped (h.deliverAll mp (idsOnce (msgs.toList.map (·.key.id)))).raised t (upd.toList.flatMap delIds)) :
    Writes mp c.log (ChanCur c) (fun _ => True) P Q h t (upd.toList.flatMap delIds) := by
  obtain ⟨hle, hT₀⟩ := takenFrom_iff gc₀ hQ
  generalize takenFrom c₀ P k = T at *
  have E := earlier_channel gc₀ gc hmore
  have hQ₀ : Q ≤ c₀.pts := by
    rw [hQ]
    cases htl : T.getLast? with
    | none => simp; omega
    | some y => exact E.le y ((hT₀ y).mp (List.mem_of_getLast? htl)).1
  have hT : ∀ e, e ∈ T ↔ e ∈ c.log ∧ P < e.pts ∧ e.pts ≤ Q := by
    intro e
    rw [hT₀ e, hmore, List.mem_append]
    constructor
    · exact fun ⟨h1, h2⟩ => ⟨.inl h1, h2⟩
    · rintro ⟨h1 | h1, h2⟩
      · exact ⟨h1, h2⟩
      · have := E.lt e h1; omega
  have hup : ∀ u ∈ upd.toList, (∀ m, u.kind ≠ .newMessage m) ∧ ∀ i ∈ delIds u, ∃ e ∈ T, e.deletes i = true := by
    intro u hu'
    rw [hu] at hu'
    simp only [Array.toList_map, List.mem_map] at hu'
    obtain ⟨wu, hwu, rfl⟩ := hu'
    rcases mem_other c₀.asServer.accountMessage? (T := T) (g := Gathered.empty)
        (by unfold gatheredOf at hwu; exact Array.mem_toList_iff.mp hwu) with hwu | ⟨e, he, m, now, hev, hcur, rfl⟩ |
        ⟨e, he, c', ids, hev, rfl⟩
    · simp [Gathered.empty] at hwu
    · exact ⟨fun m => by simp [WireUpdate.record], fun i hi => by simp [delIds, WireUpdate.record] at hi⟩
    · refine ⟨fun m => by simp [WireUpdate.record], fun i hi => ⟨e, he, ?_⟩⟩
      have : i ∈ ids := by simpa [delIds, WireUpdate.record] using hi
      simpa [LogEntry.deletes, hev] using this
  refine ⟨_, _, Batch.once ?_, .inl rfl, D fun u hu' => (hup u hu').1⟩
  refine batch_of L hle hT ?_ ?_ ?_ ?_
  · intro i hi
    obtain ⟨m, hm', rfl⟩ := List.mem_map.mp hi
    rw [hm] at hm'
    obtain ⟨_, _, _, he⟩ := puts_for_idL (lawful_asServer gc₀) hm' rfl
    exact ⟨trivial, he⟩
  · rintro i hc ⟨e, he, hcr⟩
    have hel := (hT₀ e).mp he
    cases hev : e.event with
    | edit m => simp [LogEntry.creates, hev] at hcr
    | delete c ids => simp [LogEntry.creates, hev] at hcr
    | newMessage m =>
      have hid : m.id = i := by simpa [LogEntry.creates, hev] using hcr
      subst hid
      have hc₀ : ChanCur c₀ m.id := E.was L₀ L hc (E.made ⟨e, hel.1, hcr⟩)
      have hne : c₀.asServer.accountMessage? m.id ≠ none := by
        rw [asServer_message]; unfold ChannelState.find
        rw [Ne, List.find?_eq_none]
        obtain ⟨x, hx, hxid⟩ := hc₀
        intro hn; exact hn x hx (by simpa using hxid)
      obtain ⟨now, hnow⟩ := Option.ne_none_iff_exists'.mp hne
      have hnid := (lawful_asServer gc₀).idOk _ _ hnow
      refine List.mem_map.mpr ⟨now.wire.record, ?_, hnid⟩
      rw [hm, Array.toList_map]
      exact List.mem_map.mpr ⟨_, Array.mem_toList_iff.mpr (new_complete _ he hev hnow _), rfl⟩
  · intro i hi
    obtain ⟨u, hu', hi⟩ := List.mem_flatMap.mp hi
    exact (hup u hu').2 i hi
  · intro e he i hd
    cases hev : e.event with
    | newMessage m => simp [LogEntry.deletes, hev] at hd
    | edit m => simp [LogEntry.deletes, hev] at hd
    | delete c ids =>
      refine List.mem_flatMap.mpr ⟨(WireUpdate.deleteMessages ids e.pts e.ptsCount).record, ?_, ?_⟩
      · rw [hu, Array.toList_map]
        exact List.mem_map.mpr ⟨_, Array.mem_toList_iff.mpr (delete_complete _ he hev _), rfl⟩
      · simpa [delIds, WireUpdate.record, LogEntry.deletes, hev] using hd

/-- A difference's messages delivered, then its deletions. -/
theorem chanOk_difference {c₀ c : ChannelState} (gc₀ : GoodChan c₀) (gc : GoodChan c) {more : List LogEntry}
    (hmore : c.log = c₀.log ++ more) (L₀ : ChanLog c₀) (L : ChanLog c) {P k Q : Nat} {h t : HStore} (o : ChanOk c P h)
    (hlt : P < c₀.pts) {msgs : Array (MessageRecord Unit)} {upd : Array (UpdateRecord Unit)}
    (hQ : Q = ((takenFrom c₀ P k).getLast?.map (·.pts)).getD P)
    (hm : msgs = (gatheredOf c₀.asServer (takenFrom c₀ P k)).newMessages.map WireMessage.record)
    (hu : upd = (gatheredOf c₀.asServer (takenFrom c₀ P k)).otherUpdates.map WireUpdate.record)
    (D : (∀ u ∈ upd.toList, ∀ m, u.kind ≠ .newMessage m) →
      Dropped (h.deliverAll mp (idsOnce (msgs.toList.map (·.key.id)))).raised t (upd.toList.flatMap delIds)) : ChanOk c Q t :=
  o.writes L (chan_difference_writes gc₀ gc hmore L₀ L hlt hQ hm hu D)

/-- The too-long write reads its count only to take that many of the answer's ids: any count past them takes all. -/
theorem tooLongStoreAll_n_eq (m : Nat → List Space) (s : HStore) (xs : List Nat) (n : Nat) (hn : xs.length ≤ n) :
    tooLongStoreAll m s xs n = tooLongStoreAll m s xs xs.length := by
  have e : xs.reverse.take n = xs.reverse.take xs.length := by
    rw [List.take_of_length_le (by rw [List.length_reverse]; exact hn),
      List.take_of_length_le (by rw [List.length_reverse]; exact Nat.le_refl _)]
  unfold tooLongStoreAll tooLongStore tooLongBase
  simp only [e]

/-! ### A hole write -/

/-- What a channel's record holds, by its newest message. -/
theorem chanCur_le_last {c₀ : ChannelState} (gc₀ : GoodChan c₀) {i : Nat} (hc : ChanCur c₀ i) :
    ∃ m, c₀.messages.getLast? = some m ∧ i ≤ m.id := by
  obtain ⟨x, hx, rfl⟩ := hc
  cases hl : c₀.messages.getLast? with
  | none => rw [List.getLast?_eq_none_iff.mp hl] at hx; cases hx
  | some m => exact ⟨m, rfl, le_getLast gc₀.sorted hl hx⟩

/-- A too-long write keeps what was stored, unverified, and adds the answer's newest ids. -/
theorem tooLongStoreAll_marked (m : Nat → List Space) (h : HStore) (xs : List Nat) (n : Nat) {i : Nat}
    (hi : i ∈ (tooLongStoreAll m h xs n).raised.stored) : (i ∈ h.stored ∧ i ∈ (tooLongStoreAll m h xs n).raised.unverified) ∨ i ∈ xs := by
  have e := tooLongStoreAll_mainEq_n m h xs n
  obtain ⟨hs, hu⟩ : (tooLongStore h xs n).stored = (tooLongBase h xs n).stored ∧
      (tooLongStore h xs n).unverified = (tooLongBase h xs n).unverified := by
    unfold tooLongStore; split
    · obtain ⟨_, e'⟩ := clearAboveIf_eq (tooLongBase h xs n) (h.clearsAbove _) _; rw [e']; exact ⟨rfl, rfl⟩
    · exact ⟨rfl, rfl⟩
  rw [raised_stored, e.stored, hs] at hi
  rw [raised_unverified, e.unverified, hu]
  simp only [tooLongBase, List.mem_append, List.mem_filter] at hi ⊢
  rcases hi with hi | ⟨hi, _⟩
  · exact .inl ⟨hi, .inr hi⟩
  · exact .inr (List.mem_reverse.mp (List.mem_of_mem_take hi))

/-- A too-long answer's write, or a reset's. -/
theorem chanOk_hole {c₀ c : ChannelState} (gc₀ : GoodChan c₀) (gc : GoodChan c) {more : List LogEntry}
    (hmore : c.log = c₀.log ++ more) (L₀ : ChanLog c₀) (L : ChanLog c) {P : Nat} {h : HStore} (o : ChanOk c P h) {Q : Nat}
    {top : Option Nat} {msgs : Array (MessageRecord Unit)} (hh : HoleFrom c₀ Q top msgs) {xs : List Nat}
    (hxs : ∀ i, i ∈ xs ↔ i ∈ msgs.toList.map (·.key.id)) : ChanOk c Q (tooLongStoreAll mp h xs xs.length).raised := by
  obtain ⟨rfl, hmsgs, htop, hnone⟩ := hh
  have E := earlier_channel gc₀ gc hmore
  have hcur : ∀ i ∈ xs, ChanCur c₀ i := by
    intro i hi
    obtain ⟨r, hr, rfl⟩ := List.mem_map.mp ((hxs i).mp hi)
    obtain ⟨m, hm, rfl⟩ := hmsgs r (Array.mem_toList_iff.mp hr)
    exact ⟨m, hm, rfl⟩
  have hnew : ∀ i, ChanCur c₀ i → ∃ x ∈ xs, i ≤ x := by
    intro i hc
    obtain ⟨m, hl, hle⟩ := chanCur_le_last gc₀ hc
    have hpos := (L₀.real m.id (L₀.curMade m.id ⟨m, List.mem_of_getLast? hl, rfl⟩).2).1
    cases ht : top with
    | none => have := hnone ht m hl; omega
    | some t =>
      obtain ⟨h1, r, hr, hrt⟩ := htop t ht
      rw [hl] at h1; simp only [Option.map_some, Option.some.injEq] at h1
      exact ⟨t, (hxs t).mpr (List.mem_map.mpr ⟨r, Array.mem_toList_iff.mpr hr, hrt⟩), by omega⟩
  refine ⟨(o.g.lower (Nat.min_le_left P c₀.pts)).tooLong E L₀ L (Nat.min_le_right _ _) hcur hnew mp, ?_,
    fun i hi hs => ?_⟩
  case refine_2 =>
    rcases tooLongStoreAll_marked mp h xs xs.length hi with ⟨_, hu⟩ | hx
    · exact .inr hu
    · exact .inl (E.cur_now L₀ L (hcur i hx) hs)
  intro hs i hc hm
  obtain ⟨x, hx, _⟩ := hnew i (E.was L₀ L hc hm)
  have h1 := raised_none hs
  rw [(tooLongStoreAll_mainEq_n mp h xs xs.length).synced] at h1
  cases hM : listMax xs with
  | none => rw [listMax_none hM] at hx; cases hx
  | some M =>
    unfold tooLongStore at h1
    simp only [hM] at h1
    rw [clearAboveIf_synced] at h1
    simp [tooLongBase, hM] at h1

/-! ### Every channel -/

/-- The channel's stored pts, 1 without a state. -/
def storedPts (r : RStore) (ch : Nat) : Nat := ((r.channelStates.lookup ch).map (·.pts)).getD 1

/-- G's invariant of every channel at its stored pts; one without a state stores nothing. -/
def ChanG (s : Server) (r : RStore) : Prop :=
  ∀ c ∈ s.channels, ChanOk c (storedPts r c.id) (r.channel c.id).history ∧
    (r.channelStates.lookup c.id = none → (r.channel c.id).history.stored = [])

/-- What the channels' part needs of the server: good records, their logs' order and ids. -/
structure ChanServer (s : Server) : Prop where
  good : GoodChannels s
  ordered : ∀ c ∈ s.channels, LogOrdered c.log c.nextId
  fits : ∀ c ∈ s.channels, LogFits c.log

theorem ChanServer.log {s : Server} (S : ChanServer s) {c : ChannelState} (hc : c ∈ s.channels) : ChanLog c :=
  chatLog_channel (S.good.each c hc) (S.ordered c hc) (S.fits c hc)

/-- A write of the channel `ch` alone. -/
theorem ChanG.write {s : Server} {r r' : RStore} (g : ChanG s r) (ch : Nat)
    (hh : ∀ q, q ≠ ch → r'.channel q = r.channel q)
    (hs : ∀ q, q ≠ ch → r'.channelStates.lookup q = r.channelStates.lookup q)
    (hw : ∀ c ∈ s.channels, c.id = ch → ChanOk c (storedPts r' ch) (r'.channel ch).history ∧
      (r'.channelStates.lookup ch = none → (r'.channel ch).history.stored = [])) : ChanG s r' := by
  intro c hc
  by_cases hq : c.id = ch
  · rw [hq]; exact hw c hc hq
  · unfold storedPts; rw [hh _ hq, hs _ hq]; exact g c hc

theorem chanG_congr {s : Server} {r r' : RStore} (g : ChanG s r) (hc : r'.channels = r.channels)
    (hs : r'.channelStates = r.channelStates) : ChanG s r' := by
  intro c hc'
  unfold storedPts; rw [channel_eq_of_channels hc, hs]; exact g c hc'

theorem unkeeps_channel (ch q : Nat) : ∀ (ms : List (Nat × StoredMessage)) (r : RStore),
    (ms.foldl (fun (r : RStore) x => r.unkeep ch x.1) r).channel q = r.channel q
  | [], _ => rfl
  | x :: rest, r => by simp only [List.foldl_cons]; rw [unkeeps_channel ch q rest]; rfl

/-- The channel's posts a plan writes. -/
theorem channelContent_history (r : RStore) (cs : ChannelStore) (p : Channels.WritePlan Unit) :
    ((r.channelContent cs p).channel p.channel.id).history = match p.hole with
      | some _ => (tooLongStoreAll r.spacesOf (r.channel p.channel.id).history (idsOnce (p.messages.toList.map (·.key.id)))
          (p.messages.toList.map (·.key.id)).length).raised
      | none => ((r.channel p.channel.id).history.deliverAll r.spacesOf (idsOnce (p.messages.toList.map (·.key.id)))).raised := by
  have hids : (p.messages.toList.map recordEntry).map (·.1) = p.messages.toList.map (·.key.id) := by
    rw [List.map_map]; rfl
  unfold RStore.channelContent
  cases p.hole with
  | some top =>
    simp only []
    rw [unkeeps_channel, channel_setChannel, ite_eq_left rfl, RChat.tooLong_history, keepAbove_channel, hids]
    simp only [List.length_map]
  | none =>
    simp only []
    rw [unkeeps_channel, channel_setChannel, ite_eq_left rfl]
    show ((r.channel p.channel.id).history.deliverAll r.spacesOf (idsOnce ((p.messages.toList.map recordEntry).map (·.1)))).raised = _
    rw [hids]

theorem channelContent_other (r : RStore) (cs : ChannelStore) (p : Channels.WritePlan Unit) {q : Nat}
    (hq : q ≠ p.channel.id) : (r.channelContent cs p).channel q = r.channel q := by
  unfold RStore.channelContent
  cases p.hole with
  | some top => simp only []; rw [unkeeps_channel, channel_setChannel, ite_eq_right hq, keepAbove_channel]
  | none => simp only []; rw [unkeeps_channel, channel_setChannel, ite_eq_right hq]

theorem commitChannel_channel (r : RStore) (cs : ChannelStore) (p : Channels.WritePlan Unit) (q : Nat) :
    (r.commitChannel cs p).channel q =
      (p.updates.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate p.channel.id u) (r.channelContent cs p)).channel q := by
  unfold RStore.commitChannel
  simp only [← Array.foldl_toList]
  cases p.origin <;> rfl

/-- A channel plan's commit, its guard holding. -/
theorem chanG_commit {s : Server} (S : ChanServer s) {r : RStore} (g : ChanG s r) (cs : ChannelStore)
    {p : Channels.WritePlan Unit} (hp : ChPlanOk s p) (hguard : r.channelStates.lookup p.channel.id = p.guard) :
    ChanG s (r.commitChannel cs p) := by
  have hst : (r.commitChannel cs p).channelStates = (p.channel.id, p.state) :: r.channelStates.filter (·.1 != p.channel.id) :=
    (commitChannel_parts r cs p).2.2.1
  refine g.write p.channel.id (fun q hq => ?_) (fun q hq => ?_) fun c hc hid => ?_
  · rw [commitChannel_channel, channelUpdates_other _ hq, channelContent_other r cs p hq]
  · rw [hst, lookup_cons_filter, ite_eq_right hq]
  have hlk : (r.commitChannel cs p).channelStates.lookup p.channel.id = some p.state := by
    rw [hst, lookup_cons_filter, ite_eq_left rfl]
  refine ⟨?_, fun h => by rw [hlk] at h; cases h⟩
  have hP : storedPts (r.commitChannel cs p) p.channel.id = p.state.pts := by unfold storedPts; rw [hlk]; rfl
  have o := (g c hc).1
  rw [hid] at o
  have hP₀ : storedPts r p.channel.id = (p.guard.map (·.pts)).getD 1 := by unfold storedPts; rw [hguard]
  rw [hP₀] at o
  rw [hP, commitChannel_channel]
  have gc := S.good.each c hc
  have L := S.log hc
  have hcont := channelContent_history r cs p
  rcases hp c hc hid with ⟨hh, hm, g', recs, hgd, hrecs, hu, hpts⟩ | ⟨hh, c₀, k, hE, hlt, hdiff⟩ |
      ⟨hu, c₀, top, hE, hh, hhole⟩
  · rw [hh, hm] at hcont
    rw [hgd] at o
    rw [hu, hpts]
    refine chanOk_push gc L (P := g'.pts) (r := r.channelContent cs p) ?_ hrecs
    rw [hcont]; exact ChanOk.raised o
  · obtain ⟨gc₀, _, more, hmore⟩ := hE
    rw [hh] at hcont
    simp only [] at hcont
    have D := dropped_channelUpdates p.channel.id p.updates.toList (r.channelContent cs p)
    rw [hcont] at D
    rcases hdiff with ⟨hlt0, hpts', hmsgs, hupd⟩ | ⟨hle0, hpts0, hm0, hu0⟩
    · exact chanOk_difference gc₀ gc hmore (chanLog_earlier gc₀ hmore (S.ordered c hc) (S.fits c hc)) L o hlt0 hpts' hmsgs hupd D
    · have h1 : 1 ≤ c₀.pts := (gc₀.chain : LogChain 1 c₀.log c₀.pts).bounds.1
      have hPe : (p.guard.map (·.pts)).getD 1 = p.state.pts := by
        cases hgd : p.guard with
        | none => rw [hgd] at hle0; change c₀.pts ≤ 1 at hle0; show 1 = p.state.pts; omega
        | some g' =>
          rw [hgd] at hlt hle0
          change g'.pts < p.state.pts at hlt
          change c₀.pts ≤ g'.pts at hle0
          omega
      rw [hPe] at o
      rw [hu0]
      show ChanOk c p.state.pts ((r.channelContent cs p).channel p.channel.id).history
      rw [hcont, hm0]; exact ChanOk.raised o
  · obtain ⟨gc₀, _, more, hmore⟩ := hE
    rw [hh] at hcont
    simp only [] at hcont
    rw [hu]
    show ChanOk c p.state.pts ((r.channelContent cs p).channel p.channel.id).history
    rw [hcont, tooLongStoreAll_n_eq _ _ _ _ (idsOnce_length_le _)]
    exact chanOk_hole gc₀ gc hmore (chanLog_earlier gc₀ hmore (S.ordered c hc) (S.fits c hc)) L o hhole fun _ => mem_idsOnce

/-! ### The account reset's channel rows -/

theorem putTopDate_history (r : RStore) (ch : Nat) (top : Option Nat) (msg : Option StoredMessage) (q : Nat) :
    ((r.putTopDate ch top msg).channel q).history = (r.channel q).history := by
  unfold RStore.putTopDate
  split
  · rw [channel_unkeep, channel_setChannel]
    split
    · rename_i e; subst e; rfl
    · rfl
  · rfl

theorem putTopDate_other (r : RStore) (ch : Nat) (top : Option Nat) (msg : Option StoredMessage) {q : Nat} (hq : q ≠ ch) :
    (r.putTopDate ch top msg).channel q = r.channel q := by
  unfold RStore.putTopDate
  split
  · rw [channel_unkeep, channel_setChannel, ite_eq_right hq]
  · rfl

theorem resetHistory_history (r : RStore) (ch : Nat) (how : ChannelResetHow) :
    ((r.resetHistory ch how).channel ch).history = (channelResetWrite r.spacesOf (r.channel ch).history how false).raised := by
  unfold RStore.resetHistory; rw [channel_setChannel, ite_eq_left rfl]; rfl

theorem resetHistory_other (r : RStore) (ch : Nat) (how : ChannelResetHow) {q : Nat} (hq : q ≠ ch) :
    (r.resetHistory ch how).channel q = r.channel q := by
  unfold RStore.resetHistory; rw [channel_setChannel, ite_eq_right hq]

/-- A row's history at the channel, from the write it makes. -/
theorem chanOk_resetWrite {c : ChannelState} {P : Nat} {h : HStore} {how : ChannelResetHow}
    (g : ChatG c.log (ChanCur c) (fun _ => True) (fun _ => False) P (channelResetStoreAll mp h how))
    (root : (channelResetStoreAll mp h how).synced = none → ∀ i, ChanCur c i → ¬ MadeBy c.log P i)
    (marked : ∀ i ∈ (channelResetStoreAll mp h how).stored, StillAt c.log P i →
      ChanCur c i ∨ i ∈ (channelResetStoreAll mp h how).unverified) :
    ChanOk c P (channelResetWrite mp h how false).raised := by
  have e := channelResetWrite_mainEq mp h how false
  refine ChanOk.raised ⟨ChatOk.congr g e, fun hs => root ?_, fun i hi hs => ?_⟩
  · rw [← e.synced]; exact hs
  · rw [e.unverified]; rw [e.stored] at hi; exact marked i hi hs

/-- What a reset with a top stores: what was stored, and the top. -/
theorem chTop_mem {m : Nat → List Space} {h : HStore} {c : Bool} {top i : Nat}
    (hi : i ∈ (chTopClear m (channelResetHoles h) c top).stored) : i ∈ h.stored ∨ i = top :=
  ((chTop_facts m h c top).1 i).mp hi

/-- A reset that marks what it stores unverified. -/
theorem marked_all {t : HStore} {u : List Nat} {cur : Nat → Prop} {i : Nat} (hi : i ∈ t.stored) :
    cur i ∨ i ∈ u ++ t.stored := .inr (List.mem_append_right _ hi)

theorem chTop_synced (h : HStore) (c : Bool) (top : Nat) :
    (chTopClear mp (channelResetHoles h) c top).synced = h.synced := (chTop_facts mp h c top).2.2.1

/-- What an answer's record of a channel says of it now, for a reset's rows. -/
structure RowOk (c₀ c : ChannelState) (more : List LogEntry) : Prop where
  E : EarlierLog c₀.log c.log more (fun _ => True) (fun _ => True) c₀.pts
  L₀ : ChanLog c₀
  L : ChanLog c
  gc₀ : GoodChan c₀

theorem RowOk.topAt {c₀ c : ChannelState} {more : List LogEntry} (R : RowOk c₀ c more) {top : Nat}
    (ht : c₀.messages.getLast?.map (·.id) = some top) :
    ChanCur c₀ top ∧ TopAt (ChanCur c) (MadeBy c.log c₀.pts) (StillAt c.log c₀.pts) (fun _ => False)
      (fun i => True ∧ Made c.log i) top := by
  obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp ht
  have hc : ChanCur c₀ m.id := ⟨m, List.mem_of_getLast? hm, rfl⟩
  refine ⟨hc, topAt_answer R.E R.L₀ R.L ⟨trivial, (R.L₀.curMade _ hc).2⟩ (fun i hi => ?_) (.inl hc)⟩
  obtain ⟨m', hm', hle⟩ := chanCur_le_last R.gc₀ hi
  rw [hm] at hm'; cases hm'; exact hle

theorem RowOk.none {c₀ c : ChannelState} {more : List LogEntry} (R : RowOk c₀ c more)
    (ht : c₀.messages.getLast?.map (·.id) = none) (i : Nat) (hc : ChanCur c i) : ¬ MadeBy c.log c₀.pts i := by
  intro hm
  obtain ⟨m, hl, _⟩ := chanCur_le_last R.gc₀ (R.E.was R.L₀ R.L hc hm)
  rw [hl] at ht; cases ht

theorem chanOk_unlisted {c : ChannelState} (L : ChanLog c) {P : Nat} {h : HStore} (o : ChanOk c P h) :
    ChanOk c P (channelResetWrite mp h .unlisted false).raised := by
  refine chanOk_resetWrite ?_ ?_ ?_
  · rw [channelResetStoreAll_unlisted]
    exact ChatOk.channelHoles o.g L.hreal fun i hc => L.curMade i hc
  · rw [channelResetStoreAll_unlisted, (channelResetHoles_facts h).2.2.2.1]; exact o.root
  · intro i hi hs
    rw [channelResetStoreAll_unlisted, (channelResetHoles_facts h).1] at hi
    rw [channelResetStoreAll_unlisted, (channelResetHoles_facts h).2.1]
    exact o.marked i hi hs

theorem chanOk_drop {c₀ c : ChannelState} {more : List LogEntry} (R : RowOk c₀ c more)
    (ht : c₀.messages.getLast?.map (·.id) = none) {P : Nat} {h : HStore} (o : ChanOk c P h) :
    ChanOk c c₀.pts (channelResetWrite mp h .dropAnchor false).raised :=
  chanOk_resetWrite (chatOk_channelDrop mp o.g.known R.L.hreal fun i hc => R.L.curMade i hc) (fun _ => R.none ht)
    fun i hi _ => by rw [channelResetStoreAll_dropAnchor] at hi ⊢; exact marked_all hi

theorem chanOk_past {c₀ c : ChannelState} {more : List LogEntry} (R : RowOk c₀ c more) {top : Nat}
    (ht : c₀.messages.getLast?.map (·.id) = some top) {P : Nat} {h : HStore} (o : ChanOk c P h) (hP : c₀.pts ≤ P)
    (hnt : ∀ e ∈ c.log, c₀.pts < e.pts → e.pts ≤ P → e.touches top = false) :
    ChanOk c P (channelResetWrite mp h (.past top) false).raised := by
  obtain ⟨hc₀, T⟩ := R.topAt ht
  refine chanOk_resetWrite (ChatOk.channelPast o.g (fun i hc hm => T.lt i hc fun h => hm (h.mono hP)) (o.root)
    (fun hs => R.E.stays R.L₀ R.L hc₀ hs hnt) T.kn R.L.hreal (fun i hc => R.L.curMade i hc) mp) ?_ ?_
  · rw [channelResetStoreAll_past, chTop_synced]; exact o.root
  · intro i hi hs
    rw [channelResetStoreAll_past] at hi ⊢
    rw [(chTop_facts mp h _ top).2.1]
    rcases chTop_mem hi with hi | rfl
    · exact o.marked i hi hs
    · exact .inl (R.E.stays R.L₀ R.L hc₀ hs hnt)

theorem chanOk_atAnswer {c₀ c : ChannelState} {more : List LogEntry} (R : RowOk c₀ c more) {top : Nat}
    (ht : c₀.messages.getLast?.map (·.id) = some top) {h : HStore} (o : ChanOk c c₀.pts h) :
    ChanOk c c₀.pts (channelResetWrite mp h (.atAnswer top) false).raised := by
  refine chanOk_resetWrite (ChatOk.channelAtAnswer o.g (R.topAt ht).2 R.L.hreal (fun i hc => R.L.curMade i hc) mp) ?_ ?_
  case refine_2 =>
    intro i hi hs
    have hm : i ∈ (chTopClear mp (channelResetHoles h) true top).stored ∧
        ((channelResetStoreAll mp h (.atAnswer top)).unverified = h.unverified) := by
      rw [channelResetStoreAll_atAnswer] at hi ⊢
      by_cases hc : ((channelResetTop mp (channelResetHoles h) top).stored.all fun x => decide (x ≤ top)) = true
      · rw [if_pos hc] at hi ⊢; exact ⟨hi, (chTop_facts mp h true top).2.1⟩
      · rw [if_neg hc] at hi ⊢; exact ⟨hi, (chTop_facts mp h true top).2.1⟩
    rw [hm.2]
    rcases chTop_mem hm.1 with hi | rfl
    · exact o.marked i hi hs
    · exact .inl (R.E.cur_now R.L₀ R.L (R.topAt ht).1 hs)
  intro hs
  refine o.root ?_
  rw [channelResetStoreAll_atAnswer] at hs
  split at hs
  · simpa [chTop_synced] using hs
  · rw [chTop_synced] at hs; exact hs

theorem chanOk_ahead {c₀ c : ChannelState} {more : List LogEntry} (R : RowOk c₀ c more) {top : Nat}
    (ht : c₀.messages.getLast?.map (·.id) = some top) {P : Nat} {h : HStore} (o : ChanOk c P h) :
    ChanOk c c₀.pts (channelResetWrite mp h (.ahead top) false).raised := by
  refine chanOk_resetWrite (chatOk_channelAhead mp o.g.known (R.topAt ht).2 R.L.hreal (fun i hc => R.L.curMade i hc)
    fun _ hk => hk.2) ?_ ?_
  · rw [channelResetStoreAll_ahead]; intro hs; cases hs
  · intro i hi _; rw [channelResetStoreAll_ahead] at hi ⊢; exact marked_all hi

theorem chanOk_fresh {c₀ c : ChannelState} {more : List LogEntry} (R : RowOk c₀ c more) {top : Nat}
    (ht : c₀.messages.getLast?.map (·.id) = some top) {h : HStore} (hne : h.stored = []) :
    ChanOk c c₀.pts (channelResetWrite mp h (.fresh top) false).raised := by
  refine chanOk_resetWrite (chatOk_channelFresh mp hne (R.topAt ht).2 R.L.hreal (fun i hc => R.L.curMade i hc)
    fun _ hk => hk.2) ?_ ?_
  · rw [channelResetStoreAll_fresh]; intro hs; cases hs
  · intro i hi hs
    rw [channelResetStoreAll_fresh] at hi
    rcases chTop_mem hi with hi | rfl
    · rw [hne] at hi; cases hi
    · exact .inl (R.E.cur_now R.L₀ R.L (R.topAt ht).1 hs)

theorem setChannelState_lookup (r : RStore) (ch : Nat) (st : Channels.ChannelState) (q : Nat) :
    (r.setChannelState ch st).channelStates.lookup q = if q = ch then some st else r.channelStates.lookup q :=
  lookup_cons_filter r.channelStates ch st q

/-- One dialog of the reset's answer. -/
theorem chanG_resetOne {s : Server} (S : ChanServer s) {r : RStore} (g : ChanG s r) {cs : ChannelStore} (hk : CKS r cs)
    {d : Nat × Nat × ResetTop} (hd : DialogOk s d) : ChanG s (r.resetChannelOf cs s d) := by
  obtain ⟨ch, pts, t⟩ := d
  have hlk := hk.2 ch
  have ka := fun (x : RStore) q => keepAbove_channel x cs ch t.top q
  have kas : ∀ x : RStore, (x.keepAbove cs ch t.top).channelStates = x.channelStates := fun x => by
    unfold RStore.keepAbove; exact (keepAll_states ch _ x).1
  have pts' := fun (x : RStore) => (putTopDate_parts x ch t.top t.message).1
  have rhs : ∀ how, (r.resetHistory ch how).channelStates = r.channelStates := fun _ => rfl
  -- the two shapes of a row: the state kept, or set
  have keep : ∀ r' : RStore, (∀ q, q ≠ ch → r'.channel q = r.channel q) → r'.channelStates = r.channelStates →
      (∀ c ∈ s.channels, c.id = ch → ChanOk c (storedPts r ch) (r'.channel ch).history) →
      (r.channelStates.lookup ch ≠ none) → ChanG s r' := by
    intro r' h1 h2 h3 h4
    refine g.write ch h1 (fun q _ => by rw [h2]) fun c hc hid => ⟨?_, fun h => ?_⟩
    · have := h3 c hc hid; unfold storedPts at this ⊢; rw [h2]; exact this
    · rw [h2] at h; exact absurd h h4
  have set : ∀ (r' : RStore) st, (∀ q, q ≠ ch → r'.channel q = r.channel q) → r'.channelStates = r.channelStates →
      (∀ c ∈ s.channels, c.id = ch → ChanOk c st.pts (r'.channel ch).history) → ChanG s (r'.setChannelState ch st) := by
    intro r' st h1 h2 h3
    have hl : (r'.setChannelState ch st).channelStates.lookup ch = some st := by
      rw [setChannelState_lookup, ite_eq_left rfl]
    refine g.write ch h1 (fun q hq => by rw [setChannelState_lookup, ite_eq_right hq, h2]) fun c hc hid => ⟨?_, fun h => ?_⟩
    · unfold storedPts; rw [hl]; exact h3 c hc hid
    · rw [hl] at h; cases h
  have row : ∀ c ∈ s.channels, c.id = ch → ∃ c₀ more, RowOk c₀ c more ∧ pts = c₀.pts ∧
      t.top = c₀.messages.getLast?.map (·.id) := by
    intro c hc hid
    obtain ⟨c₀, ⟨gc₀, _, more, hmore⟩, h1, h2, _⟩ := hd c hc hid
    exact ⟨c₀, more, ⟨earlier_channel gc₀ (S.good.each c hc) hmore, chanLog_earlier gc₀ hmore (S.ordered c hc) (S.fits c hc),
      S.log hc, gc₀⟩, h1, h2⟩
  have old : ∀ c ∈ s.channels, c.id = ch → ChanOk c (storedPts r ch) (r.channel ch).history := fun c hc hid => by
    subst hid; exact (g c hc).1
  have unl : ChanG s (r.resetHistory ch .unlisted) := by
    refine g.write ch (fun q hq => resetHistory_other r ch _ hq) (fun _ _ => rfl) fun c hc hid => ⟨?_, fun h => ?_⟩
    · rw [resetHistory_history]; exact chanOk_unlisted (S.log hc) (old c hc hid)
    · rw [resetHistory_history, raised_stored, (channelResetWrite_mainEq _ _ _ _).stored, channelResetStoreAll_unlisted,
        (channelResetHoles_facts _).1]
      subst hid; exact (g c hc).2 h
  unfold RStore.resetChannelOf
  dsimp only
  rcases Classical.em (t.listed = true) with hl | hl
  case inr => rw [ite_eq_right hl]; exact unl
  rw [ite_eq_left hl]
  cases hst : cs.state ch with
  | some current =>
    rw [hst] at hlk
    have hsp : storedPts r ch = current.pts := by unfold storedPts; rw [hlk]; rfl
    have hne : r.channelStates.lookup ch ≠ none := by rw [hlk]; exact Option.some_ne_none _
    rw [hsp] at keep old
    dsimp only
    by_cases hp : pts < current.pts
    · rw [ite_eq_left hp]
      by_cases htc : t.top.any (s.touchedBetween ch pts current.pts ·) = true
      · rw [ite_eq_left htc]; exact unl
      · rw [ite_eq_right htc]
        refine keep _ (fun q hq => by rw [putTopDate_other _ _ _ _ hq, resetHistory_other _ _ _ hq]) (by rw [pts', rhs])
          (fun c hc hid => ?_) hne
        rw [putTopDate_history, resetHistory_history]
        obtain ⟨c₀, more, R, rfl, htop⟩ := row c hc hid
        cases ht : t.top with
        | none => exact chanOk_unlisted R.L (old c hc hid)
        | some top =>
          rw [ht] at htop htc
          refine chanOk_past R htop.symm (old c hc hid) (Nat.le_of_lt hp) fun e he h1 h2 => ?_
          have hch : s.channel? ch = some c := hid ▸ channel?_of_mem S.good hc
          simp only [Option.any_some, Server.touchedBetween, Server.channelLog, hch, Option.map_some, Option.getD_some,
            List.any_eq_true, not_exists, not_and] at htc
          have := htc e he
          simpa [h1, h2] using this
    · rw [ite_eq_right hp]
      have hoth : ∀ how q, q ≠ ch → (((r.resetHistory ch how).keepAbove cs ch t.top).putTopDate ch t.top t.message).channel q =
          r.channel q := fun how q hq => by rw [putTopDate_other _ _ _ _ hq, ka, resetHistory_other _ _ _ hq]
      by_cases he : (current.pts == pts) = true
      · rw [ite_eq_left he]
        have he' : current.pts = pts := by simpa using he
        refine keep _ (hoth _) (by rw [pts', kas, rhs]) (fun c hc hid => ?_) hne
        rw [putTopDate_history, ka, resetHistory_history]
        obtain ⟨c₀, more, R, hpe, htop⟩ := row c hc hid
        have o := old c hc hid
        rw [he', hpe] at o ⊢
        cases ht : t.top with
        | none => simp only [beq_self_eq_true, ↓reduceIte]; exact chanOk_unlisted R.L o
        | some top => rw [ht] at htop; simp only [beq_self_eq_true, ↓reduceIte]; exact chanOk_atAnswer R htop.symm o
      · rw [ite_eq_right he]
        refine set _ _ (hoth _) (by rw [pts', kas, rhs]) fun c hc hid => ?_
        rw [putTopDate_history, ka, resetHistory_history]
        obtain ⟨c₀, more, R, hpe, htop⟩ := row c hc hid
        have o := old c hc hid
        simp only [he, Bool.false_eq_true, ↓reduceIte]
        rw [hpe]
        cases ht : t.top with
        | none => rw [ht] at htop; exact chanOk_drop R htop.symm o
        | some top => rw [ht] at htop; exact chanOk_ahead R htop.symm o
  | none =>
    rw [hst] at hlk
    dsimp only
    refine set _ _ (fun q hq => by rw [putTopDate_other _ _ _ _ hq, ka, resetHistory_other _ _ _ hq]) (by rw [pts', kas, rhs])
      fun c hc hid => ?_
    rw [putTopDate_history, ka, resetHistory_history]
    obtain ⟨c₀, more, R, hpe, htop⟩ := row c hc hid
    rw [hpe]
    cases ht : t.top with
    | none => rw [ht] at htop; exact chanOk_drop R htop.symm (old c hc hid)
    | some top =>
      rw [ht] at htop
      refine chanOk_fresh R htop.symm ?_
      subst hid; exact (g c hc).2 hlk

/-- The account reset's channels. -/
theorem chanG_resetChannels {s : Server} (S : ChanServer s) : ∀ (ds : List (Nat × Nat × ResetTop)) {r : RStore}
    {cs : ChannelStore}, (∀ d ∈ ds, DialogOk s d) → CKS r cs → ChanG s r → ChanG s (r.resetChannels cs s ds)
  | [], _, _, _, _, g => g
  | d :: ds, _, _, hd, hk, g =>
    chanG_resetChannels S ds (fun x hx => hd x (List.mem_cons_of_mem _ hx)) (cks_resetOne hk s d).1
      (chanG_resetOne S g hk (hd d (List.mem_cons_self ..)))

/-! ### The server moves -/

theorem chanG_grow {s s' : Server} (S : ChanServer s) (S' : ChanServer s') (hgrow : ChanGrows s s') {r : RStore}
    (g : ChanG s r) (hle : ∀ c ∈ s.channels, storedPts r c.id ≤ c.pts) : ChanG s' r := by
  intro c' hc'
  obtain ⟨c, hc, hid, more, hmore⟩ := hgrow.1 c' hc'
  obtain ⟨o, hn⟩ := g c hc
  have E := earlier_channel (S.good.each c hc) (S'.good.each c' hc') hmore
  have hP := hle c hc
  rw [← hid]
  refine ⟨⟨o.g.extend (S.log hc) (S'.log hc') E hP fun _ h => h, fun hs i hc1 hm => ?_, fun i hi hs => ?_⟩, hn⟩
  case refine_2 =>
    have hs0 : StillAt c.log (storedPts r c.id) i := fun e he hp => hs e (by rw [hmore]; exact List.mem_append_left _ he) hp
    exact (o.marked i hi hs0).imp (fun hc0 => E.cur_now (S.log hc) (S'.log hc') hc0 (hs.mono hP)) id
  have hw := E.was (S.log hc) (S'.log hc') hc1 (hm.mono hP)
  refine o.root hs i hw ?_
  obtain ⟨e, he, hp, hcr⟩ := hm
  rw [hmore] at he
  rcases List.mem_append.mp he with he | he
  · exact ⟨e, he, hp, hcr⟩
  · have := E.lt e he; omega

end Proofs
