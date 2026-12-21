import Proofs.One.SwRelease
import Proofs.One.Domains
import Proofs.ChatList.Liveness
import Proofs.TopicList.Liveness
import Proofs.ReadState.Liveness
import Proofs.Outbox.Liveness
import Proofs.Refs.Liveness
import Proofs.Refresh.Liveness
import Proofs.Counters.Liveness

/-!
The domains in the one world (phase C4c, Task 8). Each domain's liveness theorem runs over its own world, M3 and the
domain. From a terminal M3 world that run has no M3 move (a domain's M3 step is a `QuiescentStep`, and a terminal world
has none), so it is the domain's own moves, and each is the one world's move of the same choice, which changes nothing
but the domain (`sw_domain_eq`). The results stand together: no domain's move changes another's.
-/

namespace Proofs
open Model SyncCore

/-- From a terminal M3 world, a quiescent run of CWorld is the one world's quiescent run of its `cl` moves. -/
theorem sw_cl_lift {a b : CWorld} (r : CQuiescentRun a b) :
    ∀ W : SyncWorld, Terminal W.main → W.main.chan.watches = [] → W.cWorld = a →
      ∃ x, SQuiescentRun W { W with cl := x } ∧ ({ W with cl := x } : SyncWorld).cWorld = b := by
  induction r with
  | refl => intro W _ _ hw; exact ⟨W.cl, .refl _, hw⟩
  | step s _ ih =>
    intro W ht hw hc
    subst hc
    cases s with
    | main c hq hwatch hn =>
      exfalso
      obtain ⟨m1, hm1, -⟩ := Option.map_eq_some_iff.mp hn
      exact ht m1 (.next c hq hwatch hm1)
    | cl c hq hn =>
      obtain ⟨x1, hx1, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hnext : W.next (.cl c) = some { W with cl := x1 } := by
        simp only [SyncWorld.next]; rw [show W.cl = W.cWorld.cl from rfl, hx1]; rfl
      have st : SQuiescentStep W { W with cl := x1 } := .next (.cl c) hq (.inl hw) hnext
      obtain ⟨x, r', hb⟩ := ih { W with cl := x1 } ht hw rfl
      exact ⟨x, .step st r', hb⟩

/-- From a terminal M3 world, a quiescent run of TWorld is the one world's quiescent run of its `tl` moves. -/
theorem sw_tl_lift {a b : TWorld} (r : TQuiescentRun a b) :
    ∀ W : SyncWorld, Terminal W.main → W.main.chan.watches = [] → W.tWorld = a →
      ∃ x, SQuiescentRun W { W with tl := x } ∧ ({ W with tl := x } : SyncWorld).tWorld = b := by
  induction r with
  | refl => intro W _ _ hw; exact ⟨W.tl, .refl _, hw⟩
  | step s _ ih =>
    intro W ht hw hc
    subst hc
    cases s with
    | main c hq hwatch hn =>
      exfalso
      obtain ⟨m1, hm1, -⟩ := Option.map_eq_some_iff.mp hn
      exact ht m1 (.next c hq hwatch hm1)
    | tl c hq hn =>
      obtain ⟨x1, hx1, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hnext : W.next (.tl c) = some { W with tl := x1 } := by
        simp only [SyncWorld.next]; rw [show W.tl = W.tWorld.tl from rfl, hx1]; rfl
      have st : SQuiescentStep W { W with tl := x1 } := .next (.tl c) hq (.inl hw) hnext
      obtain ⟨x, r', hb⟩ := ih { W with tl := x1 } ht hw rfl
      exact ⟨x, .step st r', hb⟩

/-- From a terminal M3 world, a quiescent run of RWorld is the one world's quiescent run of its `rs` moves. -/
theorem sw_rs_lift {a b : RWorld} (r : RQuiescentRun a b) :
    ∀ W : SyncWorld, Terminal W.main → W.main.chan.watches = [] → W.rWorld = a →
      ∃ x, SQuiescentRun W { W with rs := x } ∧ ({ W with rs := x } : SyncWorld).rWorld = b := by
  induction r with
  | refl => intro W _ _ hw; exact ⟨W.rs, .refl _, hw⟩
  | step s _ ih =>
    intro W ht hw hc
    subst hc
    cases s with
    | main c hq hwatch hn =>
      exfalso
      obtain ⟨m1, hm1, -⟩ := Option.map_eq_some_iff.mp hn
      exact ht m1 (.next c hq hwatch hm1)
    | rs c hq hn =>
      obtain ⟨x1, hx1, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hnext : W.next (.rs c) = some { W with rs := x1 } := by
        simp only [SyncWorld.next]; rw [show W.rs = W.rWorld.rs from rfl, hx1]; rfl
      have st : SQuiescentStep W { W with rs := x1 } := .next (.rs c) hq (.inl hw) hnext
      obtain ⟨x, r', hb⟩ := ih { W with rs := x1 } ht hw rfl
      exact ⟨x, .step st r', hb⟩

/-- From a terminal M3 world, a quiescent run of OWorld is the one world's quiescent run of its `ob` moves. -/
theorem sw_ob_lift {a b : OWorld} (r : OQuiescentRun a b) :
    ∀ W : SyncWorld, Terminal W.main → W.main.chan.watches = [] → W.oWorld = a →
      ∃ x, SQuiescentRun W { W with ob := x } ∧ ({ W with ob := x } : SyncWorld).oWorld = b := by
  induction r with
  | refl => intro W _ _ hw; exact ⟨W.ob, .refl _, hw⟩
  | step s _ ih =>
    intro W ht hw hc
    subst hc
    cases s with
    | main c hq hwatch hn =>
      exfalso
      obtain ⟨m1, hm1, -⟩ := Option.map_eq_some_iff.mp hn
      exact ht m1 (.next c hq hwatch hm1)
    | ob c hq hn =>
      obtain ⟨x1, hx1, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hnext : W.next (.ob c) = some { W with ob := x1 } := by
        simp only [SyncWorld.next]; rw [show W.ob = W.oWorld.ob from rfl, hx1]; rfl
      have st : SQuiescentStep W { W with ob := x1 } := .next (.ob c) hq (.inl hw) hnext
      obtain ⟨x, r', hb⟩ := ih { W with ob := x1 } ht hw rfl
      exact ⟨x, .step st r', hb⟩

/-- From a terminal M3 world, a quiescent run of FWorld is the one world's quiescent run of its `rf` moves. -/
theorem sw_rf_lift {a b : FWorld} (r : FQuiescentRun a b) :
    ∀ W : SyncWorld, Terminal W.main → W.main.chan.watches = [] → W.fWorld = a →
      ∃ x, SQuiescentRun W { W with rf := x } ∧ ({ W with rf := x } : SyncWorld).fWorld = b := by
  induction r with
  | refl => intro W _ _ hw; exact ⟨W.rf, .refl _, hw⟩
  | step s _ ih =>
    intro W ht hw hc
    subst hc
    cases s with
    | main c hq hwatch hn =>
      exfalso
      obtain ⟨m1, hm1, -⟩ := Option.map_eq_some_iff.mp hn
      exact ht m1 (.next c hq hwatch hm1)
    | rf c hq hn =>
      obtain ⟨x1, hx1, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hnext : W.next (.rf c) = some { W with rf := x1 } := by
        simp only [SyncWorld.next]; rw [show W.rf = W.fWorld.rf from rfl, hx1]; rfl
      have st : SQuiescentStep W { W with rf := x1 } := .next (.rf c) hq (.inl hw) hnext
      obtain ⟨x, r', hb⟩ := ih { W with rf := x1 } ht hw rfl
      exact ⟨x, .step st r', hb⟩

/-- From a terminal M3 world, a quiescent run of RXWorld is the one world's quiescent run of its `rx` moves. -/
theorem sw_rx_lift {a b : RXWorld} (r : RXQuiescentRun a b) :
    ∀ W : SyncWorld, Terminal W.main → W.main.chan.watches = [] → W.rxWorld = a →
      ∃ x, SQuiescentRun W { W with rx := x } ∧ ({ W with rx := x } : SyncWorld).rxWorld = b := by
  induction r with
  | refl => intro W _ _ hw; exact ⟨W.rx, .refl _, hw⟩
  | step s _ ih =>
    intro W ht hw hc
    subst hc
    cases s with
    | main c hq hwatch hn =>
      exfalso
      obtain ⟨m1, hm1, -⟩ := Option.map_eq_some_iff.mp hn
      exact ht m1 (.next c hq hwatch hm1)
    | rx c hq hn =>
      obtain ⟨x1, hx1, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hnext : W.next (.rx c) = some { W with rx := x1 } := by
        simp only [SyncWorld.next]; rw [show W.rx = W.rxWorld.rx from rfl, hx1]; rfl
      have st : SQuiescentStep W { W with rx := x1 } := .next (.rx c) hq (.inl hw) hnext
      obtain ⟨x, r', hb⟩ := ih { W with rx := x1 } ht hw rfl
      exact ⟨x, .step st r', hb⟩

/-- From a terminal M3 world, a quiescent run of UWorld is the one world's quiescent run of its `ct` moves. -/
theorem sw_ct_lift {a b : UWorld} (r : UQuiescentRun a b) :
    ∀ W : SyncWorld, Terminal W.main → W.main.chan.watches = [] → W.uWorld = a →
      ∃ x, SQuiescentRun W { W with ct := x } ∧ ({ W with ct := x } : SyncWorld).uWorld = b := by
  induction r with
  | refl => intro W _ _ hw; exact ⟨W.ct, .refl _, hw⟩
  | step s _ ih =>
    intro W ht hw hc
    subst hc
    cases s with
    | main c hq hwatch hn =>
      exfalso
      obtain ⟨m1, hm1, -⟩ := Option.map_eq_some_iff.mp hn
      exact ht m1 (.next c hq hwatch hm1)
    | ct c hq hn =>
      obtain ⟨x1, hx1, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hnext : W.next (.ct c) = some { W with ct := x1 } := by
        simp only [SyncWorld.next]; rw [show W.ct = W.uWorld.ct from rfl, hx1]; rfl
      have st : SQuiescentStep W { W with ct := x1 } := .next (.ct c) hq (.inl hw) hnext
      obtain ⟨x, r', hb⟩ := ih { W with ct := x1 } ht hw rfl
      exact ⟨x, .step st r', hb⟩

/-! ### Topic lists: every viewed peer -/

theorem tl_store_setBoundary_ne (s : TopicListStore) {p q : Nat} (b : TlBoundary) (hq : q ≠ p) :
    (s.setBoundary p b).boundaryOf q = s.boundaryOf q := by
  have key : ∀ l : List (Nat × TlBoundary), (l.filter (·.1 != p)).find? (·.1 == q) = l.find? (·.1 == q) := by
    intro l
    induction l with
    | nil => rfl
    | cons x l ih =>
      by_cases hx : x.1 = p
      · have hxq : (x.1 == q) = false := by rw [hx]; exact beq_false_of_ne (Ne.symm hq)
        simp only [List.filter_cons, hx, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte, List.find?_cons]
        rw [ih]; rw [hx] at hxq; simp [hxq]
      · have hxp : (x.1 != p) = true := bne_iff_ne.mpr hx
        simp only [List.filter_cons, hxp, ↓reduceIte, List.find?_cons, ih]
  unfold TopicListStore.setBoundary TopicListStore.boundaryOf
  simp only [List.find?_cons, beq_false_of_ne (Ne.symm hq), key]

theorem tl_write_boundary_ne (s : TopicListStore) (h : TopicList.Hole) (page : TlPage) (removed : List Nat) {q : Nat}
    (hq : q ≠ h.peer) : (s.write h page removed).boundaryOf q = s.boundaryOf q := by
  have hb : ∀ (v : TopicListStore) (t : TlTopic), (v.merge t).boundaryOf q = v.boundaryOf q := by
    intro v t; unfold TopicListStore.merge; split <;> rfl
  unfold TopicListStore.write
  cases page with
  | some t => simp only; rw [tl_store_setBoundary_ne _ _ hq, hb]; rfl
  | none => simp only; rw [tl_store_setBoundary_ne _ _ hq]; rfl

/-- The fill cycles for each peer of `V` in turn: a later peer's cycles write only that peer's holes, so every earlier
peer's boundary stays complete. -/
theorem tl_peers_complete (V : List Nat) : ∀ (W : TWorld) (done : List Nat), TReachable W → W.tl.core.isSome = true →
    TlQuiet W.tl → (∀ p ∈ V, p ∈ W.tl.viewing) → (∀ q ∈ done, W.tl.store.boundaryOf q = .complete) →
    ∃ W', TQuiescentRun W W' ∧ W'.main = W.main ∧ W'.tl.viewing = W.tl.viewing ∧
      ∀ q ∈ done ++ V, W'.tl.store.boundaryOf q = .complete := by
  induction V with
  | nil => intro W done _ _ _ _ hd; exact ⟨W, .refl W, rfl, rfl, by simpa using hd⟩
  | cons p V ih =>
    intro W done h hc hq hV hd
    have hpv : p ∈ W.tl.viewing := hV p List.mem_cons_self
    by_cases hpd : p ∈ done
    · obtain ⟨W', r, hm, hv, hall⟩ := ih W done h hc hq (fun x hx => hV x (List.mem_cons_of_mem _ hx)) hd
      refine ⟨W', r, hm, hv, fun q hq' => ?_⟩
      simp only [List.mem_append, List.mem_cons] at hq'
      rcases hq' with h1 | rfl | h3
      · exact hall q (List.mem_append_left _ h1)
      · exact hall q (List.mem_append_left _ hpd)
      · exact hall q (List.mem_append_right _ h3)
    · obtain ⟨W3, r3, hm3, hb3, hp3, hq3, hc3, hv3⟩ :=
        tl_cycles (fun v => ∀ q ∈ done, v.store.boundaryOf q = .complete) p
          (fun _ _ hole _ hP hhp _ _ hst q hqd => by
            rw [hst, tl_write_boundary_ne _ _ _ _ (by rw [hhp]; rintro rfl; exact hpd hqd)]; exact hP q hqd)
          _ W h hc hpv hq hd (Nat.le_refl _)
      obtain ⟨W4, r4, hm4, hv4, hall⟩ := ih W3 (done ++ [p]) (r3.reachable h) hc3 hq3
        (fun x hx => by rw [hv3]; exact hV x (List.mem_cons_of_mem _ hx))
        (fun q hq' => by
          simp only [List.mem_append, List.mem_singleton] at hq'
          rcases hq' with h1 | rfl
          · exact hp3 q h1
          · exact hb3)
      exact ⟨W4, r3.trans r4, hm4.trans hm3, hv4.trans hv3, fun q hq' => hall q (by rw [List.append_assoc]; exact hq')⟩

/-- `tl_synced_reachable` for every viewed peer at once. -/
theorem tl_all_synced_reachable {w : TWorld} (h : TReachable w) :
    ∃ w', TQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      ∀ peer ∈ w'.tl.viewing, TopicListSynced w'.tl peer := by
  obtain ⟨W1, r1, _, _, hc1, _, _, _, hsync⟩ := tl_main_phase h
  have h1 := r1.reachable h
  obtain ⟨W2, r2, hm2, hq2, _, hc2, _, _⟩ := tl_drain h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨W3, r3, hm3, hv3, hall⟩ := tl_peers_complete W2.tl.viewing W2 [] h2 hc2 hq2 (fun _ hx => hx) (by simp)
  have h3 := r3.reachable h2
  obtain ⟨hs, hch⟩ := hsync W3 (hm3.trans hm2)
  refine ⟨W3, r1.trans (r2.trans r3), hs, hch, fun peer hp => ?_⟩
  have hb3 : W3.tl.store.boundaryOf peer = .complete := hall peer (by rw [hv3] at hp; simpa using hp)
  refine ⟨hb3, fun t ht htp => ?_⟩
  rcases tl_covered_always h3 t ht with hl | hcov
  · exact hl
  · rw [htp, hb3] at hcov; cases hcov

/-! ### Each domain synced in the one world -/

theorem sw_cl_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ x, SQuiescentRun W { W with cl := x } ∧ (x.viewing = true → ChatListSynced x) := by
  cases hv : W.cl.viewing
  · exact ⟨W.cl, .refl _, fun hv' => by rw [hv] at hv'; cases hv'⟩
  · obtain ⟨b, r, -, -, hs⟩ := c_synced_reachable (sw_cReachable h) hv
    obtain ⟨x, r', hb⟩ := sw_cl_lift r W ht (terminal_watches ht) rfl
    subst hb
    exact ⟨x, r', fun _ => hs⟩

theorem sw_rs_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ x, SQuiescentRun W { W with rs := x } ∧ (ReadStateSynced x ∧ RsQuiet x) := by
  obtain ⟨b, r, -, -, hs, hq⟩ := rs_synced_reachable (sw_rReachable h)
  obtain ⟨x, r', hb⟩ := sw_rs_lift r W ht (terminal_watches ht) rfl
  subst hb
  exact ⟨x, r', ⟨hs, hq⟩⟩

theorem sw_ob_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ x, SQuiescentRun W { W with ob := x } ∧ (OutboxSynced x ∧ ObQuiet x) := by
  obtain ⟨b, r, -, -, hs, hq⟩ := ob_synced_reachable (sw_oReachable h)
  obtain ⟨x, r', hb⟩ := sw_ob_lift r W ht (terminal_watches ht) rfl
  subst hb
  exact ⟨x, r', ⟨hs, hq⟩⟩

theorem sw_rf_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ x, SQuiescentRun W { W with rf := x } ∧ (RefsSynced x ∧ RfQuiet x) := by
  obtain ⟨b, r, -, -, hs, hq⟩ := rf_synced_reachable (sw_fReachable h)
  obtain ⟨x, r', hb⟩ := sw_rf_lift r W ht (terminal_watches ht) rfl
  subst hb
  exact ⟨x, r', ⟨hs, hq⟩⟩

theorem sw_rx_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ x, SQuiescentRun W { W with rx := x } ∧ (RxSynced x) := by
  obtain ⟨b, r, -, hs⟩ := rx_refreshed_reachable (sw_rxReachable h)
  obtain ⟨x, r', hb⟩ := sw_rx_lift r W ht (terminal_watches ht) rfl
  subst hb
  exact ⟨x, r', hs⟩

theorem sw_ct_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ x, SQuiescentRun W { W with ct := x } ∧ (CountersQuiet x ∧ ∀ c ∈ x.chats, c.key ∈ x.visible → ∃ i, c.index = some i ∧ i.confirmed = true) := by
  obtain ⟨b, r, -, -, hs⟩ := counters_visible_confirmed_run (sw_uReachable h)
  obtain ⟨x, r', hb⟩ := sw_ct_lift r W ht (terminal_watches ht) rfl
  subst hb
  exact ⟨x, r', hs⟩

theorem sw_tl_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ x, SQuiescentRun W { W with tl := x } ∧ (∀ peer ∈ x.viewing, TopicListSynced x peer) := by
  obtain ⟨b, r, -, -, hs⟩ := tl_all_synced_reachable (sw_tReachable h)
  obtain ⟨x, r', hb⟩ := sw_tl_lift r W ht (terminal_watches ht) rfl
  subst hb
  exact ⟨x, r', hs⟩

/-- Every domain synced: the chat list while viewed, each viewed peer's topic list, read states, the outbox, refs,
refreshes and counters, each with nothing in flight where its theorem says so. -/
def _root_.Model.SyncWorld.DomainsSynced (w : SyncWorld) : Prop :=
  (w.cl.viewing = true → ChatListSynced w.cl) ∧ (∀ peer ∈ w.tl.viewing, TopicListSynced w.tl peer) ∧
    (ReadStateSynced w.rs ∧ RsQuiet w.rs) ∧ (OutboxSynced w.ob ∧ ObQuiet w.ob) ∧ (RefsSynced w.rf ∧ RfQuiet w.rf) ∧
    RxSynced w.rx ∧
    (CountersQuiet w.ct ∧ ∀ c ∈ w.ct.chats, c.key ∈ w.ct.visible → ∃ i, c.index = some i ∧ i.confirmed = true)

/-- From a reachable one world whose M3 world is terminal, the domains' own moves sync every domain, one after another;
nothing but the domains moves. -/
theorem sw_domains_synced {W : SyncWorld} (h : SReachable W) (ht : Terminal W.main) :
    ∃ W', SQuiescentRun W W' ∧
      W' = { W with cl := W'.cl, tl := W'.tl, rs := W'.rs, ob := W'.ob, rf := W'.rf, rx := W'.rx, ct := W'.ct } ∧
      W'.DomainsSynced := by
  obtain ⟨x1, r1, s1⟩ := sw_cl_synced h ht
  have h1 := r1.reachable h
  obtain ⟨x2, r2, s2⟩ := sw_tl_synced h1 ht
  have h2 := r2.reachable h1
  obtain ⟨x3, r3, s3⟩ := sw_rs_synced h2 ht
  have h3 := r3.reachable h2
  obtain ⟨x4, r4, s4⟩ := sw_ob_synced h3 ht
  have h4 := r4.reachable h3
  obtain ⟨x5, r5, s5⟩ := sw_rf_synced h4 ht
  have h5 := r5.reachable h4
  obtain ⟨x6, r6, s6⟩ := sw_rx_synced h5 ht
  have h6 := r6.reachable h5
  obtain ⟨x7, r7, s7⟩ := sw_ct_synced h6 ht
  exact ⟨_, r1.trans (r2.trans (r3.trans (r4.trans (r5.trans (r6.trans r7))))), rfl,
    s1, s2, s3, s4, s5, s6, s7⟩

/-- M3 and every domain synced in the one world: from every reachable one world, quiescent moves reach one whose M3
world is synced and terminal, nothing held or kept, and every domain synced. -/
theorem sw_m3_domains_synced {w : SyncWorld} (h : SReachable w) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main ∧ w'.DomainsSynced := by
  obtain ⟨W1, r1, hs, hch, hv, hk, ht⟩ := sw_m3_synced_reachable h
  obtain ⟨W2, r2, hW2, hd⟩ := sw_domains_synced (r1.reachable h) ht
  have hm : W2.main = W1.main := by rw [hW2]
  have hg : W2.glue = W1.glue := by rw [hW2]
  have hv2 : W2.view.held = false := by rw [hW2]; exact hv
  refine ⟨W2, r1.trans r2, ?_, ?_, hv2, ?_, ?_, hd⟩
  · rw [hm]; exact hs
  · rw [hm]; exact hch
  · rw [hg]; exact hk
  · rw [hm]; exact ht

end Proofs
