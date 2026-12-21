import Proofs.One.PageRecord
import Proofs.One.ChatChannel

/-!
The channels' commits and their page records (phase C4b.3b-2): a push or a difference is the channel's `Moves`; a too-long
answer and a reset are gaps, which owe a channel's records only what `ChanOk.root` says already.
-/

namespace Proofs

open Model SyncCore

variable {sm : Nat → List Space}
open SyncCore.History (topId listMin listMax)

/-- The records of a channel's chat meet a write of it from pts `P` to `Q`, the ids `D` heard. -/
abbrev ChanMoves (c : ChannelState) (P Q : Nat) (h t : HStore) (D : List Nat) : Prop :=
  Moves c.log (ChanCur c) (fun _ => True) (fun _ => False) (fun _ => False) (· ∈ D) P Q h t ∧
    Outs c.log (fun _ => True) P Q h t D

theorem chanMoves_raised {c : ChannelState} {P : Nat} {h : HStore} : ChanMoves c P P h h.raised [] :=
  ⟨⟨fun _ h => h.elim, fun _ _ _ hn hs => absurd hs hn, fun i hi hg => by
      rw [raised_stored] at hi; unfold Ghost at hg ⊢; rw [raised_unverified] at hg; exact ⟨hi, hg⟩,
    fun _ _ _ hi => by rw [raised_stored]; exact hi.2, fun _ _ hm hn => absurd hm hn, raised_synced_none⟩, Outs.raised⟩

theorem chanMoves_sequenced {c : ChannelState} (gc : GoodChan c) (L : ChanLog c) {ch P : Nat} {r : RStore} {h : HStore} :
    ∀ (l : List (UpdateRecord Unit)), (∀ u ∈ l, ∃ e ∈ c.log, u = e.update) → ∀ sq : Channels.Sequenced Unit,
      ChanOk c sq.pts ((sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history →
      ChanMoves c P sq.pts h ((sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history
        (sq.kept.toList.flatMap delIds) →
      ChanMoves c P (l.foldl Channels.Sequenced.add sq).pts h
        (((l.foldl Channels.Sequenced.add sq).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel
          ch).history ((l.foldl Channels.Sequenced.add sq).kept.toList.flatMap delIds)
  | [], _, _, _, m => m
  | u :: rest, hl, sq, o, m => by
    simp only [List.foldl_cons]
    obtain ⟨e, he, rfl⟩ := hl u (List.mem_cons_self ..)
    have both : ChanOk c (sq.add e.update).pts
          (((sq.add e.update).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history ∧
        ChanMoves c P (sq.add e.update).pts h
          (((sq.add e.update).kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r).channel ch).history
          ((sq.add e.update).kept.toList.flatMap delIds) := by
      unfold Channels.Sequenced.add
      simp only [LogEntry.update]
      match hcl : classify sq.pts sq.afterHole ⟨e.pts, e.ptsCount⟩ with
      | .alreadyApplied => exact ⟨o, m⟩
      | .apply =>
        simp only [Array.toList_push, List.foldl_append, List.foldl_cons, List.foldl_nil, List.flatMap_append,
          List.flatMap_cons, List.flatMap_nil, List.append_nil]
        have W := chan_entry_writes gc L ch (sq.kept.toList.foldl (fun (r : RStore) u => r.applyChannelUpdate ch u) r) he
          (classify_apply_spec hcl)
        have N := Moves.writes (cl := fun _ => False) (heard := (· ∈ sq.kept.toList.flatMap delIds))
          (heard' := (· ∈ sq.kept.toList.flatMap delIds ++ delIds e.update)) (fun i hi => o.g.known i hi) L W
          (fun i hi => List.mem_append_left _ hi) fun i hi => List.mem_append_right _ hi
        exact ⟨chanOk_entry gc L o he (classify_apply_spec hcl), m.1.trans N, Outs.trans L m.2 W.outs⟩
      | .gap => exact ⟨o, m⟩
    exact chanMoves_sequenced gc L rest (fun v hv => hl v (List.mem_cons_of_mem _ hv)) _ both.1 both.2

/-- A channel plan's commit that writes no hole, its guard holding (as `chanG_commit`). -/
theorem chanMoves_commit {s : Server} (S : ChanServer s) {r : RStore} (g : ChanG s r) (cs : ChannelStore)
    {p : Channels.WritePlan Unit} (hp : ChPlanOk s p) (hguard : r.channelStates.lookup p.channel.id = p.guard)
    (hno : p.hole = none) {c : ChannelState} (hc : c ∈ s.channels) (hid : c.id = p.channel.id) :
    ChanMoves c (storedPts r p.channel.id) p.state.pts (r.channel p.channel.id).history
      ((r.commitChannel cs p).channel p.channel.id).history (p.updates.toList.flatMap delIds) := by
  have o := (g c hc).1
  rw [hid] at o
  have hP₀ : storedPts r p.channel.id = (p.guard.map (·.pts)).getD 1 := by unfold storedPts; rw [hguard]
  rw [hP₀] at o ⊢
  rw [commitChannel_channel]
  have gc := S.good.each c hc
  have L := S.log hc
  have hcont := channelContent_history r cs p
  rcases hp c hc hid with ⟨hh, hm, g', recs, hgd, hrecs, hu, hpts⟩ | ⟨hh, c₀, k, hE, hlt, hdiff⟩ |
      ⟨hu, c₀, top, hE, hh, hhole⟩
  · rw [hh, hm] at hcont
    rw [hgd] at o ⊢
    rw [hu, hpts]
    have hnone : recs.filter (·.span.isNone) = #[] := by
      apply Array.filter_eq_empty_iff.mpr
      intro u hu
      obtain ⟨e, _, rfl⟩ := hrecs u hu
      simp [LogEntry.update]
    unfold Channels.sequenceRecords
    rw [hnone]
    refine chanMoves_sequenced gc L _ (fun u hu => hrecs u (Array.mem_toList_iff.mp (List.mem_filter.mp
      (List.mem_mergeSort.mp hu)).1)) _ ?_ ?_
    · show ChanOk c g'.pts ((r.channelContent cs p).channel p.channel.id).history
      rw [hcont]; exact ChanOk.raised o
    · show ChanMoves c g'.pts g'.pts _ ((r.channelContent cs p).channel p.channel.id).history _
      rw [hcont]; exact chanMoves_raised
  · obtain ⟨gc₀, _, more, hmore⟩ := hE
    rw [hh] at hcont
    simp only [] at hcont
    have D := dropped_channelUpdates p.channel.id p.updates.toList (r.channelContent cs p)
    rw [hcont] at D
    rcases hdiff with ⟨hlt0, hpts', hmsgs, hupd⟩ | ⟨hle0, hpts0, hm0, hu0⟩
    · have W := chan_difference_writes gc₀ gc hmore (chanLog_earlier gc₀ hmore (S.ordered c hc) (S.fits c hc)) L hlt0 hpts'
        hmsgs hupd D
      exact ⟨Moves.writes (fun i hi => o.g.known i hi) L W (fun _ h => h.elim) fun _ h => h, W.outs⟩
    · have h1 : 1 ≤ c₀.pts := (gc₀.chain : LogChain 1 c₀.log c₀.pts).bounds.1
      have hPe : (p.guard.map (·.pts)).getD 1 = p.state.pts := by
        cases hgd : p.guard with
        | none => rw [hgd] at hle0; change c₀.pts ≤ 1 at hle0; show 1 = p.state.pts; omega
        | some g' =>
          rw [hgd] at hlt hle0
          change g'.pts < p.state.pts at hlt
          change c₀.pts ≤ g'.pts at hle0
          omega
      rw [hPe, hu0]
      show ChanMoves c p.state.pts p.state.pts _ ((r.channelContent cs p).channel p.channel.id).history _
      rw [hcont, hm0]; exact chanMoves_raised
  · rw [hno] at hh; cases hh

/-- A gap over a channel whose write keeps `ChanOk`: without an anchor nothing of the server's was made by its pts. -/
theorem RecG.chanGap {c : ChannelState} {h t : HStore} {P Q n : Nat} {heard heard' : Nat → Prop} {a : PageRec}
    (r : RecG c.log (ChanCur c) (fun _ => True) (fun _ => False) heard P n false h sm a) (o : ChanOk c Q t) :
    RecG c.log (ChanCur c) (fun _ => True) (fun _ => False) heard' Q n false t sm { a with gaps := 0 } :=
  r.gap fun _ hs i hc _ hm => absurd hm (o.root hs i hc)

end Proofs
