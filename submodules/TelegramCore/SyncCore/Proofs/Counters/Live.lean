import Proofs.Counters.Base
import Proofs.Counters.Machine

/-!
The counters machine's liveness invariant (unread counters plan 4, Task 4), the Props of the Boolean clauses the seeded
sessions check (`CounterWorld.liveOnB`). While the machine runs:

- its operations' tokens are distinct and fresh, each waiting for one item on its way (`CtEv`: at the request stage its
  send, its request out or its answer in the inbox; committing, its commit or its `committed` input);
- no ready want is left unstarted with a slot free (`sat`);
- every timer it awaits (a backoff's, the arrival's quiet and cap timers, a re-ask's, a settle's) is on its way, their
  tokens fresh and apart;
- nothing ended (the world fails transiently only), no cancel, an arrival with its quiet timer, its screen the world's;
- every shown key not confirmed whose bit the host will not feed is covered: arriving, wanted, running, a re-ask timer,
  or to be asked again when its running confirmation ends; and a confirmation's keys at its `committed` input in the
  inbox are asked again, confirmed, fed or unsettled.

`ct_step_live`: every input the world feeds keeps the machine's part; `ctLInv_always`: every reachable world has them.
-/

namespace SyncCore.Counters

variable {H : Type}

/-! ### The machine's part -/

/-- A timer the state awaits: a backoff's, the arrival's quiet or cap timer, a re-ask's or a settle's. -/
def State.HasTimer (s : State) (t : Token) : Prop :=
  (∃ y ∈ s.waiting, y.timer = some t) ∨ s.quietTimer = some t ∨ s.capTimer = some t ∨
    (∃ e ∈ s.reAskTimers, e.2 = t) ∨ (∃ e ∈ s.settleTimers, e.2 = t)

/-- Key `k` is asked, or will be: arriving, wanted (a confirmation backing off is wanted again), running, a re-ask
timer, or to be asked again when its running confirmation ends. -/
def State.Covers (s : State) (k : Key) : Prop :=
  k ∈ s.arriving ∨ Want.confirm k ∈ s.wanted ∨ s.busy (.confirm k) = true ∨ (∃ e ∈ s.reAskTimers, e.1 = k) ∨
    k ∈ s.unsettled

/-- Key `k` asked, or to be, other than by a running confirmation: arriving, wanted, a re-ask timer, or unsettled
(what keeps it asked once a confirmation holding it ends). -/
def State.CCov (s : State) (k : Key) : Prop :=
  k ∈ s.arriving ∨ Want.confirm k ∈ s.wanted ∨ (∃ e ∈ s.reAskTimers, e.1 = k) ∨ k ∈ s.unsettled

/-- No ready want left unstarted with a slot free. -/
def State.sat (s : State) : Prop := s.running.length < limit → s.nextRequest = none

/-- Every timer's token below the next. -/
def State.TimersFresh (s : State) : Prop := ∀ t, s.HasTimer t → t.n < s.nextToken

def State.reAskToks (s : State) : List Token := s.reAskTimers.map (·.2)
def State.settleToks (s : State) : List Token := s.settleTimers.map (·.2)
def State.waitToks (s : State) : List Token := s.waiting.filterMap (·.timer)
def State.arrivalToks (s : State) : List Token := s.quietTimer.toList ++ s.capTimer.toList

/-- The timers' tokens apart by kind (a fired timer is taken from the one kind it belongs to), the re-ask timers'
distinct (firing one leaves the others). -/
def State.Apart (s : State) : Prop :=
  s.reAskToks.Nodup ∧ (∀ t ∈ s.reAskToks, t ∉ s.settleToks ∧ t ∉ s.waitToks ∧ t ∉ s.arrivalToks) ∧
    (∀ t ∈ s.settleToks, t ∉ s.waitToks ∧ t ∉ s.arrivalToks) ∧ ∀ t ∈ s.waitToks, t ∉ s.arrivalToks

/-- A shown key's confirmation backing off is wanted again, or the key is arriving (it came back on screen while its
confirmation backed off; the arrival wants it). -/
def State.Backoff (s : State) : Prop :=
  ∀ k, s.backingOff (.confirm k) = true → k ∈ s.visible → Want.confirm k ∈ s.wanted ∨ k ∈ s.arriving

/-- An unsettled key is shown, and its confirmation running or wanted (nothing else asks it again). -/
def State.UnsettledOk (s : State) : Prop :=
  ∀ k ∈ s.unsettled, k ∈ s.visible ∧ (s.busy (.confirm k) = true ∨ Want.confirm k ∈ s.wanted)

/-- What the machine keeps true by itself, every step. -/
structure State.Ok0 (s : State) : Prop where
  nodup : (s.running.map (·.token)).Nodup
  fresh : ∀ o ∈ s.running, o.token.n < s.nextToken
  timersFresh : s.TimersFresh
  apart : s.Apart
  ended : s.ended = []
  arriving : s.arriving ≠ [] → s.quietTimer.isSome = true
  asked : ∀ k ∈ s.asked, k ∈ s.visible
  backoff : s.Backoff

/-- ... and after every step, no ready want left unstarted with a slot free. -/
structure State.Ok (s : State) : Prop where
  base : s.Ok0
  sat : s.sat
  unsettled : s.UnsettledOk

/-- Input `x` is what operation `o` waits for at its stage. -/
def Op.evBy (o : Op) (x : Input H) : Prop :=
  match o.stage, x with
  | .request, .answered t _ => t = o.token
  | .committing, .committed t _ => t = o.token
  | _, _ => False

/-- The effect operation `o`'s stage made is among `es`. -/
def Op.evIn (o : Op) (es : List (Effect H)) : Prop :=
  match o.stage with
  | .request => Effect.send o.token o.request ∈ es
  | .committing => ∃ p, Effect.commit o.token p ∈ es

theorem Op.evIn_mono {o : Op} {es es' : List (Effect H)} (hs : ∀ e ∈ es, e ∈ es') : o.evIn es → o.evIn es' := by
  unfold Op.evIn
  cases o.stage
  · exact hs _
  · exact fun ⟨p, hp⟩ => ⟨p, hs _ hp⟩

def Input.timerOf : Input H → Option Token
  | .timerFired t => some t
  | _ => none

/-- An input the world gives: a failure is transient, a commit's end is `done` and ends no key. -/
def Input.benign : Input H → Prop
  | .answered _ (.failed e) => e.isDefinite = false
  | .committed _ r => ∃ again, r = .done again []
  | _ => True

/-- The token an effect names. -/
def Effect.tok : Effect H → Token
  | .send t _ | .commit t _ | .startTimer t _ | .cancel t => t

/-- An internal change of the machine that consumes nothing: what it keeps is the old, what it adds is fresh with its
effect among the new ones; it emits sends, commits and timers only; coverage of a shown key only grows; and it keeps
what the machine keeps by itself. -/
structure Tr (s : State) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  run : ∀ o ∈ st.state.running, o ∈ s.running ∨
    (s.nextToken ≤ o.token.n ∧ o.token.n < st.state.nextToken ∧ o.evIn st.effects.toList)
  timer : ∀ t, st.state.HasTimer t → s.HasTimer t ∨
    (s.nextToken ≤ t.n ∧ t.n < st.state.nextToken ∧ ∃ ms, Effect.startTimer t ms ∈ st.effects.toList)
  effs : ∀ e ∈ st.effects.toList, (∀ t, e ≠ .cancel t) ∧ s.nextToken ≤ e.tok.n ∧ e.tok.n < st.state.nextToken
  effNodup : (st.effects.toList.map Effect.tok).Nodup
  /-- No commit: only an answer's commits, which `commit_trx` makes. -/
  noCommit : ∀ e ∈ st.effects.toList, ∀ t p, e ≠ .commit t p
  cover : ∀ k ∈ s.visible, s.Covers k → st.state.Covers k
  visible : st.state.visible = s.visible
  nodup : (s.running.map (·.token)).Nodup → (∀ o ∈ s.running, o.token.n < s.nextToken) →
    (st.state.running.map (·.token)).Nodup
  apart : s.Apart → s.TimersFresh → st.state.Apart
  ended : ∀ k ∈ st.state.ended, k ∈ s.ended
  arriving : (s.arriving ≠ [] → s.quietTimer.isSome = true) → st.state.arriving ≠ [] →
    st.state.quietTimer.isSome = true
  asked : (∀ k ∈ s.asked, k ∈ s.visible) → ∀ k ∈ st.state.asked, k ∈ st.state.visible
  backoff : s.Backoff → st.state.Backoff
  /-- A shown key held by a confirmation that keeps running stays asked other than by it. -/
  held : (∀ o ∈ s.running, o.token.n < s.nextToken) → ∀ o ∈ s.running, o ∈ st.state.running →
    ∀ k ∈ s.visible, o.request.slots.contains (.confirm k) = true → s.CCov k → st.state.CCov k
  unsettled : s.UnsettledOk → st.state.UnsettledOk

theorem State.CCov.mono {s s' : State} {k : Key} (h : s.CCov k) (ha : k ∈ s.arriving → k ∈ s'.arriving)
    (hw : Want.confirm k ∈ s.wanted → Want.confirm k ∈ s'.wanted)
    (hr : (∃ e ∈ s.reAskTimers, e.1 = k) → ∃ e ∈ s'.reAskTimers, e.1 = k) (hu : k ∈ s.unsettled → k ∈ s'.unsettled) :
    s'.CCov k := by
  rcases h with h | h | h | h
  · exact Or.inl (ha h)
  · exact Or.inr (Or.inl (hw h))
  · exact Or.inr (Or.inr (Or.inl (hr h)))
  · exact Or.inr (Or.inr (Or.inr (hu h)))

theorem Tr.none (s : State) : Tr s (Stepped.none s : Stepped H) where
  mono := Nat.le_refl _
  run := fun o h => Or.inl h
  timer := fun t h => Or.inl h
  effs := by simp [Stepped.none]
  effNodup := by simp [Stepped.none]
  noCommit := by simp [Stepped.none]
  cover := fun _ _ h => h
  visible := rfl
  nodup := fun h _ => h
  apart := fun h _ => h
  ended := fun _ h => h
  arriving := id
  asked := id
  backoff := id
  held := fun _ _ _ _ _ _ _ h => h
  unsettled := id

theorem Tr.fresh {s : State} {st : Stepped H} (h : Tr s st) (hf : ∀ o ∈ s.running, o.token.n < s.nextToken) :
    ∀ o ∈ st.state.running, o.token.n < st.state.nextToken := fun o ho =>
  (h.run o ho).elim (fun h' => Nat.lt_of_lt_of_le (hf o h') h.mono) (fun h' => h'.2.1)

theorem Tr.timersFresh {s : State} {st : Stepped H} (h : Tr s st) (hf : s.TimersFresh) : st.state.TimersFresh :=
  fun t ht => (h.timer t ht).elim (fun h' => Nat.lt_of_lt_of_le (hf t h') h.mono) (fun h' => h'.2.1)

theorem Tr.ok0 {s : State} {st : Stepped H} (h : Tr s st) (ho : s.Ok0) : st.state.Ok0 where
  nodup := h.nodup ho.nodup ho.fresh
  fresh := h.fresh ho.fresh
  timersFresh := h.timersFresh ho.timersFresh
  apart := h.apart ho.apart ho.timersFresh
  ended := by
    cases he : st.state.ended with
    | nil => rfl
    | cons k _ =>
      have := h.ended k (by rw [he]; exact List.mem_cons_self ..)
      rw [ho.ended] at this; cases this
  arriving := h.arriving ho.arriving
  asked := h.asked ho.asked
  backoff := h.backoff ho.backoff

theorem Tr.trans {s : State} {x : Stepped H} {f : State → Stepped H} (hx : Tr s x) (hy : Tr x.state (f x.state)) :
    Tr s (x.andThen f) where
  mono := Nat.le_trans hx.mono hy.mono
  run := by
    intro o ho
    rcases hy.run o ho with ho | ⟨h1, h2, h3⟩
    · rcases hx.run o ho with ho | ⟨h1, h2, h3⟩
      · exact Or.inl ho
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono,
          Op.evIn_mono (fun e he => by simp [Stepped.andThen, he]) h3⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, Op.evIn_mono (fun e he => by simp [Stepped.andThen, he]) h3⟩
  timer := by
    intro t ht
    rcases hy.timer t ht with ht | ⟨h1, h2, ms, hm⟩
    · rcases hx.timer t ht with ht | ⟨h1, h2, ms, hm⟩
      · exact Or.inl ht
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono, ms, by simp [Stepped.andThen, hm]⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, ms, by simp [Stepped.andThen, hm]⟩
  effs := by
    intro e he
    simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · obtain ⟨h1, h2, h3⟩ := hx.effs e he; exact ⟨h1, h2, Nat.lt_of_lt_of_le h3 hy.mono⟩
    · obtain ⟨h1, h2, h3⟩ := hy.effs e he; exact ⟨h1, Nat.le_trans hx.mono h2, h3⟩
  effNodup := by
    simp only [Stepped.andThen, Array.toList_append, List.map_append]
    refine List.nodup_append.mpr ⟨hx.effNodup, hy.effNodup, ?_⟩
    intro a ha b hb hab
    obtain ⟨e1, he1, rfl⟩ := List.mem_map.mp ha
    obtain ⟨e2, he2, rfl⟩ := List.mem_map.mp hb
    have h1 := (hx.effs e1 he1).2.2
    have h2 := (hy.effs e2 he2).2.1
    rw [hab] at h1; omega
  noCommit := by
    intro e he
    simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · exact hx.noCommit e he
    · exact hy.noCommit e he
  cover := fun k hk h => hy.cover k (hx.visible ▸ hk) (hx.cover k hk h)
  visible := hy.visible.trans hx.visible
  nodup := fun hn hf => hy.nodup (hx.nodup hn hf) (hx.fresh hf)
  apart := fun ha hf => hy.apart (hx.apart ha hf) (hx.timersFresh hf)
  ended := fun k hk => hx.ended k (hy.ended k hk)
  arriving := fun h => hy.arriving (hx.arriving h)
  asked := fun h => hy.asked (hx.asked h)
  backoff := fun h => hy.backoff (hx.backoff h)
  held := by
    intro hf o ho ho' k hk hs h
    have hox : o ∈ x.state.running := by
      rcases hy.run o ho' with h1 | ⟨h1, _, _⟩
      · exact h1
      · exact absurd (Nat.lt_of_lt_of_le (hf o ho) hx.mono) (Nat.not_lt.mpr h1)
    exact hy.held (hx.fresh hf) o hox ho' k (by rw [hx.visible]; exact hk) hs (hx.held hf o ho hox k hk hs h)
  unsettled := fun h => hy.unsettled (hx.unsettled h)

theorem State.HasTimer.of_eq {s s' : State} (hw : s'.waiting = s.waiting) (hq : s'.quietTimer = s.quietTimer)
    (hc : s'.capTimer = s.capTimer) (hr : s'.reAskTimers = s.reAskTimers) (hs : s'.settleTimers = s.settleTimers)
    {t : Token} (h : s'.HasTimer t) : s.HasTimer t := by
  unfold State.HasTimer at *; rw [hw, hq, hc, hr, hs] at h; exact h

theorem State.hasTimer_of_toks {s : State} {t : Token} :
    (t ∈ s.reAskToks → s.HasTimer t) ∧ (t ∈ s.settleToks → s.HasTimer t) ∧ (t ∈ s.waitToks → s.HasTimer t) ∧
      (t ∈ s.arrivalToks → s.HasTimer t) := by
  refine ⟨fun h => ?_, fun h => ?_, fun h => ?_, fun h => ?_⟩
  · obtain ⟨e, he, rfl⟩ := List.mem_map.mp h; exact Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, rfl⟩)))
  · obtain ⟨e, he, rfl⟩ := List.mem_map.mp h; exact Or.inr (Or.inr (Or.inr (Or.inr ⟨e, he, rfl⟩)))
  · obtain ⟨y, hy, hyt⟩ := List.mem_filterMap.mp h; exact Or.inl ⟨y, hy, hyt⟩
  · rcases List.mem_append.mp h with h | h
    · exact Or.inr (Or.inl (Option.mem_toList.mp h))
    · exact Or.inr (Or.inr (Or.inl (Option.mem_toList.mp h)))

theorem State.fresh_notIn {s : State} (hf : s.TimersFresh) {t : Token} (ht : s.nextToken ≤ t.n) :
    t ∉ s.reAskToks ∧ t ∉ s.settleToks ∧ t ∉ s.waitToks ∧ t ∉ s.arrivalToks := by
  have hs := @State.hasTimer_of_toks s t
  exact ⟨fun h => absurd (hf t (hs.1 h)) (Nat.not_lt.mpr ht), fun h => absurd (hf t (hs.2.1 h)) (Nat.not_lt.mpr ht),
    fun h => absurd (hf t (hs.2.2.1 h)) (Nat.not_lt.mpr ht), fun h => absurd (hf t (hs.2.2.2 h)) (Nat.not_lt.mpr ht)⟩

/-- The timers' tokens stay apart when each kind keeps old tokens or takes fresh ones, the fresh ones apart by kind. -/
theorem State.Apart.extend {s s' : State} (h : s.Apart) (hf : s.TimersFresh) (hnd : s'.reAskToks.Nodup)
    {fr fs fw fa : List Token} (hfr : ∀ t, t ∈ fr ∨ t ∈ fs ∨ t ∈ fw ∨ t ∈ fa → s.nextToken ≤ t.n)
    (d1 : ∀ t ∈ fr, t ∉ fs ∧ t ∉ fw ∧ t ∉ fa) (d2 : ∀ t ∈ fs, t ∉ fw ∧ t ∉ fa) (d3 : ∀ t ∈ fw, t ∉ fa)
    (hr : ∀ t ∈ s'.reAskToks, t ∈ s.reAskToks ∨ t ∈ fr) (hs : ∀ t ∈ s'.settleToks, t ∈ s.settleToks ∨ t ∈ fs)
    (hw : ∀ t ∈ s'.waitToks, t ∈ s.waitToks ∨ t ∈ fw) (ha : ∀ t ∈ s'.arrivalToks, t ∈ s.arrivalToks ∨ t ∈ fa) :
    s'.Apart := by
  have old : ∀ t, s.HasTimer t → s.nextToken ≤ t.n → False := fun t h1 h2 => absurd (hf t h1) (Nat.not_lt.mpr h2)
  have ht := @State.hasTimer_of_toks s
  refine ⟨hnd, fun t htr => ⟨fun hts => ?_, fun htw => ?_, fun hta => ?_⟩, fun t hts => ⟨fun htw => ?_, fun hta => ?_⟩,
    fun t htw hta => ?_⟩
  · rcases hr t htr with h1 | h1 <;> rcases hs t hts with h2 | h2
    · exact (h.2.1 t h1).1 h2
    · exact old t (ht.1 h1) (hfr t (Or.inr (Or.inl h2)))
    · exact old t (ht.2.1 h2) (hfr t (Or.inl h1))
    · exact (d1 t h1).1 h2
  · rcases hr t htr with h1 | h1 <;> rcases hw t htw with h2 | h2
    · exact (h.2.1 t h1).2.1 h2
    · exact old t (ht.1 h1) (hfr t (Or.inr (Or.inr (Or.inl h2))))
    · exact old t (ht.2.2.1 h2) (hfr t (Or.inl h1))
    · exact (d1 t h1).2.1 h2
  · rcases hr t htr with h1 | h1 <;> rcases ha t hta with h2 | h2
    · exact (h.2.1 t h1).2.2 h2
    · exact old t (ht.1 h1) (hfr t (Or.inr (Or.inr (Or.inr h2))))
    · exact old t (ht.2.2.2 h2) (hfr t (Or.inl h1))
    · exact (d1 t h1).2.2 h2
  · rcases hs t hts with h1 | h1 <;> rcases hw t htw with h2 | h2
    · exact (h.2.2.1 t h1).1 h2
    · exact old t (ht.2.1 h1) (hfr t (Or.inr (Or.inr (Or.inl h2))))
    · exact old t (ht.2.2.1 h2) (hfr t (Or.inr (Or.inl h1)))
    · exact (d2 t h1).1 h2
  · rcases hs t hts with h1 | h1 <;> rcases ha t hta with h2 | h2
    · exact (h.2.2.1 t h1).2 h2
    · exact old t (ht.2.1 h1) (hfr t (Or.inr (Or.inr (Or.inr h2))))
    · exact old t (ht.2.2.2 h2) (hfr t (Or.inr (Or.inl h1)))
    · exact (d2 t h1).2 h2
  · rcases hw t htw with h1 | h1 <;> rcases ha t hta with h2 | h2
    · exact h.2.2.2 t h1 h2
    · exact old t (ht.2.2.1 h1) (hfr t (Or.inr (Or.inr (Or.inr h2))))
    · exact old t (ht.2.2.2 h2) (hfr t (Or.inr (Or.inr (Or.inl h1))))
    · exact d3 t h1 h2

/-- A change of the machine's lists alone, its operations and timers as they were. -/
theorem Tr.pure {s s' : State} (hn : s'.nextToken = s.nextToken) (hr : s'.running = s.running)
    (hw : s'.waiting = s.waiting) (hq : s'.quietTimer = s.quietTimer) (hc : s'.capTimer = s.capTimer)
    (hra : s'.reAskTimers = s.reAskTimers) (hs : s'.settleTimers = s.settleTimers)
    (hcov : ∀ k ∈ s.visible, s.Covers k → s'.Covers k) (hv : s'.visible = s.visible) (he : s'.ended = s.ended)
    (ha : s'.arriving = s.arriving) (hk : s'.asked = s.asked) (hb : s.Backoff → s'.Backoff)
    (hcc : ∀ k ∈ s.visible, s.CCov k → s'.CCov k) (hun : s.UnsettledOk → s'.UnsettledOk) :
    Tr s (Stepped.none s' : Stepped H) where
  mono := Nat.le_of_eq hn.symm
  run := fun o ho => Or.inl (hr ▸ ho)
  timer := fun t h => Or.inl (State.HasTimer.of_eq hw hq hc hra hs h)
  effs := by simp [Stepped.none]
  effNodup := by simp [Stepped.none]
  noCommit := by simp [Stepped.none]
  cover := hcov
  visible := hv
  nodup := fun h _ => by show (s'.running.map _).Nodup; rw [hr]; exact h
  apart := fun h _ => by
    show s'.Apart
    unfold State.Apart State.reAskToks State.settleToks State.waitToks State.arrivalToks
    rw [hra, hs, hw, hq, hc]; exact h
  ended := fun k h => by show k ∈ s.ended; rw [← he]; exact h
  arriving := fun h h1 => by show s'.quietTimer.isSome = true; rw [hq]; exact h (by rw [← ha]; exact h1)
  asked := fun h k h1 => by show k ∈ s'.visible; rw [hv]; exact h k (by rw [← hk]; exact h1)
  backoff := hb
  held := fun _ _ _ _ k hk _ h => hcc k hk h
  unsettled := hun

theorem State.Covers.mono {s s' : State} {k : Key} (h : s.Covers k) (ha : k ∈ s.arriving → k ∈ s'.arriving)
    (hw : Want.confirm k ∈ s.wanted → Want.confirm k ∈ s'.wanted)
    (hb : s.busy (.confirm k) = true → s'.busy (.confirm k) = true)
    (hr : (∃ e ∈ s.reAskTimers, e.1 = k) → ∃ e ∈ s'.reAskTimers, e.1 = k) (hu : k ∈ s.unsettled → k ∈ s'.unsettled) :
    s'.Covers k := by
  rcases h with h | h | h | h | h
  · exact Or.inl (ha h)
  · exact Or.inr (Or.inl (hw h))
  · exact Or.inr (Or.inr (Or.inl (hb h)))
  · exact Or.inr (Or.inr (Or.inr (Or.inl (hr h))))
  · exact Or.inr (Or.inr (Or.inr (Or.inr (hu h))))

/-! ### Starting requests -/

theorem startOne_shape {s : State} {st : Stepped H} (h : s.startOne = some st) :
    ∃ r, s.running.length < limit ∧ s.nextRequest = some r ∧ st = { state := s.started r, effects := #[.send s.token r] } := by
  unfold State.startOne at h
  split at h
  · rename_i hl
    split at h
    · rename_i r hn
      cases h; exact ⟨r, hl, hn, rfl⟩
    · cases h
  · cases h

theorem busy_started (s : State) (r : Request) (slot : Slot) :
    (s.started r).busy slot = (s.busy slot || r.slots.contains slot) := by
  simp only [State.busy, State.started, List.any_append, List.any_cons, List.any_nil, Bool.or_false]

theorem mem_ready_keys {s : State} {c : Key} (h : c ∈ s.wanted.filterMap (fun w => match w with
    | .confirm c => if s.ready w then some c else none
    | _ => none)) : Want.confirm c ∈ s.wanted ∧ s.ready (.confirm c) = true := by
  obtain ⟨w, hw, he⟩ := List.mem_filterMap.mp h
  cases w with
  | confirm c' =>
    simp only at he
    split at he
    · rename_i hr; cases he; exact ⟨hw, hr⟩
    · cases he
  | fill => cases he
  | readAll => cases he

theorem takePeers_ne {n : Nat} (hn : 0 < n) : ∀ {keys : List Key}, keys ≠ [] → ∃ c ∈ takePeers n keys, c ∈ keys
  | [], h => absurd rfl h
  | a :: rest, _ => by
    refine ⟨a, ?_, List.mem_cons_self ..⟩
    unfold takePeers
    simp only [List.map_cons, List.eraseDups_cons]
    refine List.mem_filter.mpr ⟨List.mem_cons_self .., ?_⟩
    cases n with
    | zero => cases hn
    | succ n => simp

theorem batch_sub {s : State} {k c : Key} (h : c ∈ s.batch k) :
    Want.confirm c ∈ s.wanted ∧ s.ready (.confirm c) = true := by
  unfold State.batch at h
  dsimp only at h
  split at h
  · exact mem_ready_keys (List.mem_filter.mp h).1
  · unfold takePeers at h
    exact mem_ready_keys (List.mem_filter.mp (List.mem_filter.mp h).1).1

theorem confirmRequest_some {s : State} {p : Want → Bool} {r : Request} (h : s.confirmRequest p = some r) :
    (∃ w ∈ s.wanted, w ∈ r.wants) ∧ ∀ w ∈ r.wants, s.ready w = true := by
  unfold State.confirmRequest at h
  split at h
  · rename_i k hk
    cases h
    have hkw := List.mem_of_find?_eq_some hk
    have hkr := (Bool.and_eq_true _ _ ▸ List.find?_some hk).2
    have hkready : k ∈ s.wanted.filterMap (fun w => match w with
        | .confirm c => if s.ready w then some c else none
        | _ => none) := List.mem_filterMap.mpr ⟨_, hkw, by simp [hkr]⟩
    have hb : ∃ c ∈ s.batch k, Want.confirm c ∈ s.wanted := by
      unfold State.batch
      dsimp only
      split
      · rename_i th hth
        exact ⟨k, List.mem_filter.mpr ⟨hkready, by simp [hth]⟩, hkw⟩
      · rename_i hth
        obtain ⟨c, hc, hck⟩ := takePeers_ne (n := chatBatch) (by decide)
          (keys := (s.wanted.filterMap fun w => match w with
            | .confirm c => if s.ready w then some c else none
            | _ => none).filter (·.thread.isNone))
          (List.ne_nil_of_mem (List.mem_filter.mpr ⟨hkready, by simp [hth]⟩))
        exact ⟨c, hc, (mem_ready_keys (List.mem_filter.mp hck).1).1⟩
    obtain ⟨c, hc, hcw⟩ := hb
    refine ⟨⟨_, hcw, List.mem_map.mpr ⟨c, hc, rfl⟩⟩, fun w hw => ?_⟩
    obtain ⟨c', hc', rfl⟩ := List.mem_map.mp hw
    exact (batch_sub hc').2
  · cases h

theorem nextRequest_some {s : State} {r : Request} (h : s.nextRequest = some r) :
    (∃ w ∈ s.wanted, w ∈ r.wants) ∧ ∀ w ∈ r.wants, s.ready w = true := by
  unfold State.nextRequest at h
  split at h
  · rename_i k lo hi hk
    cases h
    refine ⟨⟨_, List.mem_of_find?_eq_some hk, List.mem_singleton_self _⟩, fun w hw => ?_⟩
    simp only [Request.wants, List.mem_singleton] at hw; subst hw
    exact (Bool.and_eq_true _ _ ▸ List.find?_some hk).2
  · split at h
    · rename_i k v hk
      cases h
      refine ⟨⟨_, List.mem_of_find?_eq_some hk, List.mem_singleton_self _⟩, fun w hw => ?_⟩
      simp only [Request.wants, List.mem_singleton] at hw; subst hw
      exact (Bool.and_eq_true _ _ ▸ List.find?_some hk).2
    · split at h
      · rename_i r' hr
        cases h; exact confirmRequest_some hr
      · exact confirmRequest_some h

theorem nextRequest_nil {s : State} (h : s.wanted = []) : s.nextRequest = none := by
  cases hn : s.nextRequest with
  | none => rfl
  | some r => obtain ⟨⟨w, hw, _⟩, _⟩ := nextRequest_some hn; rw [h] at hw; cases hw

theorem started_tr (s : State) (r : Request) (hr : ∀ w ∈ r.wants, s.ready w = true) :
    Tr s ({ state := s.started r, effects := #[.send s.token r] } : Stepped H) where
  mono := Nat.le_succ _
  run := by
    intro o ho
    simp only [State.started, List.mem_append, List.mem_singleton] at ho
    rcases ho with ho | rfl
    · exact Or.inl ho
    · exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, by simp [Op.evIn]⟩
  timer := fun t ht => Or.inl (State.HasTimer.of_eq rfl rfl rfl rfl rfl ht)
  effs := by
    intro e he
    simp only [List.mem_singleton] at he
    subst he
    exact ⟨(fun _ h => by cases h), Nat.le_refl _, Nat.lt_succ_self _⟩
  effNodup := by simp
  noCommit := by simp
  cover := by
    intro k _ hc
    rcases hc with h | h | h | h | h
    · exact Or.inl h
    · by_cases hw : r.wants.contains (Want.confirm k) = true
      · right; right; left
        rw [busy_started]
        simp only [Bool.or_eq_true]; right
        simp only [Request.slots, List.contains_iff_mem] at hw ⊢
        exact List.mem_map.mpr ⟨_, hw, rfl⟩
      · right; left
        exact List.mem_filter.mpr ⟨h, by simpa using hw⟩
    · right; right; left; rw [busy_started, h]; rfl
    · right; right; right; left; exact h
    · right; right; right; right; exact h
  visible := rfl
  nodup := by
    intro hnd hf
    simp only [State.started, List.map_append, List.map_cons, List.map_nil]
    refine List.nodup_append.mpr ⟨hnd, List.pairwise_singleton _ _, ?_⟩
    intro a ha b hb hab
    simp only [List.mem_singleton] at hb; subst hb
    obtain ⟨g, hg, rfl⟩ := List.mem_map.mp ha
    have := hf g hg; rw [hab] at this; exact absurd this (Nat.lt_irrefl _)
  apart := fun h _ => h
  ended := fun _ h => h
  arriving := id
  asked := id
  backoff := by
    intro hb k hk hv
    have hk' : s.backingOff (.confirm k) = true := hk
    rcases hb k hk' hv with hw | ha
    · refine Or.inl (List.mem_filter.mpr ⟨hw, ?_⟩)
      cases hc : r.wants.contains (Want.confirm k)
      · rfl
      · exfalso
        have := hr _ (List.contains_iff_mem.mp hc)
        simp [State.ready, Want.slot, hk'] at this
    · exact Or.inr ha
  unsettled := by
    intro h k hk
    obtain ⟨hv, hbw⟩ := h k hk
    refine ⟨hv, ?_⟩
    rcases hbw with hb | hw
    · left; rw [busy_started, hb]; rfl
    · by_cases hc : r.wants.contains (Want.confirm k) = true
      · left
        rw [busy_started]
        simp only [Bool.or_eq_true]; right
        simp only [Request.slots, List.contains_iff_mem] at hc ⊢
        exact List.mem_map.mpr ⟨_, hc, rfl⟩
      · right; exact List.mem_filter.mpr ⟨hw, by simpa using hc⟩
  held := by
    intro _ o ho _ k _ hs h
    refine h.mono id ?_ id id
    intro hw
    refine List.mem_filter.mpr ⟨hw, ?_⟩
    cases hc : r.wants.contains (Want.confirm k)
    · rfl
    · exfalso
      have := hr _ (List.contains_iff_mem.mp hc)
      have hb : s.busy (.confirm k) = true := List.any_eq_true.mpr ⟨o, ho, hs⟩
      simp [State.ready, Want.slot, hb] at this

theorem startAll_tr : ∀ (n : Nat) (s : State), Tr s (s.startAll n : Stepped H)
  | 0, s => Tr.none s
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st h
      obtain ⟨r, _, hn, rfl⟩ := startOne_shape h
      exact (started_tr s r (nextRequest_some hn).2).trans (startAll_tr n _)
    · exact Tr.none s

theorem start_tr (s : State) : Tr s (s.start : Stepped H) := startAll_tr _ s

theorem startAll_sat : ∀ (n : Nat) (s : State), s.wanted.length ≤ n → (s.startAll n : Stepped H).state.sat
  | 0, s, h => by
    intro _
    exact nextRequest_nil (List.eq_nil_of_length_eq_zero (Nat.le_zero.mp h))
  | n + 1, s, h => by
    unfold State.startAll
    split
    · rename_i st hst
      obtain ⟨r, _, hn, rfl⟩ := startOne_shape hst
      apply startAll_sat n
      obtain ⟨⟨w, hw, hwr⟩, _⟩ := nextRequest_some hn
      have : (s.wanted.filter (fun x => !r.wants.contains x)).length < s.wanted.length := by
        apply List.length_filter_lt_length_iff_exists.mpr
        exact ⟨w, hw, by simp [hwr]⟩
      show (s.wanted.filter (fun x => !r.wants.contains x)).length ≤ n
      omega
    · rename_i hno
      intro hl
      have hl' : s.running.length < limit := hl
      show s.nextRequest = none
      cases hn : s.nextRequest with
      | none => rfl
      | some r =>
        exfalso
        unfold State.startOne at hno
        rw [if_pos hl', hn] at hno
        cases hno

theorem start_sat (s : State) : (s.start : Stepped H).state.sat := startAll_sat _ s (Nat.le_refl _)

/-! ### Small rows -/

theorem wantConfirm_tr (s : State) (k : Key) : Tr s (Stepped.none (s.wantConfirm k) : Stepped H) := by
  unfold State.wantConfirm
  split
  · exact Tr.none s
  · refine Tr.pure rfl rfl rfl rfl rfl rfl rfl ?_ rfl rfl rfl rfl ?_ ?_ ?_
    · intro k' _ h
      exact h.mono id (fun h => List.mem_append_left _ h) (fun h => h) id id
    · intro hb k' hk hv; exact (hb k' hk hv).imp (List.mem_append_left _) id
    · intro k' _ h; exact h.mono id (fun h => List.mem_append_left _ h) id id
    · intro h k' hk; exact ⟨(h k' hk).1, (h k' hk).2.imp id (List.mem_append_left _)⟩

theorem wantConfirm_covers (s : State) (k : Key) : (s.wantConfirm k).Covers k := by
  unfold State.wantConfirm
  split
  · rename_i h; exact Or.inr (Or.inl (List.contains_iff_mem.mp h))
  · exact Or.inr (Or.inl (List.mem_append_right _ (List.mem_singleton_self _)))

theorem reAskLater_tr (s : State) (k : Key) : Tr s (s.reAskLater k : Stepped H) := by
  unfold State.reAskLater
  split
  · rename_i hc0
    refine Tr.pure rfl rfl rfl rfl rfl rfl rfl ?_ rfl rfl rfl rfl id ?_ ?_
    · intro k' _ h
      exact h.mono id id (fun h => h) id (fun h => List.mem_append_left _ h)
    · intro k' _ h
      exact h.mono id id id (fun h => List.mem_append_left _ h)
    · intro h k' hk'
      rcases List.mem_append.mp hk' with hk' | hk'
      · exact h k' hk'
      · rw [List.mem_singleton.mp hk']
        simp only [Bool.and_eq_true, List.contains_iff_mem] at hc0
        exact ⟨hc0.1.1.1, Or.inl hc0.1.2⟩
  · split
    · exact Tr.none s
    · refine { mono := Nat.le_succ _, run := fun o ho => Or.inl ho, timer := ?_, effs := ?_, effNodup := by simp,
               noCommit := by simp,
               cover := ?_, visible := rfl, nodup := fun h _ => h, apart := ?_, ended := fun _ h => h, arriving := id,
               asked := id, backoff := id,
               held := fun _ _ _ _ _ _ _ h => h.mono id id (fun ⟨e, he, hk⟩ => ⟨e, List.mem_append_left _ he, hk⟩) id,
               unsettled := id }
      · intro t ht
        rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
        · exact Or.inl (Or.inl ⟨y, hy, hyt⟩)
        · exact Or.inl (Or.inr (Or.inl ht))
        · exact Or.inl (Or.inr (Or.inr (Or.inl ht)))
        · rcases List.mem_append.mp he with he | he
          · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, het⟩))))
          · simp only [List.mem_singleton] at he; subst he; subst het
            exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, _, List.mem_singleton_self _⟩
        · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, (List.mem_filter.mp he).1, het⟩))))
      · intro e he
        simp only [List.mem_singleton] at he; subst he
        exact ⟨(fun _ h => by cases h), Nat.le_refl _, Nat.lt_succ_self _⟩
      · intro k' _ h
        exact h.mono id id (fun h => h) (fun ⟨e, he, hk⟩ => ⟨e, List.mem_append_left _ he, hk⟩) id
      · intro ha hf
        have hnew := State.fresh_notIn hf (t := s.token) (Nat.le_refl _)
        refine ha.extend hf (fr := [s.token]) (fs := []) (fw := []) (fa := []) ?_ ?_ ?_ (by simp) (by simp) ?_ ?_
          (fun t h => Or.inl h) (fun t h => Or.inl h)
        · show ((s.reAskTimers ++ [(k, s.token)]).map (·.2)).Nodup
          rw [List.map_append]
          exact List.nodup_append.mpr ⟨ha.1, List.pairwise_singleton _ _, fun a ha' b hb hab => by
            simp only [List.map_cons, List.map_nil, List.mem_singleton] at hb; subst hb; subst hab
            exact hnew.1 ha'⟩
        · intro t ht; simp at ht; subst ht; exact Nat.le_refl _
        · intro t _; simp
        · intro t ht
          show t ∈ s.reAskToks ∨ t ∈ [s.token]
          simpa [State.reAskToks, List.map_append] using ht
        · intro t ht
          left
          simp only [State.settleToks, List.mem_map] at ht ⊢
          obtain ⟨e, he, rfl⟩ := ht
          exact ⟨e, (List.mem_filter.mp he).1, rfl⟩

/-- A shown key asked again later is covered (nothing ends in the world). -/
theorem reAskLater_covers (s : State) (k : Key) (hv : k ∈ s.visible) (he : s.ended = []) (hb : s.Backoff) :
    (s.reAskLater k : Stepped H).state.Covers k := by
  unfold State.reAskLater
  split
  · exact Or.inr (Or.inr (Or.inr (Or.inr (List.mem_append_right _ (List.mem_singleton_self _)))))
  · split
    · rename_i _ hc
      simp only [Bool.or_eq_true, Bool.not_eq_true', he, List.contains_nil, List.contains_iff_mem, List.any_eq_true,
        beq_iff_eq] at hc
      show s.Covers k
      rcases hc with ((((((hc | hc) | hc) | hc) | hc) | hc) | hc)
      · exact absurd hv (by simpa using hc)
      · cases hc
      · exact Or.inl hc
      · exact Or.inr (Or.inl hc)
      · exact Or.inr (Or.inr (Or.inl hc))
      · rcases hb k hc hv with h | h
        · exact Or.inr (Or.inl h)
        · exact Or.inl h
      · obtain ⟨e, he', hk⟩ := hc; exact Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he', hk⟩)))
    · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨(k, s.token), List.mem_append_right _ (List.mem_singleton_self _), rfl⟩)))

theorem settleLater_tr (s : State) (k : Key) : Tr s (s.settleLater k : Stepped H) := by
  unfold State.settleLater
  split
  · refine { mono := Nat.le_succ _, run := fun o ho => Or.inl ho, timer := ?_, effs := ?_, effNodup := by simp,
               noCommit := by simp,
             cover := fun k' _ h => h,
             visible := rfl, nodup := fun h _ => h, apart := ?_, ended := fun _ h => h, arriving := id,
             asked := id, backoff := id, held := fun _ _ _ _ _ _ _ h => h, unsettled := id }
    · intro t ht
      rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
      · exact Or.inl (Or.inl ⟨y, hy, hyt⟩)
      · exact Or.inl (Or.inr (Or.inl ht))
      · exact Or.inl (Or.inr (Or.inr (Or.inl ht)))
      · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, het⟩))))
      · rcases List.mem_append.mp he with he | he
        · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, he, het⟩))))
        · simp only [List.mem_singleton] at he; subst he; subst het
          exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, _, List.mem_singleton_self _⟩
    · intro e he
      simp only [List.mem_singleton] at he; subst he
      exact ⟨(fun _ h => by cases h), Nat.le_refl _, Nat.lt_succ_self _⟩
    · intro ha hf
      refine ha.extend hf (fr := []) (fs := [s.token]) (fw := []) (fa := []) ha.1 ?_ (by simp) (by simp) (by simp)
        (fun t h => Or.inl h) ?_ (fun t h => Or.inl h) (fun t h => Or.inl h)
      · intro t ht; simp at ht; subst ht; exact Nat.le_refl _
      · intro t ht
        show t ∈ s.settleToks ∨ t ∈ [s.token]
        simpa [State.settleToks, List.map_append] using ht
  · exact Tr.none s

theorem reAskAll_tr : ∀ (keys : List Key) (s : State), Tr s (s.reAskAll keys : Stepped H)
  | [], s => Tr.none s
  | k :: ks, s => by
    unfold State.reAskAll
    simp only [List.foldl_cons]
    have h1 : Tr s ((Stepped.none s : Stepped H).andThen (·.reAskLater k)) := (Tr.none s).trans (reAskLater_tr s k)
    suffices ∀ (l : List Key) (x : Stepped H), Tr s x →
        Tr s (l.foldl (fun st k => st.andThen (·.reAskLater k)) x) from this ks _ h1
    intro l
    induction l with
    | nil => intro x hx; exact hx
    | cons k' ks' ih => intro x hx; exact ih _ (hx.trans (reAskLater_tr _ k'))

/-! ### Arrivals -/

theorem arrive_tr (s : State) (coming : List Key) : Tr s (s.arrive coming : Stepped H) := by
  unfold State.arrive
  split
  · rename_i hcap
    refine { mono := by simp only; omega, run := fun o ho => Or.inl ho, timer := ?_, effs := ?_,
             effNodup := by simp [State.token, Effect.tok], noCommit := by simp, cover := ?_,
             visible := rfl, nodup := fun h _ => h, apart := ?_, ended := fun _ h => h,
             arriving := fun _ _ => rfl, asked := id,
             backoff := fun hb k hk hv => (hb k hk hv).imp id (List.mem_append_left _),
             held := fun _ _ _ _ _ _ _ h => h.mono (fun h => List.mem_append_left _ h) id id id, unsettled := id }
    · intro t ht
      rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
      · exact Or.inl (Or.inl ⟨y, hy, hyt⟩)
      · simp only [Option.some.injEq] at ht; subst ht
        exact Or.inr ⟨Nat.le_refl _, by simp only [State.token]; omega, quietMillis, by simp⟩
      · simp only [Option.some.injEq] at ht; subst ht
        exact Or.inr ⟨by simp only; omega, by simp only; omega, capMillis, by simp⟩
      · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, het⟩))))
      · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, he, het⟩))))
    · intro e he
      simp only [List.mem_cons, List.mem_singleton, List.not_mem_nil, or_false, Array.toList] at he
      rcases he with rfl | rfl
      · exact ⟨(fun _ h => by cases h), Nat.le_refl _, by simp only [Effect.tok, State.token]; omega⟩
      · exact ⟨(fun _ h => by cases h), by simp only [Effect.tok]; omega, by simp only [Effect.tok]; omega⟩
    · intro k _ h
      exact h.mono (fun h => List.mem_append_left _ h) id (fun h => h) id id
    · intro ha hf
      refine ha.extend hf (fr := []) (fs := []) (fw := []) (fa := [s.token, ⟨s.nextToken + 1⟩]) ha.1 ?_
        (by simp) (by simp) (by simp) (fun t h => Or.inl h) (fun t h => Or.inl h) (fun t h => Or.inl h) ?_
      · intro t ht
        simp only [List.not_mem_nil, false_or, List.mem_cons] at ht
        rcases ht with rfl | rfl | ht
        · exact Nat.le_refl _
        · exact Nat.le_succ _
        · cases ht
      · intro t ht
        right
        simpa [State.arrivalToks] using ht
  · rename_i c hcap
    refine { mono := Nat.le_succ _, run := fun o ho => Or.inl ho, timer := ?_, effs := ?_, effNodup := by simp,
               noCommit := by simp,
             cover := ?_, visible := rfl, nodup := fun h _ => h, apart := ?_, ended := fun _ h => h,
             arriving := fun _ _ => rfl, asked := id,
             backoff := fun hb k hk hv => (hb k hk hv).imp id (List.mem_append_left _),
             held := fun _ _ _ _ _ _ _ h => h.mono (fun h => List.mem_append_left _ h) id id id, unsettled := id }
    · intro t ht
      rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
      · exact Or.inl (Or.inl ⟨y, hy, hyt⟩)
      · simp only [Option.some.injEq] at ht; subst ht
        exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, quietMillis, by simp⟩
      · exact Or.inl (Or.inr (Or.inr (Or.inl ht)))
      · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, het⟩))))
      · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, he, het⟩))))
    · intro e he
      simp only [List.mem_singleton, Array.toList] at he; subst he
      exact ⟨(fun _ h => by cases h), Nat.le_refl _, Nat.lt_succ_self _⟩
    · intro k _ h
      exact h.mono (fun h => List.mem_append_left _ h) id (fun h => h) id id
    · intro ha hf
      refine ha.extend hf (fr := []) (fs := []) (fw := []) (fa := [s.token]) ha.1 ?_
        (by simp) (by simp) (by simp) (fun t h => Or.inl h) (fun t h => Or.inl h) (fun t h => Or.inl h) ?_
      · intro t ht
        simp only [List.not_mem_nil, false_or, List.mem_singleton] at ht
        subst ht; exact Nat.le_refl _
      · intro t ht
        simp only [State.arrivalToks, Option.toList_some, List.cons_append, List.nil_append, List.mem_cons,
          hcap] at ht
        rcases ht with rfl | ht
        · exact Or.inr (List.mem_singleton_self _)
        · left
          simp only [List.mem_cons, List.not_mem_nil, or_false] at ht
          subst ht
          simp [State.arrivalToks, hcap]

theorem foldl_wantConfirm_tr (ks : List Key) : ∀ (s : State), Tr s (Stepped.none (ks.foldl State.wantConfirm s) : Stepped H)
  := by
  induction ks with
  | nil => intro s; exact Tr.none s
  | cons k ks ih =>
    intro s
    simp only [List.foldl_cons]
    have h := (wantConfirm_tr (H := H) s k).trans (f := fun s' => Stepped.none (ks.foldl State.wantConfirm s')) (ih _)
    simpa [Stepped.andThen, Stepped.none] using h

theorem foldl_wantConfirm_mem (ks : List Key) : ∀ (s : State) (k : Key), k ∈ ks →
    Want.confirm k ∈ (ks.foldl State.wantConfirm s).wanted := by
  induction ks with
  | nil => intro s k h; cases h
  | cons k' ks ih =>
    intro s k h
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp h with rfl | h
    · suffices ∀ (l : List Key) (s' : State), Want.confirm k ∈ s'.wanted →
          Want.confirm k ∈ (l.foldl State.wantConfirm s').wanted from this ks _ (by
        have := wantConfirm_covers s k
        unfold State.wantConfirm; split
        · rename_i h'; exact List.contains_iff_mem.mp h'
        · exact List.mem_append_right _ (List.mem_singleton_self _))
      intro l
      induction l with
      | nil => intro s' h'; exact h'
      | cons a as ih' =>
        intro s' h'
        simp only [List.foldl_cons]
        apply ih'
        unfold State.wantConfirm; split
        · exact h'
        · exact List.mem_append_left _ h'
    · exact ih _ k h

theorem foldl_wantConfirm_fields (ks : List Key) : ∀ (s : State),
    (ks.foldl State.wantConfirm s) = { s with wanted := (ks.foldl State.wantConfirm s).wanted } := by
  induction ks with
  | nil => intro s; rfl
  | cons k ks ih =>
    intro s
    simp only [List.foldl_cons]
    rw [ih]
    unfold State.wantConfirm
    split <;> rfl

theorem onArrival_eq (s : State) :
    (s.arriving.filter s.visible.contains).foldl State.wantConfirm
      { s with arriving := [], quietTimer := none, capTimer := none,
               asked := s.asked ++ s.arriving.filter s.visible.contains } =
    { (s.arriving.filter s.visible.contains).foldl State.wantConfirm s with
      arriving := [], quietTimer := none, capTimer := none,
      asked := s.asked ++ s.arriving.filter s.visible.contains } := by
  rw [foldl_wantConfirm_fields, foldl_wantConfirm_fields (s := s)]
  congr 1
  generalize s.arriving.filter s.visible.contains = ks
  suffices ∀ (l : List Key) (a b : State), a.wanted = b.wanted →
      (l.foldl State.wantConfirm a).wanted = (l.foldl State.wantConfirm b).wanted from this ks _ _ rfl
  intro l
  induction l with
  | nil => intro a b h; exact h
  | cons k ks ih =>
    intro a b h
    simp only [List.foldl_cons]
    apply ih
    unfold State.wantConfirm
    rw [h]
    split <;> simp [h]

/-- The arrival timers' clearing, the arriving keys still shown already wanted. -/
theorem clearArrival_tr (s1 : State) (asked : List Key)
    (hw : ∀ k ∈ s1.arriving, k ∈ s1.visible → Want.confirm k ∈ s1.wanted)
    (hk : ∀ k ∈ asked, k ∈ s1.asked ∨ k ∈ s1.visible) :
    Tr s1 (Stepped.none
      { s1 with arriving := [], quietTimer := none, capTimer := none, asked } : Stepped H) where
  mono := Nat.le_refl _
  run := fun o h => Or.inl h
  timer := by
    intro t ht
    rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
    · exact Or.inl (Or.inl ⟨y, hy, hyt⟩)
    · cases ht
    · cases ht
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, het⟩))))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, he, het⟩))))
  effs := by simp [Stepped.none]
  effNodup := by simp [Stepped.none]
  noCommit := by simp [Stepped.none]
  cover := by
    intro k hv h
    rcases h with h | h | h | h | h
    · exact Or.inr (Or.inl (hw k h hv))
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr (Or.inl h)))
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  visible := rfl
  nodup := fun h _ => h
  apart := fun ha hf => ha.extend hf (fr := []) (fs := []) (fw := []) (fa := []) ha.1 (by simp) (by simp) (by simp)
    (by simp) (fun t h => Or.inl h) (fun t h => Or.inl h) (fun t h => Or.inl h) (fun t h => by simp [Stepped.none, State.arrivalToks] at h)
  ended := fun _ h => h
  arriving := fun _ h => absurd rfl h
  asked := by
    intro h k hk'
    rcases hk k hk' with hk' | hk'
    · exact h k hk'
    · exact hk'
  backoff := by
    intro hb k hk hv
    rcases hb k hk hv with h | h
    · exact Or.inl h
    · exact Or.inl (hw k h hv)
  unsettled := id
  held := by
    intro _ _ _ _ k hv _ h
    rcases h with h | h | h | h
    · exact Or.inr (Or.inl (hw k h hv))
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr h))

theorem onArrival_tr (s : State) : Tr s (s.onArrival : Stepped H) := by
  unfold State.onArrival
  dsimp only
  rw [onArrival_eq]
  have h1 := foldl_wantConfirm_tr (H := H) (s.arriving.filter s.visible.contains) s
  have hf := foldl_wantConfirm_fields (s.arriving.filter s.visible.contains) s
  have h2 := clearArrival_tr (H := H) ((s.arriving.filter s.visible.contains).foldl State.wantConfirm s)
    (s.asked ++ s.arriving.filter s.visible.contains)
    (fun k hk hv => by
      apply foldl_wantConfirm_mem
      rw [hf] at hk hv
      exact List.mem_filter.mpr ⟨hk, List.contains_iff_mem.mpr hv⟩)
    (fun k hk => by
      rw [hf]
      rcases List.mem_append.mp hk with hk | hk
      · exact Or.inl hk
      · exact Or.inr (List.contains_iff_mem.mp (List.mem_filter.mp hk).2))
  have h12 := h1.trans
    (f := fun s1 => Stepped.none
      { s1 with arriving := [], quietTimer := none, capTimer := none,
                asked := s.asked ++ s.arriving.filter s.visible.contains }) h2
  have h3 := h12.trans (f := State.start) (start_tr _)
  simpa [Stepped.andThen, Stepped.none] using h3

/-! ### Timers firing -/

theorem wantConfirm_mem (s : State) (k : Key) : Want.confirm k ∈ (s.wantConfirm k).wanted := by
  unfold State.wantConfirm
  split
  · rename_i h; exact List.contains_iff_mem.mp h
  · exact List.mem_append_right _ (List.mem_singleton_self _)

theorem wantConfirm_reAsk (s : State) (k : Key) (t : Token) :
    (({ s with reAskTimers := s.reAskTimers.filter (·.2 != t) } : State).wantConfirm k) =
      { s.wantConfirm k with reAskTimers := s.reAskTimers.filter (·.2 != t) } := by
  unfold State.wantConfirm; split <;> rfl

/-- A fired re-ask timer's entries go, each one's key already wanted. -/
theorem dropReAsk_tr (s1 : State) (t : Token)
    (hu : ∀ e ∈ s1.reAskTimers, e.2 = t → Want.confirm e.1 ∈ s1.wanted) :
    Tr s1 (Stepped.none { s1 with reAskTimers := s1.reAskTimers.filter (·.2 != t) } : Stepped H) where
  mono := Nat.le_refl _
  run := fun o h => Or.inl h
  timer := by
    intro t' ht
    rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
    · exact Or.inl (Or.inl ⟨y, hy, hyt⟩)
    · exact Or.inl (Or.inr (Or.inl ht))
    · exact Or.inl (Or.inr (Or.inr (Or.inl ht)))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, (List.mem_filter.mp he).1, het⟩))))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, he, het⟩))))
  effs := by simp [Stepped.none]
  effNodup := by simp [Stepped.none]
  noCommit := by simp [Stepped.none]
  cover := by
    intro k hv h
    rcases h with h | h | h | ⟨e, he, hek⟩ | h
    · exact Or.inl h
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr (Or.inl h))
    · by_cases het : e.2 = t
      · exact Or.inr (Or.inl (hek ▸ hu e he het))
      · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨e, List.mem_filter.mpr ⟨he, by simpa using het⟩, hek⟩)))
    · exact Or.inr (Or.inr (Or.inr (Or.inr h)))
  visible := rfl
  nodup := fun h _ => h
  apart := fun ha hf => ha.extend hf (fr := []) (fs := []) (fw := []) (fa := [])
    (by
      show ((s1.reAskTimers.filter (·.2 != t)).map (·.2)).Nodup
      exact ha.1.sublist ((List.filter_sublist).map _))
    (by simp) (by simp) (by simp) (by simp)
    (fun t' h => by
      left
      simp only [Stepped.none, State.reAskToks, List.mem_map] at h ⊢
      obtain ⟨e, he, rfl⟩ := h
      exact ⟨e, (List.mem_filter.mp he).1, rfl⟩)
    (fun t h => Or.inl h) (fun t h => Or.inl h) (fun t h => Or.inl h)
  ended := fun _ h => h
  arriving := id
  asked := id
  backoff := id
  unsettled := id
  held := by
    intro _ _ _ _ k _ _ h
    rcases h with h | h | ⟨e, he, hek⟩ | h
    · exact Or.inl h
    · exact Or.inr (Or.inl h)
    · by_cases het : e.2 = t
      · exact Or.inr (Or.inl (hek ▸ hu e he het))
      · exact Or.inr (Or.inr (Or.inl ⟨e, List.mem_filter.mpr ⟨he, by simpa using het⟩, hek⟩))
    · exact Or.inr (Or.inr (Or.inr h))

/-- A fired settle timer's entries go, and its key's re-ask step. -/
theorem settleFired_tr (s : State) (t : Token) (k : Key) :
    Tr s (Stepped.none { s with settleTimers := s.settleTimers.filter (·.2 != t),
                                reAsk := s.reAsk.filter (·.1 != k) } : Stepped H) where
  mono := Nat.le_refl _
  run := fun o h => Or.inl h
  timer := by
    intro t' ht
    rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
    · exact Or.inl (Or.inl ⟨y, hy, hyt⟩)
    · exact Or.inl (Or.inr (Or.inl ht))
    · exact Or.inl (Or.inr (Or.inr (Or.inl ht)))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, het⟩))))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, (List.mem_filter.mp he).1, het⟩))))
  effs := by simp [Stepped.none]
  effNodup := by simp [Stepped.none]
  noCommit := by simp [Stepped.none]
  cover := fun _ _ h => h
  visible := rfl
  nodup := fun h _ => h
  apart := fun ha hf => ha.extend hf (fr := []) (fs := []) (fw := []) (fa := []) ha.1
    (by simp) (by simp) (by simp) (by simp) (fun t h => Or.inl h)
    (fun t' h => by
      left
      simp only [Stepped.none, State.settleToks, List.mem_map] at h ⊢
      obtain ⟨e, he, rfl⟩ := h
      exact ⟨e, (List.mem_filter.mp he).1, rfl⟩)
    (fun t h => Or.inl h) (fun t h => Or.inl h)
  ended := fun _ h => h
  arriving := id
  asked := id
  backoff := id
  held := fun _ _ _ _ _ _ _ h => h
  unsettled := id

/-- A fired backoff's slots ready again. -/
theorem backoffFired_tr (s : State) (t : Token) :
    Tr s (Stepped.none
      { s with
        waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w } : Stepped H) where
  mono := Nat.le_refl _
  run := fun o h => Or.inl h
  timer := by
    intro t' ht
    rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
    · obtain ⟨y0, hy0, rfl⟩ := List.mem_map.mp hy
      split at hyt
      · cases hyt
      · exact Or.inl (Or.inl ⟨y0, hy0, hyt⟩)
    · exact Or.inl (Or.inr (Or.inl ht))
    · exact Or.inl (Or.inr (Or.inr (Or.inl ht)))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ⟨e, he, het⟩))))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ⟨e, he, het⟩))))
  effs := by simp [Stepped.none]
  effNodup := by simp [Stepped.none]
  noCommit := by simp [Stepped.none]
  cover := fun _ _ h => h
  visible := rfl
  nodup := fun h _ => h
  apart := fun ha hf => ha.extend hf (fr := []) (fs := []) (fw := []) (fa := []) ha.1
    (by simp) (by simp) (by simp) (by simp) (fun t h => Or.inl h) (fun t h => Or.inl h)
    (fun t' h => by
      left
      simp only [Stepped.none, State.waitToks, List.mem_filterMap] at h ⊢
      obtain ⟨y, hy, hyt⟩ := h
      obtain ⟨y0, hy0, rfl⟩ := List.mem_map.mp hy
      split at hyt
      · cases hyt
      · exact ⟨y0, hy0, hyt⟩)
    (fun t h => Or.inl h)
  ended := fun _ h => h
  arriving := id
  asked := id
  backoff := by
    intro hb k hk hv
    apply hb k _ hv
    simp only [Stepped.none, State.backingOff, List.any_eq_true, List.mem_map, Bool.and_eq_true, beq_iff_eq,
      Option.isSome_iff_exists] at hk ⊢
    obtain ⟨y, ⟨y0, hy0, rfl⟩, hs, ht⟩ := hk
    refine ⟨y0, hy0, ?_, ?_⟩
    · split at hs <;> exact hs
    · split at ht
      · obtain ⟨a, ha⟩ := ht; cases ha
      · exact ht
  held := fun _ _ _ _ _ _ _ h => h
  unsettled := id

theorem onTimerFired_tr (s : State) (t : Token) (ho : s.Ok0) : Tr s (s.onTimerFired t : Stepped H) := by
  unfold State.onTimerFired
  split
  · exact onArrival_tr s
  · split
    · rename_i e he
      rw [wantConfirm_reAsk]
      have hfind := List.find?_some he
      have hmem := List.mem_of_find?_eq_some he
      simp only [beq_iff_eq] at hfind
      have h1 := wantConfirm_tr (H := H) s e.1
      have h2 := dropReAsk_tr (H := H) (s.wantConfirm e.1) t (fun e' he' het => by
        have he'' : e' ∈ s.reAskTimers := by unfold State.wantConfirm at he'; split at he' <;> exact he'
        have : e' = e := Model.CounterWorld.eq_of_nodup_map ho.apart.1 he'' hmem (het.trans hfind.symm)
        subst this
        exact wantConfirm_mem s e'.1)
      have h12 := h1.trans (f := fun s1 => Stepped.none { s1 with reAskTimers := s.reAskTimers.filter (·.2 != t) })
        (by
          have : (s.wantConfirm e.1).reAskTimers = s.reAskTimers := by unfold State.wantConfirm; split <;> rfl
          simpa [Stepped.none, this] using h2)
      have h3 := h12.trans (f := State.start) (start_tr _)
      simpa [Stepped.andThen, Stepped.none] using h3
    · split
      · rename_i e he
        exact settleFired_tr s t e.1
      · split
        · have h := (backoffFired_tr (H := H) s t).trans (f := State.start) (start_tr _)
          simpa [Stepped.andThen, Stepped.none] using h
        · exact Tr.none s

/-- Starting requests leaves every timer as it was. -/
theorem startAll_timers : ∀ (n : Nat) (s : State), (s.startAll n : Stepped H).state.waiting = s.waiting ∧
    (s.startAll n : Stepped H).state.reAskTimers = s.reAskTimers ∧
    (s.startAll n : Stepped H).state.settleTimers = s.settleTimers ∧
    (s.startAll n : Stepped H).state.quietTimer = s.quietTimer ∧ (s.startAll n : Stepped H).state.capTimer = s.capTimer
  | 0, s => ⟨rfl, rfl, rfl, rfl, rfl⟩
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st h
      obtain ⟨r, _, _, rfl⟩ := startOne_shape h
      exact startAll_timers n (s.started r)
    · exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem start_timers (s : State) : (s.start : Stepped H).state.waiting = s.waiting ∧
    (s.start : Stepped H).state.reAskTimers = s.reAskTimers ∧
    (s.start : Stepped H).state.settleTimers = s.settleTimers ∧
    (s.start : Stepped H).state.quietTimer = s.quietTimer ∧ (s.start : Stepped H).state.capTimer = s.capTimer :=
  startAll_timers s.wanted.length s

/-- A fired timer's token is no timer the step kept. -/
theorem onTimerFired_gone (s : State) (t : Token) (ho : s.Ok0) :
    ∀ t', (s.onTimerFired t : Stepped H).state.HasTimer t' → s.HasTimer t' → t' ≠ t := by
  intro t' hst hs heq
  subst heq
  have ha := ho.apart
  unfold State.onTimerFired at hst
  split at hst
  · rename_i hqc
    unfold State.onArrival at hst
    dsimp only at hst
    rw [onArrival_eq] at hst
    obtain ⟨hw, hr, hs', hq, hc⟩ := start_timers (H := H)
      ({ (s.arriving.filter s.visible.contains).foldl State.wantConfirm s with
          arriving := [], quietTimer := none, capTimer := none,
          asked := s.asked ++ s.arriving.filter s.visible.contains } : State)
    have hf := foldl_wantConfirm_fields (s.arriving.filter s.visible.contains) s
    have harr : t' ∈ s.arrivalToks := by
      simp only [Bool.or_eq_true, beq_iff_eq] at hqc
      rcases hqc with hqc | hqc
      · exact List.mem_append_left _ (Option.mem_toList.mpr hqc)
      · exact List.mem_append_right _ (Option.mem_toList.mpr hqc)
    rcases hst with ⟨y, hy, hyt⟩ | h | h | ⟨e, he, het⟩ | ⟨e, he, het⟩
    · rw [hw, hf] at hy
      exact ha.2.2.2 t' (List.mem_filterMap.mpr ⟨y, hy, hyt⟩) harr
    · rw [hq] at h; cases h
    · rw [hc] at h; cases h
    · rw [hr, hf] at he
      exact (ha.2.1 t' (List.mem_map.mpr ⟨e, he, het⟩)).2.2 harr
    · rw [hs', hf] at he
      exact (ha.2.2.1 t' (List.mem_map.mpr ⟨e, he, het⟩)).2 harr
  · rename_i hqc0
    simp only [Bool.or_eq_true, beq_iff_eq, not_or] at hqc0
    split at hst
    · rename_i e he
      rw [wantConfirm_reAsk] at hst
      have hfind := List.find?_some he
      have hmem := List.mem_of_find?_eq_some he
      simp only [beq_iff_eq] at hfind
      have hre : t' ∈ s.reAskToks := List.mem_map.mpr ⟨e, hmem, hfind⟩
      have hw0 : (s.wantConfirm e.1) = { s with wanted := (s.wantConfirm e.1).wanted } := by
        unfold State.wantConfirm; split <;> rfl
      obtain ⟨hw, hr, hs', hq, hc⟩ := start_timers (H := H)
        ({ s.wantConfirm e.1 with reAskTimers := s.reAskTimers.filter (·.2 != t') } : State)
      rcases hst with ⟨y, hy, hyt⟩ | h | h | ⟨e', he', het⟩ | ⟨e', he', het⟩
      · rw [hw, hw0] at hy
        exact (ha.2.1 t' hre).2.1 (List.mem_filterMap.mpr ⟨y, hy, hyt⟩)
      · rw [hq, hw0] at h
        exact (ha.2.1 t' hre).2.2 (List.mem_append_left _ (Option.mem_toList.mpr h))
      · rw [hc, hw0] at h
        exact (ha.2.1 t' hre).2.2 (List.mem_append_right _ (Option.mem_toList.mpr h))
      · rw [hr] at he'
        have := (List.mem_filter.mp he').2
        simp [het] at this
      · rw [hs', hw0] at he'
        exact (ha.2.1 t' hre).1 (List.mem_map.mpr ⟨e', he', het⟩)
    · rename_i hnone
      split at hst
      · rename_i e he
        have hfind := List.find?_some he
        have hmem := List.mem_of_find?_eq_some he
        simp only [beq_iff_eq] at hfind
        have hse : t' ∈ s.settleToks := List.mem_map.mpr ⟨e, hmem, hfind⟩
        rcases hst with ⟨y, hy, hyt⟩ | h | h | ⟨e', he', het⟩ | ⟨e', he', het⟩
        · exact (ha.2.2.1 t' hse).1 (List.mem_filterMap.mpr ⟨y, hy, hyt⟩)
        · exact (ha.2.2.1 t' hse).2 (List.mem_append_left _ (Option.mem_toList.mpr h))
        · exact (ha.2.2.1 t' hse).2 (List.mem_append_right _ (Option.mem_toList.mpr h))
        · have := List.find?_eq_none.mp hnone e' he'
          simp [het] at this
        · have := (List.mem_filter.mp he').2
          simp [het] at this
      · rename_i hsnone
        split at hst
        · obtain ⟨hw, hr, hs', hq, hc⟩ := start_timers (H := H)
            ({ s with
                waiting := s.waiting.map fun w => if w.timer == some t' then { w with timer := none } else w } :
              State)
          have hqc := hqc0
          rcases hst with ⟨y, hy, hyt⟩ | h | h | ⟨e', he', het⟩ | ⟨e', he', het⟩
          · rw [hw] at hy
            obtain ⟨y0, hy0, rfl⟩ := List.mem_map.mp hy
            split at hyt
            · cases hyt
            · rename_i hne; simp [hyt] at hne
          · rw [hq] at h; exact hqc.1 h
          · rw [hc] at h; exact hqc.2 h
          · rw [hr] at he'
            have := List.find?_eq_none.mp hnone e' he'
            simp [het] at this
          · rw [hs'] at he'
            have := List.find?_eq_none.mp hsnone e' he'
            simp [het] at this
        · rename_i hnw
          have hqc := hqc0
          simp only [List.any_eq_true, beq_iff_eq, not_exists, not_and] at hnw
          rcases hs with ⟨y, hy, hyt⟩ | h | h | ⟨e', he', het⟩ | ⟨e', he', het⟩
          · exact hnw y hy hyt
          · exact hqc.1 h
          · exact hqc.2 h
          · have := List.find?_eq_none.mp hnone e' he'
            simp [het] at this
          · have := List.find?_eq_none.mp hsnone e' he'
            simp [het] at this

/-! ### Answers: the commit, the backoff -/

theorem busy_advance (s : State) (o : Op) (slot : Slot) : (s.advance o).busy slot = s.busy slot := by
  simp only [State.busy, State.advance, List.any_map]
  congr 1
  funext g
  simp only [Function.comp]
  split <;> rfl

theorem putBack_wanted (s : State) (w : Want) : ∃ l, (s.putBack w).wanted = s.wanted ++ l := by
  unfold State.putBack
  split
  · exact ⟨[w], rfl⟩
  · exact ⟨[], (List.append_nil _).symm⟩

theorem putBack_eq (s : State) (w : Want) : s.putBack w = { s with wanted := (s.putBack w).wanted } := by
  unfold State.putBack; split <;> rfl

theorem putBackAll_eq : ∀ (ws : List Want) (s : State),
    s.putBackAll ws = { s with wanted := (s.putBackAll ws).wanted }
  | [], s => rfl
  | w :: ws, s => by
    unfold State.putBackAll
    simp only [List.foldl_cons]
    have := putBackAll_eq ws (s.putBack w)
    unfold State.putBackAll at this
    rw [this, putBack_eq s w]

theorem putBackAll_sub : ∀ (ws : List Want) (s : State) (w : Want), w ∈ s.wanted → w ∈ (s.putBackAll ws).wanted
  | [], s, w, h => h
  | w' :: ws, s, w, h => by
    unfold State.putBackAll
    simp only [List.foldl_cons]
    have := putBackAll_sub ws (s.putBack w') w (by
      obtain ⟨l, hl⟩ := putBack_wanted s w'
      rw [hl]; exact List.mem_append_left _ h)
    unfold State.putBackAll at this
    exact this

/-- A confirmation put back for a shown key is wanted. -/
theorem putBackAll_confirm : ∀ (ws : List Want) (s : State) (k : Key), Want.confirm k ∈ ws → k ∈ s.visible →
    Want.confirm k ∈ (s.putBackAll ws).wanted
  | [], s, k, h, _ => by cases h
  | w :: ws, s, k, h, hv => by
    unfold State.putBackAll
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp h with rfl | h
    · have h1 : Want.confirm k ∈ (s.putBack (.confirm k)).wanted := by
        unfold State.putBack
        split
        · exact List.mem_append_right _ (List.mem_singleton_self _)
        · rename_i hc
          simp only [State.keeps, List.contains_iff_mem.mpr hv, Bool.true_and, Bool.not_eq_true',
            Bool.not_eq_false] at hc
          obtain ⟨w', hw', hs⟩ := List.any_eq_true.mp hc
          cases w' with
          | confirm k' => simp [Want.slot] at hs; subst hs; exact hw'
          | fill => simp [Want.slot] at hs
          | readAll => simp [Want.slot] at hs
      have := putBackAll_sub ws (s.putBack (.confirm k)) (.confirm k) h1
      unfold State.putBackAll at this; exact this
    · have hv' : k ∈ (s.putBack w).visible := by rw [putBack_eq]; exact hv
      have := putBackAll_confirm ws (s.putBack w) k h hv'
      unfold State.putBackAll at this; exact this

theorem want_of_slot {w : Want} {k : Key} (h : w.slot = .confirm k) : w = .confirm k := by
  cases w with
  | confirm k' => simp [Want.slot] at h; subst h; rfl
  | fill => simp [Want.slot] at h
  | readAll => simp [Want.slot] at h

theorem confirm_of_slots {r : Request} {k : Key} (h : r.slots.contains (.confirm k) = true) :
    Want.confirm k ∈ r.wants := by
  simp only [Request.slots, List.contains_iff_mem, List.mem_map] at h
  obtain ⟨w, hw, hs⟩ := h
  rw [want_of_slot hs] at hw
  exact hw

/-- A backoff's wait: its operation dropped, its slots waiting on a fresh timer, its wants back. -/
theorem backed_tr (s s1 : State) (o : Op) (n : Nat) (hnd : (s.running.map (·.token)).Nodup) (ho : o ∈ s.running)
    (hv : s1.visible = s.visible) (ha : s1.arriving = s.arriving) (hask : s1.asked = s.asked) (he : s1.ended = s.ended)
    (hu : s1.unsettled = s.unsettled) (hwn : s1.wanted = s.wanted)
    (hr : s1.running = s.running.filter (·.token != o.token))
    (hwait : s1.waiting = (o.request.slots.map fun slot => ({ slot, timer := some s.token, failures := n } : Waiting)) ++
      s.waiting.filter (fun w => !o.request.slots.contains w.slot))
    (hre : s1.reAskTimers = s.reAskTimers) (hst : s1.settleTimers = s.settleTimers) (hq : s1.quietTimer = s.quietTimer)
    (hc : s1.capTimer = s.capTimer) (hn : s1.nextToken = s.nextToken + 1) :
    Tr s ({ state := s1.putBackAll o.request.wants,
            effects := #[.startTimer s.token (Account.retryDelay n)] } : Stepped H) := by
  have hpb := putBackAll_eq o.request.wants s1
  have tokW : ∀ t, (∃ y ∈ s1.waiting, y.timer = some t) → t = s.token ∨ ∃ y ∈ s.waiting, y.timer = some t := by
    intro t ⟨y, hy, hyt⟩
    rw [hwait] at hy
    rcases List.mem_append.mp hy with hy | hy
    · obtain ⟨sl, _, rfl⟩ := List.mem_map.mp hy
      simp only [Option.some.injEq] at hyt
      exact Or.inl hyt.symm
    · exact Or.inr ⟨y, (List.mem_filter.mp hy).1, hyt⟩
  have hw : ∀ w, w ∈ s.wanted → w ∈ (s1.putBackAll o.request.wants).wanted := fun w h =>
    putBackAll_sub _ s1 w (hwn ▸ h)
  refine { mono := ?_, run := ?_, timer := ?_, effs := ?_, effNodup := by simp, noCommit := by simp, cover := ?_,
           visible := ?_,
           nodup := ?_, apart := ?_,
           ended := ?_, arriving := ?_, asked := ?_, backoff := ?_, held := ?_, unsettled := ?_ }
  · show s.nextToken ≤ (s1.putBackAll o.request.wants).nextToken
    rw [hpb]; show s.nextToken ≤ s1.nextToken; rw [hn]; exact Nat.le_succ _
  · intro g hg
    have hg' : g ∈ s1.running := by rw [hpb] at hg; exact hg
    rw [hr] at hg'
    exact Or.inl (List.mem_filter.mp hg').1
  · intro t ht
    have ht' : s1.HasTimer t := by rw [hpb] at ht; exact ht
    rcases ht' with hw' | ht' | ht' | ht' | ht'
    · rcases tokW t hw' with rfl | hw'
      · refine Or.inr ⟨Nat.le_refl _, ?_, _, List.mem_singleton_self _⟩
        show s.nextToken < (s1.putBackAll o.request.wants).nextToken
        rw [hpb]; show s.nextToken < s1.nextToken; rw [hn]; exact Nat.lt_succ_self _
      · exact Or.inl (Or.inl hw')
    · rw [hq] at ht'; exact Or.inl (Or.inr (Or.inl ht'))
    · rw [hc] at ht'; exact Or.inl (Or.inr (Or.inr (Or.inl ht')))
    · rw [hre] at ht'; exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ht'))))
    · rw [hst] at ht'; exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ht'))))
  · intro e hef
    simp only [List.mem_singleton] at hef
    subst hef
    refine ⟨(fun _ h => by cases h), Nat.le_refl _, ?_⟩
    show s.nextToken < (s1.putBackAll o.request.wants).nextToken
    rw [hpb]; show s.nextToken < s1.nextToken; rw [hn]; exact Nat.lt_succ_self _
  · intro k hvk h
    have hv1 : k ∈ s1.visible := hv ▸ hvk
    rcases h with h | h | h | h | h
    · left; show k ∈ (s1.putBackAll o.request.wants).arriving; rw [hpb]; show k ∈ s1.arriving; rw [ha]; exact h
    · exact Or.inr (Or.inl (hw _ h))
    · simp only [State.busy, List.any_eq_true] at h
      obtain ⟨g, hg, hgs⟩ := h
      by_cases hgo : g.token = o.token
      · right; left
        apply putBackAll_confirm _ s1 k _ hv1
        have hgo' : g = o := Model.CounterWorld.eq_of_nodup_map hnd hg ho hgo
        subst hgo'
        exact confirm_of_slots hgs
      · right; right; left
        show (s1.putBackAll o.request.wants).busy _ = true
        rw [hpb]
        show s1.busy _ = true
        simp only [State.busy, List.any_eq_true]
        rw [hr]
        exact ⟨g, List.mem_filter.mpr ⟨hg, by simpa using hgo⟩, hgs⟩
    · right; right; right; left
      show ∃ e ∈ (s1.putBackAll o.request.wants).reAskTimers, e.1 = k
      rw [hpb]; show ∃ e ∈ s1.reAskTimers, e.1 = k; rw [hre]; exact h
    · right; right; right; right
      show k ∈ (s1.putBackAll o.request.wants).unsettled
      rw [hpb]; show k ∈ s1.unsettled; rw [hu]; exact h
  · show (s1.putBackAll o.request.wants).visible = s.visible
    rw [hpb]; exact hv
  · intro hnd' _
    show ((s1.putBackAll o.request.wants).running.map (·.token)).Nodup
    rw [hpb]; show (s1.running.map (·.token)).Nodup; rw [hr]
    exact hnd'.sublist ((List.filter_sublist).map _)
  · intro hap hf
    have hfr : ∀ t, t ∈ (s1.putBackAll o.request.wants).reAskToks ↔ t ∈ s.reAskToks := by
      intro t; rw [hpb]; show t ∈ s1.reAskToks ↔ _; unfold State.reAskToks; rw [hre]
    refine hap.extend hf (fr := []) (fs := []) (fw := [s.token]) (fa := []) ?_ ?_ (by simp) (by simp) (by simp)
      (fun t h => Or.inl ((hfr t).mp h)) ?_ ?_ ?_
    · rw [hpb]; show (s1.reAskTimers.map (·.2)).Nodup; rw [hre]; exact hap.1
    · intro t ht; simp at ht; subst ht; exact Nat.le_refl _
    · intro t ht
      rw [hpb] at ht
      left
      have : t ∈ s1.settleTimers.map (·.2) := ht
      rw [hst] at this; exact this
    · intro t ht
      rw [hpb] at ht
      obtain ⟨y, hy, hyt⟩ := List.mem_filterMap.mp ht
      rcases tokW t ⟨y, hy, hyt⟩ with rfl | ⟨y', hy', hyt'⟩
      · exact Or.inr (List.mem_singleton_self _)
      · exact Or.inl (List.mem_filterMap.mpr ⟨y', hy', hyt'⟩)
    · intro t ht
      rw [hpb] at ht
      left
      show t ∈ s.quietTimer.toList ++ s.capTimer.toList
      have : t ∈ s1.quietTimer.toList ++ s1.capTimer.toList := ht
      rw [hq, hc] at this; exact this
  · intro k hk
    have : k ∈ s1.ended := by rw [hpb] at hk; exact hk
    rw [he] at this; exact this
  · intro h h1
    show (s1.putBackAll o.request.wants).quietTimer.isSome = true
    rw [hpb]; show s1.quietTimer.isSome = true; rw [hq]
    apply h
    have : (s1.putBackAll o.request.wants).arriving ≠ [] := h1
    rw [hpb] at this; show s.arriving ≠ []; rw [← ha]; exact this
  · intro h k hk
    rw [hpb] at hk ⊢
    show k ∈ s1.visible; rw [hv]
    have : k ∈ s1.asked := hk
    rw [hask] at this
    exact h k this
  · intro hb k hk hvk
    have hv1 : k ∈ s1.visible := by rw [hpb] at hvk; exact hvk
    have hk1 : s1.backingOff (.confirm k) = true := by rw [hpb] at hk; exact hk
    simp only [State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at hk1
    obtain ⟨y, hy, hys, hyt⟩ := hk1
    rw [hwait] at hy
    rcases List.mem_append.mp hy with hy | hy
    · obtain ⟨sl, hsl, rfl⟩ := List.mem_map.mp hy
      left
      apply putBackAll_confirm _ s1 k _ hv1
      simp only at hys
      subst hys
      exact confirm_of_slots (List.contains_iff_mem.mpr hsl)
    · have hold : s.backingOff (.confirm k) = true := by
        simp only [State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq]
        exact ⟨y, (List.mem_filter.mp hy).1, hys, hyt⟩
      rcases hb k hold (hv ▸ hv1) with h | h
      · exact Or.inl (hw _ h)
      · right; rw [hpb]; show k ∈ s1.arriving; rw [ha]; exact h
  · intro _ _ _ _ k _ _ h
    have e1 : (s1.putBackAll o.request.wants).arriving = s.arriving := by rw [hpb]; exact ha
    have e2 : (s1.putBackAll o.request.wants).reAskTimers = s.reAskTimers := by rw [hpb]; exact hre
    have e3 : (s1.putBackAll o.request.wants).unsettled = s.unsettled := by rw [hpb]; exact hu
    exact h.mono (fun h => by show k ∈ (s1.putBackAll o.request.wants).arriving; rw [e1]; exact h) (hw _)
      (fun h => by show ∃ e ∈ (s1.putBackAll o.request.wants).reAskTimers, e.1 = k; rw [e2]; exact h)
      (fun h => by show k ∈ (s1.putBackAll o.request.wants).unsettled; rw [e3]; exact h)
  · intro hun k hk
    have hk1 : k ∈ s.unsettled := by
      have : k ∈ s1.unsettled := by rw [hpb] at hk; exact hk
      rw [hu] at this; exact this
    obtain ⟨hvk, hbw⟩ := hun k hk1
    have hv1 : k ∈ s1.visible := by rw [hv]; exact hvk
    refine ⟨by rw [hpb]; exact hv1, ?_⟩
    rcases hbw with hb | hw'
    · simp only [State.busy, List.any_eq_true] at hb
      obtain ⟨g, hg, hgs⟩ := hb
      by_cases hgo : g.token = o.token
      · right
        apply putBackAll_confirm _ s1 k _ hv1
        have : g = o := Model.CounterWorld.eq_of_nodup_map hnd hg ho hgo
        subst this
        exact confirm_of_slots hgs
      · left
        show (s1.putBackAll o.request.wants).busy _ = true
        rw [hpb]
        show s1.busy _ = true
        simp only [State.busy, List.any_eq_true]
        rw [hr]
        exact ⟨g, List.mem_filter.mpr ⟨hg, by simpa using hgo⟩, hgs⟩
    · right; exact hw _ hw'

/-! ### Changes that may drop coverage: a commit's end -/

/-- `Tr` without its coverage: a step that may stop covering some keys (an operation's end), the rest as `Tr`. -/
structure TrX (s : State) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  run : ∀ o ∈ st.state.running, o ∈ s.running ∨
    (s.nextToken ≤ o.token.n ∧ o.token.n < st.state.nextToken ∧ o.evIn st.effects.toList)
  timer : ∀ t, st.state.HasTimer t → s.HasTimer t ∨
    (s.nextToken ≤ t.n ∧ t.n < st.state.nextToken ∧ ∃ ms, Effect.startTimer t ms ∈ st.effects.toList)
  effs : ∀ e ∈ st.effects.toList, (∀ t, e ≠ .cancel t) ∧ s.nextToken ≤ e.tok.n ∧ e.tok.n < st.state.nextToken
  effNodup : (st.effects.toList.map Effect.tok).Nodup
  visible : st.state.visible = s.visible
  nodup : (s.running.map (·.token)).Nodup → (∀ o ∈ s.running, o.token.n < s.nextToken) →
    (st.state.running.map (·.token)).Nodup
  apart : s.Apart → s.TimersFresh → st.state.Apart
  ended : ∀ k ∈ st.state.ended, k ∈ s.ended
  arriving : (s.arriving ≠ [] → s.quietTimer.isSome = true) → st.state.arriving ≠ [] →
    st.state.quietTimer.isSome = true
  asked : (∀ k ∈ s.asked, k ∈ s.visible) → ∀ k ∈ st.state.asked, k ∈ st.state.visible
  backoff : s.Backoff → st.state.Backoff

theorem Tr.toX {s : State} {st : Stepped H} (h : Tr s st) : TrX s st :=
  ⟨h.mono, h.run, h.timer, h.effs, h.effNodup, h.visible, h.nodup, h.apart, h.ended, h.arriving, h.asked, h.backoff⟩

theorem TrX.fresh {s : State} {st : Stepped H} (h : TrX s st) (hf : ∀ o ∈ s.running, o.token.n < s.nextToken) :
    ∀ o ∈ st.state.running, o.token.n < st.state.nextToken := fun o ho =>
  (h.run o ho).elim (fun h' => Nat.lt_of_lt_of_le (hf o h') h.mono) (fun h' => h'.2.1)

theorem TrX.timersFresh {s : State} {st : Stepped H} (h : TrX s st) (hf : s.TimersFresh) : st.state.TimersFresh :=
  fun t ht => (h.timer t ht).elim (fun h' => Nat.lt_of_lt_of_le (hf t h') h.mono) (fun h' => h'.2.1)

theorem TrX.ok0 {s : State} {st : Stepped H} (h : TrX s st) (ho : s.Ok0) : st.state.Ok0 where
  nodup := h.nodup ho.nodup ho.fresh
  fresh := h.fresh ho.fresh
  timersFresh := h.timersFresh ho.timersFresh
  apart := h.apart ho.apart ho.timersFresh
  ended := by
    cases he : st.state.ended with
    | nil => rfl
    | cons k _ =>
      have := h.ended k (by rw [he]; exact List.mem_cons_self ..)
      rw [ho.ended] at this; cases this
  arriving := h.arriving ho.arriving
  asked := h.asked ho.asked
  backoff := h.backoff ho.backoff

theorem TrX.trans {s : State} {x : Stepped H} {f : State → Stepped H} (hx : TrX s x) (hy : Tr x.state (f x.state)) :
    TrX s (x.andThen f) := by
  have hy' := hy.toX
  refine ⟨Nat.le_trans hx.mono hy.mono, ?_, ?_, ?_, ?_, hy.visible.trans hx.visible,
    fun hn hf => hy.nodup (hx.nodup hn hf) (hx.fresh hf), fun ha hf => hy.apart (hx.apart ha hf) (hx.timersFresh hf),
    fun k hk => hx.ended k (hy.ended k hk), fun h => hy.arriving (hx.arriving h), fun h => hy.asked (hx.asked h),
    fun h => hy.backoff (hx.backoff h)⟩
  · intro o ho
    rcases hy.run o ho with ho | ⟨h1, h2, h3⟩
    · rcases hx.run o ho with ho | ⟨h1, h2, h3⟩
      · exact Or.inl ho
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono,
          Op.evIn_mono (fun e he => by simp [Stepped.andThen, he]) h3⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, Op.evIn_mono (fun e he => by simp [Stepped.andThen, he]) h3⟩
  · intro t ht
    rcases hy.timer t ht with ht | ⟨h1, h2, ms, hm⟩
    · rcases hx.timer t ht with ht | ⟨h1, h2, ms, hm⟩
      · exact Or.inl ht
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono, ms, by simp [Stepped.andThen, hm]⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, ms, by simp [Stepped.andThen, hm]⟩
  · intro e he
    simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · obtain ⟨h1, h2, h3⟩ := hx.effs e he; exact ⟨h1, h2, Nat.lt_of_lt_of_le h3 hy.mono⟩
    · obtain ⟨h1, h2, h3⟩ := hy.effs e he; exact ⟨h1, Nat.le_trans hx.mono h2, h3⟩
  · simp only [Stepped.andThen, Array.toList_append, List.map_append]
    refine List.nodup_append.mpr ⟨hx.effNodup, hy.effNodup, ?_⟩
    intro a ha b hb hab
    obtain ⟨e1, he1, rfl⟩ := List.mem_map.mp ha
    obtain ⟨e2, he2, rfl⟩ := List.mem_map.mp hb
    have h1 := (hx.effs e1 he1).2.2
    have h2 := (hy.effs e2 he2).2.1
    rw [hab] at h1; omega

/-- An answer's commit: its operation moves on under a fresh token, its commit the one effect. -/
theorem commit_trx (s : State) (o : Op) (p : Plan H) :
    TrX s (s.commit o p : Stepped H) where
  mono := Nat.le_succ _
  run := by
    intro g hg
    simp only [State.commit, State.advance, List.mem_map] at hg
    obtain ⟨g0, hg0, rfl⟩ := hg
    split
    · exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, p, by simp [State.commit]⟩
    · exact Or.inl hg0
  timer := fun t ht => Or.inl (State.HasTimer.of_eq rfl rfl rfl rfl rfl ht)
  effs := by
    intro e he
    simp only [State.commit, List.mem_singleton] at he
    subst he
    exact ⟨(fun _ h => by cases h), Nat.le_refl _, Nat.lt_succ_self _⟩
  effNodup := by simp [State.commit]
  visible := rfl
  nodup := by
    intro hnd hf
    show ((s.advance o).running.map (·.token)).Nodup
    simp only [State.advance, List.map_map]
    refine List.pairwise_map.mpr (List.pairwise_map.mp hnd |>.imp_of_mem ?_)
    intro a b ha hb hab
    simp only [Function.comp]
    split <;> split
    · rename_i h1 h2
      simp only [beq_iff_eq] at h1 h2
      exact absurd (h1.trans h2.symm) hab
    · rename_i h1 h2
      intro heq
      have := hf b hb
      rw [← heq] at this
      exact absurd this (Nat.lt_irrefl _)
    · rename_i h1 h2
      intro heq
      have := hf a ha
      rw [heq] at this
      exact absurd this (Nat.lt_irrefl _)
    · exact hab
  apart := fun h _ => h
  ended := fun _ h => h
  arriving := id
  asked := id
  backoff := id

/-- A commit's end: its operation dropped, its slots' backoffs gone, the keys it leaves unsettled split off. -/
theorem ended_trx (s : State) (o : Op) (u : List Key) (hu : ∀ k ∈ u, k ∈ s.unsettled) :
    TrX s (Stepped.none { s.drop o.token with
      waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot), unsettled := u } : Stepped H) where
  mono := Nat.le_refl _
  run := fun g hg => Or.inl (List.mem_filter.mp hg).1
  timer := by
    intro t ht
    rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ht | ht
    · exact Or.inl (Or.inl ⟨y, (List.mem_filter.mp hy).1, hyt⟩)
    · exact Or.inl (Or.inr (Or.inl ht))
    · exact Or.inl (Or.inr (Or.inr (Or.inl ht)))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl ht))))
    · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr ht))))
  effs := by simp [Stepped.none]
  effNodup := by simp [Stepped.none]
  visible := rfl
  nodup := fun hnd _ => hnd.sublist ((List.filter_sublist).map _)
  apart := fun ha hf => ha.extend hf (fr := []) (fs := []) (fw := []) (fa := []) ha.1
    (by simp) (by simp) (by simp) (by simp) (fun t h => Or.inl h) (fun t h => Or.inl h)
    (fun t h => by
      left
      simp only [Stepped.none, State.waitToks, List.mem_filterMap] at h ⊢
      obtain ⟨y, hy, hyt⟩ := h
      exact ⟨y, (List.mem_filter.mp hy).1, hyt⟩)
    (fun t h => Or.inl h)
  ended := fun _ h => h
  arriving := id
  asked := id
  backoff := by
    intro hb k hk hv
    apply hb k _ hv
    simp only [Stepped.none, State.drop, State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at hk ⊢
    obtain ⟨y, hy, hys, hyt⟩ := hk
    exact ⟨y, (List.mem_filter.mp hy).1, hys, hyt⟩

/-- What a commit's end keeps covered: a key covered but by the ending operation, or kept unsettled. -/
theorem ended_covers (s : State) (o : Op) (u : List Key) (k : Key) (hnd : (s.running.map (·.token)).Nodup)
    (ho : o ∈ s.running) (h : s.Covers k) (hu : k ∈ s.unsettled → k ∈ u) :
    (Stepped.none { s.drop o.token with
      waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot), unsettled := u } : Stepped H).state.Covers k
    ∨ o.request.slots.contains (.confirm k) = true := by
  rcases h with h | h | h | h | h
  · exact Or.inl (Or.inl h)
  · exact Or.inl (Or.inr (Or.inl h))
  · simp only [State.busy, List.any_eq_true] at h
    obtain ⟨g, hg, hgs⟩ := h
    by_cases hgo : g.token = o.token
    · have : g = o := Model.CounterWorld.eq_of_nodup_map hnd hg ho hgo
      subst this
      exact Or.inr hgs
    · left; right; right; left
      simp only [Stepped.none, State.drop, State.busy, List.any_eq_true]
      exact ⟨g, List.mem_filter.mpr ⟨hg, by simpa using hgo⟩, hgs⟩
  · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inl h))))
  · exact Or.inl (Or.inr (Or.inr (Or.inr (Or.inr (hu h)))))

theorem endKeys_nil_tr (s : State) : Tr s (Stepped.none (s.endKeys []) : Stepped H) :=
  Tr.pure rfl rfl rfl rfl rfl rfl rfl (fun _ _ h => h) rfl (by simp [State.endKeys]) rfl rfl id (fun _ _ h => h)
    (fun h => h)

theorem putBack_tr (s : State) (w : Want) : Tr s (Stepped.none (s.putBack w) : Stepped H) := by
  rw [putBack_eq]
  obtain ⟨l, hl⟩ := putBack_wanted s w
  refine Tr.pure rfl rfl rfl rfl rfl rfl rfl ?_ rfl rfl rfl rfl ?_ ?_ ?_
  · intro k _ h; exact h.mono id (fun h => by show _ ∈ (s.putBack w).wanted; rw [hl]; exact List.mem_append_left _ h)
      (fun h => h) id id
  · intro hb k hk hv
    exact (hb k hk hv).imp (fun h => by show _ ∈ (s.putBack w).wanted; rw [hl]; exact List.mem_append_left _ h) id
  · intro k _ h; exact h.mono id (fun h => by show _ ∈ (s.putBack w).wanted; rw [hl]; exact List.mem_append_left _ h)
      id id
  · intro h k hk
    exact ⟨(h k hk).1, (h k hk).2.imp id
      (fun h => by show _ ∈ (s.putBack w).wanted; rw [hl]; exact List.mem_append_left _ h)⟩

/-- Asking keys again covers every shown key among them, and keeps what was covered. -/
theorem reAskAll_fold_covers (k : Key) : ∀ (l : List Key) (x : Stepped H), k ∈ x.state.visible →
    x.state.ended = [] → x.state.Backoff → (x.state.Covers k ∨ k ∈ l) →
    (l.foldl (fun st k => st.andThen (·.reAskLater k)) x).state.Covers k
  | [], x, _, _, _, h => by
    rcases h with h | h
    · exact h
    · cases h
  | a :: l, x, hv, he, hb, h => by
    simp only [List.foldl_cons]
    have hT := reAskLater_tr (H := H) x.state a
    apply reAskAll_fold_covers k l
    · show k ∈ (x.state.reAskLater a).state.visible; rw [hT.visible]; exact hv
    · show (x.state.reAskLater a).state.ended = []
      cases he' : (x.state.reAskLater a : Stepped H).state.ended with
      | nil => rfl
      | cons k' _ =>
        have := hT.ended k' (by rw [he']; exact List.mem_cons_self ..)
        rw [he] at this; cases this
    · exact hT.backoff hb
    · rcases h with h | h
      · exact Or.inl (hT.cover k hv h)
      · rcases List.mem_cons.mp h with rfl | h
        · exact Or.inl (reAskLater_covers x.state k hv he hb)
        · exact Or.inr h

theorem reAskAll_covers (s : State) (l : List Key) (k : Key) (hv : k ∈ s.visible) (he : s.ended = []) (hb : s.Backoff)
    (h : s.Covers k ∨ k ∈ l) : (s.reAskAll l : Stepped H).state.Covers k :=
  reAskAll_fold_covers k l (Stepped.none s) hv he hb h

/-- A commit's end: what it keeps of the machine (its coverage is `onCommitted_covers`). -/
theorem onCommitted_trx (s : State) (o : Op) (r : CommitResult) (hr : ∀ again ended, r = .done again ended → ended = []) :
    TrX s (s.onCommitted o r : Stepped H) := by
  unfold State.onCommitted
  dsimp only
  have base := ended_trx (H := H) s o s.unsettled (fun _ h => h)
  have plain : TrX s ((Stepped.none { s.drop o.token with
      waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot), unsettled := s.unsettled }).andThen
      State.start : Stepped H) := base.trans (f := State.start) (start_tr _)
  match hreq : o.request, hr' : r with
  | .readAll k v, .more =>
    have h := (base.trans (f := fun s1 => Stepped.none (s1.putBack (.readAll k v))) (putBack_tr _ _)).trans
      (f := State.start) (start_tr _)
    simpa [Stepped.andThen, Stepped.none, State.drop, hreq] using h
  | .fill k lo hi, .done again ended =>
    by_cases hc : again.contains k = true
    · dsimp only
      rw [if_pos hc]
      have h := (base.trans (f := fun s1 => Stepped.none (s1.putBack (.fill k lo hi))) (putBack_tr _ _)).trans
        (f := State.start) (start_tr _)
      simpa [Stepped.andThen, Stepped.none, State.drop, hreq] using h
    · dsimp only
      rw [if_neg hc]
      simpa [Stepped.andThen, Stepped.none, State.drop, hreq] using plain
  | .confirm keys, .done again ended =>
    have he := hr again ended rfl
    subst he
    have b2 := ended_trx (H := H) s o (s.unsettled.filter (!keys.contains ·)) (fun _ h => (List.mem_filter.mp h).1)
    have h := ((b2.trans (f := fun s2 => Stepped.none (s2.endKeys [])) (endKeys_nil_tr _)).trans
      (f := fun s3 => s3.reAskAll (again ++ (s.unsettled.filter keys.contains))) (reAskAll_tr _ _)).trans
      (f := State.start) (start_tr _)
    simpa [Stepped.andThen, Stepped.none, State.drop, hreq] using h
  | .readAll _ _, .done _ _ => simpa [Stepped.andThen, Stepped.none, State.drop, hreq] using plain
  | .fill _ _ _, .more => simpa [Stepped.andThen, Stepped.none, State.drop, hreq] using plain
  | .confirm _, .more => simpa [Stepped.andThen, Stepped.none, State.drop, hreq] using plain
/-- What a commit's end leaves covered: a shown key covered but by the ending confirmation, or asked again by its
result, or unsettled. -/
theorem onCommitted_covers (s : State) (o : Op) (r : CommitResult) (ho0 : s.Ok0) (ho : o ∈ s.running)
    (hr : ∀ again ended, r = .done again ended → ended = []) (k : Key) (hv : k ∈ s.visible)
    (h : (s.Covers k ∧ o.request.slots.contains (.confirm k) = false) ∨
      (∃ keys again ended, o.request = .confirm keys ∧ r = .done again ended ∧ k ∈ again) ∨ k ∈ s.unsettled ∨
      (k ∈ s.arriving ∨ Want.confirm k ∈ s.wanted ∨ ∃ e ∈ s.reAskTimers, e.1 = k)) :
    (s.onCommitted o r : Stepped H).state.Covers k := by
  have hnd := ho0.nodup
  have h : (s.Covers k ∧ o.request.slots.contains (.confirm k) = false) ∨
      (∃ keys again ended, o.request = .confirm keys ∧ r = .done again ended ∧ k ∈ again) ∨ k ∈ s.unsettled ∨
      (k ∈ s.arriving ∨ Want.confirm k ∈ s.wanted ∨ ∃ e ∈ s.reAskTimers, e.1 = k) := h
  -- the dropped state covers `k` when the ending operation did not, or `k` stays unsettled
  have drop0 : ∀ u : List Key, (∀ x ∈ u, x ∈ s.unsettled) → (k ∈ s.unsettled → k ∈ u) →
      (s.Covers k ∧ o.request.slots.contains (.confirm k) = false) ∨ k ∈ u ∨
        (k ∈ s.arriving ∨ Want.confirm k ∈ s.wanted ∨ ∃ e ∈ s.reAskTimers, e.1 = k) →
      (Stepped.none { s.drop o.token with
        waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot), unsettled := u } : Stepped H).state.Covers k := by
    intro u hu hku hk
    rcases hk with ⟨hc, hns⟩ | hk | hk | hk | hk
    · rcases ended_covers (H := H) s o u k hnd ho hc hku with h1 | h1
      · exact h1
      · rw [hns] at h1; cases h1
    · exact Or.inr (Or.inr (Or.inr (Or.inr hk)))
    · exact Or.inl hk
    · exact Or.inr (Or.inl hk)
    · exact Or.inr (Or.inr (Or.inr (Or.inl hk)))
  have notConfirm : (∀ keys, o.request ≠ .confirm keys) →
      (s.Covers k ∧ o.request.slots.contains (.confirm k) = false) ∨ k ∈ s.unsettled ∨
        (k ∈ s.arriving ∨ Want.confirm k ∈ s.wanted ∨ ∃ e ∈ s.reAskTimers, e.1 = k) := by
    intro hnc
    rcases h with h | ⟨keys, _, _, h1, _, _⟩ | h | h
    · exact Or.inl h
    · exact absurd h1 (hnc keys)
    · exact Or.inr (Or.inl h)
    · exact Or.inr (Or.inr h)
  have plainCover : (∀ keys, o.request ≠ .confirm keys) →
      ({ s.drop o.token with waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot) } : State).Covers k := by
    intro hnc
    exact drop0 s.unsettled (fun _ h => h) id (notConfirm hnc)
  unfold State.onCommitted
  dsimp only
  match hreq : o.request, hr' : r with
  | .readAll k' v, .more =>
    have hc := plainCover (by rw [hreq]; intro _ h; cases h)
    exact (start_tr _).cover k (by rw [putBack_eq]; exact hv)
      ((putBack_tr (H := H) _ (.readAll k' v)).cover k hv hc)
  | .fill k' lo hi, .done again ended =>
    have hc := plainCover (by rw [hreq]; intro _ h; cases h)
    dsimp only
    split
    · exact (start_tr _).cover k (by rw [putBack_eq]; exact hv)
        ((putBack_tr (H := H) _ (.fill k' lo hi)).cover k hv hc)
    · exact (start_tr _).cover k hv hc
  | .confirm keys, .done again ended =>
    have he := hr again ended rfl
    subst he
    have hu0 : ∀ x ∈ s.unsettled.filter (!keys.contains ·), x ∈ s.unsettled := fun _ h => (List.mem_filter.mp h).1
    have hok := (ended_trx (H := H) s o _ hu0).ok0 ho0
    have t0 := endKeys_nil_tr (H := H) ({ s.drop o.token with
      waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot),
      unsettled := s.unsettled.filter (!keys.contains ·) } : State)
    have hok1 := t0.ok0 hok
    have hv1 : k ∈ (({ s.drop o.token with
        waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot),
        unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys []).visible := hv
    by_cases hL : k ∈ again ++ s.unsettled.filter keys.contains
    · have c := reAskAll_covers (H := H) (({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys []) (again ++ s.unsettled.filter keys.contains) k hv1 hok1.ended hok1.backoff
        (Or.inr hL)
      rw [hreq] at c
      exact (start_tr _).cover k (by rw [(reAskAll_tr (H := H) _ _).visible]; exact hv) c
    · have hku : k ∈ s.unsettled → k ∈ s.unsettled.filter (!keys.contains ·) := by
        intro hu
        refine List.mem_filter.mpr ⟨hu, ?_⟩
        cases hc : keys.contains k
        · rfl
        · exact absurd (List.mem_append_right _ (List.mem_filter.mpr ⟨hu, hc⟩)) hL
      have hd := drop0 _ hu0 hku (by
        rcases h with h | ⟨keys', again', ended', h1, h2, h3⟩ | h | h
        · exact Or.inl h
        · rw [hreq] at h1; cases h1; cases h2
          exact absurd (List.mem_append_left _ h3) hL
        · exact Or.inr (Or.inl (hku h))
        · exact Or.inr (Or.inr h))
      have c0 := t0.cover k hv hd
      have c1 := (reAskAll_tr (H := H) (again ++ s.unsettled.filter keys.contains) (({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys [])).cover k hv1 c0
      rw [hreq] at c1
      exact (start_tr _).cover k (by rw [(reAskAll_tr (H := H) _ _).visible]; exact hv) c1
  | .readAll _ _, .done _ _ =>
    exact (start_tr _).cover k hv (plainCover (by rw [hreq]; intro _ h; cases h))
  | .fill _ _ _, .more =>
    exact (start_tr _).cover k hv (plainCover (by rw [hreq]; intro _ h; cases h))
  | .confirm keys, .more =>
    have hc : ({ s.drop o.token with waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot) } :
        State).Covers k := by
      apply drop0 s.unsettled (fun _ h => h) id
      rcases h with h | ⟨_, _, _, _, h2, _⟩ | h | h
      · exact Or.inl h
      · cases h2
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr h)
    exact (start_tr _).cover k hv hc

/-! ### Jumps, stored read-alls, reported bits, answers -/

theorem onJump_tr (s : State) (k : Key) (lo hi : Nat) : Tr s (s.onJump k lo hi : Stepped H) := by
  unfold State.onJump
  split
  · exact Tr.none s
  · have t1 : Tr s (Stepped.none ({ s with wanted := s.wanted ++ [.fill k lo hi] } : State) : Stepped H) :=
      Tr.pure rfl rfl rfl rfl rfl rfl rfl
        (fun k' _ h => h.mono id (fun h => List.mem_append_left _ h) (fun h => h) id id) rfl rfl rfl rfl
        (fun hb k' hk hv => (hb k' hk hv).imp (List.mem_append_left _) id)
        (fun k' _ h => h.mono id (fun h => List.mem_append_left _ h) id id)
        (fun h k' hk => ⟨(h k' hk).1, (h k' hk).2.imp id (List.mem_append_left _)⟩)
    have h := t1.trans (f := State.start) (start_tr _)
    simpa [Stepped.andThen, Stepped.none] using h

theorem onReadAll_tr (s : State) (k : Key) (v : Nat) : Tr s (s.onReadAll k v : Stepped H) := by
  unfold State.onReadAll
  split
  · exact Tr.none s
  · have keep : ∀ k', Want.confirm k' ∈ s.wanted →
        Want.confirm k' ∈ s.wanted.filter (·.slot != .readAll k) ++ [.readAll k v] := fun k' h =>
      List.mem_append_left _ (List.mem_filter.mpr ⟨h, by simp [Want.slot]⟩)
    have t1 : Tr s (Stepped.none ({ s with wanted := s.wanted.filter (·.slot != .readAll k) ++ [.readAll k v] } :
        State) : Stepped H) :=
      Tr.pure rfl rfl rfl rfl rfl rfl rfl (fun k' _ h => h.mono id (keep k') (fun h => h) id id) rfl rfl rfl rfl
        (fun hb k' hk hv => (hb k' hk hv).imp (keep k') id) (fun k' _ h => h.mono id (keep k') id id)
        (fun h k' hk => ⟨(h k' hk).1, (h k' hk).2.imp id (keep k')⟩)
    have h := t1.trans (f := State.start) (start_tr _)
    simpa [Stepped.andThen, Stepped.none] using h

/-- A reported confirmed bit: the key's unsettled mark goes (its coverage then rests on the bit), its re-ask step
settles later. -/
theorem onStatsTrue_trx (s : State) (k : Key) : TrX s (s.onStats k true : Stepped H) := by
  unfold State.onStats
  simp only [ite_true]
  have t0 : TrX s (Stepped.none ({ s with unsettled := s.unsettled.erase k } : State) : Stepped H) :=
    ⟨Nat.le_refl _, fun o h => Or.inl h, fun t h => Or.inl h, by simp [Stepped.none], by simp [Stepped.none], rfl,
      fun h _ => h,
      fun h _ => h, fun _ h => h, id, id, id⟩
  have h := t0.trans (f := fun s1 => s1.settleLater k) (settleLater_tr _ _)
  simpa [Stepped.andThen, Stepped.none] using h

theorem onStatsTrue_covers (s : State) (k k' : Key) (hne : k' ≠ k) (hv : k' ∈ s.visible) (h : s.Covers k') :
    (s.onStats k true : Stepped H).state.Covers k' := by
  unfold State.onStats
  simp only [ite_true]
  apply (settleLater_tr (H := H) ({ s with unsettled := s.unsettled.erase k } : State) k).cover k' hv
  exact h.mono id id (fun h => h) id (fun h => List.mem_erase_of_ne hne |>.mpr h)

theorem onStatsFalse_tr (s : State) (k : Key) : Tr s (s.onStats k false : Stepped H) := by
  unfold State.onStats
  exact reAskLater_tr s k

theorem onAnswer_tr (s : State) (o : Op) (e : RequestError) (hnd : (s.running.map (·.token)).Nodup)
    (ho : o ∈ s.running) (he : e.isDefinite = false) : Tr s (s.onAnswer o (.failed e) : Stepped H) := by
    unfold State.onAnswer
    dsimp only
    rw [if_neg (by simp [he])]
    unfold State.backOff
    dsimp only
    have h := (backed_tr (H := H) s
      ({ s.drop o.token with
          nextToken := (s.drop o.token).nextToken + 1,
          waiting := (o.request.slots.map fun slot =>
              ({ slot, timer := some (s.drop o.token).token, failures := o.failures + 1 } : Waiting)) ++
            (s.drop o.token).waiting.filter (fun w => !o.request.slots.contains w.slot) } : State)
      o (o.failures + 1) hnd ho rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl).trans (f := State.start) (start_tr _)
    simpa [Stepped.andThen, State.drop, State.token] using h

/-! ### The screen -/

theorem confirmRequest_isSome {s : State} {p : Want → Bool} {w : Want} (hw : w ∈ s.wanted) (hp : p w = true)
    (hr : s.ready w = true) (hc : ∀ w', p w' = true → ∃ k, w' = .confirm k) : (s.confirmRequest p).isSome = true := by
  unfold State.confirmRequest
  have hf : (s.wanted.find? fun w => p w && s.ready w).isSome = true :=
    List.find?_isSome.mpr ⟨w, hw, by simp [hp, hr]⟩
  obtain ⟨w', hw'⟩ := Option.isSome_iff_exists.mp hf
  have hpw := (Bool.and_eq_true _ _ ▸ List.find?_some hw').1
  obtain ⟨k, rfl⟩ := hc w' hpw
  rw [hw']
  rfl

/-- No request to start: no wanted want is ready. -/
theorem nextRequest_none {s : State} (h : s.nextRequest = none) : ∀ w ∈ s.wanted, s.ready w = false := by
  intro w hw
  cases hr : s.ready w
  · rfl
  · exfalso
    unfold State.nextRequest at h
    split at h
    · cases h
    · rename_i hnf
      split at h
      · cases h
      · rename_i hnr
        split at h
        · cases h
        · rename_i hnt
          have hnc := h
          cases w with
          | fill k lo hi =>
            have hf : (s.wanted.find? fun w => w.isFill && s.ready w).isSome = true :=
              List.find?_isSome.mpr ⟨_, hw, by simp [Want.isFill, hr]⟩
            obtain ⟨w', hw'⟩ := Option.isSome_iff_exists.mp hf
            have hpw := (Bool.and_eq_true _ _ ▸ List.find?_some hw').1
            cases w' with
            | fill k' lo' hi' => exact hnf k' lo' hi' hw'
            | confirm => simp [Want.isFill] at hpw
            | readAll => simp [Want.isFill] at hpw
          | readAll k v =>
            have hf : (s.wanted.find? fun w => w.isReadAll && s.ready w).isSome = true :=
              List.find?_isSome.mpr ⟨_, hw, by simp [Want.isReadAll, hr]⟩
            obtain ⟨w', hw'⟩ := Option.isSome_iff_exists.mp hf
            have hpw := (Bool.and_eq_true _ _ ▸ List.find?_some hw').1
            cases w' with
            | readAll k' v' => exact hnr k' v' hw'
            | confirm => simp [Want.isReadAll] at hpw
            | fill => simp [Want.isReadAll] at hpw
          | confirm k =>
            cases ht : k.thread with
            | some th =>
              have := confirmRequest_isSome (p := Want.isTopicConfirm) hw (by simp [Want.isTopicConfirm, ht]) hr
                (fun w' h => by cases w' with
                  | confirm k' => exact ⟨k', rfl⟩
                  | fill => simp [Want.isTopicConfirm] at h
                  | readAll => simp [Want.isTopicConfirm] at h)
              rw [hnt] at this; cases this
            | none =>
              have := confirmRequest_isSome (p := Want.isChatConfirm) hw (by simp [Want.isChatConfirm, ht]) hr
                (fun w' h => by cases w' with
                  | confirm k' => exact ⟨k', rfl⟩
                  | fill => simp [Want.isChatConfirm] at h
                  | readAll => simp [Want.isChatConfirm] at h)
              rw [hnc] at this; cases this

theorem nextRequest_none_of {s : State} (h : ∀ w ∈ s.wanted, s.ready w = false) : s.nextRequest = none := by
  cases hn : s.nextRequest with
  | none => rfl
  | some r =>
    obtain ⟨⟨w, hw, hwr⟩, hready⟩ := nextRequest_some hn
    have := hready w hwr
    rw [h w hw] at this; cases this

theorem shown_fields (s : State) (keys : List Key) :
    (s.shown keys).visible = keys ∧ (s.shown keys).nextToken = s.nextToken ∧ (s.shown keys).running = s.running ∧
    (s.shown keys).reAsk = s.reAsk.filter (fun e => keys.contains e.1) ∧
    (s.shown keys).reAskTimers = s.reAskTimers.filter (fun e => keys.contains e.1) ∧
    (s.shown keys).settleTimers = s.settleTimers.filter (fun e => keys.contains e.1) ∧
    (∀ k, k ∈ (s.shown keys).arriving ↔ k ∈ s.arriving ∧ k ∈ keys) ∧
    (∀ k, k ∈ (s.shown keys).asked ↔ k ∈ s.asked ∧ k ∈ keys) ∧
    (∀ k, k ∈ (s.shown keys).ended ↔ k ∈ s.ended ∧ k ∈ keys) ∧
    (∀ k, k ∈ (s.shown keys).unsettled ↔ k ∈ s.unsettled ∧ k ∈ keys) ∧
    (∀ e, e ∈ (s.shown keys).reAskTimers ↔ e ∈ s.reAskTimers ∧ e.1 ∈ keys) ∧
    (∀ e, e ∈ (s.shown keys).settleTimers ↔ e ∈ s.settleTimers ∧ e.1 ∈ keys) ∧
    (∀ w, w ∈ (s.shown keys).wanted ↔ w ∈ s.wanted ∧ ∀ k, w = .confirm k → k ∈ keys) ∧
    (∀ y, y ∈ (s.shown keys).waiting ↔ y ∈ s.waiting ∧ ∀ k, y.slot = .confirm k → k ∈ keys) ∧
    ((s.shown keys).quietTimer = s.quietTimer ∧ (s.shown keys).capTimer = s.capTimer ∨
      (s.shown keys).quietTimer = none ∧ (s.shown keys).capTimer = none) ∧
    ((s.shown keys).arriving ≠ [] → (s.shown keys).quietTimer = s.quietTimer) := by
  have hw : ∀ w, w ∈ s.wanted.filter (fun w => match w with
      | .confirm k => keys.contains k
      | _ => true) ↔ w ∈ s.wanted ∧ ∀ k, w = .confirm k → k ∈ keys := by
    intro w
    rw [List.mem_filter]
    cases w with
    | confirm k =>
      simp only [List.contains_iff_mem, Want.confirm.injEq]
      exact ⟨fun h => ⟨h.1, fun _ e => e ▸ h.2⟩, fun h => ⟨h.1, h.2 k rfl⟩⟩
    | fill => simp
    | readAll => simp
  have hy : ∀ y, y ∈ s.waiting.filter (fun w => match w.slot with
      | .confirm k => keys.contains k
      | _ => true) ↔ y ∈ s.waiting ∧ ∀ k, y.slot = .confirm k → k ∈ keys := by
    intro y
    rw [List.mem_filter]
    cases hs : y.slot with
    | confirm k =>
      simp only [List.contains_iff_mem, Slot.confirm.injEq]
      exact ⟨fun h => ⟨h.1, fun _ e => e ▸ h.2⟩, fun h => ⟨h.1, h.2 k rfl⟩⟩
    | fill => simp
    | readAll => simp
  have hk : ∀ (l : List Key) k, k ∈ l.filter keys.contains ↔ k ∈ l ∧ k ∈ keys := by
    intro l k; rw [List.mem_filter, List.contains_iff_mem]
  have he : ∀ (l : List (Key × Token)) e, e ∈ l.filter (fun e => keys.contains e.1) ↔ e ∈ l ∧ e.1 ∈ keys := by
    intro l e; rw [List.mem_filter, List.contains_iff_mem]
  unfold State.shown
  dsimp only
  split
  · rename_i h
    refine ⟨rfl, rfl, rfl, rfl, rfl, rfl, hk _, hk _, hk _, hk _, he _, he _, hw, hy, Or.inr ⟨rfl, rfl⟩, fun h' => ?_⟩
    exact absurd (List.isEmpty_iff.mp h) h'
  · exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, hk _, hk _, hk _, hk _, he _, he _, hw, hy, Or.inl ⟨rfl, rfl⟩, fun _ => rfl⟩

theorem mem_coming {keys : List Key} {s1 : State} {k : Key} :
    k ∈ (keys.filter fun k => !s1.asked.contains k && !s1.arriving.contains k).eraseDups ↔
      k ∈ keys ∧ k ∉ s1.asked ∧ k ∉ s1.arriving := by
  rw [List.mem_eraseDups, List.mem_filter]
  have cf : ∀ (l : List Key), l.contains k = false ↔ k ∉ l := fun l => by
    cases h : l.contains k
    · exact ⟨(fun _ hm => by rw [List.contains_iff_mem.mpr hm] at h; cases h), fun _ => rfl⟩
    · exact ⟨(fun e => by cases e), fun hn => absurd (List.contains_iff_mem.mp h) hn⟩
  simp only [Bool.and_eq_true, Bool.not_eq_true', cf]

theorem onVisible_state (s : State) (keys : List Key) : ∃ q c n,
    (s.onVisible keys : Stepped H).state = { s.shown keys with
      arriving := (s.shown keys).arriving ++
        (keys.filter fun k => !(s.shown keys).asked.contains k && !(s.shown keys).arriving.contains k).eraseDups,
      quietTimer := q, capTimer := c, nextToken := n } := by
  unfold State.onVisible
  dsimp only
  split
  · rename_i h
    refine ⟨(s.shown keys).quietTimer, (s.shown keys).capTimer, (s.shown keys).nextToken, ?_⟩
    rw [List.isEmpty_iff.mp h, List.append_nil]
    rfl
  · unfold State.arrive
    split <;> exact ⟨_, _, _, rfl⟩

theorem onVisible_tr (s : State) (keys : List Key) : Tr (s.shown keys) (s.onVisible keys : Stepped H) := by
  unfold State.onVisible
  dsimp only
  split
  · exact Tr.none _
  · exact arrive_tr _ _

/-! ### A step of the machine -/

/-- What a step keeps of the machine's part, for the world to carry its evidence across: the state's clauses; each
operation kept from before did not take the input as its event, each new one has its effect; each timer kept is awaited
from before and did not fire, each new one has its effect; effects fresh and no cancel; a shown key held by a
confirmation that keeps running stays asked other than by it (unless the input reports it confirmed). -/
structure StepLive (s : State) (x : Input H) (st : Stepped H) : Prop where
  ok : st.state.Ok
  mono : s.nextToken ≤ st.state.nextToken
  run : ∀ o ∈ st.state.running, (o ∈ s.running ∧ ¬ o.evBy x) ∨
    (s.nextToken ≤ o.token.n ∧ o.token.n < st.state.nextToken ∧ o.evIn st.effects.toList)
  timer : ∀ t, st.state.HasTimer t → (s.HasTimer t ∧ x.timerOf ≠ some t) ∨
    (s.nextToken ≤ t.n ∧ t.n < st.state.nextToken ∧ ∃ ms, Effect.startTimer t ms ∈ st.effects.toList)
  effs : ∀ e ∈ st.effects.toList, (∀ t, e ≠ .cancel t) ∧ s.nextToken ≤ e.tok.n ∧ e.tok.n < st.state.nextToken
  effNodup : (st.effects.toList.map Effect.tok).Nodup
  held : ∀ o ∈ s.running, o ∈ st.state.running → ∀ k ∈ st.state.visible,
    o.request.slots.contains (.confirm k) = true → s.CCov k → st.state.CCov k ∨ x = .stats k true
  /-- A new operation starts at its request, but the commit an answer makes: the answered operation's, under a new
  token, with its commit among the effects. -/
  newOps : ∀ o ∈ st.state.running, o ∉ s.running → o.stage = .request ∨
    ∃ o0 ∈ s.running, ∃ c, o0.stage = .request ∧ x = .answered o0.token (.answered c) ∧ o.request = o0.request ∧
      Effect.commit o.token (o0.request.plan c) ∈ st.effects.toList
  /-- No commit is emitted but an answer's, alone: the answered operation moves on. -/
  commits : (∀ e ∈ st.effects.toList, ∀ t p, e ≠ .commit t p) ∨
    ∃ o0 ∈ s.running, ∃ c, o0.stage = .request ∧ x = .answered o0.token (.answered c) ∧
      st.effects.toList = [.commit s.token (o0.request.plan c)] ∧ st.state = s.advance o0

theorem evBy_iff (o : Op) (x : Input H) : o.evBy x ↔
    (o.stage = .request ∧ ∃ a, x = .answered o.token a) ∨ (o.stage = .committing ∧ ∃ r, x = .committed o.token r) := by
  unfold Op.evBy
  cases hs : o.stage <;> cases x <;> simp [eq_comm]

theorem StepLive.of_trxG {s : State} {x : Input H} {st : Stepped H} (ho : s.Ok0) (t : TrX s st) (hsat : st.state.sat)
    (hun : st.state.UnsettledOk) (hrun : ∀ o ∈ s.running, o ∈ st.state.running → ¬ o.evBy x)
    (htm : ∀ t', st.state.HasTimer t' → s.HasTimer t' → x.timerOf ≠ some t')
    (hnew : ∀ o ∈ st.state.running, o ∉ s.running → o.stage = .request ∨
      ∃ o0 ∈ s.running, ∃ c, o0.stage = .request ∧ x = .answered o0.token (.answered c) ∧ o.request = o0.request ∧
        Effect.commit o.token (o0.request.plan c) ∈ st.effects.toList)
    (hcom : (∀ e ∈ st.effects.toList, ∀ t p, e ≠ .commit t p) ∨
      ∃ o0 ∈ s.running, ∃ c, o0.stage = .request ∧ x = .answered o0.token (.answered c) ∧
        st.effects.toList = [.commit s.token (o0.request.plan c)] ∧ st.state = s.advance o0)
    (hheld : ∀ o ∈ s.running, o ∈ st.state.running → ∀ k ∈ st.state.visible,
      o.request.slots.contains (.confirm k) = true → s.CCov k → st.state.CCov k ∨ x = .stats k true) :
    StepLive s x st where
  ok := ⟨t.ok0 ho, hsat, hun⟩
  mono := t.mono
  run := fun o h => (t.run o h).imp (fun h' => ⟨h', hrun o h' h⟩) id
  timer := fun t' h => (t.timer t' h).imp (fun h' => ⟨h', htm t' h h'⟩) id
  effs := t.effs
  effNodup := t.effNodup
  held := hheld
  newOps := hnew
  commits := hcom

theorem StepLive.of_trx {s : State} {x : Input H} {st : Stepped H} (ho : s.Ok0) (t : TrX s st) (hsat : st.state.sat)
    (hun : st.state.UnsettledOk) (hrun : ∀ o ∈ s.running, o ∈ st.state.running → ¬ o.evBy x)
    (htm : ∀ t', st.state.HasTimer t' → s.HasTimer t' → x.timerOf ≠ some t')
    (hnew : ∀ o ∈ st.state.running, o ∉ s.running → o.stage = .request)
    (hnc : ∀ e ∈ st.effects.toList, ∀ t p, e ≠ .commit t p)
    (hheld : ∀ o ∈ s.running, o ∈ st.state.running → ∀ k ∈ st.state.visible,
      o.request.slots.contains (.confirm k) = true → s.CCov k → st.state.CCov k ∨ x = .stats k true) :
    StepLive s x st :=
  StepLive.of_trxG ho t hsat hun hrun htm (fun o h h' => Or.inl (hnew o h h')) (Or.inl hnc) hheld

theorem StepLive.of_tr {s : State} {x : Input H} {st : Stepped H} (ho : s.Ok) (t : Tr s st) (hsat : st.state.sat)
    (hrun : ∀ o ∈ s.running, o ∈ st.state.running → ¬ o.evBy x)
    (htm : ∀ t', st.state.HasTimer t' → s.HasTimer t' → x.timerOf ≠ some t')
    (hnew : ∀ o ∈ st.state.running, o ∉ s.running → o.stage = .request) : StepLive s x st :=
  StepLive.of_trx ho.base t.toX hsat (t.unsettled ho.unsettled) hrun htm hnew t.noCommit fun o ho' ho'' k hk hs hc =>
    Or.inl (t.held ho.base.fresh o ho' ho'' k (by rw [← t.visible]; exact hk) hs hc)

/-- What `start` adds runs at its request. -/
theorem startAll_reqNew : ∀ (n : Nat) (s : State), ∀ o ∈ (s.startAll n : Stepped H).state.running,
    o ∈ s.running ∨ o.stage = .request
  | 0, s => fun o h => Or.inl h
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st h
      obtain ⟨r, _, hn, rfl⟩ := startOne_shape h
      intro o ho
      rcases startAll_reqNew n _ o ho with h1 | h1
      · simp only [State.started, List.mem_append, List.mem_singleton] at h1
        rcases h1 with h1 | rfl
        · exact Or.inl h1
        · exact Or.inr rfl
      · exact Or.inr h1
    · intro o h; exact Or.inl h

theorem reqNew_start {s s1 : State} (h : ∀ o ∈ s1.running, o ∈ s.running) :
    ∀ o ∈ (s1.start : Stepped H).state.running, o ∉ s.running → o.stage = .request := by
  intro o ho hno
  rcases startAll_reqNew (H := H) _ s1 o ho with h1 | h1
  · exact absurd (h o h1) hno
  · exact h1

theorem reqNew_same {s : State} {st : Stepped H} (h : st.state.running = s.running) :
    ∀ o ∈ st.state.running, o ∉ s.running → o.stage = .request := fun o ho hno => absurd (h ▸ ho) hno

theorem sat_of {s s' : State} (h : s.sat) (hl : s'.running.length = s.running.length)
    (hw : ∀ w ∈ s'.wanted, w ∈ s.wanted ∧ (s.ready w = false → s'.ready w = false)) : s'.sat := by
  intro hlt
  apply nextRequest_none_of
  intro w hw'
  obtain ⟨h1, h2⟩ := hw w hw'
  exact h2 (nextRequest_none (h (by rw [← hl]; exact hlt)) w h1)

theorem sat_of_eq {s s' : State} (h : s.sat) (hw : s'.wanted = s.wanted) (hy : s'.waiting = s.waiting)
    (hr : s'.running = s.running) : s'.sat :=
  sat_of h (by rw [hr]) fun w hw' => ⟨hw ▸ hw', fun hr' => by
    simp only [State.ready, State.backingOff, State.busy, hy, hr] at hr' ⊢; exact hr'⟩

theorem shown_timer (s : State) (keys : List Key) (t : Token) (ht : (s.shown keys).HasTimer t) : s.HasTimer t := by
  obtain ⟨_, _, _, _, _, _, _, _, _, _, hre1, hse1, _, hy1, hqc1, _⟩ := shown_fields s keys
  rcases ht with ⟨y, hy, hyt⟩ | ht | ht | ⟨e, he, het⟩ | ⟨e, he, het⟩
  · exact Or.inl ⟨y, ((hy1 y).mp hy).1, hyt⟩
  · rcases hqc1 with ⟨hq, _⟩ | ⟨hq, _⟩
    · rw [hq] at ht; exact Or.inr (Or.inl ht)
    · rw [hq] at ht; cases ht
  · rcases hqc1 with ⟨_, hc⟩ | ⟨_, hc⟩
    · rw [hc] at ht; exact Or.inr (Or.inr (Or.inl ht))
    · rw [hc] at ht; cases ht
  · exact Or.inr (Or.inr (Or.inr (Or.inl ⟨e, ((hre1 e).mp he).1, het⟩)))
  · exact Or.inr (Or.inr (Or.inr (Or.inr ⟨e, ((hse1 e).mp he).1, het⟩)))

/-- The screen's input keeps the state's clauses: a key shown again keeps its wants and waits, a key newly shown is
arriving (a confirmation still backing off for it included). -/
theorem onVisible_ok (s : State) (keys : List Key) (ho : s.Ok) : (s.onVisible keys : Stepped H).state.Ok := by
  obtain ⟨hv1, hn1, hr1, _, hra1, _, ha1, hk1, he1, hu1, hre1, hse1, hw1, hy1, hqc1, hq1⟩ := shown_fields s keys
  have t := onVisible_tr (H := H) s keys
  obtain ⟨q, c, n, hF⟩ := onVisible_state (H := H) s keys
  have tf1 : (s.shown keys).TimersFresh := fun t ht => by
    rw [hn1]; exact ho.base.timersFresh t (shown_timer s keys t ht)
  have nd1 : ((s.shown keys).running.map (·.token)).Nodup := by rw [hr1]; exact ho.base.nodup
  have fr1 : ∀ o ∈ (s.shown keys).running, o.token.n < (s.shown keys).nextToken := by
    rw [hr1, hn1]; exact ho.base.fresh
  have ap1 : (s.shown keys).Apart := by
    refine ho.base.apart.extend ho.base.timersFresh (fr := []) (fs := []) (fw := []) (fa := []) ?_ (by simp)
      (by simp) (by simp) (by simp) ?_ ?_ ?_ ?_
    · show ((s.shown keys).reAskTimers.map (·.2)).Nodup
      rw [hra1]; exact ho.base.apart.1.sublist (List.filter_sublist.map _)
    · intro t ht; left
      obtain ⟨e, he, rfl⟩ := List.mem_map.mp ht
      exact List.mem_map.mpr ⟨e, ((hre1 e).mp he).1, rfl⟩
    · intro t ht; left
      obtain ⟨e, he, rfl⟩ := List.mem_map.mp ht
      exact List.mem_map.mpr ⟨e, ((hse1 e).mp he).1, rfl⟩
    · intro t ht; left
      obtain ⟨y, hy, hyt⟩ := List.mem_filterMap.mp ht
      exact List.mem_filterMap.mpr ⟨y, ((hy1 y).mp hy).1, hyt⟩
    · intro t ht; left
      show t ∈ s.quietTimer.toList ++ s.capTimer.toList
      have ht' : t ∈ (s.shown keys).quietTimer.toList ++ (s.shown keys).capTimer.toList := ht
      rcases hqc1 with ⟨hq, hc⟩ | ⟨hq, hc⟩
      · rw [hq, hc] at ht'; exact ht'
      · rw [hq, hc] at ht'; simp at ht'
  have en1 : (s.shown keys).ended = [] := by
    cases h : (s.shown keys).ended with
    | nil => rfl
    | cons k _ =>
      have := ((he1 k).mp (by rw [h]; exact List.mem_cons_self ..)).1
      rw [ho.base.ended] at this; cases this
  have ar1 : (s.shown keys).arriving ≠ [] → (s.shown keys).quietTimer.isSome = true := by
    intro h
    rw [hq1 h]
    apply ho.base.arriving
    intro hs; apply h
    cases h' : (s.shown keys).arriving with
    | nil => rfl
    | cons k _ =>
      have := ((ha1 k).mp (by rw [h']; exact List.mem_cons_self ..)).1
      rw [hs] at this; cases this
  have as1 : ∀ k ∈ (s.shown keys).asked, k ∈ (s.shown keys).visible := fun k hk => by
    rw [hv1]; exact ((hk1 k).mp hk).2
  have hFw : (s.onVisible keys : Stepped H).state.wanted = (s.shown keys).wanted := by rw [hF]
  have hFy : (s.onVisible keys : Stepped H).state.waiting = (s.shown keys).waiting := by rw [hF]
  have hFr : (s.onVisible keys : Stepped H).state.running = s.running := by rw [hF]; exact hr1
  have hFv : (s.onVisible keys : Stepped H).state.visible = keys := by rw [hF]; exact hv1
  have hFa' : ∀ k ∈ (s.shown keys).arriving, k ∈ (s.onVisible keys : Stepped H).state.arriving := by
    intro k hk; rw [hF]; exact List.mem_append_left _ hk
  have hFa : ∀ k ∈ keys, k ∉ s.asked → k ∈ (s.onVisible keys : Stepped H).state.arriving := by
    intro k hk hka
    by_cases h1 : k ∈ (s.shown keys).arriving
    · exact hFa' k h1
    · rw [hF]
      exact List.mem_append_right _ (mem_coming.mpr ⟨hk, fun h => hka ((hk1 k).mp h).1, h1⟩)
  refine ⟨⟨t.nodup nd1 fr1, t.fresh fr1, t.timersFresh tf1, t.apart ap1 tf1, ?_, t.arriving ar1, t.asked as1, ?_⟩, ?_,
    ?_⟩
  · cases h : (s.onVisible keys : Stepped H).state.ended with
    | nil => rfl
    | cons k _ =>
      have := t.ended k (by rw [h]; exact List.mem_cons_self ..)
      rw [en1] at this; cases this
  · intro k hb hv
    rw [hFv] at hv
    have hb' : s.backingOff (.confirm k) = true := by
      simp only [State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at hb ⊢
      obtain ⟨y, hy, hys, hyt⟩ := hb
      rw [hFy] at hy
      exact ⟨y, ((hy1 y).mp hy).1, hys, hyt⟩
    by_cases hka : k ∈ s.asked
    · rcases ho.base.backoff k hb' (ho.base.asked k hka) with h | h
      · left; rw [hFw]; exact (hw1 _).mpr ⟨h, fun k' e => by cases e; exact hv⟩
      · right; exact hFa' k ((ha1 k).mpr ⟨h, hv⟩)
    · right; exact hFa k hv hka
  · apply sat_of ho.sat (by rw [hFr])
    intro w hw
    rw [hFw] at hw
    obtain ⟨hw0, hwk⟩ := (hw1 w).mp hw
    refine ⟨hw0, fun hr => ?_⟩
    have hbo : s.backingOff w.slot = true → (s.onVisible keys : Stepped H).state.backingOff w.slot = true := by
      intro hb
      simp only [State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at hb ⊢
      obtain ⟨y, hy, h1, h2⟩ := hb
      rw [hFy]
      refine ⟨y, (hy1 y).mpr ⟨hy, fun k hk => ?_⟩, h1, h2⟩
      rw [h1] at hk
      exact hwk k (want_of_slot hk)
    have hbu : (s.onVisible keys : Stepped H).state.busy w.slot = s.busy w.slot := by
      unfold State.busy; rw [hFr]
    unfold State.ready at hr ⊢
    cases hb : s.backingOff w.slot
    · cases hu : s.busy w.slot
      · rw [hb, hu] at hr; cases hr
      · rw [hbu, hu]; simp
    · rw [hbo hb]; simp
  · intro k hk
    have hk1' : k ∈ (s.shown keys).unsettled := by rw [hF] at hk; exact hk
    obtain ⟨hks, hkk⟩ := (hu1 k).mp hk1'
    obtain ⟨_, hbw⟩ := ho.unsettled k hks
    refine ⟨by rw [hFv]; exact hkk, ?_⟩
    rcases hbw with hb | hw
    · left; unfold State.busy at hb ⊢; rw [hFr]; exact hb
    · right; rw [hFw]; exact (hw1 _).mpr ⟨hw, fun k' e => by cases e; exact hkk⟩

/-- A key shown again is covered as it was; a key newly shown is arriving. -/
theorem onVisible_covers (s : State) (keys : List Key) (k : Key) (hk : k ∈ keys)
    (h : k ∈ s.asked → s.Covers k) : (s.onVisible keys : Stepped H).state.Covers k := by
  obtain ⟨hv1, _, hr1, _, _, _, ha1, hk1, _, hu1, hre1, _, hw1, _, _, _⟩ := shown_fields s keys
  obtain ⟨q, c, n, hF⟩ := onVisible_state (H := H) s keys
  by_cases hka : k ∈ s.asked
  · have c1 : (s.shown keys).Covers k := (h hka).mono (fun h => (ha1 k).mpr ⟨h, hk⟩)
      (fun h => (hw1 _).mpr ⟨h, fun k' e => by cases e; exact hk⟩)
      (fun h => by unfold State.busy at h ⊢; rw [hr1]; exact h)
      (fun ⟨e, he, hek⟩ => ⟨e, (hre1 e).mpr ⟨he, by rw [hek]; exact hk⟩, hek⟩) (fun h => (hu1 k).mpr ⟨h, hk⟩)
    exact (onVisible_tr (H := H) s keys).cover k (by rw [hv1]; exact hk) c1
  · left
    by_cases h1 : k ∈ (s.shown keys).arriving
    · rw [hF]; exact List.mem_append_left _ h1
    · rw [hF]
      exact List.mem_append_right _ (mem_coming.mpr ⟨hk, fun h => hka ((hk1 k).mp h).1, h1⟩)

theorem onVisible_ccov (s : State) (keys : List Key) (k : Key) (hk : k ∈ keys) (h : s.CCov k) :
    (s.onVisible keys : Stepped H).state.CCov k := by
  obtain ⟨_, _, _, _, _, _, ha1, _, _, hu1, hre1, _, hw1, _, _, _⟩ := shown_fields s keys
  obtain ⟨q, c, n, hF⟩ := onVisible_state (H := H) s keys
  rw [hF]
  exact h.mono (fun h => List.mem_append_left _ ((ha1 k).mpr ⟨h, hk⟩))
    (fun h => (hw1 _).mpr ⟨h, fun k' e => by cases e; exact hk⟩)
    (fun ⟨e, he, hek⟩ => ⟨e, (hre1 e).mpr ⟨he, by rw [hek]; exact hk⟩, hek⟩) (fun h => (hu1 k).mpr ⟨h, hk⟩)

theorem onVisible_live (s : State) (keys : List Key) (ho : s.Ok) :
    StepLive s (.visible keys) (s.onVisible keys : Stepped H) := by
  obtain ⟨hv1, hn1, hr1, _⟩ := shown_fields s keys
  have t := onVisible_tr (H := H) s keys
  have nev : ∀ o : Op, ¬ o.evBy (.visible keys : Input H) := fun o h => by
    rcases (evBy_iff o _).mp h with ⟨_, _, h⟩ | ⟨_, _, h⟩ <;> cases h
  refine ⟨onVisible_ok s keys ho, ?_, ?_, ?_, ?_, t.effNodup, ?_, ?_, Or.inl t.noCommit⟩
  · rw [← hn1]; exact t.mono
  · intro o h
    rcases t.run o h with h' | h'
    · rw [hr1] at h'; exact Or.inl ⟨h', nev o⟩
    · rw [hn1] at h'; exact Or.inr h'
  · intro t' h
    rcases t.timer t' h with h' | h'
    · exact Or.inl ⟨shown_timer s keys t' h', by simp [Input.timerOf]⟩
    · rw [hn1] at h'; exact Or.inr h'
  · intro e he
    have := t.effs e he
    rw [hn1] at this; exact this
  · intro o _ _ k hk _ h
    have hk' : k ∈ keys := by
      have : (s.onVisible keys : Stepped H).state.visible = keys := by rw [t.visible, hv1]
      rw [this] at hk; exact hk
    exact Or.inl (onVisible_ccov s keys k hk' h)
  · intro o h hno
    obtain ⟨q, c, n, hF⟩ := onVisible_state (H := H) s keys
    have : (s.onVisible keys : Stepped H).state.running = s.running := by rw [hF]; exact hr1
    rw [this] at h; exact absurd h hno

/-! ### Each input's step -/

theorem settleLater_state (s : State) (k : Key) :
    ∃ n st, (s.settleLater k : Stepped H).state = { s with nextToken := n, settleTimers := st } := by
  unfold State.settleLater
  split
  · exact ⟨_, _, rfl⟩
  · exact ⟨s.nextToken, s.settleTimers, rfl⟩

theorem reAskLater_same (s : State) (a : Key) : (s.reAskLater a : Stepped H).state.running = s.running ∧
    (s.reAskLater a : Stepped H).state.visible = s.visible ∧ (s.reAskLater a : Stepped H).state.ended = s.ended ∧
    (s.reAskLater a : Stepped H).state.wanted = s.wanted ∧ (s.reAskLater a : Stepped H).state.waiting = s.waiting := by
  unfold State.reAskLater
  split
  · exact ⟨rfl, rfl, rfl, rfl, rfl⟩
  · split <;> exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem onStats_sat (s : State) (k : Key) (b : Bool) (h : s.sat) : (s.onStats k b : Stepped H).state.sat := by
  unfold State.onStats
  split
  · obtain ⟨n, st, he⟩ := settleLater_state (H := H) ({ s with unsettled := s.unsettled.erase k } : State) k
    rw [he]
    exact sat_of_eq h rfl rfl rfl
  · obtain ⟨h1, _, _, h4, h5⟩ := reAskLater_same (H := H) s k
    exact sat_of_eq h h4 h5 h1

theorem onJump_sat (s : State) (k : Key) (lo hi : Nat) (h : s.sat) : (s.onJump k lo hi : Stepped H).state.sat := by
  unfold State.onJump
  split
  · exact h
  · exact start_sat _

theorem onReadAll_sat (s : State) (k : Key) (v : Nat) (h : s.sat) : (s.onReadAll k v : Stepped H).state.sat := by
  unfold State.onReadAll
  split
  · exact h
  · exact start_sat _

theorem onTimerFired_sat (s : State) (t : Token) (h : s.sat) : (s.onTimerFired t : Stepped H).state.sat := by
  unfold State.onTimerFired
  split
  · unfold State.onArrival; exact start_sat _
  · split
    · exact start_sat _
    · split
      · exact sat_of_eq h rfl rfl rfl
      · split
        · exact start_sat _
        · exact h

theorem onCommitted_sat (s : State) (o : Op) (r : CommitResult) : (s.onCommitted o r : Stepped H).state.sat := by
  unfold State.onCommitted
  dsimp only
  split <;> exact start_sat _

theorem advance_sat (s : State) (o : Op) (h : s.sat) : (s.advance o).sat :=
  sat_of h (by simp [State.advance]) fun w hw => ⟨hw, fun hr => by
    unfold State.ready at hr ⊢; rw [busy_advance]; exact hr⟩

theorem onAnswer_sat (s : State) (o : Op) (a : Answer H) (h : s.sat)
    (hb : ∀ e, a = .failed e → e.isDefinite = false) : (s.onAnswer o a).state.sat := by
  cases a with
  | answered content => exact advance_sat s o h
  | failed e =>
    unfold State.onAnswer
    dsimp only
    rw [if_neg (by rw [hb e rfl]; simp)]
    unfold State.backOff
    exact start_sat _

/-- An operation's end: of the operations before, the one ended is gone (the ones after are new). -/
theorem advance_gone (s : State) (o : Op) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) :
    ∀ g ∈ (s.advance o).running, g ∈ s.running → g.token ≠ o.token := by
  intro g hg hgs heq
  simp only [State.advance, List.mem_map] at hg
  obtain ⟨g0, _, hgeq⟩ := hg
  split at hgeq
  · have h1 : g.token = s.token := by rw [← hgeq]
    have h2 := hf g hgs
    rw [h1] at h2
    exact Nat.lt_irrefl _ h2
  · rename_i hne
    subst hgeq
    simp only [beq_iff_eq] at hne
    exact hne heq

theorem putBackAll_same (ws : List Want) (s : State) :
    (s.putBackAll ws).running = s.running ∧ (s.putBackAll ws).nextToken = s.nextToken := by
  rw [putBackAll_eq]; exact ⟨rfl, rfl⟩

theorem backOff_gone (s : State) (o : Op) (n : Nat) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) :
    ∀ g ∈ (s.backOff o n : Stepped H).state.running, g ∈ s.running → g.token ≠ o.token := by
  intro g hg hgs heq
  unfold State.backOff at hg
  simp only [Stepped.andThen] at hg
  rcases (start_tr (H := H) _).run g hg with h1 | ⟨h1, _, _⟩
  · rw [(putBackAll_same _ _).1] at h1
    simp only [State.drop, List.mem_filter, bne_iff_ne, ne_eq] at h1
    exact h1.2 heq
  · rw [(putBackAll_same _ _).2] at h1
    have := hf g hgs
    simp only [State.drop] at h1
    omega

theorem gone_of_tr {s s0 st : State} {X : Stepped H} {t : Token} (hX : Tr s0 X) (hst : X.state = st)
    (hr : s0.running = s.running.filter (·.token != t)) (hn : s0.nextToken = s.nextToken)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) : ∀ g ∈ st.running, g ∈ s.running → g.token ≠ t := by
  intro g hg hgs heq
  rw [← hst] at hg
  rcases hX.run g hg with h1 | ⟨h1, _, _⟩
  · rw [hr] at h1
    have := (List.mem_filter.mp h1).2
    simp [heq] at this
  · rw [hn] at h1; exact absurd (hf g hgs) (Nat.not_lt.mpr h1)

theorem onCommitted_gone (s : State) (o : Op) (r : CommitResult) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken)
    (hr : ∀ again ended, r = .done again ended → ended = []) :
    ∀ g ∈ (s.onCommitted o r : Stepped H).state.running, g ∈ s.running → g.token ≠ o.token := by
  unfold State.onCommitted
  dsimp only
  match hreq : o.request, hr' : r with
  | .readAll k v, .more =>
    exact gone_of_tr ((putBack_tr (H := H) _ (.readAll k v)).trans (f := State.start) (start_tr _)) rfl (by rfl) (by rfl) hf
  | .fill k lo hi, .done again ended =>
    dsimp only
    split
    · exact gone_of_tr ((putBack_tr (H := H) _ (.fill k lo hi)).trans (f := State.start) (start_tr _)) rfl (by rfl) (by rfl) hf
    · exact gone_of_tr (start_tr (H := H) _) rfl (by rfl) (by rfl) hf
  | .confirm keys, .done again ended =>
    have he := hr again ended rfl
    subst he
    exact gone_of_tr (((endKeys_nil_tr (H := H) ({ s.drop o.token with
        waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
        unsettled := s.unsettled.filter (!keys.contains ·) } : State)).trans
      (f := fun s2 => s2.reAskAll (again ++ s.unsettled.filter keys.contains)) (reAskAll_tr _ _)).trans
      (f := State.start) (start_tr _)) rfl (by rfl) (by rfl) hf
  | .readAll _ _, .done _ _ => exact gone_of_tr (start_tr (H := H) _) rfl (by rfl) (by rfl) hf
  | .fill _ _ _, .more => exact gone_of_tr (start_tr (H := H) _) rfl (by rfl) (by rfl) hf
  | .confirm _, .more => exact gone_of_tr (start_tr (H := H) _) rfl (by rfl) (by rfl) hf

theorem onAnswer_gone (s : State) (o : Op) (a : Answer H) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken)
    (hb : ∀ e, a = .failed e → e.isDefinite = false) :
    ∀ g ∈ (s.onAnswer o a).state.running, g ∈ s.running → g.token ≠ o.token := by
  cases a with
  | answered content => exact advance_gone s o hf
  | failed e =>
    unfold State.onAnswer
    dsimp only
    rw [if_neg (by rw [hb e rfl]; simp)]
    exact backOff_gone s o _ hf

/-- Asking a shown key again while a confirmation holds it leaves it unsettled. -/
theorem reAskLater_ccov (s : State) (k : Key) (hv : k ∈ s.visible) (he : s.ended = [])
    (hb : s.busy (.confirm k) = true) : (s.reAskLater k : Stepped H).state.CCov k := by
  unfold State.reAskLater
  split
  · exact Or.inr (Or.inr (Or.inr (List.mem_append_right _ (List.mem_singleton_self _))))
  · rename_i hc
    have hu : k ∈ s.unsettled := by
      cases h : s.unsettled.contains k
      · exfalso; apply hc
        rw [List.contains_iff_mem.mpr hv, he, hb, h]; rfl
      · exact List.contains_iff_mem.mp h
    split
    · exact Or.inr (Or.inr (Or.inr hu))
    · exact Or.inr (Or.inr (Or.inr hu))

theorem reAskLater_ccov_mono (s : State) (a k : Key) (h : s.CCov k) : (s.reAskLater a : Stepped H).state.CCov k := by
  unfold State.reAskLater
  split
  · exact h.mono id id id (fun h => List.mem_append_left _ h)
  · split
    · exact h
    · exact h.mono id id (fun ⟨e, he, hk⟩ => ⟨e, List.mem_append_left _ he, hk⟩) id

theorem reAskAll_fold_ccov (k : Key) : ∀ (l : List Key) (x : Stepped H), k ∈ x.state.visible → x.state.ended = [] →
    x.state.busy (.confirm k) = true → (x.state.CCov k ∨ k ∈ l) →
    (l.foldl (fun st k => st.andThen (·.reAskLater k)) x).state.CCov k ∧
      (l.foldl (fun st k => st.andThen (·.reAskLater k)) x).state.running = x.state.running
  | [], x, _, _, _, h => by
    refine ⟨?_, rfl⟩
    rcases h with h | h
    · exact h
    · cases h
  | a :: l, x, hv, he, hb, h => by
    simp only [List.foldl_cons]
    obtain ⟨hr, hvv, hee, _, _⟩ := reAskLater_same (H := H) x.state a
    have ih := reAskAll_fold_ccov k l (x.andThen (·.reAskLater a))
      (by show k ∈ (x.state.reAskLater a).state.visible; rw [hvv]; exact hv)
      (by show (x.state.reAskLater a).state.ended = []; rw [hee]; exact he)
      (by show (x.state.reAskLater a).state.busy _ = true; unfold State.busy; rw [hr]; exact hb)
      (by
        rcases h with h | h
        · exact Or.inl (reAskLater_ccov_mono x.state a k h)
        · rcases List.mem_cons.mp h with rfl | h
          · exact Or.inl (reAskLater_ccov x.state _ hv he hb)
          · exact Or.inr h)
    refine ⟨ih.1, ?_⟩
    rw [ih.2]; exact hr

/-- A commit's end keeps a key asked other than by a confirmation that keeps running: an unsettled key of the ended
confirmation that the other one holds is unsettled again (`reAskLater`, the other one busy). -/
theorem onCommitted_held (s : State) (o : Op) (r : CommitResult) (ho0 : s.Ok0)
    (hr : ∀ again ended, r = .done again ended → ended = []) (o' : Op) (ho' : o' ∈ s.running) (k : Key)
    (hv : k ∈ s.visible) (hs : o'.request.slots.contains (.confirm k) = true) (h : s.CCov k) :
    o' ∈ (s.onCommitted o r : Stepped H).state.running → (s.onCommitted o r : Stepped H).state.CCov k := by
  intro ho''
  have hne : o'.token ≠ o.token := onCommitted_gone s o r ho0.fresh hr o' ho'' ho'
  have hos0 : o' ∈ (s.drop o.token).running := List.mem_filter.mpr ⟨ho', by simpa using hne⟩
  have fr0 : ∀ g ∈ (s.drop o.token).running, g.token.n < s.nextToken := fun g hg =>
    ho0.fresh g (List.mem_filter.mp hg).1
  revert ho''
  unfold State.onCommitted
  dsimp only
  match hreq : o.request, hr' : r with
  | .readAll k' v, .more =>
    intro ho''
    exact ((putBack_tr (H := H) _ (.readAll k' v)).trans (f := State.start) (start_tr _)).held (by exact fr0) o' (by exact hos0) ho'' k
      hv hs h
  | .fill k' lo hi, .done again ended =>
    dsimp only
    split
    · intro ho''
      exact ((putBack_tr (H := H) _ (.fill k' lo hi)).trans (f := State.start) (start_tr _)).held (by exact fr0) o' (by exact hos0) ho''
        k hv hs h
    · intro ho''
      exact (start_tr (H := H) _).held (by exact fr0) o' (by exact hos0) ho'' k hv hs h
  | .confirm keys, .done again ended =>
    have he := hr again ended rfl
    subst he
    intro ho''
    by_cases hku : k ∈ s.unsettled ∧ keys.contains k = true
    · -- `k` is asked again by the fold, while `o'` holds it
      have hL : k ∈ again ++ s.unsettled.filter keys.contains :=
        List.mem_append_right _ (List.mem_filter.mpr hku)
      have f := reAskAll_fold_ccov (H := H) k (again ++ s.unsettled.filter keys.contains)
        (Stepped.none (({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys [])) hv
        (by simp [Stepped.none, State.endKeys, State.drop, ho0.ended])
        (List.any_eq_true.mpr ⟨o', hos0, hs⟩) (Or.inr hL)
      have t2 := reAskAll_tr (H := H) (again ++ s.unsettled.filter keys.contains)
        (({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys [])
      have fr2 : ∀ g ∈ (({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys [] |>.reAskAll
            (again ++ s.unsettled.filter keys.contains) : Stepped H).state.running,
          g.token.n < (({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys [] |>.reAskAll
            (again ++ s.unsettled.filter keys.contains) : Stepped H).state.nextToken :=
        t2.fresh fr0
      have ho2 : o' ∈ (({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys [] |>.reAskAll
            (again ++ s.unsettled.filter keys.contains) : Stepped H).state.running := by
        have := f.2
        unfold State.reAskAll
        rw [this]
        exact hos0
      exact (start_tr (H := H) _).held fr2 o' ho2 ho'' k (by rw [t2.visible]; exact hv) hs f.1
    · have h0 : ({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State).CCov k := by
        rcases h with h | h | h | h
        · exact Or.inl h
        · exact Or.inr (Or.inl h)
        · exact Or.inr (Or.inr (Or.inl h))
        · refine Or.inr (Or.inr (Or.inr (List.mem_filter.mpr ⟨h, ?_⟩)))
          cases hc : keys.contains k
          · rfl
          · exact absurd ⟨h, hc⟩ hku
      exact (((endKeys_nil_tr (H := H) ({ s.drop o.token with
          waiting := s.waiting.filter (fun w => !(Request.confirm keys).slots.contains w.slot),
          unsettled := s.unsettled.filter (!keys.contains ·) } : State)).trans
        (f := fun s2 => s2.reAskAll (again ++ s.unsettled.filter keys.contains)) (reAskAll_tr _ _)).trans
        (f := State.start) (start_tr _)).held (by exact fr0) o' (by exact hos0) ho'' k hv hs h0
  | .readAll _ _, .done _ _ =>
    intro ho''
    exact (start_tr (H := H) _).held (by exact fr0) o' (by exact hos0) ho'' k hv hs h
  | .fill _ _ _, .more =>
    intro ho''
    exact (start_tr (H := H) _).held (by exact fr0) o' (by exact hos0) ho'' k hv hs h
  | .confirm _, .more =>
    intro ho''
    exact (start_tr (H := H) _).held (by exact fr0) o' (by exact hos0) ho'' k hv hs h

/-- A reported confirmed bit keeps every other key's asks. -/
theorem onStatsTrue_ccov (s : State) (k k' : Key) (hne : k' ≠ k) (h : s.CCov k') :
    (s.onStats k true : Stepped H).state.CCov k' := by
  unfold State.onStats
  simp only [ite_true]
  obtain ⟨n, st, he⟩ := settleLater_state (H := H) ({ s with unsettled := s.unsettled.erase k } : State) k
  rw [he]
  exact h.mono id id id (fun h => (List.mem_erase_of_ne hne).mpr h)

theorem onCommitted_reqNew (s : State) (o : Op) (r : CommitResult) :
    ∀ g ∈ (s.onCommitted o r : Stepped H).state.running, g ∉ s.running → g.stage = .request := by
  have hd : ∀ g ∈ (s.drop o.token).running, g ∈ s.running := fun g h => (List.mem_filter.mp h).1
  unfold State.onCommitted
  dsimp only
  split
  · exact reqNew_start (fun g h => hd g (by rw [putBack_running] at h; exact h))
  · split
    · exact reqNew_start (fun g h => hd g (by rw [putBack_running] at h; exact h))
    · exact reqNew_start hd
  · exact reqNew_start (fun g h => hd g (by rw [reAskAll_running] at h; exact h))
  · exact reqNew_start hd

theorem onTimerFired_reqNew (s : State) (t : Token) :
    ∀ g ∈ (s.onTimerFired t : Stepped H).state.running, g ∉ s.running → g.stage = .request := by
  have hw : ∀ (s1 : State) k, (s1.wantConfirm k).running = s1.running := fun s1 k => by
    unfold State.wantConfirm; split <;> rfl
  unfold State.onTimerFired
  split
  · unfold State.onArrival
    dsimp only
    refine reqNew_start (fun g h => ?_)
    rw [foldl_wantConfirm_fields] at h
    exact h
  · split
    · refine reqNew_start (fun g h => ?_)
      rw [hw] at h; exact h
    · split
      · exact reqNew_same rfl
      · split
        · exact reqNew_start (fun g h => h)
        · exact reqNew_same rfl

theorem onJump_reqNew (s : State) (k : Key) (lo hi : Nat) :
    ∀ g ∈ (s.onJump k lo hi : Stepped H).state.running, g ∉ s.running → g.stage = .request := by
  unfold State.onJump
  split
  · exact reqNew_same rfl
  · exact reqNew_start (fun g h => h)

theorem onReadAll_reqNew (s : State) (k : Key) (v : Nat) :
    ∀ g ∈ (s.onReadAll k v : Stepped H).state.running, g ∉ s.running → g.stage = .request := by
  unfold State.onReadAll
  split
  · exact reqNew_same rfl
  · exact reqNew_start (fun g h => h)

theorem onStats_reqNew (s : State) (k : Key) (b : Bool) :
    ∀ g ∈ (s.onStats k b : Stepped H).state.running, g ∉ s.running → g.stage = .request := by
  unfold State.onStats
  split
  · obtain ⟨n, st, he⟩ := settleLater_state (H := H) ({ s with unsettled := s.unsettled.erase k } : State) k
    exact reqNew_same (by rw [he])
  · exact reqNew_same (reAskLater_same (H := H) s k).1

theorem backOff_reqNew (s : State) (o : Op) (n : Nat) :
    ∀ g ∈ (s.backOff o n : Stepped H).state.running, g ∉ s.running → g.stage = .request := by
  unfold State.backOff
  dsimp only
  refine reqNew_start (fun g h => ?_)
  rw [(putBackAll_same _ _).1] at h
  exact (List.mem_filter.mp h).1

theorem onStatsTrue_noCommit (s : State) (k : Key) :
    ∀ e ∈ (s.onStats k true : Stepped H).effects.toList, ∀ t p, e ≠ .commit t p := by
  unfold State.onStats
  simp only [ite_true]
  exact (settleLater_tr (H := H) _ k).noCommit

theorem onCommitted_noCommit (s : State) (o : Op) (r : CommitResult)
    (hr : ∀ again ended, r = .done again ended → ended = []) :
    ∀ e ∈ (s.onCommitted o r : Stepped H).effects.toList, ∀ t p, e ≠ .commit t p := by
  unfold State.onCommitted
  dsimp only
  match hreq : o.request, hr' : r with
  | .readAll k v, .more => exact (start_tr (H := H) _).noCommit
  | .fill k lo hi, .done again ended =>
    dsimp only
    split
    · exact (start_tr (H := H) _).noCommit
    · exact (start_tr (H := H) _).noCommit
  | .confirm keys, .done again ended =>
    have he := hr again ended rfl
    subst he
    exact ((reAskAll_tr (H := H) _ _).trans (f := State.start) (start_tr _)).noCommit
  | .readAll _ _, .done _ _ => exact (start_tr (H := H) _).noCommit
  | .fill _ _ _, .more => exact (start_tr (H := H) _).noCommit
  | .confirm _, .more => exact (start_tr (H := H) _).noCommit

theorem advance_unsettled (s : State) (o : Op) (h : s.UnsettledOk) : (s.advance o).UnsettledOk := fun k hk =>
  ⟨(h k hk).1, (h k hk).2.imp (fun hb => by rw [busy_advance]; exact hb) id⟩

theorem onStatsTrue_unsettled (s : State) (k : Key) (h : s.UnsettledOk) :
    (s.onStats k true : Stepped H).state.UnsettledOk := by
  unfold State.onStats
  simp only [ite_true]
  obtain ⟨n, st, he⟩ := settleLater_state (H := H) ({ s with unsettled := s.unsettled.erase k } : State) k
  rw [he]
  intro k' hk'
  exact h k' (List.mem_of_mem_erase hk')

/-- A commit's end keeps every unsettled key asked: the ending confirmation's keys leave `unsettled` (and are asked
again), the others keep their running or wanted confirmation. -/
theorem onCommitted_unsettled (s : State) (o : Op) (r : CommitResult) (ho : s.Ok) (hmem : o ∈ s.running)
    (hr : ∃ ag, r = .done ag []) : (s.onCommitted o r : Stepped H).state.UnsettledOk := by
  obtain ⟨ag, rfl⟩ := hr
  have hnd := ho.base.nodup
  have h0 : ∀ (wt : List Waiting) (u : List Key),
      (∀ k ∈ u, k ∈ s.unsettled ∧ o.request.slots.contains (.confirm k) = false) →
      ({ s.drop o.token with waiting := wt, unsettled := u } : State).UnsettledOk := by
    intro wt u hu k hk
    obtain ⟨hk1, hko⟩ := hu k hk
    obtain ⟨hv, hbw⟩ := ho.unsettled k hk1
    refine ⟨hv, hbw.imp (fun hb => ?_) id⟩
    simp only [State.busy, List.any_eq_true] at hb ⊢
    obtain ⟨g, hg, hgs⟩ := hb
    refine ⟨g, List.mem_filter.mpr ⟨hg, ?_⟩, hgs⟩
    simp only [bne_iff_ne, ne_eq]
    intro hgt
    have : g = o := Model.CounterWorld.eq_of_nodup_map hnd hg hmem hgt
    subst this; rw [hko] at hgs; cases hgs
  unfold State.onCommitted
  dsimp only
  match hreq : o.request with
  | .readAll k v =>
    dsimp only
    refine (start_tr (H := H) _).unsettled (h0 _ _ fun k' hk' => ⟨hk', ?_⟩)
    rw [hreq]; simp [Request.slots, Request.wants, Want.slot]
  | .fill k lo hi =>
    dsimp only
    split
    · refine ((putBack_tr (H := H) _ _).trans (f := State.start) (start_tr _)).unsettled
        (h0 _ _ fun k' hk' => ⟨hk', ?_⟩)
      rw [hreq]; simp [Request.slots, Request.wants, Want.slot]
    · refine (start_tr (H := H) _).unsettled (h0 _ _ fun k' hk' => ⟨hk', ?_⟩)
      rw [hreq]; simp [Request.slots, Request.wants, Want.slot]
  | .confirm keys =>
    dsimp only
    refine (((endKeys_nil_tr (H := H) _).trans (f := fun s2 => s2.reAskAll _) (reAskAll_tr _ _)).trans
      (f := State.start) (start_tr _)).unsettled (h0 _ _ fun k' hk' => ?_)
    obtain ⟨hk1, hk2⟩ := List.mem_filter.mp hk'
    refine ⟨hk1, ?_⟩
    rw [hreq]
    cases hc : (Request.confirm keys).slots.contains (.confirm k')
    · rfl
    · have hw := confirm_of_slots hc
      simp only [Request.wants, List.mem_map, Want.confirm.injEq] at hw
      obtain ⟨k'', hk'', rfl⟩ := hw
      rw [List.contains_iff_mem.mpr hk''] at hk2
      cases hk2

/-- Every input the world gives keeps the machine's part. -/
theorem ct_step_live (s : State) (x : Input H) (ho : s.Ok) (hb : x.benign) : StepLive s x (s.step x) := by
  have nev : ∀ (y : Input H), (∀ t a, y ≠ .answered t a) → (∀ t r, y ≠ .committed t r) →
      ∀ o ∈ s.running, ∀ (_ : o ∈ (s.step y).state.running), ¬ o.evBy y := by
    intro y h1 h2 o _ _ h
    rcases (evBy_iff o y).mp h with ⟨_, _, e⟩ | ⟨_, _, e⟩
    · exact h1 _ _ e
    · exact h2 _ _ e
  have ntm : ∀ (y : Input H), (∀ t, y ≠ .timerFired t) →
      ∀ t, (s.step y).state.HasTimer t → s.HasTimer t → y.timerOf ≠ some t := by
    intro y h t _ _ e
    cases y with
    | timerFired t' => exact h t' rfl
    | _ => simp [Input.timerOf] at e
  cases x with
  | visible keys => exact onVisible_live s keys ho
  | stats k b =>
    cases b with
    | false =>
      exact StepLive.of_tr ho (onStatsFalse_tr s k) (onStats_sat s k false ho.sat)
        (nev _ (fun _ _ e => by cases e) (fun _ _ e => by cases e)) (ntm _ (fun _ e => by cases e))
        (onStats_reqNew s k false)
    | true =>
      refine StepLive.of_trx ho.base (onStatsTrue_trx s k) (onStats_sat s k true ho.sat)
        (onStatsTrue_unsettled s k ho.unsettled)
        (nev _ (fun _ _ e => by cases e) (fun _ _ e => by cases e)) (ntm _ (fun _ e => by cases e))
        (onStats_reqNew s k true) (onStatsTrue_noCommit s k) ?_
      intro o _ _ k' _ _ h
      by_cases hk : k' = k
      · subst hk; exact Or.inr rfl
      · exact Or.inl (onStatsTrue_ccov s k k' hk h)
  | jump k lo hi =>
    exact StepLive.of_tr ho (onJump_tr s k lo hi) (onJump_sat s k lo hi ho.sat)
      (nev _ (fun _ _ e => by cases e) (fun _ _ e => by cases e)) (ntm _ (fun _ e => by cases e))
      (onJump_reqNew s k lo hi)
  | readAll k v =>
    exact StepLive.of_tr ho (onReadAll_tr s k v) (onReadAll_sat s k v ho.sat)
      (nev _ (fun _ _ e => by cases e) (fun _ _ e => by cases e)) (ntm _ (fun _ e => by cases e))
      (onReadAll_reqNew s k v)
  | timerFired t =>
    refine StepLive.of_tr ho (onTimerFired_tr s t ho.base) (onTimerFired_sat s t ho.sat)
      (nev _ (fun _ _ e => by cases e) (fun _ _ e => by cases e)) ?_ (onTimerFired_reqNew s t)
    intro t' h hs e
    simp only [Input.timerOf, Option.some.injEq] at e
    exact onTimerFired_gone s t ho.base t' h hs e.symm
  | answered t a =>
    have hb' : ∀ e, a = .failed e → e.isDefinite = false := fun e he => by subst he; exact hb
    unfold State.step
    dsimp only
    cases hfind : s.running.find? (·.token == t) with
    | none =>
      refine StepLive.of_tr ho (Tr.none s) ho.sat ?_ (fun t' h hs e => by simp [Input.timerOf] at e)
        (reqNew_same rfl)
      intro g hg _ hev
      rcases (evBy_iff g _).mp hev with ⟨_, _, e⟩ | ⟨_, _, e⟩
      · injection e with e1
        exact (List.find?_eq_none.mp hfind g hg) (by simp [e1])
      · cases e
    | some o =>
      dsimp only
      have hmem := List.mem_of_find?_eq_some hfind
      have htok : o.token = t := by simpa using List.find?_some hfind
      cases hst : o.stage with
      | request =>
        dsimp only
        cases a with
        | answered c =>
          refine StepLive.of_trxG ho.base (commit_trx s o (o.request.plan c)) (advance_sat s o ho.sat)
            (advance_unsettled s o ho.unsettled) ?_
            (fun t' h hs e => by simp [Input.timerOf] at e) ?_
            (Or.inr ⟨o, hmem, c, hst, by rw [htok], by simp [State.onAnswer, State.commit, State.token], rfl⟩) ?_
          · intro g hg hg' hev
            rcases (evBy_iff g _).mp hev with ⟨_, _, e⟩ | ⟨_, _, e⟩
            · injection e with e1
              exact advance_gone s o ho.base.fresh g hg' hg (by rw [htok]; exact e1.symm)
            · cases e
          · intro g hg hgn
            right
            simp only [State.onAnswer, State.commit, State.advance, List.mem_map] at hg
            obtain ⟨g0, hg0, hgeq⟩ := hg
            split at hgeq
            · rename_i heq
              have : g0 = o := Model.CounterWorld.eq_of_nodup_map ho.base.nodup hg0 hmem (by simpa using heq)
              subst this
              refine ⟨g0, hmem, c, hst, by rw [htok], by rw [← hgeq], ?_⟩
              rw [← hgeq]; simp [State.onAnswer, State.commit]
            · subst hgeq; exact absurd hg0 hgn
          · intro o' ho' _ k _ _ h
            exact Or.inl h
        | failed e =>
          refine StepLive.of_tr ho (onAnswer_tr s o e ho.base.nodup hmem (hb' e rfl))
            (onAnswer_sat s o (.failed e) ho.sat hb') ?_ (fun t' h hs e => by simp [Input.timerOf] at e) ?_
          · intro g hg hg' hev
            rcases (evBy_iff g _).mp hev with ⟨_, _, e'⟩ | ⟨_, _, e'⟩
            · injection e' with e1
              exact onAnswer_gone s o (.failed e) ho.base.fresh hb' g hg' hg (by rw [htok]; exact e1.symm)
            · cases e'
          · have he : e.isDefinite = false := hb' e rfl
            unfold State.onAnswer
            dsimp only
            rw [if_neg (by simp [he])]
            exact backOff_reqNew s o _
      | committing =>
        dsimp only
        refine StepLive.of_tr ho (Tr.none s) ho.sat ?_ (fun t' h hs e => by simp [Input.timerOf] at e)
          (reqNew_same rfl)
        intro g hg _ hev
        rcases (evBy_iff g _).mp hev with ⟨hs, _, e⟩ | ⟨_, _, e⟩
        · injection e with e1
          have : g = o := Model.CounterWorld.eq_of_nodup_map ho.base.nodup hg hmem (by rw [htok]; exact e1.symm)
          subst this
          rw [hst] at hs; cases hs
        · cases e
  | committed t r =>
    have hr : ∀ again ended, r = .done again ended → ended = [] := fun _ _ he => by
      obtain ⟨ag, hag⟩ := (hb : ∃ ag, r = .done ag [])
      rw [hag] at he; injection he with _ h; exact h.symm
    unfold State.step
    dsimp only
    cases hfind : s.running.find? (·.token == t) with
    | none =>
      refine StepLive.of_tr ho (Tr.none s) ho.sat ?_ (fun t' h hs e => by simp [Input.timerOf] at e)
        (reqNew_same rfl)
      intro g hg _ hev
      rcases (evBy_iff g _).mp hev with ⟨_, _, e⟩ | ⟨_, _, e⟩
      · cases e
      · injection e with e1
        exact (List.find?_eq_none.mp hfind g hg) (by simp [e1])
    | some o =>
      dsimp only
      have hmem := List.mem_of_find?_eq_some hfind
      have htok : o.token = t := by simpa using List.find?_some hfind
      cases hst : o.stage with
      | committing =>
        dsimp only
        refine StepLive.of_trx ho.base (onCommitted_trx s o r hr) (onCommitted_sat s o r)
          (onCommitted_unsettled s o r ho hmem hb) ?_
          (fun t' h hs e => by simp [Input.timerOf] at e) (onCommitted_reqNew s o r) (onCommitted_noCommit s o r hr) ?_
        · intro g hg hg' hev
          rcases (evBy_iff g _).mp hev with ⟨_, _, e⟩ | ⟨_, _, e⟩
          · cases e
          · injection e with e1
            exact onCommitted_gone s o r ho.base.fresh hr g hg' hg (by rw [htok]; exact e1.symm)
        · intro o' ho' ho'' k hk hs h
          have hk' : k ∈ s.visible := by rw [← (onCommitted_trx (H := H) s o r hr).visible]; exact hk
          exact Or.inl (onCommitted_held s o r ho.base hr o' ho' k hk' hs h ho'')
      | request =>
        dsimp only
        refine StepLive.of_tr ho (Tr.none s) ho.sat ?_ (fun t' h hs e => by simp [Input.timerOf] at e)
          (reqNew_same rfl)
        intro g hg _ hev
        rcases (evBy_iff g _).mp hev with ⟨_, _, e⟩ | ⟨hs, _, e⟩
        · cases e
        · injection e with e1
          have : g = o := Model.CounterWorld.eq_of_nodup_map ho.base.nodup hg hmem (by rw [htok]; exact e1.symm)
          subst this
          rw [hst] at hs; cases hs

/-! ### What a step keeps of the operations, and whose its sends are -/

theorem startAll_mono : ∀ (n : Nat) (s : State), ∀ o ∈ s.running, o ∈ (s.startAll n : Stepped H).state.running
  | 0, s => fun o h => h
  | n + 1, s => by
    unfold State.startAll
    cases hso : s.startOne with
    | none => exact fun o h => h
    | some st =>
      obtain ⟨r, _, _, rfl⟩ := startOne_shape hso
      intro o ho
      exact startAll_mono n _ o (by simp [State.started, ho])

theorem startAll_sends : ∀ (n : Nat) (s : State) (t : Token) (r : Request),
    Effect.send t r ∈ (s.startAll n : Stepped H).effects.toList →
    ∃ o ∈ (s.startAll n : Stepped H).state.running, o.token = t ∧ o.stage = .request
  | 0, s, t, r, h => by simp [State.startAll, Stepped.none] at h
  | n + 1, s, t, r, h => by
    unfold State.startAll at h ⊢
    cases hso : s.startOne with
    | none => rw [hso] at h; simp [Stepped.none] at h
    | some st =>
      rw [hso] at h
      obtain ⟨r', _, _, rfl⟩ := startOne_shape hso
      dsimp only at h ⊢
      simp only [Stepped.andThen, Array.toList_append, List.mem_append] at h ⊢
      rcases h with h | h
      · simp only [Array.toList, List.mem_singleton, Effect.send.injEq] at h
        obtain ⟨rfl, rfl⟩ := h
        exact ⟨⟨s.token, r, s.failuresFor r, .request⟩, startAll_mono n _ _ (by simp [State.started]), rfl, rfl⟩
      · exact startAll_sends n _ t r h

theorem start_mono (s : State) : ∀ o ∈ s.running, o ∈ (s.start : Stepped H).state.running := startAll_mono _ s

theorem start_sends (s : State) (t : Token) (r : Request) (h : Effect.send t r ∈ (s.start : Stepped H).effects.toList) :
    ∃ o ∈ (s.start : Stepped H).state.running, o.token = t ∧ o.stage = .request := startAll_sends _ s t r h

/-- Effects that are no send. -/
def NoSend (es : List (Effect H)) : Prop := ∀ t r, Effect.send t r ∉ es

theorem reAskLater_noSend (s : State) (k : Key) : NoSend (s.reAskLater k : Stepped H).effects.toList := by
  unfold State.reAskLater
  split
  · simp [NoSend, Stepped.none]
  · split
    · simp [NoSend, Stepped.none]
    · simp [NoSend]

theorem reAskAll_noSend (s : State) (l : List Key) : NoSend (s.reAskAll l : Stepped H).effects.toList := by
  unfold State.reAskAll
  suffices ∀ (l : List Key) (x : Stepped H), NoSend x.effects.toList →
      NoSend (l.foldl (fun st k => st.andThen (·.reAskLater k)) x).effects.toList from this l _ (by simp [NoSend, Stepped.none])
  intro l
  induction l with
  | nil => intro x hx; exact hx
  | cons a l ih =>
    intro x hx
    simp only [List.foldl_cons]
    apply ih
    intro t r h
    simp only [Stepped.andThen, Array.toList_append, List.mem_append] at h
    rcases h with h | h
    · exact hx t r h
    · exact reAskLater_noSend x.state a t r h

/-- Sends after a prefix that sends nothing are the start's. -/
theorem andThen_start_sends {x : Stepped H} (hx : NoSend x.effects.toList) (t : Token) (r : Request)
    (h : Effect.send t r ∈ (x.andThen State.start).effects.toList) :
    ∃ o ∈ (x.andThen State.start).state.running, o.token = t ∧ o.stage = .request := by
  simp only [Stepped.andThen, Array.toList_append, List.mem_append] at h ⊢
  rcases h with h | h
  · exact absurd h (hx t r)
  · exact start_sends _ t r h

/-- Every send a step emits belongs to an operation at its request, after the step. -/
theorem ct_step_sends (s : State) (x : Input H) (t : Token) (r : Request)
    (h : Effect.send t r ∈ (s.step x).effects.toList) :
    ∃ o ∈ (s.step x).state.running, o.token = t ∧ o.stage = .request := by
  revert h
  cases x with
  | visible keys =>
    unfold State.step
    dsimp only
    intro h
    exfalso
    revert h
    unfold State.onVisible
    dsimp only
    split
    · simp [Stepped.none]
    · unfold State.arrive; split <;> simp
  | stats k b =>
    unfold State.step
    dsimp only
    intro h
    exfalso
    revert h
    unfold State.onStats
    split
    · unfold State.settleLater; split <;> simp [Stepped.none]
    · exact reAskLater_noSend s k t r
  | jump k lo hi =>
    unfold State.step
    dsimp only
    unfold State.onJump
    split
    · simp [Stepped.none]
    · exact start_sends _ t r
  | readAll k v =>
    unfold State.step
    dsimp only
    unfold State.onReadAll
    split
    · simp [Stepped.none]
    · exact start_sends _ t r
  | timerFired tk =>
    unfold State.step
    dsimp only
    unfold State.onTimerFired
    split
    · unfold State.onArrival; exact start_sends _ t r
    · split
      · exact start_sends _ t r
      · split
        · simp [Stepped.none]
        · split
          · exact start_sends _ t r
          · simp [Stepped.none]
  | answered tk a =>
    unfold State.step
    dsimp only
    split
    · split
      · cases a with
        | answered c => simp [State.onAnswer, State.commit]
        | failed e =>
          unfold State.onAnswer
          dsimp only
          split
          · split <;> simp [State.commit]
          · unfold State.backOff
            dsimp only
            exact andThen_start_sends (by simp [NoSend]) t r
      · simp [Stepped.none]
    · simp [Stepped.none]
  | committed tk res =>
    unfold State.step
    dsimp only
    split
    · split
      · unfold State.onCommitted
        dsimp only
        split
        · exact start_sends _ t r
        · exact start_sends _ t r
        · exact andThen_start_sends (reAskAll_noSend _ _) t r
        · exact start_sends _ t r
      · simp [Stepped.none]
    · simp [Stepped.none]

/-- A step keeps every operation the input is not the event of. -/
theorem ct_step_keep (s : State) (x : Input H) (ho : s.Ok) (hb : x.benign) :
    ∀ g ∈ s.running, ¬ g.evBy x → g ∈ (s.step x).state.running := by
  intro g hg
  have hw : ∀ (s1 : State) k, (s1.wantConfirm k).running = s1.running := fun s1 k => by
    unfold State.wantConfirm; split <;> rfl
  have hdrop : ∀ (t : Token), g.token ≠ t → g ∈ (s.drop t).running := fun t hne =>
    List.mem_filter.mpr ⟨hg, by simpa using hne⟩
  cases x with
  | visible keys =>
    intro _
    unfold State.step
    dsimp only
    obtain ⟨_, _, hr1, _⟩ := shown_fields s keys
    obtain ⟨q, c, n, hF⟩ := onVisible_state (H := H) s keys
    rw [hF]
    show g ∈ (s.shown keys).running
    rw [hr1]; exact hg
  | stats k b =>
    intro _
    unfold State.step
    dsimp only
    unfold State.onStats
    split
    · obtain ⟨n, st, he⟩ := settleLater_state (H := H) ({ s with unsettled := s.unsettled.erase k } : State) k
      rw [he]; exact hg
    · rw [(reAskLater_same (H := H) s k).1]; exact hg
  | jump k lo hi =>
    intro _
    unfold State.step
    dsimp only
    unfold State.onJump
    split
    · exact hg
    · exact start_mono _ g hg
  | readAll k v =>
    intro _
    unfold State.step
    dsimp only
    unfold State.onReadAll
    split
    · exact hg
    · exact start_mono _ g hg
  | timerFired tk =>
    intro _
    unfold State.step
    dsimp only
    unfold State.onTimerFired
    split
    · unfold State.onArrival
      dsimp only
      apply start_mono
      rw [foldl_wantConfirm_fields]
      exact hg
    · split
      · apply start_mono
        rw [hw]; exact hg
      · split
        · exact hg
        · split
          · exact start_mono _ g hg
          · exact hg
  | answered tk a =>
    intro hnev
    unfold State.step
    dsimp only
    cases hfind : s.running.find? (·.token == tk) with
    | none => exact hg
    | some o =>
      dsimp only
      have hmem := List.mem_of_find?_eq_some hfind
      have htok : o.token = tk := by simpa using List.find?_some hfind
      cases hst : o.stage with
      | committing => exact hg
      | request =>
        dsimp only
        have hne : g.token ≠ o.token := by
          intro he
          have : g = o := Model.CounterWorld.eq_of_nodup_map ho.base.nodup hg hmem he
          subst this
          exact hnev ((evBy_iff g _).mpr (Or.inl ⟨hst, a, by rw [he, htok]⟩))
        cases a with
        | answered c =>
          show g ∈ (s.advance o).running
          simp only [State.advance, List.mem_map]
          exact ⟨g, hg, by simp [hne]⟩
        | failed e =>
          have he : e.isDefinite = false := hb
          unfold State.onAnswer
          dsimp only
          rw [if_neg (by simp [he])]
          unfold State.backOff
          dsimp only
          apply start_mono
          rw [(putBackAll_same _ _).1]
          exact hdrop _ hne
  | committed tk res =>
    intro hnev
    unfold State.step
    dsimp only
    cases hfind : s.running.find? (·.token == tk) with
    | none => exact hg
    | some o =>
      dsimp only
      have hmem := List.mem_of_find?_eq_some hfind
      have htok : o.token = tk := by simpa using List.find?_some hfind
      cases hst : o.stage with
      | request => exact hg
      | committing =>
        dsimp only
        have hne : g.token ≠ o.token := by
          intro he
          have : g = o := Model.CounterWorld.eq_of_nodup_map ho.base.nodup hg hmem he
          subst this
          exact hnev ((evBy_iff g _).mpr (Or.inr ⟨hst, res, by rw [he, htok]⟩))
        unfold State.onCommitted
        dsimp only
        split
        · apply start_mono; rw [putBack_running]; exact hdrop _ hne
        · split
          · apply start_mono; rw [putBack_running]; exact hdrop _ hne
          · exact start_mono _ g (hdrop _ hne)
        · apply start_mono; rw [reAskAll_running]; exact hdrop _ hne
        · exact start_mono _ g (hdrop _ hne)

end SyncCore.Counters
