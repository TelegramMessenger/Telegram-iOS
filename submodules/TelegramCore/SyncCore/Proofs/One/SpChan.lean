import Proofs.One.SpAccount

/-!
P outside the main history of every channel (phase C4k), kept by the channel machine's commits: `ChanSp`, each
channel's `SpOk` over its server ids. A push and a difference are `Writes`, kept by `SpOk.writes` with `ChanOk` before
and after; a too-long answer is `POther.tooLongOver`, R1 read off `ChanOk` after it.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- A channel's server ids. -/
def chanIds (c : ChannelState) : List Nat := c.messages.map (·.id)

theorem chanCur_iff (c : ChannelState) (i : Nat) : ChanCur c i ↔ i ∈ chanIds c := by
  simp only [ChanCur, chanIds, List.mem_map]

/-- Every channel's P outside the main history. -/
def ChanSp (s : Server) (r : RStore) : Prop := ∀ c ∈ s.channels, SpOk r.spacesOf (chanIds c) (r.channel c.id).history

variable {m : Nat → List Space} {S : List Nat} {h : HStore}

/-- Postbox's derived anchor raised: P and the marks stay, given R1 after it. -/
theorem SpOk.raised (sp : SpOk m S h) (hpos : ∀ i ∈ S, 0 < i)
    (hr1 : ∀ i ∈ S, i ≤ h.raised.anchor → i ∈ h.raised.stored ∨ h.raised.hole i) : SpOk m S h.raised :=
  ⟨POther.keep sp.p hpos (fun _ h' => h') (fun _ _ h' => h') (fun _ h' => h') rfl rfl rfl hr1,
    MarkOk.step sp.marks (by simp) (fun i _ h' => by rw [raised_stored]; exact h') (fun i h' => Or.inl h')⟩

theorem chanLog_pos {c : ChannelState} (L : ChanLog c) : ∀ i ∈ chanIds c, 0 < i ∧ i ≤ topId := fun i hi => by
  have := L.real i (L.curMade i ((chanCur_iff c i).mpr hi)).2; omega

/-- R1 of a channel's history, from `ChanOk`. -/
theorem ChanOk.r1 {c : ChannelState} {P : Nat} {t : HStore} (o : ChanOk c P t) (L : ChanLog c) :
    ∀ i ∈ chanIds c, i ≤ t.anchor → i ∈ t.stored ∨ t.hole i := fun i hi hle =>
  o.g.r1 ((chanCur_iff c i).mpr hi) (chanLog_pos L i hi).1 hle

/-- A pushed prefix's entries, applied one after another: `ChanOk` and P together. -/
theorem chanSp_sequenced {c : ChannelState} (gc : GoodChan c) (L : ChanLog c) {ch : Nat} {r : RStore} :
    ∀ (l : List (UpdateRecord Unit)), (∀ u ∈ l, ∃ e ∈ c.log, u = e.update) → ∀ sq : Channels.Sequenced Unit,
      ChanOk c sq.pts ((sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history →
      SpOk r.spacesOf (chanIds c)
        ((sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history →
      SpOk r.spacesOf (chanIds c)
        (((l.foldl Channels.Sequenced.add sq).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel
          ch).history
  | [], _, _, _, sp => sp
  | u :: rest, hl, sq, o, sp => by
    simp only [List.foldl_cons]
    obtain ⟨e, he, rfl⟩ := hl u (List.mem_cons_self ..)
    have step : ChanOk c (sq.add e.update).pts
          (((sq.add e.update).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history ∧
        SpOk r.spacesOf (chanIds c)
          (((sq.add e.update).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history := by
      unfold Channels.Sequenced.add
      simp only [LogEntry.update]
      match hcl : classify sq.pts sq.afterHole ⟨e.pts, e.ptsCount⟩ with
      | .alreadyApplied => exact ⟨o, sp⟩
      | .apply =>
        simp only [Array.toList_push, List.foldl_append, List.foldl_cons, List.foldl_nil]
        have hP := classify_apply_spec hcl
        have hsp : (sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).spaces = r.spaces :=
          foldl_spaces _ (fun b u => applyChannelUpdate_spaces b ch u) _ r
        generalize sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r = r0 at o sp hsp
        have o' := chanOk_entry gc L o he hP
        have W := chan_entry_writes gc L ch r0 he hP
        rw [RStore.spacesOf_congr hsp] at W
        exact ⟨o', sp.writes r.spacesShape (chanCur_iff c) L o.g o'.g W⟩
      | .gap => exact ⟨o, sp⟩
    exact chanSp_sequenced gc L rest (fun v hv => hl v (List.mem_cons_of_mem _ hv)) _ step.1 step.2

/-- A pushed plan's records, sequenced and applied: P. -/
theorem chanSp_push {c : ChannelState} (gc : GoodChan c) (L : ChanLog c) {ch P : Nat} {r : RStore}
    (o : ChanOk c P (r.channel ch).history) (sp : SpOk r.spacesOf (chanIds c) (r.channel ch).history)
    {recs : Array (UpdateRecord Unit)} (hrecs : ∀ u ∈ recs, ∃ e ∈ c.log, u = e.update) :
    SpOk r.spacesOf (chanIds c)
      (((Channels.sequenceRecords P recs).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel
        ch).history := by
  have hnone : recs.filter (·.span.isNone) = #[] := by
    apply Array.filter_eq_empty_iff.mpr
    intro u hu
    obtain ⟨e, _, rfl⟩ := hrecs u hu
    simp [LogEntry.update]
  unfold Channels.sequenceRecords
  rw [hnone]
  refine chanSp_sequenced gc L _ (fun u hu => ?_) _ o sp
  exact hrecs u (Array.mem_toList_iff.mp (List.mem_filter.mp (List.mem_mergeSort.mp hu)).1)

/-- A channel plan's commit, its guard holding. -/
theorem chanSp_commit {s : Server} (S : ChanServer s) {r : RStore} (g : ChanG s r) (sp : ChanSp s r) (cs : ChannelStore)
    {p : Channels.WritePlan Unit} (hp : ChPlanOk s p) (hguard : r.channelStates.lookup p.channel.id = p.guard) :
    ChanSp s (r.commitChannel cs p) := by
  intro c hc
  rw [RStore.spacesOf_congr (commitChannel_spaces r cs p)]
  by_cases hn : c.id ≠ p.channel.id
  · rw [commitChannel_channel, channelUpdates_other _ hn, channelContent_other r cs p hn]; exact sp c hc
  have hid : c.id = p.channel.id := Decidable.of_not_not hn
  rw [hid, commitChannel_channel]
  have spc := sp c hc
  rw [hid] at spc
  have o := (g c hc).1
  rw [hid] at o
  have hP₀ : storedPts r p.channel.id = (p.guard.map (·.pts)).getD 1 := by unfold storedPts; rw [hguard]
  rw [hP₀] at o
  have gc := S.good.each c hc
  have L := S.log hc
  have hpos : ∀ i ∈ chanIds c, 0 < i := fun i hi => (chanLog_pos L i hi).1
  have hcont := channelContent_history r cs p
  have hcsp : (r.channelContent cs p).spaces = r.spaces := channelContent_spaces r cs p
  rcases hp c hc hid with ⟨hh, hm, g', recs, hgd, hrecs, hu, hpts⟩ | ⟨hh, c₀, k, hE, hlt, hdiff⟩ |
      ⟨hu, c₀, top, hE, hh, hhole⟩
  · rw [hh, hm] at hcont
    rw [hgd] at o
    rw [hu]
    have hX : ((r.channelContent cs p).channel p.channel.id).history = (r.channel p.channel.id).history.raised := by
      rw [hcont]; rfl
    have oR : ChanOk c g'.pts ((r.channelContent cs p).channel p.channel.id).history := by
      rw [hX]; exact ChanOk.raised o
    have sR : SpOk (r.channelContent cs p).spacesOf (chanIds c) ((r.channelContent cs p).channel p.channel.id).history := by
      rw [RStore.spacesOf_congr hcsp, hX]
      exact spc.raised hpos (by rw [← hX]; exact oR.r1 L)
    have := chanSp_push gc L oR sR hrecs
    rwa [RStore.spacesOf_congr hcsp] at this
  · obtain ⟨gc₀, _, more, hmore⟩ := hE
    rw [hh] at hcont
    simp only [] at hcont
    have D := dropped_channelUpdates p.channel.id p.updates.toList (r.channelContent cs p)
    rw [hcont] at D
    rcases hdiff with ⟨hlt0, hpts', hmsgs, hupd⟩ | ⟨hle0, hpts0, hm0, hu0⟩
    · have L₀ := chanLog_earlier gc₀ hmore (S.ordered c hc) (S.fits c hc)
      have o' := chanOk_difference gc₀ gc hmore L₀ L o hlt0 hpts' hmsgs hupd D
      have W := chan_difference_writes (mp := r.spacesOf) gc₀ gc hmore L₀ L hlt0 hpts' hmsgs hupd D
      exact spc.writes r.spacesShape (chanCur_iff c) L o.g o'.g W
    · rw [hu0]
      show SpOk r.spacesOf (chanIds c) ((r.channelContent cs p).channel p.channel.id).history
      have oR := ChanOk.raised o
      rw [hcont, hm0]
      exact spc.raised hpos (oR.r1 L)
  · obtain ⟨gc₀, _, more, hmore⟩ := hE
    rw [hh] at hcont
    simp only [] at hcont
    rw [hu]
    show SpOk r.spacesOf (chanIds c) ((r.channelContent cs p).channel p.channel.id).history
    rw [hcont, tooLongStoreAll_n_eq _ _ _ _ (idsOnce_length_le _)]
    have o' := chanOk_hole (mp := r.spacesOf) gc₀ gc hmore (chanLog_earlier gc₀ hmore (S.ordered c hc) (S.fits c hc)) L o
      hhole fun _ => mem_idsOnce
    have hreal := chanLog_pos L
    refine ⟨POther.tooLongOver r.spacesShape spc.p hpos (fun i hi => (hreal i hi).2) (Nat.le_refl _) (o'.r1 L), ?_⟩
    refine MarkOk.step spc.marks (by rw [raised_marks, tooLongStoreAll_marks_n]) (fun i _ h' => ?_) (fun i h' => Or.inl h')
    rw [raised_stored]
    exact tooLongStoreAll_stored_mem (Nat.le_refl _) (.inl h')


/-! ### The account reset's channels -/

theorem channelResetStoreAll_keepStored (m : Nat → List Space) (s : HStore) (how : ChannelResetHow) {i : Nat}
    (hi : i ∈ s.stored) : i ∈ (channelResetStoreAll m s how).stored := by
  cases how with
  | unlisted => rw [channelResetStoreAll_unlisted, (channelResetHoles_facts s).1]; exact hi
  | past top => rw [channelResetStoreAll_past]; exact ((chTop_facts m s _ top).1 i).mpr (.inl hi)
  | atAnswer top =>
    rw [channelResetStoreAll_atAnswer]
    split
    · exact ((chTop_facts m s true top).1 i).mpr (.inl hi)
    · exact ((chTop_facts m s true top).1 i).mpr (.inl hi)
  | ahead top => rw [channelResetStoreAll_ahead]; exact ((chTop_facts m s true top).1 i).mpr (.inl hi)
  | fresh top => rw [channelResetStoreAll_fresh]; exact ((chTop_facts m s true top).1 i).mpr (.inl hi)
  | dropAnchor => rw [channelResetStoreAll_dropAnchor]; show i ∈ (channelResetHoles s).stored
                  rw [(channelResetHoles_facts s).1]; exact hi

/-- A channel's account reset, whichever way it meets it: P and the marks stay, given R1 after it. -/
theorem SpOk.channelReset (sp : SpOk m S h) (hshape : SpacesShape m) (hpos : ∀ i ∈ S, 0 < i)
    (htop : ∀ i ∈ S, i ≤ topId) (how : ChannelResetHow)
    (hr1 : ∀ i ∈ S, i ≤ (channelResetWrite m h how false).raised.anchor →
      i ∈ (channelResetWrite m h how false).raised.stored ∨ (channelResetWrite m h how false).raised.hole i) :
    SpOk m S (channelResetWrite m h how false).raised := by
  have hX : channelResetWrite m h how false = channelResetStoreAll m h how := by unfold channelResetWrite; rfl
  rw [hX] at hr1 ⊢
  refine ⟨POther.raisedOf hpos hr1 (channelReset_parts hshape sp.p hpos htop how), ?_⟩
  refine MarkOk.step sp.marks (by simp) (fun i _ h' => ?_) (fun i h' => Or.inl h')
  rw [raised_stored]; exact channelResetStoreAll_keepStored m h how h'

/-- One row of the account reset's channels: the channel's history is the reset's write of it, whichever way it meets
it, and no other channel's changes. -/
theorem resetChannelOf_history (r : RStore) (cs : ChannelStore) (s : Server) (d : Nat × Nat × ResetTop) :
    (∀ q, q ≠ d.1 → (r.resetChannelOf cs s d).channel q = r.channel q) ∧
    ∃ how, ((r.resetChannelOf cs s d).channel d.1).history =
      (channelResetWrite r.spacesOf (r.channel d.1).history how false).raised := by
  obtain ⟨ch, pts, t⟩ := d
  have top : ∀ how, (∀ q, q ≠ ch → (((r.resetHistory ch how).keepAbove cs ch t.top).putTopDate ch t.top t.message).channel q =
      r.channel q) ∧ ((((r.resetHistory ch how).keepAbove cs ch t.top).putTopDate ch t.top t.message).channel ch).history =
      (channelResetWrite r.spacesOf (r.channel ch).history how false).raised := fun how =>
    ⟨fun q hq => by rw [putTopDate_other _ _ _ _ hq, keepAbove_channel, resetHistory_other _ _ _ hq],
      by rw [putTopDate_history, keepAbove_channel, resetHistory_history]⟩
  have top' : ∀ how, (∀ q, q ≠ ch → ((r.resetHistory ch how).putTopDate ch t.top t.message).channel q = r.channel q) ∧
      (((r.resetHistory ch how).putTopDate ch t.top t.message).channel ch).history =
      (channelResetWrite r.spacesOf (r.channel ch).history how false).raised := fun how =>
    ⟨fun q hq => by rw [putTopDate_other _ _ _ _ hq, resetHistory_other _ _ _ hq],
      by rw [putTopDate_history, resetHistory_history]⟩
  have bare : ∀ how, (∀ q, q ≠ ch → (r.resetHistory ch how).channel q = r.channel q) ∧
      ((r.resetHistory ch how).channel ch).history = (channelResetWrite r.spacesOf (r.channel ch).history how false).raised :=
    fun how => ⟨fun q hq => resetHistory_other _ _ _ hq, resetHistory_history _ _ _⟩
  unfold RStore.resetChannelOf
  dsimp only
  split
  · split
    · split
      · split
        · exact ⟨(bare _).1, _, (bare _).2⟩
        · exact ⟨(top' _).1, _, (top' _).2⟩
      · split
        · exact ⟨(top _).1, _, (top _).2⟩
        · exact ⟨(top _).1, _, (top _).2⟩
    · exact ⟨(top _).1, _, (top _).2⟩
  · exact ⟨(bare _).1, _, (bare _).2⟩

/-- One row of the account reset's channels, `ChanG` after it. -/
theorem chanSp_resetOne {s : Server} (S : ChanServer s) {r : RStore} {cs : ChannelStore} {d : Nat × Nat × ResetTop}
    (g' : ChanG s (r.resetChannelOf cs s d)) (sp : ChanSp s r) : ChanSp s (r.resetChannelOf cs s d) := by
  intro c hc
  rw [RStore.spacesOf_congr (resetChannelOf_spaces r cs s d)]
  obtain ⟨hoth, how, hh⟩ := resetChannelOf_history r cs s d
  by_cases hid : c.id = d.1
  · have L := S.log hc
    have o := (g' c hc).1
    rw [hid, hh] at o ⊢
    have spc := sp c hc
    rw [hid] at spc
    exact spc.channelReset r.spacesShape (fun i hi => (chanLog_pos L i hi).1) (fun i hi => (chanLog_pos L i hi).2) how
      (o.r1 L)
  · rw [hoth _ hid]; exact sp c hc

/-- The account reset's channels. -/
theorem chanSp_resetChannels {s : Server} (S : ChanServer s) : ∀ (ds : List (Nat × Nat × ResetTop)) {r : RStore}
    {cs : ChannelStore}, (∀ d ∈ ds, DialogOk s d) → CKS r cs → ChanG s r → ChanSp s r → ChanSp s (r.resetChannels cs s ds)
  | [], _, _, _, _, _, sp => sp
  | d :: ds, _, _, hd, hk, g, sp =>
    chanSp_resetChannels S ds (fun x hx => hd x (List.mem_cons_of_mem _ hx)) (cks_resetOne hk s d).1
      (chanG_resetOne S g hk (hd d (List.mem_cons_self ..)))
      (chanSp_resetOne S (chanG_resetOne S g hk (hd d (List.mem_cons_self ..))) sp)

end Proofs
