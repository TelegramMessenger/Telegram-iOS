import SyncCore.Counters.Step

/-!
The counters machine as the proofs read it (unread counters plan 3, Task 2): a `rejected` commit, which writes nothing
from the server and ends a confirmation's keys or a read-all's stored operation, comes only from a definite answer
(`ct_step_noReject`); the machine never runs more than `limit` requests (`ct_running_le_limit`); an answer, a commit's
end or a timer naming a token the machine does not hold changes nothing (`ct_unknown_answer`, `ct_unknown_committed`,
`ct_unknown_timer`).
-/

namespace SyncCore.Counters

variable {H : Type}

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

theorem Stepped.noReject_timers (s : State) (es : Array (Effect H)) (h : ∀ e ∈ es.toList, ∃ t m, e = .startTimer t m) :
    ({ state := s, effects := es } : Stepped H).noReject := by
  intro e he
  obtain ⟨t, m, rfl⟩ := h e he
  rfl

theorem startOne_noReject {s : State} {st : Stepped H} (h : s.startOne = some st) : st.noReject := by
  unfold State.startOne at h
  split at h
  · split at h
    · cases h; intro e he; simp at he; subst he; rfl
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

theorem arrive_noReject (s : State) (coming : List Key) : (s.arrive coming : Stepped H).noReject := by
  unfold State.arrive
  split
  · exact Stepped.noReject_timers _ _ (by intro e he; simp at he; rcases he with rfl | rfl <;> exact ⟨_, _, rfl⟩)
  · exact Stepped.noReject_timers _ _ (by intro e he; simp at he; subst he; exact ⟨_, _, rfl⟩)

theorem onVisible_noReject (s : State) (keys : List Key) : (s.onVisible keys : Stepped H).noReject := by
  unfold State.onVisible
  dsimp only
  split
  · exact Stepped.noReject_none _
  · exact arrive_noReject _ _

theorem onArrival_noReject (s : State) : (s.onArrival : Stepped H).noReject := start_noReject _

theorem reAskLater_noReject (s : State) (k : Key) : (s.reAskLater k : Stepped H).noReject := by
  unfold State.reAskLater
  split
  · exact Stepped.noReject_none _
  · split
    · exact Stepped.noReject_none _
    · exact Stepped.noReject_timers _ _ (by intro e he; simp at he; subst he; exact ⟨_, _, rfl⟩)

theorem settleLater_noReject (s : State) (k : Key) : (s.settleLater k : Stepped H).noReject := by
  unfold State.settleLater
  split
  · exact Stepped.noReject_timers _ _ (by intro e he; simp at he; subst he; exact ⟨_, _, rfl⟩)
  · exact Stepped.noReject_none _

theorem onStats_noReject (s : State) (k : Key) (c : Bool) : (s.onStats k c : Stepped H).noReject := by
  unfold State.onStats
  split
  · exact settleLater_noReject _ _
  · exact reAskLater_noReject _ _

theorem onJump_noReject (s : State) (k : Key) (lo hi : Nat) : (s.onJump k lo hi : Stepped H).noReject := by
  unfold State.onJump
  split
  · exact Stepped.noReject_none _
  · exact start_noReject _

theorem onReadAll_noReject (s : State) (k : Key) (v : Nat) : (s.onReadAll k v : Stepped H).noReject := by
  unfold State.onReadAll
  split
  · exact Stepped.noReject_none _
  · exact start_noReject _

theorem backOff_noReject (s : State) (o : Op) (n : Nat) : (s.backOff o n : Stepped H).noReject :=
  Stepped.noReject_andThen (Stepped.noReject_timers _ _ (by intro e he; simp at he; subst he; exact ⟨_, _, rfl⟩))
    start_noReject

theorem commit_noReject (s : State) (o : Op) (p : Plan H) (hp : p.isRejected = false) :
    (s.commit o p).noReject := by
  intro e he; simp [State.commit] at he; subst he; exact hp

theorem plan_notRejected (r : Request) (content : H) : (r.plan content).isRejected = false := by
  cases r <;> rfl

theorem onAnswer_noReject (s : State) (o : Op) (a : Answer H)
    (ha : ∀ e, a = .failed e → e.isDefinite = false) : (s.onAnswer o a).noReject := by
  unfold State.onAnswer
  split
  · exact commit_noReject _ _ _ (plan_notRejected _ _)
  · rename_i e
    rw [ha e rfl]
    exact backOff_noReject s o _

theorem reAskAll_noReject (s : State) (keys : List Key) : (s.reAskAll keys : Stepped H).noReject := by
  unfold State.reAskAll
  suffices h : ∀ (ks : List Key) (acc : Stepped H), acc.noReject →
      (ks.foldl (fun st k => st.andThen (·.reAskLater k)) acc).noReject from
    h keys _ (Stepped.noReject_none s)
  intro ks
  induction ks with
  | nil => intro acc h; exact h
  | cons k ks ih =>
    intro acc h
    exact ih _ (Stepped.noReject_andThen h (fun s' => reAskLater_noReject s' k))

theorem onCommitted_noReject (s : State) (o : Op) (r : CommitResult) : (s.onCommitted o r : Stepped H).noReject := by
  unfold State.onCommitted
  split
  · exact start_noReject _
  · exact start_noReject _
  · exact Stepped.noReject_andThen (reAskAll_noReject _ _) start_noReject
  · exact start_noReject _

theorem onTimerFired_noReject (s : State) (t : Token) : (s.onTimerFired t : Stepped H).noReject := by
  unfold State.onTimerFired
  split
  · exact onArrival_noReject _
  · split
    · exact start_noReject _
    · split
      · exact Stepped.noReject_none _
      · split
        · exact start_noReject _
        · exact Stepped.noReject_none _

/-- Every step's effects are free of `rejected` commits, unless its input is a definite answer. -/
theorem ct_step_noReject (s : State) (x : Input H) (hx : x.definite = false) : (s.step x).noReject := by
  cases x with
  | visible keys => exact onVisible_noReject s keys
  | stats k c => exact onStats_noReject s k c
  | jump k lo hi => exact onJump_noReject s k lo hi
  | readAll k v => exact onReadAll_noReject s k v
  | answered t a =>
    simp only [State.step]
    split
    · split
      · exact onAnswer_noReject s _ a (by intro e he; subst he; exact hx)
      · exact Stepped.noReject_none _
    · exact Stepped.noReject_none _
  | committed t r =>
    simp only [State.step]
    split
    · split
      · exact onCommitted_noReject s _ r
      · exact Stepped.noReject_none _
    · exact Stepped.noReject_none _
  | timerFired t => exact onTimerFired_noReject s t

/-! The running requests: only `startOne` adds one, and only below `limit`. -/

theorem andThen_state (x : Stepped H) (f : State → Stepped H) : (x.andThen f).state = (f x.state).state := rfl

theorem startOne_running {s : State} {st : Stepped H} (h : s.startOne = some st) (_ : s.running.length ≤ limit) :
    st.state.running.length ≤ limit := by
  unfold State.startOne at h
  split at h
  · rename_i hlt
    split at h
    · cases h; simp only [State.started, List.length_append, List.length_singleton]; omega
    · simp at h
  · simp at h

theorem startAll_running : ∀ (n : Nat) (s : State), s.running.length ≤ limit →
    (s.startAll n : Stepped H).state.running.length ≤ limit
  | 0, _, h => h
  | n + 1, s, h => by
    unfold State.startAll
    split
    · rename_i st hst
      rw [andThen_state]
      exact startAll_running n _ (startOne_running hst h)
    · exact h

theorem start_running (s : State) (h : s.running.length ≤ limit) : (s.start : Stepped H).state.running.length ≤ limit :=
  startAll_running _ s h

theorem shown_running (s : State) (keys : List Key) : (s.shown keys).running = s.running := by
  unfold State.shown; dsimp only; split <;> rfl

theorem arrive_running (s : State) (c : List Key) : (s.arrive c : Stepped H).state.running = s.running := by
  unfold State.arrive; split <;> rfl

theorem wantConfirm_running (s : State) (k : Key) : (s.wantConfirm k).running = s.running := by
  unfold State.wantConfirm; split <;> rfl

theorem foldl_wantConfirm_running (ks : List Key) (s : State) : (ks.foldl State.wantConfirm s).running = s.running := by
  induction ks generalizing s with
  | nil => rfl
  | cons k ks ih => simp only [List.foldl]; rw [ih, wantConfirm_running]

theorem putBack_running (s : State) (w : Want) : (s.putBack w).running = s.running := by
  unfold State.putBack; split <;> rfl

theorem putBackAll_running (ws : List Want) (s : State) : (s.putBackAll ws).running = s.running := by
  unfold State.putBackAll
  induction ws generalizing s with
  | nil => rfl
  | cons w ws ih => simp only [List.foldl]; rw [ih, putBack_running]

theorem endKeys_running (s : State) (keys : List Key) : (s.endKeys keys).running = s.running := rfl

theorem reAskLater_running (s : State) (k : Key) : (s.reAskLater k : Stepped H).state.running = s.running := by
  unfold State.reAskLater; split
  · rfl
  · split <;> rfl

theorem settleLater_running (s : State) (k : Key) : (s.settleLater k : Stepped H).state.running = s.running := by
  unfold State.settleLater; split <;> rfl

theorem reAskAll_running (s : State) (keys : List Key) : (s.reAskAll keys : Stepped H).state.running = s.running := by
  unfold State.reAskAll
  suffices h : ∀ (ks : List Key) (acc : Stepped H),
      (ks.foldl (fun st k => st.andThen (·.reAskLater k)) acc).state.running = acc.state.running from h keys _
  intro ks
  induction ks with
  | nil => intro acc; rfl
  | cons k ks ih => intro acc; simp only [List.foldl]; rw [ih, andThen_state, reAskLater_running]

theorem drop_running_le (s : State) (t : Token) : (s.drop t).running.length ≤ s.running.length :=
  List.length_filter_le _ _

theorem advance_running (s : State) (o : Op) : (s.advance o).running.length = s.running.length := by
  simp [State.advance]

theorem commit_running (s : State) (o : Op) (p : Plan H) (h : s.running.length ≤ limit) :
    (s.commit o p).state.running.length ≤ limit := by
  simp only [State.commit]; rw [advance_running]; exact h

theorem backOff_running (s : State) (o : Op) (n : Nat) (h : s.running.length ≤ limit) :
    (s.backOff o n : Stepped H).state.running.length ≤ limit := by
  unfold State.backOff
  dsimp only
  rw [andThen_state]
  apply start_running
  rw [putBackAll_running]
  exact Nat.le_trans (drop_running_le s o.token) h

theorem onAnswer_running (s : State) (o : Op) (a : Answer H) (h : s.running.length ≤ limit) :
    (s.onAnswer o a).state.running.length ≤ limit := by
  unfold State.onAnswer
  split
  · exact commit_running _ _ _ h
  · split
    · split
      · exact commit_running _ _ _ (by rw [endKeys_running]; exact h)
      · exact commit_running _ _ _ h
    · exact backOff_running _ _ _ h

theorem onCommitted_running (s : State) (o : Op) (r : CommitResult) (h : s.running.length ≤ limit) :
    (s.onCommitted o r : Stepped H).state.running.length ≤ limit := by
  have hd : (s.drop o.token).running.length ≤ limit := Nat.le_trans (drop_running_le s o.token) h
  unfold State.onCommitted
  dsimp only
  split
  · exact start_running _ (by rw [putBack_running]; exact hd)
  · exact start_running _ (by split <;> first | (rw [putBack_running]; exact hd) | exact hd)
  · rw [andThen_state]
    exact start_running _ (by rw [reAskAll_running, endKeys_running]; exact hd)
  · exact start_running _ hd

theorem onTimerFired_running (s : State) (t : Token) (h : s.running.length ≤ limit) :
    (s.onTimerFired t : Stepped H).state.running.length ≤ limit := by
  unfold State.onTimerFired
  split
  · unfold State.onArrival
    dsimp only
    exact start_running _ (by rw [foldl_wantConfirm_running]; exact h)
  · split
    · exact start_running _ (by rw [wantConfirm_running]; exact h)
    · split
      · exact h
      · split
        · exact start_running _ h
        · exact h

/-- The machine never runs more than `limit` requests. -/
theorem ct_running_le_limit (s : State) (x : Input H) (h : s.running.length ≤ limit) :
    (s.step x).state.running.length ≤ limit := by
  cases x with
  | visible keys =>
    simp only [State.step]
    unfold State.onVisible
    dsimp only
    split
    · simp only [Stepped.none, shown_running]; exact h
    · rw [arrive_running, shown_running]; exact h
  | stats k c =>
    simp only [State.step, State.onStats]
    split
    · rw [settleLater_running]; exact h
    · rw [reAskLater_running]; exact h
  | jump k lo hi =>
    simp only [State.step, State.onJump]
    split
    · exact h
    · exact start_running _ h
  | readAll k v =>
    simp only [State.step, State.onReadAll]
    split
    · exact h
    · exact start_running _ h
  | answered t a =>
    simp only [State.step]
    split
    · split
      · exact onAnswer_running _ _ _ h
      · exact h
    · exact h
  | committed t r =>
    simp only [State.step]
    split
    · split
      · exact onCommitted_running _ _ _ h
      · exact h
    · exact h
  | timerFired t => exact onTimerFired_running s t h

/-- An answer for a token no running request holds changes nothing. -/
theorem ct_unknown_answer (s : State) (t : Token) (a : Answer H) (h : ∀ o ∈ s.running, o.token ≠ t) :
    s.step (.answered t a) = Stepped.none s := by
  have hn : s.running.find? (·.token == t) = none := by
    rw [List.find?_eq_none]; intro o ho; simpa using h o ho
  simp only [State.step, hn]

/-- A commit's end for a token no running request holds changes nothing. -/
theorem ct_unknown_committed (s : State) (t : Token) (r : CommitResult) (h : ∀ o ∈ s.running, o.token ≠ t) :
    (s.step (.committed t r) : Stepped H) = Stepped.none s := by
  have hn : s.running.find? (·.token == t) = none := by
    rw [List.find?_eq_none]; intro o ho; simpa using h o ho
  simp only [State.step, hn]

/-- A timer the machine holds in no slot (a stale one) changes nothing. -/
theorem ct_unknown_timer (s : State) (t : Token) (hq : s.quietTimer ≠ some t) (hc : s.capTimer ≠ some t)
    (hr : ∀ e ∈ s.reAskTimers, e.2 ≠ t) (hs : ∀ e ∈ s.settleTimers, e.2 ≠ t)
    (hw : ∀ w ∈ s.waiting, w.timer ≠ some t) : (s.step (.timerFired t) : Stepped H) = Stepped.none s := by
  have hr' : s.reAskTimers.find? (·.2 == t) = none := by
    rw [List.find?_eq_none]; intro e he; simpa using hr e he
  have hs' : s.settleTimers.find? (·.2 == t) = none := by
    rw [List.find?_eq_none]; intro e he; simpa using hs e he
  have hw' : s.waiting.any (·.timer == some t) = false := by
    rw [List.any_eq_false]; intro w hwm; simpa using hw w hwm
  have hqc : (s.quietTimer == some t || s.capTimer == some t) = false := by
    simp [hq, hc]
  simp only [State.step, State.onTimerFired, hqc, hr', hs', hw']
  rfl

end SyncCore.Counters
