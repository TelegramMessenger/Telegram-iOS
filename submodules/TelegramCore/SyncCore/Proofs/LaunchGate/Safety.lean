import Model.LaunchGate

/-!
The launch gate's theorems (launch sync time, Part 3), over every state the model reaches:
- `lg_no_interference`: while the gate is closed a packet carries no query but leads and binds, and asks for salts
  only without a valid one;
- `lg_lead_first`: while it is closed, a packet sent under a bound key and a valid salt with a lead queued carries it;
- `lg_one_round_trip`: a packet that sends a lead again does so only after a deviation since its previous send (a bad
  salt, a time notice, a key change, an error the engine resolves by sending it again, a lost connection), so otherwise
  the lead's answer can come only in reply to its first packet;
- `lg_opens_only`: the gate opens only at the last open lead's answer or cancel, the timeout once a lead went out, or
  the wait with no lead marked.
The first three follow from `Inv`: every packet good, and every lead queued again after a send deviated since.
-/

namespace Model.LaunchGate

def PacketGood (p : Packet) : Prop :=
  (p.gateClosed = true → (∀ q ∈ p.queries, q.lead = true ∨ q.bind = true) ∧
      (p.futureSalts = true → p.saltValid = false)) ∧
    (p.gateClosed = true → p.bound = true → p.saltValid = true → p.leadQueued = true → p.carriesLead = true) ∧
    (p.resentLead = true → p.deviated = true)

def EntryGood (e : Entry) : Prop := e.phase = .queued → e.q.lead = true → 0 < e.sends → e.deviated = true

def Inv (s : State) : Prop := (∀ p ∈ s.packets, PacketGood p) ∧ ∀ e ∈ s.entries, EntryGood e

theorem mem_order {l : List Entry} {e : Entry} : e ∈ order l ↔ e ∈ l := by
  simp only [order, List.mem_append, List.mem_filter]
  cases e.q.bind <;> cases e.q.lead <;> simp

theorem mem_picked {s : State} {e : Entry} (h : e ∈ s.picked) :
    e ∈ s.entries ∧ e.phase = .queued ∧ s.admits e.q = true ∧ s.saltValid = true := by
  unfold State.picked at h
  split at h
  · rw [mem_order, List.mem_filter] at h
    obtain ⟨hq, ha⟩ := h
    simp only [State.queued, List.mem_filter, beq_iff_eq] at hq
    exact ⟨hq.1, hq.2, ha, by assumption⟩
  · simp at h

theorem packetOf_good {s : State} (hE : ∀ e ∈ s.entries, EntryGood e) (fs : Bool) : PacketGood (s.packetOf fs) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hc
    simp only [State.packetOf] at hc ⊢
    refine ⟨?_, ?_⟩
    · intro q hq
      simp only [List.mem_map] at hq
      obtain ⟨e, he, rfl⟩ := hq
      have ha := (mem_picked he).2.2.1
      simp only [State.admits, hc, Bool.and_eq_true, Bool.or_eq_true, Bool.not_true] at ha
      rcases ha.2 with (h | h) | h
      · exact Or.inr h
      · exact Or.inl h
      · exact absurd h (by decide)
    · intro hf
      simp only [hc, Bool.and_eq_true, Bool.or_eq_true, Bool.not_true] at hf
      rcases hf.2 with h | h
      · simpa using h
      · exact absurd h (by decide)
  · intro hc hb hs hl
    simp only [State.packetOf] at hc hb hs hl ⊢
    rw [List.any_eq_true] at hl ⊢
    obtain ⟨e, he, hlead⟩ := hl
    refine ⟨e, ?_, hlead⟩
    unfold State.picked
    simp only [hs, ite_true, mem_order, List.mem_filter]
    refine ⟨he, ?_⟩
    simp [State.admits, hb, hlead]
  · intro _
    simp only [State.packetOf, List.all_eq_true]
    intro e he
    obtain ⟨hmem, hq, _, _⟩ := mem_picked he
    have := hE e hmem
    unfold EntryGood at this
    cases hl : e.q.lead <;> cases hd : e.deviated <;> simp_all

theorem entryGood_requeue {e : Entry} (h : EntryGood e) : EntryGood e.requeue := by
  unfold Entry.requeue
  split
  · intro _ _ _; rfl
  · exact h

theorem entryGood_finish (e : Entry) : EntryGood e.finish := by
  intro h; simp [Entry.finish] at h

theorem entryGood_send (e : Entry) : EntryGood e.send := by
  intro h; simp [Entry.send] at h

theorem entryGood_fresh (i : Nat) (l b : Bool) : EntryGood (Entry.fresh i l b) := by
  intro _ _ h; simp [Entry.fresh] at h

theorem entries_map {l : List Entry} (h : ∀ e ∈ l, EntryGood e) {f : Entry → Entry}
    (hf : ∀ e, EntryGood e → EntryGood (f e)) : ∀ e ∈ l.map f, EntryGood e := by
  intro e he
  simp only [List.mem_map] at he
  obtain ⟨x, hx, rfl⟩ := he
  exact hf x (h x hx)

theorem inv_mapAt {s : State} (h : Inv s) (i : Nat) {f : Entry → Entry} (hf : ∀ e, EntryGood e → EntryGood (f e)) :
    Inv (s.mapAt i f) := by
  refine ⟨h.1, entries_map h.2 ?_⟩
  intro e he
  split
  · exact hf e he
  · exact he

theorem inv_requeueAll {s : State} (h : Inv s) : Inv s.requeueAll :=
  ⟨h.1, entries_map h.2 fun _ he => entryGood_requeue he⟩

theorem inv_append {s : State} (h : Inv s) (l b : Bool) : Inv (s.append l b) := by
  refine ⟨h.1, ?_⟩
  intro e he
  simp only [State.append, List.mem_append, List.mem_singleton] at he
  rcases he with he | rfl
  · exact h.2 e he
  · exact entryGood_fresh _ _ _

theorem inv_with_gate {s : State} (h : Inv s) (g : Gate) : Inv { s with gate := g } := h

theorem inv_endRound {s : State} (h : Inv s) (i : Nat) (why : Opened) : Inv (s.endRound i why) := by
  unfold State.endRound
  split
  · exact inv_mapAt h i fun e _ => entryGood_finish e
  · exact inv_mapAt h i fun e _ => entryGood_finish e

theorem inv_flush {s : State} (h : Inv s) (fs : Bool) : Inv (s.flush fs) := by
  unfold State.flush
  split
  · exact h
  · refine ⟨?_, ?_⟩
    · intro p hp
      simp only [List.mem_append, List.mem_singleton] at hp
      rcases hp with hp | rfl
      · exact h.1 p hp
      · exact packetOf_good h.2 fs
    · refine entries_map h.2 ?_
      intro e he
      split
      · exact entryGood_send e
      · exact he

theorem inv_initial : Inv State.initial := ⟨by simp [State.initial], by simp [State.initial]⟩

theorem inv_step {s : State} (h : Inv s) (e : Event) : Inv (s.step e) := by
  cases e with
  | hostSend lead =>
    simp only [State.step]
    split
    · exact inv_with_gate (inv_append h true false) _
    · exact inv_append h lead false
  | cancel i =>
    simp only [State.step]
    split
    · exact inv_endRound h i _
    · exact h
  | connect => exact h
  | disconnect => exact inv_requeueAll h
  | flush fs => exact inv_flush h fs
  | answer i ends =>
    simp only [State.step]
    split
    · exact h
    · split
      · exact inv_endRound h i _
      · exact inv_mapAt h i fun _ he => entryGood_requeue he
  | expiredKey i =>
    simp only [State.step]
    split
    · exact inv_append (inv_mapAt h i fun _ he => entryGood_requeue he) false true
    · exact h
  | badSalt i => exact inv_mapAt h i fun _ he => entryGood_requeue he
  | badTime i => exact inv_mapAt h i fun _ he => entryGood_requeue he
  | saltsExpire => exact h
  | saltsArrive => exact h
  | keyChange => exact inv_append (inv_requeueAll h) false true
  | bindAnswered =>
    simp only [State.step]
    split
    · refine ⟨h.1, entries_map h.2 ?_⟩
      intro e he
      split
      · exact entryGood_finish e
      · exact he
    · exact h
  | leadTimeout =>
    simp only [State.step]
    split
    · exact h
    · exact h
  | leadWait =>
    simp only [State.step]
    split
    · exact h
    · exact h

theorem inv_of_reachable (h : Reachable s) : Inv s := by
  induction h with
  | initial => exact inv_initial
  | step _ ih => exact inv_step ih _

theorem lg_no_interference (h : Reachable s) : ∀ p ∈ s.packets, p.gateClosed = true →
    (∀ q ∈ p.queries, q.lead = true ∨ q.bind = true) ∧ (p.futureSalts = true → p.saltValid = false) :=
  fun p hp => ((inv_of_reachable h).1 p hp).1

theorem lg_lead_first (h : Reachable s) : ∀ p ∈ s.packets, p.gateClosed = true → p.bound = true →
    p.saltValid = true → p.leadQueued = true → p.carriesLead = true :=
  fun p hp => ((inv_of_reachable h).1 p hp).2.1

theorem lg_one_round_trip (h : Reachable s) : ∀ p ∈ s.packets, p.resentLead = true → p.deviated = true :=
  fun p hp => ((inv_of_reachable h).1 p hp).2.2

theorem gate_mapAt (s : State) (i : Nat) (f : Entry → Entry) : (s.mapAt i f).gate = s.gate := rfl
theorem gate_append (s : State) (l b : Bool) : (s.append l b).gate = s.gate := rfl
theorem gate_requeueAll (s : State) : s.requeueAll.gate = s.gate := rfl

theorem gate_flush (s : State) (fs : Bool) : (s.flush fs).gate = s.gate := by
  unfold State.flush
  split <;> rfl

theorem endRound_opens {s : State} (h : s.gate.isClosed = true) (h' : (s.endRound i why).gate.isClosed = false) :
    s.isLead i = true ∧ (s.mapAt i Entry.finish).leadsEnded = true := by
  unfold State.endRound at h'
  split at h'
  · rename_i hc
    simp only [Bool.and_eq_true] at hc
    exact ⟨hc.1.2, hc.2⟩
  · rw [gate_mapAt, h] at h'
    exact absurd h' (by decide)

theorem lg_opens_only {s : State} {e : Event} (h : s.gate.isClosed = true)
    (h' : (s.step e).gate.isClosed = false) : s.opensBy e = true := by
  cases e with
  | hostSend lead =>
    simp only [State.step] at h'
    split at h'
    · simp [Gate.isClosed] at h'
    · rw [gate_append, h] at h'; exact absurd h' (by decide)
  | cancel i =>
    simp only [State.step] at h'
    split at h'
    · obtain ⟨h1, h2⟩ := endRound_opens h h'
      simp [State.opensBy, h1, h2]
    · rw [h] at h'; exact absurd h' (by decide)
  | connect => simp only [State.step] at h'; rw [h] at h'; exact absurd h' (by decide)
  | disconnect =>
    simp only [State.step] at h'; rw [gate_requeueAll, h] at h'; exact absurd h' (by decide)
  | flush fs => simp only [State.step] at h'; rw [gate_flush, h] at h'; exact absurd h' (by decide)
  | answer i ends =>
    simp only [State.step] at h'
    split at h'
    · rw [h] at h'; exact absurd h' (by decide)
    · split at h'
      · rename_i hends
        subst hends
        obtain ⟨h1, h2⟩ := endRound_opens h h'
        simp [State.opensBy, h1, h2]
      · rw [gate_mapAt, h] at h'; exact absurd h' (by decide)
  | expiredKey i =>
    simp only [State.step] at h'
    split at h'
    · rw [gate_append, gate_mapAt, h] at h'; exact absurd h' (by decide)
    · rw [h] at h'; exact absurd h' (by decide)
  | badSalt i => simp only [State.step] at h'; rw [gate_mapAt, h] at h'; exact absurd h' (by decide)
  | badTime i => simp only [State.step] at h'; rw [gate_mapAt, h] at h'; exact absurd h' (by decide)
  | saltsExpire => simp only [State.step] at h'; rw [h] at h'; exact absurd h' (by decide)
  | saltsArrive => simp only [State.step] at h'; rw [h] at h'; exact absurd h' (by decide)
  | keyChange =>
    simp only [State.step] at h'; rw [gate_append, gate_requeueAll, h] at h'; exact absurd h' (by decide)
  | bindAnswered =>
    simp only [State.step] at h'
    split at h'
    · rw [h] at h'; exact absurd h' (by decide)
    · rw [h] at h'; exact absurd h' (by decide)
  | leadTimeout =>
    simp only [State.step] at h'
    split at h'
    · rename_i hc
      simp only [Bool.and_eq_true] at hc
      simp [State.opensBy, hc.2]
    · rw [h] at h'; exact absurd h' (by decide)
  | leadWait =>
    simp only [State.step] at h'
    split at h'
    · rename_i hc
      simp only [Bool.and_eq_true] at hc
      simp [State.opensBy, hc.2]
    · rw [h] at h'; exact absurd h' (by decide)

end Model.LaunchGate
