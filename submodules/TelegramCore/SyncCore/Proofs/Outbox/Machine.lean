import SyncCore.Outbox.Step

/-!
The outbox's machine as the safety proof reads it (M6b Task 3):

- `ob_step_noReject`: a `rejected` commit, which ends entries with nothing from the server, comes only from a definite
  answer (O-6: a transient failure never ends one).
- `ob_added_covers`, `ob_added_covers_new`: coalescing never drops anything. A new entry leaves every entry the machine
  held (a want's range or a running request's, `State.covers`) held, and holds the new one: a merge widens a range, a
  cancelled request's range folds into the new want, and a start moves a want into a request carrying the same range.
  So a newer entry of one slot never takes another slot's (O-1's class) and never narrows its own.
- `ob_slots_always`: one request per slot and at most `limit` (3) at once, in every state the machine reaches (A2).
-/

namespace SyncCore.Outbox

variable {H : Type}

/-! ### A `rejected` commit only from a definite answer -/

def Plan.isRejected : Plan H → Bool
  | .rejected .. => true
  | _ => false

def Effect.rejects : Effect H → Bool
  | .commit _ _ p => p.isRejected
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

theorem enqueue_noReject (s : State) (e : Entry) : (s.enqueue e : Stepped H).noReject := by
  unfold State.enqueue
  split
  · exact Stepped.noReject_single _ _ rfl
  · exact Stepped.noReject_none _

theorem onAdded_noReject (s : State) (e : Entry) : (s.onAdded e : Stepped H).noReject := by
  unfold State.onAdded
  split
  · exact Stepped.noReject_none _
  · refine Stepped.noReject_andThen ?_ start_noReject
    split
    · exact Stepped.noReject_andThen (Stepped.noReject_single _ _ rfl) (fun s => enqueue_noReject s _)
    · exact enqueue_noReject _ _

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
theorem ob_step_noReject (s : State) (x : Input H) (hx : x.definite = false) : (s.step x).noReject := by
  cases x with
  | added e _ => exact onAdded_noReject s e
  | removed k =>
    simp only [State.step, State.onRemoved]
    refine Stepped.noReject_andThen ?_ start_noReject
    split
    · split
      · exact Stepped.noReject_none _
      · exact Stepped.noReject_single _ _ rfl
    · exact Stepped.noReject_none _
  | answered t a =>
    simp only [State.step]
    split
    · split
      · refine onAnswer_noReject s _ a (fun e he => ?_)
        subst he; simpa [Input.definite] using hx
      · exact Stepped.noReject_none _
    · exact Stepped.noReject_none _
  | committed t =>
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

/-! ### Coalescing never drops what the machine holds -/

theorem Entry.within_iff (x v : Entry) :
    x.within v = true ↔ x.slot = v.slot ∧ v.first ≤ x.first ∧ x.last ≤ v.last := by
  simp [Entry.within, and_assoc]

theorem Entry.within_refl (x : Entry) : x.within x = true := by simp [Entry.within_iff]

theorem Entry.within_trans {x y z : Entry} (h1 : x.within y = true) (h2 : y.within z = true) : x.within z = true := by
  rw [Entry.within_iff] at *
  obtain ⟨a1, b1, c1⟩ := h1
  obtain ⟨a2, b2, c2⟩ := h2
  exact ⟨a1.trans a2, Nat.le_trans b2 b1, Nat.le_trans c1 c2⟩

theorem Entry.within_merge {x v : Entry} (w : Entry) (h : x.within v = true) : x.within (v.merge w) = true := by
  rw [Entry.within_iff] at *
  obtain ⟨a, b, c⟩ := h
  refine ⟨a, ?_, ?_⟩ <;> simp only [Entry.merge] <;> omega

theorem Entry.within_merge_right {v w : Entry} (h : w.slot = v.slot) : w.within (v.merge w) = true := by
  rw [Entry.within_iff]; refine ⟨h, ?_, ?_⟩ <;> simp only [Entry.merge] <;> omega

theorem Entry.queue_slot {v w : Entry} (h : v.queue = w.queue) : v.slot = w.slot := by
  unfold Entry.queue at h
  split at h <;> split at h <;> simp only [Prod.mk.injEq] at h <;> exact h.1

/-- `x` is held by one of `l`'s wants. -/
def Holds (l : List Entry) (x : Entry) : Prop := ∃ v ∈ l, x.within v = true

theorem insertWant_holds (front : Bool) (l : List Entry) (e : Entry) {x : Entry} (hx : Holds l x) :
    Holds (insertWant front l e) x := by
  obtain ⟨v, hv, hxv⟩ := hx
  unfold insertWant
  split
  · refine ⟨if v.queue == e.queue then v.merge e else v, List.mem_map.mpr ⟨v, hv, rfl⟩, ?_⟩
    split
    · exact Entry.within_merge e hxv
    · exact hxv
  · split
    · exact ⟨v, List.mem_cons_of_mem _ hv, hxv⟩
    · exact ⟨v, List.mem_append_left _ hv, hxv⟩

theorem insertWant_holds_new (front : Bool) (l : List Entry) (e : Entry) : Holds (insertWant front l e) e := by
  unfold insertWant
  split
  · rename_i hany
    obtain ⟨v, hv, hq⟩ := List.any_eq_true.mp hany
    have hq' : v.queue = e.queue := by simpa using hq
    refine ⟨v.merge e, List.mem_map.mpr ⟨v, hv, by simp [hq']⟩, ?_⟩
    exact Entry.within_merge_right (Entry.queue_slot hq').symm
  · split
    · exact ⟨e, List.mem_cons_self, Entry.within_refl e⟩
    · exact ⟨e, List.mem_append_right _ (List.mem_singleton_self _), Entry.within_refl e⟩

/-- What the machine holds: a running request's range or a want's. -/
def State.holds (s : State) (x : Entry) : Prop := (∃ o ∈ s.running, x.within o.entry = true) ∨ Holds s.wanted x

theorem State.covers_iff (s : State) (x : Entry) : s.covers x = true ↔ s.holds x := by
  simp only [State.covers, Bool.or_eq_true, List.any_eq_true, State.holds, Holds]

theorem startOne_holds {s : State} {st : Stepped H} (h : s.startOne = some st) {x : Entry} (hx : s.holds x) :
    st.state.holds x := by
  unfold State.startOne at h
  split at h
  · split at h
    · rename_i e _
      cases h
      rcases hx with ⟨o, ho, hxo⟩ | ⟨v, hv, hxv⟩
      · exact Or.inl ⟨o, by simp [State.started, ho], hxo⟩
      · by_cases hve : v = e
        · subst hve
          exact Or.inl ⟨_, List.mem_append_right _ (List.mem_singleton_self _), hxv⟩
        · exact Or.inr ⟨v, List.mem_filter.mpr ⟨hv, by simpa using hve⟩, hxv⟩
    · simp at h
  · simp at h

theorem startAll_holds : ∀ (n : Nat) (s : State) {x : Entry}, s.holds x → (s.startAll n : Stepped H).state.holds x
  | 0, s, x, hx => hx
  | n + 1, s, x, hx => by
    unfold State.startAll
    split
    · rename_i st hst
      exact startAll_holds n st.state (startOne_holds hst hx)
    · exact hx

theorem start_holds {s : State} {x : Entry} (hx : s.holds x) : (s.start : Stepped H).state.holds x :=
  startAll_holds _ s hx

theorem enqueue_holds (s : State) (e : Entry) {x : Entry} (hx : s.holds x ∨ x.within e = true) :
    (s.enqueue e : Stepped H).state.holds x := by
  have h1 : ({ s with wanted := insertWant false s.wanted e } : State).holds x := by
    rcases hx with (⟨o, ho, hxo⟩ | hw) | hxe
    · exact Or.inl ⟨o, ho, hxo⟩
    · exact Or.inr (insertWant_holds false _ e hw)
    · obtain ⟨v, hv, hev⟩ := insertWant_holds_new false s.wanted e
      exact Or.inr ⟨v, hv, Entry.within_trans hxe hev⟩
  unfold State.enqueue
  split
  · exact h1
  · exact h1

theorem eq_of_tok {l : List Op} (hn : (l.map (·.token)).Nodup) {a b : Op} (ha : a ∈ l) (hb : b ∈ l)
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

theorem Entry.within_merge_of_right {x v w : Entry} (h : x.within w = true) (hs : w.slot = v.slot) :
    x.within (v.merge w) = true := by
  rw [Entry.within_iff] at *
  obtain ⟨a, b, c⟩ := h
  refine ⟨a.trans hs, ?_, ?_⟩ <;> simp only [Entry.merge] <;> omega

/-- A new entry leaves every entry the machine held held: coalescing never drops one (for a machine whose running
operations have distinct tokens, as every one the host runs: `ObLOn.nodup`). -/
theorem ob_added_covers (s : State) (hnd : (s.running.map (·.token)).Nodup) (e : Entry) {pull : Bool} {x : Entry}
    (hx : s.covers x = true) : (s.step (.added e pull) : Stepped H).state.covers x = true := by
  rw [State.covers_iff] at hx ⊢
  simp only [State.step, State.onAdded]
  split
  · exact hx
  · simp only [Stepped.andThen]
    refine start_holds ?_
    split
    · rename_i o hsup
      have ho := List.mem_of_find?_eq_some hsup
      have hslot : o.entry.slot = e.slot := by
        have := List.find?_some hsup; simp at this; exact this.1.1
      refine enqueue_holds _ _ ?_
      rcases hx with ⟨g, hg, hxg⟩ | hw
      · by_cases hgo : g.token = o.token
        · have hge : g = o := eq_of_tok hnd hg ho hgo
          subst hge
          exact Or.inr (Entry.within_merge_of_right hxg hslot)
        · exact Or.inl (Or.inl ⟨g, List.mem_filter.mpr ⟨hg, by simpa using hgo⟩, hxg⟩)
      · exact Or.inl (Or.inr hw)
    · exact enqueue_holds _ _ (Or.inl hx)

/-- A new entry is held afterwards: the machine has a want or a running request carrying it. -/
theorem ob_added_covers_new (s : State) (e : Entry) {pull : Bool} : (s.step (.added e pull) : Stepped H).state.covers e = true := by
  rw [State.covers_iff]
  simp only [State.step, State.onAdded]
  split
  · rename_i hc; rw [State.covers_iff] at hc; exact hc
  · simp only [Stepped.andThen]
    refine start_holds ?_
    split
    · rename_i o _
      exact enqueue_holds _ _ (Or.inr (Entry.within_merge o.entry (Entry.within_refl e)))
    · exact enqueue_holds _ _ (Or.inr (Entry.within_refl e))

/-! ### One request per slot, at most `limit` at once -/

/-- One request per slot, at most `limit` at once. -/
def State.slotsOk (s : State) : Prop := s.running.length ≤ limit ∧ (s.running.map (·.entry.slot)).Nodup

theorem slotsOk_sub {s s' : State} (hs : s.slotsOk) (h : s'.running.Sublist s.running) : s'.slotsOk :=
  ⟨Nat.le_trans h.length_le hs.1, hs.2.sublist (h.map _)⟩

theorem slotsOk_eq {s s' : State} (hs : s.slotsOk) (h : s'.running.map (·.entry.slot) = s.running.map (·.entry.slot)) :
    s'.slotsOk := by
  refine ⟨?_, by rw [h]; exact hs.2⟩
  have := congrArg List.length h; simp only [List.length_map] at this; rw [this]; exact hs.1

theorem startOne_slots {s : State} {st : Stepped H} (h : s.startOne = some st) (hs : s.slotsOk) : st.state.slotsOk := by
  unfold State.startOne at h
  split at h
  · rename_i hl
    split at h
    · rename_i e hn
      cases h
      have hr := List.find?_some hn
      simp only [State.ready, State.busy, Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false, beq_iff_eq] at hr
      refine ⟨by simp [State.started]; omega, ?_⟩
      simp only [State.started, List.map_append, List.map_cons, List.map_nil]
      refine List.nodup_append.mpr ⟨hs.2, by simp, ?_⟩
      intro a ha b hb hab
      simp only [List.mem_singleton] at hb; subst hb
      obtain ⟨g, hg, rfl⟩ := List.mem_map.mp ha
      exact hr.1.2 g hg hab
    · simp at h
  · simp at h

theorem startAll_slots : ∀ (n : Nat) (s : State), s.slotsOk → (s.startAll n : Stepped H).state.slotsOk
  | 0, s, hs => hs
  | n + 1, s, hs => by
    unfold State.startAll
    split
    · rename_i st hst
      exact startAll_slots n st.state (startOne_slots hst hs)
    · exact hs

theorem start_slots {s : State} (hs : s.slotsOk) : (s.start : Stepped H).state.slotsOk := startAll_slots _ s hs

theorem drop_slots {s : State} (hs : s.slotsOk) (t : Token) : (s.drop t).slotsOk := slotsOk_sub hs List.filter_sublist

theorem enqueue_slots {s : State} (hs : s.slotsOk) (e : Entry) : (s.enqueue e : Stepped H).state.slotsOk := by
  unfold State.enqueue
  split
  · exact slotsOk_sub hs (List.Sublist.refl _)
  · exact slotsOk_sub hs (List.Sublist.refl _)

theorem advance_slots {s : State} (hs : s.slotsOk) (o : Op) : (s.advance o).slotsOk := by
  refine slotsOk_eq hs ?_
  simp only [State.advance, List.map_map]
  congr 1; funext g; simp only [Function.comp]; split <;> rfl

/-- Every step keeps one request per slot and at most `limit` at once. -/
theorem ob_step_slots (s : State) (hs : s.slotsOk) (x : Input H) : (s.step x).state.slotsOk := by
  have filt : ∀ (s1 : State), s1.running.Sublist s.running → s1.slotsOk := fun s1 h => slotsOk_sub hs h
  cases x with
  | added e _ =>
    simp only [State.step, State.onAdded]
    split
    · exact hs
    · simp only [Stepped.andThen]
      refine start_slots ?_
      split
      · exact enqueue_slots (drop_slots hs _) _
      · exact enqueue_slots hs _
  | removed k =>
    simp only [State.step, State.onRemoved, Stepped.andThen]
    refine start_slots ?_
    split
    · split
      · exact filt _ (List.Sublist.refl _)
      · exact filt _ List.filter_sublist
    · exact filt _ (List.Sublist.refl _)
  | answered t a =>
    simp only [State.step]
    split
    · split
      · unfold State.onAnswer
        split
        · exact advance_slots hs _
        · split
          · exact advance_slots hs _
          · simp only [State.backOff, Stepped.andThen]; exact start_slots (filt _ List.filter_sublist)
      · exact hs
    · exact hs
  | committed t =>
    simp only [State.step]
    split
    · split
      · exact start_slots (filt _ List.filter_sublist)
      · exact hs
    · exact hs
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact start_slots (filt _ (List.Sublist.refl _))
    · exact hs

/-- The states the machine reaches from a fresh one, whatever its inputs. -/
inductive Reaches : State → Prop
  | initial : Reaches initial
  | step {s : State} (x : Input H) : Reaches s → Reaches (s.step x).state

/-- One request per slot and at most `limit` (3) at once, in every state the machine reaches (A2). -/
theorem ob_slots_always {s : State} (h : Reaches (H := H) s) : s.slotsOk := by
  induction h with
  | initial => exact ⟨by simp [initial, limit], by simp [initial]⟩
  | step x _ ih => exact ob_step_slots _ ih x

end SyncCore.Outbox
