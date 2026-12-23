import Proofs.TopicList.Coverage
import Proofs.ChatList.Liveness

/-!
The topic lists' machine and world as the liveness proof reads them (M5c Task 4):

- `start_live`: `start` starts fresh fills at the request stage, each with its page sent, and leaves no ready wanted hole
  with a slot free (`State.sat`); each start turns a wanted hole nothing runs for into a page (`State.idle` drops).
- `step_live`: every step, from a state whose fills have distinct fresh tokens and that is `sat`: each fill afterwards is
  one it did not move on (and the input was not what it waited for, `Fill.evBy`) or a fresh one whose effect the step
  made (`Fill.evIn`); each backoff's timer is old or freshly started; the drain's weight drops for every input that is
  neither a failure nor a want.
- `lInv_always`: while the core runs (`LOn`), its fills have distinct fresh tokens, each waits for something in flight
  (`TlEv`), each backoff's timer is in flight, no pending cancel names a fill, and the machine is `sat`.
-/

namespace SyncCore.TopicList

variable {H : Type}

/-! ### Start -/

def State.readyCount (s : State H) : Nat := (s.wanted.filter s.ready).length

/-- The wanted holes nothing runs for. -/
def State.idle (s : State H) : Nat := (s.wanted.filter fun h => !s.running.any (·.hole == h)).length

/-- A free slot leaves no ready wanted hole unstarted. -/
def State.sat (s : State H) : Prop := s.running.length < limit → s.nextHole = none

/-- The state after `startOne` started `hole`. -/
def State.started (s : State H) (hole : Hole) : State H :=
  { s with nextToken := s.nextToken + 1,
           running := s.running ++ [{ token := s.token, hole, failures := s.failuresOf hole, stage := .request }] }

theorem startOne_shape {s : State H} {st : Stepped H} (h : s.startOne = some st) :
    ∃ hole, s.running.length < limit ∧ s.wanted.find? s.ready = some hole ∧
      st = { state := s.started hole, effects := #[.send s.token hole] } := by
  unfold State.startOne at h
  split at h
  · rename_i hl
    split at h
    · rename_i hole hn
      cases h; exact ⟨hole, hl, hn, rfl⟩
    · cases h
  · cases h

/-- What `startAll` does: it starts fresh fills at the request stage, each with its page sent, the wanted holes and
the backoffs as they were. -/
structure StartLive (s : State H) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  wanted : st.state.wanted = s.wanted
  waiting : st.state.waiting = s.waiting
  run : ∀ g ∈ st.state.running, g ∈ s.running ∨ (s.nextToken ≤ g.token.n ∧ g.token.n < st.state.nextToken ∧
    g.stage = .request ∧ ∃ h, Effect.send g.token h ∈ st.effects.toList)
  sends : ∀ e ∈ st.effects.toList, ∃ t h, e = .send t h ∧ s.nextToken ≤ t.n ∧ t.n < st.state.nextToken
  nodup : (s.running.map (·.token)).Nodup → (∀ g ∈ s.running, g.token.n < s.nextToken) →
    (st.state.running.map (·.token)).Nodup
  weight : 9 * st.state.idle + 8 * st.effects.toList.length ≤ 9 * s.idle

theorem StartLive.none (s : State H) : StartLive s (Stepped.none s) where
  mono := Nat.le_refl _
  wanted := rfl
  waiting := rfl
  run := fun g hg => Or.inl hg
  sends := by simp [Stepped.none]
  nodup := fun h _ => h
  weight := by simp [Stepped.none]

theorem startOne_live {s : State H} {st : Stepped H} (h : s.startOne = some st) :
    StartLive s st ∧ st.state.readyCount < s.readyCount ∧ st.state.wanted = s.wanted := by
  obtain ⟨hole, _, hn, rfl⟩ := startOne_shape h
  have hm := List.mem_of_find?_eq_some hn
  have hr := List.find?_some hn
  simp only [State.ready, Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false, beq_iff_eq] at hr
  have hnohole : ∀ g ∈ s.running, ¬ g.hole = hole := fun g hg he => hr.2 g hg (by rw [he])
  refine ⟨{ mono := Nat.le_succ _, wanted := rfl, waiting := rfl, run := ?_, sends := ?_, nodup := ?_,
            weight := ?_ }, ?_, rfl⟩
  · intro g hg
    simp only [State.started, List.mem_append, List.mem_singleton] at hg
    rcases hg with hg | rfl
    · exact Or.inl hg
    · exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, rfl, hole, by simp⟩
  · intro e he; simp at he; subst he; exact ⟨_, _, rfl, Nat.le_refl _, Nat.lt_succ_self _⟩
  · intro hnd hf
    simp only [State.started, List.map_append, List.map_cons, List.map_nil]
    refine List.nodup_append.mpr ⟨hnd, by simp, ?_⟩
    intro a ha b hb hab
    simp only [List.mem_singleton] at hb; subst hb
    obtain ⟨g, hg, rfl⟩ := List.mem_map.mp ha
    have := hf g hg; rw [hab] at this; exact absurd this (Nat.lt_irrefl _)
  · show 9 * (s.started hole).idle + 8 * 1 ≤ 9 * s.idle
    have : (s.started hole).idle < s.idle := by
      unfold State.idle State.started
      refine Model.filter_length_lt _ _ _ ?_ hm ?_ ?_
      · intro x _ hx
        simp only [Bool.not_eq_true', List.any_eq_false, List.mem_append] at hx ⊢
        exact fun g hg => hx g (Or.inl hg)
      · simp only [Bool.not_eq_true', List.any_eq_false, beq_iff_eq]; exact hnohole
      · simp
    omega
  · show (s.started hole).readyCount < s.readyCount
    unfold State.readyCount State.started
    refine Model.filter_length_lt _ _ _ ?_ hm ?_ ?_
    · intro x _ hx
      simp only [State.ready, State.backingOff, Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false,
        List.mem_append, beq_iff_eq] at hx ⊢
      exact ⟨hx.1, fun g hg => hx.2 g (Or.inl hg)⟩
    · simp only [State.ready, Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false, beq_iff_eq]; exact hr
    · simp [State.ready]

theorem StartLive.trans {s : State H} {x y : Stepped H} (hx : StartLive s x) (hy : StartLive x.state y) :
    StartLive s { state := y.state, effects := x.effects ++ y.effects } where
  mono := Nat.le_trans hx.mono hy.mono
  wanted := hy.wanted.trans hx.wanted
  waiting := hy.waiting.trans hx.waiting
  run := by
    intro g hg
    rcases hy.run g hg with hg | ⟨h1, h2, h3, h, hs⟩
    · rcases hx.run g hg with hg | ⟨h1, h2, h3, h, hs⟩
      · exact Or.inl hg
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono, h3, h, by simp [hs]⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, h3, h, by simp [hs]⟩
  sends := by
    intro e he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · obtain ⟨t, h, rfl, h1, h2⟩ := hx.sends e he; exact ⟨t, h, rfl, h1, Nat.lt_of_lt_of_le h2 hy.mono⟩
    · obtain ⟨t, h, rfl, h1, h2⟩ := hy.sends e he; exact ⟨t, h, rfl, Nat.le_trans hx.mono h1, h2⟩
  nodup := by
    intro hnd hf
    refine hy.nodup (hx.nodup hnd hf) ?_
    intro g hg
    rcases hx.run g hg with hg | ⟨_, h2, _⟩
    · exact Nat.lt_of_lt_of_le (hf g hg) hx.mono
    · exact h2
  weight := by
    have := hx.weight; have := hy.weight
    simp only [Array.toList_append, List.length_append]; omega

theorem startAll_live : ∀ (n : Nat) (s : State H), StartLive s (s.startAll n) ∧
    (s.readyCount ≤ n → (s.startAll n).state.sat)
  | 0, s => by
    refine ⟨StartLive.none s, fun h => ?_⟩
    intro _
    show s.nextHole = none
    unfold State.readyCount at h
    have h0 : s.wanted.filter s.ready = [] := List.eq_nil_of_length_eq_zero (Nat.le_zero.mp h)
    unfold State.nextHole
    exact List.find?_eq_none.mpr fun x hx hr => by
      have : x ∈ s.wanted.filter s.ready := List.mem_filter.mpr ⟨hx, hr⟩
      rw [h0] at this; cases this
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st hst
      obtain ⟨l1, hlt, _⟩ := startOne_live hst
      obtain ⟨l2, hs2⟩ := startAll_live n st.state
      exact ⟨l1.trans l2, fun h => hs2 (by omega)⟩
    · rename_i hno
      refine ⟨StartLive.none s, fun _ hl => ?_⟩
      show s.nextHole = none
      cases hn : s.nextHole with
      | none => rfl
      | some h =>
        exfalso
        unfold State.startOne at hno
        rw [hn] at hno
        split at hno
        · cases hno
        · contradiction

theorem readyCount_le (s : State H) : s.readyCount ≤ s.wanted.length := List.length_filter_le _ _

theorem start_live (s : State H) : StartLive s s.start ∧ s.start.state.sat :=
  ⟨(startAll_live _ s).1, (startAll_live _ s).2 (readyCount_le s)⟩

/-! ### A step -/

/-- Input `x` is what fill `g` waits for at its stage (a confirmation's answer for its own hole). -/
def Fill.evBy (g : Fill H) (x : Input H) : Prop :=
  match g.stage with
  | .request => ∃ a, x = .answered g.token a
  | .confirming _ => (∃ X, x = .confirmed g.token g.hole X) ∨ ∃ e, x = .confirmFailed g.token e
  | .committing => ∃ r, x = .committed g.token r

/-- The effect fill `g`'s stage made is among `es`. -/
def Fill.evIn (g : Fill H) (es : List (Effect H)) : Prop :=
  match g.stage with
  | .request => ∃ h, Effect.send g.token h ∈ es
  | .confirming _ => ∃ X, Effect.confirm g.token g.hole X ∈ es
  | .committing => ∃ p, Effect.commit g.token p ∈ es

def Effect.tok : Effect H → Token
  | .send t _ | .confirm t _ _ | .commit t _ | .startTimer t _ | .cancel t => t

/-- The weights of the drain's measure: each piece of work weighs more than what it turns into. -/
def effW : Effect H → Nat
  | .send .. => 8
  | .confirm .. => 5
  | .commit .. => 2
  | .startTimer .. => 3
  | .cancel _ => 1

def inW : Input H → Nat
  | .answered _ (.page ..) => 6
  | .answered .. => 0
  | .confirmed .. => 3
  | .confirmFailed .. => 0
  | .committed .. => 1
  | .timerFired _ => 1
  | .wanted _ | .unwanted _ => 0

/-- A failed page or confirmation: it backs off, so it may start new pages; the drain counts these first. -/
def Input.isFail : Input H → Bool
  | .answered _ (.failed _) | .answered _ .stale | .confirmFailed .. => true
  | _ => false

/-- An input the host feeds directly rather than through the inbox. -/
def Input.fed : Input H → Bool
  | .wanted _ | .unwanted _ => true
  | _ => false

theorem inW_pos (x : Input H) (hf : x.isFail = false) (hd : x.fed = false) : 1 ≤ inW x := by
  cases x with
  | answered t a => cases a <;> simp_all [inW, Input.isFail]
  | _ => simp_all [inW, Input.isFail, Input.fed]

/-- What a step does to the fills and backoffs, before any start. -/
structure StepPre (s : State H) (x : Input H) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  run : ∀ g ∈ st.state.running, (g ∈ s.running ∧ ¬ g.evBy x) ∨
    (s.nextToken ≤ g.token.n ∧ g.token.n < st.state.nextToken ∧ g.evIn st.effects.toList)
  wait : ∀ y ∈ st.state.waiting, ∀ t, y.timer = some t → (y ∈ s.waiting ∧ x ≠ .timerFired t) ∨
    ∃ ms, Effect.startTimer t ms ∈ st.effects.toList
  toks : ∀ e ∈ st.effects.toList, e.tok.n < st.state.nextToken
  cancels : ∀ t, Effect.cancel t ∈ st.effects.toList → ∀ g ∈ st.state.running, g.token ≠ t
  nodup : (st.state.running.map (·.token)).Nodup
  fresh : ∀ g ∈ st.state.running, g.token.n < st.state.nextToken
  weight : x.isFail = false → x.fed = false →
    9 * st.state.idle + (st.effects.toList.map effW).sum < 9 * s.idle + inW x

/-- A step: its rows before a start, and no ready hole left with a slot free. -/
def StepLive (s : State H) (x : Input H) (st : Stepped H) : Prop := StepPre s x st ∧ st.state.sat

theorem sum_sends {l : List (Effect H)} (h : ∀ e ∈ l, ∃ t hole, e = .send t hole) :
    (l.map effW).sum = 8 * l.length := by
  induction l with
  | nil => rfl
  | cons e rest ih =>
    obtain ⟨t, hole, rfl⟩ := h e List.mem_cons_self
    simp only [List.map_cons, List.sum_cons, List.length_cons, effW]
    rw [ih (fun e he => h e (List.mem_cons_of_mem _ he))]; omega

theorem StepPre.thenStart {s : State H} {x : Input H} {st : Stepped H} (hp : StepPre s x st) :
    StepLive s x (st.andThen State.start) := by
  obtain ⟨L, hsat⟩ := start_live st.state
  refine ⟨{ mono := Nat.le_trans hp.mono L.mono, run := ?_, wait := ?_, toks := ?_, cancels := ?_, nodup := ?_,
            fresh := ?_, weight := ?_ }, hsat⟩
  · intro g hg
    rcases L.run g hg with hg | ⟨h1, h2, h3, h, hs⟩
    · rcases hp.run g hg with hg | ⟨h1, h2, he⟩
      · exact Or.inl hg
      · refine Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 L.mono, ?_⟩
        simp only [Stepped.andThen, Array.toList_append]
        unfold Fill.evIn at he ⊢
        split at he <;> obtain ⟨_, he⟩ := he <;> exact ⟨_, List.mem_append_left _ he⟩
    · refine Or.inr ⟨Nat.le_trans hp.mono h1, h2, ?_⟩
      unfold Fill.evIn; rw [h3]
      exact ⟨h, by simp only [Stepped.andThen, Array.toList_append]; exact List.mem_append_right _ hs⟩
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
    · obtain ⟨t, h, rfl, _, h2⟩ := L.sends e he; exact h2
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
    have hsum := sum_sends (fun e he => by obtain ⟨t, h, rfl, _⟩ := L.sends e he; exact ⟨t, h, rfl⟩)
    simp only [Stepped.andThen, Array.toList_append, List.map_append, List.sum_append]
    omega

/-! ### The rows' helpers -/

theorem eq_of_tok {l : List (Fill H)} (hn : (l.map (·.token)).Nodup) {a b : Fill H} (ha : a ∈ l) (hb : b ∈ l)
    (h : a.token = b.token) : a = b := by
  induction l with
  | nil => simp at ha
  | cons x rest ih =>
    simp only [List.map_cons, List.nodup_cons] at hn
    have hnot : ∀ y ∈ rest, y.token ≠ x.token := fun y hy he => hn.1 (List.mem_map.mpr ⟨y, hy, he⟩)
    rcases List.mem_cons.mp ha with ha' | ha' <;> rcases List.mem_cons.mp hb with hb' | hb'
    · rw [ha', hb']
    · subst ha'; exact absurd h.symm (hnot b hb')
    · subst hb'; exact absurd h (hnot a ha')
    · exact ih hn.2 ha' hb'

theorem find_tok_some {l : List (Fill H)} {t : Token} {f : Fill H} (h : l.find? (·.token == t) = some f) :
    f ∈ l ∧ f.token = t :=
  ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem find_tok_none {l : List (Fill H)} {t : Token} (h : l.find? (·.token == t) = none) :
    ∀ g ∈ l, g.token ≠ t := fun g hg he => by
  have := List.find?_eq_none.mp h g hg; simp [he] at this

theorem nodup_map_tok {l : List (Fill H)} (hn : (l.map (·.token)).Nodup) (φ : Fill H → Fill H)
    (hφ : ∀ a ∈ l, ∀ b ∈ l, (φ a).token = (φ b).token → a.token = b.token) : ((l.map φ).map (·.token)).Nodup := by
  induction l with
  | nil => simp
  | cons x rest ih =>
    simp only [List.map_cons, List.nodup_cons] at hn ⊢
    refine ⟨fun hm => ?_, ih hn.2 (fun a ha b hb => hφ a (List.mem_cons_of_mem _ ha) b (List.mem_cons_of_mem _ hb))⟩
    simp only [List.map_map, List.mem_map, Function.comp] at hm
    obtain ⟨y, hy, he⟩ := hm
    exact hn.1 (List.mem_map.mpr ⟨y, hy, hφ y (List.mem_cons_of_mem _ hy) x List.mem_cons_self he⟩)

theorem advance_nodup {s : State H} {f : Fill H} (stage : Stage H) (hn : (s.running.map (·.token)).Nodup)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) : ((s.advance f stage).running.map (·.token)).Nodup := by
  refine nodup_map_tok hn _ (fun a ha b hb he => ?_)
  by_cases hat : a.token = f.token <;> by_cases hbt : b.token = f.token <;> simp [hat, hbt] at he
  · rw [hat, hbt]
  · have := hf b hb; rw [← he] at this; simp [State.token] at this
  · have := hf a ha; rw [he] at this; simp [State.token] at this
  · exact he

theorem advance_fresh {s : State H} {f : Fill H} (stage : Stage H) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) :
    ∀ g ∈ (s.advance f stage).running, g.token.n < (s.advance f stage).nextToken := by
  intro g hg
  obtain ⟨g0, hg0, (⟨_, hgeq⟩ | ⟨_, hgeq⟩)⟩ := mem_advance hg <;> subst hgeq
  · exact Nat.lt_of_lt_of_le (hf _ hg0) (Nat.le_succ _)
  · exact Nat.lt_succ_self _

theorem any_advance {s : State H} {f : Fill H} (stage : Stage H) (p : Hole → Bool) :
    (s.advance f stage).running.any (fun g => p g.hole) = s.running.any (fun g => p g.hole) := by
  simp only [State.advance, List.any_map]
  congr 1; funext g; by_cases h : g.token = f.token <;> simp [h]

theorem idle_advance (s : State H) (f : Fill H) (stage : Stage H) : (s.advance f stage).idle = s.idle := by
  unfold State.idle
  have : ∀ h, (s.advance f stage).running.any (·.hole == h) = s.running.any (·.hole == h) :=
    fun h => any_advance stage (· == h)
  simp only [this]; rfl

theorem sat_advance {s : State H} (hs : s.sat) (f : Fill H) (stage : Stage H) : (s.advance f stage).sat := by
  intro hl
  have hr : (s.advance f stage).ready = s.ready := by
    funext h
    simp only [State.ready, State.backingOff]
    rw [any_advance stage (fun x => x.peer == h.peer)]; rfl
  have := hs (by simpa [State.advance] using hl)
  unfold State.nextHole at this ⊢
  rw [hr]; exact this

theorem drop_nodup {s : State H} (t : Token) (hn : (s.running.map (·.token)).Nodup) :
    ((s.drop t).running.map (·.token)).Nodup := hn.sublist (List.filter_sublist.map _)

/-- Nothing processed: the fills as they were. -/
theorem StepLive.noop {s s0 : State H} {x : Input H} (hr : s0.running = s.running)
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

/-- A commit or a confirmation made by advancing fill `f` (the one input `x` names), with the one effect `e`. -/
theorem StepLive.advance {s : State H} {x : Input H} {f : Fill H} (stage : Stage H) (e : Effect H)
    (hnd : (s.running.map (·.token)).Nodup) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) (hs : s.sat)
    (hfm : f ∈ s.running) (hev : ∀ g ∈ s.running, g.token ≠ f.token → ¬ g.evBy x)
    (hx : ∀ t, x ≠ .timerFired t) (he : e.tok = s.token) (hc : ∀ t, e ≠ .cancel t)
    (hin : ({ f with token := s.token, stage } : Fill H).evIn [e])
    (hw : x.isFail = false → x.fed = false → effW e < inW x) :
    StepLive s x { state := s.advance f stage, effects := #[e] } := by
  refine ⟨{ mono := Nat.le_succ _, run := ?_, wait := ?_, toks := ?_, cancels := ?_,
            nodup := advance_nodup stage hnd hf, fresh := advance_fresh stage hf, weight := ?_ },
          sat_advance hs f stage⟩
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
    rw [idle_advance]; simp; omega

theorem StepLive.congr {s : State H} {x : Input H} {st st' : Stepped H} (h : StepLive s x st)
    (hs : st'.state = st.state) (he : st'.effects.toList = st.effects.toList) : StepLive s x st' := by
  obtain ⟨⟨h1, h2, h3, h4, h5, h6, h7, h8⟩, h9⟩ := h
  refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_⟩ <;> rw [hs] <;> (try rw [he]) <;> assumption

theorem evBy_none {g : Fill H} {x : Input H} (hx : (∃ h, x = .wanted h) ∨ (∃ h, x = .unwanted h) ∨ ∃ t, x = .timerFired t) :
    ¬ g.evBy x := by
  unfold Fill.evBy
  rcases hx with ⟨_, rfl⟩ | ⟨_, rfl⟩ | ⟨_, rfl⟩ <;> split <;> simp

/-- A step whose state change keeps the old fills (dropping some) before a start. -/
theorem StepLive.start {s s1 : State H} {x : Input H} (hnd : (s.running.map (·.token)).Nodup)
    (hf : ∀ g ∈ s.running, g.token.n < s.nextToken) (hr : ∀ g ∈ s1.running, g ∈ s.running ∧ ¬ g.evBy x)
    (hn : s1.nextToken = s.nextToken) (hsub : (s1.running.map (·.token)).Sublist (s.running.map (·.token)))
    (hw : ∀ y ∈ s1.waiting, ∀ t, y.timer = some t → y ∈ s.waiting ∧ x ≠ .timerFired t)
    (hidle : x.isFail = false → x.fed = false → s1.idle ≤ s.idle) : StepLive s x s1.start := by
  have pre : StepPre s x (Stepped.none s1) :=
    { mono := by simp [Stepped.none, hn], run := fun g hg => Or.inl (hr g hg),
      wait := fun y hy t ht => Or.inl (hw y hy t ht), toks := by simp [Stepped.none],
      cancels := by simp [Stepped.none], nodup := hnd.sublist hsub,
      fresh := fun g hg => by simp only [Stepped.none, hn]; exact hf g (hr g hg).1,
      weight := fun hfl hfd => by
        have := hidle hfl hfd; have := inW_pos x hfl hfd; simp only [Stepped.none]; simp; omega }
  exact pre.thenStart.congr rfl (by simp [Stepped.andThen, Stepped.none])

theorem backOff_live {s : State H} {x : Input H} {f : Fill H} (n : Nat) (hnd : (s.running.map (·.token)).Nodup)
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


theorem idle_sub {s s1 : State H} (hr : s1.running = s.running) (hw : s1.wanted.Sublist s.wanted) :
    s1.idle ≤ s.idle := by
  unfold State.idle; rw [hr]; exact (hw.filter _).length_le

theorem sat_unwanted {s : State H} (hs : s.sat) (h : Hole) :
    ({ s with wanted := s.wanted.filter (· != h),
               waiting := s.waiting.filter fun w => w.hole != h || w.timer.isSome } : State H).sat := by
  intro hl
  have h0 := hs hl
  unfold State.nextHole at h0 ⊢
  refine List.find?_eq_none.mpr fun x hx hr => ?_
  obtain ⟨hxw, hxh⟩ := List.mem_filter.mp hx
  have hne : x ≠ h := by simpa using hxh
  have := List.find?_eq_none.mp h0 x hxw
  apply this
  simp only [State.ready, State.backingOff, Bool.and_eq_true, Bool.not_eq_true'] at hr ⊢
  refine ⟨?_, hr.2⟩
  rw [List.any_filter] at hr
  rw [← hr.1]
  congr 1; funext w
  by_cases hw : w.hole = x
  · simp [hw, hne]
  · simp [hw]

theorem idle_commit {s : State H} {f : Fill H} (hnd : (s.running.map (·.token)).Nodup) (hfm : f ∈ s.running) :
    ({ s.drop f.token with wanted := s.wanted.filter (· != f.hole),
                           waiting := s.waiting.filter (·.hole != f.hole) } : State H).idle ≤ s.idle := by
  unfold State.idle
  simp only [List.filter_filter]
  refine Model.filter_length_le _ _ _ fun h _ hh => ?_
  simp only [Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false, bne_iff_ne, ne_eq, beq_iff_eq] at hh ⊢
  intro g hg hgh
  by_cases ht : g.token = f.token
  · have := eq_of_tok hnd hg hfm ht; subst this; exact hh.2 hgh.symm
  · exact hh.1 g (List.mem_filter.mpr ⟨hg, by simpa using ht⟩) hgh

/-- Every step's rows, from a state whose fills have distinct fresh tokens and no ready hole left with a slot free. -/
theorem step_live (s : State H) (hnd : (s.running.map (·.token)).Nodup) (hf : ∀ g ∈ s.running, g.token.n < s.nextToken)
    (hs : s.sat) (x : Input H) : StepLive s x (s.step x) := by
  cases x with
  | wanted h =>
    simp only [State.step, State.onWanted]
    split
    · exact StepLive.noop rfl rfl hnd hf (fun g _ => evBy_none (Or.inl ⟨h, rfl⟩))
        (fun y hy => ⟨hy, fun t _ h => by cases h⟩) hs (Nat.le_refl _)
    · exact StepLive.start hnd hf (fun g hg => ⟨hg, evBy_none (Or.inl ⟨h, rfl⟩)⟩) rfl (List.Sublist.refl _)
        (fun y hy t _ => ⟨hy, fun h => by cases h⟩) (fun _ h => by simp [Input.fed] at h)
  | unwanted h =>
    simp only [State.step, State.onUnwanted]
    have hev : ∀ g : Fill H, ¬ g.evBy (.unwanted h) := fun g => evBy_none (Or.inr (Or.inl ⟨h, rfl⟩))
    have hw0 : ∀ y ∈ s.waiting.filter (fun w => w.hole != h || w.timer.isSome), y ∈ s.waiting ∧ ∀ t, y.timer = some t →
        Input.unwanted h ≠ (.timerFired t : Input H) := fun y hy => ⟨(List.mem_filter.mp hy).1, fun _ _ h => by cases h⟩
    split
    · rename_i f hfind
      have hfm : f ∈ s.running := List.mem_of_find?_eq_some hfind
      split
      · exact StepLive.noop rfl rfl hnd hf (fun g _ => hev g) hw0 (sat_unwanted hs h)
          (idle_sub rfl List.filter_sublist)
      · refine StepPre.thenStart
          { mono := Nat.le_refl _, run := fun g hg => Or.inl ⟨(List.mem_filter.mp hg).1, hev g⟩,
            wait := fun y hy t ht => Or.inl ⟨(hw0 y hy).1, (hw0 y hy).2 t ht⟩, toks := ?_, cancels := ?_,
            nodup := drop_nodup _ hnd, fresh := fun g hg => hf g (List.mem_filter.mp hg).1,
            weight := fun _ h => by simp [Input.fed] at h }
        · intro e he; simp at he; subst he; exact hf f hfm
        · intro t ht g hg; simp at ht; subst ht; simpa using (List.mem_filter.mp hg).2
    · exact StepLive.noop rfl rfl hnd hf (fun g _ => hev g) hw0 (sat_unwanted hs h)
        (idle_sub rfl List.filter_sublist)
  | answered t a =>
    simp only [State.step]
    split
    · rename_i f hfind
      obtain ⟨hfm, hft⟩ := find_tok_some hfind
      have hev : ∀ g ∈ s.running, g.token ≠ f.token → ¬ g.evBy (.answered t a) := by
        intro g _ hne hb; unfold Fill.evBy at hb
        split at hb <;> simp at hb
        obtain ⟨_, rfl, _⟩ := hb; exact hne hft.symm
      split
      · unfold State.onAnswer State.commit
        split
        · exact StepLive.advance .committing _ hnd hf hs hfm hev (fun _ h => by cases h) rfl (fun _ h => by cases h)
            ⟨_, List.mem_singleton_self _⟩ (fun _ _ => by simp [effW, inW])
        · exact StepLive.advance (.confirming _) _ hnd hf hs hfm hev (fun _ h => by cases h) rfl (fun _ h => by cases h)
            ⟨_, List.mem_singleton_self _⟩ (fun _ _ => by simp [effW, inW])
        · exact backOff_live _ hnd hf hev (fun _ h => by cases h) rfl
        · exact backOff_live _ hnd hf hev (fun _ h => by cases h) rfl
      · rename_i hst
        refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
          (Nat.le_refl _)
        by_cases ht : g.token = f.token
        · have := eq_of_tok hnd hg hfm ht; subst this
          unfold Fill.evBy at hb; split at hb
          · exact hst (by assumption)
          all_goals simp at hb
        · exact hev g hg ht hb
    · rename_i hnone
      refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
        (Nat.le_refl _)
      unfold Fill.evBy at hb; split at hb <;> simp at hb
      obtain ⟨_, rfl, _⟩ := hb; exact find_tok_none hnone g hg rfl
  | confirmed t h gone =>
    simp only [State.step]
    split
    · rename_i f hfind
      obtain ⟨hfm, hft⟩ := find_tok_some hfind
      have hev : ∀ g ∈ s.running, g.token ≠ f.token → ¬ g.evBy (.confirmed t h gone) := by
        intro g _ hne hb; unfold Fill.evBy at hb
        split at hb <;> simp at hb
        obtain ⟨rfl, _⟩ := hb; exact hne hft.symm
      split
      · rename_i content hst
        split
        · unfold State.commit
          exact StepLive.advance .committing _ hnd hf hs hfm hev (fun _ h => by cases h) rfl (fun _ h => by cases h)
            ⟨_, List.mem_singleton_self _⟩ (fun _ _ => by simp [effW, inW])
        · rename_i hh
          refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
            (Nat.le_refl _)
          by_cases ht : g.token = f.token
          · have := eq_of_tok hnd hg hfm ht; subst this
            unfold Fill.evBy at hb; rw [hst] at hb; simp at hb
            exact hh (by simp [hb.2])
          · exact hev g hg ht hb
      · rename_i hst
        refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
          (Nat.le_refl _)
        by_cases ht : g.token = f.token
        · have := eq_of_tok hnd hg hfm ht; subst this
          unfold Fill.evBy at hb; split at hb
          · simp at hb
          · exact hst _ (by assumption)
          · simp at hb
        · exact hev g hg ht hb
    · rename_i hnone
      refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
        (Nat.le_refl _)
      unfold Fill.evBy at hb; split at hb <;> simp at hb
      obtain ⟨rfl, _⟩ := hb; exact find_tok_none hnone g hg rfl
  | confirmFailed t e =>
    simp only [State.step]
    split
    · rename_i f hfind
      obtain ⟨hfm, hft⟩ := find_tok_some hfind
      have hev : ∀ g ∈ s.running, g.token ≠ f.token → ¬ g.evBy (.confirmFailed t e) := by
        intro g _ hne hb; unfold Fill.evBy at hb
        split at hb <;> simp at hb
        obtain ⟨rfl, _⟩ := hb; exact hne hft.symm
      split
      · exact backOff_live _ hnd hf hev (fun _ h => by cases h) rfl
      · rename_i hst
        refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
          (Nat.le_refl _)
        by_cases ht : g.token = f.token
        · have := eq_of_tok hnd hg hfm ht; subst this
          unfold Fill.evBy at hb; split at hb
          · simp at hb
          · exact hst _ (by assumption)
          · simp at hb
        · exact hev g hg ht hb
    · rename_i hnone
      refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
        (Nat.le_refl _)
      unfold Fill.evBy at hb; split at hb <;> simp at hb
      obtain ⟨rfl, _⟩ := hb; exact find_tok_none hnone g hg rfl
  | committed t r =>
    simp only [State.step]
    split
    · rename_i f hfind
      obtain ⟨hfm, hft⟩ := find_tok_some hfind
      have hev : ∀ g ∈ s.running, g.token ≠ f.token → ¬ g.evBy (.committed t r) := by
        intro g _ hne hb; unfold Fill.evBy at hb
        split at hb <;> simp at hb
        obtain ⟨rfl, _⟩ := hb; exact hne hft.symm
      split
      · unfold State.onCommitted
        refine StepLive.start hnd hf (fun g hg => ?_) rfl (List.filter_sublist.map _) ?_ (fun _ _ => idle_commit hnd hfm)
        · have hg' := List.mem_filter.mp hg
          exact ⟨hg'.1, hev g hg'.1 (by simpa using hg'.2)⟩
        · intro y hy t _; exact ⟨(List.mem_filter.mp hy).1, fun h => by cases h⟩
      · rename_i hst
        refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
          (Nat.le_refl _)
        by_cases ht : g.token = f.token
        · have := eq_of_tok hnd hg hfm ht; subst this
          unfold Fill.evBy at hb; split at hb
          · simp at hb
          · simp at hb
          · exact hst (by assumption)
        · exact hev g hg ht hb
    · rename_i hnone
      refine StepLive.noop rfl rfl hnd hf (fun g hg hb => ?_) (fun y hy => ⟨hy, fun _ _ h => by cases h⟩) hs
        (Nat.le_refl _)
      unfold Fill.evBy at hb; split at hb <;> simp at hb
      obtain ⟨rfl, _⟩ := hb; exact find_tok_none hnone g hg rfl
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    have hev : ∀ g : Fill H, ¬ g.evBy (.timerFired t) := fun g => evBy_none (Or.inr (Or.inr ⟨t, rfl⟩))
    split
    · refine StepLive.start hnd hf (fun g hg => ⟨hg, hev g⟩) rfl (List.Sublist.refl _) ?_ (fun _ _ => Nat.le_refl _)
      intro y hy t' ht'
      simp only [State.waitingAfterTimer, List.mem_filter, List.mem_map] at hy
      obtain ⟨⟨y0, hy0, rfl⟩, _⟩ := hy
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

end SyncCore.TopicList

namespace Model

open SyncCore SyncCore.TopicList

/-! ### The world's evidence -/

/-- A request or confirmation out for fill `g`'s stage. -/
def TlReqEv (w : TopicListWorld) (g : Fill Token) : Prop :=
  match g.stage with
  | .request => ∃ h, (g.token, h) ∈ w.requests
  | .confirming _ => ∃ X, (g.token, g.hole, X) ∈ w.confirms
  | .committing => False

/-- Something in flight that fill `g` waits for: its stage's effect, request or confirmation, or input. -/
def TlEv (w : TopicListWorld) (g : Fill Token) : Prop :=
  g.evIn w.effects ∨ TlReqEv w g ∨ ∃ y ∈ w.inbox, g.evBy y

/-- A backoff's timer in flight. -/
def TlWaitEv (w : TopicListWorld) (t : Token) : Prop :=
  (∃ ms, Effect.startTimer t ms ∈ w.effects) ∨ t ∈ w.timers ∨ Input.timerFired t ∈ w.inbox

/-- While the core runs: its fills have distinct fresh tokens, each waits for something in flight, each backoff's timer
is in flight, no pending cancel names a fill, and no ready wanted hole is left with a slot free. -/
structure LOn (w : TopicListWorld) (s : State Token) : Prop where
  nodup : (s.running.map (·.token)).Nodup
  fresh : ∀ g ∈ s.running, g.token.n < s.nextToken
  sat : s.sat
  ev : ∀ g ∈ s.running, TlEv w g
  evWait : ∀ y ∈ s.waiting, ∀ t, y.timer = some t → TlWaitEv w t
  cancelNot : ∀ t, Effect.cancel t ∈ w.effects → ∀ g ∈ s.running, g.token ≠ t
  cancelFresh : ∀ t, Effect.cancel t ∈ w.effects → t.n < s.nextToken

structure LInv (w : TopicListWorld) : Prop where
  on : ∀ s, w.core = some s → LOn w s

theorem LOn.mono {w w' : TopicListWorld} {s : State Token} (m : LOn w s) (hev : ∀ g ∈ s.running, TlEv w g → TlEv w' g)
    (hwait : ∀ t, TlWaitEv w t → TlWaitEv w' t) (hcan : ∀ t, Effect.cancel t ∈ w'.effects → Effect.cancel t ∈ w.effects) :
    LOn w' s where
  nodup := m.nodup
  fresh := m.fresh
  sat := m.sat
  ev := fun g hg => hev g hg (m.ev g hg)
  evWait := fun y hy t ht => hwait t (m.evWait y hy t ht)
  cancelNot := fun t ht => m.cancelNot t (hcan t ht)
  cancelFresh := fun t ht => m.cancelFresh t (hcan t ht)

theorem LOn.congr {w w' : TopicListWorld} {s : State Token} (m : LOn w s) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hc : w'.confirms = w.confirms) (hi : w'.inbox = w.inbox)
    (ht : w'.timers = w.timers) : LOn w' s :=
  m.mono (fun g _ h => by unfold TlEv TlReqEv at *; rw [he, hr, hc, hi]; exact h)
    (fun t h => by unfold TlWaitEv at *; rw [he, hi, ht]; exact h) (fun t h => he ▸ h)

/-- The machine takes input `x`: its effects join, `x` leaves the inbox (if it came from there). -/
theorem LOn.feed {w wb : TopicListWorld} {s : State Token} (m : LOn w s) (x : Input Token)
    (he : wb.effects = w.effects) (hr : wb.requests = w.requests) (hc : wb.confirms = w.confirms)
    (ht : wb.timers = w.timers) (hin : ∀ y ∈ w.inbox, y ∈ wb.inbox ∨ y = x) :
    LOn { wb with core := some (s.step x).state, effects := wb.effects ++ (s.step x).effects.toList }
      (s.step x).state := by
  obtain ⟨P, hsat⟩ := step_live s m.nodup m.fresh m.sat x
  generalize s.step x = st at P hsat ⊢
  refine { nodup := P.nodup, fresh := P.fresh, sat := hsat, ev := ?_, evWait := ?_, cancelNot := ?_,
           cancelFresh := ?_ }
  · intro g hg
    rcases P.run g hg with ⟨hg, hnot⟩ | ⟨_, _, hin'⟩
    · rcases m.ev g hg with h | h | ⟨y, hy, hb⟩
      · left; unfold Fill.evIn at h ⊢; rw [he]
        split at h <;> obtain ⟨z, hz⟩ := h <;> exact ⟨z, List.mem_append_left _ hz⟩
      · right; left; unfold TlReqEv at h ⊢; rw [hr, hc]; exact h
      · right; right
        rcases hin y hy with hy | rfl
        · exact ⟨y, hy, hb⟩
        · exact absurd hb hnot
    · left; unfold Fill.evIn at hin' ⊢
      split at hin' <;> obtain ⟨z, hz⟩ := hin' <;> exact ⟨z, List.mem_append_right _ hz⟩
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

theorem evIn_mono {g : Fill Token} {l l' : List (Effect Token)} (h : g.evIn l) (hs : ∀ e ∈ l, e ∈ l') : g.evIn l' := by
  unfold Fill.evIn at h ⊢; split at h <;> obtain ⟨z, hz⟩ := h <;> exact ⟨z, hs _ hz⟩

theorem evIn_erase {g : Fill Token} {l : List (Effect Token)} {i : Nat} {e : Effect Token} (h : g.evIn l)
    (he : l[i]? = some e) : g.evIn (l.eraseIdx i) ∨ g.evIn [e] := by
  unfold Fill.evIn at h ⊢
  split at h <;> obtain ⟨z, hz⟩ := h <;> rcases mem_eraseIdx_or hz he with hz | hz
  all_goals first | exact Or.inl ⟨z, hz⟩ | exact Or.inr ⟨z, by rw [hz]; exact List.mem_singleton_self _⟩

theorem tl_feed_eq {w : TopicListWorld} {s : State Token} (hc : w.core = some s) (x : Input Token) :
    w.feed x = { w with core := some (s.step x).state, effects := w.effects ++ (s.step x).effects.toList } := by
  unfold TopicListWorld.feed; rw [hc]

theorem LInv.feed {w : TopicListWorld} (li : LInv w) (x : Input Token) : LInv (w.feed x) := by
  cases hc : w.core with
  | none => unfold TopicListWorld.feed; rw [hc]; exact li
  | some s =>
    rw [tl_feed_eq hc]
    refine ⟨fun s' hs' => ?_⟩
    simp only [Option.some.injEq] at hs'; subst hs'
    exact (li.on s hc).feed x rfl rfl rfl rfl (fun y hy => Or.inl hy)

theorem LInv.perform {w : TopicListWorld} (hi : TlInv w) (li : LInv w) {i : Nat} {e : Effect Token}
    (he : w.effects[i]? = some e) : LInv ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  obtain ⟨s, hs⟩ := hi.core_some (Or.inl (ne_nil_of_getElem? he))
  have m := li.on s hs
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  refine ⟨fun s' hs' => ?_⟩
  rw [tl_perform_core] at hs'; simp only at hs'; rw [hs] at hs'; cases hs'
  have hsub : ∀ e' ∈ w.effects.eraseIdx i, e' ∈ w.effects := fun _ h => List.mem_of_mem_eraseIdx h
  have hwait0 : ∀ t, TlWaitEv w t → (∃ ms, Effect.startTimer t ms ∈ w.effects.eraseIdx i) ∨ (∃ ms, e = .startTimer t ms) ∨
      t ∈ w.timers ∨ Input.timerFired t ∈ w.inbox := by
    intro t h
    rcases h with ⟨ms, hm⟩ | h | h
    · rcases mem_eraseIdx_or hm he with hm | hm
      · exact Or.inl ⟨ms, hm⟩
      · exact Or.inr (Or.inl ⟨ms, hm.symm⟩)
    · exact Or.inr (Or.inr (Or.inl h))
    · exact Or.inr (Or.inr (Or.inr h))
  cases e with
  | send τ h =>
    refine m.mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ ht)
    · rcases hev with hev | hev | hev
      · rcases evIn_erase hev he with hev | hev
        · exact Or.inl hev
        · right; left
          unfold Fill.evIn at hev; unfold TlReqEv
          split at hev <;> simp at hev
          rename_i hst; rw [hst]; obtain ⟨_, rfl, rfl⟩ := hev
          exact ⟨_, List.mem_append_right _ (List.mem_singleton_self _)⟩
      · right; left; unfold TlReqEv at hev ⊢
        split at hev
        · obtain ⟨z, hz⟩ := hev; exact ⟨z, List.mem_append_left _ hz⟩
        · exact hev
        · exact hev
      · exact Or.inr (Or.inr hev)
    · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
      · exact Or.inl h
      · cases h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr h)
  | confirm τ h X =>
    refine m.mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ ht)
    · rcases hev with hev | hev | hev
      · rcases evIn_erase hev he with hev | hev
        · exact Or.inl hev
        · right; left
          unfold Fill.evIn at hev; unfold TlReqEv
          split at hev <;> simp at hev
          rename_i hst; rw [hst]
          refine ⟨X, List.mem_append_right _ ?_⟩
          simp_all
      · right; left; unfold TlReqEv at hev ⊢
        split at hev
        · exact hev
        · obtain ⟨z, hz⟩ := hev; exact ⟨z, List.mem_append_left _ hz⟩
        · exact hev
      · exact Or.inr (Or.inr hev)
    · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
      · exact Or.inl h
      · cases h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr h)
  | commit τ p =>
    have hfin : ∀ (ans : List (Token × Hole × TlPage)) (st : TopicListStore) (r : CommitResult),
        LOn { w with effects := w.effects.eraseIdx i, answered := ans, store := st,
                     inbox := w.inbox ++ [.committed τ r] } s := by
      intro ans st r
      refine m.mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ ht)
      · rcases hev with hev | hev | ⟨y, hy, hb⟩
        · rcases evIn_erase hev he with hev | hev
          · exact Or.inl hev
          · right; right
            unfold Fill.evIn at hev
            split at hev <;> simp at hev
            rename_i hst; subst hev
            refine ⟨.committed g.token r, List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
            unfold Fill.evBy; rw [hst]; exact ⟨r, rfl⟩
        · exact Or.inr (Or.inl hev)
        · exact Or.inr (Or.inr ⟨y, List.mem_append_left _ hy, hb⟩)
      · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
        · exact Or.inl h
        · cases h
        · exact Or.inr (Or.inl h)
        · exact Or.inr (Or.inr (List.mem_append_left _ h))
    simp only [TopicListWorld.performEffect]
    split
    · split
      · exact hfin _ _ _
      · exact hfin _ _ _
    · exact hfin _ _ _
  | startTimer τ ms =>
    refine m.mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => hsub _ ht)
    · rcases hev with hev | hev | hev
      · rcases evIn_erase hev he with hev | hev
        · exact Or.inl hev
        · unfold Fill.evIn at hev; split at hev <;> simp at hev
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
      · rcases evIn_erase hev he with hev | hev
        · exact Or.inl hev
        · unfold Fill.evIn at hev; split at hev <;> simp at hev
      · right; left; unfold TlReqEv at hev ⊢
        split at hev
        · obtain ⟨z, hz⟩ := hev; exact ⟨z, List.mem_filter.mpr ⟨hz, by simpa using hne⟩⟩
        · obtain ⟨z, hz⟩ := hev; exact ⟨z, List.mem_filter.mpr ⟨hz, by simpa using hne⟩⟩
        · exact hev
      · right; right
        refine ⟨y, List.mem_filter.mpr ⟨hy, ?_⟩, hb⟩
        unfold Fill.evBy at hb
        split at hb
        · obtain ⟨_, rfl⟩ := hb; simpa using hne
        · rcases hb with ⟨_, rfl⟩ | ⟨_, rfl⟩ <;> simpa using hne
        · obtain ⟨_, rfl⟩ := hb; rfl
    · rcases hwait0 t hw with h | ⟨_, h⟩ | h | h
      · exact Or.inl h
      · cases h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (List.mem_filter.mpr ⟨h, rfl⟩))

theorem LInv.next {w w' : TopicListWorld} (hi : TlInv w) (li : LInv w) {c : TlChoice} (h : w.next c = some w') :
    LInv w' := by
  cases c with
  | perform i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    exact li.perform hi he
  | answer i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    refine ⟨fun s hs => (li.on s hs).mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => ht)⟩
    · rcases hev with hev | hev | ⟨y, hy, hb⟩
      · exact Or.inl hev
      · unfold TlReqEv at hev
        split at hev
        · rename_i hst
          obtain ⟨z, hz⟩ := hev
          rcases mem_eraseIdx_or hz hr with hz | hz
          · right; left; unfold TlReqEv; rw [hst]; exact ⟨z, hz⟩
          · right; right
            refine ⟨_, List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
            unfold Fill.evBy; rw [hst]; rw [← hz]; exact ⟨_, rfl⟩
        · right; left; unfold TlReqEv; split <;> simp_all
        · exact hev.elim
      · exact Or.inr (Or.inr ⟨y, List.mem_append_left _ hy, hb⟩)
    · rcases hw with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (List.mem_append_left _ h))
  | fail i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    refine ⟨fun s hs => (li.on s hs).mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => ht)⟩
    · rcases hev with hev | hev | ⟨y, hy, hb⟩
      · exact Or.inl hev
      · unfold TlReqEv at hev
        split at hev
        · rename_i hst
          obtain ⟨z, hz⟩ := hev
          rcases mem_eraseIdx_or hz hr with hz | hz
          · right; left; unfold TlReqEv; rw [hst]; exact ⟨z, hz⟩
          · right; right
            refine ⟨_, List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
            unfold Fill.evBy; rw [hst]; rw [← hz]; exact ⟨_, rfl⟩
        · right; left; unfold TlReqEv; split <;> simp_all
        · exact hev.elim
      · exact Or.inr (Or.inr ⟨y, List.mem_append_left _ hy, hb⟩)
    · rcases hw with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (List.mem_append_left _ h))
  | answerConfirm i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨cf, hcf, rfl⟩ := h
    refine ⟨fun s hs => (li.on s hs).mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => ht)⟩
    · rcases hev with hev | hev | ⟨y, hy, hb⟩
      · exact Or.inl hev
      · unfold TlReqEv at hev
        split at hev
        · right; left; unfold TlReqEv; split <;> simp_all
        · rename_i hst
          obtain ⟨z, hz⟩ := hev
          rcases mem_eraseIdx_or hz hcf with hz | hz
          · right; left; unfold TlReqEv; rw [hst]; exact ⟨z, hz⟩
          · right; right
            refine ⟨_, List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
            unfold Fill.evBy; rw [hst]; rw [← hz]; exact Or.inl ⟨_, rfl⟩
        · exact hev.elim
      · exact Or.inr (Or.inr ⟨y, List.mem_append_left _ hy, hb⟩)
    · rcases hw with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (List.mem_append_left _ h))
  | failConfirm i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨cf, hcf, rfl⟩ := h
    refine ⟨fun s hs => (li.on s hs).mono (fun g _ hev => ?_) (fun t hw => ?_) (fun t ht => ht)⟩
    · rcases hev with hev | hev | ⟨y, hy, hb⟩
      · exact Or.inl hev
      · unfold TlReqEv at hev
        split at hev
        · right; left; unfold TlReqEv; split <;> simp_all
        · rename_i hst
          obtain ⟨z, hz⟩ := hev
          rcases mem_eraseIdx_or hz hcf with hz | hz
          · right; left; unfold TlReqEv; rw [hst]; exact ⟨z, hz⟩
          · right; right
            refine ⟨_, List.mem_append_right _ (List.mem_singleton_self _), ?_⟩
            unfold Fill.evBy; rw [hst]; rw [← hz]; exact Or.inr ⟨_, rfl⟩
        · exact hev.elim
      · exact Or.inr (Or.inr ⟨y, List.mem_append_left _ hy, hb⟩)
    · rcases hw with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl h)
      · exact Or.inr (Or.inr (List.mem_append_left _ h))
  | deliver i =>
    simp only [TopicListWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, hx, rfl⟩ := h
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hsome
      have hc1 : ({ w with inbox := w.inbox.eraseIdx i } : TopicListWorld).core = some s := hs
      rw [tl_feed_eq hc1]
      refine ⟨fun s' hs' => ?_⟩
      simp only [Option.some.injEq] at hs'; subst hs'
      exact (li.on s hs).feed x rfl rfl rfl rfl (fun y hy => mem_eraseIdx_or hy hx)
    · cases h
  | fire i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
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
  | want peer =>
    simp only [TopicListWorld.next] at h
    split at h
    · split at h
      · cases h; exact li.feed _
      · cases h
    · cases h
  | unwant =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact li.feed _
  | viewOn peer | viewOff peer =>
    simp only [TopicListWorld.next] at h
    split at h <;> cases h <;> exact ⟨fun s hs => (li.on s hs).congr rfl rfl rfl rfl rfl⟩
  | create peer thread =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h
    · cases h; exact ⟨fun s hs => (li.on s hs).congr rfl rfl rfl rfl rfl⟩
  | move peer thread =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ⟨fun s hs => (li.on s hs).congr rfl rfl rfl rfl rfl⟩
  | read peer thread readId =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    split <;> exact ⟨fun s hs => (li.on s hs).congr rfl rfl rfl rfl rfl⟩
  | delete peer thread =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h; exact ⟨fun s hs => (li.on s hs).congr rfl rfl rfl rfl rfl⟩
    · cases h

/-- The machine started over an idle topic-list world. -/
theorem LInv.launchedOf {w : TopicListWorld} (hi : TlInv w) (hcn : w.core = none) : LInv w.launched := by
  obtain ⟨he, _, _, _, _, _⟩ := hi.off hcn
  refine ⟨fun s hs => ?_⟩
  simp only [TopicListWorld.launched, Option.some.injEq] at hs; subst hs
  exact { nodup := by simp [initial], fresh := by simp [initial], sat := by simp [State.sat, initial, State.nextHole],
          ev := by simp [initial], evWait := by simp [initial],
          cancelNot := by simp [TopicListWorld.launched, he], cancelFresh := by simp [TopicListWorld.launched, he] }

theorem LInv.afterMain {w : TopicListWorld} (hi : TlInv w) (li : LInv w) (main : World) (c : Choice)
    (hl : c = .launch → w.core = none) (hf : main.store.state = none → w.core = none) :
    LInv (w.afterMain main c) := by
  unfold TopicListWorld.afterMain
  split
  · exact ⟨fun s hs => by simp [TopicListWorld.killed] at hs⟩
  · split
    · exact LInv.launchedOf hi (hl rfl)
    · exact li
  · split
    · exact ⟨fun s hs => (li.on s hs).congr rfl rfl rfl rfl rfl⟩
    · exact li
  · split
    · rename_i hcond
      simp only [Bool.and_eq_true] at hcond
      exact LInv.launchedOf hi.resetLists (hf (Option.isNone_iff_eq_none.mp hcond.2))
    · exact li
  · exact li

theorem lInv_always {w : TWorld} (h : TReachable w) : LInv w.tl := by
  induction h with
  | initial => exact ⟨fun s hs => by simp at hs⟩
  | fresh => exact ⟨fun s hs => by simp at hs⟩
  | step hr hs ih =>
    have ti := tInv_always hr
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      refine ih.afterMain ti.tl _ c ?_ (fun hn => by have := ti.link; rw [hn] at this; simpa using this)
      rintro rfl
      simp only [World.next] at hm
      split at hm
      · rename_i hnone
        have := ti.link; rw [Option.isNone_iff_eq_none.mp hnone] at this; simpa using this
      · cases hm
    | tl c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨tl, htl, rfl⟩ := hc
      exact ih.next ti.tl htl

end Model
