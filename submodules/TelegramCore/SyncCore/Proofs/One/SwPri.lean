import Proofs.One.Kept

/-!
The one world's glue holds only the priority machine's work (phase C4c, Task 7): its inbox holds only the priority
machine's inputs and its timers only the priority machine's, and the refresh machine never launches. So the inbox's head
always runs (`SyncWorld.runsPriority`), and what fires is the priority machine's. With `RInv` (the cap's invariant,
`Released.lean`) and `LH` (the first launch's hold only beside the priority machine's), it is the hold's invariant of
every reachable world (`sw_hold_always`, `SwHold.lean`).
-/

namespace Proofs

open Model SyncCore SyncCore.One

variable {H : Type}

/-! ### The refresh machine is never launched -/

theorem gate_rl (s : One.State H) (x : Sync.Input H) (tag : Option H) :
    (s.gate x tag).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.gate; split
  · rfl
  · split <;> rfl

theorem holdPost_rl (s : One.State H) (x : Sync.Input H) :
    (s.holdPost x).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.holdPost
  split <;> (try split) <;> (try split) <;> rfl

theorem post_rl (s : One.State H) (x : Sync.Input H) (tag : Option H) :
    (s.post x tag).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.post
  have hf := holdPost_rl s x
  revert hf
  cases s.holdPost x with
  | consumed s' => intro hf; exact hf
  | pass s' => intro hf; simp only [HoldRule.state] at hf; rw [gate_rl]; exact hf

theorem fireResume_rl (s : One.State H) : s.fireResume.state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.fireResume
  split
  · split
    · dsimp only; split
      · rw [post_rl]
      · rfl
    · rfl
  · rfl

theorem fire_rl (s : One.State H) : s.fire.state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.fire
  simp only [One.Stepped.then]
  rw [fireResume_rl]
  unfold One.State.fireAll
  exact foldl_field (fun t : One.State H => t.glue.refreshLaunched) _ _
    (fun acc t => by simp only [One.Stepped.then, One.State.fireOne]; rw [post_rl]; rfl) _

theorem absorb_rl (s : One.State H) (ran : Option (Sync.Input H)) (effects : Array (One.Effect H)) :
    (s.absorb ran effects).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.absorb
  apply arrayFoldl_field (fun t : One.State H => t.glue.refreshLaunched)
  intro acc e
  split
  · split
    · unfold One.State.absorbOne
      split
      · rfl
      · split <;> rfl
      · split <;> rfl
      · rfl
    · rfl
  · rfl

theorem withWake_rl (st : One.Stepped H) : st.withWake.state.glue.refreshLaunched = st.state.glue.refreshLaunched := by
  unfold One.Stepped.withWake; dsimp only; split <;> rfl

theorem priorityGlue_rl (s : One.State H) (e : Priority.Effect) :
    (s.priorityGlue e).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.priorityGlue; split <;> rfl

theorem stepPriority_rl (s : One.State H) (y : Priority.Input) :
    (s.stepPriority y).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.stepPriority; dsimp only
  rw [arrayFoldl_field (fun t : One.State H => t.glue.refreshLaunched)
    (g := fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects }) _
    (fun acc e => priorityGlue_rl acc.state e)]

theorem refreshPending_rl (s : One.State H) (force : Bool) :
    (s.refreshPending force).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.refreshPending; split
  · rfl
  · dsimp only; split
    · rw [stepPriority_rl]; rfl
    · rfl

theorem startChain_rl (s : One.State H) : s.startChain.state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.startChain; dsimp only
  rw [stepPriority_rl]; rfl

theorem preScan_rl (s : One.State H) (e : Account.Effect H) :
    (s.preScan e).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.preScan; split
  · exact stepPriority_rl _ _
  · split
    · rfl
    · exact startChain_rl _
  · rfl
  · rfl

theorem preScanAll_rl (s : One.State H) (effects : Array (Account.Effect H)) :
    (s.preScanAll effects).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.preScanAll
  exact arrayFoldl_field (fun t : One.State H => t.glue.refreshLaunched)
    (g := fun acc e => { state := (acc.state.preScan e).state, effects := acc.effects ++ (acc.state.preScan e).effects }) _
    (fun acc e => preScan_rl acc.state e) _

theorem glueOne_rl (s : One.State H) (e : Sync.Effect H) :
    (s.glueOne e).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  cases e with
  | channels ce => simp only [One.State.glueOne]; split <;> rfl
  | priority pe => exact priorityGlue_rl _ _
  | account ae =>
    cases ae with
    | status st => simp only [One.State.glueOne, One.State.statusGlue]; split <;> rfl
    | _ => rfl
  | _ => rfl

theorem beforeRun_rl (s : One.State H) (x : Sync.Input H) :
    (s.beforeRun x).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.beforeRun; split
  · exact refreshPending_rl _ _
  · rfl

theorem preRun_rl (s : One.State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    (s.preRun x effects).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.preRun; split
  · split
    · exact preScanAll_rl _ _
    · rfl
  · rfl

theorem afterRun_rl (s : One.State H) (x : Sync.Input H) :
    (s.afterRun x).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.afterRun; split
  · exact refreshPending_rl _ _
  · rfl
  · rfl

theorem afterMachine_rl (s : One.State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    (s.afterMachine x effects).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  have g4 := arrayFoldl_field (fun t : One.State H => t.glue.refreshLaunched)
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    effects (fun acc e => glueOne_rl acc.state e) ({ state := (s.preRun x effects).state, effects := #[] } : One.Stepped H)
  unfold One.State.afterMachine
  dsimp only
  rw [afterRun_rl, g4]
  exact preRun_rl s x effects

theorem stepNow_rl (s : One.State H) (x : Sync.Input H) :
    (s.stepNow x).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  have g1 := beforeRun_rl s x
  have g3 := preRun_rl { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects
  have g4 := arrayFoldl_field (fun t : One.State H => t.glue.refreshLaunched)
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    ((s.beforeRun x).state.stepMachine x).effects (fun acc e => glueOne_rl acc.state e)
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : One.Stepped H)
  unfold One.State.stepNow
  dsimp only
  rw [afterRun_rl, g4]
  exact g3.trans g1

theorem dropNext_rl (s : One.State H) : s.dropNext.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.dropNext; split
  · rfl
  · split <;> rfl

theorem asRun_rl (s : One.State H) (x : Sync.Input H) : (s.asRun x).1.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.asRun; split <;> rfl

theorem run_rl (s : One.State H) : s.run.state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.run
  split
  · simp only [One.Stepped.then]; exact fire_rl s
  · rw [stepNow_rl, asRun_rl, fire_rl, dropNext_rl]

theorem launchGlue_rl (s : One.State H) : s.launchGlue.state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.launchGlue; rw [stepNow_rl]

theorem onStoredStateRead_rl (s : One.State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    (s.onStoredStateRead b holes).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.onStoredStateRead; split <;> rfl

/-- The host's inputs the world gives: the first page, a chain end's read, the timer. -/
def WorldHost (x : HostInput H) : Prop := (∃ es h, x = .firstPage es h) ∨ (∃ g, x = .firstPageChainEnd g) ∨ x = .wake

theorem onHost_rl (s : One.State H) (x : HostInput H) (hx : WorldHost x) :
    (s.onHost x).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  rcases hx with ⟨es, h, rfl⟩ | ⟨g, rfl⟩ | rfl
  · unfold One.State.onHost; dsimp only
    split
    · rfl
    · rw [post_rl]; rfl
  · unfold One.State.onHost; dsimp only
    split
    · rw [post_rl]
    · rfl
  · rfl

theorem step_rl (s : One.State H) (c : Clock) (i : Input H) (hi : (∃ x, i = .host x ∧ WorldHost x) ∨ i = .run) :
    (s.step c i).state.glue.refreshLaunched = s.glue.refreshLaunched := by
  unfold One.State.step
  dsimp only
  rw [withWake_rl, absorb_rl]
  rcases hi with ⟨x, rfl, hx⟩ | rfl
  · simp only [One.State.stepInput, One.Stepped.then]
    rw [fire_rl, onHost_rl _ _ hx]; rfl
  · simp only [One.State.stepInput]
    rw [run_rl]; rfl

/-! ### The inbox only grows by the priority machine's inputs -/

/-- `t`'s inbox is `s`'s with the priority machine's inputs behind it. -/
def PApp (s t : One.State H) : Prop :=
  ∃ e : List (Posted H), t.glue.pending = s.glue.pending ++ e ∧ ∀ p ∈ e, ∃ y, p.input = .priority y

theorem PApp.refl (s : One.State H) : PApp s s := ⟨[], by simp, fun _ h => by cases h⟩

theorem PApp.ofEq {s t : One.State H} (h : t.glue.pending = s.glue.pending) : PApp s t := ⟨[], by simp [h], fun _ h => by cases h⟩

theorem PApp.trans {s t u : One.State H} (h1 : PApp s t) (h2 : PApp t u) : PApp s u := by
  obtain ⟨e1, h1, p1⟩ := h1
  obtain ⟨e2, h2, p2⟩ := h2
  refine ⟨e1 ++ e2, by rw [h2, h1, List.append_assoc], fun p hp => ?_⟩
  rcases List.mem_append.mp hp with h | h
  · exact p1 p h
  · exact p2 p h

theorem post_priority (s : One.State H) (y : Priority.Input) (tag : Option H) :
    PApp s (s.post (.priority y) tag).state ∧ (s.post (.priority y) tag).state.glue.timers = s.glue.timers := by
  simp only [One.State.post, One.State.holdPost]
  unfold One.State.gate
  split
  · exact ⟨⟨[{ input := .priority y, tag }], rfl, fun p hp => by simp at hp; exact ⟨y, by rw [hp]⟩⟩, rfl⟩
  · simp only [beforeStartOf]
    exact ⟨⟨[{ input := .priority y, tag }], rfl, fun p hp => by simp at hp; exact ⟨y, by rw [hp]⟩⟩, rfl⟩

theorem post_priority' (s t : One.State H) (y : Priority.Input) (tag : Option H) (hp : t.glue.pending = s.glue.pending)
    (ht : t.glue.timers = s.glue.timers) :
    PApp s (t.post (.priority y) tag).state ∧ (t.post (.priority y) tag).state.glue.timers = s.glue.timers := by
  have := post_priority t y tag
  exact ⟨PApp.trans (PApp.ofEq hp) this.1, this.2.trans ht⟩

/-- Every timer is the priority machine's. -/
def TimPri (s : One.State H) : Prop := ∀ t ∈ s.glue.timers, t.domain = .priority

theorem fireOne_pri (s : One.State H) (t : Timer) (ht : t.domain = .priority) :
    PApp s (s.fireOne t).state ∧ ∀ x ∈ (s.fireOne t).state.glue.timers, x ∈ s.glue.timers := by
  unfold One.State.fireOne
  have e : (timerInput t.domain t.token : Sync.Input H) = .priority (.timerFired t.token) := by rw [ht]; rfl
  rw [e]
  have := post_priority (s.dropTimer t) (.timerFired t.token) none
  refine ⟨PApp.trans (PApp.ofEq rfl) this.1, fun x hx => ?_⟩
  rw [this.2] at hx
  simp only [One.State.dropTimer, List.mem_filter] at hx
  exact hx.1

theorem fireAll_pri (L : List Timer) (hL : ∀ t ∈ L, t.domain = .priority) (acc : One.Stepped H) :
    PApp acc.state (L.foldl (fun acc t => acc.then (·.fireOne t)) acc).state ∧
      ∀ x ∈ (L.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.timers, x ∈ acc.state.glue.timers := by
  induction L generalizing acc with
  | nil => exact ⟨PApp.refl _, fun _ h => h⟩
  | cons t L ih =>
    simp only [List.foldl]
    have h1 := fireOne_pri acc.state t (hL t List.mem_cons_self)
    have h2 := ih (fun x hx => hL x (List.mem_cons_of_mem _ hx)) (acc.then (·.fireOne t))
    simp only [One.Stepped.then] at h1 h2 ⊢
    exact ⟨PApp.trans h1.1 h2.1, fun x hx => h1.2 x (h2.2 x hx)⟩

theorem fireResume_pri (s : One.State H) (hr : s.glue.refreshLaunched = false) :
    PApp s s.fireResume.state ∧ s.fireResume.state.glue.timers = s.glue.timers := by
  unfold One.State.fireResume
  split
  · split
    · dsimp only; split
      · rename_i h; rw [hr] at h; cases h
      · exact ⟨PApp.ofEq rfl, rfl⟩
    · exact ⟨PApp.refl _, rfl⟩
  · exact ⟨PApp.refl _, rfl⟩

theorem fire_pri (s : One.State H) (ht : TimPri s) (hr : s.glue.refreshLaunched = false) :
    PApp s s.fire.state ∧ ∀ x ∈ s.fire.state.glue.timers, x ∈ s.glue.timers := by
  unfold One.State.fire
  simp only [One.Stepped.then]
  have h1 := fireAll_pri s.dueTimers (fun t hm => ht t (by
      unfold One.State.dueTimers at hm
      rw [List.mem_mergeSort] at hm
      exact (List.mem_filter.mp hm).1)) s.unchanged
  unfold One.State.fireAll
  have hr' : (List.foldl (fun acc t => acc.then (·.fireOne t)) s.unchanged s.dueTimers).state.glue.refreshLaunched = false := by
    rw [foldl_field (fun t : One.State H => t.glue.refreshLaunched) _ _
      (fun acc t => by simp only [One.Stepped.then, One.State.fireOne]; rw [post_rl]; rfl) _]
    exact hr
  have h2 := fireResume_pri _ hr'
  exact ⟨PApp.trans h1.1 h2.1, fun x hx => by rw [h2.2] at hx; exact h1.2 x hx⟩

/-! ### What a step's effects start: only the priority machine's timers -/

/-- Every machine effect among `E` that starts a timer starts the priority machine's. -/
def PT (E : Array (One.Effect H)) : Prop :=
  ∀ e ∈ E.toList, ∀ m, e = .machine m → ∀ d t ms, m.timer? = some (d, t, ms) → d = .priority

theorem PT.empty : PT (#[] : Array (One.Effect H)) := by intro e he; simp at he

theorem PT.append {E F : Array (One.Effect H)} (h1 : PT E) (h2 : PT F) : PT (E ++ F) := by
  intro e he
  rw [Array.toList_append, List.mem_append] at he
  rcases he with he | he
  · exact h1 e he
  · exact h2 e he

theorem PT.ofGlue {E : Array (One.Effect H)} (h : GlueOnly E) : PT E := by
  intro e he m hm
  have := h e he
  rw [hm] at this
  simp [One.Effect.domain?] at this

theorem PT.ofList {l : List (One.Effect H)} (h : ∀ e ∈ l, ∀ m, e = .machine m → ∀ d t ms, m.timer? = some (d, t, ms) → d = .priority) :
    PT l.toArray := by
  intro e he; exact h e (by simpa using he)

theorem absorbOne_timPri (s : One.State H) (ran : Option (Sync.Input H)) (sends : List Token) (t : Token) (ms : Nat)
    (h : TimPri s) : TimPri (s.absorbOne ran sends .priority t ms) := by
  intro x hx
  simp only [One.State.absorbOne, One.State.addTimer, List.mem_append, List.mem_singleton] at hx
  rcases hx with hx | hx
  · exact h x hx
  · rw [hx]

theorem absorb_timPri (s : One.State H) (ran : Option (Sync.Input H)) (effects : Array (One.Effect H)) (h : TimPri s)
    (hp : PT effects) : TimPri (s.absorb ran effects).state := by
  unfold One.State.absorb
  rw [← Array.foldl_toList]
  refine SyncCore.One.foldl_inv (fun acc : One.Stepped H => TimPri acc.state) _ _ ?_ _ h
  intro acc e he hacc
  split
  · rename_i m
    split
    · rename_i d t ms hm
      have hd : d = .priority := hp _ he m rfl d t ms hm
      subst hd
      exact absorbOne_timPri acc.state ran (refreshSends effects) t ms hacc
    · exact hacc
  · exact hacc

theorem withWake_timers (st : One.Stepped H) : st.withWake.state.glue.timers = st.state.glue.timers := by
  unfold One.Stepped.withWake; dsimp only; split <;> rfl

/-! ### The kept reads start no timer -/

/-- No kept channel effect starts a timer (each is a reset's read, `KeptOk`). -/
def KT (s : One.State H) : Prop := ∀ e ∈ s.glue.kept.channelEffects, (MachineEffect.channels e : MachineEffect H).timer? = none

theorem handBack_PT (s : One.State H) (hk : KT s) : PT s.handBack.effects ∧ KT s.handBack.state := by
  unfold One.State.handBack
  refine ⟨?_, ?_⟩
  · intro e he m hm d t ms ht
    simp only [List.mem_map, List.mem_filter] at he
    obtain ⟨x, ⟨hx, _⟩, rfl⟩ := he
    cases hm
    rw [hk x hx] at ht; cases ht
  · intro x hx
    simp only [One.State.withKept, List.mem_filter] at hx
    exact hk x hx.1

theorem refreshHeldEffect_PT (s : One.State H) : PT s.refreshHeldEffect := by
  unfold One.State.refreshHeldEffect; split
  · intro e he m hm; simp at he; rw [he] at hm; cases hm
  · exact PT.empty

theorem release_PT (s : One.State H) (capped : Bool) (hk : KT s) :
    PT (s.release capped).effects ∧ KT (s.release capped).state := by
  have hb := handBack_PT ({ s with glue := { s.glue with launchHold := false } } : One.State H) hk
  unfold One.State.release
  dsimp only
  refine ⟨PT.append (PT.append (PT.append hb.1 ?_) (refreshHeldEffect_PT _)) ?_, ?_⟩
  · intro e he m hm
    simp only [Array.toList_append, List.mem_append, List.mem_map] at he
    rcases he with ((⟨_, _, rfl⟩ | ⟨_, _, rfl⟩) | ⟨_, _, rfl⟩) | ⟨_, _, rfl⟩ <;> cases hm
  · intro e he m hm; simp at he; rw [he] at hm; cases hm
  · intro x hx
    exact hb.2 x hx

theorem priorityGlue_PT (s : One.State H) (e : Priority.Effect) (hk : KT s) :
    PT (s.priorityGlue e).effects ∧ KT (s.priorityGlue e).state := by
  unfold One.State.priorityGlue
  split
  · refine ⟨PT.append ?_ (refreshHeldEffect_PT _), hk⟩
    intro x hx m hm d t ms ht
    simp at hx; rw [hx] at hm; cases hm; simp [MachineEffect.timer?] at ht
  · rename_i c capped
    have hr := release_PT s capped hk
    refine ⟨PT.append ?_ hr.1, hr.2⟩
    intro x hx m hm d t ms ht
    simp at hx; rw [hx] at hm; cases hm; simp [MachineEffect.timer?] at ht
  · refine ⟨?_, hk⟩
    intro x hx m hm d t ms ht
    simp at hx; rw [hx] at hm; cases hm
    simp only [MachineEffect.timer?] at ht
    revert ht; cases e <;> simp_all

theorem stepPriority_PT (s : One.State H) (y : Priority.Input) (hk : KT s) :
    PT (s.stepPriority y).effects ∧ KT (s.stepPriority y).state := by
  unfold One.State.stepPriority
  dsimp only
  rw [← Array.foldl_toList]
  refine SyncCore.One.foldl_inv (fun acc : One.Stepped H => PT acc.effects ∧ KT acc.state) _ _ ?_ _ ⟨PT.empty, hk⟩
  intro acc e _ hacc
  have := priorityGlue_PT acc.state e hacc.2
  exact ⟨PT.append hacc.1 this.1, this.2⟩

theorem refreshPending_PT (s : One.State H) (force : Bool) (hk : KT s) :
    PT (s.refreshPending force).effects ∧ KT (s.refreshPending force).state := by
  unfold One.State.refreshPending; split
  · exact ⟨PT.empty, hk⟩
  · dsimp only; split
    · exact stepPriority_PT _ _ hk
    · exact ⟨PT.empty, hk⟩

theorem stepNow_PT (t : One.State H) (z : Priority.Input) (hk : KT t) :
    PT (t.stepNow (.priority z)).effects ∧ KT (t.stepNow (.priority z)).state := by
  have hb : PT (t.beforeRun (.priority z)).effects ∧ KT (t.beforeRun (.priority z)).state := by
    unfold One.State.beforeRun; split
    · exact refreshPending_PT _ _ hk
    · exact ⟨PT.empty, hk⟩
  unfold One.State.stepNow
  dsimp only
  rw [preRun_priority]
  simp only [One.State.unchanged]
  rw [← Array.foldl_toList]
  have hpe : ∀ e ∈ ((t.beforeRun (.priority z)).state.stepMachine (.priority z)).effects.toList, ∃ pe, e = .priority pe := by
    intro e he
    simp only [One.State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map] at he
    obtain ⟨pe, _, rfl⟩ := he
    exact ⟨pe, rfl⟩
  have hg := SyncCore.One.foldl_inv (fun acc : One.Stepped H => PT acc.effects ∧ KT acc.state)
    ((t.beforeRun (.priority z)).state.stepMachine (.priority z)).effects.toList
    (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    (fun acc e he hacc => by
      obtain ⟨pe, rfl⟩ := hpe e he
      have := priorityGlue_PT acc.state pe hacc.2
      exact ⟨PT.append hacc.1 this.1, this.2⟩)
    { state := { (t.beforeRun (.priority z)).state with sync := ((t.beforeRun (.priority z)).state.stepMachine (.priority z)).state },
      effects := #[] } ⟨PT.empty, hb.2⟩
  generalize (List.foldl _ _ _ : One.Stepped H) = G at hg ⊢
  have ha : PT (G.state.afterRun (.priority z)).effects ∧ KT (G.state.afterRun (.priority z)).state := by
    unfold One.State.afterRun; split
    · rename_i h; cases h
    · exact handBack_PT _ hg.2
    · exact ⟨PT.empty, hg.2⟩
  exact ⟨PT.append (PT.append (PT.append hb.1 PT.empty) hg.1) ha.1, ha.2⟩

/-! ### A run and the host's steps -/

/-- Every input in the inbox is the priority machine's. -/
def PendPri (s : One.State H) : Prop := ∀ p ∈ s.glue.pending, ∃ y, p.input = .priority y

theorem PendPri.ofApp {s t : One.State H} (h : PendPri s) (ha : PApp s t) : PendPri t := by
  obtain ⟨e, he, hp⟩ := ha
  intro q hq
  rw [he] at hq
  rcases List.mem_append.mp hq with hq | hq
  · exact h q hq
  · exact hp q hq

theorem dropNext_timers (s : One.State H) : s.dropNext.glue.timers = s.glue.timers := by
  unfold One.State.dropNext; split
  · rfl
  · split <;> rfl

theorem dropNext_pendPri (s : One.State H) (h : PendPri s) : PendPri s.dropNext := by
  unfold One.State.dropNext; split
  · rename_i q rest hq
    intro p hp; exact h p (by rw [hq]; exact List.mem_cons_of_mem _ hp)
  · split
    · exact h
    · exact h

theorem fire_timPri (s : One.State H) (ht : TimPri s) (hr : s.glue.refreshLaunched = false) : TimPri s.fire.state :=
  fun x hx => ht x ((fire_pri s ht hr).2 x hx)

/-- A run of the inbox's head, a priority input: what it starts is the priority machine's, the inbox and the timers stay
the priority machine's, and no kept read starts a timer. -/
theorem run_pri (s : One.State H) (ht : TimPri s) (hr : s.glue.refreshLaunched = false) (hk : KT s) (hpp : PendPri s)
    (hpri : ∀ p, s.next = some p → ∃ y, p.input = .priority y) :
    PT s.run.effects ∧ TimPri s.run.state ∧ PendPri s.run.state ∧ KT s.run.state := by
  unfold One.State.run
  split
  · simp only [One.Stepped.then]
    refine ⟨PT.ofGlue (GlueOnly.append (fire_glue s) (moreIf_glue _)), fire_timPri s ht hr,
      PendPri.ofApp hpp (fire_pri s ht hr).1, ?_⟩
    intro x hx; rw [fire_kept] at hx; exact hk x hx
  · rename_i p hn
    obtain ⟨y, hy⟩ := hpri p hn
    dsimp only
    have hd : TimPri s.dropNext := by intro x hx; rw [dropNext_timers] at hx; exact ht x hx
    have hdr : s.dropNext.glue.refreshLaunched = false := by rw [dropNext_rl]; exact hr
    have hf := fire_pri s.dropNext hd hdr
    have hfa := asRun_frame s.dropNext.fire.state p.input
    simp only [One.State.frame, Prod.mk.injEq] at hfa
    have hz : ∃ z, (s.dropNext.fire.state.asRun p.input).2 = .priority z := by
      rw [hy]; unfold One.State.asRun; split
      · exact ⟨_, rfl⟩
      · exact ⟨_, rfl⟩
      · exact ⟨y, rfl⟩
    obtain ⟨z, hz⟩ := hz
    have hkA : KT (s.dropNext.fire.state.asRun p.input).1 := by
      intro x hx; rw [asRun_kept, fire_kept, dropNext_kept] at hx; exact hk x hx
    have hsn := stepNow_PT (s.dropNext.fire.state.asRun p.input).1 z hkA
    have hsf := stepNow_frame (s.dropNext.fire.state.asRun p.input).1 (.priority z)
    simp only [One.State.frame, Prod.mk.injEq] at hsf
    rw [hz]
    refine ⟨PT.append (PT.append (PT.ofGlue (fire_glue _)) hsn.1) (PT.ofGlue (moreIf_glue _)), ?_, ?_, hsn.2⟩
    · intro x hx
      rw [hsf.2.1, hfa.2.1] at hx
      exact hd x (hf.2 x hx)
    · intro q hq
      rw [hsf.1, hfa.1] at hq
      exact PendPri.ofApp (dropNext_pendPri s hpp) hf.1 q hq

/-- A run with `p` at the inbox's head leaves the rest of the inbox first, the priority machine's inputs behind it. -/
theorem run_tail (s : One.State H) (ht : TimPri s) (hr : s.glue.refreshLaunched = false) (p : Posted H)
    (rest : List (Posted H)) (hp : s.glue.pending = p :: rest) :
    ∃ e, s.run.state.glue.pending = rest ++ e ∧ ∀ q ∈ e, ∃ y, q.input = .priority y := by
  have hn : s.next = some p := by unfold One.State.next; rw [hp]
  have hdp : s.dropNext.glue.pending = rest := by unfold One.State.dropNext; rw [hp]
  have hd : TimPri s.dropNext := by intro x hx; rw [dropNext_timers] at hx; exact ht x hx
  have hdr : s.dropNext.glue.refreshLaunched = false := by rw [dropNext_rl]; exact hr
  obtain ⟨e, he, hpe⟩ := (fire_pri s.dropNext hd hdr).1
  refine ⟨e, ?_, hpe⟩
  unfold One.State.run
  rw [hn]
  dsimp only
  have hfa := asRun_frame s.dropNext.fire.state p.input
  have hsf := stepNow_frame (s.dropNext.fire.state.asRun p.input).1 (s.dropNext.fire.state.asRun p.input).2
  simp only [One.State.frame, Prod.mk.injEq] at hfa hsf
  rw [hsf.1, hfa.1, he, hdp]

/-- The step's tail (its timers kept, the wake): the inbox, the refresh flag and the kept reads as they were, and the
timers the priority machine's when the effects start only its. -/
theorem tail_pri (st : One.Stepped H) (ran : Option (Sync.Input H)) (ht : TimPri st.state) (hpt : PT st.effects) :
    TimPri ((st.state.absorb ran st.effects).withWake).state ∧
      ((st.state.absorb ran st.effects).withWake).state.glue.pending = st.state.glue.pending ∧
      ((st.state.absorb ran st.effects).withWake).state.glue.refreshLaunched = st.state.glue.refreshLaunched ∧
      ((st.state.absorb ran st.effects).withWake).state.glue.kept = st.state.glue.kept := by
  refine ⟨?_, by rw [withWake_pending, absorb_pending], by rw [withWake_rl, absorb_rl],
    by rw [withWake_kept, absorb_kept]⟩
  intro x hx
  rw [withWake_timers] at hx
  exact absorb_timPri _ _ _ ht hpt x hx

theorem runStep_pri (s : One.State H) (c : Clock) (ht : TimPri s) (hr : s.glue.refreshLaunched = false) (hk : KT s)
    (hpp : PendPri s) (hpri : ∀ p, s.next = some p → ∃ y, p.input = .priority y) :
    TimPri (s.step c .run).state ∧ PendPri (s.step c .run).state ∧
      (s.step c .run).state.glue.refreshLaunched = false ∧ KT (s.step c .run).state := by
  have hrun := run_pri (s.takeClock c) ht hr hk hpp hpri
  unfold One.State.step
  dsimp only
  simp only [One.State.stepInput]
  have htl := tail_pri (s.takeClock c).run ((s.takeClock c).next.map (·.input)) hrun.2.1 hrun.1
  refine ⟨htl.1, by intro q hq; rw [htl.2.1] at hq; exact hrun.2.2.1 q hq, by rw [htl.2.2.1, run_rl]; exact hr, ?_⟩
  intro x hx; rw [htl.2.2.2] at hx; exact hrun.2.2.2 x hx

theorem runStep_tail (s : One.State H) (c : Clock) (ht : TimPri s) (hr : s.glue.refreshLaunched = false) (p : Posted H)
    (rest : List (Posted H)) (hp : s.glue.pending = p :: rest) :
    ∃ e, (s.step c .run).state.glue.pending = rest ++ e ∧ ∀ q ∈ e, ∃ y, q.input = .priority y := by
  obtain ⟨e, he, hpe⟩ := run_tail (s.takeClock c) ht hr p rest hp
  refine ⟨e, ?_, hpe⟩
  unfold One.State.step
  dsimp only
  simp only [One.State.stepInput]
  rw [withWake_pending, absorb_pending, he]

theorem onHost_pri (s : One.State H) (x : HostInput H) (hx : WorldHost x) :
    PApp s (s.onHost x).state ∧ (s.onHost x).state.glue.timers = s.glue.timers := by
  rcases hx with ⟨es, h, rfl⟩ | ⟨g, rfl⟩ | rfl
  · unfold One.State.onHost; dsimp only
    split
    · exact ⟨PApp.refl _, rfl⟩
    · exact post_priority' _ _ _ _ rfl rfl
  · unfold One.State.onHost; dsimp only
    split
    · have := post_priority s .chainEnded none
      exact this
    · exact ⟨PApp.refl _, rfl⟩
  · exact ⟨PApp.refl _, rfl⟩

theorem hostStep_pri (s : One.State H) (c : Clock) (x : HostInput H) (hx : WorldHost x) (ht : TimPri s)
    (hr : s.glue.refreshLaunched = false) :
    TimPri (s.step c (.host x)).state ∧ PApp s (s.step c (.host x)).state ∧
      (s.step c (.host x)).state.glue.refreshLaunched = false ∧ (s.step c (.host x)).state.glue.kept = s.glue.kept := by
  have ho := onHost_pri (s.takeClock c) x hx
  have hot : TimPri ((s.takeClock c).onHost x).state := by intro t htt; rw [ho.2] at htt; exact ht t htt
  have hor : ((s.takeClock c).onHost x).state.glue.refreshLaunched = false := by rw [onHost_rl _ _ hx]; exact hr
  have hf := fire_pri ((s.takeClock c).onHost x).state hot hor
  have hst : ((s.takeClock c).stepInput (.host x)).state = ((s.takeClock c).onHost x).state.fire.state := rfl
  have hse : GlueOnly ((s.takeClock c).stepInput (.host x)).effects := then_glue _ _ (onHost_glue _ _) (fun t => fire_glue t)
  have htl := tail_pri ((s.takeClock c).stepInput (.host x)) none
    (by rw [hst]; exact fun t htt => hot t (hf.2 t htt)) (PT.ofGlue hse)
  rw [hst] at htl
  unfold One.State.step
  dsimp only
  rw [hst]
  refine ⟨htl.1, ?_, by rw [htl.2.2.1, fire_rl]; exact hor, by rw [htl.2.2.2, fire_kept, onHost_kept]; rfl⟩
  exact PApp.trans (PApp.trans ho.1 hf.1) (PApp.ofEq htl.2.1)

end Proofs
