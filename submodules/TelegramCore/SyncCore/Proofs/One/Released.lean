import Proofs.One.Status

/-!
D15, the hold ends within its cap (phase B, Task 9): a held state has the cap armed on the connected clock, not yet
passed and within `capMillis` of the connected time at which the hold began (`Glue.holdStart`, which only moves
forward), or what ends or arms it already waits in the inbox (the cap's fire, or the first launch's hold, `.priority
.chainStarted`). With the inbox drained, which the host does before it returns to its queue,
`clock.connected < holdStart + capMillis` (`one_hold_released_drained`).
-/

namespace SyncCore.One

variable {H : Type}

/-! ### The priority machine's cap -/

theorem startTimer_cap (q : Priority.State) (y : Priority.Input) (u : Token) (m : Nat)
    (h : Priority.Effect.startTimer u m ∈ (q.step y).effects) : m = q.policy.capMillis := by
  rcases stepMain_none_or q y with ⟨e, _⟩ | e <;> rw [e] at h
  · cases y with
    | chainStarted =>
      simp only [Priority.State.stepMain, Priority.State.onChainStarted] at h
      cases hh : q.held <;> by_cases hp : q.phase = .catchingUp <;> simp_all
    | chainEnded => rw [Priority.State.stepMain, Priority.settle_eq] at h; split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
    | firstPage => rw [Priority.State.stepMain, Priority.settle_eq] at h; split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
    | pending => rw [Priority.State.stepMain, Priority.settle_eq] at h; split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
    | idle =>
      simp only [Priority.State.stepMain, Priority.State.onIdle] at h
      by_cases hp : q.phase = .idle <;> simp_all [Priority.release_snd]
    | timerFired t =>
      simp only [Priority.State.stepMain, Priority.State.onTimerFired] at h
      split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
  · simp [Priority.Stepped.none] at h

/-- The cap's fire, for the hold's own cap, releases it. -/
theorem timerFired_releases (q : Priority.State) (u : Token) (ht : q.timer = some u) (hok : q.timerOk) :
    (q.step (.timerFired u)).state.timer = none ∨ q.policy.kind = .notificationExtension := by
  rcases stepMain_none_or q (.timerFired u) with ⟨e, hk⟩ | e
  · left
    rw [e]
    simp only [Priority.State.stepMain, Priority.State.onTimerFired]
    have hh : q.held = true := by unfold Priority.State.timerOk at hok; rw [hok, ht]; rfl
    rw [if_pos (by simp [hh, ht])]
    simp [Priority.State.release, hh]
  · right
    cases hk : q.policy.kind
    · rw [Priority.step_main q _ hk] at e
      exfalso
      simp only [Priority.State.stepMain, Priority.State.onTimerFired] at e
      have hh : q.held = true := by unfold Priority.State.timerOk at hok; rw [hok, ht]; rfl
      rw [if_pos (by simp [hh, ht])] at e
      have := congrArg (fun st => st.state.held) e
      simp [Priority.State.release, hh, Priority.Stepped.none] at this
    · rfl

/-! ### Where the cap's token comes from in a step -/

def capEffect (u : Token) (m : Nat) : Effect H := .machine (.priority (.startTimer u m))

/-- `t`'s cap token is `s`'s, or a cap the effects start. -/
def TT (s t : State H) (E : Array (Effect H)) : Prop :=
  ∀ u, t.sync.priority.timer = some u → s.sync.priority.timer = some u ∨ ∃ m, capEffect u m ∈ E.toList ∧ m = s.config.capMillis

theorem TT.ofSync {s t : State H} (E : Array (Effect H)) (h : t.sync.priority = s.sync.priority) : TT s t E :=
  fun u hu => .inl (h ▸ hu)

theorem TT.trans {s t u : State H} {E F : Array (Effect H)} (h1 : TT s t E) (h2 : TT t u F) (hc : t.config = s.config) :
    TT s u (E ++ F) := by
  intro v hv
  rcases h2 v hv with h | ⟨m, hm, hmc⟩
  · rcases h1 v h with h' | ⟨m, hm', hmc'⟩
    · exact .inl h'
    · exact .inr ⟨m, by rw [Array.toList_append, List.mem_append]; exact .inl hm', hmc'⟩
  · exact .inr ⟨m, by rw [Array.toList_append, List.mem_append]; exact .inr hm, hc ▸ hmc⟩

theorem TT.more {s t : State H} {E F : Array (Effect H)} (h : TT s t F) : TT s t (E ++ F) := by
  intro v hv
  rcases h v hv with h | ⟨m, hm, hmc⟩
  · exact .inl h
  · exact .inr ⟨m, by rw [Array.toList_append, List.mem_append]; exact .inr hm, hmc⟩

theorem TT.moreRight {s t : State H} {E F : Array (Effect H)} (h : TT s t E) : TT s t (E ++ F) := by
  intro v hv
  rcases h v hv with h | ⟨m, hm, hmc⟩
  · exact .inl h
  · exact .inr ⟨m, by rw [Array.toList_append, List.mem_append]; exact .inl hm, hmc⟩

/-- The priority machine's cap equals the config's. -/
def CapOk (s : State H) : Prop := s.sync.priority.policy.capMillis = s.config.capMillis

theorem priorityGlue_startTimer (s : State H) (u : Token) (m : Nat) :
    (s.priorityGlue (.startTimer u m)).effects = #[capEffect u m] := rfl

theorem foldPriority_has (l : List Priority.Effect) (acc : Stepped H) (u : Token) (m : Nat)
    (h : Priority.Effect.startTimer u m ∈ l) :
    capEffect u m ∈ (l.foldl (fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects })
      acc).effects.toList := by
  induction l generalizing acc with
  | nil => cases h
  | cons e l ih =>
    simp only [List.foldl]
    rcases List.mem_cons.mp h with h | h
    · subst h
      have key : ∀ (l : List Priority.Effect) (acc : Stepped H), capEffect u m ∈ acc.effects.toList →
          capEffect u m ∈ (l.foldl (fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects })
            acc).effects.toList := by
        intro l
        induction l with
        | nil => intro acc h; exact h
        | cons e l ih' =>
          intro acc h; simp only [List.foldl]; apply ih'
          rw [Array.toList_append, List.mem_append]; exact .inl h
      apply key
      rw [Array.toList_append, List.mem_append, priorityGlue_startTimer]; right; simp
    · exact ih _ h

theorem stepPriority_TT (s : State H) (y : Priority.Input) (hc : CapOk s) : TT s (s.stepPriority y).state (s.stepPriority y).effects := by
  intro u hu
  rw [stepPriority_sync] at hu
  rcases Priority.step_timer _ y u hu with h | ⟨m, hm⟩
  · exact .inl h
  · right
    refine ⟨m, ?_, (startTimer_cap _ _ u m hm).trans hc⟩
    unfold State.stepPriority; dsimp only
    rw [← Array.foldl_toList]
    exact foldPriority_has _ _ u m (by simpa using hm)

theorem ck_config {s t : State H} (h : t.ck = s.ck) : t.config = s.config := by
  simp only [State.ck, Prod.mk.injEq] at h; exact h.1

theorem ck_clock {s t : State H} (h : t.ck = s.ck) : t.clock = s.clock := by
  simp only [State.ck, Prod.mk.injEq] at h; exact h.2.2.1

theorem ck_holdStart {s t : State H} (h : t.ck = s.ck) : t.glue.holdStart = s.glue.holdStart := by
  simp only [State.ck, Prod.mk.injEq] at h; exact h.2.2.2

theorem CapOk.ofSame {s t : State H} (h : CapOk s) (hp : t.sync.priority.policy = s.sync.priority.policy)
    (hc : t.config = s.config) : CapOk t := by unfold CapOk at h ⊢; rw [hp, hc]; exact h

theorem stepPriority_capOk (s : State H) (y : Priority.Input) (h : CapOk s) : CapOk (s.stepPriority y).state :=
  CapOk.ofSame h (by rw [stepPriority_sync]; exact Priority.step_policy _ _) (ck_config (stepPriority_ck s y))

/-- A glue function that moves the priority machine by its own steps: its cap's token tracked, the cap and config kept. -/
def Glued (s : State H) (st : Stepped H) : Prop :=
  CapOk s → TT s st.state st.effects ∧ CapOk st.state ∧ st.state.config = s.config

theorem Glued.same {s t : State H} {E : Array (Effect H)} (hs : t.sync = s.sync) (hc : t.config = s.config) :
    Glued s { state := t, effects := E } :=
  fun h => ⟨TT.ofSync E (by rw [hs]), CapOk.ofSame h (by rw [hs]) hc, hc⟩

theorem stepPriority_glued (s : State H) (y : Priority.Input) : Glued s (s.stepPriority y) :=
  fun h => ⟨stepPriority_TT s y h, stepPriority_capOk s y h, ck_config (stepPriority_ck s y)⟩

theorem withPage_glued (s : State H) (page : Page) (y : Priority.Input) : Glued s ((s.withPage page).stepPriority y) :=
  fun h => stepPriority_glued (s.withPage page) y h

theorem refreshPending_glued (s : State H) (force : Bool) : Glued s (s.refreshPending force) := by
  unfold State.refreshPending; split
  · exact Glued.same rfl rfl
  · dsimp only; split
    · exact withPage_glued _ _ _
    · exact Glued.same rfl rfl

theorem rerank_glued (s : State H) (page : Page) (y : Priority.Input) : Glued s ((s.withPage page).rerank.stepPriority y) :=
  fun h => stepPriority_glued (s.withPage page).rerank y h

theorem startChain_glued (s : State H) : Glued s s.startChain := by
  intro h
  unfold State.startChain; dsimp only
  have := rerank_glued s { s.glue.page with inChain := true, generation := s.glue.page.generation + 1, named := [], tops := [] }
    .chainStarted h
  exact ⟨TT.moreRight (TT.more this.1), this.2.1, this.2.2⟩

theorem preScan_glued (s : State H) (e : Account.Effect H) : Glued s (s.preScan e) := by
  unfold State.preScan; split
  · exact stepPriority_glued _ _
  · split
    · exact Glued.same rfl rfl
    · exact startChain_glued _
  · exact Glued.same rfl rfl
  · exact Glued.same rfl rfl

theorem fold_keeps_effects {α : Type} (l : List α) (f : State H → α → Stepped H) (acc : Stepped H) (x : Effect H)
    (hx : x ∈ acc.effects.toList) :
    x ∈ (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).effects.toList := by
  induction l generalizing acc with
  | nil => exact hx
  | cons a l ih => exact ih _ (by rw [Array.toList_append, List.mem_append]; exact .inl hx)

theorem foldGlued {α : Type} (l : List α) (f : State H → α → Stepped H) (hf : ∀ t a, Glued t (f t a)) (acc : Stepped H)
    (h : CapOk acc.state) :
    TT acc.state (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state
      (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).effects ∧
    CapOk (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state ∧
    (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state.config =
      acc.state.config := by
  induction l generalizing acc with
  | nil => exact ⟨TT.ofSync _ rfl, h, rfl⟩
  | cons a l ih =>
    have h1 := hf acc.state a h
    have h2 := ih { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects } h1.2.1
    refine ⟨?_, h2.2.1, h2.2.2.trans h1.2.2⟩
    have t1 : TT acc.state (f acc.state a).state (acc.effects ++ (f acc.state a).effects) := TT.more h1.1
    intro u hu
    rcases h2.1 u hu with h' | ⟨m, hm, hmc⟩
    · rcases t1 u h' with h'' | ⟨m, hm, hmc⟩
      · exact .inl h''
      · exact .inr ⟨m, fold_keeps_effects l f _ _ hm, hmc⟩
    · exact .inr ⟨m, hm, hmc.trans (congrArg Config.capMillis h1.2.2)⟩

theorem preScanAll_glued (s : State H) (effects : Array (Account.Effect H)) : Glued s (s.preScanAll effects) := by
  intro h
  unfold State.preScanAll
  rw [← Array.foldl_toList]
  exact foldGlued effects.toList (fun t e => t.preScan e) preScan_glued ({ state := s, effects := #[] } : Stepped H) h

theorem beforeRun_glued (s : State H) (x : Sync.Input H) : Glued s (s.beforeRun x) := by
  unfold State.beforeRun; split
  · exact refreshPending_glued _ _
  · exact Glued.same rfl rfl

theorem preRun_glued (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) : Glued s (s.preRun x effects) := by
  unfold State.preRun; split
  · split
    · exact preScanAll_glued _ _
    · exact Glued.same rfl rfl
  · exact Glued.same rfl rfl

theorem afterRun_glued (s : State H) (x : Sync.Input H) : Glued s (s.afterRun x) := by
  unfold State.afterRun; split
  · exact refreshPending_glued _ _
  · exact Glued.same rfl rfl
  · exact Glued.same rfl rfl

theorem glueOne_startTimer (s : State H) (u : Token) (m : Nat) :
    (s.glueOne (.priority (.startTimer u m))).effects = #[capEffect u m] := rfl

theorem foldGlue_has (l : List (Sync.Effect H)) (acc : Stepped H) (u : Token) (m : Nat)
    (h : Sync.Effect.priority (.startTimer u m) ∈ l) :
    capEffect u m ∈ (l.foldl (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
      acc).effects.toList := by
  induction l generalizing acc with
  | nil => cases h
  | cons e l ih =>
    simp only [List.foldl]
    rcases List.mem_cons.mp h with h | h
    · subst h
      exact fold_keeps_effects l (fun t e => t.glueOne e) _ _
        (by rw [Array.toList_append, List.mem_append, glueOne_startTimer]; right; simp)
    · exact ih _ h

theorem tt4 {s b s1 pre g a : State H} {Eb Ep Eg Ea : Array (Effect H)}
    (h1 : TT s b Eb)
    (h2 : ∀ u, s1.sync.priority.timer = some u → b.sync.priority.timer = some u ∨
      ∃ m, capEffect u m ∈ Eg.toList ∧ m = b.config.capMillis)
    (h3 : TT s1 pre Ep) (h4 : g.sync.priority = pre.sync.priority) (h5 : TT g a Ea)
    (c1 : b.config = s.config) (c13 : s1.config = b.config) (c3 : pre.config = s1.config) (c4 : g.config = pre.config) :
    TT s a (Eb ++ Ep ++ Eg ++ Ea) := by
  intro u hu
  have up : ∀ y, y ∈ Eb.toList ∨ y ∈ Ep.toList ∨ y ∈ Eg.toList ∨ y ∈ Ea.toList → y ∈ (Eb ++ Ep ++ Eg ++ Ea).toList := by
    intro y hy
    simp only [Array.toList_append, List.mem_append]
    rcases hy with hy | hy | hy | hy
    · exact .inl (.inl (.inl hy))
    · exact .inl (.inl (.inr hy))
    · exact .inl (.inr hy)
    · exact .inr hy
  rcases h5 u hu with h | ⟨m, hm, hmc⟩
  · rw [h4] at h
    rcases h3 u h with h | ⟨m, hm, hmc⟩
    · rcases h2 u h with h | ⟨m, hm, hmc⟩
      · rcases h1 u h with h | ⟨m, hm, hmc⟩
        · exact .inl h
        · exact .inr ⟨m, up _ (.inl hm), hmc⟩
      · exact .inr ⟨m, up _ (.inr (.inr (.inl hm))), by rw [hmc, c1]⟩
    · exact .inr ⟨m, up _ (.inr (.inl hm)), by rw [hmc, c13, c1]⟩
  · exact .inr ⟨m, up _ (.inr (.inr (.inr hm))), by rw [hmc, c4, c3, c13, c1]⟩

theorem stepMachine_TT (b : State H) (x : Sync.Input H) (acc : Stepped H) (hcap : CapOk b) :
    ∀ u, ({ b with sync := (b.stepMachine x).state } : State H).sync.priority.timer = some u →
      b.sync.priority.timer = some u ∨
      ∃ m, capEffect u m ∈ ((b.stepMachine x).effects.toList.foldl
        (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects }) acc).effects.toList ∧
        m = b.config.capMillis := by
  intro u hu
  simp only at hu
  rw [stepMachine_state] at hu
  cases x with
  | priority y =>
    simp only [stepWith, Sync.State.step] at hu
    rcases Priority.step_timer _ y u hu with h | ⟨m, hm⟩
    · exact .inl h
    · refine .inr ⟨m, ?_, (startTimer_cap _ _ u m hm).trans hcap⟩
      apply foldGlue_has
      simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map]
      exact ⟨_, by simpa using hm, rfl⟩
  | refs y => exact .inl hu
  | _ => exact .inl hu

theorem stepNow_glued (s : State H) (x : Sync.Input H) : Glued s (s.stepNow x) := by
  intro hc
  have g1 := beforeRun_glued s x hc
  have hc1 : CapOk { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } := by
    refine CapOk.ofSame g1.2.1 ?_ rfl
    rw [stepMachine_state]
    cases x <;> first | rfl | (simp only [stepWith, Sync.State.step]; exact Priority.step_policy _ _)
  have g3 := preRun_glued { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects hc1
  have g4 := foldGlued ((s.beforeRun x).state.stepMachine x).effects.toList (fun t e => t.glueOne e)
    (fun t e => Glued.same (glueOne_sync t e) (ck_config (glueOne_ck t e)))
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H) g3.2.1
  have g5 := afterRun_glued _ x g4.2.1
  have hs4 := foldl_field (fun u : State H => u.sync)
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    ((s.beforeRun x).state.stepMachine x).effects.toList (fun acc e => glueOne_sync acc.state e)
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)
  unfold State.stepNow
  dsimp only
  rw [← Array.foldl_toList]
  refine ⟨tt4 g1.1 (stepMachine_TT _ x _ g1.2.1) g3.1 (by rw [hs4]) g5.1 g1.2.2 rfl g3.2.2 g4.2.2, g5.2.1,
    g5.2.2.trans (g4.2.2.trans (g3.2.2.trans g1.2.2))⟩

theorem run_glued (s : State H) : Glued s s.run := by
  intro hc
  unfold State.run
  split
  · exact Glued.same (by simp only [Stepped.then]; rw [fire_sync]) (by simp only [Stepped.then]; exact ck_config (fire_ck s)) hc
  · rename_i p _
    dsimp only
    have hs : (s.dropNext.fire.state.asRun p.input).1.sync = s.sync := by rw [asRun_sync, fire_sync, dropNext_sync]
    have hcf : (s.dropNext.fire.state.asRun p.input).1.config = s.config := by
      rw [ck_config (asRun_ck _ _), ck_config (fire_ck _), ck_config (dropNext_ck _)]
    have g := stepNow_glued (s.dropNext.fire.state.asRun p.input).1 (s.dropNext.fire.state.asRun p.input).2
      (CapOk.ofSame hc (by rw [hs]) hcf)
    refine ⟨?_, g.2.1, g.2.2.trans hcf⟩
    intro u hu
    rcases g.1 u hu with h | ⟨m, hm, hmc⟩
    · exact .inl (hs ▸ h)
    · exact .inr ⟨m, by simp only [Array.toList_append, List.mem_append]; exact .inl (.inr hm), hmc.trans (by rw [hcf])⟩

theorem foldl_reach {α : Type} (l : List α) (g : Stepped H → α → Stepped H) (R Q : Stepped H → Prop) (a0 : α) (ha : a0 ∈ l)
    (hR : ∀ acc a, R acc → R (g acc a)) (hadd : ∀ acc, R acc → Q (g acc a0)) (hkeep : ∀ acc a, R acc → Q acc → Q (g acc a))
    (init : Stepped H) (hi : R init) : Q (l.foldl g init) := by
  induction l generalizing init with
  | nil => cases ha
  | cons a l ih =>
    simp only [List.foldl]
    rcases List.mem_cons.mp ha with h | h
    · subst h
      have : ∀ (l : List α) (acc : Stepped H), R acc → Q acc → Q (l.foldl g acc) := by
        intro l
        induction l with
        | nil => intro acc _ hq; exact hq
        | cons b l ih' => intro acc hr hq; exact ih' _ (hR _ _ hr) (hkeep _ _ hr hq)
      exact this l _ (hR _ _ hi) (hadd _ hi)
    · exact ih h _ (hR _ _ hi)

/-- A cap a step's effects start is kept as a connected timer, due `m` of connected time after the step's clock. -/
theorem absorb_cap (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) (u : Token) (m : Nat)
    (h : capEffect u m ∈ effects.toList) :
    ∃ tm ∈ (s.absorb ran effects).state.glue.timers, (tm.domain = .priority ∧ tm.token = u ∧ tm.kind = .connected ∧
      tm.wallAt = none) ∧ tm.due = s.clock.connected + m := by
  unfold State.absorb
  rw [← Array.foldl_toList]
  refine foldl_reach _ _ (fun acc : Stepped H => acc.state.clock = s.clock)
    (fun acc : Stepped H => ∃ tm ∈ acc.state.glue.timers, (tm.domain = .priority ∧ tm.token = u ∧ tm.kind = .connected ∧
      tm.wallAt = none) ∧ tm.due = s.clock.connected + m) (capEffect u m) h ?_ ?_ ?_ _ rfl
  · intro acc e hr
    split
    · split
      · unfold State.absorbOne
        split
        · exact hr
        · split <;> exact hr
        · split <;> exact hr
        · exact hr
      · exact hr
    · exact hr
  · intro acc hr
    simp only [capEffect, MachineEffect.timer?, State.absorbOne, State.addTimer, List.mem_append, List.mem_singleton]
    exact ⟨_, .inr rfl, ⟨rfl, rfl, rfl, rfl⟩, by rw [hr]⟩
  · intro acc e hr ⟨tm, htm, hd⟩
    refine ⟨tm, ?_, hd⟩
    split
    · split
      · unfold State.absorbOne
        split
        · simp only [State.addTimer, List.mem_append]; exact .inl htm
        · split <;> (simp only [State.addTimer, List.mem_append]; exact .inl htm)
        · split
          · simp only [State.addTimer, List.mem_append]; exact .inl htm
          · simp only [State.addTimer, List.mem_append]; exact .inl htm
        · simp only [State.addTimer, List.mem_append]; exact .inl htm
      · exact htm
    · exact htm

/-! ### The first launch's hold ends with the priority machine's -/

/-- The priority machine holds, or the first launch's hold is over. -/
def LH (t : State H) : Prop := t.sync.priority.held = true ∨ t.glue.launchHold = false

theorem LH.ofSame {s t : State H} (h : LH s) (hp : t.sync.priority.held = s.sync.priority.held)
    (hl : t.glue.launchHold = s.glue.launchHold) : LH t := by
  rcases h with h | h
  · left; rw [hp]; exact h
  · right; rw [hl]; exact h

theorem release_LH (s : State H) (capped : Bool) : LH (s.release capped).state := .inr rfl

theorem priorityGlue_LH (s : State H) (e : Priority.Effect) (h : LH s ∨ ∃ c cap, e = Priority.Effect.release c cap) :
    LH (s.priorityGlue e).state := by
  cases e with
  | release c cap => exact release_LH s cap
  | _ =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h

theorem priorityFold_LH (l : List Priority.Effect) (acc : Stepped H)
    (h : LH acc.state ∨ ∃ c cap, Priority.Effect.release c cap ∈ l) :
    LH (l.foldl (fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects })
      acc).state := by
  induction l generalizing acc with
  | nil =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h
  | cons e l ih =>
    simp only [List.foldl]
    apply ih
    by_cases he : ∃ c cap, e = Priority.Effect.release c cap
    · left; exact priorityGlue_LH _ _ (.inr he)
    · rcases h with h | ⟨c, cap, hm⟩
      · left; exact priorityGlue_LH _ _ (.inl h)
      · rcases List.mem_cons.mp hm with h' | h'
        · exact absurd ⟨c, cap, h'.symm⟩ he
        · right; exact ⟨c, cap, h'⟩

theorem priorityStep_LH (s : State H) (y : Priority.Input) (h : LH s) :
    LH { s with sync := { s.sync with priority := (s.sync.priority.step y).state } } ∨
      ∃ c cap, Priority.Effect.release c cap ∈ (s.sync.priority.step y).effects := by
  by_cases hq : (s.sync.priority.step y).state.held = true
  · left; left; exact hq
  · by_cases hp : s.sync.priority.held = true
    · right; exact priority_release_of_unheld _ _ hp (by simpa using hq)
    · left
      rcases h with h | h
      · exact absurd h hp
      · right; exact h

theorem stepPriority_LH (s : State H) (y : Priority.Input) (h : LH s) : LH (s.stepPriority y).state := by
  unfold State.stepPriority; dsimp only
  rw [← Array.foldl_toList]
  apply priorityFold_LH
  rcases priorityStep_LH s y h with h | ⟨c, cap, hm⟩
  · left; exact h
  · right; exact ⟨c, cap, by simpa using hm⟩

theorem refreshPending_LH (s : State H) (force : Bool) (h : LH s) : LH (s.refreshPending force).state := by
  unfold State.refreshPending; split
  · exact h
  · dsimp only; split
    · exact stepPriority_LH _ _ (LH.ofSame h rfl rfl)
    · exact h

theorem startChain_LH (s : State H) (h : LH s) : LH s.startChain.state := by
  unfold State.startChain; dsimp only
  exact stepPriority_LH _ _ (LH.ofSame h rfl rfl)

theorem preScan_LH (s : State H) (e : Account.Effect H) (h : LH s) : LH (s.preScan e).state := by
  unfold State.preScan; split
  · exact stepPriority_LH _ _ h
  · split
    · exact h
    · exact startChain_LH _ h
  · exact LH.ofSame h rfl rfl
  · exact h

theorem foldLH {α : Type} (l : List α) (f : State H → α → Stepped H) (hf : ∀ t a, LH t → LH (f t a).state)
    (acc : Stepped H) (h : LH acc.state) :
    LH (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact h
  | cons a l ih => exact ih _ (hf _ a h)

theorem preScanAll_LH (s : State H) (effects : Array (Account.Effect H)) (h : LH s) : LH (s.preScanAll effects).state := by
  unfold State.preScanAll
  rw [← Array.foldl_toList]
  exact foldLH _ (fun t e => t.preScan e) (fun t e ht => preScan_LH t e ht) _ h

theorem beforeRun_LH (s : State H) (x : Sync.Input H) (h : LH s) : LH (s.beforeRun x).state := by
  unfold State.beforeRun; split
  · exact refreshPending_LH _ _ h
  · exact h

theorem preRun_LH (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) (h : LH s) :
    LH (s.preRun x effects).state := by
  unfold State.preRun; split
  · split
    · exact preScanAll_LH _ _ h
    · exact h
  · exact h

theorem afterRun_LH (s : State H) (x : Sync.Input H) (h : LH s) : LH (s.afterRun x).state := by
  unfold State.afterRun; split
  · exact refreshPending_LH _ _ h
  · exact LH.ofSame h rfl rfl
  · exact h

theorem statusGlue_LH (s : State H) (st : SyncStatus) (h : LH s) : LH (s.statusGlue st).state := by
  unfold State.statusGlue; split
  · exact LH.ofSame h rfl rfl
  · exact LH.ofSame h rfl rfl

theorem glueOne_LH (s : State H) (e : Sync.Effect H)
    (h : LH s ∨ ∃ c cap, e = Sync.Effect.priority (.release c cap)) : LH (s.glueOne e).state := by
  cases e with
  | priority pe =>
    simp only [State.glueOne]
    rcases h with h | ⟨c, cap, h⟩
    · exact priorityGlue_LH _ _ (.inl h)
    · cases h; exact priorityGlue_LH _ _ (.inr ⟨c, cap, rfl⟩)
  | channels ce =>
    rcases h with h | ⟨_, _, h⟩
    · simp only [State.glueOne]; split
      · exact LH.ofSame h rfl rfl
      · exact h
    · cases h
  | account ae =>
    rcases h with h | ⟨_, _, h⟩
    · cases ae with
      | status st => exact statusGlue_LH s st h
      | _ => exact h
    · cases h
  | _ =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h

theorem glueFold_LH (l : List (Sync.Effect H)) (acc : Stepped H)
    (h : LH acc.state ∨ ∃ c cap, Sync.Effect.priority (.release c cap) ∈ l) :
    LH (l.foldl (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
      acc).state := by
  induction l generalizing acc with
  | nil =>
    rcases h with h | ⟨_, _, h⟩
    · exact h
    · cases h
  | cons e l ih =>
    simp only [List.foldl]
    apply ih
    by_cases he : ∃ c cap, e = Sync.Effect.priority (.release c cap)
    · left; exact glueOne_LH _ _ (.inr he)
    · rcases h with h | ⟨c, cap, hm⟩
      · left; exact glueOne_LH _ _ (.inl h)
      · rcases List.mem_cons.mp hm with h' | h'
        · exact absurd ⟨c, cap, h'.symm⟩ he
        · right; exact ⟨c, cap, h'⟩

theorem stepNow_LH (s : State H) (x : Sync.Input H) (h : LH s) : LH (s.stepNow x).state := by
  have hb := beforeRun_LH s x h
  unfold State.stepNow
  dsimp only
  apply afterRun_LH
  rw [← Array.foldl_toList]
  apply glueFold_LH
  cases hp : isPriority x with
  | false =>
    left
    apply preRun_LH
    rw [beforeRun_other s x hp]
    refine LH.ofSame h ?_ rfl
    simp only [State.unchanged]
    rw [stepMachine_state, stepWith_priority _ _ _ hp]
  | true =>
    cases x with
    | priority y =>
      rcases priorityStep_LH (s.beforeRun (.priority y)).state y hb with h' | ⟨c, cap, hm⟩
      · left; exact h'
      · right
        refine ⟨c, cap, ?_⟩
        simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map]
        exact ⟨_, by simpa using hm, rfl⟩
    | _ => simp [isPriority] at hp

theorem run_LH (s : State H) (h : LH s) : LH s.run.state := by
  unfold State.run
  split
  · exact LH.ofSame h (by simp only [Stepped.then]; rw [fire_sync]) (by simp only [Stepped.then]; exact fire_launchHold s)
  · apply stepNow_LH
    exact LH.ofSame h (by rw [asRun_sync, fire_sync, dropNext_sync]) (by rw [asRun_launchHold, fire_launchHold, dropNext_launchHold])

/-- In a run the first launch's hold only ends. -/
def LD (s t : State H) : Prop := t.glue.launchHold = true → s.glue.launchHold = true

theorem LD.ofEq {s t : State H} (h : t.glue.launchHold = s.glue.launchHold) : LD s t := fun ht => h ▸ ht

theorem LD.trans {s t u : State H} (h1 : LD s t) (h2 : LD t u) : LD s u := fun hu => h1 (h2 hu)

theorem priorityGlue_LD (s : State H) (e : Priority.Effect) : LD s (s.priorityGlue e).state := by
  unfold State.priorityGlue; split
  · exact LD.ofEq rfl
  · intro h; simp [State.release, State.handBack, State.withKept] at h
  · exact LD.ofEq rfl

theorem foldLD {α : Type} (l : List α) (f : State H → α → Stepped H) (hf : ∀ t a, LD t (f t a).state) (acc : Stepped H) :
    LD acc.state (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact LD.ofEq rfl
  | cons a l ih => exact LD.trans (hf acc.state a) (ih _)

theorem stepPriority_LD (s : State H) (y : Priority.Input) : LD s (s.stepPriority y).state := by
  unfold State.stepPriority; dsimp only
  rw [← Array.foldl_toList]
  exact LD.trans (LD.ofEq rfl) (foldLD _ (fun t e => t.priorityGlue e) priorityGlue_LD _)

theorem refreshPending_LD (s : State H) (force : Bool) : LD s (s.refreshPending force).state := by
  unfold State.refreshPending; split
  · exact LD.ofEq rfl
  · dsimp only; split
    · exact LD.trans (LD.ofEq rfl) (stepPriority_LD _ _)
    · exact LD.ofEq rfl

theorem preScan_LD (s : State H) (e : Account.Effect H) : LD s (s.preScan e).state := by
  unfold State.preScan; split
  · exact stepPriority_LD _ _
  · split
    · exact LD.ofEq rfl
    · unfold State.startChain; dsimp only; exact LD.trans (LD.ofEq rfl) (stepPriority_LD _ _)
  · exact LD.ofEq rfl
  · exact LD.ofEq rfl

theorem glueOne_LD (s : State H) (e : Sync.Effect H) : LD s (s.glueOne e).state := by
  cases e with
  | channels ce => simp only [State.glueOne]; split <;> exact LD.ofEq rfl
  | priority pe => exact priorityGlue_LD _ _
  | account ae =>
    cases ae with
    | status st => simp only [State.glueOne, State.statusGlue]; split <;> exact LD.ofEq rfl
    | _ => exact LD.ofEq rfl
  | _ => exact LD.ofEq rfl

theorem beforeRun_LD (s : State H) (x : Sync.Input H) : LD s (s.beforeRun x).state := by
  unfold State.beforeRun; split
  · exact refreshPending_LD _ _
  · exact LD.ofEq rfl

theorem preRun_LD (t : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) : LD t (t.preRun x effects).state := by
  unfold State.preRun; split
  · split
    · unfold State.preScanAll; rw [← Array.foldl_toList]
      exact foldLD _ (fun t e => t.preScan e) preScan_LD _
    · exact LD.ofEq rfl
  · exact LD.ofEq rfl

theorem afterRun_LD (t : State H) (x : Sync.Input H) : LD t (t.afterRun x).state := by
  unfold State.afterRun; split
  · exact refreshPending_LD _ _
  · exact LD.ofEq rfl
  · exact LD.ofEq rfl

theorem stepNow_LD (s : State H) (x : Sync.Input H) : LD s (s.stepNow x).state := by
  have g1 := beforeRun_LD s x
  have g3 := preRun_LD { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects
  have g4 := foldLD ((s.beforeRun x).state.stepMachine x).effects.toList (fun t e => t.glueOne e) glueOne_LD
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)
  have g5 := afterRun_LD (List.foldl (fun acc a => { state := (acc.state.glueOne a).state, effects := acc.effects ++ (acc.state.glueOne a).effects })
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)
    ((s.beforeRun x).state.stepMachine x).effects.toList).state x
  unfold State.stepNow
  dsimp only
  rw [← Array.foldl_toList]
  intro h
  exact g1 (g3 (g4 (g5 h)))

theorem run_LD (s : State H) : LD s s.run.state := by
  unfold State.run
  split
  · exact LD.ofEq (by simp only [Stepped.then]; exact fire_launchHold s)
  · exact LD.trans (LD.ofEq (by rw [asRun_launchHold, fire_launchHold, dropNext_launchHold])) (stepNow_LD _ _)

/-! ### A cap timer survives a step, or its fire waits in the inbox -/

/-- The cap's timer: the priority machine's token `u`, on the connected clock. -/
def CapTimer (tm : Timer) (u : Token) : Prop :=
  tm.domain = .priority ∧ tm.token = u ∧ tm.kind = .connected ∧ tm.wallAt = none

def capFire (u : Token) : Sync.Input H := .priority (.timerFired u)

theorem gate_timers (s : State H) (x : Sync.Input H) (tag : Option H) : (s.gate x tag).state.glue.timers = s.glue.timers := by
  unfold State.gate; split
  · rfl
  · split <;> rfl

theorem post_timers (s : State H) (x : Sync.Input H) (tag : Option H) : (s.post x tag).state.glue.timers = s.glue.timers := by
  unfold State.post
  have hf := holdPost_frame s x
  revert hf
  cases s.holdPost x with
  | consumed s' => intro hf; simp only [HoldRule.state, State.frame, Prod.mk.injEq] at hf; exact hf.2.1
  | pass s' => intro hf; simp only [HoldRule.state, State.frame, Prod.mk.injEq] at hf; rw [gate_timers]; exact hf.2.1

theorem fireOne_keeps (s : State H) (t tm : Timer) (h : tm ∈ s.glue.timers) (hne : tm ≠ t) :
    tm ∈ (s.fireOne t).state.glue.timers := by
  unfold State.fireOne
  rw [post_timers]
  simp only [State.dropTimer, List.mem_filter, bne_iff_ne, ne_eq]
  exact ⟨h, hne⟩

/-- A priority timer's fire joins the inbox (the priority machine runs before the start too). -/
theorem fireOne_posts (s : State H) (t : Timer) (hd : t.domain = .priority) :
    ({ input := capFire t.token, tag := none } : Posted H) ∈ (s.fireOne t).state.glue.pending := by
  unfold State.fireOne
  rw [hd]
  simp only [timerInput, State.post, State.holdPost, capFire]
  unfold State.gate
  split
  · simp [State.enqueue]
  · simp [beforeStartOf, State.enqueue]

theorem fireAll_pending (L : List Timer) (acc : Stepped H) (q : Posted H) (hq : q ∈ acc.state.glue.pending) :
    q ∈ (L.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.pending := by
  induction L generalizing acc with
  | nil => exact hq
  | cons t L ih =>
    apply ih
    simp only [Stepped.then, State.fireOne]
    exact post_pending _ _ _ _ hq

theorem fireAll_posts (L : List Timer) (acc : Stepped H) (t : Timer) (ht : t ∈ L) (hd : t.domain = .priority) :
    ({ input := capFire t.token, tag := none } : Posted H) ∈ (L.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.pending := by
  induction L generalizing acc with
  | nil => cases ht
  | cons t' L ih =>
    rcases List.mem_cons.mp ht with h | h
    · subst h
      exact fireAll_pending L _ _ (by simp only [Stepped.then]; exact fireOne_posts _ _ hd)
    · exact ih _ h

theorem fireAll_keeps (L : List Timer) (acc : Stepped H) (tm : Timer) (htm : tm ∈ acc.state.glue.timers) (hn : tm ∉ L) :
    tm ∈ (L.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.timers := by
  induction L generalizing acc with
  | nil => exact htm
  | cons t L ih =>
    apply ih
    · simp only [Stepped.then]
      exact fireOne_keeps _ _ _ htm (fun h => hn (h ▸ List.mem_cons_self))
    · exact fun h => hn (List.mem_cons_of_mem _ h)

theorem fireResume_timers (s : State H) : s.fireResume.state.glue.timers = s.glue.timers := by
  unfold State.fireResume
  split
  · split
    · dsimp only; split
      · rw [post_timers]
      · rfl
    · rfl
  · rfl

theorem fireResume_pending (s : State H) (q : Posted H) (hq : q ∈ s.glue.pending) : q ∈ s.fireResume.state.glue.pending := by
  unfold State.fireResume
  split
  · split
    · dsimp only; split
      · exact post_pending _ _ _ _ hq
      · exact hq
    · exact hq
  · exact hq

/-- `fire` keeps a cap timer that is not due, the clock before it, or puts its fire in the inbox. -/
theorem fire_cap (s : State H) (tm : Timer) (u : Token) (htm : tm ∈ s.glue.timers) (hc : CapTimer tm u) :
    (tm ∈ s.fire.state.glue.timers ∧ s.clock.connected < tm.due) ∨
      ({ input := capFire u, tag := none } : Posted H) ∈ s.fire.state.glue.pending := by
  obtain ⟨hd, ht, hk, _⟩ := hc
  unfold State.fire
  simp only [Stepped.then]
  by_cases hdue : tm.due ≤ s.now tm.kind
  · right
    apply fireResume_pending
    unfold State.fireAll
    have := fireAll_posts s.dueTimers s.unchanged tm
      (by simp only [State.dueTimers, List.mem_mergeSort, List.mem_filter]; exact ⟨htm, by simpa using hdue⟩) hd
    rw [ht] at this; exact this
  · left
    refine ⟨?_, ?_⟩
    · rw [fireResume_timers]
      unfold State.fireAll
      exact fireAll_keeps _ _ tm htm (by simp only [State.dueTimers, List.mem_mergeSort, List.mem_filter, not_and]; intro _; simpa using hdue)
    · rw [hk] at hdue; simp only [State.now] at hdue; omega

theorem rearmByWall_cap (s : State H) (tm : Timer) (u : Token) (htm : tm ∈ s.glue.timers) (hc : CapTimer tm u) :
    tm ∈ s.rearmByWall.state.glue.timers := by
  unfold State.rearmByWall
  refine foldl_inv (fun acc : Stepped H => tm ∈ acc.state.glue.timers) _ _ ?_ _ htm
  intro acc t ht hacc
  have hne : tm ≠ t := by
    intro h; subst h
    simp only [List.mem_mergeSort, List.mem_filter] at ht
    rw [hc.2.2.2] at ht; simp at ht
  split
  · split
    · simp only [Stepped.then]; exact fireOne_keeps _ _ _ hacc hne
    · simp only [State.withTimers, List.mem_map]
      exact ⟨tm, hacc, by rw [if_neg (by simpa using hne)]⟩
  · exact hacc

theorem flush_cap (s : State H) (slots : List Outbox.Slot) (tm : Timer) (u : Token) (htm : tm ∈ s.glue.timers)
    (hc : CapTimer tm u) : tm ∈ (s.flush slots).state.glue.timers := by
  unfold State.flush
  refine foldl_inv (fun acc : Stepped H => tm ∈ acc.state.glue.timers) _ _ ?_ _ htm
  intro acc x _ hacc
  split
  · rename_i t hfind
    have hdom := List.find?_some hfind
    simp only [Bool.and_eq_true, beq_iff_eq] at hdom
    have hne : tm ≠ t := by intro h; subst h; rw [hc.1] at hdom; cases hdom.1
    simp only [Stepped.then]; exact fireOne_keeps _ _ _ hacc hne
  · exact hacc

theorem then_pending (a : Stepped H) (b : State H → Stepped H) (hb : ∀ t, ∀ q ∈ t.glue.pending, q ∈ (b t).state.glue.pending)
    (q : Posted H) (hq : q ∈ a.state.glue.pending) : q ∈ (a.then b).state.glue.pending := by
  simp only [Stepped.then]; exact hb _ q hq

/-- What survives a step of the host: a cap timer stays, and the inbox only grows. -/
def Keeps (s t : State H) : Prop :=
  (∀ tm u, tm ∈ s.glue.timers → CapTimer tm u → tm ∈ t.glue.timers) ∧ (∀ q ∈ s.glue.pending, q ∈ t.glue.pending)

theorem Keeps.refl (s : State H) : Keeps s s := ⟨fun _ _ h _ => h, fun _ h => h⟩

theorem Keeps.trans {s t u : State H} (h1 : Keeps s t) (h2 : Keeps t u) : Keeps s u :=
  ⟨fun tm v h hc => h2.1 tm v (h1.1 tm v h hc) hc, fun q h => h2.2 q (h1.2 q h)⟩

theorem Keeps.post (s : State H) (x : Sync.Input H) (tag : Option H) : Keeps s (s.post x tag).state :=
  ⟨fun tm _ h _ => by rw [post_timers]; exact h, fun q h => post_pending _ _ _ _ h⟩

theorem Keeps.post_of (s t : State H) (x : Sync.Input H) (tag : Option H) (ht : t.glue.timers = s.glue.timers)
    (hp : t.glue.pending = s.glue.pending) : Keeps s (t.post x tag).state :=
  ⟨fun tm _ h _ => by rw [post_timers, ht]; exact h, fun q h => post_pending _ _ _ _ (hp ▸ h)⟩

theorem Keeps.same {s t : State H} (ht : t.glue.timers = s.glue.timers) (hp : t.glue.pending = s.glue.pending) : Keeps s t :=
  ⟨fun _ _ h _ => ht ▸ h, fun _ h => hp ▸ h⟩

theorem pace_keeps (s : State H) (p : Posted H) : Keeps s (s.pace p).state := by
  unfold State.pace; split
  · exact Keeps.same rfl rfl
  · split
    · exact Keeps.same rfl rfl
    · exact Keeps.same rfl rfl
    · exact Keeps.same rfl rfl

theorem onHost_keeps (s : State H) (x : HostInput H) : Keeps s (s.onHost x).state := by
  cases x with
  | launched =>
    unfold State.onHost; dsimp only
    have hl : ∀ t : State H, Keeps s t → Keeps s t.launchRefresh.state := by
      intro t ht; unfold State.launchRefresh; split
      · exact ht
      · exact ht
    apply hl
    refine Keeps.trans ?_ (Keeps.post _ _ _)
    cases hl' : s.glue.launched
    · simp only [hl', Bool.not_false, if_true, Bool.true_and]
      split
      · exact Keeps.post_of _ _ _ _ rfl rfl
      · exact Keeps.same rfl rfl
    · simp only [hl', Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      exact Keeps.refl _
  | storedStateRead b holes =>
    show Keeps s (s.onStoredStateRead b holes).state
    unfold State.onStoredStateRead; split
    · exact Keeps.same rfl rfl
    · exact Keeps.refl _
  | namedResets channels tops fromAccount =>
    unfold State.onHost; dsimp only
    have h' : Keeps s (if (fromAccount && s.isMainApp) = true then s.name channels tops else s) := by
      split
      · unfold State.name; dsimp only; split
        · exact Keeps.same rfl rfl
        · exact Keeps.refl _
      · exact Keeps.refl _
    split <;> split <;> first | exact h' | exact Keeps.trans h' (Keeps.post _ _ _)
  | owedResets channels =>
    unfold State.onHost; dsimp only
    split
    · exact Keeps.same rfl rfl
    · exact Keeps.post_of _ _ _ _ rfl rfl
  | pageCommitted commit tag positions =>
    unfold State.onHost; dsimp only
    refine foldl_inv (fun acc : Stepped H => Keeps s acc.state) _ _ ?_ _ (Keeps.refl _)
    intro acc p _ hacc
    exact Keeps.trans hacc (pace_keeps _ _)
  | firstPage entries holeAbove =>
    unfold State.onHost; dsimp only
    split
    · exact Keeps.refl _
    · exact Keeps.post_of _ _ _ _ rfl rfl
  | firstPageChainEnd chain =>
    unfold State.onHost; dsimp only
    split
    · exact Keeps.post _ _ _
    · exact Keeps.refl _
  | refreshEnabled =>
    show Keeps s ({ s with glue := { s.glue with refreshEnabled := true } } : State H).launchRefresh.state
    have hl : ∀ t : State H, Keeps t t.launchRefresh.state := by
      intro t; unfold State.launchRefresh; split
      · exact Keeps.same rfl rfl
      · exact Keeps.refl _
    exact Keeps.trans (t := ({ s with glue := { s.glue with refreshEnabled := true } } : State H)) (Keeps.same rfl rfl) (hl _)
  | foreground =>
    unfold State.onHost; dsimp only
    simp only [Stepped.then]
    have hr : ∀ t : State H, Keeps s t → Keeps s t.rearmByWall.state := by
      intro t ht
      refine ⟨fun tm u h hc => rearmByWall_cap t tm u (ht.1 tm u h hc) hc, fun q h => ?_⟩
      have hq := ht.2 q h
      unfold State.rearmByWall
      refine foldl_inv (fun acc : Stepped H => q ∈ acc.state.glue.pending) _ _ ?_ _ hq
      intro acc tt _ hacc
      split
      · split
        · simp only [Stepped.then, State.fireOne]; exact post_pending _ _ _ _ hacc
        · exact hacc
      · exact hacc
    apply hr
    split
    · exact Keeps.post_of _ _ _ _ rfl rfl
    · exact Keeps.refl _
  | wake => exact Keeps.refl _
  | connected on => exact Keeps.same rfl rfl
  | outboxFlush slots =>
    show Keeps s (s.flush slots).state
    refine ⟨fun tm u h hc => flush_cap s slots tm u h hc, fun q h => ?_⟩
    unfold State.flush
    refine foldl_inv (fun acc : Stepped H => q ∈ acc.state.glue.pending) _ _ ?_ _ h
    intro acc x _ hacc
    split
    · simp only [Stepped.then, State.fireOne]; exact post_pending _ _ _ _ hacc
    · exact hacc

/-! ### Through a run -/

/-- A run keeps a cap timer that is not due, the clock before it, or puts its fire in the inbox; and keeps every
inbox entry but the one it takes. -/
theorem run_capTimer (s : State H) (tm : Timer) (u : Token) (htm : tm ∈ s.glue.timers) (hc : CapTimer tm u) :
    (tm ∈ s.run.state.glue.timers ∧ s.clock.connected < tm.due) ∨
      ({ input := capFire u, tag := none } : Posted H) ∈ s.run.state.glue.pending := by
  unfold State.run
  split
  · simp only [Stepped.then]
    rcases fire_cap s tm u htm hc with h | h
    · exact .inl h
    · exact .inr h
  · rename_i p _
    dsimp only
    have hf := stepNow_frame (s.dropNext.fire.state.asRun p.input).1 (s.dropNext.fire.state.asRun p.input).2
    have ha := asRun_frame s.dropNext.fire.state p.input
    simp only [State.frame, Prod.mk.injEq] at hf ha
    have hd : tm ∈ s.dropNext.glue.timers := by
      unfold State.dropNext; split
      · exact htm
      · split <;> exact htm
    rcases fire_cap s.dropNext tm u hd hc with ⟨h1, h2⟩ | h
    · have hck : s.dropNext.clock = s.clock := by
        unfold State.dropNext
        split
        · rfl
        · split <;> rfl
      left; exact ⟨by rw [hf.2.1, ha.2.1]; exact h1, hck ▸ h2⟩
    · right; rw [hf.1, ha.1]; exact h

theorem run_pending (s : State H) (q : Posted H) (hq : q ∈ s.glue.pending) :
    q ∈ s.run.state.glue.pending ∨ s.glue.pending.head? = some q := by
  unfold State.run
  split
  · left; simp only [Stepped.then]; exact fire_pending s q hq
  · rename_i p _
    dsimp only
    have hf := stepNow_frame (s.dropNext.fire.state.asRun p.input).1 (s.dropNext.fire.state.asRun p.input).2
    have ha := asRun_frame s.dropNext.fire.state p.input
    simp only [State.frame, Prod.mk.injEq] at hf ha
    cases hp : s.glue.pending with
    | nil => rw [hp] at hq; cases hq
    | cons a rest =>
      rw [hp] at hq
      rcases List.mem_cons.mp hq with h | h
      · right; rw [h]; rfl
      · left
        rw [hf.1, ha.1]
        apply fire_pending
        unfold State.dropNext; rw [hp]; exact h

theorem run_priority_state (s : State H) (p : Posted H) (y : Priority.Input) (hn : s.next = some p) (hp : p.input = .priority y)
    (hy : ∀ cs hole q, y ≠ .firstPage cs hole q) (hy' : ∀ q, y ≠ .pending q) :
    s.run.state.sync.priority = ((s.dropNext.fire.state.beforeRun (.priority y)).state.sync.priority.step y).state := by
  unfold State.run
  rw [hn]
  dsimp only
  have hr : s.dropNext.fire.state.asRun p.input = (s.dropNext.fire.state, .priority y) := by
    rw [hp]; cases y with
    | firstPage cs hole q => exact absurd rfl (hy cs hole q)
    | pending q => exact absurd rfl (hy' q)
    | _ => rfl
  rw [hr]
  have := (stepNow_priority_state s.dropNext.fire.state y).1
  rw [this]

/-- The cap's own fire ends the hold: after the run the priority machine has no cap. -/
theorem run_capFire (s : State H) (p : Posted H) (u : Token) (hn : s.next = some p) (hp : p.input = capFire u)
    (ht : s.sync.priority.timer = some u) (hok : s.sync.priority.timerOk) (hk : s.sync.priority.policy.kind = .mainApp) :
    s.run.state.sync.priority.timer = none := by
  rw [run_priority_state s p (.timerFired u) hn hp (fun _ _ _ h => by cases h) (fun _ h => by cases h)]
  simp only [State.beforeRun, State.unchanged]
  rw [fire_sync, dropNext_sync]
  rcases timerFired_releases _ u ht hok with h | h
  · exact h
  · rw [hk] at h; cases h

/-- The first launch's `chainStarted` holds: after its run the priority machine holds. -/
theorem run_chainStarted (s : State H) (p : Posted H) (hn : s.next = some p) (hp : p.input = .priority .chainStarted)
    (hk : s.sync.priority.policy.kind = .mainApp) : s.run.state.sync.priority.held = true := by
  rw [run_priority_state s p .chainStarted hn hp (fun _ _ _ h => by cases h) (fun _ h => by cases h)]
  simp only [State.beforeRun, State.unchanged]
  rw [fire_sync, dropNext_sync, Priority.step_main _ _ hk]
  exact (Priority.onChainStarted_fields _).2.2.2.2

/-! ### The step's tail -/

theorem absorb_timers_sub (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) (tm : Timer)
    (h : tm ∈ s.glue.timers) : tm ∈ (s.absorb ran effects).state.glue.timers := by
  unfold State.absorb
  rw [← Array.foldl_toList]
  refine foldl_inv (fun acc : Stepped H => tm ∈ acc.state.glue.timers) _ _ ?_ _ h
  intro acc e _ hacc
  split
  · split
    · unfold State.absorbOne
      split
      · simp only [State.addTimer, List.mem_append]; exact .inl hacc
      · split <;> (simp only [State.addTimer, List.mem_append]; exact .inl hacc)
      · split
        · simp only [State.addTimer, List.mem_append]; exact .inl hacc
        · simp only [State.addTimer, List.mem_append]; exact .inl hacc
      · simp only [State.addTimer, List.mem_append]; exact .inl hacc
    · exact hacc
  · exact hacc

theorem absorb_clock (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.clock = s.clock := by
  unfold State.absorb
  apply arrayFoldl_field (fun t : State H => t.clock)
  intro acc e
  split
  · split
    · unfold State.absorbOne
      split
      · rfl
      · split <;> rfl
      · split <;> rfl
      · rfl
    · rfl
  · rfl

/-- The tail keeps the machines, the clock, the inbox, the launch hold and the config, and only adds timers. -/
theorem tail_facts (st : Stepped H) (ran : Option (Sync.Input H)) :
    let t := ((st.state.absorb ran st.effects).withWake).state
    t.sync = st.state.sync ∧ t.clock = st.state.clock ∧ t.glue.pending = st.state.glue.pending ∧
      t.glue.launchHold = st.state.glue.launchHold ∧ t.config = st.state.config ∧
      (∀ tm ∈ st.state.glue.timers, tm ∈ t.glue.timers) := by
  have hf := withWake_frame (st.state.absorb ran st.effects)
  simp only [State.frame, Prod.mk.injEq] at hf
  have hw : ((st.state.absorb ran st.effects).withWake).state.clock = (st.state.absorb ran st.effects).state.clock := by
    unfold Stepped.withWake; dsimp only; split <;> rfl
  refine ⟨by rw [withWake_sync, absorb_sync], by rw [hw, absorb_clock], by rw [hf.1, absorb_pending],
    by rw [withWake_launchHold, absorb_launchHold], by rw [ck_config (withWake_ck _), (absorb_ck _ _ _).1], ?_⟩
  intro tm h
  rw [hf.2.1]
  exact absorb_timers_sub _ _ _ tm h

/-! ### The invariant -/

/-- Where the cap `u` is: an armed connected timer not passed and at most the cap ahead, or its fire in the inbox. -/
def CapW (s : State H) (u : Token) : Prop :=
  (∃ tm ∈ s.glue.timers, CapTimer tm u ∧ s.clock.connected < tm.due ∧ tm.due ≤ s.clock.connected + s.config.capMillis) ∨
    ∃ q ∈ s.glue.pending, q.input = capFire u

/-- The hold's invariant: the priority machine's hold has its cap where `CapW` says; the first launch's hold, while the
priority machine does not hold, has its `chainStarted` in the inbox; the caps agree; the priority machine is the main
app's exactly when the core is, and on the extension's core nothing holds. -/
def RInv (s : State H) : Prop :=
  s.sync.priority.timerOk ∧ (∀ u, s.sync.priority.timer = some u → CapW s u) ∧
    (s.glue.launchHold = true → s.sync.priority.held = false → ∃ q ∈ s.glue.pending, q.input = .priority .chainStarted) ∧
    CapOk s ∧ (s.sync.priority.policy.kind = .mainApp ↔ s.config.kind = .mainApp) ∧
    (s.sync.priority.policy.kind = .notificationExtension → s.sync.priority.held = false ∧ s.glue.launchHold = false)

theorem prioritySteps_props (p : Priority.State) (xs : List Priority.Input) (h : p.timerOk) :
    (prioritySteps p xs).timerOk ∧ (prioritySteps p xs).policy = p.policy ∧
      (p.policy.kind = .notificationExtension → prioritySteps p xs = p) := by
  induction xs generalizing p with
  | nil => exact ⟨h, rfl, fun _ => rfl⟩
  | cons x xs ih =>
    simp only [prioritySteps, List.foldl] at ih ⊢
    have := ih (p.step x).state (Priority.step_timerOk p x h)
    refine ⟨this.1, this.2.1.trans (Priority.step_policy p x), fun hk => ?_⟩
    rw [Priority.ext_inert p x hk] at this ⊢
    exact this.2.2 hk

theorem launchRefresh_launchHold (s : State H) : s.launchRefresh.state.glue.launchHold = s.glue.launchHold := by
  unfold State.launchRefresh; split <;> rfl

theorem launchRefresh_pending (s : State H) : s.launchRefresh.state.glue.pending = s.glue.pending := by
  unfold State.launchRefresh; split <;> rfl

theorem gate_launchHold' (s : State H) (x : Sync.Input H) (tag : Option H) :
    (s.post x tag).state.glue.launchHold = s.glue.launchHold := post_launchHold s x tag

/-- A host input changes the first launch's hold only at the first launch, which on the main app's core posts the
priority machine's `chainStarted`. -/
theorem onHost_launchHold (s : State H) (x : HostInput H) :
    (s.onHost x).state.glue.launchHold = s.glue.launchHold ∨
      ((s.onHost x).state.glue.launchHold = true → s.isMainApp = true ∧
        ∃ q ∈ (s.onHost x).state.glue.pending, q.input = .priority .chainStarted) := by
  have hp : ∀ (t : State H) (y : Sync.Input H) (tag : Option H), (t.post y tag).state.glue.launchHold = t.glue.launchHold :=
    fun t y tag => post_launchHold t y tag
  cases x with
  | launched =>
    unfold State.onHost; dsimp only
    rw [launchRefresh_launchHold, hp, launchRefresh_pending]
    cases hl : s.glue.launched
    · simp only [hl, Bool.not_false, if_true, Bool.true_and]
      right
      split
      · rename_i hm
        intro _
        refine ⟨by simpa [State.isMainApp] using hm, { input := .priority .chainStarted, tag := none }, ?_, rfl⟩
        apply post_pending
        simp only [State.post, State.holdPost]
        unfold State.gate
        split
        · simp [State.enqueue]
        · simp [beforeStartOf, State.enqueue]
      · rename_i hm
        intro h
        exfalso
        simp only [State.unchanged] at h
        exact hm (by simpa [State.isMainApp] using h)
    · simp only [hl, Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      left; rfl
  | storedStateRead b holes =>
    left; show (s.onStoredStateRead b holes).state.glue.launchHold = _
    unfold State.onStoredStateRead; split <;> rfl
  | namedResets channels tops fromAccount =>
    left
    unfold State.onHost; dsimp only
    have h' : (if (fromAccount && s.isMainApp) = true then s.name channels tops else s).glue.launchHold = s.glue.launchHold := by
      split
      · unfold State.name; dsimp only; split <;> rfl
      · rfl
    split <;> split <;> first | exact h' | (rw [hp]; exact h')
  | owedResets channels =>
    left; unfold State.onHost; dsimp only
    split
    · rfl
    · rw [hp]
  | pageCommitted commit tag positions =>
    left; unfold State.onHost; dsimp only
    exact foldl_field (fun t : State H => t.glue.launchHold)
      (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects }) _
      (fun acc p => by simp only; unfold State.pace; split
                       · rfl
                       · split <;> rfl) _
  | firstPage entries holeAbove =>
    left; unfold State.onHost; dsimp only
    split
    · rfl
    · rw [hp]; rfl
  | firstPageChainEnd chain =>
    left; unfold State.onHost; dsimp only
    split
    · rw [hp]
    · rfl
  | refreshEnabled =>
    left; show ({ s with glue := { s.glue with refreshEnabled := true } } : State H).launchRefresh.state.glue.launchHold = _
    rw [launchRefresh_launchHold]
  | foreground =>
    left; unfold State.onHost; dsimp only
    simp only [Stepped.then]
    have hr : ∀ t : State H, t.rearmByWall.state.glue.launchHold = t.glue.launchHold := by
      intro t; unfold State.rearmByWall
      exact foldl_field (fun t : State H => t.glue.launchHold) _ _ (fun acc t => by
        split
        · split
          · simp only [Stepped.then, State.fireOne]; rw [hp]; rfl
          · rfl
        · rfl) _
    rw [hr]
    split
    · rw [hp]
    · rfl
  | wake => left; rfl
  | connected on => left; rfl
  | outboxFlush slots =>
    left; show (s.flush slots).state.glue.launchHold = _
    unfold State.flush
    exact foldl_field (fun t : State H => t.glue.launchHold) _ _ (fun acc x => by
      split
      · simp only [Stepped.then, State.fireOne]; rw [hp]; rfl
      · rfl) _

/-! ### A step keeps the invariant -/

theorem tail_full (st : Stepped H) (ran : Option (Sync.Input H)) :
    ((st.state.absorb ran st.effects).withWake).state.sync = st.state.sync ∧
    ((st.state.absorb ran st.effects).withWake).state.clock = st.state.clock ∧
    ((st.state.absorb ran st.effects).withWake).state.glue.pending = st.state.glue.pending ∧
    ((st.state.absorb ran st.effects).withWake).state.glue.launchHold = st.state.glue.launchHold ∧
    ((st.state.absorb ran st.effects).withWake).state.config = st.state.config ∧
    (∀ tm ∈ st.state.glue.timers, tm ∈ ((st.state.absorb ran st.effects).withWake).state.glue.timers) ∧
    (∀ u m, capEffect u m ∈ st.effects.toList →
      ∃ tm ∈ ((st.state.absorb ran st.effects).withWake).state.glue.timers, CapTimer tm u ∧
        tm.due = st.state.clock.connected + m) := by
  have ht := tail_facts st ran
  simp only at ht
  refine ⟨ht.1, ht.2.1, ht.2.2.1, ht.2.2.2.1, ht.2.2.2.2.1, ht.2.2.2.2.2, ?_⟩
  intro u m hm
  obtain ⟨tm, htm, hc, hd⟩ := absorb_cap st.state ran st.effects u m hm
  have hf := withWake_frame (st.state.absorb ran st.effects)
  simp only [State.frame, Prod.mk.injEq] at hf
  exact ⟨tm, by rw [hf.2.1]; exact htm, ⟨hc.1, hc.2.1, hc.2.2.1, hc.2.2.2⟩, hd⟩

theorem step_facts (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync = ((s.takeClock c).stepInput i).state.sync ∧
    (s.step c i).state.clock = ((s.takeClock c).stepInput i).state.clock ∧
    (s.step c i).state.glue.pending = ((s.takeClock c).stepInput i).state.glue.pending ∧
    (s.step c i).state.glue.launchHold = ((s.takeClock c).stepInput i).state.glue.launchHold ∧
    (s.step c i).state.config = ((s.takeClock c).stepInput i).state.config ∧
    (∀ tm ∈ ((s.takeClock c).stepInput i).state.glue.timers, tm ∈ (s.step c i).state.glue.timers) ∧
    (∀ u m, capEffect u m ∈ ((s.takeClock c).stepInput i).effects.toList →
      ∃ tm ∈ (s.step c i).state.glue.timers, CapTimer tm u ∧ tm.due = ((s.takeClock c).stepInput i).state.clock.connected + m) := by
  unfold State.step
  dsimp only
  exact tail_full _ _

/-- What an input step keeps of a cap and of the inbox. -/
def CapKeep (T st : State H) : Prop :=
  ∀ tm u, tm ∈ T.glue.timers → CapTimer tm u →
    (tm ∈ st.glue.timers ∧ T.clock.connected < tm.due) ∨ ∃ q ∈ st.glue.pending, q.input = capFire u

theorem fire_capKeep (X : State H) : CapKeep X X.fire.state := by
  intro tm u htm hc
  rcases fire_cap X tm u htm hc with h | h
  · exact .inl h
  · exact .inr ⟨_, h, rfl⟩

theorem post_input (T : State H) (x : Sync.Input H) (tag : H) :
    let st := (T.stepInput (.post x tag)).state
    st.sync = T.sync ∧ st.clock = T.clock ∧ st.config = T.config ∧ st.glue.launchHold = T.glue.launchHold ∧
      CapKeep T st ∧ ∀ q ∈ T.glue.pending, q ∈ st.glue.pending := by
  simp only [State.stepInput, Stepped.then]
  have hpk := post_ck T x (some tag)
  have hfk := fire_ck (T.post x (some tag)).state
  refine ⟨by rw [fire_sync, post_sync], by rw [ck_clock hfk, ck_clock hpk], by rw [ck_config hfk, ck_config hpk],
    by rw [fire_launchHold, post_launchHold], ?_, fun q hq => fire_pending _ _ (post_pending _ _ _ _ hq)⟩
  intro tm u htm hc
  have h := fire_capKeep (T.post x (some tag)).state tm u (by rw [post_timers]; exact htm) hc
  rw [ck_clock hpk] at h
  exact h

theorem host_input (T : State H) (x : HostInput H) :
    let st := (T.stepInput (.host x)).state
    st.sync = T.sync ∧ st.clock = T.clock ∧ st.config = T.config ∧
      (st.glue.launchHold = T.glue.launchHold ∨ (st.glue.launchHold = true → T.isMainApp = true ∧
        ∃ q ∈ st.glue.pending, q.input = .priority .chainStarted)) ∧
      CapKeep T st ∧ ∀ q ∈ T.glue.pending, q ∈ st.glue.pending := by
  simp only [State.stepInput, Stepped.then]
  obtain ⟨hcfg, _, _, hclk, _⟩ := onHost_ck T x
  have hfk := fire_ck (T.onHost x).state
  have hk := onHost_keeps T x
  refine ⟨by rw [fire_sync, onHost_sync], by rw [ck_clock hfk, hclk], by rw [ck_config hfk, hcfg], ?_, ?_,
    fun q hq => fire_pending _ _ (hk.2 q hq)⟩
  · rw [fire_launchHold]
    rcases onHost_launchHold T x with h | h
    · exact .inl h
    · right; intro hl; obtain ⟨hm, q, hq, hqi⟩ := h hl; exact ⟨hm, q, fire_pending _ _ hq, hqi⟩
  · intro tm u htm hc
    have h := fire_capKeep (T.onHost x).state tm u (hk.1 tm u htm hc) hc
    rw [hclk] at h
    exact h

theorem run_input (T : State H) :
    let st := T.stepInput .run
    st.state.clock = T.clock ∧ st.state.config = T.config ∧ CapKeep T st.state ∧
      (∀ q ∈ T.glue.pending, q ∈ st.state.glue.pending ∨ T.next = some q) ∧
      (CapOk T → TT T st.state st.effects) ∧ LD T st.state ∧ (LH T → LH st.state) := by
  simp only [State.stepInput]
  have hk := run_ck T
  refine ⟨ck_clock hk, ck_config hk, ?_, ?_, fun hc => (run_glued T hc).1, run_LD T, run_LH T⟩
  · intro tm u htm hc
    rcases run_capTimer T tm u htm hc with h | h
    · exact .inl h
    · exact .inr ⟨_, h, rfl⟩
  · intro q hq
    rcases run_pending T q hq with h | h
    · exact .inl h
    · right
      unfold State.next
      cases hp : T.glue.pending with
      | nil => rw [hp] at hq; cases hq
      | cons a rest => rw [hp] at h; simp at h; rw [h]

theorem capW_carry_timer (s st F : State H) (u : Token) (hk : CapKeep (s.takeClock c) st)
    (hFc : F.clock = (s.takeClock c).clock) (hFp : F.glue.pending = st.glue.pending) (hFcfg : F.config = s.config)
    (hFt : ∀ tm ∈ st.glue.timers, tm ∈ F.glue.timers) (tm : Timer) (htm : tm ∈ s.glue.timers) (hc : CapTimer tm u)
    (hle : tm.due ≤ s.clock.connected + s.config.capMillis) : CapW F u := by
  rcases hk tm u htm hc with ⟨h1, h2⟩ | ⟨q, hq, hqi⟩
  · left
    refine ⟨tm, hFt tm h1, hc, by rw [hFc]; exact h2, ?_⟩
    rw [hFc, hFcfg]
    simp only [State.takeClock]
    omega
  · right; exact ⟨q, by rw [hFp]; exact hq, hqi⟩

theorem capW_carry (s st F : State H) (u : Token) (hk : CapKeep (s.takeClock c) st)
    (hp : ∀ q ∈ s.glue.pending, q ∈ st.glue.pending ∨ False)
    (hFc : F.clock = (s.takeClock c).clock) (hFp : F.glue.pending = st.glue.pending) (hFcfg : F.config = s.config)
    (hFt : ∀ tm ∈ st.glue.timers, tm ∈ F.glue.timers) (h : CapW s u) : CapW F u := by
  rcases h with ⟨tm, htm, hc, hlt, hle⟩ | ⟨q, hq, hqi⟩
  · rcases hk tm u htm hc with ⟨h1, h2⟩ | ⟨q, hq, hqi⟩
    · left
      refine ⟨tm, hFt tm h1, hc, by rw [hFc]; exact h2, ?_⟩
      rw [hFc, hFcfg]
      simp only [State.takeClock]
      omega
    · right; exact ⟨q, by rw [hFp]; exact hq, hqi⟩
  · rcases hp q hq with h | h
    · right; exact ⟨q, by rw [hFp]; exact h, hqi⟩
    · exact h.elim

theorem step_RInv (s : State H) (c : Clock) (i : Input H) (h : RInv s) (hcap : 0 < s.config.capMillis) :
    RInv (s.step c i).state := by
  obtain ⟨hok, hcw, hlh, hco, hkind, hext⟩ := h
  obtain ⟨sfs, sfc, sfp, sfl, sfcfg, sft, sfa⟩ := step_facts s c i
  obtain ⟨xs, hxs⟩ := one_priority_steps s c i
  have hpp := prioritySteps_props s.sync.priority xs hok
  have hcfg : ((s.takeClock c).stepInput i).state.config = s.config := by
    cases i with
    | post x tag => exact (post_input _ x tag).2.2.1
    | host x => exact (host_input _ x).2.2.1
    | run => exact (run_input _).2.1
  have hclk : ((s.takeClock c).stepInput i).state.clock = (s.takeClock c).clock := by
    cases i with
    | post x tag => exact (post_input _ x tag).2.1
    | host x => exact (host_input _ x).2.1
    | run => exact (run_input _).1
  have hF : (s.step c i).state.config = s.config := sfcfg.trans hcfg
  have hFc : (s.step c i).state.clock = (s.takeClock c).clock := sfc.trans hclk
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · rw [hxs]; exact hpp.1
  · intro u hu
    rw [sfs] at hu
    cases i with
    | post x tag =>
      have hi := post_input (s.takeClock c) x tag
      rw [hi.1] at hu
      exact capW_carry s _ _ u hi.2.2.2.2.1 (fun q hq => .inl (hi.2.2.2.2.2 q hq)) hFc sfp hF sft (hcw u hu)
    | host x =>
      have hi := host_input (s.takeClock c) x
      rw [hi.1] at hu
      exact capW_carry s _ _ u hi.2.2.2.2.1 (fun q hq => .inl (hi.2.2.2.2.2 q hq)) hFc sfp hF sft (hcw u hu)
    | run =>
      have hi := run_input (s.takeClock c)
      rcases hi.2.2.2.2.1 hco u hu with hs | ⟨m, hm, hmc⟩
      · -- the cap the step had
        rcases hcw u hs with ⟨tm, htm, hc, hlt, hle⟩ | ⟨q, hq, hqi⟩
        · exact capW_carry_timer s _ _ u hi.2.2.1 hFc sfp hF sft tm htm hc hle
        · rcases hi.2.2.2.1 q hq with hq' | hn
          · right; exact ⟨q, by rw [sfp]; exact hq', hqi⟩
          · exfalso
            by_cases hk : s.sync.priority.policy.kind = .mainApp
            · have := run_capFire (s.takeClock c) q u hn hqi hs hok hk
              simp only [State.stepInput] at hu
              rw [this] at hu; cases hu
            · have hx : s.sync.priority.policy.kind = .notificationExtension := by
                cases hh : s.sync.priority.policy.kind
                · exact absurd hh hk
                · rfl
              have hnh := (hext hx).1
              unfold Priority.State.timerOk at hok
              rw [hnh, show s.sync.priority.timer = some u from hs] at hok; cases hok
      · obtain ⟨tm, htm, hc, hd⟩ := sfa u m hm
        left
        refine ⟨tm, htm, hc, ?_, ?_⟩
        · rw [hd, hFc, hclk, hmc]; simp only [State.takeClock] at hcap ⊢; omega
        · rw [hd, hFc, hclk, hmc, hF]; simp only [State.takeClock]; omega
  · intro hl hnh
    rw [sfl] at hl
    rw [sfs] at hnh
    cases i with
    | post x tag =>
      have hi := post_input (s.takeClock c) x tag
      rw [hi.2.2.2.1] at hl
      rw [hi.1] at hnh
      obtain ⟨q, hq, hqi⟩ := hlh hl hnh
      exact ⟨q, by rw [sfp]; exact hi.2.2.2.2.2 q hq, hqi⟩
    | host x =>
      have hi := host_input (s.takeClock c) x
      rw [hi.1] at hnh
      rcases hi.2.2.2.1 with he | he
      · rw [he] at hl
        obtain ⟨q, hq, hqi⟩ := hlh hl hnh
        exact ⟨q, by rw [sfp]; exact hi.2.2.2.2.2 q hq, hqi⟩
      · obtain ⟨_, q, hq, hqi⟩ := he hl
        exact ⟨q, by rw [sfp]; exact hq, hqi⟩
    | run =>
      have hi := run_input (s.takeClock c)
      have hlT : s.glue.launchHold = true := hi.2.2.2.2.2.1 hl
      by_cases hph : s.sync.priority.held = true
      · exfalso
        rcases hi.2.2.2.2.2.2 (.inl hph) with h' | h'
        · simp only [State.stepInput] at hnh h'; rw [hnh] at h'; cases h'
        · rw [h'] at hl; cases hl
      · obtain ⟨q, hq, hqi⟩ := hlh hlT (by simpa using hph)
        rcases hi.2.2.2.1 q hq with hq' | hn
        · exact ⟨q, by rw [sfp]; exact hq', hqi⟩
        · exfalso
          by_cases hk : s.sync.priority.policy.kind = .mainApp
          · have := run_chainStarted (s.takeClock c) q hn hqi hk
            simp only [State.stepInput] at hnh
            rw [this] at hnh; cases hnh
          · have hx : s.sync.priority.policy.kind = .notificationExtension := by
              cases hh : s.sync.priority.policy.kind
              · exact absurd hh hk
              · rfl
            rw [(hext hx).2] at hlT; cases hlT
  · unfold CapOk; rw [hxs, hpp.2.1, hF]; exact hco
  · rw [hxs, hpp.2.1, hF]; exact hkind
  · intro hx'
    rw [hxs, hpp.2.1] at hx'
    refine ⟨by rw [hxs, hpp.2.2 hx']; exact (hext hx').1, ?_⟩
    rw [sfl]
    cases i with
    | post x tag => rw [(post_input (s.takeClock c) x tag).2.2.2.1]; exact (hext hx').2
    | host x =>
      rcases (host_input (s.takeClock c) x).2.2.2.1 with he | he
      · rw [he]; exact (hext hx').2
      · cases hh : ((s.takeClock c).stepInput (.host x)).state.glue.launchHold
        · rfl
        · exfalso
          have hm := (he hh).1
          have := hkind.mpr (by simpa [State.isMainApp, State.takeClock] using hm)
          rw [hx'] at this; cases this
    | run =>
      cases hh : ((s.takeClock c).stepInput .run).state.glue.launchHold
      · rfl
      · exfalso
        have := (run_input (s.takeClock c)).2.2.2.2.2.1 hh
        simp only [State.takeClock] at this
        rw [(hext hx').2] at this; cases this

theorem step_config (s : State H) (c : Clock) (i : Input H) : (s.step c i).state.config = s.config := by
  have hcfg : ((s.takeClock c).stepInput i).state.config = s.config := by
    cases i with
    | post x tag => exact (post_input _ x tag).2.2.1
    | host x => exact (host_input _ x).2.2.1
    | run => exact (run_input _).2.1
  exact (step_facts s c i).2.2.2.2.1.trans hcfg

theorem rinv_initial (cfg : Config) : RInv (initial cfg : State H) := by
  refine ⟨rfl, fun u hu => by simp [initial, Priority.initial] at hu, fun hl => by simp [initial] at hl, rfl, ?_, ?_⟩
  · simp only [initial, Priority.initial, priorityKind]
    cases cfg.kind <;> simp
  · intro _; exact ⟨rfl, rfl⟩

theorem reaches_config {cfg : Config} {s : State H} (h : Reaches cfg s) : s.config = cfg := by
  induction h with
  | initial => rfl
  | step c i _ ih => rw [step_config]; exact ih

theorem rinv_reaches {cfg : Config} {s : State H} (h : Reaches cfg s) (hcap : 0 < cfg.capMillis) : RInv s := by
  induction h with
  | initial => exact rinv_initial cfg
  | step c i hr ih => exact step_RInv _ c i ih (by rw [reaches_config hr]; exact hcap)

/-- What ends or arms the hold waits in the inbox: the cap's fire, or the first launch's `chainStarted`. -/
def State.releaseQueued (s : State H) : Prop :=
  ∃ q ∈ s.glue.pending, (∃ u, s.sync.priority.timer = some u ∧ q.input = capFire u) ∨ q.input = .priority .chainStarted

/-! ### Every cap a step starts is the policy's -/

/-- Every cap the effects start is the config's cap. -/
def CE (s : State H) (E : Array (Effect H)) : Prop := ∀ u m, capEffect u m ∈ E.toList → m = s.config.capMillis

theorem CE.append {s : State H} {E F : Array (Effect H)} (h1 : CE s E) (h2 : CE s F) : CE s (E ++ F) := by
  intro u m h
  rw [Array.toList_append, List.mem_append] at h
  rcases h with h | h
  · exact h1 u m h
  · exact h2 u m h

theorem CE.glue {s : State H} {E : Array (Effect H)} (h : GlueOnly E) : CE s E := by
  intro u m hm; have := h _ hm; simp [capEffect, Effect.domain?] at this

theorem CE.empty (s : State H) : CE s (#[] : Array (Effect H)) := by intro u m h; simp at h

theorem foldl_from {α : Type} (l : List α) (f : State H → α → Stepped H) (acc : Stepped H) (x : Effect H)
    (h : x ∈ (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).effects.toList) :
    x ∈ acc.effects.toList ∨ ∃ a ∈ l, ∃ t, x ∈ (f t a).effects.toList := by
  induction l generalizing acc with
  | nil => exact .inl h
  | cons a l ih =>
    rcases ih _ h with h' | ⟨b, hb, t, ht⟩
    · rw [Array.toList_append, List.mem_append] at h'
      rcases h' with h'' | h''
      · exact .inl h''
      · exact .inr ⟨a, List.mem_cons_self, _, h''⟩
    · exact .inr ⟨b, List.mem_cons_of_mem _ hb, t, ht⟩

theorem priorityGlue_cap (s : State H) (e : Priority.Effect) (u : Token) (m : Nat)
    (h : capEffect u m ∈ (s.priorityGlue e).effects.toList) : e = .startTimer u m := by
  cases e with
  | hold c =>
    simp only [State.priorityGlue, Array.toList_append, List.mem_append] at h
    rcases h with h | h
    · simp [capEffect] at h
    · simp only [State.refreshHeldEffect] at h; split at h <;> simp [capEffect] at h
  | release c cap =>
    simp only [State.priorityGlue, Array.toList_append, List.mem_append] at h
    rcases h with h | h
    · simp [capEffect] at h
    · exact absurd rfl (release_no_priority s cap _ h (.startTimer u m))
  | status st => simp [State.priorityGlue, capEffect] at h
  | startTimer t ms => simp [State.priorityGlue, capEffect] at h; rw [h.1, h.2]

theorem stepPriority_CE (s : State H) (y : Priority.Input) (hc : CapOk s) : CE s (s.stepPriority y).effects := by
  intro u m h
  unfold State.stepPriority at h; dsimp only at h
  rw [← Array.foldl_toList] at h
  rcases foldl_from _ (fun t e => t.priorityGlue e) _ _ h with h' | ⟨e, he, t, ht⟩
  · simp at h'
  · rw [priorityGlue_cap t e u m ht] at he
    exact (startTimer_cap _ y u m (by simpa using he)).trans hc

theorem refreshPending_CE (s : State H) (force : Bool) (hc : CapOk s) : CE s (s.refreshPending force).effects := by
  unfold State.refreshPending; split
  · exact CE.empty s
  · dsimp only; split
    · exact stepPriority_CE (s.withPage _) _ hc
    · exact CE.empty s

theorem preScan_CE (s : State H) (e : Account.Effect H) (hc : CapOk s) : CE s (s.preScan e).effects := by
  unfold State.preScan; split
  · exact stepPriority_CE _ _ hc
  · split
    · exact CE.empty s
    · unfold State.startChain; dsimp only
      refine CE.append (CE.append (CE.glue (by intro e he; simp at he; subst he; rfl)) (stepPriority_CE _ _ hc)) ?_
      split
      · exact CE.empty s
      · exact CE.glue (by intro e he; simp at he; subst he; rfl)
  · exact CE.empty s
  · exact CE.empty s

theorem foldl_from_inv {α : Type} (l : List α) (f : State H → α → Stepped H) (P : State H → Prop)
    (hP : ∀ t a, P t → P (f t a).state) (acc : Stepped H) (hi : P acc.state) (x : Effect H)
    (h : x ∈ (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).effects.toList) :
    x ∈ acc.effects.toList ∨ ∃ a ∈ l, ∃ t, P t ∧ x ∈ (f t a).effects.toList := by
  induction l generalizing acc with
  | nil => exact .inl h
  | cons a l ih =>
    simp only [List.foldl] at h
    rcases ih { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects } (hP _ a hi) h with
      h' | ⟨b, hb, t, ht, hx⟩
    · rw [Array.toList_append, List.mem_append] at h'
      rcases h' with h'' | h''
      · exact .inl h''
      · exact .inr ⟨a, List.mem_cons_self, _, hi, h''⟩
    · exact .inr ⟨b, List.mem_cons_of_mem _ hb, t, ht, hx⟩

/-- The caps agree and the config is `s`'s. -/
def CapAt (s t : State H) : Prop := CapOk t ∧ t.config = s.config

theorem CE.of_at {s t : State H} {E : Array (Effect H)} (ht : CapAt s t) (h : CE t E) : CE s E := by
  intro u m hm; rw [h u m hm, ht.2]

theorem preScanAll_CE (s : State H) (effects : Array (Account.Effect H)) (hc : CapOk s) : CE s (s.preScanAll effects).effects := by
  intro u m h
  unfold State.preScanAll at h
  rw [← Array.foldl_toList] at h
  dsimp only [State.unchanged] at h
  rcases foldl_from_inv effects.toList (fun t e => t.preScan e) (CapAt s)
    (fun t a ht => ⟨(preScan_glued t a ht.1).2.1, (preScan_glued t a ht.1).2.2.trans ht.2⟩) _ ⟨hc, rfl⟩ _ h with h' | ⟨e, _, t, ht, hx⟩
  · simp at h'
  · exact CE.of_at ht (preScan_CE t e ht.1) u m hx

theorem glueOne_cap (s : State H) (e : Sync.Effect H) (u : Token) (m : Nat)
    (h : capEffect u m ∈ (s.glueOne e).effects.toList) : e = .priority (.startTimer u m) := by
  cases e with
  | priority pe => rw [priorityGlue_cap s pe u m h]
  | channels ce =>
    exfalso
    simp only [State.glueOne] at h
    split at h
    · simp at h
    · simp only [glueEffects] at h
      split at h <;> simp_all [capEffect, MachineEffect.of]
  | account ae =>
    exfalso
    cases ae with
    | status st =>
      simp only [State.glueOne, State.statusGlue] at h
      split at h
      · simp [capEffect] at h
      · simp only [capEffect, Array.toList_append, List.mem_append, List.mem_map] at h
        rcases h with h | ⟨_, _, h⟩
        · simp at h
        · cases h
    | endChain t ev =>
      simp only [State.glueOne, glueEffects, capEffect, Array.toList_append, List.mem_append] at h
      rcases h with h | h
      · simp at h
      · split at h <;> simp at h
    | _ => simp [State.glueOne, glueEffects, capEffect, MachineEffect.of] at h
  | _ => exfalso; simp [State.glueOne, glueEffects, capEffect, MachineEffect.of] at h

theorem beforeRun_CE (s : State H) (x : Sync.Input H) (hc : CapOk s) : CE s (s.beforeRun x).effects := by
  unfold State.beforeRun; split
  · exact refreshPending_CE _ _ hc
  · exact CE.empty s

theorem preRun_CE (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) (hc : CapOk s) :
    CE s (s.preRun x effects).effects := by
  unfold State.preRun; split
  · split
    · exact preScanAll_CE _ _ hc
    · exact CE.empty s
  · exact CE.empty s

theorem afterRun_CE (s : State H) (x : Sync.Input H) (hc : CapOk s) : CE s (s.afterRun x).effects := by
  unfold State.afterRun; split
  · exact refreshPending_CE _ _ hc
  · intro u m h; simp only [capEffect, State.handBack, Array.toList_map, List.mem_map] at h; obtain ⟨_, _, h⟩ := h; cases h
  · exact CE.empty s

theorem stepNow_CE (s : State H) (x : Sync.Input H) (hc : CapOk s) : CE s (s.stepNow x).effects := by
  have g1 := beforeRun_glued s x hc
  have c1 := beforeRun_CE s x hc
  have hc1 : CapOk { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } := by
    refine CapOk.ofSame g1.2.1 ?_ rfl
    rw [stepMachine_state]
    cases x <;> first | rfl | (simp only [stepWith, Sync.State.step]; exact Priority.step_policy _ _)
  have g3 := preRun_glued { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects hc1
  have c3 := preRun_CE { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects hc1
  have g4 := foldGlued ((s.beforeRun x).state.stepMachine x).effects.toList (fun t e => t.glueOne e)
    (fun t e => Glued.same (glueOne_sync t e) (ck_config (glueOne_ck t e)))
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H) g3.2.1
  have c5 := afterRun_CE _ x g4.2.1
  unfold State.stepNow
  dsimp only
  rw [← Array.foldl_toList]
  refine CE.append (CE.append (CE.append c1 (CE.of_at ⟨hc1, g1.2.2⟩ c3)) ?_) (CE.of_at ⟨g4.2.1, g4.2.2.trans (g3.2.2.trans g1.2.2)⟩ c5)
  intro u m h
  rcases foldl_from _ (fun t e => t.glueOne e) _ _ h with h' | ⟨e, he, t, ht⟩
  · simp at h'
  · rw [glueOne_cap t e u m ht] at he
    simp only [State.stepMachine] at he
    cases x with
    | priority y =>
      simp only [Sync.State.step, Array.toList_map, List.mem_map] at he
      obtain ⟨pe, hpe, heq⟩ := he
      cases heq
      rw [startTimer_cap _ y u m (by simpa using hpe), g1.2.1, g1.2.2]
    | refs y => simp [Array.toList_map] at he
    | _ => simp [Sync.State.step, Array.toList_map] at he

theorem run_CE (s : State H) (hc : CapOk s) : CE s (s.stepInput .run).effects := by
  simp only [State.stepInput]
  unfold State.run
  split
  · simp only [Stepped.then]; exact CE.glue (GlueOnly.append (fire_glue s) (moreIf_glue _))
  · rename_i p _
    dsimp only
    have hcf : (s.dropNext.fire.state.asRun p.input).1.config = s.config := by
      rw [ck_config (asRun_ck _ _), ck_config (fire_ck _), ck_config (dropNext_ck _)]
    have hs : (s.dropNext.fire.state.asRun p.input).1.sync = s.sync := by rw [asRun_sync, fire_sync, dropNext_sync]
    have hc' : CapOk (s.dropNext.fire.state.asRun p.input).1 := CapOk.ofSame hc (by rw [hs]) hcf
    refine CE.append (CE.append (CE.glue (fire_glue _)) (CE.of_at ⟨hc', hcf⟩ (stepNow_CE _ _ hc'))) (CE.glue (moreIf_glue _))

/-! ### Priority timers: each an earlier one, or one the step's absorb adds -/

/-- Every priority timer of `t` is one of `s`'s. -/
def PriFrom (s t : State H) : Prop := ∀ tm ∈ t.glue.timers, tm.domain = .priority → tm ∈ s.glue.timers

/-- Priority timers have no wall-clock deadline. -/
def PriNoWall (s : State H) : Prop := ∀ tm ∈ s.glue.timers, tm.domain = .priority → tm.wallAt = none

theorem PriFrom.refl (s : State H) : PriFrom s s := fun _ h _ => h

theorem PriFrom.trans {s t u : State H} (h1 : PriFrom s t) (h2 : PriFrom t u) : PriFrom s u :=
  fun tm h hd => h1 tm (h2 tm h hd) hd

theorem PriFrom.ofSub {s t : State H} (h : ∀ tm ∈ t.glue.timers, tm ∈ s.glue.timers) : PriFrom s t := fun tm hm _ => h tm hm

theorem fireOne_sub (s : State H) (t : Timer) : ∀ tm ∈ (s.fireOne t).state.glue.timers, tm ∈ s.glue.timers := by
  intro tm h
  unfold State.fireOne at h
  rw [post_timers] at h
  simp only [State.dropTimer, List.mem_filter] at h
  exact h.1

theorem fire_sub (s : State H) : ∀ tm ∈ s.fire.state.glue.timers, tm ∈ s.glue.timers := by
  intro tm h
  unfold State.fire at h
  simp only [Stepped.then] at h
  rw [fireResume_timers] at h
  unfold State.fireAll at h
  suffices ∀ (L : List Timer) (acc : Stepped H), tm ∈ (L.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.timers →
      tm ∈ acc.state.glue.timers from this _ _ h
  intro L
  induction L with
  | nil => intro acc h; exact h
  | cons t L ih =>
    intro acc h
    simp only [List.foldl] at h
    exact fireOne_sub _ t tm (ih (acc.then (·.fireOne t)) h)

theorem rearmByWall_pri (s : State H) (hw : PriNoWall s) : PriFrom s s.rearmByWall.state ∧ PriNoWall s.rearmByWall.state := by
  unfold State.rearmByWall
  refine foldl_inv (fun acc : Stepped H => PriFrom s acc.state ∧ PriNoWall acc.state) _ _ ?_ _ ⟨PriFrom.refl s, hw⟩
  intro acc t ht ⟨hf, hn⟩
  have htw : t.wallAt.isSome := by simp only [List.mem_mergeSort, List.mem_filter] at ht; exact ht.2
  split
  · split
    · simp only [Stepped.then]
      exact ⟨PriFrom.trans hf (PriFrom.ofSub (fireOne_sub _ _)), fun tm h hd => hn tm (fireOne_sub _ _ tm h) hd⟩
    · rename_i w hwat _
      refine ⟨fun tm h hd => ?_, fun tm h hd => ?_⟩
      · simp only [State.withTimers, List.mem_map] at h
        obtain ⟨x, hx, rfl⟩ := h
        split at hd
        · rename_i hxt
          have : x = t := by simpa using hxt
          subst this
          simp only at hd
          have := hn _ hx hd
          rw [hwat] at this; cases this
        · rename_i hxt
          rw [if_neg hxt]; exact hf x hx hd
      · simp only [State.withTimers, List.mem_map] at h
        obtain ⟨x, hx, rfl⟩ := h
        split at hd
        · rename_i hxt
          have : x = t := by simpa using hxt
          subst this
          simp only at hd
          have := hn _ hx hd
          rw [hwat] at this; cases this
        · rename_i hxt
          rw [if_neg hxt]; exact hn x hx hd
  · exact ⟨hf, hn⟩

theorem flush_sub (s : State H) (slots : List Outbox.Slot) : ∀ tm ∈ (s.flush slots).state.glue.timers, tm ∈ s.glue.timers := by
  unfold State.flush
  refine foldl_inv (fun acc : Stepped H => ∀ tm ∈ acc.state.glue.timers, tm ∈ s.glue.timers) _ _ ?_ _ (fun _ h => h)
  intro acc x _ hacc
  split
  · simp only [Stepped.then]; exact fun tm h => hacc tm (fireOne_sub _ _ tm h)
  · exact hacc

theorem post_pri (s : State H) (x : Sync.Input H) (tag : Option H) : PriFrom s (s.post x tag).state :=
  PriFrom.ofSub (fun tm h => by rw [post_timers] at h; exact h)

theorem onHost_pri (s : State H) (x : HostInput H) (hw : PriNoWall s) :
    PriFrom s (s.onHost x).state ∧ PriNoWall (s.onHost x).state := by
  have same : ∀ t : State H, t.glue.timers = s.glue.timers → PriFrom s t ∧ PriNoWall t :=
    fun t ht => ⟨fun tm h _ => ht ▸ h, fun tm h hd => hw tm (ht ▸ h) hd⟩
  have hpost : ∀ (t : State H) (y : Sync.Input H) (tag : Option H), t.glue.timers = s.glue.timers →
      (t.post y tag).state.glue.timers = s.glue.timers := fun t y tag ht => by rw [post_timers, ht]
  cases x with
  | launched =>
    apply same
    unfold State.onHost; dsimp only
    have hl : ∀ t : State H, t.launchRefresh.state.glue.timers = t.glue.timers := by
      intro t; unfold State.launchRefresh; split <;> rfl
    rw [hl]
    apply hpost
    cases hl' : s.glue.launched
    · simp only [hl', Bool.not_false, if_true, Bool.true_and]
      split
      · exact hpost _ _ _ rfl
      · rfl
    · simp only [hl', Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]; rfl
  | storedStateRead b holes =>
    apply same
    show (s.onStoredStateRead b holes).state.glue.timers = _
    unfold State.onStoredStateRead; split <;> rfl
  | namedResets channels tops fromAccount =>
    apply same
    unfold State.onHost; dsimp only
    have h' : (if (fromAccount && s.isMainApp) = true then s.name channels tops else s).glue.timers = s.glue.timers := by
      split
      · unfold State.name; dsimp only; split <;> rfl
      · rfl
    split <;> split <;> first | exact h' | exact hpost _ _ _ h'
  | owedResets channels =>
    apply same
    unfold State.onHost; dsimp only
    split
    · rfl
    · exact hpost _ _ _ rfl
  | pageCommitted commit tag positions =>
    apply same
    unfold State.onHost; dsimp only
    exact foldl_field (fun t : State H => t.glue.timers)
      (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects }) _
      (fun acc p => by simp only; unfold State.pace; split
                       · rfl
                       · split <;> rfl) _
  | firstPage entries holeAbove =>
    apply same
    unfold State.onHost; dsimp only
    split
    · rfl
    · exact hpost _ _ _ rfl
  | firstPageChainEnd chain =>
    apply same
    unfold State.onHost; dsimp only
    split
    · exact hpost _ _ _ rfl
    · rfl
  | refreshEnabled =>
    apply same
    show ({ s with glue := { s.glue with refreshEnabled := true } } : State H).launchRefresh.state.glue.timers = _
    unfold State.launchRefresh; split <;> rfl
  | foreground =>
    unfold State.onHost; dsimp only
    simp only [Stepped.then]
    have hb : (if s.glue.refreshLaunched = true then
        ({ s with glue := { s.glue with resumeHold := true, resumeUntil := some (s.clock.connected + s.config.capMillis) } } : State H).post
          (.refresh (.held true)) none else s.unchanged).state.glue.timers = s.glue.timers := by
      split
      · exact hpost _ _ _ rfl
      · rfl
    have := rearmByWall_pri _ (fun tm h hd => hw tm (hb ▸ h) hd)
    exact ⟨PriFrom.trans (fun tm h _ => hb ▸ h) this.1, this.2⟩
  | wake => exact same s rfl
  | connected on => exact same _ rfl
  | outboxFlush slots =>
    show PriFrom s (s.flush slots).state ∧ PriNoWall (s.flush slots).state
    exact ⟨PriFrom.ofSub (flush_sub s slots), fun tm h hd => hw tm (flush_sub s slots tm h) hd⟩

theorem run_pri (s : State H) : PriFrom s s.run.state := by
  unfold State.run
  split
  · simp only [Stepped.then]; exact PriFrom.ofSub (fire_sub s)
  · rename_i p _
    dsimp only
    have hf := stepNow_frame (s.dropNext.fire.state.asRun p.input).1 (s.dropNext.fire.state.asRun p.input).2
    have ha := asRun_frame s.dropNext.fire.state p.input
    simp only [State.frame, Prod.mk.injEq] at hf ha
    have hd : s.dropNext.glue.timers = s.glue.timers := by
      unfold State.dropNext; split
      · rfl
      · split <;> rfl
    refine PriFrom.ofSub (fun tm h => ?_)
    rw [hf.2.1, ha.2.1] at h
    have := fire_sub _ tm h
    rw [hd] at this; exact this

theorem timer?_priority (m : MachineEffect H) (t : Token) (ms : Nat) (h : m.timer? = some (.priority, t, ms)) :
    m = .priority (.startTimer t ms) := by
  cases m with
  | priority e => cases e <;> simp_all [MachineEffect.timer?]
  | account e => cases e <;> simp_all [MachineEffect.timer?]
  | channels e => cases e <;> simp_all [MachineEffect.timer?]
  | chatList e => cases e <;> simp_all [MachineEffect.timer?]
  | history e => cases e <;> simp_all [MachineEffect.timer?]
  | topicList e => cases e <;> simp_all [MachineEffect.timer?]
  | readState e => cases e <;> simp_all [MachineEffect.timer?]
  | outbox e => cases e <;> simp_all [MachineEffect.timer?]
  | refs e => cases e <;> simp_all [MachineEffect.timer?]
  | counters e => cases e <;> simp_all [MachineEffect.timer?]
  | refresh e => cases e <;> simp_all [MachineEffect.timer?]

/-- What `absorb` does to priority timers: each is one it had, or one a cap start of the effects adds, due that cap after
the step's connected time and without a wall-clock deadline, with `holdStart` that connected time; `holdStart` is the old
one or the step's connected time. -/
theorem absorb_pri (st : Stepped H) (ran : Option (Sync.Input H)) :
    (∀ tm ∈ (st.state.absorb ran st.effects).state.glue.timers, tm.domain = .priority →
      tm ∈ st.state.glue.timers ∨ (tm.wallAt = none ∧ (∃ m, capEffect tm.token m ∈ st.effects.toList ∧
        tm.due = st.state.clock.connected + m) ∧ (st.state.absorb ran st.effects).state.glue.holdStart = st.state.clock.connected)) ∧
    ((st.state.absorb ran st.effects).state.glue.holdStart = st.state.glue.holdStart ∨
      (st.state.absorb ran st.effects).state.glue.holdStart = st.state.clock.connected) := by
  unfold State.absorb
  rw [← Array.foldl_toList]
  refine foldl_inv (fun acc : Stepped H => acc.state.clock = st.state.clock ∧
    (∀ tm ∈ acc.state.glue.timers, tm.domain = .priority → tm ∈ st.state.glue.timers ∨ (tm.wallAt = none ∧
      (∃ m, capEffect tm.token m ∈ st.effects.toList ∧ tm.due = st.state.clock.connected + m) ∧
      acc.state.glue.holdStart = st.state.clock.connected)) ∧
    (acc.state.glue.holdStart = st.state.glue.holdStart ∨ acc.state.glue.holdStart = st.state.clock.connected))
    _ _ ?_ ({ state := st.state, effects := #[] } : Stepped H) ⟨rfl, fun tm h _ => .inl h, .inl rfl⟩ |>.2
  intro acc e he ⟨hclk, htm, hhs⟩
  split
  · rename_i mm
    split
    · rename_i d t ms hm
      unfold State.absorbOne
      split
      · -- a priority timer: the cap
        have hmm := timer?_priority mm t ms hm
        refine ⟨by simp only [State.addTimer]; exact hclk, fun tm h hdom => ?_, .inr (by simp only [State.addTimer]; rw [hclk])⟩
        simp only [State.addTimer, List.mem_append, List.mem_singleton] at h
        rcases h with h | h
        · rcases htm tm h hdom with h' | ⟨hw, hm', _⟩
          · exact .inl h'
          · exact .inr ⟨hw, hm', by simp only [State.addTimer]; rw [hclk]⟩
        · subst h
          refine .inr ⟨rfl, ⟨ms, ?_, by simp only [State.now, State.addTimer]; rw [hclk]⟩, by simp only [State.addTimer]; rw [hclk]⟩
          rw [hmm] at he; exact he
      · split
        · refine ⟨by simp only [State.addTimer]; exact hclk, fun tm h hdom => ?_, by simp only [State.addTimer]; exact hhs⟩
          simp only [State.addTimer, List.mem_append, List.mem_singleton] at h
          rcases h with h | h
          · exact htm tm h hdom
          · subst h; cases hdom
        · refine ⟨by simp only [State.addTimer]; exact hclk, fun tm h hdom => ?_, by simp only [State.addTimer]; exact hhs⟩
          simp only [State.addTimer, List.mem_append, List.mem_singleton] at h
          rcases h with h | h
          · exact htm tm h hdom
          · subst h; cases hdom
      · split
        · refine ⟨by simp only [State.addTimer]; exact hclk, fun tm h hdom => ?_, by simp only [State.addTimer]; exact hhs⟩
          simp only [State.addTimer, List.mem_append, List.mem_singleton] at h
          rcases h with h | h
          · exact htm tm h hdom
          · subst h; cases hdom
        · refine ⟨by simp only [State.addTimer]; exact hclk, fun tm h hdom => ?_, by simp only [State.addTimer]; exact hhs⟩
          simp only [State.addTimer, List.mem_append, List.mem_singleton] at h
          rcases h with h | h
          · exact htm tm h hdom
          · subst h; cases hdom
      · rename_i hnp _ _ _
        refine ⟨by simp only [State.addTimer]; exact hclk, fun tm h hdom => ?_, by simp only [State.addTimer]; exact hhs⟩
        simp only [State.addTimer, List.mem_append, List.mem_singleton] at h
        rcases h with h | h
        · exact htm tm h hdom
        · subst h; exact absurd hdom (by assumption)
    · exact ⟨hclk, htm, hhs⟩
  · exact ⟨hclk, htm, hhs⟩

/-! ### The cap's bound: every priority timer is due by the hold's start plus the cap -/

/-- The hold's start is past, priority timers have no wall-clock deadline, and each is due by the hold's start plus the
cap. -/
def HB (s : State H) : Prop :=
  s.glue.holdStart ≤ s.clock.connected ∧ PriNoWall s ∧
    ∀ tm ∈ s.glue.timers, tm.domain = .priority → tm.due ≤ s.glue.holdStart + s.config.capMillis

theorem withWake_holdStart (st : Stepped H) : st.withWake.state.glue.holdStart = st.state.glue.holdStart := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem hb_tail (st : Stepped H) (ran : Option (Sync.Input H)) (h1 : st.state.glue.holdStart ≤ st.state.clock.connected)
    (h2 : PriNoWall st.state)
    (h3 : ∀ tm ∈ st.state.glue.timers, tm.domain = .priority → tm.due ≤ st.state.glue.holdStart + st.state.config.capMillis)
    (h4 : ∀ u m, capEffect u m ∈ st.effects.toList → m = st.state.config.capMillis) :
    HB ((st.state.absorb ran st.effects).withWake).state := by
  have hp := absorb_pri st ran
  have hf := withWake_frame (st.state.absorb ran st.effects)
  simp only [State.frame, Prod.mk.injEq] at hf
  have hhs := withWake_holdStart (st.state.absorb ran st.effects)
  have hcl := (tail_full st ran).2.1
  have hcf := (tail_full st ran).2.2.2.2.1
  unfold HB PriNoWall
  simp only [hf.2.1, hhs, hcl, hcf]
  refine ⟨?_, fun tm h hd => ?_, fun tm h hd => ?_⟩
  · rcases hp.2 with e | e <;> rw [e]
    · exact h1
    · exact Nat.le_refl _
  · rcases hp.1 tm h hd with h' | ⟨hw, _, _⟩
    · exact h2 tm h' hd
    · exact hw
  · rcases hp.1 tm h hd with h' | ⟨_, ⟨m, hm, hdue⟩, hhold⟩
    · have := h3 tm h' hd
      rcases hp.2 with e | e <;> rw [e]
      · exact this
      · omega
    · rw [hdue, hhold, h4 _ m hm]; exact Nat.le_refl _

theorem post_holdStart (s : State H) (x : Sync.Input H) (tag : Option H) :
    ((s.post x tag).state.fire).state.glue.holdStart = s.glue.holdStart := by
  rw [ck_holdStart (fire_ck _), ck_holdStart (post_ck _ _ _)]

theorem step_HB (s : State H) (c : Clock) (i : Input H) (hR : RInv s) (hB : HB s) : HB (s.step c i).state := by
  obtain ⟨_, _, _, hco, _, _⟩ := hR
  obtain ⟨h1, h2, h3⟩ := hB
  have hT1 : s.glue.holdStart ≤ (s.takeClock c).clock.connected := by simp only [State.takeClock]; omega
  have facts : ((s.takeClock c).stepInput i).state.glue.holdStart = s.glue.holdStart ∧
      ((s.takeClock c).stepInput i).state.clock = (s.takeClock c).clock ∧
      ((s.takeClock c).stepInput i).state.config = s.config ∧
      PriFrom s ((s.takeClock c).stepInput i).state ∧
      (∀ u m, capEffect u m ∈ ((s.takeClock c).stepInput i).effects.toList → m = s.config.capMillis) := by
    cases i with
    | post x tag =>
      simp only [State.stepInput, Stepped.then]
      have hk : ((s.takeClock c).post x (some tag)).state.fire.state.ck = (s.takeClock c).ck :=
        (fire_ck _).trans (post_ck (s.takeClock c) x (some tag))
      have e1 : ((s.takeClock c).post x (some tag)).state.fire.state.glue.holdStart = (s.takeClock c).glue.holdStart := ck_holdStart hk
      have e3 : ((s.takeClock c).post x (some tag)).state.fire.state.config = (s.takeClock c).config := ck_config hk
      refine ⟨e1, ck_clock hk, e3, PriFrom.trans (post_pri (s.takeClock c) x (some tag)) (PriFrom.ofSub (fire_sub _)), ?_⟩
      exact CE.glue (then_glue _ _ (post_glue _ _ _) (fun t => fire_glue t))
    | host x =>
      simp only [State.stepInput, Stepped.then]
      obtain ⟨hcfg, _, _, hclk, hhs⟩ := onHost_ck (s.takeClock c) x
      refine ⟨by rw [ck_holdStart (fire_ck _), hhs]; rfl, by rw [ck_clock (fire_ck _), hclk],
        by rw [ck_config (fire_ck _), hcfg]; rfl,
        PriFrom.trans (onHost_pri (s.takeClock c) x h2).1 (PriFrom.ofSub (fire_sub _)), ?_⟩
      exact CE.glue (then_glue _ _ (onHost_glue _ _) (fun t => fire_glue t))
    | run =>
      have hk := run_ck (s.takeClock c)
      have e1 : (s.takeClock c).run.state.glue.holdStart = (s.takeClock c).glue.holdStart := ck_holdStart hk
      have e3 : (s.takeClock c).run.state.config = (s.takeClock c).config := ck_config hk
      refine ⟨e1, ck_clock hk, e3, run_pri _, ?_⟩
      exact run_CE (s.takeClock c) hco
  obtain ⟨f1, f2, f3, f4, f5⟩ := facts
  unfold State.step
  dsimp only
  apply hb_tail
  · rw [f1, f2]; exact hT1
  · intro tm h hd; exact h2 tm (f4 tm h hd) hd
  · intro tm h hd; rw [f1, f3]; exact h3 tm (f4 tm h hd) hd
  · intro u m hm; rw [f3]; exact f5 u m hm

theorem hb_reaches {cfg : Config} {s : State H} (h : Reaches cfg s) (hcap : 0 < cfg.capMillis) : HB s := by
  induction h with
  | initial => exact ⟨Nat.le_refl _, fun tm h _ => by simp [initial] at h, fun tm h _ => by simp [initial] at h⟩
  | step c i hr ih => exact step_HB _ c i (rinv_reaches hr hcap) ih

/-- D15 (`sched_hold_released`, R0): a held state has the cap armed on the connected clock, not yet passed and within
`capMillis` of the connected time at which the hold began (`Glue.holdStart`), or what ends or arms it already waits in
the inbox (the cap's fire, or the first launch's `chainStarted`). -/
theorem one_hold_released {cfg : Config} {s : State H} (h : Reaches cfg s) (hcap : 0 < cfg.capMillis) (hh : s.held = true) :
    (∃ u tm, s.sync.priority.timer = some u ∧ tm ∈ s.glue.timers ∧ CapTimer tm u ∧ s.clock.connected < tm.due ∧
      tm.due ≤ s.glue.holdStart + cfg.capMillis) ∨ s.releaseQueued := by
  obtain ⟨hok, hcw, hlh, _, _, _⟩ := rinv_reaches h hcap
  obtain ⟨_, _, hbound⟩ := hb_reaches h hcap
  have hcfg := reaches_config h
  by_cases hp : s.sync.priority.held = true
  · cases ht : s.sync.priority.timer with
    | none => unfold Priority.State.timerOk at hok; rw [hp, ht] at hok; cases hok
    | some u =>
      rcases hcw u ht with ⟨tm, htm, hc, hlt, _⟩ | ⟨q, hq, hqi⟩
      · left; exact ⟨u, tm, rfl, htm, hc, hlt, by rw [← hcfg]; exact hbound tm htm hc.1⟩
      · right; exact ⟨q, hq, .inl ⟨u, ht, hqi⟩⟩
  · have hl : s.glue.launchHold = true := by
      simp only [State.held, Bool.or_eq_true] at hh
      rcases hh with hh | hh
      · exact absurd hh hp
      · exact hh
    obtain ⟨q, hq, hqi⟩ := hlh hl (by simpa using hp)
    right; exact ⟨q, hq, .inr hqi⟩

/-- With the inbox drained, which the host does before it returns to its queue: `held → clock.connected < holdStart +
capMillis`, the bound today's `priority_released_reachable` lacks. -/
theorem one_hold_released_drained {cfg : Config} {s : State H} (h : Reaches cfg s) (hcap : 0 < cfg.capMillis)
    (hh : s.held = true) (hp : s.glue.pending = []) : s.clock.connected < s.glue.holdStart + cfg.capMillis := by
  rcases one_hold_released h hcap hh with ⟨_, tm, _, _, _, hlt, hle⟩ | ⟨q, hq, _⟩
  · omega
  · rw [hp] at hq; cases hq

/-- A post never ends the hold (nor starts one): its step leaves the priority machine and the first launch's hold as
they were. -/
theorem post_keeps_held (s : State H) (c : Clock) (x : Sync.Input H) (tag : H) :
    (s.step c (.post x tag)).state.held = s.held := by
  obtain ⟨sfs, _, _, sfl, _, _, _⟩ := step_facts s c (.post x tag)
  have hi := post_input (s.takeClock c) x tag
  unfold State.held
  rw [sfs, sfl, hi.1, hi.2.2.2.1]
  rfl

end SyncCore.One
