import SyncCore.ChatList.Step
import SyncCore.ReadState.Step
import SyncCore.Refs.Step
import SyncCore.TopicList.Step
import SyncCore.History.Step
import SyncCore.History.Host
import SyncCore.Sched.Step

open SyncCore

attribute [local instance_reducible]
  ChatList.instDecidableEqStepped.decEq
  ChatList.instReprStepped.repr
  ChatList.instInhabitedStepped.default
  ReadState.instDecidableEqStepped.decEq
  ReadState.instReprStepped.repr
  ReadState.instInhabitedStepped.default
  Refs.instDecidableEqStepped.decEq
  Refs.instReprStepped.repr
  Refs.instInhabitedStepped.default
  TopicList.instDecidableEqStage.decEq
  TopicList.instReprStage.repr
  TopicList.instInhabitedStage.default
  TopicList.instDecidableEqFill.decEq
  TopicList.instReprFill.repr
  TopicList.instInhabitedFill.default
  TopicList.instDecidableEqState.decEq
  TopicList.instReprState.repr
  TopicList.instInhabitedState.default
  TopicList.instDecidableEqStepped.decEq
  TopicList.instReprStepped.repr
  TopicList.instInhabitedStepped.default
  TopicList.State.token
  History.instDecidableEqStage.decEq
  History.instReprStage.repr
  History.instInhabitedStage.default
  History.instDecidableEqFill.decEq
  History.instReprFill.repr
  History.instInhabitedFill.default
  History.instDecidableEqState.decEq
  History.instReprState.repr
  History.instInhabitedState.default
  History.instDecidableEqStepped.decEq
  History.instReprStepped.repr
  History.instInhabitedStepped.default
  History.State.token
  Sched.instDecidableEqQueued.decEq
  Sched.instReprQueued.repr
  Sched.instDecidableEqOutcome.decEq
  Sched.instReprOutcome.repr
  Sched.instInhabitedOutcome.default
  Sched.instDecidableEqInput.decEq
  Sched.instReprInput.repr
  Sched.instDecidableEqEffect.decEq
  Sched.instReprEffect.repr
  Sched.instDecidableEqRunning.decEq
  Sched.instReprRunning.repr
  Sched.instDecidableEqWaiting.decEq
  Sched.instReprWaiting.repr
  Sched.instDecidableEqState.decEq
  Sched.instReprState.repr
  Sched.instDecidableEqStepped.decEq
  Sched.instReprStepped.repr
  Sched.State.token

namespace ClassFStepInstances

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def bit (b : Bool) : String :=
  if b then "1" else "0"

@[noinline, nospecialize]
private def useEq {α : Type} (same : (a b : α) → Decidable (a = b)) (a b : α) : Bool :=
  @decide _ (same a b)

@[noinline, nospecialize]
private def checkEq1 {F : Type → Type}
    (instFn : {H : Type} → [DecidableEq H] → (a b : F H) → Decidable (a = b))
    (decFn : {H : Type} → [DecidableEq H] → (a b : F H) → Decidable (a = b))
    (a b : F Nat) : String :=
  bit (useEq (@instFn Nat _) a a) ++ bit (useEq (@instFn Nat _) a b) ++
    bit (useEq (@decFn Nat _) a a) ++ bit (useEq (@decFn Nat _) a b)

@[noinline, nospecialize]
private def checkEq2 {F : Type → Type → Type}
    (instFn : {K W : Type} → [DecidableEq K] → [DecidableEq W] → (a b : F K W) → Decidable (a = b))
    (decFn : {K W : Type} → [DecidableEq K] → [DecidableEq W] → (a b : F K W) → Decidable (a = b))
    (a b : F Nat Nat) : String :=
  bit (useEq (@instFn Nat Nat _ _) a a) ++ bit (useEq (@instFn Nat Nat _ _) a b) ++
    bit (useEq (@decFn Nat Nat _ _) a a) ++ bit (useEq (@decFn Nat Nat _ _) a b)

@[noinline, nospecialize]
private def useRepr {α : Type} (r : Repr α) (x : α) (p : Nat) : String :=
  clean (r.reprPrec x p)

@[noinline, nospecialize]
private def useReprFn {α : Type} (f : α → Nat → Std.Format) (x : α) (p : Nat) : String :=
  clean (f x p)

@[noinline, nospecialize]
private def repr1 {F : Type → Type}
    (inst : {H : Type} → [Repr H] → Repr (F H))
    (reprFn : {H : Type} → [Repr H] → F H → Nat → Std.Format)
    (x : F Nat) (p : Nat) : String :=
  let a := useRepr (@inst Nat _) x p
  let b := useReprFn (@reprFn Nat _) x p
  if a == b then a else a ++ " != " ++ b

@[noinline, nospecialize]
private def repr2 {F : Type → Type → Type}
    (inst : {K W : Type} → [Repr K] → [Repr W] → Repr (F K W))
    (reprFn : {K W : Type} → [Repr K] → [Repr W] → F K W → Nat → Std.Format)
    (x : F Nat Nat) (p : Nat) : String :=
  let a := useRepr (@inst Nat Nat _ _) x p
  let b := useReprFn (@reprFn Nat Nat _ _) x p
  if a == b then a else a ++ " != " ++ b

@[noinline, nospecialize]
private def inhabitedP {F : Type → Type} (inst : {H : Type} → Inhabited (F H)) : F Nat :=
  (@inst Nat).default

@[noinline, nospecialize]
private def defaultP {F : Type → Type} (val : {H : Type} → F H) : F Nat :=
  @val Nat

@[noinline, nospecialize]
private def use1 {α β : Type} (f : α → β) (x : α) : β := f x

@[noinline, nospecialize]
private def checkInhabited {F : Type → Type}
    (inst : {H : Type} → Inhabited (F H))
    (defVal : {H : Type} → F H)
    (r : {H : Type} → [Repr H] → Repr (F H)) : String :=
  let a := useRepr (@r Nat _) (inhabitedP (F := F) inst) 0
  let b := useRepr (@r Nat _) (defaultP (F := F) defVal) 0
  if a == b then a else a ++ " != " ++ b

private def chatListSteppedPair : ChatList.Stepped Nat × ChatList.Stepped Nat :=
  let h : ChatList.Hole := ⟨0, ⟨10, 20, 30⟩⟩
  let s1 : ChatList.Stepped Nat := { state := ChatList.initial, effects := #[.send ⟨1⟩ h] }
  let s2 : ChatList.Stepped Nat := { state := { ChatList.initial with nextToken := 2 }, effects := #[.commit ⟨2⟩ ⟨h, some 7⟩] }
  (s1, s2)

private def readStateSteppedPair : ReadState.Stepped Nat × ReadState.Stepped Nat :=
  let k : ReadState.Key := ⟨5, some 2⟩
  let s1 : ReadState.Stepped Nat := { state := ReadState.initial, effects := #[.send ⟨0⟩ k (.push 9)] }
  let s2 : ReadState.Stepped Nat := { state := { ReadState.initial with nextToken := 1 }, effects := #[.commit ⟨1⟩ (.pushed k 9 42)] }
  (s1, s2)

private def refsSteppedPair : Refs.Stepped Nat × Refs.Stepped Nat :=
  let k : Refs.Key := ⟨8, .reply⟩
  let s1 : Refs.Stepped Nat := { state := Refs.initial, effects := #[.send ⟨0⟩ k ⟨3⟩] }
  let s2 : Refs.Stepped Nat := { state := { Refs.initial with nextToken := 1 }, effects := #[.commit ⟨1⟩ (.resolved k 3 99)] }
  (s1, s2)

private def topicStagePair : TopicList.Stage Nat × TopicList.Stage Nat :=
  (.confirming 11, .committing)

private def topicFillPair : TopicList.Fill Nat × TopicList.Fill Nat :=
  let h : TopicList.Hole := ⟨4, some ⟨1, 2, 3⟩⟩
  (⟨⟨0⟩, h, 0, .request⟩, ⟨⟨1⟩, h, 1, .confirming 11⟩)

private def topicStatePair : TopicList.State Nat × TopicList.State Nat :=
  let h : TopicList.Hole := ⟨4, none⟩
  let f : TopicList.Fill Nat := ⟨⟨0⟩, h, 0, .confirming 5⟩
  (⟨[h], [f], [], 3⟩, ⟨[], [], [⟨h, some ⟨2⟩, 1⟩], 4⟩)

private def topicSteppedPair : TopicList.Stepped Nat × TopicList.Stepped Nat :=
  let (st1, st2) := topicStatePair
  let h : TopicList.Hole := ⟨4, none⟩
  (⟨st1, #[.send ⟨0⟩ h]⟩, ⟨st2, #[.commit ⟨1⟩ ⟨h, 8, [9]⟩]⟩)

private def historyStagePair : History.Stage Nat × History.Stage Nat :=
  (.reading (some 3) (1, 10) 1, .confirming none (2, 8) 2)

private def historyFillPair : History.Fill Nat × History.Fill Nat :=
  let e : History.Entry := ⟨⟨7, none, 0⟩, .around 50, 20, {}⟩
  (⟨⟨0⟩, .view, e, .request 0⟩, ⟨⟨1⟩, .preload, e, .reading (some 6) (1, 50) 1⟩)

private def historyStatePair : History.State Nat × History.State Nat :=
  let e : History.Entry := ⟨⟨7, some 2, 1⟩, .range 10 20, 30, {}⟩
  let f : History.Fill Nat := ⟨⟨0⟩, .opener, e, .committing⟩
  (⟨[(.opener, e)], [f], [], [(e, ⟨5⟩)], 6⟩, ⟨[], [], [⟨e, none, 2⟩], [], 7⟩)

private def historySteppedPair : History.Stepped Nat × History.Stepped Nat :=
  let (st1, st2) := historyStatePair
  let e : History.Entry := ⟨⟨7, none, 0⟩, .around 50, 20, {}⟩
  (⟨st1, #[.cancel ⟨0⟩]⟩, ⟨st2, #[.commit ⟨1⟩ ⟨e, some 9, (1, 50), [3]⟩]⟩)

private def schedQueuedPair : Sched.Queued Nat Nat × Sched.Queued Nat Nat :=
  (⟨1, 10⟩, ⟨2, 20⟩)

private def schedOutcomePair : Sched.Outcome Nat × Sched.Outcome Nat :=
  (.again (some 5) true, .next 2)

private def schedInputPair : Sched.Input Nat Nat × Sched.Input Nat Nat :=
  (.want 1 10, .answered ⟨2⟩ (.at 0) (.again (some 4) false))

private def schedEffectPair : Sched.Effect Nat Nat × Sched.Effect Nat Nat :=
  (.send ⟨1⟩ 2 3 [⟨4, 5⟩], .ended 2 3 .done)

private def schedRunningPair : Sched.Running Nat Nat × Sched.Running Nat Nat :=
  (⟨⟨1⟩, 2, 3, [⟨4, 5⟩], 1, .at 0, false⟩, ⟨⟨2⟩, 2, 3, [], 0, .committing, true⟩)

private def schedWaitingPair : Sched.Waiting Nat × Sched.Waiting Nat :=
  (⟨1, some ⟨2⟩, 3, false⟩, ⟨2, none, 0, true⟩)

private def schedStatePair : Sched.State Nat Nat × Sched.State Nat Nat :=
  (⟨[⟨1, 10⟩], [⟨⟨0⟩, 2, 20, [], 0, .at 0, false⟩], [⟨3, some ⟨1⟩, 1, false⟩], [(⟨2⟩, 4)], [.visible], 5⟩,
   ⟨[], [], [], [], [.background], 6⟩)

private def schedSteppedPair : Sched.Stepped Nat Nat × Sched.Stepped Nat Nat :=
  let (st1, st2) := schedStatePair
  (⟨st1, #[.cancel ⟨0⟩]⟩, ⟨st2, #[.fired ⟨2⟩ 4]⟩)

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | ["chatlist", "stepped"] =>
    let (a, b) := chatListSteppedPair
    let eq := checkEq1 (F := ChatList.Stepped) @ChatList.instDecidableEqStepped @ChatList.instDecidableEqStepped.decEq a b
    let rp := repr1 (F := ChatList.Stepped) @ChatList.instReprStepped @ChatList.instReprStepped.repr a 0
    let df := checkInhabited (F := ChatList.Stepped) @ChatList.instInhabitedStepped @ChatList.instInhabitedStepped.default
      @ChatList.instReprStepped
    some s!"{eq}|{rp}|{df}"
  | ["readstate", "stepped"] =>
    let (a, b) := readStateSteppedPair
    let eq := checkEq1 (F := ReadState.Stepped) @ReadState.instDecidableEqStepped @ReadState.instDecidableEqStepped.decEq a b
    let rp := repr1 (F := ReadState.Stepped) @ReadState.instReprStepped @ReadState.instReprStepped.repr a 0
    let df := checkInhabited (F := ReadState.Stepped) @ReadState.instInhabitedStepped @ReadState.instInhabitedStepped.default
      @ReadState.instReprStepped
    some s!"{eq}|{rp}|{df}"
  | ["refs", "stepped"] =>
    let (a, b) := refsSteppedPair
    let eq := checkEq1 (F := Refs.Stepped) @Refs.instDecidableEqStepped @Refs.instDecidableEqStepped.decEq a b
    let rp := repr1 (F := Refs.Stepped) @Refs.instReprStepped @Refs.instReprStepped.repr a 0
    let df := checkInhabited (F := Refs.Stepped) @Refs.instInhabitedStepped @Refs.instInhabitedStepped.default
      @Refs.instReprStepped
    some s!"{eq}|{rp}|{df}"
  | ["topiclist", "stage"] =>
    let (a, b) := topicStagePair
    let eq := checkEq1 (F := TopicList.Stage) @TopicList.instDecidableEqStage @TopicList.instDecidableEqStage.decEq a b
    let rp := repr1 (F := TopicList.Stage) @TopicList.instReprStage @TopicList.instReprStage.repr a 0
    let df := checkInhabited (F := TopicList.Stage) @TopicList.instInhabitedStage @TopicList.instInhabitedStage.default
      @TopicList.instReprStage
    some s!"{eq}|{rp}|{df}"
  | ["topiclist", "fill"] =>
    let (a, b) := topicFillPair
    let eq := checkEq1 (F := TopicList.Fill) @TopicList.instDecidableEqFill @TopicList.instDecidableEqFill.decEq a b
    let rp := repr1 (F := TopicList.Fill) @TopicList.instReprFill @TopicList.instReprFill.repr a 0
    let df := checkInhabited (F := TopicList.Fill) @TopicList.instInhabitedFill @TopicList.instInhabitedFill.default
      @TopicList.instReprFill
    some s!"{eq}|{rp}|{df}"
  | ["topiclist", "state"] =>
    let (a, b) := topicStatePair
    let eq := checkEq1 (F := TopicList.State) @TopicList.instDecidableEqState @TopicList.instDecidableEqState.decEq a b
    let rp := repr1 (F := TopicList.State) @TopicList.instReprState @TopicList.instReprState.repr a 0
    let df := checkInhabited (F := TopicList.State) @TopicList.instInhabitedState @TopicList.instInhabitedState.default
      @TopicList.instReprState
    let tok := (use1 (@TopicList.State.token Nat) a).n
    some s!"{eq}|{rp}|{df}|tok={tok}"
  | ["topiclist", "stepped"] =>
    let (a, b) := topicSteppedPair
    let eq := checkEq1 (F := TopicList.Stepped) @TopicList.instDecidableEqStepped @TopicList.instDecidableEqStepped.decEq a b
    let rp := repr1 (F := TopicList.Stepped) @TopicList.instReprStepped @TopicList.instReprStepped.repr a 0
    let df := checkInhabited (F := TopicList.Stepped) @TopicList.instInhabitedStepped @TopicList.instInhabitedStepped.default
      @TopicList.instReprStepped
    some s!"{eq}|{rp}|{df}"
  | ["history", "stage"] =>
    let (a, b) := historyStagePair
    let eq := checkEq1 (F := History.Stage) @History.instDecidableEqStage @History.instDecidableEqStage.decEq a b
    let rp := repr1 (F := History.Stage) @History.instReprStage @History.instReprStage.repr a 0
    let df := checkInhabited (F := History.Stage) @History.instInhabitedStage @History.instInhabitedStage.default
      @History.instReprStage
    some s!"{eq}|{rp}|{df}"
  | ["history", "fill"] =>
    let (a, b) := historyFillPair
    let eq := checkEq1 (F := History.Fill) @History.instDecidableEqFill @History.instDecidableEqFill.decEq a b
    let rp := repr1 (F := History.Fill) @History.instReprFill @History.instReprFill.repr a 0
    let df := checkInhabited (F := History.Fill) @History.instInhabitedFill @History.instInhabitedFill.default
      @History.instReprFill
    some s!"{eq}|{rp}|{df}"
  | ["history", "state"] =>
    let (a, b) := historyStatePair
    let eq := checkEq1 (F := History.State) @History.instDecidableEqState @History.instDecidableEqState.decEq a b
    let rp := repr1 (F := History.State) @History.instReprState @History.instReprState.repr a 0
    let df := checkInhabited (F := History.State) @History.instInhabitedState @History.instInhabitedState.default
      @History.instReprState
    let tok := (use1 (@History.State.token Nat) a).n
    some s!"{eq}|{rp}|{df}|tok={tok}"
  | ["history", "stepped"] =>
    let (a, b) := historySteppedPair
    let eq := checkEq1 (F := History.Stepped) @History.instDecidableEqStepped @History.instDecidableEqStepped.decEq a b
    let rp := repr1 (F := History.Stepped) @History.instReprStepped @History.instReprStepped.repr a 0
    let df := checkInhabited (F := History.Stepped) @History.instInhabitedStepped @History.instInhabitedStepped.default
      @History.instReprStepped
    some s!"{eq}|{rp}|{df}"
  | ["history", "host"] =>
    let hp : History.HostPlan Nat := inhabitedP (F := History.HostPlan) @History.instInhabitedHostPlan
    let he : History.HostEffect Nat := inhabitedP (F := History.HostEffect) @History.instInhabitedHostEffect
    let heTag := match he with
      | .cancel t => s!"cancel({t.n})"
      | _ => "other"
    some s!"plan({hp.entry.key.peer},{hp.closed.lo},{hp.closed.hi},{hp.gone.length})|{heTag}"
  | ["sched", "queued"] =>
    let (a, b) := schedQueuedPair
    let eq := checkEq2 (F := Sched.Queued) @Sched.instDecidableEqQueued @Sched.instDecidableEqQueued.decEq a b
    let rp := repr2 (F := Sched.Queued) @Sched.instReprQueued @Sched.instReprQueued.repr a 0
    some s!"{eq}|{rp}"
  | ["sched", "outcome"] =>
    let (a, b) := schedOutcomePair
    let eq := checkEq1 (F := Sched.Outcome) @Sched.instDecidableEqOutcome @Sched.instDecidableEqOutcome.decEq a b
    let rp := repr1 (F := Sched.Outcome) @Sched.instReprOutcome @Sched.instReprOutcome.repr a 0
    let df := checkInhabited (F := Sched.Outcome) @Sched.instInhabitedOutcome @Sched.instInhabitedOutcome.default
      @Sched.instReprOutcome
    some s!"{eq}|{rp}|{df}"
  | ["sched", "input"] =>
    let (a, b) := schedInputPair
    let eq := checkEq2 (F := Sched.Input) @Sched.instDecidableEqInput @Sched.instDecidableEqInput.decEq a b
    let rp := repr2 (F := Sched.Input) @Sched.instReprInput @Sched.instReprInput.repr a 0
    some s!"{eq}|{rp}"
  | ["sched", "effect"] =>
    let (a, b) := schedEffectPair
    let eq := checkEq2 (F := Sched.Effect) @Sched.instDecidableEqEffect @Sched.instDecidableEqEffect.decEq a b
    let rp := repr2 (F := Sched.Effect) @Sched.instReprEffect @Sched.instReprEffect.repr a 0
    some s!"{eq}|{rp}"
  | ["sched", "running"] =>
    let (a, b) := schedRunningPair
    let eq := checkEq2 (F := Sched.Running) @Sched.instDecidableEqRunning @Sched.instDecidableEqRunning.decEq a b
    let rp := repr2 (F := Sched.Running) @Sched.instReprRunning @Sched.instReprRunning.repr a 0
    some s!"{eq}|{rp}"
  | ["sched", "waiting"] =>
    let (a, b) := schedWaitingPair
    let eq := checkEq1 (F := Sched.Waiting) @Sched.instDecidableEqWaiting @Sched.instDecidableEqWaiting.decEq a b
    let rp := repr1 (F := Sched.Waiting) @Sched.instReprWaiting @Sched.instReprWaiting.repr a 0
    some s!"{eq}|{rp}"
  | ["sched", "state"] =>
    let (a, b) := schedStatePair
    let eq := checkEq2 (F := Sched.State) @Sched.instDecidableEqState @Sched.instDecidableEqState.decEq a b
    let rp := repr2 (F := Sched.State) @Sched.instReprState @Sched.instReprState.repr a 0
    let tok := (use1 (@Sched.State.token Nat Nat) a).n
    some s!"{eq}|{rp}|tok={tok}"
  | ["sched", "stepped"] =>
    let (a, b) := schedSteppedPair
    let eq := checkEq2 (F := Sched.Stepped) @Sched.instDecidableEqStepped @Sched.instDecidableEqStepped.decEq a b
    let rp := repr2 (F := Sched.Stepped) @Sched.instReprStepped @Sched.instReprStepped.repr a 0
    some s!"{eq}|{rp}"
  | _ => none

end ClassFStepInstances

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := ClassFStepInstances.observe arg | throw (IO.userError arg)
    IO.println result
