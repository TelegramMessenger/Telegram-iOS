import Proofs.Refs.Live
import Proofs.TopicList.Liveness

/-!
The reference follow-ups' liveness (M7b Task 4), mirroring M6a's `rf_synced_reachable`:

- `rf_synced_reachable`: from every reachable world, quiescent steps reach one where the account and every channel are
  synced (M3's run to a terminal world comes first), every key is settled up to its registered generation, no want is
  persisted and nothing of the follow-ups' is in flight. After the M3 run the follow-ups drain what is in flight
  (`rf_drain`, by the failed inputs and then a weight that every perform, answer, timer and delivered input lowers), and
  from the quiet world one cycle per persisted want settles it (`rf_cycle`: the host feeds it, its request goes out and
  is answered, its commit applies, lowering `rfPending`). A key with no persisted want is not behind, as
  `refs_registered` says.

No hypothesis beyond reachability: the world's failures and refusals are not quiescent, and quiescent runs have none.
-/

namespace SyncCore.Refs

variable {H : Type}

/-! ### One cycle's machine rows, from an idle machine -/

theorem step_input (s : State) (op : Model.RfOp) (k : Key) (m : Nat) :
    s.step (op.input k m) = s.onWant (op.want k m) := rfl

theorem cycle_want (s : State) (hr : s.running = []) (hw : s.wanted = []) (ht : ∀ y ∈ s.waiting, y.timer = none)
    (w : Want) :
    (s.onWant w : Stepped H) =
      { state := ({ s with wanted := [w] } : State).started w, effects := #[.send s.token w.key w.request] } := by
  have hb : ({ wanted := [w], running := [], waiting := s.waiting, nextToken := s.nextToken } : State).backingOff w.key
      = false := by
    simp only [State.backingOff, List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [ht y hy]
  simp only [State.onWant, State.covers, hr, hw, List.any_nil, Bool.or_self, Bool.false_eq_true, ite_false,
    putBack, List.nil_append, State.start, List.length_cons, List.length_nil, State.startAll,
    State.startOne, limit]
  cases hv : w.visible <;>
    simp [State.nextWant, State.ready, State.busy, hb, hv, Stepped.andThen, Stepped.none, State.token, State.started]

theorem cycle_commit (s : State) (o : Op) (hr : s.running = [o]) (hst : o.stage = .request) (a : Answer H) :
    s.step (.answered o.token a) = s.onAnswer o a := by
  simp [State.step, hr, hst]

theorem cycle_committed (s : State) (g : Op) (hr : s.running = [g]) (hst : g.stage = .committing)
    (hw : s.wanted = []) :
    (s.step (.committed g.token .applied) : Stepped H).effects = #[] ∧
      (s.step (.committed g.token .applied) : Stepped H).state.running = [] ∧
      (s.step (.committed g.token .applied) : Stepped H).state.wanted = [] ∧
      ∀ y ∈ (s.step (.committed g.token .applied) : Stepped H).state.waiting, y ∈ s.waiting := by
  simp only [State.step, hr, List.find?_cons, beq_self_eq_true, hst, State.onCommitted, State.start, State.drop, hw]
  simp only [List.filter_cons, bne_self_eq_false, Bool.false_eq_true, ite_false, List.filter_nil, List.length_nil,
    State.startAll, Stepped.none]
  simp only [true_and]
  exact fun y hy => (List.mem_filter.mp hy).1

end SyncCore.Refs

namespace Model

open SyncCore SyncCore.Refs

theorem rf_ite_pos {α : Type} {c : Prop} [Decidable c] {a b : α} (h : c) : (if c then a else b) = a := by simp [h]

theorem rf_ite_neg {α : Type} {c : Prop} [Decidable c] {a b : α} (h : ¬ c) : (if c then a else b) = b := by simp [h]

/-! ### The inbox holds only the world's inputs -/

/-- The inbox never holds an input the host feeds directly. -/
def RfKinds (w : RefsWorld) : Prop := ∀ x ∈ w.inbox, x.fed = false

theorem RfKinds.next {w w' : RefsWorld} (hk : RfKinds w) {c : RfChoice} (h : w.next c = some w') :
    RfKinds w' := by
  have app : ∀ (l : List (Input Token)) (y : Input Token), (∀ x ∈ l, x.fed = false) → y.fed = false →
      ∀ x ∈ l ++ [y], x.fed = false := by
    intro l y hl hy x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact hl x hx
    · exact hy
  have feed : ∀ (v : RefsWorld) (x : Input Token), RfKinds v → RfKinds (v.feed x) := by
    intro v x hv; unfold RefsWorld.feed; split <;> exact hv
  cases c with
  | perform i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      obtain ⟨r, _, _, _, _, h4⟩ := rf_commit_flight { w with effects := w.effects.eraseIdx i } t p
      intro x hx; rw [h4] at hx; exact app _ _ hk rfl x hx
    | cancel t => exact fun x hx => hk x (List.mem_filter.mp hx).1
    | _ => exact hk
  | answer i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    obtain ⟨a, _, _, _, h4, _⟩ := rf_answer_flight { w with requests := w.requests.eraseIdx i } r
    intro x hx; rw [h4] at hx; exact app _ _ hk rfl x hx
  | fail i | refuse i | fire i =>
    simp only [RefsWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact app _ _ hk rfl
  | deliver i =>
    simp only [RefsWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact feed _ _ (fun y hy => hk y (List.mem_of_mem_eraseIdx hy))
    · cases h
  | want k =>
    simp only [RefsWorld.next] at h
    split at h
    · split at h
      · split at h
        · cases h
        · cases h; exact feed _ _ hk
      · cases h
    · cases h
  | register k id p v | serverDelete k id | serverEdit k id | appDelete k id | storeElsewhere k id =>
    simp only [RefsWorld.next] at h
    repeat (split at h)
    all_goals first
      | (cases h; exact hk)
      | contradiction
      | cases h

theorem rfKinds_always {w : FWorld} (h : FReachable w) : RfKinds w.rf := by
  induction h with
  | initial => intro x hx; simp at hx
  | fresh => intro x hx; simp at hx
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [FWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      unfold RefsWorld.afterMain
      split
      · intro x hx; simp [RefsWorld.killed] at hx
      · split <;> exact ih
      · split <;> exact ih
      · exact ih
    | rf c =>
      simp only [FWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨rf, hrs, rfl⟩ := hc
      exact ih.next hrs

/-! ### The drain's measure -/

def rfReqW : Token × Key × Request → Nat
  | _ => 4

def rfFails (w : RefsWorld) : Nat := (w.inbox.filter Input.isFail).length

def rfWeight (w : RefsWorld) : Nat :=
  (w.effects.map Refs.effW).sum + (w.requests.map rfReqW).sum + 2 * w.timers.length + (w.inbox.map Refs.inW).sum +
    (w.core.map State.idle).getD 0

theorem rf_sum_filter_le' {α : Type} (l : List α) (p : α → Bool) (f : α → Nat) :
    ((l.filter p).map f).sum ≤ (l.map f).sum := by
  induction l with
  | nil => simp
  | cons x rest ih => simp only [List.filter_cons]; split <;> simp <;> omega

theorem rf_fails_filter (l : List (Input Token)) (p : Input Token → Bool) :
    ((l.filter p).filter Input.isFail).length ≤ (l.filter Input.isFail).length := by
  rw [List.filter_filter]
  exact filter_length_le _ _ _ (fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1)

/-- An effect performed: the failed inputs do not grow, and the weight drops below the effect's. -/
theorem rf_perform_weight (v : RefsWorld) (e : Effect Token) :
    rfFails (v.performEffect e) ≤ rfFails v ∧ rfWeight (v.performEffect e) < rfWeight v + Refs.effW e := by
  have hc := rf_perform_core v e
  cases e with
  | send t k r =>
    simp only [rfFails, rfWeight, RefsWorld.performEffect, List.map_append, List.sum_append,
      List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, rfReqW, Refs.effW]; omega
  | startTimer t ms =>
    simp only [rfFails, rfWeight, RefsWorld.performEffect, List.length_append, List.length_singleton,
      Refs.effW]
    omega
  | cancel t =>
    refine ⟨rf_fails_filter _ _, ?_⟩
    have h1 := rf_sum_filter_le' v.requests (fun x : Token × Key × Request => x.1 != t) rfReqW
    have key : ∀ {a b c d e g j : Nat}, b ≤ a → d ≤ c →
        e + b + 2 * g + d + j < e + a + 2 * g + c + j + 1 := by
      intros; omega
    simp only [rfWeight, RefsWorld.performEffect, Refs.effW]
    exact key h1 (rf_sum_filter_le' _ _ _)
  | commit t p =>
    obtain ⟨r, hr, h1, h2, h3, h4⟩ := rf_commit_flight v t p
    subst hr
    simp only [rfFails, rfWeight, h1, h2, h3, h4, hc, List.filter_append, List.length_append, List.map_append,
      List.sum_append, List.filter_cons, List.filter_nil, Input.isFail, Bool.false_eq_true, ite_false, List.length_nil,
      List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, Refs.inW, Refs.effW]
    omega

/-- One quiescent step of the drain: the first effect, request, timer or input in flight. It drops a failed input, or
keeps them and lowers the weight. -/
theorem rf_drain_step {w : RefsWorld} (li : RfLInv w) (hk : RfKinds w) {s : State}
    (hc : w.core = some s) (hq : ¬ RfQuiet w) :
    ∃ c : RfChoice, c.quiescent = true ∧ ∃ w', w.next c = some w' ∧ rfFails w' ≤ rfFails w ∧
      (rfFails w' < rfFails w ∨ rfWeight w' < rfWeight w) := by
  have m := li.on s hc
  cases he : w.effects with
  | cons e rest =>
    refine ⟨.perform 0, rfl, _, by simp [RefsWorld.next, he]; rfl, ?_⟩
    obtain ⟨hf, hwt⟩ := rf_perform_weight { w with effects := rest } e
    have hw0 : rfWeight ({ w with effects := rest } : RefsWorld) + Refs.effW e = rfWeight w := by
      simp only [rfWeight, he, List.map_cons, List.sum_cons]; omega
    exact ⟨hf, Or.inr (by omega)⟩
  | nil =>
    cases hr : w.requests with
    | cons r rest =>
      refine ⟨.answer 0, rfl, _, by simp [RefsWorld.next, hr]; rfl, ?_⟩
      obtain ⟨t, k, q⟩ := r
      simp only [rfFails, rfWeight, hr, RefsWorld.answerRequest, List.filter_append,
        List.map_append, List.sum_append, List.length_append, Input.isFail, List.filter_cons, List.filter_nil,
        Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil,
        Refs.inW, rfReqW]; omega
    | nil =>
      cases ht : w.timers with
      | cons t rest =>
        refine ⟨.fire 0, rfl, _, by simp [RefsWorld.next, ht]; rfl, ?_⟩
        simp only [rfFails, rfWeight, ht, List.length_cons, List.filter_append, List.map_append,
          List.sum_append, List.length_append, Input.isFail, List.filter_cons, List.filter_nil,
          Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons,
          List.sum_nil, Refs.inW]
        omega
      | nil =>
        cases hi : w.inbox with
        | nil => exact absurd ⟨he, hr, ht, hi⟩ hq
        | cons x rest =>
          have hc1 : ({ w with inbox := rest } : RefsWorld).core = some s := hc
          have hnext : w.next (.deliver 0) = some (({ w with inbox := rest } : RefsWorld).feed x) := by
            unfold RefsWorld.next
            simp only [show w.core.isSome = true by simp [hc], ite_true, hi]
            rfl
          refine ⟨.deliver 0, rfl, _, hnext, ?_⟩
          rw [rf_feed_eq hc1]
          have hfd : x.fed = false := hk x (by rw [hi]; exact List.mem_cons_self)
          by_cases hf : x.isFail = true
          · simp only [rfFails, hi, List.filter_cons, hf, ite_true, List.length_cons]
            exact ⟨Nat.le_succ _, Or.inl (Nat.lt_succ_self _)⟩
          · have hf' : x.isFail = false := by simpa using hf
            have hwt := (step_live s m.nodup m.fresh m.sat x).1.weight hf' hfd
            simp only [rfFails, rfWeight, hi, hc, List.filter_cons, hf', Bool.false_eq_true, ite_false,
              List.map_cons, List.sum_cons, Option.map_some, Option.getD_some, List.map_append,
              List.sum_append, he] at hwt ⊢
            refine ⟨Nat.le_refl _, Or.inr (by simp at hwt ⊢; omega)⟩

/-! ### Quiescent runs of the combined world -/

inductive FQuiescentRun : FWorld → FWorld → Prop
  | refl (w : FWorld) : FQuiescentRun w w
  | step : FQuiescentStep w w₁ → FQuiescentRun w₁ w₂ → FQuiescentRun w w₂

theorem FQuiescentRun.trans {a b c : FWorld} (r1 : FQuiescentRun a b) (r2 : FQuiescentRun b c) : FQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem FQuiescentStep.reachable {w w' : FWorld} (h : FReachable w) (s : FQuiescentStep w w') : FReachable w' := by
  cases s with
  | main c _ _ hn => exact .step h (.next _ hn)
  | rf c _ hn => exact .step h (.next _ hn)

theorem FQuiescentRun.reachable {w w' : FWorld} (h : FReachable w) (r : FQuiescentRun w w') : FReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (s.reachable h)

theorem rf_qstep {W : FWorld} {c : RfChoice} (hq : c.quiescent = true) {rf' : RefsWorld}
    (hn : W.rf.next c = some rf') : FQuiescentStep W { W with rf := rf' } :=
  .rf c hq (by simp [FWorld.next, hn])

/-- The drain: from a reachable world whose read-state core runs, read-state quiescent steps reach a quiet one, the M3
world as it was. -/
theorem rf_drain {W : FWorld} (h : FReachable W) (hc : W.rf.core.isSome = true) :
    ∃ W', FQuiescentRun W W' ∧ W'.main = W.main ∧ RfQuiet W'.rf ∧ W'.rf.core.isSome = true := by
  suffices key : ∀ nf nw, ∀ W : FWorld, FReachable W → W.rf.core.isSome = true → rfFails W.rf = nf →
      rfWeight W.rf ≤ nw →
      ∃ W', FQuiescentRun W W' ∧ W'.main = W.main ∧ RfQuiet W'.rf ∧ W'.rf.core.isSome = true from
    key _ _ W h hc rfl (Nat.le_refl _)
  intro nf
  induction nf using Nat.strongRecOn with
  | ind nf ihf =>
    intro nw
    induction nw with
    | zero =>
      intro W h hc hf hw
      by_cases hq : RfQuiet W.rf
      · exact ⟨W, .refl W, rfl, hq, hc⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, rf', hn, hf1, hdec⟩ := rf_drain_step (rfLInv_always h) (rfKinds_always h) hs hq
        have st := rf_qstep (W := W) hcq hn
        have hc' : ({ W with rf := rf' } : FWorld).rf.core.isSome = true := by
          simp only; rw [rf_next_core_isSome hn]; exact hc
        by_cases hlt : rfFails rf' < nf
        · obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihf _ (hf ▸ hlt) (rfWeight rf') { W with rf := rf' } (st.reachable h) hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hc''⟩
        · exfalso; rcases hdec with h1 | h1 <;> omega
    | succ nw ihw =>
      intro W h hc hf hw
      by_cases hq : RfQuiet W.rf
      · exact ⟨W, .refl W, rfl, hq, hc⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, rf', hn, hf1, hdec⟩ := rf_drain_step (rfLInv_always h) (rfKinds_always h) hs hq
        have st := rf_qstep (W := W) hcq hn
        have hr' := st.reachable h
        have hc' : ({ W with rf := rf' } : FWorld).rf.core.isSome = true := by
          simp only; rw [rf_next_core_isSome hn]; exact hc
        by_cases hlt : rfFails rf' < nf
        · obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihf _ (hf ▸ hlt) (rfWeight rf') { W with rf := rf' } hr' hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hc''⟩
        · have hf' : rfFails rf' = nf := by omega
          have hwlt : rfWeight rf' < rfWeight W.rf := by
            rcases hdec with h1 | h1
            · omega
            · exact h1
          obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihw { W with rf := rf' } hr' hc' hf' (by show rfWeight rf' ≤ nw; omega)
          exact ⟨W', .step st r, hm, hq', hc''⟩

/-! ### A quiet world -/

/-- With nothing in flight, nothing runs, no backoff waits on a timer and nothing is wanted (each would have something
in flight, and with a slot free every want would be backing off). -/
theorem rf_quiet_facts {w : RefsWorld} {s : State} (m : RfLOn w s) (hq : RfQuiet w) :
    s.running = [] ∧ (∀ y ∈ s.waiting, y.timer = none) ∧ s.wanted = [] := by
  obtain ⟨he, hr, ht, hi⟩ := hq
  have hrun : s.running = [] := by
    cases hs : s.running with
    | nil => rfl
    | cons g rest =>
      exfalso
      rcases m.ev g (by rw [hs]; exact List.mem_cons_self) with h | h | ⟨y, hy, _⟩
      · unfold Op.evIn at h; rw [he] at h; split at h <;> simp at h
      · unfold RfReqEv at h; rw [hr] at h; split at h <;> simp at h
      · rw [hi] at hy; cases hy
  have hwait : ∀ y ∈ s.waiting, y.timer = none := by
    intro y hy
    cases hyt : y.timer with
    | none => rfl
    | some t =>
      rcases m.evWait y hy t hyt with ⟨_, h⟩ | h | h
      · rw [he] at h; cases h
      · rw [ht] at h; cases h
      · rw [hi] at h; cases h
  refine ⟨hrun, hwait, ?_⟩
  have hn := m.sat (by rw [hrun]; decide)
  cases hw : s.wanted with
  | nil => rfl
  | cons x rest =>
    exfalso
    rw [nextWant_none_iff] at hn
    have := List.find?_eq_none.mp hn x (by rw [hw]; exact List.mem_cons_self)
    apply this
    simp only [State.ready, State.backingOff, State.busy, hrun, List.any_nil, Bool.not_false, Bool.and_true,
      Bool.not_eq_true', List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [hwait y hy]

/-! ### One cycle per stored operation -/

/-- The stored operations: what the cycles lower. -/
def rfPending (w : RefsWorld) : Nat := (w.chats.filter (·.pending.isSome)).length

theorem rf_pending_map_lt {l : List RfChat} {F : RfChat → RfChat} {k : Key}
    (hF : ∀ c ∈ l, c.key ≠ k → (F c).pending = c.pending) (hk : ∀ c ∈ l, c.key = k → (F c).pending = none)
    {c : RfChat} (hc : c ∈ l) (hck : c.key = k) (hp : c.pending.isSome = true) :
    ((l.map F).filter (·.pending.isSome)).length < (l.filter (·.pending.isSome)).length := by
  rw [List.filter_map, List.length_map]
  refine filter_length_lt _ _ _ (fun x hx hq => ?_) hc hp ?_
  · simp only [Function.comp] at hq
    by_cases h : x.key = k
    · rw [hk x hx h] at hq; cases hq
    · rw [hF x hx h] at hq; exact hq
  · simp [Function.comp, hk c hc hck]

theorem rf_find_of_mem_keys {l : List RfChat} (hn : (l.map (·.key)).Nodup) {c : RfChat} (hc : c ∈ l) :
    l.find? (·.key == c.key) = some c := by
  induction l with
  | nil => simp at hc
  | cons a rest ih =>
    simp only [List.map_cons, List.nodup_cons] at hn
    rcases List.mem_cons.mp hc with rfl | hr
    · simp
    · have hne : a.key ≠ c.key := fun h => hn.1 (List.mem_map.mpr ⟨c, hr, h.symm⟩)
      rw [List.find?_cons_of_neg (by simpa using hne)]
      exact ih hn.2 hr

theorem rf_eq_of_key {l : List RfChat} (hn : (l.map (·.key)).Nodup) {a b : RfChat} (ha : a ∈ l) (hb : b ∈ l)
    (h : a.key = b.key) : a = b := by
  have h1 := rf_find_of_mem_keys hn ha
  have h2 := rf_find_of_mem_keys hn hb
  rw [h] at h1; rw [h1] at h2; exact Option.some.inj h2

/-- From a quiet world, quiescent steps settle one persisted want and come back quiet: the host feeds it, its request
goes out and is answered, its commit applies (settling the key up to its registered generation), and its end is
delivered. -/
theorem rf_cycle {W : FWorld} (h : FReachable W) {s : State} (hc : W.rf.core = some s) (hq : RfQuiet W.rf)
    {c : RfChat} (hcm : c ∈ W.rf.chats) {op : RfOp} (hp : c.pending = some op) :
    ∃ W', FQuiescentRun W W' ∧ W'.main = W.main ∧ RfQuiet W'.rf ∧ W'.rf.core.isSome = true ∧
      rfPending W'.rf < rfPending W.rf := by
  have hi := (fInv_always h).rf
  have m := (rfLInv_always h).on s hc
  obtain ⟨hrun, hwait, hwanted⟩ := rf_quiet_facts m hq
  obtain ⟨he, hr, ht, hin⟩ := hq
  have hfind : W.rf.chats.find? (·.key == c.key) = some c := rf_find_of_mem_keys hi.keys hcm
  have hcf : W.rf.chatOf c.key = some c := hfind
  let w := op.want c.key c.gen
  let τ := s.token
  let s0 : State := { s with wanted := [w] }
  let s1 := s0.started w
  let o1 : Op := { token := τ, want := w, failures := s0.failuresOf w.key, stage := .request }
  have hs1r : s1.running = [o1] := by simp [s1, s0, State.started, hrun, o1, τ, State.token]
  have hs1w : s1.wanted = [] := by simp [s1, s0, State.started]
  -- 1. the host feeds the persisted want
  let w1 : RefsWorld := { W.rf with core := some s1, effects := [.send τ w.key w.request] }
  have hn1 : W.rf.next (.want c.key) = some w1 := by
    have hcov : s.covers w = false := by simp [State.covers, hrun, hwanted]
    have hfeed : W.rf.feed (op.input c.key c.gen) = w1 := by
      rw [rf_feed_eq hc, step_input, cycle_want s hrun hwanted hwait w]; simp [w1, he, s1, s0, τ]
    rw [← hfeed]
    simp only [RefsWorld.next, hc, hcf, hp]
    rw [rf_ite_neg (by simp [w] at hcov ⊢; exact hcov)]
  -- 2. the request goes
  let w2 : RefsWorld := { w1 with effects := [], requests := [(τ, w.key, w.request)] }
  have hn2 : w1.next (.perform 0) = some w2 := by
    simp [RefsWorld.next, w1, w2, RefsWorld.performEffect, hr]
  -- 3. the server answers it with its copies up to the want's generation
  let snap := c.snapshot c.gen
  let w3 : RefsWorld := { w2 with requests := [], answered := W.rf.answered ++ [(τ, c.key, c.gen, snap)],
                                  inbox := W.rf.inbox ++ [.answered τ (.resolved τ)] }
  have hn3 : w2.next (.answer 0) = some w3 := by
    simp [RefsWorld.next, w2, w1, w3, w, RfOp.want, Want.request, RefsWorld.answerRequest, RefsWorld.chatOf,
      hfind, snap]
  -- 4. the answer is delivered: the commit is the effect
  let s2 := s1.advance o1
  let τ2 := s1.token
  let w4 : RefsWorld := { w3 with inbox := [], core := some s2, effects := [.commit τ2 (.resolved c.key c.gen τ)] }
  have hn4 : w3.next (.deliver 0) = some w4 := by
    have hc3 : ({ w3 with inbox := [] } : RefsWorld).core = some s1 := rfl
    have hx : w3.inbox[0]? = some (.answered τ (.resolved τ)) := by simp [w3, hin]
    simp only [RefsWorld.next, show w3.core.isSome = true from rfl, ite_true, hx, Option.map_some]
    rw [show (w3.inbox.eraseIdx 0) = [] by simp [w3, hin]]
    rw [rf_feed_eq hc3]
    have : s1.step (.answered τ (.resolved τ)) = s1.onAnswer o1 (.resolved τ) := cycle_commit s1 o1 hs1r rfl _
    rw [this]
    simp [w4, w3, w2, w1, s2, τ2, State.onAnswer, State.commit, o1, w, RfOp.want]
  -- 5. the commit applies: the record is the latest under its token
  let S : RfChat → RfChat := fun x => if x.key == c.key then x.write c.gen snap else x
  let w5 : RefsWorld := { w4 with effects := [], answered := (W.rf.answered ++ [(τ, c.key, c.gen, snap)]).filter (·.1 != τ),
                                  chats := W.rf.chats.map S, inbox := [.committed τ2 .applied] }
  have hn5 : w4.next (.perform 0) = some w5 := by
    simp only [RefsWorld.next, w4, List.getElem?_cons_zero, Option.map_some, List.eraseIdx_cons_zero]
    show some ((({ w4 with effects := [] } : RefsWorld)).settleAnswer τ2 c.key c.gen τ) = some w5
    unfold RefsWorld.settleAnswer
    simp [w5, w4, w3, w2, w1, S, RefsWorld.update, τ2]
  -- 6. its end is delivered: nothing is left
  let o2 : Op := { o1 with token := τ2, stage := .committing }
  have hs2r : s2.running = [o2] := by simp [s2, State.advance, hs1r, o2, τ2]
  obtain ⟨hce, _, _, _⟩ := cycle_committed (H := Token) s2 o2 hs2r rfl (by simp [s2, State.advance, hs1w])
  let s3 := (s2.step (.committed τ2 .applied) : Stepped Token).state
  let w6 : RefsWorld := { w5 with inbox := [], core := some s3 }
  have hn6 : w5.next (.deliver 0) = some w6 := by
    have hc5 : ({ w5 with inbox := [] } : RefsWorld).core = some s2 := rfl
    have hx : w5.inbox[0]? = some (.committed τ2 .applied) := by simp [w5]
    simp only [RefsWorld.next, show w5.core.isSome = true from rfl, ite_true, hx, Option.map_some]
    rw [show (w5.inbox.eraseIdx 0) = [] by simp [w5]]
    rw [rf_feed_eq hc5]
    have : (s2.step (.committed o2.token .applied) : Stepped Token).effects.toList = [] := by rw [hce]
    simp only [Option.some.injEq]
    simp [w6, w5, s3, o2] at this ⊢
    try exact this
  refine ⟨{ W with rf := w6 }, ?_, rfl, ?_, rfl, ?_⟩
  · exact .step (rf_qstep (W := W) rfl hn1)
      (.step (rf_qstep (W := { W with rf := w1 }) rfl hn2)
      (.step (rf_qstep (W := { W with rf := w2 }) rfl hn3)
      (.step (rf_qstep (W := { W with rf := w3 }) rfl hn4)
      (.step (rf_qstep (W := { W with rf := w4 }) rfl hn5)
      (.step (rf_qstep (W := { W with rf := w5 }) rfl hn6) (.refl _))))))
  · exact ⟨rfl, rfl, ht, rfl⟩
  · show ((W.rf.chats.map S).filter (·.pending.isSome)).length < (W.rf.chats.filter (·.pending.isSome)).length
    refine rf_pending_map_lt (k := c.key) (fun x _ hx => ?_) (fun x hxm hx => ?_) hcm rfl (by rw [hp]; rfl)
    · simp only [S]; rw [rf_ite_neg (by simp [hx])]
    · have hxc := rf_eq_of_key hi.keys hxm hcm hx
      subst hxc
      simp only [S]; rw [rf_ite_pos (by simp)]
      simp only [RfChat.write, RfChat.settleTo]
      rw [rf_ite_pos (Nat.le_max_right _ _)]

/-- From a quiet world whose follow-up core runs, cycles settle every persisted want, each lowering `rfPending`. -/
theorem rf_cycles (n : Nat) : ∀ W : FWorld, FReachable W → W.rf.core.isSome = true → RfQuiet W.rf →
    rfPending W.rf ≤ n →
    ∃ W', FQuiescentRun W W' ∧ W'.main = W.main ∧ RfQuiet W'.rf ∧ ∀ c ∈ W'.rf.chats, c.pending = none := by
  induction n with
  | zero =>
    intro W _ _ hq hm
    refine ⟨W, .refl W, rfl, hq, fun c hc => ?_⟩
    cases hp : c.pending with
    | none => rfl
    | some op =>
      exfalso
      have : c ∈ W.rf.chats.filter (·.pending.isSome) := List.mem_filter.mpr ⟨hc, by rw [hp]; rfl⟩
      have := List.length_pos_of_mem this
      unfold rfPending at hm; omega
  | succ n ih =>
    intro W h hc hq hm
    cases hf : W.rf.chats.find? (·.pending.isSome) with
    | none =>
      refine ⟨W, .refl W, rfl, hq, fun c hcm => ?_⟩
      have := List.find?_eq_none.mp hf c hcm
      cases hp : c.pending with
      | none => rfl
      | some _ => rw [hp] at this; simp at this
    | some c =>
      have hcm := List.mem_of_find?_eq_some hf
      have hps := List.find?_some hf
      obtain ⟨op, hp⟩ := Option.isSome_iff_exists.mp hps
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
      obtain ⟨W2, r2, hm2, hq2, hc2, hlt⟩ := rf_cycle h hs hq hcm hp
      obtain ⟨W3, r3, hm3, hq3, hn3⟩ := ih W2 (r2.reachable h) hc2 hq2 (by omega)
      exact ⟨W3, r2.trans r3, hm3.trans hm2, hq3, hn3⟩

/-- An M3 quiescent run, lifted to the combined world: the read state follows it (kills, launches, resets). -/
theorem rf_lift_main {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : FWorld, W.main = m → ∃ W', FQuiescentRun W W' ∧ W'.main = m' := by
  induction r with
  | refl => intro W hm; exact ⟨W, .refl W, hm⟩
  | @step w0 m1 nn m2 s _ ih =>
    intro W hm
    obtain ⟨c, hq, hwat, hn⟩ := s
    subst hm
    have st : FQuiescentStep W { main := m1, rf := W.rf.afterMain W.main c } :=
      .main c hq hwat (by simp [FWorld.next, hn])
    obtain ⟨W', r', hm'⟩ := ih { main := m1, rf := W.rf.afterMain W.main c } rfl
    exact ⟨W', .step st r', hm'⟩

/-- The M3 run to a terminal world, lifted: the M3 world synced, every channel synced, the read state's core running. -/
theorem rf_main_phase {w : FWorld} (h : FReachable w) :
    ∃ W1, FQuiescentRun w W1 ∧ W1.rf.core.isSome = true ∧ ∀ W2 : FWorld, W2.main = W1.main → Synced W2.main ∧
      ∀ c ∈ W2.main.server.channels, ChannelSynced W2.main c.id := by
  have hm := rf_main_reachable h
  obtain ⟨_, m', r, ht⟩ := Proofs.run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1⟩ := rf_lift_main r w rfl
  have h1 := r1.reachable h
  have hcore : m'.core.isSome = true := by
    cases hco : m'.core with
    | some _ => rfl
    | none =>
      exfalso
      exact ht m'.launched (.next .launch rfl (Or.inl (Proofs.terminal_watches ht)) (by simp [World.next, hco]))
  have hsy := Proofs.terminal_synced hm' ht
  have hch := fun c (hc : c ∈ m'.server.channels) => Proofs.channel_terminal_synced hm' ht hc
  refine ⟨W1, r1, by rw [(fInv_always h1).link, hm1]; simp [hcore, Proofs.terminal_state hm' ht], ?_⟩
  intro W2 hm2
  rw [hm2, hm1]; exact ⟨hsy, hch⟩

/-! ### The theorem -/

/-- The follow-ups' liveness: from every reachable world, quiescent steps reach one where the account and every channel
are synced (M3), every key is settled up to its registered generation with no want persisted, and nothing of the
follow-ups' is in flight: every reference a commit stored first is fetched or definitely refused. -/
theorem rf_synced_reachable {w : FWorld} (h : FReachable w) :
    ∃ w', FQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      RefsSynced w'.rf ∧ RfQuiet w'.rf := by
  obtain ⟨W1, r1, hc1, hsync⟩ := rf_main_phase h
  have h1 := r1.reachable h
  obtain ⟨W2, r2, hm2, hq2, hc2⟩ := rf_drain h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨W3, r3, hm3, hq3, hnone⟩ := rf_cycles _ W2 h2 hc2 hq2 (Nat.le_refl _)
  have h3 := r3.reachable h2
  obtain ⟨hs, hch⟩ := hsync W3 (hm3.trans hm2)
  refine ⟨W3, r1.trans (r2.trans r3), hs, hch, fun c hc => ⟨?_, hnone c hc⟩, hq3⟩
  exact Nat.le_of_not_lt fun hlt => by
    have := refs_registered h3 c hc hlt; rw [hnone c hc] at this; cases this

theorem FQuiescentStep.fstep {w w' : FWorld} (s : FQuiescentStep w w') : FStep w w' := by
  cases s with
  | main c _ _ hn => exact .next _ hn
  | rf c _ hn => exact .next _ hn

theorem rfGrows_trans {a b c : RfChat} (h1 : RfGrows a b) (h2 : RfGrows b c) : RfGrows a c :=
  ⟨h2.1.trans h1.1, Nat.le_trans h1.2.1 h2.2.1, Nat.le_trans h1.2.2 h2.2.2⟩

theorem FQuiescentRun.grows {w w' : FWorld} (r : FQuiescentRun w w') :
    ∀ c ∈ w.rf.chats, ∃ c' ∈ w'.rf.chats, RfGrows c c' := by
  induction r with
  | refl w => exact fun c hc => ⟨c, hc, rfl, Nat.le_refl _, Nat.le_refl _⟩
  | step s _ ih =>
    intro c hc
    obtain ⟨c1, hc1, g1⟩ := rf_grows_all s.fstep c hc
    obtain ⟨c2, hc2, g2⟩ := ih c1 hc1
    exact ⟨c2, hc2, rfGrows_trans g1 g2⟩

/-- No want is starved, whatever its class (the owner's start order: visible first, the oldest first within a class):
once nothing new arrives, quiescent steps settle every key up to the generation it had registered, a refs-class one
behind any number of visible ones included. -/
theorem rf_refs_not_starved {w : FWorld} (h : FReachable w) {c : RfChat} (hc : c ∈ w.rf.chats) :
    ∃ w', FQuiescentRun w w' ∧ ∃ c' ∈ w'.rf.chats, c'.key = c.key ∧ c.gen ≤ c'.settled ∧ c'.pending = none := by
  obtain ⟨w', r, _, _, hs, _⟩ := rf_synced_reachable h
  obtain ⟨c', hc', g⟩ := r.grows c hc
  exact ⟨w', r, c', hc', g.1, Nat.le_trans g.2.1 (hs c' hc').1, (hs c' hc').2⟩

end Model
