import Proofs.Outbox.Safety
import Proofs.ChatList.Measure

/-!
The outbox's machine and world as the liveness proof reads them (M6b Task 4), as M6a's `Live`:

- `start_live`: `start` starts fresh operations at the request stage, each with its request sent, and leaves no ready
  want with a slot free (`State.sat`); each start trades a want for its request, which weighs no more.
- `step_live`: every step, from a state whose operations have distinct fresh tokens and that is `sat`: each operation
  afterwards is one it did not move on (and the input was not what it waited for, `Op.evBy`) or a fresh one whose
  effect the step made (`Op.evIn`); each timer a slot waits on is old or freshly started; the drain's weight drops for
  every input that is neither a failure nor fed by the host.
- `obLInv_always`: while the core runs (`ObLOn`), its operations have distinct fresh tokens, each waits for something in
  flight (`ObEv`), each slot's timer is in flight, no pending cancel names an operation, and the machine is `sat`.
-/

namespace SyncCore.Outbox

variable {H : Type}

/-! ### Start -/

/-- A want's weight: what its request weighs. -/
def wantW (_ : Entry) : Nat := 5

/-- The wants' summed weight. -/
def State.idle (s : State) : Nat := (s.wanted.map wantW).sum

def State.readyCount (s : State) : Nat := (s.wanted.filter s.ready).length

/-- A free slot leaves no ready want unstarted. -/
def State.sat (s : State) : Prop := s.running.length < limit → s.nextWant = none

/-- The weights of the drain's measure: each piece of work weighs more than what it turns into. -/
def effW : Effect H → Nat
  | .send .. => 5
  | .commit .. => 2
  | .startTimer .. => 3
  | .cancel _ => 1

def inW : Input H → Nat
  | .answered _ (.ok _) => 3
  | .answered _ (.failed _) => 0
  | .committed _ => 1
  | .timerFired _ => 1
  | .added _ _ | .removed _ => 0

/-- A failed request: it backs off or commits, so it may start new work; the drain counts these first. -/
def Input.isFail : Input H → Bool
  | .answered _ (.failed _) => true
  | _ => false

/-- An input the host feeds directly rather than through the inbox. -/
def Input.fed : Input H → Bool
  | .added _ _ | .removed _ => true
  | _ => false

theorem inW_pos (x : Input H) (hf : x.isFail = false) (hd : x.fed = false) : 1 ≤ inW x := by
  cases x with
  | answered t a => cases a <;> simp_all [inW, Input.isFail]
  | _ => simp_all [inW, Input.isFail, Input.fed]

theorem ob_sum_filter_le (l : List Entry) (p : Entry → Bool) : ((l.filter p).map wantW).sum ≤ (l.map wantW).sum := by
  induction l with
  | nil => simp
  | cons x rest ih => simp only [List.filter_cons]; split <;> simp <;> omega

theorem sum_filter_ne {l : List Entry} {w : Entry} (hw : w ∈ l) :
    ((l.filter (· != w)).map wantW).sum + wantW w ≤ (l.map wantW).sum := by
  induction l with
  | nil => simp at hw
  | cons x rest ih =>
    simp only [List.filter_cons, List.map_cons, List.sum_cons]
    rcases List.mem_cons.mp hw with rfl | hr
    · simp only [bne_self_eq_false, Bool.false_eq_true, ite_false]
      have := ob_sum_filter_le rest (· != w)
      omega
    · have := ih hr
      split <;> simp <;> omega

/-- The state after `startOne` started `e`. -/
theorem startOne_shape {s : State} {st : Stepped H} (h : s.startOne = some st) :
    ∃ e, s.running.length < limit ∧ s.wanted.find? s.ready = some e ∧
      st = { state := s.started e, effects := #[.send s.token e] } := by
  unfold State.startOne at h
  split at h
  · rename_i hl
    split at h
    · rename_i e hn
      cases h; exact ⟨e, hl, hn, rfl⟩
    · cases h
  · cases h

/-- A want ready after a start was ready before it. -/
theorem ready_started (s : State) (e x : Entry) (hr : (s.started e).ready x = true) : s.ready x = true := by
  have hbo : (s.started e).backingOff x.slot = s.backingOff x.slot := rfl
  have hbusy : (s.started e).busy x.slot = (s.busy x.slot || e.slot == x.slot) := by
    simp [State.busy, State.started]
  have hfg : s.foreground = true → (s.started e).foreground = true := by
    intro h
    simp only [State.foreground, Bool.or_eq_true, List.any_eq_true] at h ⊢
    rcases h with ⟨v, hv, hb⟩ | ⟨o, ho, hb⟩
    · by_cases hve : v = e
      · subst hve; right; exact ⟨_, List.mem_append_right _ (List.mem_singleton_self _), hb⟩
      · left; exact ⟨v, List.mem_filter.mpr ⟨hv, by simpa using hve⟩, hb⟩
    · right; exact ⟨o, List.mem_append_left _ ho, hb⟩
  unfold State.ready at hr ⊢
  rw [hbo, hbusy] at hr
  cases h1 : s.backingOff x.slot <;> cases h2 : s.busy x.slot <;> cases h3 : x.background <;>
    cases h4 : s.foreground <;> simp_all

/-- What `startAll` does: it starts fresh operations at the request stage, each with its request sent, the timers as
they were, trading wants for requests that weigh no more. -/
structure StartLive (s : State) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  waiting : st.state.waiting = s.waiting
  run : ∀ g ∈ st.state.running, g ∈ s.running ∨ (s.nextToken ≤ g.token.n ∧ g.token.n < st.state.nextToken ∧
    g.stage = .request ∧ ∃ e, Effect.send g.token e ∈ st.effects.toList)
  sends : ∀ e ∈ st.effects.toList, ∃ t x, e = .send t x ∧ s.nextToken ≤ t.n ∧ t.n < st.state.nextToken
  nodup : (s.running.map (·.token)).Nodup → (∀ g ∈ s.running, g.token.n < s.nextToken) →
    (st.state.running.map (·.token)).Nodup
  weight : st.state.idle + (st.effects.toList.map effW).sum ≤ s.idle

theorem StartLive.none (s : State) : StartLive s (Stepped.none s : Stepped H) where
  mono := Nat.le_refl _
  waiting := rfl
  run := fun g hg => Or.inl hg
  sends := by simp [Stepped.none]
  nodup := fun h _ => h
  weight := by simp [Stepped.none]

theorem startOne_live {s : State} {st : Stepped H} (h : s.startOne = some st) :
    StartLive s st ∧ st.state.readyCount < s.readyCount := by
  obtain ⟨w, _, hn, rfl⟩ := startOne_shape h
  have hm := List.mem_of_find?_eq_some hn
  have hr := List.find?_some hn
  refine ⟨{ mono := Nat.le_succ _, waiting := rfl, run := ?_, sends := ?_, nodup := ?_, weight := ?_ }, ?_⟩
  · intro g hg
    simp only [State.started, List.mem_append, List.mem_singleton] at hg
    rcases hg with hg | rfl
    · exact Or.inl hg
    · exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, rfl, w, by simp⟩
  · intro e he; simp at he; subst he; exact ⟨_, _, rfl, Nat.le_refl _, Nat.lt_succ_self _⟩
  · intro hnd hf
    simp only [State.started, List.map_append, List.map_cons, List.map_nil]
    refine List.nodup_append.mpr ⟨hnd, by simp, ?_⟩
    intro a ha b hb hab
    simp only [List.mem_singleton] at hb; subst hb
    obtain ⟨g, hg, rfl⟩ := List.mem_map.mp ha
    have := hf g hg; rw [hab] at this; exact absurd this (Nat.lt_irrefl _)
  · show (s.started w).idle + ([Effect.send s.token w].map effW).sum ≤ s.idle
    simp only [List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
    have := sum_filter_ne hm
    simp only [State.idle, State.started, effW, wantW] at this ⊢; omega
  · show (s.started w).readyCount < s.readyCount
    unfold State.readyCount
    simp only [State.started, List.filter_filter]
    refine Model.filter_length_lt _ _ _ ?_ hm ?_ ?_
    · intro x _ hx
      simp only [Bool.and_eq_true] at hx
      exact ready_started s w x hx.1
    · exact hr
    · simp [State.ready, State.busy]

theorem StartLive.trans {s : State} {x y : Stepped H} (hx : StartLive s x) (hy : StartLive x.state y) :
    StartLive s { state := y.state, effects := x.effects ++ y.effects } where
  mono := Nat.le_trans hx.mono hy.mono
  waiting := hy.waiting.trans hx.waiting
  run := by
    intro g hg
    rcases hy.run g hg with hg | ⟨h1, h2, h3, e, hs⟩
    · rcases hx.run g hg with hg | ⟨h1, h2, h3, e, hs⟩
      · exact Or.inl hg
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono, h3, e, by simp [hs]⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, h3, e, by simp [hs]⟩
  sends := by
    intro e he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · obtain ⟨t, k, rfl, h1, h2⟩ := hx.sends e he; exact ⟨t, k, rfl, h1, Nat.lt_of_lt_of_le h2 hy.mono⟩
    · obtain ⟨t, k, rfl, h1, h2⟩ := hy.sends e he; exact ⟨t, k, rfl, Nat.le_trans hx.mono h1, h2⟩
  nodup := by
    intro hnd hf
    refine hy.nodup (hx.nodup hnd hf) ?_
    intro g hg
    rcases hx.run g hg with hg | ⟨_, h2, _⟩
    · exact Nat.lt_of_lt_of_le (hf g hg) hx.mono
    · exact h2
  weight := by
    have := hx.weight; have := hy.weight
    simp only [Array.toList_append, List.map_append, List.sum_append]; omega

theorem startAll_live : ∀ (n : Nat) (s : State), StartLive s (s.startAll n : Stepped H) ∧
    (s.readyCount ≤ n → (s.startAll n : Stepped H).state.sat)
  | 0, s => by
    refine ⟨StartLive.none s, fun h => ?_⟩
    intro _
    show s.nextWant = none
    unfold State.readyCount at h
    have h0 : s.wanted.filter s.ready = [] := List.eq_nil_of_length_eq_zero (Nat.le_zero.mp h)
    unfold State.nextWant
    exact List.find?_eq_none.mpr fun x hx hr => by
      have : x ∈ s.wanted.filter s.ready := List.mem_filter.mpr ⟨hx, hr⟩
      rw [h0] at this; cases this
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st hst
      obtain ⟨l1, hlt⟩ := startOne_live hst
      obtain ⟨l2, hs2⟩ := startAll_live n st.state
      exact ⟨l1.trans l2, fun h => hs2 (by omega)⟩
    · rename_i hno
      refine ⟨StartLive.none s, fun _ hl => ?_⟩
      show s.nextWant = none
      cases hn : s.nextWant with
      | none => rfl
      | some w =>
        exfalso
        unfold State.startOne at hno
        rw [hn] at hno
        split at hno
        · cases hno
        · contradiction

theorem readyCount_le (s : State) : s.readyCount ≤ s.wanted.length := List.length_filter_le _ _

theorem start_live (s : State) : StartLive s (s.start : Stepped H) ∧ (s.start : Stepped H).state.sat :=
  ⟨(startAll_live _ s).1, (startAll_live _ s).2 (readyCount_le s)⟩

/-! ### A step -/

/-- Input `x` is what operation `g` waits for at its stage. -/
def Op.evBy (g : Op) (x : Input H) : Prop :=
  match g.stage with
  | .request => ∃ a, x = .answered g.token a
  | .committing => x = .committed g.token

/-- The effect operation `g`'s stage made is among `es`. -/
def Op.evIn (g : Op) (es : List (Effect H)) : Prop :=
  match g.stage with
  | .request => ∃ e, Effect.send g.token e ∈ es
  | .committing => ∃ r p, Effect.commit g.token r p ∈ es

def Effect.tok : Effect H → Token
  | .send t _ | .commit t _ _ | .startTimer t _ | .cancel t => t

/-- What a step does to the operations and timers, before any start. -/
structure StepPre (s : State) (x : Input H) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  run : ∀ g ∈ st.state.running, (g ∈ s.running ∧ ¬ g.evBy x) ∨
    (s.nextToken ≤ g.token.n ∧ g.token.n < st.state.nextToken ∧ g.evIn st.effects.toList)
  wait : ∀ y ∈ st.state.waiting, ∀ t, y.timer = some t → (y ∈ s.waiting ∧ x ≠ .timerFired t) ∨
    ∃ ms, Effect.startTimer t ms ∈ st.effects.toList
  toks : ∀ e ∈ st.effects.toList, e.tok.n < st.state.nextToken
  cancels : ∀ t, Effect.cancel t ∈ st.effects.toList → ∀ g ∈ st.state.running, g.token ≠ t
  nodup : (st.state.running.map (·.token)).Nodup
  fresh : ∀ g ∈ st.state.running, g.token.n < st.state.nextToken
  weight : x.isFail = false → x.fed = false → st.state.idle + (st.effects.toList.map effW).sum < s.idle + inW x

/-- A step: its rows before a start, and no ready want left with a slot free. -/
def StepLive (s : State) (x : Input H) (st : Stepped H) : Prop := StepPre s x st ∧ st.state.sat

theorem StepPre.thenStart {s : State} {x : Input H} {st : Stepped H} (hp : StepPre s x st) :
    StepLive s x (st.andThen State.start) := by
  obtain ⟨L, hsat⟩ := start_live (H := H) st.state
  refine ⟨{ mono := Nat.le_trans hp.mono L.mono, run := ?_, wait := ?_, toks := ?_, cancels := ?_, nodup := ?_,
            fresh := ?_, weight := ?_ }, hsat⟩
  · intro g hg
    rcases L.run g hg with hg | ⟨h1, h2, h3, e, hs⟩
    · rcases hp.run g hg with hg | ⟨h1, h2, he⟩
      · exact Or.inl hg
      · refine Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 L.mono, ?_⟩
        simp only [Stepped.andThen, Array.toList_append]
        unfold Op.evIn at he ⊢
        split at he
        · obtain ⟨e, he⟩ := he; exact ⟨e, List.mem_append_left _ he⟩
        · obtain ⟨r, p, he⟩ := he; exact ⟨r, p, List.mem_append_left _ he⟩
    · refine Or.inr ⟨Nat.le_trans hp.mono h1, h2, ?_⟩
      unfold Op.evIn; rw [h3]
      exact ⟨e, by simp only [Stepped.andThen, Array.toList_append]; exact List.mem_append_right _ hs⟩
  · intro y hy t ht
    have hy' : y ∈ st.state.waiting := by
      have := L.waiting; simp only [Stepped.andThen] at hy; rw [this] at hy; exact hy
    rcases hp.wait y hy' t ht with h | ⟨ms, hm⟩
    · exact Or.inl h
    · exact Or.inr ⟨ms, by simp only [Stepped.andThen, Array.toList_append]; exact List.mem_append_left _ hm⟩
  · intro e he
    simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · exact Nat.lt_of_lt_of_le (hp.toks e he) L.mono
    · obtain ⟨t, k, rfl, _, h2⟩ := L.sends e he; exact h2
  · intro t ht g hg
    simp only [Stepped.andThen, Array.toList_append, List.mem_append] at ht
    rcases ht with ht | ht
    · rcases L.run g hg with hg | ⟨h1, _, _⟩
      · exact hp.cancels t ht g hg
      · intro heq; have := hp.toks _ ht; simp only [Effect.tok] at this; rw [heq] at h1; omega
    · obtain ⟨_, _, he, _⟩ := L.sends _ ht; cases he
  · exact L.nodup hp.nodup hp.fresh
  · intro g hg
    rcases L.run g hg with hg | ⟨_, h2, _⟩
    · exact Nat.lt_of_lt_of_le (hp.fresh g hg) L.mono
    · exact h2
  · intro hf hd
    have := hp.weight hf hd
    have hw := L.weight
    simp only [Stepped.andThen, Array.toList_append, List.map_append, List.sum_append]
    omega

/-! ### The rows' helpers -/

theorem find_tok_some {l : List Op} {t : Token} {f : Op} (h : l.find? (·.token == t) = some f) :
    f ∈ l ∧ f.token = t :=
  ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem find_tok_none {l : List Op} {t : Token} (h : l.find? (·.token == t) = none) :
    ∀ g ∈ l, g.token ≠ t := fun g hg he => by
  have := List.find?_eq_none.mp h g hg; simp [he] at this

theorem nodup_map_tok {l : List Op} (hn : (l.map (·.token)).Nodup) (φ : Op → Op)
    (hφ : ∀ a ∈ l, ∀ b ∈ l, (φ a).token = (φ b).token → a.token = b.token) : ((l.map φ).map (·.token)).Nodup := by
  induction l with
  | nil => simp
  | cons x rest ih =>
    simp only [List.map_cons, List.nodup_cons] at hn ⊢
    refine ⟨fun hm => ?_, ih hn.2 (fun a ha b hb => hφ a (List.mem_cons_of_mem _ ha) b (List.mem_cons_of_mem _ hb))⟩
    simp only [List.map_map, List.mem_map, Function.comp] at hm
    obtain ⟨y, hy, he⟩ := hm
    exact hn.1 (List.mem_map.mpr ⟨y, hy, hφ y (List.mem_cons_of_mem _ hy) x List.mem_cons_self he⟩)

/-- The operations after `advance`: the advanced one under the fresh token, the others as they were. -/
theorem mem_advance {s : State} {f g : Op} (hg : g ∈ (s.advance f).running) :
    ∃ g0 ∈ s.running, (g0.token ≠ f.token ∧ g = g0) ∨
      (g0.token = f.token ∧ g = { g0 with token := s.token, stage := .committing }) := by
  simp only [State.advance, List.mem_map] at hg
  obtain ⟨g0, hg0, rfl⟩ := hg
  refine ⟨g0, hg0, ?_⟩
  by_cases ht : g0.token = f.token
  · right; simp [ht]
  · left; simp [ht]

theorem advance_nodup {s : State} {f : Op} (hn : (s.running.map (·.token)).Nodup)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) : ((s.advance f).running.map (·.token)).Nodup := by
  refine nodup_map_tok hn _ (fun a ha b hb he => ?_)
  by_cases hat : a.token = f.token <;> by_cases hbt : b.token = f.token <;> simp [hat, hbt] at he
  · rw [hat, hbt]
  · have := hf b hb; rw [← he] at this; simp [State.token] at this
  · have := hf a ha; rw [he] at this; simp [State.token] at this
  · exact he

theorem advance_fresh {s : State} {f : Op} (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) :
    ∀ g ∈ (s.advance f).running, g.token.n < (s.advance f).nextToken := by
  intro g hg
  obtain ⟨g0, hg0, (⟨_, hgeq⟩ | ⟨_, hgeq⟩)⟩ := mem_advance hg <;> subst hgeq
  · exact Nat.lt_of_lt_of_le (hf _ hg0) (Nat.le_succ _)
  · exact Nat.lt_succ_self _

theorem advance_entries (s : State) (f : Op) : (s.advance f).running.map (·.entry) = s.running.map (·.entry) := by
  simp only [State.advance, List.map_map]
  congr 1; funext g; simp only [Function.comp]; split <;> rfl

theorem sat_advance {s : State} (hs : s.sat) (f : Op) : (s.advance f).sat := by
  intro hl
  have hmap : ∀ (p : Entry → Bool), (s.advance f).running.any (fun g => p g.entry) = s.running.any (fun g => p g.entry) := by
    intro p; simp only [State.advance, List.any_map]; congr 1; funext g; simp only [Function.comp]; split <;> rfl
  have hr : (s.advance f).ready = s.ready := by
    funext w
    have hb : (s.advance f).busy w.slot = s.busy w.slot := hmap (fun e => e.slot == w.slot)
    have hfg : (s.advance f).foreground = s.foreground := by
      unfold State.foreground; rw [hmap (fun e => !e.background)]; rfl
    simp only [State.ready, hb, hfg]; rfl
  have := hs (by simpa [State.advance] using hl)
  unfold State.nextWant at this ⊢
  rw [hr]; exact this

theorem drop_nodup {s : State} (t : Token) (hn : (s.running.map (·.token)).Nodup) :
    ((s.drop t).running.map (·.token)).Nodup := hn.sublist (List.filter_sublist.map _)

/-- Nothing processed: the operations as they were. -/
theorem StepLive.noop {s s0 : State} {x : Input H} (hr : s0.running = s.running)
    (hn : s0.nextToken = s.nextToken) (hnd : (s.running.map (·.token)).Nodup)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) (hev : ∀ g ∈ s.running, ¬ g.evBy x)
    (hw : ∀ y ∈ s0.waiting, y ∈ s.waiting ∧ ∀ t, y.timer = some t → x ≠ .timerFired t) (hsat : s0.sat)
    (hidle : s0.idle ≤ s.idle) : StepLive s x (Stepped.none s0) := by
  refine ⟨{ mono := by simp [Stepped.none, hn], run := ?_, wait := ?_, toks := by simp [Stepped.none],
            cancels := by simp [Stepped.none], nodup := by simp only [Stepped.none, hr]; exact hnd,
            fresh := by simp only [Stepped.none, hr, hn]; exact hf, weight := ?_ }, hsat⟩
  · intro g hg; simp only [Stepped.none, hr] at hg; exact Or.inl ⟨hg, hev g hg⟩
  · intro y hy t ht; exact Or.inl ⟨(hw y hy).1, (hw y hy).2 t ht⟩
  · intro hfl hfd; have := inW_pos x hfl hfd; simp only [Stepped.none]; simp; omega

/-- A commit made by advancing operation `f` (the one input `x` names), with the one effect `e`. -/
theorem StepLive.advance {s : State} {x : Input H} {f : Op} (e : Effect H)
    (hnd : (s.running.map (·.token)).Nodup) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) (hs : s.sat)
    (hfm : f ∈ s.running) (hev : ∀ g ∈ s.running, g.token ≠ f.token → ¬ g.evBy x)
    (hx : ∀ t, x ≠ .timerFired t) (he : e.tok = s.token) (hc : ∀ t, e ≠ .cancel t)
    (hin : ({ f with token := s.token, stage := .committing } : Op).evIn [e])
    (hw : x.isFail = false → x.fed = false → effW e < inW x) :
    StepLive s x { state := s.advance f, effects := #[e] } := by
  refine ⟨{ mono := Nat.le_succ _, run := ?_, wait := ?_, toks := ?_, cancels := ?_,
            nodup := advance_nodup hnd hf, fresh := advance_fresh hf, weight := ?_ },
          sat_advance hs f⟩
  · intro g hg
    obtain ⟨g0, hg0, (⟨hne, hgeq⟩ | ⟨heq, hgeq⟩)⟩ := mem_advance hg <;> subst hgeq
    · exact Or.inl ⟨hg0, hev _ hg0 hne⟩
    · have : g0 = f := eq_of_tok hnd hg0 hfm heq
      subst this
      exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, by simpa using hin⟩
  · intro y hy t _
    exact Or.inl ⟨hy, hx t⟩
  · intro e' he'; simp at he'; subst he'; rw [he]; exact Nat.lt_succ_self _
  · intro t ht; simp at ht; exact absurd ht.symm (hc t)
  · intro hfl hfd
    have := hw hfl hfd
    have hidle : (s.advance f).idle = s.idle := rfl
    rw [hidle]; simp; omega

theorem StepLive.congr {s : State} {x : Input H} {st st' : Stepped H} (h : StepLive s x st)
    (hs : st'.state = st.state) (he : st'.effects.toList = st.effects.toList) : StepLive s x st' := by
  obtain ⟨⟨h1, h2, h3, h4, h5, h6, h7, h8⟩, h9⟩ := h
  refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_⟩ <;> rw [hs] <;> (try rw [he]) <;> assumption

theorem evBy_none {g : Op} {x : Input H} (hx : x.fed = true ∨ ∃ t, x = .timerFired t) : ¬ g.evBy x := by
  unfold Op.evBy
  rcases hx with hx | ⟨_, rfl⟩
  · cases x <;> simp [Input.fed] at hx <;> split <;> simp
  · split <;> simp

/-- A step whose state change keeps the old operations (dropping some) before a start. -/
theorem StepLive.start {s s1 : State} {x : Input H} (hnd : (s.running.map (·.token)).Nodup)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) (hr : ∀ g ∈ s1.running, g ∈ s.running ∧ ¬ g.evBy x)
    (hn : s1.nextToken = s.nextToken) (hsub : (s1.running.map (·.token)).Sublist (s.running.map (·.token)))
    (hw : ∀ y ∈ s1.waiting, ∀ t, y.timer = some t → y ∈ s.waiting ∧ x ≠ .timerFired t)
    (hidle : x.isFail = false → x.fed = false → s1.idle < s.idle + inW x) : StepLive s x s1.start := by
  have pre : StepPre s x (Stepped.none s1) :=
    { mono := by simp [Stepped.none, hn], run := fun g hg => Or.inl (hr g hg),
      wait := fun y hy t ht => Or.inl (hw y hy t ht), toks := by simp [Stepped.none],
      cancels := by simp [Stepped.none], nodup := hnd.sublist hsub,
      fresh := fun g hg => by simp only [Stepped.none, hn]; exact hf g (hr g hg).1,
      weight := fun hfl hfd => by
        have := hidle hfl hfd; simp only [Stepped.none]; simp; omega }
  exact pre.thenStart.congr rfl (by simp [Stepped.andThen, Stepped.none])

theorem idle_le_lt {s s1 : State} {x : Input H} (h : s1.idle ≤ s.idle) :
    x.isFail = false → x.fed = false → s1.idle < s.idle + inW x := fun hf hd => by
  have := inW_pos x hf hd; omega

theorem insertWant_idle (front : Bool) (l : List Entry) (w : Entry) :
    ((insertWant front l w).map wantW).sum ≤ (l.map wantW).sum + wantW w := by
  unfold insertWant
  split
  · simp only [List.map_map]
    have : ((l.map (wantW ∘ fun v => if v.queue == w.queue then v.merge w else v))) = l.map wantW := by
      congr 1
    rw [this]; omega
  · split <;> simp <;> omega

theorem backOff_live {s : State} {x : Input H} {f : Op} (n : Nat) (hnd : (s.running.map (·.token)).Nodup)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) (hev : ∀ g ∈ s.running, g.token ≠ f.token → ¬ g.evBy x)
    (hx : ∀ t, x ≠ .timerFired t) (hfail : x.isFail = true) : StepLive s x (s.backOff f n) := by
  unfold State.backOff
  refine StepPre.thenStart
    { mono := Nat.le_succ _, run := ?_, wait := ?_, toks := ?_, cancels := by simp, nodup := ?_, fresh := ?_,
      weight := fun h => by rw [hfail] at h; cases h }
  · intro g hg
    have hg' := List.mem_filter.mp hg
    exact Or.inl ⟨hg'.1, hev g hg'.1 (by simpa using hg'.2)⟩
  · intro y hy t ht
    simp only [List.mem_cons, List.mem_filter] at hy
    rcases hy with rfl | ⟨hy, _⟩
    · right; simp only [Option.some.injEq] at ht; subst ht; exact ⟨Account.retryDelay n, by simp [State.drop, State.token]⟩
    · exact Or.inl ⟨hy, hx t⟩
  · intro e he; simp at he; subst he; simp [Effect.tok, State.drop, State.token]
  · exact drop_nodup _ hnd
  · intro g hg; exact Nat.lt_of_lt_of_le (hf g (List.mem_filter.mp hg).1) (Nat.le_succ _)

/-- A fed input's queueing, after an optional cancel `es0` of a token no kept operation holds. -/
theorem enqueue_pre {s s0 : State} {x : Input H} (hx : x.fed = true) (es0 : Array (Effect H))
    (hnd : (s.running.map (·.token)).Nodup) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken)
    (hrun : s0.running.Sublist s.running) (hn : s0.nextToken = s.nextToken) (hw : ∀ y ∈ s0.waiting, y ∈ s.waiting)
    (hes : ∀ e ∈ es0.toList, ∃ t, e = .cancel t ∧ t.n < s.nextToken ∧ ∀ g ∈ s0.running, g.token ≠ t) (e : Entry) :
    StepPre s x (({ state := s0, effects := es0 } : Stepped H).andThen (·.enqueue e)) := by
  have hnx : ∀ t, x ≠ .timerFired t := fun t h => by subst h; simp [Input.fed] at hx
  have hev : ∀ g : Op, ¬ g.evBy x := fun g => evBy_none (Or.inl hx)
  have hesTok : ∀ e ∈ es0.toList, e.tok.n < s.nextToken := fun e he => by
    obtain ⟨t, rfl, ht, _⟩ := hes e he; exact ht
  show StepPre s x { state := (s0.enqueue e).state, effects := es0 ++ (s0.enqueue e).effects }
  dsimp only [State.enqueue]
  split
  · refine { mono := by simp [hn], run := ?_, wait := ?_, toks := ?_, cancels := ?_, nodup := ?_, fresh := ?_,
             weight := fun _ h => by rw [hx] at h; cases h }
    · intro g hg; exact Or.inl ⟨hrun.subset hg, hev g⟩
    · intro y hy t ht
      simp only [List.mem_cons, List.mem_filter] at hy
      rcases hy with rfl | ⟨hy, _⟩
      · right; simp only [Option.some.injEq] at ht; subst ht
        exact ⟨e.rule.delay, by simp [State.token]⟩
      · exact Or.inl ⟨hw y hy, hnx t⟩
    · intro e' he'
      simp only [Array.toList_append, List.mem_append] at he'
      rcases he' with he' | he'
      · have := hesTok e' he'; simp only; omega
      · simp at he'; subst he'; simp [Effect.tok, State.token, hn]
    · intro t ht g hg
      simp only [Array.toList_append, List.mem_append] at ht
      rcases ht with ht | ht
      · obtain ⟨t', he', _, hne⟩ := hes _ ht
        cases he'; exact hne g hg
      · simp at ht
    · exact hnd.sublist (hrun.map _)
    · intro g hg; have := hf g (hrun.subset hg); simp only; omega
  · refine { mono := by simp [Stepped.none, hn], run := ?_, wait := ?_, toks := ?_, cancels := ?_, nodup := ?_,
             fresh := ?_, weight := fun _ h => by rw [hx] at h; cases h }
    · intro g hg; exact Or.inl ⟨hrun.subset hg, hev g⟩
    · intro y hy t _; exact Or.inl ⟨hw y hy, hnx t⟩
    · intro e' he'
      simp only [Stepped.none, Array.toList_append, List.mem_append] at he'
      rcases he' with he' | he'
      · have := hesTok e' he'; simp only [Stepped.none]; omega
      · simp at he'
    · intro t ht g hg
      simp only [Stepped.none, Array.toList_append, List.mem_append] at ht
      rcases ht with ht | ht
      · obtain ⟨t', he', _, hne⟩ := hes _ ht
        cases he'; exact hne g hg
      · simp at ht
    · exact hnd.sublist (hrun.map _)
    · intro g hg; have := hf g (hrun.subset hg); simp only [Stepped.none]; omega

theorem StepPre.congr {s : State} {x : Input H} {st st' : Stepped H} (h : StepPre s x st)
    (hs : st'.state = st.state) (he : st'.effects.toList = st.effects.toList) : StepPre s x st' := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := h
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hs] <;> (try rw [he]) <;> assumption

/-- The operations kept as they were, no effect. -/
theorem StepPre.keep {s s1 : State} {x : Input H} (hnd : (s.running.map (·.token)).Nodup)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) (hr : s1.running = s.running) (hn : s1.nextToken = s.nextToken)
    (hev : ∀ g ∈ s.running, ¬ g.evBy x)
    (hw : ∀ y ∈ s1.waiting, ∀ t, y.timer = some t → y ∈ s.waiting ∧ x ≠ .timerFired t)
    (hidle : x.isFail = false → x.fed = false → s1.idle < s.idle + inW x) : StepPre s x (Stepped.none s1) where
  mono := by simp [Stepped.none, hn]
  run := fun g hg => by simp only [Stepped.none, hr] at hg; exact Or.inl ⟨hg, hev g hg⟩
  wait := fun y hy t ht => Or.inl (hw y hy t ht)
  toks := by simp [Stepped.none]
  cancels := by simp [Stepped.none]
  nodup := by simp only [Stepped.none, hr]; exact hnd
  fresh := by simp only [Stepped.none, hr, hn]; exact hf
  weight := fun hfl hfd => by have := hidle hfl hfd; simp only [Stepped.none]; simp; omega

theorem idle_filter (s : State) (p : Entry → Bool) (s1 : State) (hw : s1.wanted = s.wanted.filter p) :
    s1.idle ≤ s.idle := by
  unfold State.idle; rw [hw]; exact ob_sum_filter_le _ _

/-- Every step's rows, from a state whose operations have distinct fresh tokens and no ready want left with a slot
free. -/
theorem step_live (s : State) (hnd : (s.running.map (·.token)).Nodup) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken)
    (hs : s.sat) (x : Input H) : StepLive s x (s.step x) := by
  cases x with
  | added e pull =>
    have hx : (Input.added e pull : Input H).fed = true := rfl
    simp only [State.step, State.onAdded]
    split
    · exact StepLive.noop rfl rfl hnd hf (fun g _ => evBy_none (Or.inl hx))
        (fun y hy => ⟨hy, fun t _ h => by cases h⟩) hs (Nat.le_refl _)
    · refine StepPre.thenStart ?_
      split
      · rename_i o hsup
        have ho := List.mem_of_find?_eq_some hsup
        refine enqueue_pre (s0 := s.drop o.token) hx _ hnd hf List.filter_sublist rfl (fun y hy => hy) ?_ _
        intro e' he'
        simp at he'; subst he'
        exact ⟨_, rfl, hf o ho, fun g hg => by simpa using (List.mem_filter.mp hg).2⟩
      · exact (enqueue_pre (s0 := s) hx #[] hnd hf (List.Sublist.refl _) rfl (fun y hy => hy) (by simp) e).congr
          rfl (by simp [Stepped.andThen])
  | removed k =>
    have hx : (Input.removed k : Input H).fed = true := rfl
    have hev : ∀ g : Op, ¬ g.evBy (.removed k : Input H) := fun g => evBy_none (Or.inl hx)
    have hw0 : ∀ y ∈ s.waiting.filter (·.slot != k), ∀ t, y.timer = some t →
        y ∈ s.waiting ∧ (Input.removed k : Input H) ≠ .timerFired t := fun y hy _ _ => ⟨(List.mem_filter.mp hy).1, by
          intro h; cases h⟩
    simp only [State.step, State.onRemoved]
    refine StepPre.thenStart ?_
    split
    · rename_i o hfind
      have hom : o ∈ s.running := List.mem_of_find?_eq_some hfind
      split
      · exact StepPre.keep hnd hf rfl rfl (fun g _ => hev g) hw0 (fun _ h => by rw [hx] at h; cases h)
      · exact { mono := Nat.le_refl _, run := fun g hg => Or.inl ⟨(List.mem_filter.mp hg).1, hev g⟩,
                wait := fun y hy t ht => Or.inl (hw0 y hy t ht),
                toks := by intro e he; simp at he; subst he; exact hf o hom,
                cancels := by intro t ht g hg; simp at ht; subst ht; simpa using (List.mem_filter.mp hg).2,
                nodup := drop_nodup _ hnd, fresh := fun g hg => hf g (List.mem_filter.mp hg).1,
                weight := fun _ h => by rw [hx] at h; cases h }
    · exact StepPre.keep hnd hf rfl rfl (fun g _ => hev g) hw0 (fun _ h => by rw [hx] at h; cases h)
  | answered t a =>
    simp only [State.step]
    split
    · rename_i o hfind
      obtain ⟨hom, hot⟩ := find_tok_some hfind
      have hev : ∀ g ∈ s.running, g.token ≠ o.token → ¬ g.evBy (.answered t a) := by
        intro g _ hne hb; unfold Op.evBy at hb
        split at hb <;> simp at hb
        obtain ⟨rfl, _⟩ := hb; exact hne hot.symm
      split
      · unfold State.onAnswer State.commit
        split
        · exact StepLive.advance _ hnd hf hs hom hev (fun _ h => by cases h) rfl (fun _ h => by cases h)
            ⟨_, _, List.mem_singleton_self _⟩ (fun _ _ => by simp [effW, inW])
        · split
          · exact StepLive.advance _ hnd hf hs hom hev (fun _ h => by cases h) rfl (fun _ h => by cases h)
              ⟨_, _, List.mem_singleton_self _⟩ (fun h => by simp [Input.isFail] at h)
          · exact backOff_live _ hnd hf hev (fun _ h => by cases h) rfl
      · rename_i hst
        refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
          (Nat.le_refl _)
        by_cases ht : g.token = o.token
        · have := eq_of_tok hnd hg hom ht; subst this
          unfold Op.evBy at hb; rw [hst] at hb; simp at hb
        · exact hev g hg ht hb
    · rename_i hnone
      refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
        (Nat.le_refl _)
      unfold Op.evBy at hb; split at hb <;> simp at hb
      obtain ⟨rfl, _⟩ := hb; exact find_tok_none hnone g hg rfl
  | committed t =>
    simp only [State.step]
    split
    · rename_i o hfind
      obtain ⟨hom, hot⟩ := find_tok_some hfind
      have hev : ∀ g ∈ s.running, g.token ≠ o.token → ¬ g.evBy (.committed t : Input H) := by
        intro g _ hne hb; unfold Op.evBy at hb
        split at hb <;> simp at hb
        subst hb; exact hne hot.symm
      split
      · unfold State.onCommitted
        refine StepLive.start hnd hf (fun g hg => ?_) rfl (List.filter_sublist.map _) ?_ (idle_le_lt (Nat.le_refl _))
        · have hg' := List.mem_filter.mp hg
          exact ⟨hg'.1, hev g hg'.1 (by simpa using hg'.2)⟩
        · intro y hy t _; exact ⟨(List.mem_filter.mp hy).1, fun h => by cases h⟩
      · rename_i hst
        refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
          (Nat.le_refl _)
        by_cases ht : g.token = o.token
        · have := eq_of_tok hnd hg hom ht; subst this
          unfold Op.evBy at hb; rw [hst] at hb; simp at hb
        · exact hev g hg ht hb
    · rename_i hnone
      refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
        (Nat.le_refl _)
      unfold Op.evBy at hb; split at hb <;> simp at hb
      subst hb; exact find_tok_none hnone g hg rfl
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    have hev : ∀ g : Op, ¬ g.evBy (.timerFired t : Input H) := fun g => evBy_none (Or.inr ⟨t, rfl⟩)
    split
    · refine StepLive.start hnd hf (fun g hg => ⟨hg, hev g⟩) rfl (List.Sublist.refl _) ?_ (idle_le_lt (Nat.le_refl _))
      intro y hy t' ht'
      simp only [List.mem_map] at hy
      obtain ⟨y0, hy0, rfl⟩ := hy
      split at ht'
      · simp at ht'
      · rename_i hne
        refine ⟨?_, fun h => ?_⟩
        · split
          · contradiction
          · exact hy0
        · cases h; exact hne (by simp [ht'])
    · rename_i hno
      refine StepLive.noop rfl rfl hnd hf (fun g _ => hev g) (fun y hy => ⟨hy, fun t' ht' h => ?_⟩) hs (Nat.le_refl _)
      cases h
      exact hno (List.any_eq_true.mpr ⟨y, hy, by simp [ht']⟩)

end SyncCore.Outbox

namespace Model

open SyncCore SyncCore.Outbox

/-! ### The world's evidence -/

/-- A request out for operation `g`'s stage. -/
def ObReqEv (w : OutboxWorld) (g : Op) : Prop :=
  match g.stage with
  | .request => ∃ p, (g.token, p) ∈ w.requests
  | .committing => False

/-- Something in flight that operation `g` waits for: its stage's effect, its request, or its input. -/
def ObEv (w : OutboxWorld) (g : Op) : Prop :=
  g.evIn w.effects ∨ ObReqEv w g ∨ ∃ y ∈ w.inbox, g.evBy y

/-- A slot's timer in flight. -/
def ObWaitEv (w : OutboxWorld) (t : Token) : Prop :=
  (∃ ms, Effect.startTimer t ms ∈ w.effects) ∨ t ∈ w.timers ∨ Input.timerFired t ∈ w.inbox

/-- While the core runs: its operations have distinct fresh tokens, each waits for something in flight, each slot's
timer is in flight, no pending cancel names an operation, and no ready want is left with a slot free. -/
structure ObLOn (w : OutboxWorld) (s : State) : Prop where
  nodup : (s.running.map (·.token)).Nodup
  fresh : ∀ g ∈ s.running, g.token.n < s.nextToken
  sat : s.sat
  ev : ∀ g ∈ s.running, ObEv w g
  evWait : ∀ y ∈ s.waiting, ∀ t, y.timer = some t → ObWaitEv w t
  cancelNot : ∀ t, Effect.cancel t ∈ w.effects → ∀ g ∈ s.running, g.token ≠ t
  cancelFresh : ∀ t, Effect.cancel t ∈ w.effects → t.n < s.nextToken

structure ObLInv (w : OutboxWorld) : Prop where
  on : ∀ s, w.core = some s → ObLOn w s

theorem ObLOn.mono {w w' : OutboxWorld} {s : State} (m : ObLOn w s) (hev : ∀ g ∈ s.running, ObEv w g → ObEv w' g)
    (hwait : ∀ t, ObWaitEv w t → ObWaitEv w' t)
    (hcan : ∀ t, Effect.cancel t ∈ w'.effects → Effect.cancel t ∈ w.effects) : ObLOn w' s where
  nodup := m.nodup
  fresh := m.fresh
  sat := m.sat
  ev := fun g hg => hev g hg (m.ev g hg)
  evWait := fun y hy t ht => hwait t (m.evWait y hy t ht)
  cancelNot := fun t ht => m.cancelNot t (hcan t ht)
  cancelFresh := fun t ht => m.cancelFresh t (hcan t ht)

theorem ObLOn.congr {w w' : OutboxWorld} {s : State} (m : ObLOn w s) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hi : w'.inbox = w.inbox) (ht : w'.timers = w.timers) : ObLOn w' s :=
  m.mono (fun g _ h => by unfold ObEv ObReqEv at *; rw [he, hr, hi]; exact h)
    (fun t h => by unfold ObWaitEv at *; rw [he, hi, ht]; exact h) (fun t h => he ▸ h)

/-- The machine takes input `x`: its effects join, `x` leaves the inbox (if it came from there). -/
theorem ObLOn.feed {w wb : OutboxWorld} {s : State} (m : ObLOn w s) (x : Input Token)
    (he : wb.effects = w.effects) (hr : wb.requests = w.requests)
    (ht : wb.timers = w.timers) (hin : ∀ y ∈ w.inbox, y ∈ wb.inbox ∨ y = x) :
    ObLOn { wb with core := some (s.step x).state, effects := wb.effects ++ (s.step x).effects.toList }
      (s.step x).state := by
  obtain ⟨P, hsat⟩ := step_live s m.nodup m.fresh m.sat x
  generalize s.step x = st at P hsat ⊢
  refine { nodup := P.nodup, fresh := P.fresh, sat := hsat, ev := ?_, evWait := ?_, cancelNot := ?_,
           cancelFresh := ?_ }
  · intro g hg
    rcases P.run g hg with ⟨hg, hnot⟩ | ⟨_, _, hin'⟩
    · rcases m.ev g hg with h | h | ⟨y, hy, hb⟩
      · left; unfold Op.evIn at h ⊢; rw [he]
        split at h
        · obtain ⟨k, hz⟩ := h; exact ⟨k, List.mem_append_left _ hz⟩
        · obtain ⟨r, p, hz⟩ := h; exact ⟨r, p, List.mem_append_left _ hz⟩
      · right; left; unfold ObReqEv at h ⊢; rw [hr]; exact h
      · right; right
        rcases hin y hy with hy | rfl
        · exact ⟨y, hy, hb⟩
        · exact absurd hb hnot
    · left; unfold Op.evIn at hin' ⊢
      split at hin'
      · obtain ⟨k, hz⟩ := hin'; exact ⟨k, List.mem_append_right _ hz⟩
      · obtain ⟨r, p, hz⟩ := hin'; exact ⟨r, p, List.mem_append_right _ hz⟩
  · intro y hy t hyt
    rcases P.wait y hy t hyt with ⟨hy, hne⟩ | ⟨ms, hm⟩
    · rcases m.evWait y hy t hyt with ⟨ms, hm⟩ | h | h
      · exact Or.inl ⟨ms, by rw [he]; exact List.mem_append_left _ hm⟩
      · exact Or.inr (Or.inl (by rw [ht]; exact h))
      · rcases hin _ h with h | h
        · exact Or.inr (Or.inr h)
        · exact absurd h.symm hne
    · exact Or.inl ⟨ms, List.mem_append_right _ hm⟩
  · intro t htc g hg
    simp only [List.mem_append] at htc
    rcases htc with htc | htc
    · rw [he] at htc
      rcases P.run g hg with ⟨hg, _⟩ | ⟨h1, _, _⟩
      · exact m.cancelNot t htc g hg
      · intro heq; have := m.cancelFresh t htc; rw [heq] at h1; omega
    · exact P.cancels t htc g hg
  · intro t htc
    simp only [List.mem_append] at htc
    rcases htc with htc | htc
    · rw [he] at htc; exact Nat.lt_of_lt_of_le (m.cancelFresh t htc) P.mono
    · exact P.toks _ htc

theorem ob_evIn_erase {g : Op} {l : List (Effect Token)} {i : Nat} {e : Effect Token} (h : g.evIn l)
    (he : l[i]? = some e) : g.evIn (l.eraseIdx i) ∨ g.evIn [e] := by
  unfold Op.evIn at h ⊢
  split at h
  · obtain ⟨k, hz⟩ := h
    rcases mem_eraseIdx_or hz he with hz | hz
    · exact Or.inl ⟨k, hz⟩
    · exact Or.inr ⟨k, by rw [hz]; exact List.mem_singleton_self _⟩
  · obtain ⟨r, p, hz⟩ := h
    rcases mem_eraseIdx_or hz he with hz | hz
    · exact Or.inl ⟨r, p, hz⟩
    · exact Or.inr ⟨r, p, by rw [hz]; exact List.mem_singleton_self _⟩

theorem ObLInv.feed {w : OutboxWorld} (li : ObLInv w) (x : Input Token) : ObLInv (w.feed x) := by
  cases hc : w.core with
  | none => unfold OutboxWorld.feed; rw [hc]; exact li
  | some s =>
    rw [ob_feed_eq hc]
    refine ⟨fun s' hs' => ?_⟩
    simp only [Option.some.injEq] at hs'; subst hs'
    exact (li.on s hc).feed x rfl rfl rfl (fun y hy => Or.inl hy)

/-- What every commit's perform does to what is in flight: one `committed` input for its token. -/
theorem ob_commit_flight (w : OutboxWorld) (t r : Token) :
    (w.commitRequest t r).effects = w.effects ∧ (w.commitRequest t r).requests = w.requests ∧
      (w.commitRequest t r).timers = w.timers ∧ (w.commitRequest t r).inbox = w.inbox ++ [.committed t] ∧
      (w.commitRequest t r).core = w.core := by
  rcases ob_commit_cases w t r with ⟨_, _, _, h⟩ | h <;> rw [h] <;> exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem ObLInv.perform {w : OutboxWorld} (hi : ObInv w) (li : ObLInv w) {i : Nat} {e : Effect Token}
    (he : w.effects[i]? = some e) : ObLInv ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  obtain ⟨s, hs⟩ := hi.core_some (Or.inl (ne_nil_of_get? he))
  have m := li.on s hs
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  refine ⟨fun s' hs' => ?_⟩
  rw [ob_perform_core] at hs'; simp only at hs'; rw [hs] at hs'; cases hs'
  have hsub : ∀ e' ∈ w.effects.eraseIdx i, e' ∈ w.effects := fun _ h => List.mem_of_mem_eraseIdx h
  have hwait0 : ∀ t, ObWaitEv w t → (∃ ms, Effect.startTimer t ms ∈ w.effects.eraseIdx i) ∨
      (∃ ms, e = .startTimer t ms) ∨ t ∈ w.timers ∨ Input.timerFired t ∈ w.inbox := by
    intro t h
    rcases h with ⟨ms, hm⟩ | h | h
    · rcases mem_eraseIdx_or hm he with hm | hm
      · exact Or.inl ⟨ms, hm⟩
      · exact Or.inr (Or.inl ⟨ms, hm.symm⟩)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr h))
  cases e with
  | send τ x =>
    refine m.mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ ht)
    · rcases hev with hev | hev | hev
      · rcases ob_evIn_erase hev he with hev | hev
        · exact Or.inl hev
        · right; left
          unfold Op.evIn at hev; unfold ObReqEv
          split at hev <;> simp at hev
          obtain ⟨_, rfl, rfl⟩ := hev
          exact ⟨_, List.mem_append_right _ (List.mem_singleton_self _)⟩
      · right; left; unfold ObReqEv at hev ⊢
        split at hev
        · obtain ⟨p, hz⟩ := hev; exact ⟨p, List.mem_append_left _ hz⟩
        · exact hev
      · exact Or.inr (Or.inr hev)
    · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
      · exact Or.inl h
      · cases h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr h)
  | commit τ r p =>
    obtain ⟨h1, h2, h3, h4, _⟩ := ob_commit_flight { w with effects := w.effects.eraseIdx i } τ r
    simp only [OutboxWorld.performEffect]
    refine m.mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ (by rw [h1] at ht; exact ht))
    · rcases hev with hev | hev | ⟨y, hy, hb⟩
      · rcases ob_evIn_erase hev he with hev | hev
        · left; rw [h1]; exact hev
        · right; right
          unfold Op.evIn at hev
          split at hev <;> simp at hev
          rename_i hst; obtain ⟨rfl, _⟩ := hev
          refine ⟨.committed g.token, by rw [h4]; exact List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
          unfold Op.evBy; rw [hst]
      · right; left; unfold ObReqEv at hev ⊢; rw [h2]; exact hev
      · exact Or.inr (Or.inr ⟨y, by rw [h4]; exact List.mem_append_left _ hy, hb⟩)
    · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
      · exact Or.inl (by rw [h1]; exact h)
      · cases h
      · exact Or.inr (Or.inl (by rw [h3]; exact h))
      · exact Or.inr (Or.inr (by rw [h4]; exact List.mem_append_left _ h))
  | startTimer τ ms =>
    refine m.mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ ht)
    · rcases hev with hev | hev | hev
      · rcases ob_evIn_erase hev he with hev | hev
        · exact Or.inl hev
        · unfold Op.evIn at hev; split at hev <;> simp at hev
      · exact Or.inr (Or.inl hev)
      · exact Or.inr (Or.inr hev)
    · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
      · exact Or.inl h
      · cases h; exact Or.inr (Or.inl (List.mem_append_right _ (List.mem_singleton_self _)))
      · exact Or.inr (Or.inl (List.mem_append_left _ h))
      · exact Or.inr (Or.inr h)
  | cancel τ =>
    have hnot := m.cancelNot τ hmem
    refine m.mono (fun g hg hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ ht)
    · have hne := hnot g hg
      rcases hev with hev | hev | ⟨y, hy, hb⟩
      · rcases ob_evIn_erase hev he with hev | hev
        · exact Or.inl hev
        · unfold Op.evIn at hev; split at hev <;> simp at hev
      · right; left; unfold ObReqEv at hev ⊢
        split at hev
        · obtain ⟨p, hz⟩ := hev; exact ⟨p, List.mem_filter.mpr ⟨hz, by simpa using hne⟩⟩
        · exact hev
      · right; right
        refine ⟨y, List.mem_filter.mpr ⟨hy, ?_⟩, hb⟩
        unfold Op.evBy at hb
        split at hb
        · obtain ⟨_, rfl⟩ := hb; simpa using hne
        · subst hb; rfl
    · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
      · exact Or.inl h
      · cases h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (List.mem_filter.mpr ⟨h, rfl⟩))

theorem ObLInv.next {w w' : OutboxWorld} (hi : ObInv w) (li : ObLInv w) {c : ObChoice} (h : w.next c = some w') :
    ObLInv w' := by
  have answerLike : ∀ {i : Nat} {r : Token × List ObEntry} (a : Answer Token) (v : OutboxWorld),
      w.requests[i]? = some r → v.effects = w.effects → v.requests = w.requests.eraseIdx i → v.timers = w.timers →
      v.inbox = w.inbox ++ [.answered r.1 a] → v.core = w.core → ObLInv v := by
    intro i r a v hr he hrq ht hin hc
    refine ⟨fun s hs => (li.on s (hc ▸ hs)).mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => he ▸ ht)⟩
    · rcases hev with hev | hev | ⟨y, hy, hb⟩
      · left; rw [he]; exact hev
      · unfold ObReqEv at hev
        split at hev
        · rename_i hst
          obtain ⟨p, hz⟩ := hev
          rcases mem_eraseIdx_or hz hr with hz | hz
          · right; left; unfold ObReqEv; rw [hst, hrq]; exact ⟨p, hz⟩
          · right; right
            refine ⟨_, by rw [hin]; exact List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
            unfold Op.evBy; rw [hst]; rw [← hz]; exact ⟨_, rfl⟩
        · exact hev.elim
      · exact Or.inr (Or.inr ⟨y, by rw [hin]; exact List.mem_append_left _ hy, hb⟩)
    · rcases hw with h | h | h
      · exact Or.inl (by rw [he]; exact h)
      · exact Or.inr (Or.inl (by rw [ht]; exact h))
      · exact Or.inr (Or.inr (by rw [hin]; exact List.mem_append_left _ h))
  cases c with
  | perform i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    exact li.perform hi he
  | answer i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    exact answerLike (.ok r.1) _ hr rfl rfl rfl rfl rfl
  | fail i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    exact answerLike (.failed .transient) _ hr rfl rfl rfl rfl rfl
  | reject i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    exact answerLike (.failed (.definite 400 "REJECTED")) _ hr rfl rfl rfl rfl rfl
  | deliver i =>
    simp only [OutboxWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, hx, rfl⟩ := h
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hsome
      have hc1 : ({ w with inbox := w.inbox.eraseIdx i } : OutboxWorld).core = some s := hs
      rw [ob_feed_eq hc1]
      refine ⟨fun s' hs' => ?_⟩
      simp only [Option.some.injEq] at hs'; subst hs'
      exact (li.on s hs).feed x rfl rfl rfl (fun y hy => mem_eraseIdx_or hy hx)
    · cases h
  | fire i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    refine ⟨fun s hs => (li.on s hs).mono (fun g _ hev => ?_) (fun t' hw => ?_) (fun t ht => ht)⟩
    · rcases hev with hev | hev | ⟨y, hy, hb⟩
      · exact Or.inl hev
      · exact Or.inr (Or.inl hev)
      · exact Or.inr (Or.inr ⟨y, List.mem_append_left _ hy, hb⟩)
    · rcases hw with h | h | h
      · exact Or.inl h
      · rcases mem_eraseIdx_or h ht with h | h
        · exact Or.inr (Or.inl h)
        · subst h; exact Or.inr (Or.inr (List.mem_append_right _ (List.mem_singleton_self _)))
      · exact Or.inr (Or.inr (List.mem_append_left _ h))
  | want i =>
    simp only [OutboxWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h; exact li.feed _
    · cases h
  | change k pull =>
    simp only [OutboxWorld.next, Option.some.injEq] at h
    subst h
    exact ⟨fun s hs => (li.on s hs).congr rfl rfl rfl rfl⟩

/-- The machine started over an idle outbox world. -/
theorem ObLInv.launchedOf {w : OutboxWorld} (hi : ObInv w) (hcn : w.core = none) : ObLInv w.launched := by
  obtain ⟨he, _, _, _, _⟩ := hi.off hcn
  refine ⟨fun s hs => ?_⟩
  simp only [OutboxWorld.launched, Option.some.injEq] at hs; subst hs
  exact { nodup := by simp [initial], fresh := by simp [initial],
          sat := by simp [State.sat, initial, State.nextWant],
          ev := by simp [initial], evWait := by simp [initial],
          cancelNot := by simp [OutboxWorld.launched, he], cancelFresh := by simp [OutboxWorld.launched, he] }

theorem ObLInv.afterMain {w : OutboxWorld} (hi : ObInv w) (li : ObLInv w) (main : World) (c : Choice)
    (hl : c = .launch → w.core = none) (hf : main.store.state = none → w.core = none) :
    ObLInv (w.afterMain main c) := by
  unfold OutboxWorld.afterMain
  split
  · exact ⟨fun s hs => by simp [OutboxWorld.killed] at hs⟩
  · split
    · exact ObLInv.launchedOf hi (hl rfl)
    · exact li
  · split
    · rename_i hcond
      simp only [Bool.and_eq_true] at hcond
      exact ObLInv.launchedOf hi (hf (Option.isNone_iff_eq_none.mp hcond.2))
    · exact li
  · exact li

theorem obLInv_always {w : OWorld} (h : OReachable w) : ObLInv w.ob := by
  induction h with
  | initial => exact ⟨fun s hs => by simp at hs⟩
  | fresh => exact ⟨fun s hs => by simp at hs⟩
  | step hr hs ih =>
    have ti := oInv_always hr
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [OWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      refine ih.afterMain ti.ob _ c ?_ (fun hn => by have := ti.link; rw [hn] at this; simpa using this)
      rintro rfl
      simp only [World.next] at hm
      split at hm
      · rename_i hnone
        have := ti.link; rw [Option.isNone_iff_eq_none.mp hnone] at this; simpa using this
      · cases hm
    | ob c =>
      simp only [OWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨ob, hob, rfl⟩ := hc
      exact ih.next ti.ob hob

end Model
