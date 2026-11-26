import Proofs.Outbox.Machine
import Proofs.ReadState.Safety
import Model.OutboxWorld

/-!
The outbox's safety (M6b Task 3), mirroring M6a's read state:

- `ob_step_main`: an outbox step leaves the M3 world as it was; `ob_main_reachable`: the combined world's M3 part is
  reachable in the M3 world, so every M3 theorem holds of it.
- `ob_no_lost_change` (spec section 7, never trailing): in every reachable world every local change of a tag outside
  the background is in the outbox, reflected by the server, superseded, or definitely rejected; `ob_change_kept` is the
  stronger form the world keeps: every change, background or not, is in the outbox, reflected or rejected (nothing is
  ever dropped as superseded: the store does not coalesce).
- `ob_commit_removes_only_carried`: a commit removes from the operation logs only entries its request carried, by the
  host's record of the answer; `ob_server_grows`, `ob_rejected_grows`, `ob_changes_grow`: nothing the server took, the
  host logged as rejected, or the user changed is ever undone by a step.
- `ext_leaves_outbox`: the notification extension's steps leave the outbox as it was.

The invariant `ObInv` (`obInv_always`): every change is stored, reflected or rejected; every stored entry is a change;
every record of an answer the server took holds only entries the server has; nothing pending while the core is down.
The outbox's core runs exactly when the app's does (`OInv.link`).
-/

namespace Model

open SyncCore SyncCore.Outbox

/-! ### What steps never undo -/

/-- Nothing the server took, the host logged as rejected, or the user changed goes. -/
def ObGrows (w w' : OutboxWorld) : Prop :=
  (∀ c ∈ w.server, c ∈ w'.server) ∧ (∀ c ∈ w.rejected, c ∈ w'.rejected) ∧ (∀ c ∈ w.changes, c ∈ w'.changes)

theorem ObGrows.refl (w : OutboxWorld) : ObGrows w w := ⟨fun _ h => h, fun _ h => h, fun _ h => h⟩

theorem ObGrows.of_eq {w w' : OutboxWorld} (h1 : w'.server = w.server) (h2 : w'.rejected = w.rejected)
    (h3 : w'.changes = w.changes) : ObGrows w w' := by
  refine ⟨fun c h => ?_, fun c h => ?_, fun c h => ?_⟩
  · rw [h1]; exact h
  · rw [h2]; exact h
  · rw [h3]; exact h

theorem ob_feed_eq {w : OutboxWorld} {s : State} (hc : w.core = some s) (x : Input Token) :
    w.feed x = { w with core := some (s.step x).state, effects := w.effects ++ (s.step x).effects.toList } := by
  unfold OutboxWorld.feed; rw [hc]

/-- Feeding the machine changes only its state and the effects to perform. -/
theorem ob_feed_shape (w : OutboxWorld) (x : Input Token) :
    ∃ core effects, w.feed x = { w with core, effects } ∧ (core.isSome = w.core.isSome) := by
  unfold OutboxWorld.feed
  split
  · rename_i core heq; exact ⟨_, _, rfl, by rw [heq]; rfl⟩
  · exact ⟨w.core, w.effects, rfl, rfl⟩

/-- The commit of request `r`: by a record of its answer, or nothing but its end. -/
theorem ob_commit_cases (w : OutboxWorld) (t r : Token) :
    (∃ p ok, (r, p, ok) ∈ w.answered ∧
      w.commitRequest t r = { w with stored := w.stored.filter (fun x => !p.contains x),
                                      rejected := if ok then w.rejected else w.rejected ++ p,
                                      answered := w.answered.filter (·.1 != r), inbox := w.inbox ++ [.committed t] }) ∨
    w.commitRequest t r = { w with inbox := w.inbox ++ [.committed t] } := by
  unfold OutboxWorld.commitRequest
  split
  · rename_i a p ok hf
    left
    have hm := List.mem_reverse.mp (List.mem_of_find?_eq_some hf)
    have ha : a = r := by simpa using List.find?_some hf
    subst ha
    exact ⟨p, ok, hm, rfl⟩
  · right; rfl

theorem ob_perform_core (w : OutboxWorld) (e : Effect Token) : (w.performEffect e).core = w.core := by
  cases e with
  | commit t r p =>
    simp only [OutboxWorld.performEffect]
    rcases ob_commit_cases w t r with ⟨_, _, _, h⟩ | h <;> rw [h]
  | _ => rfl

theorem ob_perform_grows (w : OutboxWorld) (e : Effect Token) : ObGrows w (w.performEffect e) := by
  cases e with
  | commit t r p =>
    simp only [OutboxWorld.performEffect]
    rcases ob_commit_cases w t r with ⟨p', ok, _, h⟩ | h <;> rw [h]
    · refine ⟨fun c h => h, fun c h => ?_, fun c h => h⟩
      split
      · exact h
      · exact List.mem_append_left _ h
    · exact ObGrows.refl _
  | _ => exact ObGrows.refl _

theorem ob_next_grows {w w' : OutboxWorld} {c : ObChoice} (h : w.next c = some w') : ObGrows w w' := by
  cases c with
  | perform i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    exact ob_perform_grows { w with effects := w.effects.eraseIdx i } e
  | answer i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    exact ⟨fun c h => List.mem_append_left _ h, fun c h => h, fun c h => h⟩
  | fail i | reject i | fire i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ObGrows.refl _
  | deliver i =>
    simp only [OutboxWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      obtain ⟨_, _, he, _⟩ := ob_feed_shape { w with inbox := w.inbox.eraseIdx i } x
      rw [he]; exact ObGrows.refl _
    · cases h
  | want i =>
    simp only [OutboxWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h
        obtain ⟨_, _, he, _⟩ := ob_feed_shape w (.added _ _)
        rw [he]; exact ObGrows.refl _
    · cases h
  | change k pull =>
    simp only [OutboxWorld.next, Option.some.injEq] at h
    subst h
    exact ⟨fun c h => h, fun c h => h, fun c h => List.mem_append_left _ h⟩

theorem ob_afterMain_grows (w : OutboxWorld) (main : World) (c : Choice) : ObGrows w (w.afterMain main c) := by
  unfold OutboxWorld.afterMain
  split <;> (try split) <;> exact ObGrows.refl _

theorem ob_step_grows {w w' : OWorld} (h : OStep w w') : ObGrows w.ob w'.ob := by
  obtain ⟨c, hc⟩ := h
  cases c with
  | main c =>
    simp only [OWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨_, _, rfl⟩ := hc
    exact ob_afterMain_grows _ _ c
  | ob c =>
    simp only [OWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨_, hn, rfl⟩ := hc
    exact ob_next_grows hn

/-! ### The invariant -/

structure ObInv (w : OutboxWorld) : Prop where
  kept : ∀ c ∈ w.changes, c ∈ w.stored ∨ c ∈ w.server ∨ c ∈ w.rejected
  stored : ∀ e ∈ w.stored, e ∈ w.changes
  records : ∀ r ∈ w.answered, r.2.2 = true → ∀ x ∈ r.2.1, x ∈ w.server
  off : w.core = none → w.effects = [] ∧ w.requests = [] ∧ w.answered = [] ∧ w.inbox = [] ∧ w.timers = []

theorem ObInv.core_some {w : OutboxWorld} (hi : ObInv w)
    (hne : w.effects ≠ [] ∨ w.requests ≠ [] ∨ w.timers ≠ []) : ∃ s, w.core = some s := by
  cases hc : w.core with
  | none =>
    obtain ⟨h1, h2, _, _, h5⟩ := hi.off hc
    rcases hne with h | h | h <;> exact absurd ‹_› h
  | some s => exact ⟨s, rfl⟩

/-- A world with the same logs, server and ghosts, its records a part of `w`'s and its core running, keeps the
invariant. -/
theorem ObInv.sub {w w' : OutboxWorld} (hi : ObInv w) (hs : w'.stored = w.stored) (hsv : w'.server = w.server)
    (hr : w'.rejected = w.rejected) (hch : w'.changes = w.changes) (ha : ∀ r ∈ w'.answered, r ∈ w.answered)
    (hc : w'.core.isSome = true) : ObInv w' where
  kept := by rw [hs, hsv, hr, hch]; exact hi.kept
  stored := by rw [hs, hch]; exact hi.stored
  records := fun r h hok => by rw [hsv]; exact hi.records r (ha r h) hok
  off := fun h => by rw [h] at hc; cases hc

theorem ObInv.commit {w : OutboxWorld} (hi : ObInv w) (hc : w.core.isSome = true) (t r : Token) :
    ObInv (w.commitRequest t r) := by
  rcases ob_commit_cases w t r with ⟨p, ok, hm, h⟩ | h <;> rw [h]
  · refine { kept := fun c hch => ?_, stored := fun e he => hi.stored e (List.mem_filter.mp he).1,
             records := fun q hq hok => hi.records q (List.mem_filter.mp hq).1 hok, off := fun h => by
               simp only at h; rw [h] at hc; cases hc }
    rcases hi.kept c hch with hs | hs | hs
    · by_cases hp : p.contains c = true
      · have hcp : c ∈ p := by simpa using hp
        cases hok : ok
        · right; right; simp only [Bool.false_eq_true, ite_false]; exact List.mem_append_right _ hcp
        · right; left; exact hi.records _ hm hok c hcp
      · left; exact List.mem_filter.mpr ⟨hs, by simpa using hp⟩
    · right; left; exact hs
    · right; right; simp only; split
      · exact hs
      · exact List.mem_append_left _ hs
  · exact hi.sub rfl rfl rfl rfl (fun _ h => h) hc

theorem ObInv.feed {w : OutboxWorld} (hi : ObInv w) (x : Input Token) (hc : w.core.isSome = true) :
    ObInv (w.feed x) := by
  obtain ⟨core, effects, he, hs⟩ := ob_feed_shape w x
  rw [he]; exact hi.sub rfl rfl rfl rfl (fun _ h => h) (by simp only; rw [hs]; exact hc)

theorem ObInv.next {w w' : OutboxWorld} (hi : ObInv w) {c : ObChoice} (h : w.next c = some w') : ObInv w' := by
  have someOf : ∀ (hne : w.effects ≠ [] ∨ w.requests ≠ [] ∨ w.timers ≠ []), w.core.isSome = true := fun hne => by
    obtain ⟨s, hs⟩ := hi.core_some hne; rw [hs]; rfl
  cases c with
  | perform i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hc := someOf (Or.inl (ne_nil_of_get? he))
    have hi' : ObInv { w with effects := w.effects.eraseIdx i } := hi.sub rfl rfl rfl rfl (fun _ h => h) hc
    cases e with
    | commit t r p => exact hi'.commit hc t r
    | send t e => exact hi'.sub rfl rfl rfl rfl (fun _ h => h) hc
    | startTimer t ms => exact hi'.sub rfl rfl rfl rfl (fun _ h => h) hc
    | cancel t => exact hi'.sub rfl rfl rfl rfl (fun _ h => h) hc
  | answer i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    have hc := someOf (Or.inr (Or.inl (ne_nil_of_get? hr)))
    refine { kept := fun c hch => ?_, stored := hi.stored, records := fun q hq hok x hx => ?_,
             off := fun h => by simp only [OutboxWorld.answerRequest] at h; rw [h] at hc; cases hc }
    · rcases hi.kept c hch with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl (List.mem_append_left _ h))
      · exact Or.inr (Or.inr h)
    · simp only [OutboxWorld.answerRequest, List.mem_append, List.mem_singleton] at hq ⊢
      rcases hq with hq | rfl
      · exact Or.inl (hi.records q hq hok x hx)
      · exact Or.inr hx
  | fail i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    exact hi.sub rfl rfl rfl rfl (fun _ h => h) (someOf (Or.inr (Or.inl (ne_nil_of_get? hr))))
  | reject i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    have hc := someOf (Or.inr (Or.inl (ne_nil_of_get? hr)))
    refine { kept := hi.kept, stored := hi.stored, records := fun q hq hok => ?_,
             off := fun h => by simp only [OutboxWorld.rejectRequest] at h; rw [h] at hc; cases hc }
    simp only [OutboxWorld.rejectRequest, List.mem_append, List.mem_singleton] at hq
    rcases hq with hq | rfl
    · exact hi.records q hq hok
    · cases hok
  | deliver i =>
    simp only [OutboxWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact (hi.sub rfl rfl rfl rfl (fun _ h => h) hsome : ObInv { w with inbox := w.inbox.eraseIdx i }).feed x hsome
    · cases h
  | fire i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    exact hi.sub rfl rfl rfl rfl (fun _ h => h) (someOf (Or.inr (Or.inr (ne_nil_of_get? ht))))
  | want i =>
    simp only [OutboxWorld.next] at h
    split at h
    · rename_i core _ hcore _
      split at h
      · cases h
      · cases h; exact hi.feed _ (by rw [hcore]; rfl)
    · cases h
  | change k pull =>
    simp only [OutboxWorld.next, Option.some.injEq] at h
    subst h
    refine { kept := fun c hch => ?_, stored := fun e he => ?_, records := hi.records, off := hi.off }
    · simp only [OutboxWorld.change, List.mem_append, List.mem_singleton] at hch ⊢
      rcases hch with hch | rfl
      · rcases hi.kept c hch with h | h | h
        · exact Or.inl (Or.inl h)
        · exact Or.inr (Or.inl h)
        · exact Or.inr (Or.inr h)
      · exact Or.inl (Or.inr rfl)
    · simp only [OutboxWorld.change, List.mem_append, List.mem_singleton] at he ⊢
      rcases he with he | rfl
      · exact Or.inl (hi.stored e he)
      · exact Or.inr rfl

theorem ObInv.killed {w : OutboxWorld} (hi : ObInv w) : ObInv w.killed where
  kept := hi.kept
  stored := hi.stored
  records := by simp [OutboxWorld.killed]
  off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem ObInv.launched {w : OutboxWorld} (hi : ObInv w) : ObInv w.launched where
  kept := hi.kept
  stored := hi.stored
  records := hi.records
  off := fun h => by cases h

theorem ObInv.afterMain {w : OutboxWorld} (hi : ObInv w) (main : World) (c : Choice) :
    ObInv (w.afterMain main c) := by
  unfold OutboxWorld.afterMain
  split
  · exact hi.killed
  · split
    · exact hi.launched
    · exact hi
  · split
    · exact hi.launched
    · exact hi
  · exact hi

theorem ob_next_core_isSome {w w' : OutboxWorld} {c : ObChoice} (h : w.next c = some w') :
    w'.core.isSome = w.core.isSome := by
  cases c with
  | perform i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    rw [ob_perform_core]
  | answer i | fail i | reject i | fire i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h; rfl
  | deliver i =>
    simp only [OutboxWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      obtain ⟨_, _, he, hs⟩ := ob_feed_shape { w with inbox := w.inbox.eraseIdx i } x
      rw [he]; exact hs
    · cases h
  | want i =>
    simp only [OutboxWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h
        obtain ⟨_, _, he, hs⟩ := ob_feed_shape w (.added _ _)
        rw [he]; exact hs
    · cases h
  | change k pull =>
    simp only [OutboxWorld.next, Option.some.injEq] at h
    subst h; rfl

/-- An outbox step leaves the M3 world as it was. -/
theorem ob_step_main {w w' : OWorld} {c : ObChoice} (h : w.next (.ob c) = some w') : w'.main = w.main := by
  simp only [OWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨_, _, rfl⟩ := h; rfl

theorem ob_main_reachable {w : OWorld} (h : OReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit hn hd hc =>
    exact Reachable.initial shape baseDate limits policy ptsTotalLimit hn hd hc
  | fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc =>
    exact Reachable.fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [OWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      exact Reachable.step ih (Step.next c hm)
    | ob c => rw [ob_step_main hc]; exact ih

/-- The outbox's invariant, and its core running exactly when the app's does and the store has a state (M8a). -/
structure OInv (w : OWorld) : Prop where
  ob : ObInv w.ob
  link : w.ob.core.isSome = (w.main.core.isSome && w.main.store.state.isSome)

theorem OInv.step {w w' : OWorld} (ti : OInv w) (inv : Proofs.Inv w.main) (hs : OStep w w') : OInv w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [OWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    refine ⟨ti.ob.afterMain w.main c, ?_⟩
    by_cases hk : c = .kill
    · subst hk
      simp only [World.next] at hm
      split at hm
      · cases hm; simp [OutboxWorld.afterMain, OutboxWorld.killed, World.killed]
      · cases hm
    · by_cases hl : c = .launch
      · subst hl
        simp only [World.next] at hm
        split at hm
        · rename_i hnone'
          cases hm
          have hcn : w.ob.core = none := by
            have := ti.link; rw [Option.isNone_iff_eq_none.mp hnone'] at this; simpa using this
          by_cases hst : w.main.store.state.isSome = true
          · simp [OutboxWorld.afterMain, OutboxWorld.launched, launched_core_isSome, Proofs.launched_store, hst]
          · simp [OutboxWorld.afterMain, hcn, Proofs.launched_store, hst]
        · cases hm
      · by_cases hfl : ∃ i, c = .commitFirstLaunch i
        · obtain ⟨i, rfl⟩ := hfl
          obtain ⟨hx, hwr, hskip⟩ := commitFirstLaunch_state hm
          have hcore' := commitFirstLaunch_core hm
          by_cases hn : w.main.store.state = none
          · have hcm : w.main.core.isSome = true := by
              cases hco : w.main.core with
              | some _ => rfl
              | none => have := (inv.resets.firstIdle hco).2; rw [this] at hx; simp at hx
            simp [OutboxWorld.afterMain, OutboxWorld.launched, hx, hn, hcore', hcm, hwr hn]
          · have hafter : w.ob.afterMain w.main (.commitFirstLaunch i) = w.ob := by
              simp [OutboxWorld.afterMain, hn]
            simp only; rw [hafter, hcore', hskip hn]; exact ti.link
        · have hcore : (w.ob.afterMain w.main c).core = w.ob.core := by
            unfold OutboxWorld.afterMain
            split
            · exact absurd rfl hk
            · exact absurd rfl hl
            · exact absurd ⟨_, rfl⟩ hfl
            · rfl
          simp only; rw [hcore, next_link inv hm hk hl (fun i h => hfl ⟨i, h⟩)]; exact ti.link
  | ob c =>
    simp only [OWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ob, hob, rfl⟩ := hc
    exact ⟨ti.ob.next hob, by simp only; rw [ob_next_core_isSome hob]; exact ti.link⟩

theorem oInv_always {w : OWorld} (h : OReachable w) : OInv w := by
  induction h with
  | initial =>
    exact { ob := { kept := by simp, stored := by simp, records := by simp, off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩ },
            link := by simp [World.initial] }
  | fresh =>
    exact { ob := { kept := by simp, stored := by simp, records := by simp, off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩ },
            link := by simp [World.fresh, World.initial] }
  | step hr hs ih => exact ih.step (Proofs.inv_of_reachable (ob_main_reachable hr)) hs

theorem obInv_always {w : OWorld} (h : OReachable w) : ObInv w.ob := (oInv_always h).ob

/-- The outbox's machine has not started while the store has no state (M8a). -/
theorem ob_silent_before_state {w : OWorld} (h : OReachable w) : w.main.store.state = none → w.ob.core = none := by
  intro hn; have := (oInv_always h).link; rw [hn] at this; simpa using this

/-! ### The theorems -/

/-- In every reachable world every change, of any tag, is still in the operation logs, reflected by the server, or
ended by a definite answer: nothing is dropped, superseded or not. -/
theorem ob_change_kept {w : OWorld} (h : OReachable w) :
    ∀ c ∈ w.ob.changes, w.ob.inOutbox c ∨ w.ob.serverReflects c ∨ w.ob.definitelyRejected c :=
  (obInv_always h).kept

/-- `no_lost_change` (spec section 7): in every reachable world, every local change is in the outbox, reflected by
the server, superseded by a newer change of its slot, or definitely rejected. -/
theorem ob_no_lost_change {w : OWorld} (h : OReachable w) :
    ∀ c ∈ w.ob.localChanges, w.ob.inOutbox c ∨ w.ob.serverReflects c ∨ w.ob.superseded c ∨ w.ob.definitelyRejected c := by
  intro c hc
  rcases ob_change_kept h c (List.mem_filter.mp hc).1 with h1 | h1 | h1
  · exact Or.inl h1
  · exact Or.inr (Or.inl h1)
  · exact Or.inr (Or.inr (Or.inr h1))

/-- Every stored entry is a local change (the operation logs hold nothing else). -/
theorem ob_stored_changes {w : OWorld} (h : OReachable w) : ∀ e ∈ w.ob.stored, e ∈ w.ob.changes :=
  (obInv_always h).stored

/-- No step undoes what the server took. -/
theorem ob_server_grows {w w' : OWorld} (h : OStep w w') : ∀ c ∈ w.ob.server, c ∈ w'.ob.server := (ob_step_grows h).1

/-- No step undoes a definite answer the host logged. -/
theorem ob_rejected_grows {w w' : OWorld} (h : OStep w w') : ∀ c ∈ w.ob.rejected, c ∈ w'.ob.rejected :=
  (ob_step_grows h).2.1

/-- No step undoes a local change. -/
theorem ob_changes_grow {w w' : OWorld} (h : OStep w w') : ∀ c ∈ w.ob.changes, c ∈ w'.ob.changes :=
  (ob_step_grows h).2.2

/-- A commit removes from the operation logs only entries its request carried, by the host's record of the answer. -/
theorem ob_commit_removes_only_carried (w : OutboxWorld) (t r : Token) (p : Plan Token) :
    ∀ x ∈ w.stored, x ∉ (w.performEffect (.commit t r p)).stored → ∃ q ∈ w.answered, q.1 = r ∧ x ∈ q.2.1 := by
  intro x hx hgone
  simp only [OutboxWorld.performEffect] at hgone
  rcases ob_commit_cases w t r with ⟨p', ok, hm, h⟩ | h <;> rw [h] at hgone
  · refine ⟨(r, p', ok), hm, rfl, Classical.byContradiction fun hn => ?_⟩
    exact hgone (List.mem_filter.mpr ⟨hx, by simpa using hn⟩)
  · exact (hgone hx).elim

/-- No step but a commit removes an entry from the operation logs. -/
theorem ob_only_commits_remove {w w' : OutboxWorld} {c : ObChoice} (h : w.next c = some w')
    (hc : ∀ i t r p, c = .perform i → w.effects[i]? ≠ some (.commit t r p)) : ∀ x ∈ w.stored, x ∈ w'.stored := by
  intro x hx
  cases c with
  | perform i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e with
    | commit t r p => exact absurd he (hc i t r p rfl)
    | _ => exact hx
  | answer i | fail i | reject i | fire i =>
    simp only [OutboxWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h; exact hx
  | deliver i =>
    simp only [OutboxWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨y, _, rfl⟩ := h
      obtain ⟨_, _, he, _⟩ := ob_feed_shape { w with inbox := w.inbox.eraseIdx i } y
      rw [he]; exact hx
    · cases h
  | want i =>
    simp only [OutboxWorld.next] at h
    split at h
    · split at h
      · cases h
      · cases h
        obtain ⟨_, _, he, _⟩ := ob_feed_shape w (.added _ _)
        rw [he]; exact hx
    · cases h
  | change k pull =>
    simp only [OutboxWorld.next, Option.some.injEq] at h
    subst h; exact List.mem_append_left _ hx

/-- The notification extension's steps leave the outbox as it was. -/
theorem ext_leaves_outbox (ob : OutboxWorld) (main : World) :
    ∀ c ∈ [Choice.extLaunch, .extKill], ob.afterMain main c = ob := by
  intro c hc; simp at hc; rcases hc with rfl | rfl <;> rfl

end Model
