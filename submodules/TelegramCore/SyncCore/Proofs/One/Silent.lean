import Proofs.One.Hold

/-!
Nothing but the account before the first state (phase B, Task 9; M8a's `*_silent_before_state`): on the main app's core,
until a state is stored, only the account and the priority machines move (every other machine is as `initial` built it)
and only their effects (and the glue's own, the host's reads) come out (`one_silent_before_state`).
-/

namespace SyncCore.One

variable {H : Type}

def MachineEffect.domain : MachineEffect H → Domain
  | .account _ => .account
  | .channels _ => .channels
  | .chatList _ => .chatList
  | .history _ => .history
  | .topicList _ => .topicList
  | .readState _ => .readState
  | .outbox _ => .outbox
  | .priority _ => .priority
  | .refs _ => .refs
  | .counters _ => .counters
  | .refresh _ => .refresh

/-- An effect's machine, if it is a machine's. -/
def Effect.domain? : Effect H → Option Domain
  | .machine m => some m.domain
  | _ => none

/-- The account's, the priority machine's, or the glue's. -/
def earlyDomain : Option Domain → Bool
  | none => true
  | some .account => true
  | some .priority => true
  | _ => false

/-- Every effect is the account's, the priority machine's or the glue's. -/
def Quiet (E : Array (Effect H)) : Prop := ∀ e ∈ E.toList, earlyDomain e.domain? = true

theorem Quiet.empty : Quiet (#[] : Array (Effect H)) := by intro e he; simp at he

theorem Quiet.append {E F : Array (Effect H)} (h1 : Quiet E) (h2 : Quiet F) : Quiet (E ++ F) := by
  intro e he
  rw [Array.toList_append, List.mem_append] at he
  rcases he with he | he
  · exact h1 e he
  · exact h2 e he

theorem Quiet.push {E : Array (Effect H)} {e : Effect H} (h1 : Quiet E) (h2 : earlyDomain e.domain? = true) :
    Quiet (E.push e) := by
  intro e' he
  rw [Array.toList_push, List.mem_append] at he
  rcases he with he | he
  · exact h1 e' he
  · simp at he; subst he; exact h2

theorem Quiet.ofList {l : List (Effect H)} (h : ∀ e ∈ l, earlyDomain e.domain? = true) : Quiet l.toArray := by
  intro e he; exact h e (by simpa using he)

/-- No reset read is kept (none can be, before the channel machine runs). -/
def NoKeptReads (s : State H) : Prop := s.glue.kept.channelEffects = []

theorem handBack_quiet (s : State H) (h : NoKeptReads s) :
    s.handBack.effects = #[] ∧ NoKeptReads s.handBack.state := by
  unfold NoKeptReads at h
  simp [State.handBack, State.withKept, NoKeptReads, h]

theorem reoffers_quiet (k : Kept H) : Quiet (releaseOffers k) := by
  unfold releaseOffers
  refine Quiet.append (Quiet.append (Quiet.append ?_ ?_) ?_) ?_ <;>
    exact Quiet.ofList (by intro e he; simp only [List.mem_map] at he; obtain ⟨_, _, rfl⟩ := he; rfl)

theorem refreshHeldEffect_quiet (s : State H) : Quiet s.refreshHeldEffect := by
  unfold State.refreshHeldEffect; split
  · exact Quiet.ofList (by intro e he; simp at he; subst he; rfl)
  · exact Quiet.empty

theorem release_quiet (s : State H) (capped : Bool) (h : NoKeptReads s) :
    Quiet (s.release capped).effects ∧ NoKeptReads (s.release capped).state := by
  have hb := handBack_quiet { s with glue := { s.glue with launchHold := false } } h
  refine ⟨?_, ?_⟩
  · rw [release_effects, hb.1]
    exact Quiet.append (Quiet.append (Quiet.append Quiet.empty (reoffers_quiet _)) (refreshHeldEffect_quiet _))
      (Quiet.ofList (by intro e he; simp at he; subst he; rfl))
  · have := hb.2
    unfold NoKeptReads at this ⊢
    simp only [State.release, State.withKept]
    exact this

/-- Quiet effects, and still no reset read kept. -/
def QuietStep (s : State H) (st : Stepped H) : Prop := NoKeptReads s → Quiet st.effects ∧ NoKeptReads st.state

theorem QuietStep.refl (s : State H) : QuietStep s { state := s, effects := #[] } := fun h => ⟨Quiet.empty, h⟩

theorem QuietStep.same {s t : State H} {E : Array (Effect H)} (hk : t.glue.kept = s.glue.kept) (hq : Quiet E) :
    QuietStep s { state := t, effects := E } := fun h => ⟨hq, by unfold NoKeptReads at h ⊢; rw [hk]; exact h⟩

theorem priorityGlue_quiet (s : State H) (e : Priority.Effect) : QuietStep s (s.priorityGlue e) := by
  intro h
  cases e with
  | release c cap =>
    have := release_quiet s cap h
    exact ⟨Quiet.append (Quiet.ofList (by intro e he; simp at he; subst he; rfl)) this.1, this.2⟩
  | hold c =>
    exact ⟨Quiet.append (Quiet.ofList (by intro e he; simp at he; subst he; rfl)) (refreshHeldEffect_quiet _), h⟩
  | _ => exact ⟨Quiet.ofList (by intro e he; simp at he; subst he; rfl), h⟩

theorem foldQuiet {α : Type} (l : List α) (f : State H → α → Stepped H) (hf : ∀ t a, QuietStep t (f t a))
    (acc : Stepped H) (h : Quiet acc.effects ∧ NoKeptReads acc.state) :
    Quiet (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).effects ∧
      NoKeptReads (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact h
  | cons a l ih =>
    apply ih
    have := hf acc.state a h.2
    exact ⟨Quiet.append h.1 this.1, this.2⟩

theorem stepPriority_quiet (s : State H) (y : Priority.Input) : QuietStep s (s.stepPriority y) := by
  intro h
  unfold State.stepPriority; dsimp only
  rw [← Array.foldl_toList]
  exact foldQuiet _ (fun t e => t.priorityGlue e) priorityGlue_quiet _ ⟨Quiet.empty, h⟩

theorem withPage_quiet (s : State H) (page : Page) (y : Priority.Input) :
    QuietStep s ((s.withPage page).stepPriority y) := fun h => stepPriority_quiet _ y h

theorem refreshPending_quiet (s : State H) (force : Bool) : QuietStep s (s.refreshPending force) := by
  unfold State.refreshPending; split
  · exact QuietStep.refl _
  · dsimp only; split
    · exact withPage_quiet _ _ _
    · exact QuietStep.refl _

theorem rerank_quiet (s : State H) (page : Page) (y : Priority.Input) :
    QuietStep s ((s.withPage page).rerank.stepPriority y) := fun h => stepPriority_quiet _ y h

theorem startChain_quiet (s : State H) : QuietStep s s.startChain := by
  intro h
  unfold State.startChain; dsimp only
  have := rerank_quiet s { s.glue.page with inChain := true, generation := s.glue.page.generation + 1, named := [], tops := [] }
    .chainStarted h
  refine ⟨Quiet.append (Quiet.append (Quiet.ofList (by intro e he; simp at he; subst he; rfl)) this.1) ?_, this.2⟩
  split
  · exact Quiet.empty
  · exact Quiet.ofList (by intro e he; simp at he; subst he; rfl)

theorem preScan_quiet (s : State H) (e : Account.Effect H) : QuietStep s (s.preScan e) := by
  unfold State.preScan; split
  · exact stepPriority_quiet _ _
  · split
    · exact QuietStep.refl _
    · exact startChain_quiet _
  · exact QuietStep.same rfl Quiet.empty
  · exact QuietStep.refl _

theorem preScanAll_quiet (s : State H) (effects : Array (Account.Effect H)) : QuietStep s (s.preScanAll effects) := by
  intro h
  unfold State.preScanAll
  rw [← Array.foldl_toList]
  exact foldQuiet _ (fun t e => t.preScan e) preScan_quiet _ ⟨Quiet.empty, h⟩

theorem statusGlue_quiet (s : State H) (st : SyncStatus) : QuietStep s (s.statusGlue st) := by
  unfold State.statusGlue; split
  · exact QuietStep.same rfl (Quiet.ofList (by intro e he; simp at he; subst he; rfl))
  · intro h
    refine ⟨Quiet.append (Quiet.ofList (by intro e he; simp at he; subst he; rfl))
      (Quiet.ofList (by intro e he; simp only [List.mem_map] at he; obtain ⟨_, _, rfl⟩ := he; rfl)), ?_⟩
    unfold NoKeptReads at h ⊢; exact h

/-- A machine effect of the account or the priority machine. -/
def earlyEffect : Sync.Effect H → Bool
  | .account _ => true
  | .priority _ => true
  | _ => false

/-- An input of the account or the priority machine. -/
def earlyInput : Sync.Input H → Bool
  | .account _ => true
  | .priority _ => true
  | _ => false

theorem glueOne_quiet (s : State H) (e : Sync.Effect H) (he : earlyEffect e = true) : QuietStep s (s.glueOne e) := by
  cases e with
  | account ae =>
    cases ae with
    | status st => exact statusGlue_quiet s st
    | endChain t events =>
      refine QuietStep.same rfl ?_
      simp only [glueEffects]
      refine Quiet.append (Quiet.ofList (by intro e he; simp at he; rcases he with rfl | rfl <;> rfl)) ?_
      split
      · exact Quiet.ofList (by intro e he; simp at he; subst he; rfl)
      · exact Quiet.empty
    | _ => exact QuietStep.same rfl (Quiet.ofList (by intro e he; simp at he; subst he; rfl))
  | priority pe => exact priorityGlue_quiet s pe
  | _ => simp [earlyEffect] at he

/-! ### Posts, host inputs, fires, absorb and the wake emit only the glue's effects -/

/-- Only the glue's effects. -/
def GlueOnly (E : Array (Effect H)) : Prop := ∀ e ∈ E.toList, e.domain? = none

theorem GlueOnly.quiet {E : Array (Effect H)} (h : GlueOnly E) : Quiet E := by
  intro e he; rw [h e he]; rfl

theorem GlueOnly.empty : GlueOnly (#[] : Array (Effect H)) := by intro e he; simp at he

theorem GlueOnly.append {E F : Array (Effect H)} (h1 : GlueOnly E) (h2 : GlueOnly F) : GlueOnly (E ++ F) := by
  intro e he
  rw [Array.toList_append, List.mem_append] at he
  rcases he with he | he
  · exact h1 e he
  · exact h2 e he

theorem GlueOnly.single (e : Effect H) (h : e.domain? = none) : GlueOnly #[e] := by
  intro e' he; simp at he; subst he; exact h

theorem gate_glue (s : State H) (x : Sync.Input H) (tag : Option H) : GlueOnly (s.gate x tag).effects := by
  unfold State.gate; split
  · exact (by intro e he; simp [State.enqueue] at he; subst he; rfl)
  · split
    · exact (by intro e he; simp [State.enqueue] at he; subst he; rfl)
    · exact GlueOnly.empty
    · simp only [State.keep]; split
      · exact (by intro e he; simp at he; subst he; rfl)
      · exact GlueOnly.empty

theorem post_glue (s : State H) (x : Sync.Input H) (tag : Option H) : GlueOnly (s.post x tag).effects := by
  unfold State.post
  cases s.holdPost x with
  | consumed s' => exact GlueOnly.empty
  | pass s' => exact gate_glue _ _ _

theorem then_glue (a : Stepped H) (b : State H → Stepped H) (ha : GlueOnly a.effects) (hb : ∀ t, GlueOnly (b t).effects) :
    GlueOnly (a.then b).effects := by
  simp only [Stepped.then]; exact GlueOnly.append ha (hb _)

theorem foldl_glue {α : Type} (l : List α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, GlueOnly acc.effects → GlueOnly (g acc a).effects) (init : Stepped H) (h : GlueOnly init.effects) :
    GlueOnly (l.foldl g init).effects := by
  induction l generalizing init with
  | nil => exact h
  | cons a l ih => exact ih _ (hg _ a h)

theorem fireOne_glue (s : State H) (t : Timer) : GlueOnly (s.fireOne t).effects := post_glue _ _ _

theorem fire_glue (s : State H) : GlueOnly s.fire.effects := by
  unfold State.fire
  refine then_glue _ _ ?_ ?_
  · unfold State.fireAll
    exact foldl_glue _ _ (fun acc t h => then_glue _ _ h (fun u => fireOne_glue u t)) _ GlueOnly.empty
  · intro t; unfold State.fireResume
    split
    · split
      · dsimp only; split
        · exact post_glue _ _ _
        · exact GlueOnly.empty
      · exact GlueOnly.empty
    · exact GlueOnly.empty

theorem moreIf_glue (s : State H) : GlueOnly s.moreIf := by
  unfold State.moreIf; split
  · exact (by intro e he; simp at he; subst he; rfl)
  · exact GlueOnly.empty

theorem launchRefresh_glue (s : State H) : GlueOnly s.launchRefresh.effects := by
  unfold State.launchRefresh; split
  · exact (by intro e he; simp at he; subst he; rfl)
  · exact GlueOnly.empty

theorem onStoredStateRead_glue (s : State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    GlueOnly (s.onStoredStateRead b holes).effects := by
  unfold State.onStoredStateRead; split
  · exact moreIf_glue _
  · exact GlueOnly.empty

theorem keep_glue (s : State H) (p : Posted H) : GlueOnly (s.keep p).effects := by
  simp only [State.keep]; split
  · exact (by intro e he; simp at he; subst he; rfl)
  · exact GlueOnly.empty

theorem pace_glue (s : State H) (p : Posted H) : GlueOnly (s.pace p).effects := by
  unfold State.pace; split
  · exact GlueOnly.empty
  · split
    · exact GlueOnly.empty
    · exact GlueOnly.empty
    · exact keep_glue _ _

theorem rearmByWall_glue (s : State H) : GlueOnly s.rearmByWall.effects := by
  unfold State.rearmByWall
  refine foldl_glue _ _ (fun acc t h => ?_) _ GlueOnly.empty
  split
  · split
    · exact then_glue _ _ h (fun u => fireOne_glue u _)
    · exact h
  · exact h

theorem flush_glue (s : State H) (slots : List Outbox.Slot) : GlueOnly (s.flush slots).effects := by
  unfold State.flush
  refine foldl_glue _ _ (fun acc x h => ?_) _ GlueOnly.empty
  split
  · exact then_glue _ _ h (fun u => fireOne_glue u _)
  · exact h

theorem onHost_glue (s : State H) (x : HostInput H) : GlueOnly (s.onHost x).effects := by
  cases x with
  | launched =>
    unfold State.onHost; dsimp only
    refine GlueOnly.append (GlueOnly.append ?_ (post_glue _ _ _)) (launchRefresh_glue _)
    cases hl : s.glue.launched
    · simp only [hl, Bool.not_false, if_true, Bool.true_and]
      split
      · exact post_glue _ _ _
      · exact GlueOnly.empty
    · simp only [hl, Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      exact GlueOnly.empty
  | storedStateRead b holes => exact onStoredStateRead_glue _ _ _
  | namedResets channels tops fromAccount =>
    unfold State.onHost; dsimp only
    split <;> split <;> first | exact GlueOnly.empty | exact post_glue _ _ _
  | owedResets channels =>
    unfold State.onHost; dsimp only
    split
    · exact GlueOnly.empty
    · exact post_glue _ _ _
  | pageCommitted commit tag positions =>
    unfold State.onHost; dsimp only
    refine GlueOnly.append ?_ (moreIf_glue _)
    exact foldl_glue (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects })
      _ (fun acc p h => GlueOnly.append h (pace_glue _ _)) _ GlueOnly.empty
  | firstPage entries holeAbove =>
    unfold State.onHost; dsimp only
    split
    · exact GlueOnly.empty
    · exact post_glue _ _ _
  | firstPageChainEnd chain =>
    unfold State.onHost; dsimp only
    split
    · exact post_glue _ _ _
    · exact GlueOnly.empty
  | refreshEnabled => exact launchRefresh_glue _
  | foreground =>
    unfold State.onHost; dsimp only
    refine then_glue _ _ ?_ (fun t => rearmByWall_glue t)
    split
    · exact post_glue _ _ _
    · exact GlueOnly.empty
  | wake => exact GlueOnly.empty
  | connected on => exact GlueOnly.empty
  | outboxFlush slots => exact flush_glue _ _

theorem foldl_effects_mem (l : List (Effect H)) (g : Stepped H → Effect H → Stepped H)
    (hg : ∀ acc a, ∀ x ∈ (g acc a).effects.toList, x ∈ acc.effects.toList ∨ x = a) (init : Stepped H) :
    ∀ x ∈ (l.foldl g init).effects.toList, x ∈ init.effects.toList ∨ x ∈ l := by
  induction l generalizing init with
  | nil => intro x hx; exact .inl hx
  | cons a l ih =>
    intro x hx
    simp only [List.foldl] at hx
    rcases ih _ x hx with h | h
    · rcases hg init a x h with h' | h'
      · exact .inl h'
      · exact .inr (h' ▸ List.mem_cons_self)
    · exact .inr (List.mem_cons_of_mem _ h)

/-- `absorb` only takes timer starts out. -/
theorem absorb_sub (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    ∀ x ∈ (s.absorb ran effects).effects.toList, x ∈ effects.toList := by
  intro x hx
  unfold State.absorb at hx
  rw [← Array.foldl_toList] at hx
  refine (foldl_effects_mem _ _ ?_ _ x hx).elim (fun h => by simp at h) id
  intro acc e y hy
  split at hy
  · split at hy
    · dsimp only at hy
      split at hy
      · rw [Array.toList_push, List.mem_append] at hy
        rcases hy with hy | hy
        · exact .inl hy
        · simp at hy; exact .inr hy
      · exact .inl hy
    · rw [Array.toList_push, List.mem_append] at hy
      rcases hy with hy | hy
      · exact .inl hy
      · simp at hy; exact .inr hy
  · rw [Array.toList_push, List.mem_append] at hy
    rcases hy with hy | hy
    · exact .inl hy
    · simp at hy; exact .inr hy

theorem absorb_quiet (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) (h : Quiet effects) :
    Quiet (s.absorb ran effects).effects := fun e he => h e (absorb_sub s ran effects e he)

theorem withWake_quiet (st : Stepped H) (h : Quiet st.effects) : Quiet st.withWake.effects := by
  unfold Stepped.withWake; dsimp only; split
  · exact h
  · exact Quiet.push h rfl

theorem beforeRun_quiet (s : State H) (x : Sync.Input H) : QuietStep s (s.beforeRun x) := by
  unfold State.beforeRun; split
  · exact refreshPending_quiet _ _
  · exact QuietStep.refl _

theorem preRun_quiet (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) : QuietStep s (s.preRun x effects) := by
  unfold State.preRun; split
  · split
    · exact preScanAll_quiet _ _
    · exact QuietStep.refl _
  · exact QuietStep.refl _

theorem afterRun_quiet (s : State H) (x : Sync.Input H) (hx : earlyInput x = true) : QuietStep s (s.afterRun x) := by
  unfold State.afterRun; split
  · simp [earlyInput] at hx
  · intro h; have := handBack_quiet s h; rw [this.1]; exact ⟨Quiet.empty, this.2⟩
  · exact QuietStep.refl _

theorem foldQuiet' {α : Type} (l : List α) (f : State H → α → Stepped H) (hf : ∀ t, ∀ a ∈ l, QuietStep t (f t a))
    (acc : Stepped H) (h : Quiet acc.effects ∧ NoKeptReads acc.state) :
    Quiet (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).effects ∧
      NoKeptReads (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact h
  | cons a l ih =>
    apply ih (fun t b hb => hf t b (List.mem_cons_of_mem _ hb))
    have := hf acc.state a List.mem_cons_self h.2
    exact ⟨Quiet.append h.1 this.1, this.2⟩

theorem stepMachine_early (s : State H) (x : Sync.Input H) (hx : earlyInput x = true) :
    ∀ e ∈ (s.stepMachine x).effects.toList, earlyEffect e = true := by
  cases x with
  | account y =>
    intro e he
    simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map] at he
    obtain ⟨_, _, rfl⟩ := he; rfl
  | priority y =>
    intro e he
    simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map] at he
    obtain ⟨_, _, rfl⟩ := he; rfl
  | _ => simp [earlyInput] at hx

theorem stepNow_quiet (s : State H) (x : Sync.Input H) (hx : earlyInput x = true) (h : NoKeptReads s) :
    Quiet (s.stepNow x).effects ∧ NoKeptReads (s.stepNow x).state := by
  have g1 := beforeRun_quiet s x h
  have g3 := preRun_quiet { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects g1.2
  have g4 := foldQuiet' ((s.beforeRun x).state.stepMachine x).effects.toList (fun t e => t.glueOne e)
    (fun t e he => glueOne_quiet t e (stepMachine_early _ x hx e he))
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H) ⟨Quiet.empty, g3.2⟩
  have g5 := afterRun_quiet _ x hx g4.2
  unfold State.stepNow
  dsimp only
  rw [← Array.foldl_toList]
  exact ⟨Quiet.append (Quiet.append (Quiet.append g1.1 g3.1) g4.1) g5.1, g5.2⟩

/-! ### The invariant before the first state -/

/-- The states the one step reaches from `initial cfg`, by any input at any clock. -/
inductive Reaches (cfg : Config) : State H → Prop
  | initial : Reaches cfg (initial cfg)
  | step {s : State H} (c : Clock) (i : Input H) : Reaches cfg s → Reaches cfg (s.step c i).state

def earlyDomainOf (d : Domain) : Bool := d == .account || d == .priority

def TimersEarly (s : State H) : Prop := ∀ t ∈ s.glue.timers, earlyDomainOf t.domain = true

def PendingEarly (s : State H) : Prop := ∀ p ∈ s.glue.pending, earlyInput p.input = true

theorem timer?_domain (m : MachineEffect H) (d : Domain) (t : Token) (ms : Nat) (h : m.timer? = some (d, t, ms)) :
    d = m.domain := by
  cases m with
  | account e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | channels e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | chatList e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | history e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | topicList e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | readState e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | outbox e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | priority e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | refs e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | counters e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]
  | refresh e => cases e <;> simp_all [MachineEffect.timer?, MachineEffect.domain]

theorem addTimer_early (s : State H) (d : Domain) (t : Token) (k : ClockKind) (due : Nat) (w : Option Nat)
    (h : TimersEarly s) (hd : earlyDomainOf d = true) : TimersEarly (s.addTimer d t k due w) := by
  intro x hx
  simp only [State.addTimer, List.mem_append, List.mem_singleton] at hx
  rcases hx with hx | hx
  · exact h x hx
  · subst hx; exact hd

theorem absorbOne_early (s : State H) (ran : Option (Sync.Input H)) (sends : List Token) (d : Domain) (t : Token)
    (ms : Nat) (h : TimersEarly s) (hd : earlyDomainOf d = true) : TimersEarly (s.absorbOne ran sends d t ms) := by
  unfold State.absorbOne
  split
  · exact addTimer_early _ _ _ _ _ _ h hd
  · split
    · exact addTimer_early _ _ _ _ _ _ h hd
    · exact addTimer_early _ _ _ _ _ _ h hd
  · split
    · exact addTimer_early _ _ _ _ _ _ h hd
    · exact addTimer_early _ _ _ _ _ _ h hd
  · exact addTimer_early _ _ _ _ _ _ h hd

theorem foldl_inv {α : Type} (P : Stepped H → Prop) (l : List α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, a ∈ l → P acc → P (g acc a)) (init : Stepped H) (h : P init) : P (l.foldl g init) := by
  induction l generalizing init with
  | nil => exact h
  | cons a l ih =>
    exact ih (fun acc b hb => hg acc b (List.mem_cons_of_mem _ hb)) _ (hg init a List.mem_cons_self h)

theorem absorb_early (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) (h : TimersEarly s)
    (hq : Quiet effects) : TimersEarly (s.absorb ran effects).state := by
  unfold State.absorb
  rw [← Array.foldl_toList]
  refine foldl_inv (fun acc : Stepped H => TimersEarly acc.state) _ _ ?_ _ h
  intro acc e he hacc
  split
  · rename_i m
    split
    · rename_i d t ms hm
      refine absorbOne_early _ _ _ _ _ _ hacc ?_
      have := hq _ he
      rw [timer?_domain m d t ms hm]
      simp only [Effect.domain?] at this
      revert this
      cases m <;> simp [MachineEffect.domain, earlyDomain, earlyDomainOf]
    · exact hacc
  · exact hacc

/-- The inbox, the timers and the start, which the run's glue leaves alone. -/
def State.frame (s : State H) : List (Posted H) × List Timer × Bool := (s.glue.pending, s.glue.timers, s.glue.started)

theorem release_frame (s : State H) (capped : Bool) : (s.release capped).state.frame = s.frame := rfl

theorem handBack_frame (s : State H) : s.handBack.state.frame = s.frame := rfl

theorem priorityGlue_frame (s : State H) (e : Priority.Effect) : (s.priorityGlue e).state.frame = s.frame := by
  unfold State.priorityGlue; split <;> rfl

theorem stepPriority_frame (s : State H) (y : Priority.Input) : (s.stepPriority y).state.frame = s.frame := by
  unfold State.stepPriority; dsimp only
  rw [arrayFoldl_field State.frame (g := fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects }) _
    (fun acc e => priorityGlue_frame acc.state e)]
  rfl

theorem withPage_frame (s : State H) (page : Page) (y : Priority.Input) :
    ((s.withPage page).stepPriority y).state.frame = s.frame := by rw [stepPriority_frame]; rfl

theorem refreshPending_frame (s : State H) (force : Bool) : (s.refreshPending force).state.frame = s.frame := by
  unfold State.refreshPending; split
  · rfl
  · dsimp only; split
    · exact withPage_frame _ _ _
    · rfl

theorem rerank_frame (s : State H) (page : Page) (y : Priority.Input) :
    ((s.withPage page).rerank.stepPriority y).state.frame = s.frame := by rw [stepPriority_frame]; rfl

theorem startChain_frame (s : State H) : s.startChain.state.frame = s.frame := by
  unfold State.startChain; dsimp only
  exact rerank_frame s { s.glue.page with inChain := true, generation := s.glue.page.generation + 1, named := [], tops := [] } _

theorem preScan_frame (s : State H) (e : Account.Effect H) : (s.preScan e).state.frame = s.frame := by
  unfold State.preScan; split
  · exact stepPriority_frame _ _
  · split
    · rfl
    · exact startChain_frame _
  · rfl
  · rfl

theorem preScanAll_frame (s : State H) (effects : Array (Account.Effect H)) : (s.preScanAll effects).state.frame = s.frame := by
  unfold State.preScanAll
  exact arrayFoldl_field State.frame (g := fun acc e => { state := (acc.state.preScan e).state, effects := acc.effects ++ (acc.state.preScan e).effects }) _
    (fun acc e => preScan_frame acc.state e) _

theorem statusGlue_frame (s : State H) (st : SyncStatus) : (s.statusGlue st).state.frame = s.frame := by
  unfold State.statusGlue; split <;> rfl

theorem glueOne_frame (s : State H) (e : Sync.Effect H) : (s.glueOne e).state.frame = s.frame := by
  cases e with
  | channels ce => simp only [State.glueOne]; split <;> rfl
  | priority pe => exact priorityGlue_frame _ _
  | account ae =>
    cases ae with
    | status st => exact statusGlue_frame _ _
    | _ => rfl
  | _ => rfl

theorem beforeRun_frame (s : State H) (x : Sync.Input H) : (s.beforeRun x).state.frame = s.frame := by
  unfold State.beforeRun; split
  · exact refreshPending_frame _ _
  · rfl

theorem preRun_frame (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    (s.preRun x effects).state.frame = s.frame := by
  unfold State.preRun; split
  · split
    · exact preScanAll_frame _ _
    · rfl
  · rfl

theorem afterRun_frame (s : State H) (x : Sync.Input H) : (s.afterRun x).state.frame = s.frame := by
  unfold State.afterRun; split
  · exact refreshPending_frame _ _
  · rfl
  · rfl

theorem stepNow_frame (s : State H) (x : Sync.Input H) : (s.stepNow x).state.frame = s.frame := by
  have g1 := beforeRun_frame s x
  have g3 := preRun_frame { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects
  have g4 := arrayFoldl_field State.frame
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    ((s.beforeRun x).state.stepMachine x).effects (fun acc e => glueOne_frame acc.state e)
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)
  unfold State.stepNow
  dsimp only
  rw [afterRun_frame, g4]
  exact g3.trans g1

/-! ### Before the start the inbox holds only the account's and the priority machine's inputs -/

theorem gate_early (s : State H) (x : Sync.Input H) (tag : Option H) (hs : s.glue.started = false)
    (hp : PendingEarly s) : PendingEarly (s.gate x tag).state ∧ (s.gate x tag).state.glue.timers = s.glue.timers ∧
      (s.gate x tag).state.glue.started = s.glue.started := by
  unfold State.gate
  rw [hs]
  simp only [Bool.false_eq_true, if_false]
  split
  · rename_i h
    refine ⟨?_, rfl, hs⟩
    intro p hp'
    simp only [State.enqueue, List.mem_append, List.mem_singleton] at hp'
    rcases hp' with hp' | hp'
    · exact hp p hp'
    · subst hp'
      cases x with
      | channels y => cases y <;> simp_all [beforeStartOf]
      | _ => simp_all [beforeStartOf, earlyInput]
  · exact ⟨hp, rfl, hs⟩
  · exact ⟨hp, rfl, hs⟩

theorem holdPost_frame (s : State H) (x : Sync.Input H) : (s.holdPost x).state.frame = s.frame := by
  unfold State.holdPost
  split <;> (try split) <;> (try split) <;> rfl

theorem post_early (s : State H) (x : Sync.Input H) (tag : Option H) (hs : s.glue.started = false)
    (hp : PendingEarly s) : PendingEarly (s.post x tag).state ∧ (s.post x tag).state.glue.timers = s.glue.timers ∧
      (s.post x tag).state.glue.started = s.glue.started := by
  unfold State.post
  have hf := holdPost_frame s x
  revert hf
  cases s.holdPost x with
  | consumed s' =>
    intro hf
    simp only [HoldRule.state, State.frame, Prod.mk.injEq] at hf
    exact ⟨by intro p hp'; rw [hf.1] at hp'; exact hp p hp', hf.2.1, hf.2.2⟩
  | pass s' =>
    intro hf
    simp only [HoldRule.state, State.frame, Prod.mk.injEq] at hf
    have := gate_early s' x tag (by rw [hf.2.2]; exact hs) (by intro p hp'; rw [hf.1] at hp'; exact hp p hp')
    exact ⟨this.1, this.2.1.trans hf.2.1, this.2.2.trans hf.2.2⟩

/-- The early part of a state: not started, the inbox and the timers the account's and the priority machine's. -/
def Early (s : State H) : Prop := s.glue.started = false ∧ PendingEarly s ∧ TimersEarly s

theorem Early.ofPost {s : State H} (x : Sync.Input H) (tag : Option H) (h : Early s) : Early (s.post x tag).state := by
  have := post_early s x tag h.1 h.2.1
  refine ⟨this.2.2.trans h.1, this.1, ?_⟩
  intro t ht; rw [this.2.1] at ht; exact h.2.2 t ht

theorem dropTimer_early (s : State H) (t : Timer) (h : Early s) : Early (s.dropTimer t) := by
  refine ⟨h.1, h.2.1, ?_⟩
  intro x hx
  simp only [State.dropTimer, List.mem_filter] at hx
  exact h.2.2 x hx.1

theorem fireOne_early' (s : State H) (t : Timer) (h : Early s) : Early (s.fireOne t).state :=
  Early.ofPost _ _ (dropTimer_early s t h)

theorem then_early (a : Stepped H) (b : State H → Stepped H) (ha : Early a.state) (hb : ∀ t, Early t → Early (b t).state) :
    Early (a.then b).state := by
  simp only [Stepped.then]; exact hb _ ha

theorem foldl_early {α : Type} (l : List α) (g : Stepped H → α → Stepped H) (hg : ∀ acc a, Early acc.state → Early (g acc a).state)
    (init : Stepped H) (h : Early init.state) : Early (l.foldl g init).state := by
  induction l generalizing init with
  | nil => exact h
  | cons a l ih => exact ih _ (hg _ a h)

theorem fire_early (s : State H) (h : Early s) : Early s.fire.state := by
  unfold State.fire
  refine then_early _ _ ?_ ?_
  · unfold State.fireAll
    exact foldl_early _ _ (fun acc t ha => then_early _ _ ha (fun u hu => fireOne_early' u t hu)) _ h
  · intro t ht; unfold State.fireResume
    split
    · split
      · dsimp only; split
        · exact Early.ofPost _ _ ⟨ht.1, ht.2.1, ht.2.2⟩
        · exact ⟨ht.1, ht.2.1, ht.2.2⟩
      · exact ht
    · exact ht

theorem Early.same {s t : State H} (h : Early s) (hf : t.frame = s.frame) : Early t := by
  simp only [State.frame, Prod.mk.injEq] at hf
  refine ⟨hf.2.2.trans h.1, ?_, ?_⟩
  · intro p hp; rw [hf.1] at hp; exact h.2.1 p hp
  · intro x hx; rw [hf.2.1] at hx; exact h.2.2 x hx

theorem rearmByWall_early (s : State H) (h : Early s) : Early s.rearmByWall.state := by
  unfold State.rearmByWall
  refine foldl_early _ _ (fun acc t ha => ?_) _ h
  split
  · split
    · exact then_early _ _ ha (fun u hu => fireOne_early' u _ hu)
    · refine ⟨ha.1, ha.2.1, ?_⟩
      intro x hx
      simp only [State.withTimers, List.mem_map] at hx
      obtain ⟨y, hy, rfl⟩ := hx
      split
      · exact ha.2.2 y hy
      · exact ha.2.2 y hy
  · exact ha

theorem flush_early (s : State H) (slots : List Outbox.Slot) (h : Early s) : Early (s.flush slots).state := by
  unfold State.flush
  refine foldl_early _ _ (fun acc x ha => ?_) _ h
  split
  · exact then_early _ _ ha (fun u hu => fireOne_early' u _ hu)
  · exact ha

theorem pace_early (s : State H) (p : Posted H) (h : Early s) : Early (s.pace p).state := by
  unfold State.pace
  rw [h.1]
  simp only [Bool.false_eq_true, if_false]
  split
  · exact Early.same h rfl
  · exact h
  · exact Early.same h rfl

theorem launchRefresh_early (s : State H) (h : Early s) : Early s.launchRefresh.state := by
  unfold State.launchRefresh; split
  · exact Early.same h rfl
  · exact h

theorem onStoredStateRead_early (s : State H) (b : Bool) (holes : Option (Array ChatList.Hole)) (h : Early s)
    (hs : (s.onStoredStateRead b holes).state.glue.started = false) : Early (s.onStoredStateRead b holes).state := by
  revert hs
  unfold State.onStoredStateRead
  split
  · intro hs; simp at hs
  · intro _; exact h

theorem onHost_early (s : State H) (x : HostInput H) (h : Early s) (hs : (s.onHost x).state.glue.started = false) :
    Early (s.onHost x).state := by
  cases x with
  | launched =>
    unfold State.onHost; dsimp only
    refine launchRefresh_early _ (Early.ofPost _ _ ?_)
    cases hl : s.glue.launched
    · simp only [hl, Bool.not_false, if_true, Bool.true_and]
      split
      · exact Early.ofPost _ _ (Early.same h rfl)
      · exact Early.same h rfl
    · simp only [hl, Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      exact h
  | storedStateRead b holes => exact onStoredStateRead_early s b holes h hs
  | namedResets channels tops fromAccount =>
    unfold State.onHost; dsimp only
    have h' : Early (if (fromAccount && s.isMainApp) = true then s.name channels tops else s) := by
      split
      · unfold State.name; dsimp only; split
        · exact Early.same h rfl
        · exact h
      · exact h
    split <;> split <;> first | exact h' | exact Early.ofPost _ _ h'
  | owedResets channels =>
    unfold State.onHost; dsimp only
    split
    · exact Early.same h rfl
    · exact Early.ofPost _ _ (Early.same h rfl)
  | pageCommitted commit tag positions =>
    unfold State.onHost; dsimp only
    exact foldl_early (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects })
      _ (fun acc p ha => pace_early acc.state p ha) _ h
  | firstPage entries holeAbove =>
    unfold State.onHost; dsimp only
    split
    · exact h
    · exact Early.ofPost _ _ (Early.same h rfl)
  | firstPageChainEnd chain =>
    unfold State.onHost; dsimp only
    split
    · exact Early.ofPost _ _ h
    · exact h
  | refreshEnabled => exact launchRefresh_early _ (Early.same h rfl)
  | foreground =>
    unfold State.onHost; dsimp only
    refine then_early _ _ ?_ (fun t ht => rearmByWall_early t ht)
    split
    · exact Early.ofPost _ _ (Early.same h rfl)
    · exact h
  | wake => exact h
  | connected on => exact Early.same h rfl
  | outboxFlush slots => exact flush_early _ _ h

/-! ### The start stays -/

theorem gate_started (s : State H) (x : Sync.Input H) (tag : Option H) :
    (s.gate x tag).state.glue.started = s.glue.started := by
  unfold State.gate; split
  · rfl
  · split <;> rfl

theorem post_started (s : State H) (x : Sync.Input H) (tag : Option H) :
    (s.post x tag).state.glue.started = s.glue.started := by
  unfold State.post
  have hf := holdPost_frame s x
  revert hf
  cases s.holdPost x with
  | consumed s' => intro hf; simp only [HoldRule.state, State.frame, Prod.mk.injEq] at hf; exact hf.2.2
  | pass s' => intro hf; simp only [HoldRule.state, State.frame, Prod.mk.injEq] at hf; rw [gate_started]; exact hf.2.2

theorem fire_started (s : State H) : s.fire.state.glue.started = s.glue.started := by
  unfold State.fire
  simp only [Stepped.then]
  have hr : ∀ t : State H, t.fireResume.state.glue.started = t.glue.started := by
    intro t; unfold State.fireResume
    split
    · split
      · dsimp only; split
        · rw [post_started]
        · rfl
      · rfl
    · rfl
  rw [hr]
  unfold State.fireAll
  exact foldl_field (fun t : State H => t.glue.started) _ _ (fun acc t => by simp only [Stepped.then, State.fireOne]; rw [post_started]; rfl) _

theorem absorb_started (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.glue.started = s.glue.started := by
  unfold State.absorb
  apply arrayFoldl_field (fun t : State H => t.glue.started)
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

theorem withWake_started (st : Stepped H) : st.withWake.state.glue.started = st.state.glue.started := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem launchRefresh_started (s : State H) : s.launchRefresh.state.glue.started = s.glue.started := by
  unfold State.launchRefresh; split <;> rfl

theorem onHost_started (s : State H) (x : HostInput H) (h : s.glue.started = true) :
    (s.onHost x).state.glue.started = true := by
  have hp : ∀ (t : State H) (y : Sync.Input H) (tag : Option H), t.glue.started = true → (t.post y tag).state.glue.started = true :=
    fun t y tag ht => (post_started t y tag).trans ht
  have hf : ∀ t : State H, t.glue.started = true → t.fire.state.glue.started = true := fun t ht => (fire_started t).trans ht
  cases x with
  | launched =>
    unfold State.onHost; dsimp only
    rw [launchRefresh_started]
    apply hp
    cases hl : s.glue.launched
    · simp only [hl, Bool.not_false, if_true, Bool.true_and]
      split
      · exact hp _ _ _ h
      · exact h
    · simp only [hl, Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      exact h
  | storedStateRead b holes =>
    show (s.onStoredStateRead b holes).state.glue.started = true
    unfold State.onStoredStateRead; split
    · rfl
    · exact h
  | namedResets channels tops fromAccount =>
    unfold State.onHost; dsimp only
    have h' : (if (fromAccount && s.isMainApp) = true then s.name channels tops else s).glue.started = true := by
      split
      · unfold State.name; dsimp only; split
        · exact h
        · exact h
      · exact h
    split <;> split <;> first | exact h' | exact hp _ _ _ h'
  | owedResets channels =>
    unfold State.onHost; dsimp only
    split
    · exact h
    · exact hp _ _ _ h
  | pageCommitted commit tag positions =>
    unfold State.onHost; dsimp only
    rw [foldl_field (fun t : State H => t.glue.started)
      (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects }) _
      (fun acc p => by simp only; unfold State.pace; split
                       · rfl
                       · split <;> rfl)]
    exact h
  | firstPage entries holeAbove =>
    unfold State.onHost; dsimp only
    split
    · exact h
    · exact hp _ _ _ h
  | firstPageChainEnd chain =>
    unfold State.onHost; dsimp only
    split
    · exact hp _ _ _ h
    · exact h
  | refreshEnabled => exact (launchRefresh_started _).trans h
  | foreground =>
    unfold State.onHost; dsimp only
    simp only [Stepped.then]
    have hr : ∀ t : State H, t.glue.started = true → t.rearmByWall.state.glue.started = true := by
      intro t ht; unfold State.rearmByWall
      rw [foldl_field (fun t : State H => t.glue.started) _ _ (fun acc t => by
        split
        · split
          · simp only [Stepped.then, State.fireOne]; rw [post_started]; rfl
          · rfl
        · rfl)]
      exact ht
    apply hr
    split
    · exact hp _ _ _ h
    · exact h
  | wake => exact h
  | connected on => exact h
  | outboxFlush slots =>
    unfold State.onHost State.flush
    rw [foldl_field (fun t : State H => t.glue.started) _ _ (fun acc x => by
      split
      · simp only [Stepped.then, State.fireOne]; rw [post_started]; rfl
      · rfl)]
    exact h

theorem dropNext_started (s : State H) : s.dropNext.glue.started = s.glue.started := by
  unfold State.dropNext; split
  · rfl
  · split <;> rfl

theorem asRun_started (s : State H) (x : Sync.Input H) : (s.asRun x).1.glue.started = s.glue.started := by
  unfold State.asRun; split <;> rfl

theorem stepNow_started (s : State H) (x : Sync.Input H) : (s.stepNow x).state.glue.started = s.glue.started := by
  have := stepNow_frame s x
  simp only [State.frame, Prod.mk.injEq] at this
  exact this.2.2

theorem run_started (s : State H) : s.run.state.glue.started = s.glue.started := by
  unfold State.run
  split
  · simp only [Stepped.then]; exact fire_started s
  · rw [stepNow_started, asRun_started, fire_started, dropNext_started]

theorem started_step (s : State H) (c : Clock) (i : Input H) (h : s.glue.started = true) :
    (s.step c i).state.glue.started = true := by
  unfold State.step
  dsimp only
  rw [withWake_started, absorb_started]
  cases i with
  | post x tag => simp only [State.stepInput, Stepped.then]; rw [fire_started, post_started]; exact h
  | host x => simp only [State.stepInput, Stepped.then]; rw [fire_started]; exact onHost_started _ x h
  | run => simp only [State.stepInput]; rw [run_started]; exact h

/-! ### The run before the start, and the theorem -/

theorem next_early (s : State H) (h : Early s) (p : Posted H) (hn : s.next = some p) : earlyInput p.input = true := by
  unfold State.next at hn
  split at hn
  · rename_i q rest hq; cases hn; exact h.2.1 _ (by rw [hq]; exact List.mem_cons_self)
  · rw [h.1] at hn; simp at hn

theorem dropNext_early (s : State H) (h : Early s) : Early s.dropNext := by
  unfold State.dropNext
  split
  · rename_i q rest hq
    refine ⟨h.1, ?_, h.2.2⟩
    intro p hp; exact h.2.1 p (by rw [hq]; exact List.mem_cons_of_mem _ hp)
  · split
    · exact Early.same h rfl
    · exact Early.same h rfl

theorem asRun_frame (s : State H) (x : Sync.Input H) : (s.asRun x).1.frame = s.frame := by
  unfold State.asRun; split <;> rfl

theorem asRun_earlyInput (s : State H) (x : Sync.Input H) (hx : earlyInput x = true) : earlyInput (s.asRun x).2 = true := by
  unfold State.asRun; split
  · rfl
  · rfl
  · exact hx

theorem run_early (s : State H) (h : Early s) (hk : NoKeptReads s) :
    Early s.run.state ∧ NoKeptReads s.run.state ∧ Quiet s.run.effects := by
  unfold State.run
  split
  · refine ⟨fire_early s h, ?_, ?_⟩
    · unfold NoKeptReads at hk ⊢; simp only [Stepped.then]; rw [fire_kept]; exact hk
    · simp only [Stepped.then]; exact (GlueOnly.append (fire_glue s) (moreIf_glue _)).quiet
  · rename_i p hn
    have hx := next_early s h p hn
    have e1 := fire_early s.dropNext (dropNext_early s h)
    have k1 : NoKeptReads s.dropNext.fire.state := by
      unfold NoKeptReads at hk ⊢; rw [fire_kept, dropNext_kept]; exact hk
    have e2 : Early (s.dropNext.fire.state.asRun p.input).1 := Early.same e1 (asRun_frame _ _)
    have k2 : NoKeptReads (s.dropNext.fire.state.asRun p.input).1 := by
      unfold NoKeptReads at k1 ⊢; rw [asRun_kept]; exact k1
    have q := stepNow_quiet _ _ (asRun_earlyInput s.dropNext.fire.state p.input hx) k2
    refine ⟨Early.same e2 (stepNow_frame _ _), q.2, ?_⟩
    exact Quiet.append (Quiet.append (fire_glue _).quiet q.1) (moreIf_glue _).quiet

/-- Each of the nine other machines as `initial cfg` built it. -/
def silent (cfg : Config) (a : Sync.State H) : Prop :=
  a.channels = (initial cfg : State H).sync.channels ∧ a.chatList = ChatList.initial ∧ a.history = History.initial ∧
    a.topicList = TopicList.initial ∧ a.readState = ReadState.initial ∧ a.outbox = Outbox.initial ∧
    a.refs = Refs.initial ∧ a.counters = Counters.initial ∧ a.refresh = Refresh.initial

theorem silent_moves {cfg : Config} {a b : Sync.State H} (h : silent cfg a) (hm : Moves a b) : silent cfg b := by
  obtain ⟨e, _⟩ := hm
  rw [e]; exact h

theorem silent_run {cfg : Config} {a : Sync.State H} (h : silent cfg a) (held : Bool) (x : Sync.Input H)
    (hx : earlyInput x = true) : silent cfg (runMachine held a x) := by
  cases x with
  | account y => simp only [runMachine, isPriority]; exact h
  | priority y => exact h
  | _ => simp [earlyInput] at hx

theorem holdPost_channelEffects (s : State H) (x : Sync.Input H) :
    (s.holdPost x).state.glue.kept.channelEffects = s.glue.kept.channelEffects := by
  unfold State.holdPost
  split <;> (try split) <;> (try split) <;> rfl

theorem post_noKeptReads (s : State H) (x : Sync.Input H) (tag : Option H) (h : NoKeptReads s) :
    NoKeptReads (s.post x tag).state := by
  unfold NoKeptReads at h ⊢
  unfold State.post
  have hc := holdPost_channelEffects s x
  revert hc
  cases s.holdPost x with
  | consumed s' => intro hc; simp only [HoldRule.state] at hc; rw [hc]; exact h
  | pass s' => intro hc; simp only [HoldRule.state] at hc; rw [gate_kept, hc]; exact h

theorem withWake_frame (st : Stepped H) : st.withWake.state.frame = st.state.frame := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem absorb_frame_pending (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.glue.pending = s.glue.pending ∧ (s.absorb ran effects).state.glue.started = s.glue.started :=
  ⟨absorb_pending _ _ _, absorb_started _ _ _⟩

/-- The step's tail (its timers kept, the wake) keeps the early part. -/
theorem tail_early (st : Stepped H) (ran : Option (Sync.Input H)) (h : Early st.state) (hq : Quiet st.effects)
    (hk : NoKeptReads st.state) :
    Early (st.state.absorb ran st.effects).withWake.state ∧ NoKeptReads (st.state.absorb ran st.effects).withWake.state ∧
      Quiet (st.state.absorb ran st.effects).withWake.effects := by
  have hf := withWake_frame (st.state.absorb ran st.effects)
  simp only [State.frame, Prod.mk.injEq] at hf
  refine ⟨⟨?_, ?_, ?_⟩, ?_, ?_⟩
  · rw [hf.2.2, absorb_started]; exact h.1
  · intro p hp; rw [hf.1, absorb_pending] at hp; exact h.2.1 p hp
  · intro t ht; rw [hf.2.1] at ht; exact absorb_early _ _ _ h.2.2 hq t ht
  · unfold NoKeptReads at hk ⊢; rw [withWake_kept, absorb_kept]; exact hk
  · exact withWake_quiet _ (absorb_quiet _ _ _ hq)

theorem step_early (s : State H) (c : Clock) (i : Input H) (h : Early s) (hk : NoKeptReads s)
    (hn : (s.step c i).state.glue.started = false) :
    Early (s.step c i).state ∧ NoKeptReads (s.step c i).state ∧ Quiet (s.step c i).effects := by
  have ht : Early (s.takeClock c) := Early.same h rfl
  unfold State.step at hn ⊢
  dsimp only at hn ⊢
  rw [withWake_started, absorb_started] at hn
  apply tail_early
  · cases i with
    | post x tag => exact fire_early _ (Early.ofPost x (some tag) ht)
    | host x =>
      simp only [State.stepInput, Stepped.then] at hn ⊢
      rw [fire_started] at hn
      exact fire_early _ (onHost_early _ x ht hn)
    | run => exact (run_early _ ht hk).1
  · cases i with
    | post x tag => exact (then_glue _ _ (post_glue _ _ _) (fun t => fire_glue t)).quiet
    | host x => exact (then_glue _ _ (onHost_glue _ _) (fun t => fire_glue t)).quiet
    | run => exact (run_early _ ht hk).2.2
  · cases i with
    | post x tag =>
      have := post_noKeptReads (s.takeClock c) x (some tag) hk
      unfold NoKeptReads at this ⊢; simp only [State.stepInput, Stepped.then]; rw [fire_kept]; exact this
    | host x =>
      unfold NoKeptReads at hk ⊢; simp only [State.stepInput, Stepped.then]; rw [fire_kept, onHost_kept]; exact hk
    | run => exact (run_early _ ht hk).2.1

/-- Before the first stored state (the main app's core): nothing has run but the account and the priority machine, the
inbox and the timers are theirs, and no reset read is kept. -/
theorem silent_inv {cfg : Config} {s : State H} (h : Reaches cfg s) (hk : cfg.kind = .mainApp) (hn : s.glue.started = false) :
    Early s ∧ NoKeptReads s ∧ silent cfg s.sync := by
  induction h with
  | initial =>
    refine ⟨⟨hn, ?_, ?_⟩, rfl, ?_⟩
    · intro p hp; simp [initial] at hp
    · intro t ht; simp [initial] at ht
    · exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | step c i hr ih =>
    rename_i s
    have hs : s.glue.started = false := by
      cases hss : s.glue.started with
      | false => rfl
      | true => rw [started_step s c i hss] at hn; cases hn
    obtain ⟨he, hkr, hsl⟩ := ih hs
    have hst := step_early s c i he hkr hn
    refine ⟨hst.1, hst.2.1, ?_⟩
    obtain ⟨held, hm⟩ := one_step_moves s c i
    revert hm
    cases hf : fedOne s i with
    | none => intro hm; exact silent_moves hsl hm
    | some x =>
      intro hm
      obtain ⟨_, p, hp, hpx, _⟩ := one_feeds_from_inbox s i x hf
      exact silent_moves (silent_run hsl held x (hpx ▸ next_early s he p hp)) hm

/-- silent_before_state (M8a's `cl_`, `tl_`, `rs_`, `ob_`, `rf_`, `ct_` and `channel_silent_before_state`, one theorem): on
the main app's core, before the first stored state, every machine but the account and the priority machine is as
`initial` built it, and every step emits only their effects and the glue's (the host's reads). -/
theorem one_silent_before_state {cfg : Config} {s : State H} (h : Reaches cfg s) (hk : cfg.kind = .mainApp)
    (hn : s.glue.started = false) :
    silent cfg s.sync ∧ ∀ c i, (s.step c i).state.glue.started = false → Quiet (s.step c i).effects := by
  have hi := silent_inv h hk hn
  exact ⟨hi.2.2, fun c i hs => (step_early s c i hi.1 hi.2.1 hs).2.2⟩

end SyncCore.One
