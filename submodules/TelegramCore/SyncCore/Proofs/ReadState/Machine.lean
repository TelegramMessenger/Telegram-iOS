import SyncCore.ReadState.Step

/-!
The read state's machine as the safety proof reads it (M6a Task 3): a `rejected` commit, which settles a stored
operation with nothing from the server, comes only from a definite answer (`step_noReject`); `start` only sends
requests.
-/

namespace SyncCore.ReadState

variable {H : Type}

def Plan.key : Plan H → Key
  | .pushed k _ _ | .validated k _ _ | .rejected k _ _ => k

def Plan.mark : Plan H → Nat
  | .pushed _ m _ | .validated _ m _ | .rejected _ m _ => m

def Plan.isRejected : Plan H → Bool
  | .rejected .. => true
  | _ => false

def Effect.rejects : Effect H → Bool
  | .commit _ p => p.isRejected
  | _ => false

/-- A definite answer: the one input that makes a `rejected` commit. -/
def Input.definite : Input H → Bool
  | .answered _ (.failed e) => e.isDefinite
  | _ => false

/-- No effect of the step is a `rejected` commit. -/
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
  · split
    · exact start_noReject _
    · exact Stepped.noReject_single _ _ rfl
  · rename_i e
    rw [ha e rfl]
    exact backOff_noReject s o _

/-- Every step's effects are free of `rejected` commits, unless its input is a definite answer. -/
theorem step_noReject (s : State) (x : Input H) (hx : x.definite = false) : (s.step x).noReject := by
  cases x with
  | changed k m =>
    simp only [State.step, State.onWant]
    split
    · exact Stepped.noReject_none _
    · exact start_noReject _
  | validate k m =>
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
      · exact start_noReject _
      · exact Stepped.noReject_none _
    · exact Stepped.noReject_none _
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact start_noReject _
    · exact Stepped.noReject_none _

end SyncCore.ReadState
