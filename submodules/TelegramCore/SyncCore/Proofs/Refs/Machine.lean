import SyncCore.Refs.Step

/-!
The reference follow-ups' machine as the safety proofs read it (M7b Task 3): a `rejected` commit, which settles a
generation with nothing from the server, comes only from a definite answer (`step_noReject`); the hold (`stepHeld`)
sends a subset of the unheld step's requests and keeps every want (`held_sends_subset`, `hold_keeps_wants`); a visible
registration is never held (`visible_never_held`).
-/

namespace SyncCore.Refs

variable {H : Type}

def Plan.isRejected : Plan H → Bool
  | .rejected .. => true
  | _ => false

def Effect.rejects : Effect H → Bool
  | .commit _ p => p.isRejected
  | _ => false

def Input.definite : Input H → Bool
  | .answered _ (.failed e) => e.isDefinite
  | _ => false

def Stepped.noReject (st : Stepped H) : Prop := ∀ e ∈ st.effects.toList, e.rejects = false

theorem Stepped.noReject_none (s : State) : (Stepped.none s : Stepped H).noReject := by
  intro e he; simp [Stepped.none] at he

theorem Stepped.noReject_andThen {x : Stepped H} {f : State → Stepped H} (hx : x.noReject)
    (hf : ∀ s, (f s).noReject) : (x.andThen f).noReject := by
  intro e he
  simp only [Stepped.andThen, Array.toList_append, List.mem_append] at he
  rcases he with he | he
  · exact hx e he
  · exact hf _ e he

theorem Stepped.noReject_single (s : State) (e : Effect H) (he : e.rejects = false) :
    ({ state := s, effects := #[e] } : Stepped H).noReject := by
  intro e' h; simp at h; subst h; exact he

theorem startOne_noReject {s : State} {st : Stepped H} (h : s.startOne = some st) : st.noReject := by
  unfold State.startOne at h
  split at h
  · split at h
    · cases h; exact Stepped.noReject_single _ _ rfl
    · simp at h
  · simp at h

theorem startAll_noReject : ∀ (n : Nat) (s : State), (s.startAll n : Stepped H).noReject
  | 0, s => Stepped.noReject_none s
  | n + 1, s => by
    unfold State.startAll
    split
    · rename_i st hst
      exact Stepped.noReject_andThen (startOne_noReject hst) (fun s' => startAll_noReject n s')
    · exact Stepped.noReject_none s

theorem start_noReject (s : State) : (s.start : Stepped H).noReject := startAll_noReject _ s

theorem backOff_noReject (s : State) (o : Op) (n : Nat) : (s.backOff o n : Stepped H).noReject :=
  Stepped.noReject_andThen (Stepped.noReject_single _ _ rfl) start_noReject

theorem onAnswer_noReject (s : State) (o : Op) (a : Answer H)
    (ha : ∀ e, a = .failed e → e.isDefinite = false) : (s.onAnswer o a).noReject := by
  unfold State.onAnswer
  split
  · exact Stepped.noReject_single _ _ rfl
  · rename_i e
    rw [ha e rfl]
    exact backOff_noReject s o _

/-- Every step's effects are free of `rejected` commits, unless its input is a definite answer. -/
theorem step_noReject (s : State) (x : Input H) (hx : x.definite = false) : (s.step x).noReject := by
  cases x with
  | wanted k g v =>
    simp only [State.step, State.onWant]
    split
    · exact Stepped.noReject_none _
    · exact start_noReject _
  | dropped k =>
    simp only [State.step, State.onDropped]
    split
    · split
      · exact Stepped.noReject_none _
      · exact Stepped.noReject_andThen (Stepped.noReject_single _ _ rfl) start_noReject
    · exact Stepped.noReject_none _
  | answered t a =>
    simp only [State.step]
    split
    · split
      · refine onAnswer_noReject s _ a (fun e he => ?_)
        subst he; simpa [Input.definite] using hx
      · exact Stepped.noReject_none _
    · exact Stepped.noReject_none _
  | committed t r =>
    simp only [State.step]
    split
    · split
      · unfold State.onCommitted; split <;> exact start_noReject _
      · exact Stepped.noReject_none _
    · exact Stepped.noReject_none _
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact start_noReject _
    · exact Stepped.noReject_none _

/-! ### The hold (M7's `refs` class) -/

theorem stepHeld_false (s : State) (x : Input H) : s.stepHeld false x = s.step x := by
  simp [State.stepHeld]

theorem stepHeld_unheld (s : State) (b : Bool) (x : Input H) (hx : refsInputHeld x = false) :
    s.stepHeld b x = s.step x := by
  simp [State.stepHeld, hx]

/-- A held want changes nothing and asks nothing: the host keeps it (it is persisted) and gives it at the release. -/
theorem hold_keeps_wants (s : State) (x : Input H) (hx : refsInputHeld x = true) :
    s.stepHeld true x = (Stepped.none s : Stepped H) := by
  simp [State.stepHeld, hx]

/-- A held step's effects are the unheld step's, or none. -/
theorem held_sends_subset (s : State) (b : Bool) (x : Input H) :
    ∀ e ∈ (s.stepHeld b x).effects, e ∈ (s.step x).effects := by
  intro e he
  unfold State.stepHeld at he
  split at he
  · simp [Stepped.none] at he
  · exact he

/-- A visible registration, and every input of a request or commit already running, is never held. -/
theorem visible_never_held (k : Key) (g : Nat) : refsInputHeld (.wanted k g true : Input H) = false := rfl

/-! ### At most `limit` requests and commits at once -/

def State.withinLimit (s : State) : Prop := s.running.length ≤ limit

theorem startOne_limit {s : State} {st : Stepped H} (h : s.startOne = some st) : st.state.withinLimit := by
  unfold State.startOne at h
  split at h
  · rename_i hl
    split at h
    · cases h; simp [State.withinLimit, State.started]; omega
    · simp at h
  · simp at h

theorem startAll_limit : ∀ (n : Nat) (s : State), s.withinLimit → (s.startAll n : Stepped H).state.withinLimit
  | 0, s, hs => hs
  | n + 1, s, hs => by
    unfold State.startAll
    split
    · rename_i st hst
      simp only [Stepped.andThen]
      exact startAll_limit n _ (startOne_limit hst)
    · exact hs

theorem start_limit {s : State} (hs : s.withinLimit) : (s.start : Stepped H).state.withinLimit := startAll_limit _ s hs

theorem drop_limit {s : State} (hs : s.withinLimit) (t : Token) : (s.drop t).withinLimit :=
  Nat.le_trans (List.length_filter_le _ _) hs

theorem advance_limit {s : State} (hs : s.withinLimit) (o : Op) : (s.advance o).withinLimit := by
  simp only [State.withinLimit, State.advance, List.length_map]; exact hs

/-- No step takes the machine past `limit` requests and commits at once. -/
theorem step_limit (s : State) (hs : s.withinLimit) (x : Input H) : (s.step x).state.withinLimit := by
  cases x with
  | wanted k g v =>
    simp only [State.step, State.onWant]
    split
    · exact hs
    · exact start_limit hs
  | dropped k =>
    simp only [State.step, State.onDropped]
    split
    · split
      · exact hs
      · simp only [Stepped.andThen]
        exact start_limit (drop_limit hs _)
    · exact hs
  | answered t a =>
    simp only [State.step]
    split
    · split
      · unfold State.onAnswer
        split
        · exact advance_limit hs _
        · split
          · exact advance_limit hs _
          · simp only [State.backOff, Stepped.andThen]
            exact start_limit (drop_limit hs _)
      · exact hs
    · exact hs
  | committed t r =>
    simp only [State.step]
    split
    · split
      · unfold State.onCommitted
        split
        · exact start_limit (drop_limit hs _)
        · exact start_limit (drop_limit hs _)
      · exact hs
    · exact hs
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact start_limit hs
    · exact hs

/-- The machine never runs more than `limit` (3) requests and commits at once, held or not. -/
theorem refs_at_most_three (s : State) (hs : s.withinLimit) (b : Bool) (x : Input H) :
    (s.stepHeld b x).state.withinLimit := by
  unfold State.stepHeld
  split
  · exact hs
  · exact step_limit s hs x

theorem initial_limit : initial.withinLimit := by simp [State.withinLimit, initial, limit]

end SyncCore.Refs
