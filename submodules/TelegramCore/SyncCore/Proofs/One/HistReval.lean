import Proofs.One.HistTrip
import Proofs.History.Revalidation

/-!
The reset's holes filled (phase C4g): history's revalidation in the one world. `hs_runK` runs revalidation's liveness
(`history_revalidatedK_good`) from the live projection as the one world's `.hs` moves, as `hs_run` runs the fills'; so
`sw_revalidated_reachable_left` reaches, beside everything `sw_synced_reachable_left` gives, no validated view of a known
chat with an id left to revalidate.
-/

namespace Proofs

open Model SyncCore SyncCore.History

theorem HSame.revalidatedK {a b : HistoryWorld} (h : HSame a b) (ha : RevalidatedK a) : RevalidatedK b := by
  have hv : b.viewing = a.viewing := by rw [h.1]
  have hc : b.chats = a.chats := by rw [h.1]
  have hsp : b.spacesOf = a.spacesOf := by rw [h.1]; rfl
  refine ⟨by rw [h.syncedK]; exact ha.1, fun v hv' => ?_⟩
  rw [validatedViewsK_congr hv hc] at hv'
  rw [h.2, hsp]; exact ha.2 v hv'

/-- Revalidation's quiescent run from a ready one world's live projection, run by the one world's `.hs` moves. -/
theorem hs_runK : ∀ n, ∀ v : SyncWorld, heardLeft v = n → HsReady v →
    ∃ v', SQuiescentRun v v' ∧ HsMoved v v' ∧ RevalidatedK (projL v') :=
  hs_runP RevalidatedK (fun _ _ hs h => hs.revalidatedK h) (fun _ R => history_revalidatedK_good R.good R.core)

/-- Every domain and history synced and revalidated in the one world, a left channel's views excused (phase C4g): from
every reachable one world whose server's ids lie within the holes' range, quiescent moves reach one whose M3 world is
synced and terminal, nothing held or kept, every domain synced, no viewed space of a known chat with a hole and no
validated view of one with an id left to revalidate. -/
theorem sw_revalidated_reachable_left {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced ∧
      RevalidatedK (projLive w'.hist w'.rstore w'.main.server w'.main.chan.left) := by
  obtain ⟨W1, r1, hS, hC, hv, hk, ht, hd⟩ := sw_m3_domains_synced h
  obtain ⟨_, hf1⟩ := run_keeps r1
  have R : HsReady W1 := ⟨r1.reachable h, hf1 f, hS, hC, ht⟩
  obtain ⟨W2, r2, hm, hsyn⟩ := hs_runK _ W1 rfl R
  have e := hm.main
  refine ⟨W2, r1.trans r2, e ▸ hS, e ▸ hC, ?_, ?_, e ▸ ht, ?_, hsyn⟩
  · rw [hm]; exact hv
  · rw [hm]; exact hk
  · rw [hm]; exact hd

end Proofs

namespace Proofs

open Model SyncCore SyncCore.History

/-- At a reachable one world whose account and channels are synced, revalidated history is exact (phase C4g): every
viewed main history of a live chat stores exactly its server's ids, but its history-clear tops. The pieces: the stored
pts is the server's, so every server id was made by it (G's `made`: stored, no hole left) and no entry touches an id
above it (G's `ghost`: a stored id is the server's, a cleared top, or unverified, and revalidation left none). -/
theorem exact_of_revalidatedK {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) (hS : Synced w.main)
    (hC : ∀ c ∈ w.main.server.channels, ChannelSynced w.main c.id) (hR : RevalidatedK (projL w)) :
    HistoryExact.bK (projL w) = true := by
  obtain ⟨g, H, Rc, -⟩ := sw_oneInv_always h f
  have hv := sw_main_reachable h
  have Rf := sw_refines_always h
  have hu : UnvOk (projL w) := unvOk_good (sw_hGood_live h f hS hC)
  unfold HistoryExact.bK
  rw [List.all_eq_true]
  rintro ⟨k, sp⟩ hview
  show (sp != Space.main || _) = true
  by_cases hsp : sp ≠ Space.main
  · simp [hsp]
  have hsp : sp = Space.main := Decidable.of_not_not hsp
  subst hsp
  simp only [bne_self_eq_false, Bool.false_or]
  cases hck : (projL w).chat? k
  · rfl
  rename_i ch
  obtain ⟨c, hc, hl, rfl⟩ := projLive_known (o := w.hist) (r := w.rstore) (server := w.main.server)
    (left := w.main.chan.left) (k := k) (by unfold projL at hck; rw [hck]; rfl)
  have hch : ch = c.chat := by
    have := projLive_chat? (o := w.hist) hc hl; unfold projL at hck; rw [hck] at this; exact Option.some.inj this
  subst hch
  obtain ⟨log, cur, mine, cl, P, conf, X, hb, hcl, -⟩ := chatTerm hv f g H Rf hS hC hc hl
  have hst : (projL w).store c.chat.peer = c.history := by
    unfold projL; rw [projLive_store]; exact project_store hc
  have known : (projL w).chat? c.chat.peer = some c.chat := by unfold projL at hck ⊢; exact hck
  -- no hole: history is synced
  have hholes : c.history.holes = [] := by
    have := List.all_eq_true.mp hR.1 (c.chat.peer, Space.main) hview
    simp only [known, Option.isNone_some, Bool.false_or, List.isEmpty_iff] at this
    rw [hst] at this; simpa [HStore.holesIn] using this
  have nohole : ∀ i, ¬ c.history.hole i := fun i ⟨x, hx, _⟩ => by rw [hholes] at hx; cases hx
  have made : ∀ i, Made log i → MadeBy log P i := fun i ⟨e, he, hcr⟩ => ⟨e, he, hb e he, hcr⟩
  have still : ∀ i, StillAt log P i := fun i e he hlt => absurd (hb e he) (Nat.not_le.mpr hlt)
  have real : ∀ i ∈ c.history.stored, 1 ≤ i ∧ i ≤ topId := fun i hi => X.L.real i (X.g.known i hi).2
  -- nothing unverified: revalidation left none of the stored ones, and every unverified id is stored
  have hunv : c.history.unverified = [] := by
    refine List.eq_nil_iff_forall_not_mem.mpr fun i hi => ?_
    have hs : i ∈ c.history.stored := by have := hu c.chat.peer i (by rw [hst]; exact hi); rwa [hst] at this
    have hval := hR.2 (c.chat.peer, Space.main) (mem_validatedViewsK.mpr ⟨hview, rfl, by rw [known]; rfl⟩)
    rw [hst] at hval
    have hin : i ∈ c.history.toValidateIn (projL w).spacesOf Space.main := by
      simp only [HStore.toValidateIn, List.mem_filter, Bool.and_eq_true, List.contains_iff_mem, decide_eq_true_eq,
        Bool.not_eq_true']
      refine ⟨hs, ⟨⟨⟨⟨hi, ?_⟩, ?_⟩, by have := (real i hs).1; omega⟩, (real i hs).2⟩⟩
      · simp [HistoryWorld.spacesOf, MsgSpaces.spaces]
      · simp [HStore.inHoleIn, HStore.holesIn, hholes]
    rw [hval] at hin; cases hin
  simp only [hst, hholes, hunv, List.isEmpty_nil, Bool.true_and, Bool.and_eq_true, List.all_eq_true,
    List.contains_iff_mem, Bool.or_eq_true, decide_eq_true_eq]
  refine ⟨fun i hi => ?_, fun i hi => ?_⟩
  · have hcur := (X.srv i).mp hi
    rcases X.g.made i hcur (made i (X.L.curMade i hcur).2) with hs | hh
    · exact hs
    · exact absurd hh (nohole i)
  · rcases X.g.ghost i hi (still i) with hu' | hcur | hcl' | hh
    · rw [hunv] at hu'; cases hu'
    · exact .inl ((X.srv i).mpr hcur)
    · by_cases hsrv : i ∈ c.chat.server
      · exact .inl hsrv
      · right
        have hmd := (X.g.known i hi).2
        exact project_cleared_of (o := w.hist) hc (hcl i hcl') (by have := (real i hi).1; omega) (real i hi).2
          (by rw [X.next]; exact lt_nextIdOf hmd) hsrv
    · exact absurd hh (nohole i)

/-- The reset's holes filled (phase C4g), a left channel's views excused: from every reachable one world whose server's
ids lie within the holes' range, quiescent moves reach one whose M3 world is synced and terminal, nothing held or kept,
every domain synced, no viewed space of history's live projection with a hole, and every viewed main history of a live
chat storing exactly its server's ids (but its history-clear tops): no hole, nothing unverified, nothing missing. A chat
nobody views keeps what a reset left it, as Postbox does; the theorem holds for every set of views. -/
theorem sw_exact_reachable_left {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced ∧
      HistorySynced.bK (projLive w'.hist w'.rstore w'.main.server w'.main.chan.left) = true ∧
      HistoryExact.bK (projLive w'.hist w'.rstore w'.main.server w'.main.chan.left) = true := by
  obtain ⟨w', r, hS, hC, hv, hk, ht, hd, hR⟩ := sw_revalidated_reachable_left h f
  exact ⟨w', r, hS, hC, hv, hk, ht, hd, hR.1,
    exact_of_revalidatedK (r.reachable h) ((run_keeps r).2 f) hS hC hR⟩

/-- The reset's holes filled (phase C4g): from every reachable one world with no channel left whose server's ids lie
within the holes' range, quiescent moves reach one where, beside `sw_synced_reachable`'s conclusion, every viewed main
history stores exactly its server's ids (but its history-clear tops). -/
theorem sw_exact_reachable {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) (hl : w.main.chan.left = []) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced ∧
      HistorySynced.b ((w'.hist.at w'.rstore).project (oneChats w'.rstore w'.main.server)) = true ∧
      HistoryExact.bK ((w'.hist.at w'.rstore).project (oneChats w'.rstore w'.main.server)) = true := by
  obtain ⟨w', r, hS, hC, hv, hk, ht, hd, hsyn, hex⟩ := sw_exact_reachable_left h f
  have hl' : w'.main.chan.left = [] := (run_keeps r).1.trans hl
  rw [hl', projLive_nil] at hsyn hex
  obtain ⟨-, -, -, M⟩ := sw_oneInv_always (r.reachable h) ((run_keeps r).2 f)
  refine ⟨w', r, hS, hC, hv, hk, ht, hd, synced_of_bK (fun x hx => ?_) hsyn, hex⟩
  obtain ⟨⟨c, hc, he⟩, -⟩ := M.view x hx
  rw [← he, project_chat? hc]; rfl

end Proofs
