import Proofs.ReadState.Live
import Proofs.TopicList.Liveness

/-!
The read state's liveness (M6a Task 4), mirroring M5c's `tl_synced_reachable`:

- `rs_synced_reachable`: from every reachable world, quiescent steps reach one where the account and every channel are
  synced (M3's run to a terminal world comes first), every slot's server mark is at or past its local mark, no
  operation is stored and nothing of the read state's is in flight. After the M3 run the read state drains what is in
  flight (`rs_drain`, by the failed inputs and then a weight that every perform, answer, timer and delivered input
  lowers), and from the quiet world one cycle per stored operation settles it (`rs_cycle`: the host feeds it, its
  request goes out and is answered, its commit applies, lowering `rsPending`). A slot with no stored operation is not
  behind the server, as `rs_owed_always` says.

No hypothesis beyond reachability: the world's failures are transient, and quiescent runs have none.
-/

namespace SyncCore.ReadState

variable {H : Type}

/-! ### One cycle's machine rows, from an idle machine -/

theorem step_input (s : State) (op : Model.RsOp) (k : Key) (m : Nat) :
    s.step (op.input k m) = s.onWant (op.want k m) := by
  cases op <;> rfl

theorem cycle_want (s : State) (hr : s.running = []) (hw : s.wanted = []) (ht : ∀ y ∈ s.waiting, y.timer = none)
    (w : Want) :
    (s.onWant w : Stepped H) =
      { state := ({ s with wanted := [w] } : State).started w, effects := #[.send s.token w.key w.request] } := by
  have hb : ({ wanted := [w], running := [], waiting := s.waiting, nextToken := s.nextToken } : State).backingOff w.key
      = false := by
    simp only [State.backingOff, List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [ht y hy]
  simp only [State.onWant, State.covers, hr, hw, List.any_nil, Bool.or_self, Bool.false_eq_true, ite_false,
    State.wantedWith, List.find?_nil, List.filter_nil, State.start, List.length_cons, List.length_nil, State.startAll,
    State.startOne, limit]
  simp [State.nextWant, State.ready, State.busy, hb, Stepped.andThen, Stepped.none, State.token, State.started]

theorem cycle_commit (s : State) (o : Op) (hr : s.running = [o]) (hst : o.stage = .request) (a : Answer H) :
    s.step (.answered o.token a) = s.onAnswer o a := by
  simp [State.step, hr, hst]

theorem cycle_committed (s : State) (g : Op) (hr : s.running = [g]) (hst : g.stage = .committing)
    (hw : s.wanted = []) (r : CommitResult) :
    (s.step (.committed g.token r) : Stepped H).effects = #[] ∧
      (s.step (.committed g.token r) : Stepped H).state.running = [] ∧
      (s.step (.committed g.token r) : Stepped H).state.wanted = [] ∧
      ∀ y ∈ (s.step (.committed g.token r) : Stepped H).state.waiting, y ∈ s.waiting := by
  simp only [State.step, hr, List.find?_cons, beq_self_eq_true, hst, State.onCommitted, State.start, State.drop, hw]
  simp only [List.filter_cons, bne_self_eq_false, Bool.false_eq_true, ite_false, List.filter_nil, List.length_nil,
    State.startAll, Stepped.none]
  simp only [true_and]
  exact fun y hy => (List.mem_filter.mp hy).1

end SyncCore.ReadState

namespace Model

open SyncCore SyncCore.ReadState

/-! ### The inbox holds only the world's inputs -/

/-- The inbox never holds an input the host feeds directly. -/
def RsKinds (w : ReadStateWorld) : Prop := ∀ x ∈ w.inbox, x.fed = false

theorem RsKinds.next {w w' : ReadStateWorld} (hk : RsKinds w) {c : RsChoice} (h : w.next c = some w') :
    RsKinds w' := by
  have app : ∀ (l : List (Input Token)) (y : Input Token), (∀ x ∈ l, x.fed = false) → y.fed = false →
      ∀ x ∈ l ++ [y], x.fed = false := by
    intro l y hl hy x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact hl x hx
    · exact hy
  have feed : ∀ (v : ReadStateWorld) (x : Input Token), RsKinds v → RsKinds (v.feed x) := by
    intro v x hv; unfold ReadStateWorld.feed; split <;> exact hv
  cases c with
  | perform i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      obtain ⟨r, _, _, _, h4⟩ := rs_commit_flight { w with effects := w.effects.eraseIdx i } t p
      intro x hx; rw [h4] at hx; exact app _ _ hk rfl x hx
    | cancel t => exact fun x hx => hk x (List.mem_filter.mp hx).1
    | _ => exact hk
  | answer i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    obtain ⟨a, _, _, _, h4, _⟩ := rs_answer_flight { w with requests := w.requests.eraseIdx i } r
    intro x hx; rw [h4] at hx; exact app _ _ hk rfl x hx
  | fail i | fire i =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact app _ _ hk rfl
  | deliver i =>
    simp only [ReadStateWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact feed _ _ (fun y hy => hk y (List.mem_of_mem_eraseIdx hy))
    · cases h
  | want k =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · split at h
        · cases h
        · cases h; exact feed _ _ hk
      · cases h
    · cases h
  | readLocal k m | readElsewhere k m _ =>
    simp only [ReadStateWorld.next] at h
    split at h
    · split at h
      · cases h; exact hk
      · cases h
    · cases h
  | arrive k | askValidate k =>
    simp only [ReadStateWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hk

theorem rsKinds_always {w : RWorld} (h : RReachable w) : RsKinds w.rs := by
  induction h with
  | initial => intro x hx; simp at hx
  | fresh => intro x hx; simp at hx
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [RWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      unfold ReadStateWorld.afterMain
      split
      · intro x hx; simp [ReadStateWorld.killed] at hx
      · split <;> exact ih
      · split <;> exact ih
      · split <;> exact ih
      · exact ih
    | rs c =>
      simp only [RWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨rs, hrs, rfl⟩ := hc
      exact ih.next hrs

/-! ### The drain's measure -/

def rsReqW : Token × Key × Request → Nat
  | (_, _, .push _) => 4
  | (_, _, .validate) => 8

def rsFails (w : ReadStateWorld) : Nat := (w.inbox.filter Input.isFail).length

def rsWeight (w : ReadStateWorld) : Nat :=
  (w.effects.map ReadState.effW).sum + (w.requests.map rsReqW).sum + 2 * w.timers.length + (w.inbox.map ReadState.inW).sum +
    (w.core.map State.idle).getD 0

theorem rs_sum_filter_le' {α : Type} (l : List α) (p : α → Bool) (f : α → Nat) :
    ((l.filter p).map f).sum ≤ (l.map f).sum := by
  induction l with
  | nil => simp
  | cons x rest ih => simp only [List.filter_cons]; split <;> simp <;> omega

theorem rs_fails_filter (l : List (Input Token)) (p : Input Token → Bool) :
    ((l.filter p).filter Input.isFail).length ≤ (l.filter Input.isFail).length := by
  rw [List.filter_filter]
  exact filter_length_le _ _ _ (fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1)

/-- An effect performed: the failed inputs do not grow, and the weight drops below the effect's. -/
theorem rs_perform_weight (v : ReadStateWorld) (e : Effect Token) :
    rsFails (v.performEffect e) ≤ rsFails v ∧ rsWeight (v.performEffect e) < rsWeight v + ReadState.effW e := by
  have hc := rs_perform_core v e
  cases e with
  | send t k r =>
    cases r <;> simp only [rsFails, rsWeight, ReadStateWorld.performEffect, List.map_append, List.sum_append,
      List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, rsReqW, ReadState.effW] <;> omega
  | startTimer t ms =>
    simp only [rsFails, rsWeight, ReadStateWorld.performEffect, List.length_append, List.length_singleton,
      ReadState.effW]
    omega
  | cancel t =>
    refine ⟨rs_fails_filter _ _, ?_⟩
    have h1 := rs_sum_filter_le' v.requests (fun x : Token × Key × Request => x.1 != t) rsReqW
    have key : ∀ {a b c d e g j : Nat}, b ≤ a → d ≤ c →
        e + b + 2 * g + d + j < e + a + 2 * g + c + j + 1 := by
      intros; omega
    simp only [rsWeight, ReadStateWorld.performEffect, ReadState.effW]
    exact key h1 (rs_sum_filter_le' _ _ _)
  | commit t p =>
    obtain ⟨r, h1, h2, h3, h4⟩ := rs_commit_flight v t p
    simp only [rsFails, rsWeight, h1, h2, h3, h4, hc, List.filter_append, List.length_append, List.map_append,
      List.sum_append, List.filter_cons, List.filter_nil, Input.isFail, Bool.false_eq_true, ite_false, List.length_nil,
      List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, ReadState.inW, ReadState.effW]
    omega

/-- One quiescent step of the drain: the first effect, request, timer or input in flight. It drops a failed input, or
keeps them and lowers the weight. -/
theorem rs_drain_step {w : ReadStateWorld} (li : RsLInv w) (hk : RsKinds w) {s : State}
    (hc : w.core = some s) (hq : ¬ RsQuiet w) :
    ∃ c : RsChoice, c.quiescent = true ∧ ∃ w', w.next c = some w' ∧ rsFails w' ≤ rsFails w ∧
      (rsFails w' < rsFails w ∨ rsWeight w' < rsWeight w) := by
  have m := li.on s hc
  cases he : w.effects with
  | cons e rest =>
    refine ⟨.perform 0, rfl, _, by simp [ReadStateWorld.next, he]; rfl, ?_⟩
    obtain ⟨hf, hwt⟩ := rs_perform_weight { w with effects := rest } e
    have hw0 : rsWeight ({ w with effects := rest } : ReadStateWorld) + ReadState.effW e = rsWeight w := by
      simp only [rsWeight, he, List.map_cons, List.sum_cons]; omega
    exact ⟨hf, Or.inr (by omega)⟩
  | nil =>
    cases hr : w.requests with
    | cons r rest =>
      refine ⟨.answer 0, rfl, _, by simp [ReadStateWorld.next, hr]; rfl, ?_⟩
      obtain ⟨t, k, q⟩ := r
      cases q <;>
        simp only [rsFails, rsWeight, hr, ReadStateWorld.answerRequest, ReadStateWorld.update, List.filter_append,
          List.map_append, List.sum_append, List.length_append, Input.isFail, List.filter_cons, List.filter_nil,
          Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil,
          ReadState.inW, rsReqW] <;> omega
    | nil =>
      cases ht : w.timers with
      | cons t rest =>
        refine ⟨.fire 0, rfl, _, by simp [ReadStateWorld.next, ht]; rfl, ?_⟩
        simp only [rsFails, rsWeight, ht, List.length_cons, List.filter_append, List.map_append,
          List.sum_append, List.length_append, Input.isFail, List.filter_cons, List.filter_nil,
          Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons,
          List.sum_nil, ReadState.inW]
        omega
      | nil =>
        cases hi : w.inbox with
        | nil => exact absurd ⟨he, hr, ht, hi⟩ hq
        | cons x rest =>
          have hc1 : ({ w with inbox := rest } : ReadStateWorld).core = some s := hc
          have hnext : w.next (.deliver 0) = some (({ w with inbox := rest } : ReadStateWorld).feed x) := by
            unfold ReadStateWorld.next
            simp only [show w.core.isSome = true by simp [hc], ite_true, hi]
            rfl
          refine ⟨.deliver 0, rfl, _, hnext, ?_⟩
          rw [rs_feed_eq hc1]
          have hfd : x.fed = false := hk x (by rw [hi]; exact List.mem_cons_self)
          by_cases hf : x.isFail = true
          · simp only [rsFails, hi, List.filter_cons, hf, ite_true, List.length_cons]
            exact ⟨Nat.le_succ _, Or.inl (Nat.lt_succ_self _)⟩
          · have hf' : x.isFail = false := by simpa using hf
            have hwt := (step_live s m.nodup m.fresh m.sat x).1.weight hf' hfd
            simp only [rsFails, rsWeight, hi, hc, List.filter_cons, hf', Bool.false_eq_true, ite_false,
              List.map_cons, List.sum_cons, Option.map_some, Option.getD_some, List.map_append,
              List.sum_append, he] at hwt ⊢
            refine ⟨Nat.le_refl _, Or.inr (by simp at hwt ⊢; omega)⟩

/-! ### Quiescent runs of the combined world -/

inductive RQuiescentRun : RWorld → RWorld → Prop
  | refl (w : RWorld) : RQuiescentRun w w
  | step : RQuiescentStep w w₁ → RQuiescentRun w₁ w₂ → RQuiescentRun w w₂

theorem RQuiescentRun.trans {a b c : RWorld} (r1 : RQuiescentRun a b) (r2 : RQuiescentRun b c) : RQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem RQuiescentStep.reachable {w w' : RWorld} (h : RReachable w) (s : RQuiescentStep w w') : RReachable w' := by
  cases s with
  | main c _ _ hn => exact .step h (.next _ hn)
  | rs c _ hn => exact .step h (.next _ hn)

theorem RQuiescentRun.reachable {w w' : RWorld} (h : RReachable w) (r : RQuiescentRun w w') : RReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (s.reachable h)

theorem rs_qstep {W : RWorld} {c : RsChoice} (hq : c.quiescent = true) {rs' : ReadStateWorld}
    (hn : W.rs.next c = some rs') : RQuiescentStep W { W with rs := rs' } :=
  .rs c hq (by simp [RWorld.next, hn])

/-- The drain: from a reachable world whose read-state core runs, read-state quiescent steps reach a quiet one, the M3
world as it was. -/
theorem rs_drain {W : RWorld} (h : RReachable W) (hc : W.rs.core.isSome = true) :
    ∃ W', RQuiescentRun W W' ∧ W'.main = W.main ∧ RsQuiet W'.rs ∧ W'.rs.core.isSome = true := by
  suffices key : ∀ nf nw, ∀ W : RWorld, RReachable W → W.rs.core.isSome = true → rsFails W.rs = nf →
      rsWeight W.rs ≤ nw →
      ∃ W', RQuiescentRun W W' ∧ W'.main = W.main ∧ RsQuiet W'.rs ∧ W'.rs.core.isSome = true from
    key _ _ W h hc rfl (Nat.le_refl _)
  intro nf
  induction nf using Nat.strongRecOn with
  | ind nf ihf =>
    intro nw
    induction nw with
    | zero =>
      intro W h hc hf hw
      by_cases hq : RsQuiet W.rs
      · exact ⟨W, .refl W, rfl, hq, hc⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, rs', hn, hf1, hdec⟩ := rs_drain_step (rsLInv_always h) (rsKinds_always h) hs hq
        have st := rs_qstep (W := W) hcq hn
        have hc' : ({ W with rs := rs' } : RWorld).rs.core.isSome = true := by
          simp only; rw [rs_next_core_isSome hn]; exact hc
        by_cases hlt : rsFails rs' < nf
        · obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihf _ (hf ▸ hlt) (rsWeight rs') { W with rs := rs' } (st.reachable h) hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hc''⟩
        · exfalso; rcases hdec with h1 | h1 <;> omega
    | succ nw ihw =>
      intro W h hc hf hw
      by_cases hq : RsQuiet W.rs
      · exact ⟨W, .refl W, rfl, hq, hc⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, rs', hn, hf1, hdec⟩ := rs_drain_step (rsLInv_always h) (rsKinds_always h) hs hq
        have st := rs_qstep (W := W) hcq hn
        have hr' := st.reachable h
        have hc' : ({ W with rs := rs' } : RWorld).rs.core.isSome = true := by
          simp only; rw [rs_next_core_isSome hn]; exact hc
        by_cases hlt : rsFails rs' < nf
        · obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihf _ (hf ▸ hlt) (rsWeight rs') { W with rs := rs' } hr' hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hc''⟩
        · have hf' : rsFails rs' = nf := by omega
          have hwlt : rsWeight rs' < rsWeight W.rs := by
            rcases hdec with h1 | h1
            · omega
            · exact h1
          obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihw { W with rs := rs' } hr' hc' hf' (by show rsWeight rs' ≤ nw; omega)
          exact ⟨W', .step st r, hm, hq', hc''⟩

/-! ### A quiet world -/

/-- With nothing in flight, nothing runs, no backoff waits on a timer and nothing is wanted (each would have something
in flight, and with a slot free every want would be backing off). -/
theorem rs_quiet_facts {w : ReadStateWorld} {s : State} (m : RsLOn w s) (hq : RsQuiet w) :
    s.running = [] ∧ (∀ y ∈ s.waiting, y.timer = none) ∧ s.wanted = [] := by
  obtain ⟨he, hr, ht, hi⟩ := hq
  have hrun : s.running = [] := by
    cases hs : s.running with
    | nil => rfl
    | cons g rest =>
      exfalso
      rcases m.ev g (by rw [hs]; exact List.mem_cons_self) with h | h | ⟨y, hy, _⟩
      · unfold Op.evIn at h; rw [he] at h; split at h <;> simp at h
      · unfold RsReqEv at h; rw [hr] at h; split at h <;> simp at h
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
    unfold State.nextWant at hn
    have := List.find?_eq_none.mp hn x (by rw [hw]; exact List.mem_cons_self)
    apply this
    simp only [State.ready, State.backingOff, State.busy, hrun, List.any_nil, Bool.not_false, Bool.and_true,
      Bool.not_eq_true', List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [hwait y hy]

/-! ### One cycle per stored operation -/

/-- The stored operations: what the cycles lower. -/
def rsPending (w : ReadStateWorld) : Nat := (w.chats.filter (·.pending.isSome)).length

theorem pending_map_lt {l : List RsChat} {F : RsChat → RsChat} {k : Key}
    (hF : ∀ c, c.key ≠ k → (F c).pending = c.pending) (hk : ∀ c, c.key = k → (F c).pending = none)
    {c : RsChat} (hc : c ∈ l) (hck : c.key = k) (hp : c.pending.isSome = true) :
    ((l.map F).filter (·.pending.isSome)).length < (l.filter (·.pending.isSome)).length := by
  rw [List.filter_map, List.length_map]
  refine filter_length_lt _ _ _ (fun x _ hx => ?_) hc hp ?_
  · simp only [Function.comp] at hx
    by_cases h : x.key = k
    · rw [hk x h] at hx; cases hx
    · rw [hF x h] at hx; exact hx
  · simp [Function.comp, hk c hck]

/-- From a quiet world, quiescent steps settle one stored operation and come back quiet: the host feeds it, its request
goes out and is answered (a push raises the server's mark to the local one; a validation reads the server's, at or past
the local mark since the slot is owed), its commit applies, and its end is delivered. -/
theorem rs_cycle {W : RWorld} (h : RReachable W) {s : State} (hc : W.rs.core = some s) (hq : RsQuiet W.rs)
    {c : RsChat} (hcm : c ∈ W.rs.chats) {op : RsOp} (hp : c.pending = some op) :
    ∃ W', RQuiescentRun W W' ∧ W'.main = W.main ∧ RsQuiet W'.rs ∧ W'.rs.core.isSome = true ∧
      rsPending W'.rs < rsPending W.rs := by
  have hi := rsInv_always h
  have m := (rsLInv_always h).on s hc
  obtain ⟨hrun, hwait, hwanted⟩ := rs_quiet_facts m hq
  obtain ⟨he, hr, ht, hin⟩ := hq
  have hfind : W.rs.chats.find? (·.key == c.key) = some c := find_of_mem_keys hi.keys hcm
  have hcf : W.rs.chatOf c.key = some c := hfind
  let w := op.want c.key c.localMark
  have hwk : w.key = c.key := rfl
  have hwm : w.mark = c.localMark := rfl
  let τ := s.token
  let s0 : State := { s with wanted := [w] }
  let s1 := s0.started w
  let o1 : Op := { token := τ, want := w, failures := s0.failuresOf w.key, stage := .request }
  have hs1r : s1.running = [o1] := by simp [s1, s0, State.started, hrun, o1, τ, State.token]
  have hs1w : s1.wanted = [] := by simp [s1, s0, State.started]
  -- 1. the host feeds the stored operation
  let w1 : ReadStateWorld := { W.rs with core := some s1, effects := [.send τ w.key w.request] }
  have hn1 : W.rs.next (.want c.key) = some w1 := by
    have hcov : s.covers w = false := by simp [State.covers, hrun, hwanted]
    have hfeed : W.rs.feed (op.input c.key c.localMark) = w1 := by
      rw [rs_feed_eq hc, step_input, cycle_want s hrun hwanted hwait w]; simp [w1, he, s1, s0, τ]
    rw [← hfeed]
    simp only [ReadStateWorld.next, hc, hcf, hp]
    rw [rs_ite_neg (by simp [w] at hcov ⊢; exact hcov)]
  -- 2. the request goes
  let w2 : ReadStateWorld := { w1 with effects := [], requests := [(τ, w.key, w.request)] }
  have hn2 : w1.next (.perform 0) = some w2 := by
    simp [ReadStateWorld.next, w1, w2, ReadStateWorld.performEffect, hr]
  -- 3. the server answers it; what follows depends on the stored operation
  have hs1t : s1.token = ⟨s.nextToken + 1⟩ := rfl
  obtain ⟨a, mk, chats3, plan, write, hn3, hstep, hplan, hloc, F, hch3, hF⟩ : ∃ (a : Answer Token) (mk : Nat)
      (chats3 : List RsChat) (plan : Plan Token) (write : Bool),
      w2.next (.answer 0) = some ({ w2 with requests := [], chats := chats3,
                                            answered := W.rs.answered ++ [(τ, c.key, mk)],
                                            inbox := W.rs.inbox ++ [.answered τ a] } : ReadStateWorld) ∧
      s1.onAnswer o1 a = { state := s1.advance o1, effects := #[.commit s1.token plan] } ∧
      (∀ v : ReadStateWorld, v.performEffect (.commit s1.token plan) = v.settleAnswer s1.token c.key mk τ write) ∧
      ((chats3.find? (·.key == c.key)).map (·.localMark)).getD 0 ≤ mk ∧
      ∃ F : RsChat → RsChat, chats3 = W.rs.chats.map F ∧ ∀ x, (F x).key = x.key ∧ (F x).pending = x.pending := by
    cases op with
    | push =>
      refine ⟨.pushed τ, c.localMark, W.rs.chats.map fun x => if x.key == c.key then
          { x with server := max x.server c.localMark } else x, .pushed c.key c.localMark τ, false, ?_, ?_, fun _ => rfl,
        ?_, _, rfl, fun x => ?_⟩
      · simp [ReadStateWorld.next, w2, w1, w, RsOp.want, Want.request, ReadStateWorld.answerRequest,
          ReadStateWorld.update]
      · simp [State.onAnswer, State.commit, o1, w, RsOp.want]
      · rw [find?_map_key (fun x => by split <;> rfl), hfind]; simp
      · split <;> exact ⟨rfl, rfl⟩
    | validate =>
      have hle : c.localMark ≤ c.server := Nat.le_of_not_lt fun hlt => by
        have := hi.owed c hcm hlt; rw [hp] at this; cases this
      refine ⟨.state c.server τ, c.server, W.rs.chats, .validated c.key c.server τ, true, ?_, ?_, fun _ => rfl,
        ?_, id, (List.map_id _).symm, fun x => ⟨rfl, rfl⟩⟩
      · simp [ReadStateWorld.next, w2, w1, w, RsOp.want, Want.request, ReadStateWorld.answerRequest,
          ReadStateWorld.serverOf, ReadStateWorld.chatOf, hfind]
      · simp [State.onAnswer, State.commit, o1, w, RsOp.want, Nat.not_lt.mpr hle]
      · rw [hfind]; exact hle
  let w3 : ReadStateWorld := { w2 with requests := [], chats := chats3,
                                       answered := W.rs.answered ++ [(τ, c.key, mk)], inbox := W.rs.inbox ++ [.answered τ a] }
  -- 4. the answer is delivered: the commit is the effect
  let s2 := s1.advance o1
  let τ2 := s1.token
  let w4 : ReadStateWorld := { w3 with inbox := [], core := some s2, effects := [.commit τ2 plan] }
  have hn4 : w3.next (.deliver 0) = some w4 := by
    have hc3 : ({ w3 with inbox := [] } : ReadStateWorld).core = some s1 := rfl
    have hx : w3.inbox[0]? = some (.answered τ a) := by simp [w3, hin]
    simp only [ReadStateWorld.next, show w3.core.isSome = true from rfl, ite_true, hx, Option.map_some]
    rw [show (w3.inbox.eraseIdx 0) = [] by simp [w3, hin]]
    rw [rs_feed_eq hc3]
    have : s1.step (.answered τ a) = s1.onAnswer o1 a := cycle_commit s1 o1 hs1r rfl a
    rw [this, hstep]
    simp [w4, w3, w2, w1, s2, τ2]
  -- 5. the commit applies: the local mark is at or below the answer's mark
  let S : RsChat → RsChat := fun x => if x.key == c.key then settleWrite mk write x else x
  let w5 : ReadStateWorld := { w4 with effects := [], answered := (W.rs.answered ++ [(τ, c.key, mk)]).filter (·.1 != τ),
                                       chats := chats3.map S, inbox := [.committed τ2 .applied] }
  have hn5 : w4.next (.perform 0) = some w5 := by
    simp only [ReadStateWorld.next, w4, List.getElem?_cons_zero, Option.map_some, List.eraseIdx_cons_zero]
    rw [hplan]
    unfold ReadStateWorld.settleAnswer
    rw [rs_ite_pos (by simp [w3])]
    unfold ReadStateWorld.settle
    rw [rs_ite_pos (by simpa [ReadStateWorld.localOf, ReadStateWorld.chatOf, w3] using hloc)]
    simp [w5, w4, w3, w2, w1, S, ReadStateWorld.update, τ2, settleWrite]
  -- 6. its end is delivered: nothing is left
  let o2 : Op := { o1 with token := τ2, stage := .committing }
  have hs2r : s2.running = [o2] := by simp [s2, State.advance, hs1r, o2, τ2]
  obtain ⟨hce, _, _, _⟩ := cycle_committed (H := Token) s2 o2 hs2r rfl (by simp [s2, State.advance, hs1w]) .applied
  let s3 := (s2.step (.committed τ2 .applied) : Stepped Token).state
  let w6 : ReadStateWorld := { w5 with inbox := [], core := some s3 }
  have hn6 : w5.next (.deliver 0) = some w6 := by
    have hc5 : ({ w5 with inbox := [] } : ReadStateWorld).core = some s2 := rfl
    have hx : w5.inbox[0]? = some (.committed τ2 .applied) := by simp [w5]
    simp only [ReadStateWorld.next, show w5.core.isSome = true from rfl, ite_true, hx, Option.map_some]
    rw [show (w5.inbox.eraseIdx 0) = [] by simp [w5]]
    rw [rs_feed_eq hc5]
    have : (s2.step (.committed o2.token .applied) : Stepped Token).effects.toList = [] := by rw [hce]
    simp only [Option.some.injEq]
    simp [w6, w5, s3, o2] at this ⊢
    try exact this
  refine ⟨{ W with rs := w6 }, ?_, rfl, ?_, rfl, ?_⟩
  · exact .step (rs_qstep (W := W) rfl hn1)
      (.step (rs_qstep (W := { W with rs := w1 }) rfl hn2)
      (.step (rs_qstep (W := { W with rs := w2 }) rfl hn3)
      (.step (rs_qstep (W := { W with rs := w3 }) rfl hn4)
      (.step (rs_qstep (W := { W with rs := w4 }) rfl hn5)
      (.step (rs_qstep (W := { W with rs := w5 }) rfl hn6) (.refl _))))))
  · exact ⟨rfl, rfl, ht, rfl⟩
  · show ((chats3.map S).filter (·.pending.isSome)).length < (W.rs.chats.filter (·.pending.isSome)).length
    rw [hch3, List.map_map]
    refine pending_map_lt (k := c.key) (fun x hx => ?_) (fun x hx => ?_) hcm rfl (by rw [hp]; rfl)
    · simp only [Function.comp, S]
      rw [rs_ite_neg (by simp [(hF x).1, hx])]; exact (hF x).2
    · simp only [Function.comp, S]
      rw [rs_ite_pos (by simp [(hF x).1, hx])]; rfl

/-- From a quiet world whose read-state core runs, cycles settle every stored operation, each lowering `rsPending`. -/
theorem rs_cycles (n : Nat) : ∀ W : RWorld, RReachable W → W.rs.core.isSome = true → RsQuiet W.rs →
    rsPending W.rs ≤ n →
    ∃ W', RQuiescentRun W W' ∧ W'.main = W.main ∧ RsQuiet W'.rs ∧ ∀ c ∈ W'.rs.chats, c.pending = none := by
  induction n with
  | zero =>
    intro W _ _ hq hm
    refine ⟨W, .refl W, rfl, hq, fun c hc => ?_⟩
    cases hp : c.pending with
    | none => rfl
    | some op =>
      exfalso
      have : c ∈ W.rs.chats.filter (·.pending.isSome) := List.mem_filter.mpr ⟨hc, by rw [hp]; rfl⟩
      have := List.length_pos_of_mem this
      unfold rsPending at hm; omega
  | succ n ih =>
    intro W h hc hq hm
    cases hf : W.rs.chats.find? (·.pending.isSome) with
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
      obtain ⟨W2, r2, hm2, hq2, hc2, hlt⟩ := rs_cycle h hs hq hcm hp
      obtain ⟨W3, r3, hm3, hq3, hn3⟩ := ih W2 (r2.reachable h) hc2 hq2 (by omega)
      exact ⟨W3, r2.trans r3, hm3.trans hm2, hq3, hn3⟩

/-- An M3 quiescent run, lifted to the combined world: the read state follows it (kills, launches, resets). -/
theorem rs_lift_main {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : RWorld, W.main = m → ∃ W', RQuiescentRun W W' ∧ W'.main = m' := by
  induction r with
  | refl => intro W hm; exact ⟨W, .refl W, hm⟩
  | @step w0 m1 nn m2 s _ ih =>
    intro W hm
    obtain ⟨c, hq, hwat, hn⟩ := s
    subst hm
    have st : RQuiescentStep W { main := m1, rs := W.rs.afterMain W.main c } :=
      .main c hq hwat (by simp [RWorld.next, hn])
    obtain ⟨W', r', hm'⟩ := ih { main := m1, rs := W.rs.afterMain W.main c } rfl
    exact ⟨W', .step st r', hm'⟩

/-- The M3 run to a terminal world, lifted: the M3 world synced, every channel synced, the read state's core running. -/
theorem rs_main_phase {w : RWorld} (h : RReachable w) :
    ∃ W1, RQuiescentRun w W1 ∧ W1.rs.core.isSome = true ∧ ∀ W2 : RWorld, W2.main = W1.main → Synced W2.main ∧
      ∀ c ∈ W2.main.server.channels, ChannelSynced W2.main c.id := by
  have hm := rs_main_reachable h
  obtain ⟨_, m', r, ht⟩ := Proofs.run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1⟩ := rs_lift_main r w rfl
  have h1 := r1.reachable h
  have hcore : m'.core.isSome = true := by
    cases hco : m'.core with
    | some _ => rfl
    | none =>
      exfalso
      exact ht m'.launched (.next .launch rfl (Or.inl (Proofs.terminal_watches ht)) (by simp [World.next, hco]))
  have hsy := Proofs.terminal_synced hm' ht
  have hch := fun c (hc : c ∈ m'.server.channels) => Proofs.channel_terminal_synced hm' ht hc
  refine ⟨W1, r1, by rw [(rInv_always h1).link, hm1]; simp [hcore, Proofs.terminal_state hm' ht], ?_⟩
  intro W2 hm2
  rw [hm2, hm1]; exact ⟨hsy, hch⟩

/-! ### The theorem -/

/-- The read state's liveness: from every reachable world, quiescent steps reach one where the account and every
channel are synced (M3), every slot's server mark is at or past its local mark with no operation stored, and nothing
of the read state's is in flight. -/
theorem rs_synced_reachable {w : RWorld} (h : RReachable w) :
    ∃ w', RQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      ReadStateSynced w'.rs ∧ RsQuiet w'.rs := by
  obtain ⟨W1, r1, hc1, hsync⟩ := rs_main_phase h
  have h1 := r1.reachable h
  obtain ⟨W2, r2, hm2, hq2, hc2⟩ := rs_drain h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨W3, r3, hm3, hq3, hnone⟩ := rs_cycles _ W2 h2 hc2 hq2 (Nat.le_refl _)
  have h3 := r3.reachable h2
  obtain ⟨hs, hch⟩ := hsync W3 (hm3.trans hm2)
  refine ⟨W3, r1.trans (r2.trans r3), hs, hch, fun c hc => ⟨?_, hnone c hc⟩, hq3⟩
  exact Nat.le_of_not_lt fun hlt => by
    have := rs_owed_always h3 c hc hlt; rw [hnone c hc] at this; cases this

end Model
