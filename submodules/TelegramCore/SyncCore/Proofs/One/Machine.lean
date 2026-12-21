import SyncCore.One.Host

/-!
The one machine's step composes the eleven machines (phase B, Task 9): inside `One`, a machine moves only by its own
step. Every glue function leaves the machines as they are (`SameSync`), or moves only the priority machine, by its own
step (`stepPriority_sync`); so a step's machines are its run's input stepped by its machine, the priority machine by a
list of its own inputs (`one_sync_steps`, `one_priority_steps`), and every theorem proved of a machine's step for all
inputs holds of that component as it is.
-/

namespace SyncCore.One

variable {H : Type}

/-! ### Steps that leave the machines alone -/

theorem takeClock_sync (s : State H) (c : Clock) : (s.takeClock c).sync = s.sync := rfl

theorem enqueue_sync (s : State H) (p : Posted H) : (s.enqueue p).state.sync = s.sync := rfl

theorem keep_sync (s : State H) (p : Posted H) : (s.keep p).state.sync = s.sync := rfl

theorem gate_sync (s : State H) (x : Sync.Input H) (tag : Option H) : (s.gate x tag).state.sync = s.sync := by
  unfold State.gate
  split
  · rfl
  · split <;> rfl

def HoldRule.state : HoldRule H → State H
  | .consumed s => s
  | .pass s => s

theorem holdPost_sync (s : State H) (x : Sync.Input H) : (s.holdPost x).state.sync = s.sync := by
  unfold State.holdPost
  split <;> (try split) <;> (try split) <;> rfl

theorem post_sync (s : State H) (x : Sync.Input H) (tag : Option H) : (s.post x tag).state.sync = s.sync := by
  unfold State.post
  have h := holdPost_sync s x
  revert h
  cases s.holdPost x with
  | consumed s' => intro h; exact h
  | pass s' => intro h; simp only [HoldRule.state] at h; rw [gate_sync]; exact h

theorem then_sync (a : Stepped H) (b : State H → Stepped H) (hb : ∀ t, (b t).state.sync = t.sync) :
    (a.then b).state.sync = a.state.sync := by
  simp only [Stepped.then]; exact hb _

theorem foldl_sync {α : Type} (l : List α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, (g acc a).state.sync = acc.state.sync) (init : Stepped H) :
    (l.foldl g init).state.sync = init.state.sync := by
  induction l generalizing init with
  | nil => rfl
  | cons a l ih => simp only [List.foldl]; rw [ih, hg]

theorem arrayFoldl_sync {α : Type} (l : Array α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, (g acc a).state.sync = acc.state.sync) (init : Stepped H) :
    (l.foldl g init).state.sync = init.state.sync := by
  rw [← Array.foldl_toList]; exact foldl_sync _ g hg init

theorem fireOne_sync (s : State H) (t : Timer) : (s.fireOne t).state.sync = s.sync := by
  unfold State.fireOne; rw [post_sync]; rfl

theorem fireAll_sync (s : State H) (ts : List Timer) : (s.fireAll ts).state.sync = s.sync := by
  unfold State.fireAll
  exact foldl_sync _ _ (fun acc t => then_sync _ _ (fun u => fireOne_sync u t)) _

theorem fireResume_sync (s : State H) : s.fireResume.state.sync = s.sync := by
  unfold State.fireResume
  split
  · split
    · dsimp only
      split
      · rw [post_sync]
      · rfl
    · rfl
  · rfl

theorem fire_sync (s : State H) : s.fire.state.sync = s.sync := by
  unfold State.fire; rw [then_sync _ _ fireResume_sync, fireAll_sync]

theorem rearmByWall_sync (s : State H) : s.rearmByWall.state.sync = s.sync := by
  unfold State.rearmByWall
  apply foldl_sync
  intro acc t
  split
  · split
    · exact then_sync _ _ (fun u => fireOne_sync u t)
    · rfl
  · rfl

theorem flush_sync (s : State H) (slots : List Outbox.Slot) : (s.flush slots).state.sync = s.sync := by
  unfold State.flush
  apply foldl_sync
  intro acc x
  split
  · exact then_sync _ _ (fun u => fireOne_sync u _)
  · rfl

theorem withWake_sync (st : Stepped H) : st.withWake.state.sync = st.state.sync := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem absorbOne_sync (s : State H) (ran : Option (Sync.Input H)) (sends : List Token) (d : Domain) (t : Token)
    (ms : Nat) : (s.absorbOne ran sends d t ms).sync = s.sync := by
  unfold State.absorbOne
  split
  · rfl
  · split <;> rfl
  · split <;> rfl
  · rfl

theorem absorb_sync (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.sync = s.sync := by
  unfold State.absorb
  rw [arrayFoldl_sync]
  intro acc e
  split
  · split
    · exact absorbOne_sync _ _ _ _ _ _
    · rfl
  · rfl

theorem withPage_sync (s : State H) (page : Page) : (s.withPage page).sync = s.sync := rfl

theorem rerank_sync (s : State H) : s.rerank.sync = s.sync := rfl

theorem withKept_sync (s : State H) (k : Kept H) : (s.withKept k).sync = s.sync := rfl

theorem name_sync (s : State H) (channels : List ChannelId) (tops : List ChannelTop) :
    (s.name channels tops).sync = s.sync := by
  unfold State.name; dsimp only; split <;> rfl

theorem ite_name_sync (b : Bool) (s : State H) (channels : List ChannelId) (tops : List ChannelTop) :
    (if b = true then s.name channels tops else s).sync = s.sync := by
  split
  · exact name_sync _ _ _
  · rfl

theorem launchRefresh_sync (s : State H) : s.launchRefresh.state.sync = s.sync := by
  unfold State.launchRefresh; split <;> rfl

theorem onStoredStateRead_sync (s : State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    (s.onStoredStateRead b holes).state.sync = s.sync := by
  unfold State.onStoredStateRead; split <;> rfl

theorem pace_sync (s : State H) (p : Posted H) : (s.pace p).state.sync = s.sync := by
  unfold State.pace; split
  · rfl
  · split <;> rfl

theorem onHost_sync (s : State H) (x : HostInput H) : (s.onHost x).state.sync = s.sync := by
  cases x with
  | launched =>
    unfold State.onHost; dsimp only
    rw [launchRefresh_sync, post_sync]
    cases hl : s.glue.launched
    · simp only [hl, Bool.not_false, if_true, Bool.true_and]
      split
      · rw [post_sync]
      · rfl
    · simp only [hl, Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      rfl
  | storedStateRead b holes => exact onStoredStateRead_sync _ _ _
  | namedResets channels tops fromAccount =>
    unfold State.onHost; dsimp only
    split <;> split <;> first | exact ite_name_sync _ _ _ _ | (rw [post_sync]; exact ite_name_sync _ _ _ _)
  | owedResets channels =>
    unfold State.onHost; dsimp only
    split
    · rfl
    · rw [post_sync]
  | pageCommitted commit tag positions =>
    unfold State.onHost; dsimp only
    exact foldl_sync (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects })
      _ (fun acc p => pace_sync acc.state p) _
  | firstPage entries holeAbove =>
    unfold State.onHost; dsimp only
    split
    · rfl
    · rw [post_sync]; rfl
  | firstPageChainEnd chain =>
    unfold State.onHost; dsimp only
    split
    · rw [post_sync]
    · rfl
  | refreshEnabled => unfold State.onHost; rw [launchRefresh_sync]
  | foreground =>
    unfold State.onHost; dsimp only
    rw [then_sync _ _ rearmByWall_sync]; split
    · rw [post_sync]
    · rfl
  | wake => rfl
  | connected on => rfl
  | outboxFlush slots => exact flush_sync _ _

theorem dropNext_sync (s : State H) : s.dropNext.sync = s.sync := by
  unfold State.dropNext; split
  · rfl
  · split <;> rfl

theorem asRun_sync (s : State H) (x : Sync.Input H) : (s.asRun x).1.sync = s.sync := by
  unfold State.asRun; split <;> rfl

theorem handBack_sync (s : State H) : s.handBack.state.sync = s.sync := rfl

theorem release_sync (s : State H) (capped : Bool) : (s.release capped).state.sync = s.sync := rfl

theorem priorityGlue_sync (s : State H) (e : Priority.Effect) : (s.priorityGlue e).state.sync = s.sync := by
  unfold State.priorityGlue; split <;> rfl

theorem statusGlue_sync (s : State H) (st : SyncStatus) : (s.statusGlue st).state.sync = s.sync := by
  unfold State.statusGlue; split <;> rfl

theorem glueOne_sync (s : State H) (e : Sync.Effect H) : (s.glueOne e).state.sync = s.sync := by
  unfold State.glueOne; split
  · split <;> rfl
  · exact priorityGlue_sync _ _
  · exact statusGlue_sync _ _
  · rfl

/-! ### Steps that move the priority machine, by its own step -/

/-- The priority machine after `xs`, each by its own step. -/
def prioritySteps (p : Priority.State) (xs : List Priority.Input) : Priority.State :=
  xs.foldl (fun p x => (p.step x).state) p

/-- `b` is `a` but the priority machine, which moved by its own steps. -/
def Moves (a b : Sync.State H) : Prop :=
  b = { a with priority := b.priority } ∧ ∃ xs, b.priority = prioritySteps a.priority xs

theorem Moves.refl (a : Sync.State H) : Moves a a := ⟨rfl, [], rfl⟩

theorem Moves.ofEq {a b : Sync.State H} (h : b = a) : Moves a b := by subst h; exact Moves.refl _

theorem prioritySteps_append (p : Priority.State) (xs ys : List Priority.Input) :
    prioritySteps p (xs ++ ys) = prioritySteps (prioritySteps p xs) ys := by
  simp [prioritySteps, List.foldl_append]

theorem Moves.trans {a b c : Sync.State H} (h1 : Moves a b) (h2 : Moves b c) : Moves a c := by
  obtain ⟨e1, xs, p1⟩ := h1
  obtain ⟨e2, ys, p2⟩ := h2
  refine ⟨?_, xs ++ ys, ?_⟩
  · rw [e2, e1]
  · rw [p2, p1, prioritySteps_append]

theorem Moves.step (a : Sync.State H) (y : Priority.Input) : Moves a { a with priority := (a.priority.step y).state } :=
  ⟨rfl, [y], rfl⟩

theorem stepPriority_sync (s : State H) (x : Priority.Input) :
    (s.stepPriority x).state.sync = { s.sync with priority := (s.sync.priority.step x).state } := by
  unfold State.stepPriority; dsimp only
  rw [arrayFoldl_sync (g := fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects }) _
    (fun acc e => priorityGlue_sync acc.state e)]

theorem stepPriority_moves (s : State H) (x : Priority.Input) : Moves s.sync (s.stepPriority x).state.sync := by
  rw [stepPriority_sync]; exact Moves.step _ _

theorem refreshPending_moves (s : State H) (force : Bool) : Moves s.sync (s.refreshPending force).state.sync := by
  unfold State.refreshPending; split
  · exact Moves.refl _
  · dsimp only; split
    · exact Moves.trans (Moves.ofEq (withPage_sync _ _)) (stepPriority_moves _ _)
    · exact Moves.refl _

theorem startChain_moves (s : State H) : Moves s.sync s.startChain.state.sync := by
  unfold State.startChain; dsimp only
  exact stepPriority_moves _ _

theorem preScan_moves (s : State H) (e : Account.Effect H) : Moves s.sync (s.preScan e).state.sync := by
  unfold State.preScan; split
  · exact stepPriority_moves _ _
  · split
    · exact Moves.refl _
    · exact startChain_moves _
  · exact Moves.refl _
  · exact Moves.refl _

theorem foldl_moves {α : Type} (l : List α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, Moves acc.state.sync (g acc a).state.sync) (init : Stepped H) :
    Moves init.state.sync (l.foldl g init).state.sync := by
  induction l generalizing init with
  | nil => exact Moves.refl _
  | cons a l ih => exact Moves.trans (hg init a) (ih _)

theorem arrayFoldl_moves {α : Type} (l : Array α) (g : Stepped H → α → Stepped H)
    (hg : ∀ acc a, Moves acc.state.sync (g acc a).state.sync) (init : Stepped H) :
    Moves init.state.sync (l.foldl g init).state.sync := by
  rw [← Array.foldl_toList]; exact foldl_moves _ g hg init

theorem preScanAll_moves (s : State H) (effects : Array (Account.Effect H)) : Moves s.sync (s.preScanAll effects).state.sync := by
  unfold State.preScanAll
  exact arrayFoldl_moves (g := fun acc e => { state := (acc.state.preScan e).state, effects := acc.effects ++ (acc.state.preScan e).effects }) _
    (fun acc e => preScan_moves acc.state e) _

theorem beforeRun_moves (s : State H) (x : Sync.Input H) : Moves s.sync (s.beforeRun x).state.sync := by
  unfold State.beforeRun; split
  · exact refreshPending_moves _ _
  · exact Moves.refl _

theorem preRun_moves (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    Moves s.sync (s.preRun x effects).state.sync := by
  unfold State.preRun; split
  · split
    · exact preScanAll_moves _ _
    · exact Moves.refl _
  · exact Moves.refl _

theorem afterRun_moves (s : State H) (x : Sync.Input H) : Moves s.sync (s.afterRun x).state.sync := by
  unfold State.afterRun; split
  · exact refreshPending_moves _ _
  · exact Moves.ofEq (handBack_sync _)
  · exact Moves.refl _

/-! ### A run: its input by its machine, then the glue -/

/-- A machine's step as the one step takes it: refs' by its held step with the hold `held`. -/
def stepWith (held : Bool) (a : Sync.State H) (x : Sync.Input H) : Sync.State H :=
  match x with
  | .refs input => { a with refs := (a.refs.stepHeld held input).state }
  | x => (a.step x).state

def isPriority : Sync.Input H → Bool
  | .priority _ => true
  | _ => false

/-- The machines after a run of `x`, but the priority machine's moves (which `Moves` counts). -/
def runMachine (held : Bool) (a : Sync.State H) (x : Sync.Input H) : Sync.State H :=
  if isPriority x then a else stepWith held a x

theorem stepMachine_state (s : State H) (x : Sync.Input H) : (s.stepMachine x).state = stepWith s.held s.sync x := by
  unfold State.stepMachine stepWith; cases x <;> rfl

theorem beforeRun_other (s : State H) (x : Sync.Input H) (hx : isPriority x = false) : s.beforeRun x = s.unchanged := by
  cases x <;> first | rfl | simp [isPriority] at hx

theorem preRun_priority (s : State H) (y : Priority.Input) (effects : Array (Sync.Effect H)) :
    s.preRun (.priority y) effects = s.unchanged := rfl

theorem stepNow_moves (s : State H) (x : Sync.Input H) :
    Moves (runMachine s.held s.sync x) (s.stepNow x).state.sync := by
  unfold State.stepNow
  dsimp only
  refine Moves.trans ?_ (afterRun_moves _ x)
  rw [arrayFoldl_sync (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects }) _
    (fun acc e => glueOne_sync acc.state e)]
  refine Moves.trans ?_ (preRun_moves _ x _)
  rw [stepMachine_state]
  cases hp : isPriority x with
  | false =>
    rw [beforeRun_other s x hp]
    simp only [runMachine, hp, State.unchanged]
    exact Moves.refl _
  | true =>
    cases x with
    | priority y =>
      simp only [runMachine, isPriority, if_true]
      refine Moves.trans (beforeRun_moves s (.priority y)) ?_
      exact Moves.step _ _
    | _ => simp [isPriority] at hp

theorem runMachine_asRun (h : Bool) (a : Sync.State H) (t : State H) (x : Sync.Input H) :
    runMachine h a (t.asRun x).2 = runMachine h a x := by
  unfold State.asRun; split <;> rfl

/-- What a run steps: the inbox's next input (`State.next`). -/
def fedOne (s : State H) : Input H → Option (Sync.Input H)
  | .run => s.next.map (·.input)
  | _ => none

theorem next_takeClock (s : State H) (c : Clock) : (s.takeClock c).next = s.next := rfl

theorem run_moves (s : State H) :
    ∃ h, Moves (match s.next.map (·.input) with | some x => runMachine h s.sync x | none => s.sync) s.run.state.sync := by
  unfold State.run
  cases hn : s.next with
  | none =>
    refine ⟨false, ?_⟩
    simp only [Option.map]
    rw [then_sync _ _ (fun _ => rfl), fire_sync]
    exact Moves.refl _
  | some p =>
    refine ⟨((s.dropNext.fire).state.asRun p.input).1.held, ?_⟩
    simp only [Option.map]
    have hm := stepNow_moves ((s.dropNext.fire).state.asRun p.input).1 ((s.dropNext.fire).state.asRun p.input).2
    rw [runMachine_asRun, asRun_sync, fire_sync, dropNext_sync] at hm
    exact hm

/-- Composition: a step's machines are what its run's input (`fedOne`) does by its machine (refs' by its held step,
with some hold), but the priority machine, which moves by its own steps (`Moves`). -/
theorem one_step_moves (s : State H) (c : Clock) (i : Input H) :
    ∃ h, Moves (match fedOne s i with | some x => runMachine h s.sync x | none => s.sync) (s.step c i).state.sync := by
  unfold State.step
  dsimp only
  rw [withWake_sync, absorb_sync]
  cases i with
  | post x tag =>
    refine ⟨false, ?_⟩
    simp only [fedOne, State.stepInput]
    rw [then_sync _ _ fire_sync, post_sync]
    exact Moves.refl _
  | host x =>
    refine ⟨false, ?_⟩
    simp only [fedOne, State.stepInput]
    rw [then_sync _ _ fire_sync, onHost_sync]
    exact Moves.refl _
  | run =>
    simp only [fedOne, State.stepInput]
    have := run_moves (s.takeClock c)
    rw [next_takeClock, takeClock_sync] at this
    exact this

/-! ### Each machine by its own step

One lemma per machine: inside `One` it moves only by its own step on the inputs the step feeds it (`fed…`: a run's
input, if it is the machine's), so every theorem proved of that step for all inputs holds of the component as it is.
-/

/-- The inputs a step feeds the account machine. -/
def fedAccount (s : State H) (i : Input H) : List (Account.Input H) :=
  match fedOne s i with
  | some (.account x) => [x]
  | _ => []

theorem one_account_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.account = (fedAccount s i).foldl (fun m x => (m.stepByPolicy x).state) s.sync.account := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.account e]
  simp only [fedAccount]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the channels machine. -/
def fedChannels (s : State H) (i : Input H) : List (Channels.Input H) :=
  match fedOne s i with
  | some (.channels x) => [x]
  | _ => []

theorem one_channels_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.channels = (fedChannels s i).foldl (fun m x => (m.step x).state) s.sync.channels := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.channels e]
  simp only [fedChannels]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the chatList machine. -/
def fedChatList (s : State H) (i : Input H) : List (ChatList.Input H) :=
  match fedOne s i with
  | some (.chatList x) => [x]
  | _ => []

theorem one_chatList_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.chatList = (fedChatList s i).foldl (fun m x => (m.step x).state) s.sync.chatList := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.chatList e]
  simp only [fedChatList]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the history machine. -/
def fedHistory (s : State H) (i : Input H) : List (History.Input H) :=
  match fedOne s i with
  | some (.history x) => [x]
  | _ => []

theorem one_history_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.history = (fedHistory s i).foldl (fun m x => (m.step x).state) s.sync.history := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.history e]
  simp only [fedHistory]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the topicList machine. -/
def fedTopicList (s : State H) (i : Input H) : List (TopicList.Input H) :=
  match fedOne s i with
  | some (.topicList x) => [x]
  | _ => []

theorem one_topicList_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.topicList = (fedTopicList s i).foldl (fun m x => (m.step x).state) s.sync.topicList := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.topicList e]
  simp only [fedTopicList]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the readState machine. -/
def fedReadState (s : State H) (i : Input H) : List (ReadState.Input H) :=
  match fedOne s i with
  | some (.readState x) => [x]
  | _ => []

theorem one_readState_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.readState = (fedReadState s i).foldl (fun m x => (m.step x).state) s.sync.readState := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.readState e]
  simp only [fedReadState]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the outbox machine. -/
def fedOutbox (s : State H) (i : Input H) : List (Outbox.Input H) :=
  match fedOne s i with
  | some (.outbox x) => [x]
  | _ => []

theorem one_outbox_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.outbox = (fedOutbox s i).foldl (fun m x => (m.step x).state) s.sync.outbox := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.outbox e]
  simp only [fedOutbox]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the counters machine. -/
def fedCounters (s : State H) (i : Input H) : List (Counters.Input H) :=
  match fedOne s i with
  | some (.counters x) => [x]
  | _ => []

theorem one_counters_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.counters = (fedCounters s i).foldl (fun m x => (m.step x).state) s.sync.counters := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.counters e]
  simp only [fedCounters]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The inputs a step feeds the refresh machine. -/
def fedRefresh (s : State H) (i : Input H) : List (Refresh.Input) :=
  match fedOne s i with
  | some (.refresh x) => [x]
  | _ => []

theorem one_refresh_steps (s : State H) (c : Clock) (i : Input H) :
    (s.step c i).state.sync.refresh = (fedRefresh s i).foldl (fun m x => (m.step x).state) s.sync.refresh := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  rw [congrArg Sync.State.refresh e]
  simp only [fedRefresh]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

def fedRefs (s : State H) (i : Input H) : List (Refs.Input H) :=
  match fedOne s i with
  | some (.refs x) => [x]
  | _ => []

/-- The follow-ups' machine by its held step (the host's hold), with some hold. -/
theorem one_refs_steps (s : State H) (c : Clock) (i : Input H) :
    ∃ b, (s.step c i).state.sync.refs = (fedRefs s i).foldl (fun m x => (m.stepHeld b x).state) s.sync.refs := by
  obtain ⟨h, e, _⟩ := one_step_moves s c i
  refine ⟨h, ?_⟩
  rw [congrArg Sync.State.refs e]
  simp only [fedRefs]
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-- The priority machine by its own step, on inputs the run and the glue feed it. -/
theorem one_priority_steps (s : State H) (c : Clock) (i : Input H) :
    ∃ xs, (s.step c i).state.sync.priority = prioritySteps s.sync.priority xs := by
  obtain ⟨h, _, xs, e⟩ := one_step_moves s c i
  refine ⟨xs, ?_⟩
  rw [e]
  congr 1
  cases fedOne s i with
  | none => rfl
  | some x => cases x <;> rfl

/-! ### A run, spelled out (Task 10's world calls these) -/

/-- A run of `x`, the inbox's next input: the next taken, the timers due fired, `x` stepped by its machine with the glue
around it (`stepNow`), `more` if anything is left. -/
def State.runOf (t : State H) (x : Sync.Input H) : Stepped H :=
  let fired := t.dropNext.fire
  let stepped := fired.state.stepNow x
  { state := stepped.state, effects := fired.effects ++ stepped.effects ++ stepped.state.moreIf }

/-- `State.step` is the machines' steps and the glue functions, nothing else: a run of an account input is the account
machine's step inside `stepNow` (its pre-scan before its effects, `glueOne` on each), then the step's tail. -/
theorem one_run_account (s : State H) (c : Clock) (p : Posted H) (y : Account.Input H) (hn : s.next = some p)
    (hp : p.input = .account y) :
    s.step c .run = (((s.takeClock c).runOf (.account y)).state.absorb (some (.account y))
      ((s.takeClock c).runOf (.account y)).effects).withWake := by
  unfold State.step State.stepInput State.run State.runOf
  simp only [next_takeClock, hn, Option.map_some, hp]
  rfl

/-- The same of a channel input: the channel machine's step inside `stepNow` (its kept reset reads, the coordinator's
effects), then the step's tail. -/
theorem one_run_channels (s : State H) (c : Clock) (p : Posted H) (y : Channels.Input H) (hn : s.next = some p)
    (hp : p.input = .channels y) :
    s.step c .run = (((s.takeClock c).runOf (.channels y)).state.absorb (some (.channels y))
      ((s.takeClock c).runOf (.channels y)).effects).withWake := by
  unfold State.step State.stepInput State.run State.runOf
  simp only [next_takeClock, hn, Option.map_some, hp]
  rfl

end SyncCore.One
