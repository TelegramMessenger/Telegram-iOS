import SyncCore.TopicList.Step

/-!
The topic lists' machine as the safety proof reads it (M5c Task 3): a commit removes only topics its hole's
confirmation answered gone. `start` only sends pages; the one commit that removes anything is the one a `.confirmed`
input makes, and it carries that input's hole and list (`step_removesOnly`).
-/

namespace SyncCore.TopicList

variable {H : Type}

/-- A commit effect removes, for its hole, only the topics `ok` allows. -/
def Effect.removesOnly (ok : Hole → Nat → Prop) : Effect H → Prop
  | .commit _ plan => ∀ x ∈ plan.removed, ok plan.hole x
  | _ => True

/-- A confirmation's answer lists, for its hole, only the topics `ok` allows. -/
def Input.goneOnly (ok : Hole → Nat → Prop) : Input H → Prop
  | .confirmed _ h gone => ∀ x ∈ gone, ok h x
  | _ => True

/-- Every effect of a step removes only what `ok` allows. -/
def Stepped.removesOnly (ok : Hole → Nat → Prop) (st : Stepped H) : Prop := ∀ e ∈ st.effects.toList, e.removesOnly ok

theorem Effect.removesOnly_mono {ok ok' : Hole → Nat → Prop} (hm : ∀ h x, ok h x → ok' h x) :
    ∀ {e : Effect H}, e.removesOnly ok → e.removesOnly ok'
  | .commit _ _, he => fun x hx => hm _ _ (he x hx)
  | .send .., _ | .confirm .., _ | .startTimer .., _ | .cancel _, _ => trivial

theorem Input.goneOnly_mono {ok ok' : Hole → Nat → Prop} (hm : ∀ h x, ok h x → ok' h x) :
    ∀ {i : Input H}, i.goneOnly ok → i.goneOnly ok'
  | .confirmed .., hi => fun x hx => hm _ _ (hi x hx)
  | .wanted _, _ | .unwanted _, _ | .answered .., _ | .confirmFailed .., _ | .committed .., _ | .timerFired _, _ =>
    trivial

theorem Stepped.removesOnly_none (ok : Hole → Nat → Prop) (s : State H) : (Stepped.none s).removesOnly ok := by
  intro e he; simp [Stepped.none] at he

theorem Stepped.removesOnly_andThen {ok : Hole → Nat → Prop} {x : Stepped H} {f : State H → Stepped H}
    (hx : x.removesOnly ok) (hf : ∀ s, (f s).removesOnly ok) : (x.andThen f).removesOnly ok := by
  intro e he
  simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
  rcases he with he | he
  · exact hx e he
  · exact hf _ e he

/-- A step whose one effect is not a commit. -/
theorem Stepped.removesOnly_single {ok : Hole → Nat → Prop} (s : State H) (e : Effect H) (he : e.removesOnly ok) :
    ({ state := s, effects := #[e] } : Stepped H).removesOnly ok := by
  intro e' h; simp at h; subst h; exact he

theorem startOne_removesOnly (ok : Hole → Nat → Prop) {s : State H} {st : Stepped H} (h : s.startOne = some st) :
    st.removesOnly ok := by
  unfold State.startOne at h
  split at h
  · split at h
    · cases h; exact Stepped.removesOnly_single _ _ trivial
    · simp at h
  · simp at h

theorem startAll_removesOnly (ok : Hole → Nat → Prop) : ∀ (n : Nat) (s : State H), (s.startAll n).removesOnly ok
  | 0, s => Stepped.removesOnly_none ok s
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st hst
      exact Stepped.removesOnly_andThen (startOne_removesOnly ok hst) (fun s' => startAll_removesOnly ok n s')
    · exact Stepped.removesOnly_none ok s

theorem start_removesOnly (ok : Hole → Nat → Prop) (s : State H) : s.start.removesOnly ok :=
  startAll_removesOnly ok _ s

theorem backOff_removesOnly (ok : Hole → Nat → Prop) (s : State H) (f : Fill H) (n : Nat) :
    (s.backOff f n).removesOnly ok :=
  Stepped.removesOnly_andThen (Stepped.removesOnly_single _ _ trivial) (start_removesOnly ok)

theorem onAnswer_removesOnly (ok : Hole → Nat → Prop) (s : State H) (f : Fill H) (a : Answer H) :
    (s.onAnswer f a).removesOnly ok := by
  unfold State.onAnswer
  split
  · exact Stepped.removesOnly_single _ _ (fun x hx => by simp at hx)
  · exact Stepped.removesOnly_single _ _ trivial
  · exact backOff_removesOnly ok s f _
  · exact backOff_removesOnly ok s f _

theorem onUnwanted_removesOnly (ok : Hole → Nat → Prop) (s : State H) (h : Hole) :
    (s.onUnwanted h).removesOnly ok := by
  unfold State.onUnwanted
  simp only
  split
  · split
    · exact Stepped.removesOnly_none ok _
    · exact Stepped.removesOnly_andThen (Stepped.removesOnly_single _ _ trivial) (start_removesOnly ok)
  · exact Stepped.removesOnly_none ok _

/-- Every commit a step makes removes only what `ok` allows, when its input's confirmation lists only such topics. -/
theorem step_removesOnly (ok : Hole → Nat → Prop) (s : State H) (i : Input H) (hi : i.goneOnly ok) :
    (s.step i).removesOnly ok := by
  cases i with
  | wanted h =>
    simp only [State.step, State.onWanted]
    split
    · exact Stepped.removesOnly_none ok _
    · exact start_removesOnly ok _
  | unwanted h => exact onUnwanted_removesOnly ok s h
  | answered t a =>
    simp only [State.step]
    split
    · split
      · exact onAnswer_removesOnly ok s _ a
      · exact Stepped.removesOnly_none ok _
    · exact Stepped.removesOnly_none ok _
  | confirmed t h gone =>
    simp only [State.step]
    split
    · rename_i f _
      split
      · split
        · rename_i hh
          have hfh : f.hole = h := by simpa using hh
          exact Stepped.removesOnly_single _ _ (fun x hx => hfh ▸ hi x hx)
        · exact Stepped.removesOnly_none ok _
      · exact Stepped.removesOnly_none ok _
    · exact Stepped.removesOnly_none ok _
  | confirmFailed t e =>
    simp only [State.step]
    split
    · split
      · exact backOff_removesOnly ok s _ _
      · exact Stepped.removesOnly_none ok _
    · exact Stepped.removesOnly_none ok _
  | committed t r =>
    simp only [State.step]
    split
    · split
      · exact start_removesOnly ok _
      · exact Stepped.removesOnly_none ok _
    · exact Stepped.removesOnly_none ok _
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact start_removesOnly ok _
    · exact Stepped.removesOnly_none ok _

/-! ### Tokens: what a step issues

A step issues its tokens from `nextToken` up: every page it sends, every confirmation it asks and every fill it starts or
moves on carries a token at or above the old `nextToken` and below the new one. A confirming fill and its confirmation
are made together from a page answer, and a commit from a page answer with nothing left out or from the confirmation of
a confirming fill (`step_good`). -/

def Effect.sendToken? : Effect H → Option Token
  | .send t _ => some t
  | _ => none

theorem mem_filterMap_sendToken {l : List (Effect H)} {t : Token} :
    t ∈ l.filterMap Effect.sendToken? ↔ ∃ h, Effect.send t h ∈ l := by
  simp only [List.mem_filterMap]
  constructor
  · rintro ⟨e, he, hs⟩
    cases e <;> simp [Effect.sendToken?] at hs
    subst hs; exact ⟨_, he⟩
  · rintro ⟨h, he⟩; exact ⟨_, he, rfl⟩

/-- What `start` does: it sends pages and starts fills at the request stage, under fresh tokens. -/
structure StartGood (s : State H) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  sends : ∀ τ h, Effect.send τ h ∈ st.effects.toList → s.nextToken ≤ τ.n ∧ τ.n < st.state.nextToken
  sendsNodup : (st.effects.toList.filterMap Effect.sendToken?).Nodup
  onlySends : ∀ e ∈ st.effects.toList, ∃ τ h, e = .send τ h
  running : ∀ g ∈ st.state.running, g ∈ s.running ∨
    (s.nextToken ≤ g.token.n ∧ g.token.n < st.state.nextToken ∧ g.stage = .request)

/-- What a step on input `i` does with its tokens (see the section's header). -/
structure StepGood (s : State H) (i : Input H) (st : Stepped H) : Prop where
  mono : s.nextToken ≤ st.state.nextToken
  sends : ∀ τ h, Effect.send τ h ∈ st.effects.toList → s.nextToken ≤ τ.n ∧ τ.n < st.state.nextToken
  sendsNodup : (st.effects.toList.filterMap Effect.sendToken?).Nodup
  confirms : ∀ τ h X, Effect.confirm τ h X ∈ st.effects.toList → s.nextToken ≤ τ.n ∧ τ.n < st.state.nextToken ∧
    ∃ τ' c, i = .answered τ' (.page c X) ∧ ∀ g ∈ st.state.running, g.token = τ → g.stage = .confirming c
  commits : ∀ τ p, Effect.commit τ p ∈ st.effects.toList →
    (p.removed = [] ∧ ∃ τ', i = .answered τ' (.page p.content [])) ∨
    (∃ τ' h, i = .confirmed τ' h p.removed ∧ ∃ f ∈ s.running, f.token = τ' ∧ f.stage = .confirming p.content)
  running : ∀ g ∈ st.state.running, g ∈ s.running ∨
    (s.nextToken ≤ g.token.n ∧ g.token.n < st.state.nextToken ∧
      ∀ c, g.stage = .confirming c → ∃ τ' X, i = .answered τ' (.page c X))

theorem StartGood.none (s : State H) : StartGood s (Stepped.none s) where
  mono := Nat.le_refl _
  sends := by simp [Stepped.none]
  sendsNodup := by simp [Stepped.none]
  onlySends := by simp [Stepped.none]
  running := fun g hg => Or.inl hg

theorem startOne_good {s : State H} {st : Stepped H} (h : s.startOne = some st) : StartGood s st := by
  unfold State.startOne at h
  split at h
  · split at h
    · cases h
      exact { mono := Nat.le_succ _
              sends := by intro τ h he; simp at he; obtain ⟨rfl, -⟩ := he; exact ⟨Nat.le_refl _, Nat.lt_succ_self _⟩
              sendsNodup := by simp [Effect.sendToken?]
              onlySends := by intro e he; simp at he; exact ⟨_, _, he⟩
              running := by
                intro g hg
                simp only [List.mem_append, List.mem_singleton] at hg
                rcases hg with hg | rfl
                · exact Or.inl hg
                · exact Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, rfl⟩ }
    · simp at h
  · simp at h

theorem StartGood.trans {s : State H} {x y : Stepped H} (hx : StartGood s x) (hy : StartGood x.state y) :
    StartGood s { state := y.state, effects := x.effects ++ y.effects } where
  mono := Nat.le_trans hx.mono hy.mono
  sends := by
    intro τ h he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · have := hx.sends τ h he; exact ⟨this.1, Nat.lt_of_lt_of_le this.2 hy.mono⟩
    · have := hy.sends τ h he; exact ⟨Nat.le_trans hx.mono this.1, this.2⟩
  sendsNodup := by
    simp only [Array.toList_append, List.filterMap_append]
    refine List.nodup_append.mpr ⟨hx.sendsNodup, hy.sendsNodup, ?_⟩
    intro a ha b hb hab
    subst hab
    obtain ⟨h1, h1m⟩ := mem_filterMap_sendToken.mp ha
    obtain ⟨h2, h2m⟩ := mem_filterMap_sendToken.mp hb
    have := (hx.sends a h1 h1m).2; have := (hy.sends a h2 h2m).1; omega
  onlySends := by
    intro e he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · exact hx.onlySends e he
    · exact hy.onlySends e he
  running := by
    intro g hg
    rcases hy.running g hg with hg | ⟨h1, h2, h3⟩
    · rcases hx.running g hg with hg | ⟨h1, h2, h3⟩
      · exact Or.inl hg
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono, h3⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, h3⟩

theorem startAll_good : ∀ (n : Nat) (s : State H), StartGood s (s.startAll n)
  | 0, s => StartGood.none s
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st hst
      exact (startOne_good hst).trans (startAll_good n st.state)
    · exact StartGood.none s

theorem start_good (s : State H) : StartGood s s.start := startAll_good _ s

theorem StepGood.none (s : State H) (i : Input H) : StepGood s i (Stepped.none s) where
  mono := Nat.le_refl _
  sends := by simp [Stepped.none]
  sendsNodup := by simp [Stepped.none]
  confirms := by simp [Stepped.none]
  commits := by simp [Stepped.none]
  running := fun g hg => Or.inl hg

/-- A start from a state that keeps the old fills and tokens. -/
theorem StepGood.ofStart {s s0 : State H} (i : Input H) {st : Stepped H} (h : StartGood s0 st)
    (hr : ∀ g ∈ s0.running, g ∈ s.running) (hn : s.nextToken ≤ s0.nextToken) : StepGood s i st where
  mono := Nat.le_trans hn h.mono
  sends := fun τ h' he => ⟨Nat.le_trans hn (h.sends τ h' he).1, (h.sends τ h' he).2⟩
  sendsNodup := h.sendsNodup
  confirms := fun τ h' X he => by obtain ⟨_, _, he'⟩ := h.onlySends _ he; cases he'
  commits := fun τ p he => by obtain ⟨_, _, he'⟩ := h.onlySends _ he; cases he'
  running := fun g hg => by
    rcases h.running g hg with hg | ⟨h1, h2, h3⟩
    · exact Or.inl (hr g hg)
    · exact Or.inr ⟨Nat.le_trans hn h1, h2, fun c hc => by rw [h3] at hc; cases hc⟩

/-- A step, then a start. -/
theorem StepGood.then {s : State H} {i : Input H} {x y : Stepped H} (hx : StepGood s i x) (hy : StartGood x.state y) :
    StepGood s i { state := y.state, effects := x.effects ++ y.effects } where
  mono := Nat.le_trans hx.mono hy.mono
  sends := by
    intro τ h he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · have := hx.sends τ h he; exact ⟨this.1, Nat.lt_of_lt_of_le this.2 hy.mono⟩
    · have := hy.sends τ h he; exact ⟨Nat.le_trans hx.mono this.1, this.2⟩
  sendsNodup := by
    simp only [Array.toList_append, List.filterMap_append]
    refine List.nodup_append.mpr ⟨hx.sendsNodup, hy.sendsNodup, ?_⟩
    intro a ha b hb hab
    subst hab
    obtain ⟨h1, h1m⟩ := mem_filterMap_sendToken.mp ha
    obtain ⟨h2, h2m⟩ := mem_filterMap_sendToken.mp hb
    have := (hx.sends a h1 h1m).2; have := (hy.sends a h2 h2m).1; omega
  confirms := by
    intro τ h X he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · obtain ⟨h1, h2, τ', c, hi, hc⟩ := hx.confirms τ h X he
      refine ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono, τ', c, hi, fun g hg hgt => ?_⟩
      rcases hy.running g hg with hg | ⟨h3, _, _⟩
      · exact hc g hg hgt
      · subst hgt; omega
    · obtain ⟨_, _, he'⟩ := hy.onlySends _ he; cases he'
  commits := by
    intro τ p he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · exact hx.commits τ p he
    · obtain ⟨_, _, he'⟩ := hy.onlySends _ he; cases he'
  running := by
    intro g hg
    rcases hy.running g hg with hg | ⟨h1, h2, h3⟩
    · rcases hx.running g hg with hg | ⟨h1, h2, h3⟩
      · exact Or.inl hg
      · exact Or.inr ⟨h1, Nat.lt_of_lt_of_le h2 hy.mono, h3⟩
    · exact Or.inr ⟨Nat.le_trans hx.mono h1, h2, fun c hc => by rw [h3] at hc; cases hc⟩

theorem StepGood.thenStart {s : State H} {i : Input H} {x : Stepped H} (hx : StepGood s i x) :
    StepGood s i (x.andThen State.start) :=
  hx.then (start_good x.state)

/-- Nothing issued, over a state that keeps the old fills. -/
theorem StepGood.noneOf {s s0 : State H} (i : Input H) (hr : ∀ g ∈ s0.running, g ∈ s.running)
    (hn : s.nextToken ≤ s0.nextToken) : StepGood s i (Stepped.none s0) :=
  StepGood.ofStart i (StartGood.none s0) hr hn

/-- One effect that neither sends, confirms nor commits, over a state that keeps the old fills. -/
theorem StepGood.quiet {s s' : State H} (i : Input H) (e : Effect H) (he : ∀ τ h, e ≠ .send τ h)
    (hc : ∀ τ h X, e ≠ .confirm τ h X) (hm : ∀ τ p, e ≠ .commit τ p) (hr : ∀ g ∈ s'.running, g ∈ s.running)
    (hn : s.nextToken ≤ s'.nextToken) : StepGood s i { state := s', effects := #[e] } where
  mono := hn
  sends := fun τ h h' => by simp at h'; exact absurd h'.symm (he τ h)
  sendsNodup := by
    cases e with
    | send τ h => exact absurd rfl (he τ h)
    | _ => exact List.nodup_nil
  confirms := fun τ h X h' => by simp at h'; exact absurd h'.symm (hc τ h X)
  commits := fun τ p h' => by simp at h'; exact absurd h'.symm (hm τ p)
  running := fun g hg => Or.inl (hr g hg)

theorem backOff_good (s : State H) (i : Input H) (f : Fill H) (n : Nat) : StepGood s i (s.backOff f n) :=
  StepGood.thenStart (StepGood.quiet i _ (fun _ _ h => by simp at h) (fun _ _ _ h => by simp at h) (fun _ _ h => by simp at h)
    (fun g hg => (List.mem_filter.mp hg).1) (Nat.le_succ _))

theorem onUnwanted_good (s : State H) (h : Hole) : StepGood s (.unwanted h) (s.onUnwanted h) := by
  unfold State.onUnwanted
  simp only
  split
  · split
    · exact StepGood.noneOf _ (fun g hg => hg) (Nat.le_refl _)
    · exact StepGood.thenStart (StepGood.quiet _ _ (fun _ _ h => by simp at h) (fun _ _ _ h => by simp at h) (fun _ _ h => by simp at h)
        (fun g hg => (List.mem_filter.mp hg).1) (Nat.le_refl _))
  · exact StepGood.noneOf _ (fun g hg => hg) (Nat.le_refl _)

/-- The fills after `advance`: the advanced one under the fresh token, the others as they were. -/
theorem mem_advance {s : State H} {f g : Fill H} {stage : Stage H} (hg : g ∈ (s.advance f stage).running) :
    ∃ g0 ∈ s.running, (g0.token ≠ f.token ∧ g = g0) ∨ (g0.token = f.token ∧ g = { g0 with token := s.token, stage }) := by
  simp only [State.advance, List.mem_map] at hg
  obtain ⟨g0, hg0, rfl⟩ := hg
  refine ⟨g0, hg0, ?_⟩
  by_cases ht : g0.token = f.token
  · right; simp [ht]
  · left; simp [ht]

theorem onAnswer_good (s : State H) (hr : ∀ g ∈ s.running, g.token.n < s.nextToken) (τ : Token) (f : Fill H)
    (a : Answer H) : StepGood s (.answered τ a) (s.onAnswer f a) := by
  unfold State.onAnswer State.commit
  split
  · rename_i content
    refine { mono := Nat.le_succ _, sends := by simp, sendsNodup := List.nodup_nil,
             confirms := by simp, commits := ?_, running := ?_ }
    · intro τ' p he; simp at he; obtain ⟨rfl, rfl⟩ := he; exact Or.inl ⟨rfl, τ, rfl⟩
    · intro g hg
      obtain ⟨g0, hg0, (⟨_, rfl⟩ | ⟨_, rfl⟩)⟩ := mem_advance hg
      · exact Or.inl hg0
      · refine Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, fun c hc => ?_⟩; cases hc
  · rename_i content leftOut _
    refine { mono := Nat.le_succ _, sends := by simp, sendsNodup := List.nodup_nil,
             confirms := ?_, commits := by simp, running := ?_ }
    · intro τ' h X he
      simp at he; obtain ⟨rfl, rfl, rfl⟩ := he
      refine ⟨Nat.le_refl _, Nat.lt_succ_self _, τ, content, rfl, fun g hg hgt => ?_⟩
      obtain ⟨g0, hg0, (⟨_, rfl⟩ | ⟨_, rfl⟩)⟩ := mem_advance hg
      · have := hr g hg0; rw [hgt] at this; exact absurd this (Nat.lt_irrefl _)
      · rfl
    · intro g hg
      obtain ⟨g0, hg0, (⟨_, rfl⟩ | ⟨_, rfl⟩)⟩ := mem_advance hg
      · exact Or.inl hg0
      · refine Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, fun c hc => ?_⟩
        cases hc; exact ⟨τ, leftOut, rfl⟩
  · exact backOff_good s _ f _
  · exact backOff_good s _ f _

/-- Every step's tokens, as the section's header says. -/
theorem step_good (s : State H) (hr : ∀ g ∈ s.running, g.token.n < s.nextToken) (i : Input H) :
    StepGood s i (s.step i) := by
  cases i with
  | wanted h =>
    simp only [State.step, State.onWanted]
    split
    · exact StepGood.none _ _
    · exact StepGood.ofStart _ (start_good _) (fun g hg => hg) (Nat.le_refl _)
  | unwanted h => exact onUnwanted_good s h
  | answered t a =>
    simp only [State.step]
    split
    · split
      · exact onAnswer_good s hr t _ a
      · exact StepGood.none _ _
    · exact StepGood.none _ _
  | confirmed t h gone =>
    simp only [State.step]
    split
    · rename_i f hf
      split
      · rename_i content hst
        split
        · refine { mono := Nat.le_succ _, sends := by simp [State.commit],
                   sendsNodup := List.nodup_nil, confirms := by simp [State.commit],
                   commits := ?_, running := ?_ }
          · intro τ' p he; simp [State.commit] at he; obtain ⟨rfl, rfl⟩ := he
            refine Or.inr ⟨t, h, rfl, f, List.mem_of_find?_eq_some hf, ?_, hst⟩
            simpa using List.find?_some hf
          · intro g hg
            obtain ⟨g0, hg0, (⟨_, rfl⟩ | ⟨_, rfl⟩)⟩ := mem_advance hg
            · exact Or.inl hg0
            · refine Or.inr ⟨Nat.le_refl _, Nat.lt_succ_self _, fun c hc => ?_⟩; cases hc
        · exact StepGood.none _ _
      · exact StepGood.none _ _
    · exact StepGood.none _ _
  | confirmFailed t e =>
    simp only [State.step]
    split
    · split
      · exact backOff_good s _ _ _
      · exact StepGood.none _ _
    · exact StepGood.none _ _
  | committed t r =>
    simp only [State.step]
    split
    · split
      · exact StepGood.ofStart _ (start_good _) (fun g hg => (List.mem_filter.mp hg).1) (Nat.le_refl _)
      · exact StepGood.none _ _
    · exact StepGood.none _ _
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact StepGood.ofStart _ (start_good _) (fun g hg => hg) (Nat.le_refl _)
    · exact StepGood.none _ _

end SyncCore.TopicList
