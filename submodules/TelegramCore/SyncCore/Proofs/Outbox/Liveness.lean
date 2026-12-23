import Proofs.Outbox.Live
import Proofs.ReadState.Liveness

/-!
The outbox's liveness (M6b Task 4), mirroring M6a's `rs_synced_reachable`:

- `ob_synced_reachable`: from every reachable world, quiescent steps reach one where the account and every channel are
  synced (M3's run to a terminal world comes first), the operation logs are empty, the server reflects every local
  change of a tag outside the background or a definite answer ended it (*Synced*'s outbox clause, `OutboxSynced`), and
  nothing of the outbox's is in flight. After the M3 run the outbox drains what is in flight (`ob_drain`, by the failed
  inputs and then a weight that every perform, answer, timer and delivered input lowers), and from the quiet world one
  cycle per stored entry commits it (`ob_cycle`: the host feeds it, a delayed tag's timer runs out, its request goes
  out and is answered, its commit removes what it carried, lowering the logs' length). With the logs empty,
  `ob_change_kept` leaves every change reflected or rejected.

No hypothesis beyond reachability: transient failures and definite refusals are the environment's, not quiescent. The
background tags (the pulls, the app log) drain too (they wait only for the others), though `OutboxSynced` makes no
claim about them.
-/

namespace SyncCore.Outbox

variable {H : Type}

/-! ### One cycle's machine rows, from an idle machine -/

theorem cycle_start (s : State) (e : Entry) (hr : s.running = []) (hw : s.wanted = [e])
    (ht : ∀ y ∈ s.waiting, y.timer = none) :
    (s.start : Stepped H) = { state := s.started e, effects := #[.send s.token e] } := by
  have hb : s.backingOff e.slot = false := by
    simp only [State.backingOff, List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [ht y hy]
  have hready : s.ready e = true := by
    simp [State.ready, hb, State.busy, hr, State.foreground, hw]
  have hn : s.nextWant = some e := by simp [State.nextWant, hw, hready]
  have h1 : (s.startOne : Option (Stepped H)) = some { state := s.started e, effects := #[.send s.token e] } := by
    simp [State.startOne, hr, limit, hn]
  have h2 : (s.started e).startOne = (none : Option (Stepped H)) := by
    simp [State.startOne, State.nextWant, State.started, hw]
  simp only [State.start, hw, List.length_cons, List.length_nil, State.startAll, h1, Stepped.andThen, h2,
    Stepped.none]
  simp

theorem cycle_start_none (s : State) (e : Entry) (hw : s.wanted = [e]) (hb : s.backingOff e.slot = true) :
    (s.start : Stepped H) = Stepped.none s := by
  have hn : s.nextWant = none := by simp [State.nextWant, hw, State.ready, hb]
  simp [State.start, hw, State.startAll, State.startOne, hn]

/-- An idle machine takes a stored entry of a tag without a delay: its request goes out at once. -/
theorem cycle_added (s : State) (e : Entry) {pull : Bool} (hr : s.running = []) (hw : s.wanted = [])
    (ht : ∀ y ∈ s.waiting, y.timer = none) (hd : ¬ 0 < e.rule.delay) :
    (s.step (.added e pull) : Stepped H).state = ({ s with wanted := [e] } : State).started e ∧
      (s.step (.added e pull) : Stepped H).effects = #[.send s.token e] := by
  have hcov : s.covers e = false := by simp [State.covers, hr, hw]
  have hsup : s.superseded e = none := by simp [State.superseded, hr]
  have hen : (s.enqueue e : Stepped H) = Stepped.none { s with wanted := [e] } := by
    simp [State.enqueue, hd, insertWant, hw]
  have hst := cycle_start (H := H) { s with wanted := [e] } e hr rfl ht
  simp only [State.step, State.onAdded, hcov, Bool.false_eq_true, ite_false, hsup, hen, Stepped.andThen, hst,
    Stepped.none]
  exact ⟨trivial, by simp [State.token]⟩

/-- The state an idle machine waits in after taking a stored entry of a tag with a delay. -/
def delayed (s : State) (e : Entry) : State :=
  { s with wanted := [e], nextToken := s.nextToken + 1,
           waiting := { slot := e.slot, timer := some s.token, failures := s.failuresOf e.slot } ::
             s.waiting.filter (·.slot != e.slot) }

/-- An idle machine takes a stored entry of a tag with a delay: its timer starts. -/
theorem cycle_added_delay (s : State) (e : Entry) {pull : Bool} (hr : s.running = []) (hw : s.wanted = [])
    (ht : ∀ y ∈ s.waiting, y.timer = none) (hd : 0 < e.rule.delay) :
    (s.step (.added e pull) : Stepped H).state = delayed s e ∧
      (s.step (.added e pull) : Stepped H).effects = #[.startTimer s.token e.rule.delay] := by
  have hcov : s.covers e = false := by simp [State.covers, hr, hw]
  have hsup : s.superseded e = none := by simp [State.superseded, hr]
  have hb : s.backingOff e.slot = false := by
    simp only [State.backingOff, List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [ht y hy]
  have hen : (s.enqueue e : Stepped H) = { state := delayed s e, effects := #[.startTimer s.token e.rule.delay] } := by
    simp [State.enqueue, hd, insertWant, hw, hb, delayed, State.token]
  have hst := cycle_start_none (H := H) (delayed s e) e rfl (by simp [delayed, State.backingOff, State.token])
  simp only [State.step, State.onAdded, hcov, Bool.false_eq_true, ite_false, hsup, hen, Stepped.andThen, hst,
    Stepped.none]
  exact ⟨trivial, by simp⟩

/-- The delay's timer fires: the request goes out. -/
theorem cycle_fired (s : State) (e : Entry) (hr : s.running = []) (ht : ∀ y ∈ s.waiting, y.timer = none) :
    let s' : State := { delayed s e with waiting := (delayed s e).waiting.map fun w =>
                          if w.timer == some s.token then { w with timer := none } else w }
    ((delayed s e).step (.timerFired s.token) : Stepped H) = { state := s'.started e, effects := #[.send s'.token e] } := by
  intro s'
  have hany : (delayed s e).waiting.any (·.timer == some s.token) = true := by simp [delayed]
  have hw' : ∀ y ∈ s'.waiting, y.timer = none := by
    intro y hy
    simp only [s', List.mem_map] at hy
    obtain ⟨y0, hy0, rfl⟩ := hy
    split
    · rfl
    · rename_i hne
      simp only [delayed, List.mem_cons, List.mem_filter] at hy0
      rcases hy0 with rfl | ⟨hy0, _⟩
      · simp at hne
      · exact ht y0 hy0
  simp only [State.step, State.onTimerFired, hany, ite_true]
  exact cycle_start s' e (by simp [s', delayed, hr]) (by simp [s', delayed]) hw'

theorem cycle_answer (s : State) (o : Op) (hr : s.running = [o]) (hst : o.stage = .request) (c : H) :
    s.step (.answered o.token (.ok c)) =
      { state := s.advance o, effects := #[.commit s.token o.request (.applied o.entry c)] } := by
  simp [State.step, hr, hst, State.onAnswer, State.commit]

theorem cycle_committed (s : State) (g : Op) (hr : s.running = [g]) (hst : g.stage = .committing)
    (hw : s.wanted = []) :
    (s.step (.committed g.token) : Stepped H).effects = #[] ∧
      (s.step (.committed g.token) : Stepped H).state.running = [] ∧
      (s.step (.committed g.token) : Stepped H).state.wanted = [] ∧
      ∀ y ∈ (s.step (.committed g.token) : Stepped H).state.waiting, y ∈ s.waiting := by
  simp only [State.step, hr, List.find?_cons, beq_self_eq_true, hst, State.onCommitted, State.start, State.drop, hw]
  simp only [List.filter_cons, bne_self_eq_false, Bool.false_eq_true, ite_false, List.filter_nil, List.length_nil,
    State.startAll, Stepped.none]
  simp only [true_and]
  exact fun y hy => (List.mem_filter.mp hy).1

end SyncCore.Outbox

namespace Model

open SyncCore SyncCore.Outbox

/-! ### The inbox holds only the world's inputs -/

/-- The inbox never holds an input the host feeds directly. -/
def ObKinds (w : OutboxWorld) : Prop := ∀ x ∈ w.inbox, x.fed = false

theorem ObKinds.next {w w' : OutboxWorld} (hk : ObKinds w) {c : ObChoice} (h : w.next c = some w') :
    ObKinds w' := by
  have app : ∀ (l : List (Input Token)) (y : Input Token), (∀ x ∈ l, x.fed = false) → y.fed = false →
      ∀ x ∈ l ++ [y], x.fed = false := by
    intro l y hl hy x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact hl x hx
    · exact hy
  have feed : ∀ (v : OutboxWorld) (x : Input Token), ObKinds v → ObKinds (v.feed x) := by
    intro v x hv; unfold OutboxWorld.feed; split <;> exact hv
  cases c with
  | perform i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t r p =>
      obtain ⟨_, _, _, h4, _⟩ := ob_commit_flight { w with effects := w.effects.eraseIdx i } t r
      intro x hx; simp only [OutboxWorld.performEffect] at hx; rw [h4] at hx; exact app _ _ hk rfl x hx
    | cancel t => exact fun x hx => hk x (List.mem_filter.mp hx).1
    | _ => exact hk
  | answer i | fail i | reject i | fire i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact app _ _ hk rfl
  | deliver i =>
    simp only [OutboxWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact feed _ _ (fun y hy => hk y (List.mem_of_mem_eraseIdx hy))
    · cases h
  | want i =>
    simp only [OutboxWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h; exact feed _ _ hk
    · cases h
  | change k pull =>
    simp only [OutboxWorld.next, Option.some.injEq] at h
    subst h; exact hk

theorem obKinds_always {w : OWorld} (h : OReachable w) : ObKinds w.ob := by
  induction h with
  | initial => intro x hx; simp at hx
  | fresh => intro x hx; simp at hx
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [OWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      unfold OutboxWorld.afterMain
      split
      · intro x hx; simp [OutboxWorld.killed] at hx
      · split <;> exact ih
      · split <;> exact ih
      · exact ih
    | ob c =>
      simp only [OWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨ob, hob, rfl⟩ := hc
      exact ih.next hob

/-! ### The drain's measure -/

def obFails (w : OutboxWorld) : Nat := (w.inbox.filter Input.isFail).length

def obWeight (w : OutboxWorld) : Nat :=
  (w.effects.map Outbox.effW).sum + 4 * w.requests.length + 2 * w.timers.length + (w.inbox.map Outbox.inW).sum +
    (w.core.map State.idle).getD 0

theorem ob_fails_filter (l : List (Input Token)) (p : Input Token → Bool) :
    ((l.filter p).filter Input.isFail).length ≤ (l.filter Input.isFail).length := by
  rw [List.filter_filter]
  exact filter_length_le _ _ _ (fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1)

/-- An effect performed: the failed inputs do not grow, and the weight drops below the effect's. -/
theorem ob_perform_weight (v : OutboxWorld) (e : Effect Token) :
    obFails (v.performEffect e) ≤ obFails v ∧ obWeight (v.performEffect e) < obWeight v + Outbox.effW e := by
  have hc := ob_perform_core v e
  cases e with
  | send t k =>
    simp only [obFails, obWeight, OutboxWorld.performEffect, List.length_append, List.length_singleton, Outbox.effW]
    omega
  | startTimer t ms =>
    simp only [obFails, obWeight, OutboxWorld.performEffect, List.length_append, List.length_singleton, Outbox.effW]
    omega
  | cancel t =>
    refine ⟨ob_fails_filter _ _, ?_⟩
    have h1 : (v.performEffect (.cancel t)).requests.length ≤ v.requests.length := List.length_filter_le _ _
    have h2 : ((v.performEffect (.cancel t)).inbox.map Outbox.inW).sum ≤ (v.inbox.map Outbox.inW).sum :=
      rs_sum_filter_le' _ _ _
    have h3 : (v.performEffect (.cancel t)).effects = v.effects := rfl
    have h4 : (v.performEffect (.cancel t)).timers = v.timers := rfl
    simp only [obWeight, hc, h3, h4, Outbox.effW]
    omega
  | commit t r p =>
    obtain ⟨h1, h2, h3, h4, h5⟩ := ob_commit_flight v t r
    simp only [obFails, obWeight, OutboxWorld.performEffect, h1, h2, h3, h4, h5, List.filter_append,
      List.length_append, List.map_append, List.sum_append, List.filter_cons, List.filter_nil, Input.isFail,
      Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, Outbox.inW,
      Outbox.effW]
    omega

/-- One quiescent step of the drain: the first effect, request, timer or input in flight. It drops a failed input, or
keeps them and lowers the weight. -/
theorem ob_drain_step {w : OutboxWorld} (li : ObLInv w) (hk : ObKinds w) {s : State}
    (hc : w.core = some s) (hq : ¬ ObQuiet w) :
    ∃ c : ObChoice, c.quiescent = true ∧ ∃ w', w.next c = some w' ∧ obFails w' ≤ obFails w ∧
      (obFails w' < obFails w ∨ obWeight w' < obWeight w) := by
  have m := li.on s hc
  cases he : w.effects with
  | cons e rest =>
    refine ⟨.perform 0, rfl, _, by simp [OutboxWorld.next, he]; rfl, ?_⟩
    obtain ⟨hf, hwt⟩ := ob_perform_weight { w with effects := rest } e
    have hw0 : obWeight ({ w with effects := rest } : OutboxWorld) + Outbox.effW e = obWeight w := by
      simp only [obWeight, he, List.map_cons, List.sum_cons]; omega
    exact ⟨hf, Or.inr (by omega)⟩
  | nil =>
    cases hr : w.requests with
    | cons r rest =>
      refine ⟨.answer 0, rfl, _, by simp [OutboxWorld.next, hr]; rfl, ?_⟩
      simp only [obFails, obWeight, hr, OutboxWorld.answerRequest, List.filter_append, List.map_append,
        List.sum_append, List.length_append, Input.isFail, List.filter_cons, List.filter_nil, Bool.false_eq_true,
        ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, Outbox.inW, List.length_cons]
      omega
    | nil =>
      cases ht : w.timers with
      | cons t rest =>
        refine ⟨.fire 0, rfl, _, by simp [OutboxWorld.next, ht]; rfl, ?_⟩
        simp only [obFails, obWeight, ht, List.length_cons, List.filter_append, List.map_append,
          List.sum_append, List.length_append, Input.isFail, List.filter_cons, List.filter_nil,
          Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons,
          List.sum_nil, Outbox.inW]
        omega
      | nil =>
        cases hi : w.inbox with
        | nil => exact absurd ⟨he, hr, ht, hi⟩ hq
        | cons x rest =>
          have hc1 : ({ w with inbox := rest } : OutboxWorld).core = some s := hc
          have hnext : w.next (.deliver 0) = some (({ w with inbox := rest } : OutboxWorld).feed x) := by
            unfold OutboxWorld.next
            simp only [show w.core.isSome = true by simp [hc], ite_true, hi]
            rfl
          refine ⟨.deliver 0, rfl, _, hnext, ?_⟩
          rw [ob_feed_eq hc1]
          have hfd : x.fed = false := hk x (by rw [hi]; exact List.mem_cons_self)
          by_cases hf : x.isFail = true
          · simp only [obFails, hi, List.filter_cons, hf, ite_true, List.length_cons]
            exact ⟨Nat.le_succ _, Or.inl (Nat.lt_succ_self _)⟩
          · have hf' : x.isFail = false := by simpa using hf
            have hwt := (step_live s m.nodup m.fresh m.sat x).1.weight hf' hfd
            simp only [obFails, obWeight, hi, hc, List.filter_cons, hf', Bool.false_eq_true, ite_false,
              List.map_cons, List.sum_cons, Option.map_some, Option.getD_some, List.map_append,
              List.sum_append, he, hr, ht] at hwt ⊢
            refine ⟨Nat.le_refl _, Or.inr ?_⟩
            simp at hwt ⊢
            omega

/-! ### Quiescent runs of the combined world -/

inductive OQuiescentRun : OWorld → OWorld → Prop
  | refl (w : OWorld) : OQuiescentRun w w
  | step : OQuiescentStep w w₁ → OQuiescentRun w₁ w₂ → OQuiescentRun w w₂

theorem OQuiescentRun.trans {a b c : OWorld} (r1 : OQuiescentRun a b) (r2 : OQuiescentRun b c) : OQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem OQuiescentStep.reachable {w w' : OWorld} (h : OReachable w) (s : OQuiescentStep w w') : OReachable w' := by
  cases s with
  | main c _ _ hn => exact .step h (.next _ hn)
  | ob c _ hn => exact .step h (.next _ hn)

theorem OQuiescentRun.reachable {w w' : OWorld} (h : OReachable w) (r : OQuiescentRun w w') : OReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (s.reachable h)

theorem ob_qstep {W : OWorld} {c : ObChoice} (hq : c.quiescent = true) {ob' : OutboxWorld}
    (hn : W.ob.next c = some ob') : OQuiescentStep W { W with ob := ob' } :=
  .ob c hq (by simp [OWorld.next, hn])

/-- The drain: from a reachable world whose outbox core runs, outbox quiescent steps reach a quiet one, the M3 world
as it was. -/
theorem ob_drain {W : OWorld} (h : OReachable W) (hc : W.ob.core.isSome = true) :
    ∃ W', OQuiescentRun W W' ∧ W'.main = W.main ∧ ObQuiet W'.ob ∧ W'.ob.core.isSome = true := by
  suffices key : ∀ nf nw, ∀ W : OWorld, OReachable W → W.ob.core.isSome = true → obFails W.ob = nf →
      obWeight W.ob ≤ nw →
      ∃ W', OQuiescentRun W W' ∧ W'.main = W.main ∧ ObQuiet W'.ob ∧ W'.ob.core.isSome = true from
    key _ _ W h hc rfl (Nat.le_refl _)
  intro nf
  induction nf using Nat.strongRecOn with
  | ind nf ihf =>
    intro nw
    induction nw with
    | zero =>
      intro W h hc hf hw
      by_cases hq : ObQuiet W.ob
      · exact ⟨W, .refl W, rfl, hq, hc⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, ob', hn, hf1, hdec⟩ := ob_drain_step (obLInv_always h) (obKinds_always h) hs hq
        have st := ob_qstep (W := W) hcq hn
        have hc' : ({ W with ob := ob' } : OWorld).ob.core.isSome = true := by
          simp only; rw [ob_next_core_isSome hn]; exact hc
        by_cases hlt : obFails ob' < nf
        · obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihf _ (hf ▸ hlt) (obWeight ob') { W with ob := ob' } (st.reachable h) hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hc''⟩
        · exfalso; rcases hdec with h1 | h1 <;> omega
    | succ nw ihw =>
      intro W h hc hf hw
      by_cases hq : ObQuiet W.ob
      · exact ⟨W, .refl W, rfl, hq, hc⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, ob', hn, hf1, hdec⟩ := ob_drain_step (obLInv_always h) (obKinds_always h) hs hq
        have st := ob_qstep (W := W) hcq hn
        have hr' := st.reachable h
        have hc' : ({ W with ob := ob' } : OWorld).ob.core.isSome = true := by
          simp only; rw [ob_next_core_isSome hn]; exact hc
        by_cases hlt : obFails ob' < nf
        · obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihf _ (hf ▸ hlt) (obWeight ob') { W with ob := ob' } hr' hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hc''⟩
        · have hf' : obFails ob' = nf := by omega
          have hwlt : obWeight ob' < obWeight W.ob := by
            rcases hdec with h1 | h1
            · omega
            · exact h1
          obtain ⟨W', r, hm, hq', hc''⟩ :=
            ihw { W with ob := ob' } hr' hc' hf' (by show obWeight ob' ≤ nw; omega)
          exact ⟨W', .step st r, hm, hq', hc''⟩

/-! ### A quiet world -/

/-- With nothing in flight, nothing runs, no slot waits on a timer and nothing is wanted (each would have something in
flight, and with a slot free a want would be ready: a foreground one, or with none queued and nothing running, any). -/
theorem ob_quiet_facts {w : OutboxWorld} {s : State} (m : ObLOn w s) (hq : ObQuiet w) :
    s.running = [] ∧ (∀ y ∈ s.waiting, y.timer = none) ∧ s.wanted = [] := by
  obtain ⟨he, hr, ht, hi⟩ := hq
  have hrun : s.running = [] := by
    cases hs : s.running with
    | nil => rfl
    | cons g rest =>
      exfalso
      rcases m.ev g (by rw [hs]; exact List.mem_cons_self) with h | h | ⟨y, hy, _⟩
      · unfold Op.evIn at h; rw [he] at h; split at h <;> simp at h
      · unfold ObReqEv at h; rw [hr] at h; split at h <;> simp at h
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
  have hb : ∀ k, s.backingOff k = false := by
    intro k
    simp only [State.backingOff, List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [hwait y hy]
  have hbusy : ∀ k, s.busy k = false := by intro k; simp [State.busy, hrun]
  cases hw : s.wanted with
  | nil => rfl
  | cons x rest =>
    exfalso
    unfold State.nextWant at hn
    have hnone := List.find?_eq_none.mp hn
    by_cases hfg : s.foreground = true
    · have : ∃ v ∈ s.wanted, v.background = false := by
        simp only [State.foreground, hrun, List.any_nil, Bool.or_false, List.any_eq_true] at hfg
        obtain ⟨v, hv, hvb⟩ := hfg
        exact ⟨v, hv, by simpa using hvb⟩
      obtain ⟨v, hv, hvb⟩ := this
      exact hnone v hv (by simp [State.ready, hb, hbusy, hvb])
    · exact hnone x (by rw [hw]; exact List.mem_cons_self) (by simp [State.ready, hb, hbusy, hfg])

/-! ### One cycle per stored entry -/

/-- From a quiet world with an idle machine, quiescent steps feed the first stored entry and bring its request to the
point of going out: at once, or after a delayed tag's timer runs out. -/
theorem ob_to_send {W : OWorld} {s : State} (hc : W.ob.core = some s) (hq : ObQuiet W.ob) (hrun : s.running = [])
    (hwanted : s.wanted = []) (hwait : ∀ y ∈ s.waiting, y.timer = none) {x : ObEntry} {rest : List ObEntry}
    (hst : W.ob.stored = x :: rest) :
    ∃ WS sS o, OQuiescentRun W WS ∧ WS.main = W.main ∧ WS.ob.core = some sS ∧
      WS.ob.effects = [.send o.token x.entry] ∧ WS.ob.requests = [] ∧ WS.ob.timers = [] ∧ WS.ob.inbox = [] ∧
      WS.ob.stored = W.ob.stored ∧ WS.ob.answered = W.ob.answered ∧ WS.ob.server = W.ob.server ∧
      sS.running = [o] ∧ o.stage = .request ∧ o.request = o.token ∧ o.entry = x.entry ∧ sS.wanted = [] ∧
      ∀ y ∈ sS.waiting, y.timer = none := by
  obtain ⟨he, hr, ht, hin⟩ := hq
  let e := x.entry
  have hcov : s.covers e = false := by simp [State.covers, hrun, hwanted]
  have hget : W.ob.stored[0]? = some x := by rw [hst]; rfl
  by_cases hd : 0 < e.rule.delay
  · obtain ⟨h1, h2⟩ := cycle_added_delay (H := Token) s e hrun hwanted hwait hd
    let τ0 := s.token
    let w1 : OutboxWorld := { W.ob with core := some (delayed s e), effects := [.startTimer τ0 e.rule.delay] }
    have hn1 : W.ob.next (.want 0) = some w1 := by
      simp only [OutboxWorld.next, hc, hget]
      rw [rs_ite_neg (by simp [e] at hcov ⊢; exact hcov), ob_feed_eq hc, h1, h2]
      simp [w1, he, τ0]
    let w2 : OutboxWorld := { w1 with effects := [], timers := [τ0] }
    have hn2 : w1.next (.perform 0) = some w2 := by
      simp [OutboxWorld.next, w1, w2, OutboxWorld.performEffect, ht]
    let w3 : OutboxWorld := { w2 with timers := [], inbox := [.timerFired τ0] }
    have hn3 : w2.next (.fire 0) = some w3 := by
      simp [OutboxWorld.next, w2, w3, w1, hin]
    let s' : State := { delayed s e with waiting := (delayed s e).waiting.map fun w =>
                          if w.timer == some s.token then { w with timer := none } else w }
    have hfire := cycle_fired (H := Token) s e hrun hwait
    let w4 : OutboxWorld := { w3 with inbox := [], core := some (s'.started e), effects := [.send s'.token e] }
    have hn4 : w3.next (.deliver 0) = some w4 := by
      have hc3 : ({ w3 with inbox := [] } : OutboxWorld).core = some (delayed s e) := rfl
      simp only [OutboxWorld.next, show w3.core.isSome = true from rfl, ite_true]
      rw [show w3.inbox[0]? = some (.timerFired τ0) from rfl, Option.map_some]
      rw [show w3.inbox.eraseIdx 0 = [] from rfl, ob_feed_eq hc3]
      simp only [τ0] at hfire ⊢
      rw [hfire]
      simp [w4, w3, w2, s']
    let o : Op := { token := s'.token, entry := e, failures := s'.failuresOf e.slot, stage := .request,
                    request := s'.token }
    refine ⟨{ W with ob := w4 }, s'.started e, o, ?_, rfl, rfl, rfl, hr, rfl, rfl, rfl, rfl, rfl, ?_, rfl, rfl, rfl,
      ?_, ?_⟩
    · exact .step (ob_qstep (W := W) rfl hn1)
        (.step (ob_qstep (W := { W with ob := w1 }) rfl hn2)
        (.step (ob_qstep (W := { W with ob := w2 }) rfl hn3)
        (.step (ob_qstep (W := { W with ob := w3 }) rfl hn4) (.refl _))))
    · simp [State.started, s', delayed, hrun, o]
    · simp [State.started, s', delayed]
    · intro y hy
      simp only [State.started, s', List.mem_map] at hy
      obtain ⟨y0, hy0, rfl⟩ := hy
      split
      · rfl
      · rename_i hne
        simp only [delayed, List.mem_cons, List.mem_filter] at hy0
        rcases hy0 with rfl | ⟨hy0, _⟩
        · simp [State.token] at hne
        · exact hwait y0 hy0
  · obtain ⟨h1, h2⟩ := cycle_added (H := Token) s e hrun hwanted hwait hd
    let sS : State := ({ s with wanted := [e] } : State).started e
    let w1 : OutboxWorld := { W.ob with core := some sS, effects := [.send s.token e] }
    have hn1 : W.ob.next (.want 0) = some w1 := by
      simp only [OutboxWorld.next, hc, hget]
      rw [rs_ite_neg (by simp [e] at hcov ⊢; exact hcov), ob_feed_eq hc, h1, h2]
      simp [w1, he, sS]
    let o : Op := { token := s.token, entry := e, failures := s.failuresOf e.slot, stage := .request,
                    request := s.token }
    refine ⟨{ W with ob := w1 }, sS, o, .step (ob_qstep (W := W) rfl hn1) (.refl _), rfl, rfl, rfl, hr, ht, hin, rfl,
      rfl, rfl, ?_, rfl, rfl, rfl, ?_, ?_⟩
    · simp [sS, State.started, hrun, o, State.failuresOf, State.token]
    · simp [sS, State.started]
    · intro y hy; exact hwait y (by simpa [sS, State.started] using hy)

/-- The stored entry a want of it carries: its request takes it. -/
theorem ob_mem_carried (v : OutboxWorld) {x : ObEntry} (hx : x ∈ v.stored) : x ∈ v.carried x.entry :=
  List.mem_filter.mpr ⟨hx, by simp [ObEntry.entry]⟩

/-- From a request about to go out, quiescent steps send it, the server takes it, its commit removes what it carried
(the stored entry among it), and its end comes back: the machine idle again, the world quiet, the logs shorter. -/
theorem ob_from_send {V : OWorld} {sS : State} {o : Op} {x : ObEntry} (hc : V.ob.core = some sS)
    (he : V.ob.effects = [.send o.token x.entry]) (hr : V.ob.requests = []) (ht : V.ob.timers = [])
    (hin : V.ob.inbox = []) (hx : x ∈ V.ob.stored) (hrun : sS.running = [o]) (hst : o.stage = .request)
    (hreq : o.request = o.token) (hent : o.entry = x.entry) (hwanted : sS.wanted = []) :
    ∃ W', OQuiescentRun V W' ∧ W'.main = V.main ∧ ObQuiet W'.ob ∧ W'.ob.core.isSome = true ∧
      W'.ob.stored.length < V.ob.stored.length := by
  let v := V.ob
  let e := x.entry
  let τ := o.token
  let c := v.carried e
  -- 1. the request goes
  let v1 : OutboxWorld := { v with effects := [], requests := [(τ, c)] }
  have hn1 : v.next (.perform 0) = some v1 := by
    simp [OutboxWorld.next, v, he, OutboxWorld.performEffect, hr, v1, τ, c, e, OutboxWorld.carried]
  -- 2. the server takes it
  let v2 : OutboxWorld := { v1 with requests := [], server := v.server ++ c, answered := v.answered ++ [(τ, c, true)],
                                    inbox := [.answered τ (.ok τ)] }
  have hn2 : v1.next (.answer 0) = some v2 := by
    simp [OutboxWorld.next, v1, v2, OutboxWorld.answerRequest, hin, v]
  -- 3. the answer is delivered: the commit is the effect
  let s2 := sS.advance o
  let w3 : OutboxWorld := { v2 with inbox := [], core := some s2, effects := [.commit sS.token τ (.applied e τ)] }
  have hn3 : v2.next (.deliver 0) = some w3 := by
    have hc2 : ({ v2 with inbox := [] } : OutboxWorld).core = some sS := hc
    simp only [OutboxWorld.next, show v2.core.isSome = true by simp [v2, v1, v, hc], ite_true]
    rw [show v2.inbox[0]? = some (.answered τ (.ok τ)) from rfl, Option.map_some,
      show v2.inbox.eraseIdx 0 = [] from rfl, ob_feed_eq hc2, cycle_answer sS o hrun hst τ]
    simp [w3, v2, v1, s2, hreq, hent, τ, e]
  -- 4. the commit removes what the request carried
  let w4 : OutboxWorld := { w3 with effects := [], stored := v.stored.filter (fun y => !c.contains y),
                                    answered := (v.answered ++ [(τ, c, true)]).filter (·.1 != τ),
                                    inbox := [.committed sS.token] }
  have hn4 : w3.next (.perform 0) = some w4 := by
    simp only [OutboxWorld.next, w3, List.getElem?_cons_zero, Option.map_some, List.eraseIdx_cons_zero,
      OutboxWorld.performEffect, OutboxWorld.commitRequest]
    simp [w4, w3, v2, v1]
  -- 5. its end is delivered: nothing is left
  let o2 : Op := { o with token := sS.token, stage := .committing }
  have hs2r : s2.running = [o2] := by simp [s2, State.advance, hrun, o2, State.token]
  obtain ⟨hce, _, _, _⟩ := cycle_committed (H := Token) s2 o2 hs2r rfl (by simp [s2, State.advance, hwanted])
  let s3 := (s2.step (.committed sS.token) : Stepped Token).state
  let w5 : OutboxWorld := { w4 with inbox := [], core := some s3 }
  have hn5 : w4.next (.deliver 0) = some w5 := by
    have hc4 : ({ w4 with inbox := [] } : OutboxWorld).core = some s2 := rfl
    simp only [OutboxWorld.next, show w4.core.isSome = true from rfl, ite_true]
    rw [show w4.inbox[0]? = some (.committed sS.token) from rfl, Option.map_some,
      show w4.inbox.eraseIdx 0 = [] from rfl, ob_feed_eq hc4]
    have : (s2.step (.committed o2.token) : Stepped Token).effects.toList = [] := by rw [hce]
    simp only [Option.some.injEq]
    simp [w5, w4, s3, o2] at this ⊢
    try exact this
  refine ⟨{ V with ob := w5 }, ?_, rfl, ⟨rfl, rfl, ht, rfl⟩, rfl, ?_⟩
  · exact .step (ob_qstep (W := V) rfl hn1)
      (.step (ob_qstep (W := { V with ob := v1 }) rfl hn2)
      (.step (ob_qstep (W := { V with ob := v2 }) rfl hn3)
      (.step (ob_qstep (W := { V with ob := w3 }) rfl hn4)
      (.step (ob_qstep (W := { V with ob := w4 }) rfl hn5) (.refl _)))))
  · show (v.stored.filter (fun y => !c.contains y)).length < v.stored.length
    simp
    exact ⟨x, hx, ob_mem_carried v hx⟩

/-- From a quiet world whose outbox core runs, quiescent steps commit the first stored entry and come back quiet. -/
theorem ob_cycle {W : OWorld} (h : OReachable W) {s : State} (hc : W.ob.core = some s) (hq : ObQuiet W.ob)
    {x : ObEntry} {rest : List ObEntry} (hst : W.ob.stored = x :: rest) :
    ∃ W', OQuiescentRun W W' ∧ W'.main = W.main ∧ ObQuiet W'.ob ∧ W'.ob.core.isSome = true ∧
      W'.ob.stored.length < W.ob.stored.length := by
  have m := (obLInv_always h).on s hc
  obtain ⟨hrun, hwait, hwanted⟩ := ob_quiet_facts m hq
  obtain ⟨WS, sS, o, r1, hm1, hc1, he1, hr1, ht1, hi1, hs1, _, _, hrunS, hstS, hreqS, hentS, hwS, _⟩ :=
    ob_to_send hc hq hrun hwanted hwait hst
  have hx : x ∈ WS.ob.stored := by rw [hs1, hst]; exact List.mem_cons_self
  obtain ⟨W', r2, hm2, hq2, hc2, hlt⟩ := ob_from_send hc1 he1 hr1 ht1 hi1 hx hrunS hstS hreqS hentS hwS
  exact ⟨W', r1.trans r2, hm2.trans hm1, hq2, hc2, by rw [hs1] at hlt; exact hlt⟩

/-- From a quiet world whose outbox core runs, cycles commit every stored entry, each shortening the logs. -/
theorem ob_cycles (n : Nat) : ∀ W : OWorld, OReachable W → W.ob.core.isSome = true → ObQuiet W.ob →
    W.ob.stored.length ≤ n →
    ∃ W', OQuiescentRun W W' ∧ W'.main = W.main ∧ ObQuiet W'.ob ∧ W'.ob.stored = [] := by
  induction n with
  | zero =>
    intro W _ _ hq hm
    exact ⟨W, .refl W, rfl, hq, List.eq_nil_of_length_eq_zero (Nat.le_zero.mp hm)⟩
  | succ n ih =>
    intro W h hc hq hm
    cases hst : W.ob.stored with
    | nil => exact ⟨W, .refl W, rfl, hq, hst⟩
    | cons x rest =>
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
      obtain ⟨W2, r2, hm2, hq2, hc2, hlt⟩ := ob_cycle h hs hq hst
      obtain ⟨W3, r3, hm3, hq3, hn3⟩ := ih W2 (r2.reachable h) hc2 hq2 (by rw [hst] at hlt hm; simp at hlt hm; omega)
      exact ⟨W3, r2.trans r3, hm3.trans hm2, hq3, hn3⟩

/-- An M3 quiescent run, lifted to the combined world: the outbox follows it (kills, launches). -/
theorem ob_lift_main {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : OWorld, W.main = m → ∃ W', OQuiescentRun W W' ∧ W'.main = m' := by
  induction r with
  | refl => intro W hm; exact ⟨W, .refl W, hm⟩
  | @step w0 m1 nn m2 s _ ih =>
    intro W hm
    obtain ⟨c, hq, hwat, hn⟩ := s
    subst hm
    have st : OQuiescentStep W { main := m1, ob := W.ob.afterMain W.main c } :=
      .main c hq hwat (by simp [OWorld.next, hn])
    obtain ⟨W', r', hm'⟩ := ih { main := m1, ob := W.ob.afterMain W.main c } rfl
    exact ⟨W', .step st r', hm'⟩

/-- The M3 run to a terminal world, lifted: the M3 world synced, every channel synced, the outbox's core running. -/
theorem ob_main_phase {w : OWorld} (h : OReachable w) :
    ∃ W1, OQuiescentRun w W1 ∧ W1.ob.core.isSome = true ∧ ∀ W2 : OWorld, W2.main = W1.main → Synced W2.main ∧
      ∀ c ∈ W2.main.server.channels, ChannelSynced W2.main c.id := by
  have hm := ob_main_reachable h
  obtain ⟨_, m', r, ht⟩ := Proofs.run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1⟩ := ob_lift_main r w rfl
  have h1 := r1.reachable h
  have hcore : m'.core.isSome = true := by
    cases hco : m'.core with
    | some _ => rfl
    | none =>
      exfalso
      exact ht m'.launched (.next .launch rfl (Or.inl (Proofs.terminal_watches ht)) (by simp [World.next, hco]))
  have hsy := Proofs.terminal_synced hm' ht
  have hch := fun c (hc : c ∈ m'.server.channels) => Proofs.channel_terminal_synced hm' ht hc
  refine ⟨W1, r1, by rw [(oInv_always h1).link, hm1]; simp [hcore, Proofs.terminal_state hm' ht], ?_⟩
  intro W2 hm2
  rw [hm2, hm1]; exact ⟨hsy, hch⟩

/-! ### The theorem -/

/-- The outbox's liveness (*Synced*'s outbox clause, spec section 7): from every reachable world, quiescent steps reach
one where the account and every channel are synced (M3), the outbox is empty and the server reflects every local
change of a tag outside the background or a definite answer ended it, and nothing of the outbox's is in flight. -/
theorem ob_synced_reachable {w : OWorld} (h : OReachable w) :
    ∃ w', OQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      OutboxSynced w'.ob ∧ ObQuiet w'.ob := by
  obtain ⟨W1, r1, hc1, hsync⟩ := ob_main_phase h
  have h1 := r1.reachable h
  obtain ⟨W2, r2, hm2, hq2, hc2⟩ := ob_drain h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨W3, r3, hm3, hq3, hempty⟩ := ob_cycles _ W2 h2 hc2 hq2 (Nat.le_refl _)
  have h3 := r3.reachable h2
  obtain ⟨hs, hch⟩ := hsync W3 (hm3.trans hm2)
  refine ⟨W3, r1.trans (r2.trans r3), hs, hch, ⟨hempty, fun c hc => ?_⟩, hq3⟩
  rcases ob_change_kept h3 c (List.mem_filter.mp hc).1 with h1 | h1 | h1
  · exact absurd (hempty ▸ h1 : c ∈ ([] : List ObEntry)) (List.not_mem_nil)
  · exact Or.inl h1
  · exact Or.inr h1

/-- In particular, every slot of a tag outside the background has its newest local change (an edit, not a pull its
adder wrote) reflected by the server or definitely rejected. -/
theorem ob_synced_newest {w : OutboxWorld} (hs : OutboxSynced w) (c : ObEntry) (hc : c ∈ w.changes)
    (hb : c.background = false) (hp : c.pull = false) (_hnew : ∀ d ∈ w.changes, d.slot = c.slot → d.index ≤ c.index) :
    w.serverReflects c ∨ w.definitelyRejected c :=
  hs.2 c (List.mem_filter.mpr ⟨hc, by simp [hb, hp]⟩)

end Model
