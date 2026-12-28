import SyncCore.Sequence
import SyncCore.Core
import SyncCore.Account.Host
import SyncCore.Channels.Host
import SyncCore.ChatList.Step
import SyncCore.Counters.Step
import SyncCore.History.Step
import SyncCore.Outbox.Step
import SyncCore.ReadState.Step
import SyncCore.Refs.Step
import SyncCore.Sched.Step
import SyncCore.TopicList.Step
import SyncCore.One.Host
import SyncCore.Priority.Host

open SyncCore

set_option compiler.small 0

attribute [local instance_reducible]
  SyncCore.instDecidableEqSpan.decEq
  SyncCore.Account.instDecidableEqSequenced.decEq
  SyncCore.Account.instReprSequenced.repr
  SyncCore.Account.instInhabitedSequenced.default
  SyncCore.Account.instDecidableEqAfterCommit.decEq
  SyncCore.Account.instReprAfterCommit.repr
  SyncCore.Account.instInhabitedAfterCommit.default
  SyncCore.Account.instDecidableEqChannelResets.decEq
  SyncCore.Account.instReprChannelResets.repr
  SyncCore.Account.instInhabitedChannelResets.default
  SyncCore.Account.instDecidableEqEntry.decEq
  SyncCore.Account.instInhabitedEntry.default
  SyncCore.Account.instDecidableEqOp.decEq
  SyncCore.Account.instReprOp.repr
  SyncCore.Account.instInhabitedOp.default
  SyncCore.Account.instDecidableEqRunning.decEq
  SyncCore.Account.instReprRunning.repr
  SyncCore.Account.instInhabitedRunning.default
  SyncCore.Account.instDecidableEqState.decEq
  SyncCore.Account.instInhabitedState.default
  SyncCore.Account.instDecidableEqStepped.decEq
  SyncCore.Account.instInhabitedStepped.default
  SyncCore.Channels.instDecidableEqChannel.decEq
  SyncCore.Channels.instInhabitedChannel.default
  SyncCore.Channels.instDecidableEqSequenced.decEq
  SyncCore.Channels.instInhabitedSequenced.default
  SyncCore.Channels.instDecidableEqState.decEq
  SyncCore.Channels.instInhabitedState.default
  SyncCore.Channels.instDecidableEqStepped.decEq
  SyncCore.Channels.instInhabitedStepped.default
  SyncCore.ChatList.instDecidableEqStepped.decEq
  SyncCore.Counters.instDecidableEqStepped.decEq
  SyncCore.Counters.instInhabitedStepped.default
  SyncCore.History.instDecidableEqFill.decEq
  SyncCore.History.instDecidableEqStage.decEq
  SyncCore.History.instReprStage.repr
  SyncCore.History.instDecidableEqState.decEq
  SyncCore.History.instDecidableEqStepped.decEq
  SyncCore.Outbox.instDecidableEqStepped.decEq
  SyncCore.Outbox.instInhabitedStepped.default
  SyncCore.ReadState.instDecidableEqStepped.decEq
  SyncCore.Refs.instDecidableEqStepped.decEq
  SyncCore.Sched.instDecidableEqEffect.decEq
  SyncCore.Sched.instReprEffect.repr
  SyncCore.Sched.instDecidableEqInput.decEq
  SyncCore.Sched.instReprInput.repr
  SyncCore.Sched.instDecidableEqOutcome.decEq
  SyncCore.Sched.instReprOutcome.repr
  SyncCore.Sched.instDecidableEqQueued.decEq
  SyncCore.Sched.instDecidableEqRunning.decEq
  SyncCore.Sched.instDecidableEqState.decEq
  SyncCore.Sched.instDecidableEqStepped.decEq
  SyncCore.Sched.instDecidableEqWaiting.decEq
  SyncCore.TopicList.instDecidableEqFill.decEq
  SyncCore.TopicList.instDecidableEqStage.decEq
  SyncCore.TopicList.instReprStage.repr
  SyncCore.TopicList.instInhabitedStage.default
  SyncCore.TopicList.instDecidableEqState.decEq
  SyncCore.TopicList.instDecidableEqStepped.decEq
  SyncCore.Channels.Effect.token?
  SyncCore.One.inputDomain
  SyncCore.UpdateGroup.isReset
  SyncCore.UpdateKind.isWebPage

@[noinline, nospecialize]
private def use1 {α β : Type} (f : α → β) (a : α) : β := f a

@[noinline, nospecialize]
private def use2 {α β γ : Type} (f : α → β → γ) (a : α) (b : β) : γ := f a b

@[noinline, nospecialize]
private def use3 {α β γ δ : Type} (f : α → β → γ → δ) (a : α) (b : β) (c : γ) : δ := f a b c

@[noinline, nospecialize]
private def useDec2 {α : Type} (f : (a b : α) → Decidable (a = b)) (a b : α) : Bool :=
  @decide _ (f a b)

@[noinline, nospecialize]
private def useDec3 {α : Type} (f : DecidableEq Nat → (a b : α) → Decidable (a = b))
    (i : DecidableEq Nat) (a b : α) : Bool :=
  @decide _ (f i a b)

@[noinline, nospecialize]
private def useDec4 {α : Type} (f : DecidableEq Nat → DecidableEq Nat → (a b : α) → Decidable (a = b))
    (iK iW : DecidableEq Nat) (a b : α) : Bool :=
  @decide _ (f iK iW a b)

@[noinline, nospecialize]
private def useDecPoly {F : Type → Type} (f : {H : Type} → [DecidableEq H] → (a b : F H) → Decidable (a = b))
    (a b : F Nat) : Bool :=
  @decide _ (@f Nat _ a b)

@[noinline, nospecialize]
private def useRepr3 {α : Type} (f : Repr Nat → α → Nat → Std.Format)
    (i : Repr Nat) (a : α) (p : Nat) : String :=
  String.intercalate " " (((f i a p).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def useRepr4 {α : Type} (f : Repr Nat → Repr Nat → α → Nat → Std.Format)
    (iK iW : Repr Nat) (a : α) (p : Nat) : String :=
  String.intercalate " " (((f iK iW a p).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def useReprPoly {F : Type → Type} (r : {H : Type} → [Repr H] → Repr (F H)) (a : F Nat) : String :=
  String.intercalate " " ((((@r Nat _).reprPrec a 0).pretty 1000000).replace "\n" " " |>.splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def usePoly {F : Type → Type} (d : {H : Type} → F H) : F Nat :=
  @d Nat

@[noinline, nospecialize]
private def useInhPoly {F : Type → Type} (i : {H : Type} → Inhabited (F H)) : F Nat :=
  (@i Nat).default

@[noinline, nospecialize]
private def useTokPoly {F : Type → Type} (f : {H : Type} → F H → Token) (x : F Nat) : Token :=
  @f Nat x

private def cleanFmt (f : Std.Format) : String :=
  String.intercalate " " (((f.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def pairBool (a b : Bool) : String := s!"{a},{b}"

private def histEntry (n : Nat) : History.Entry :=
  ⟨⟨n, none, 0⟩, .range (n + 1) (n + 10), 10, {}⟩

private def topicHole (n : Nat) : TopicList.Hole :=
  ⟨n, some ⟨n + 1, n + 2, n + 3⟩⟩

@[instance_reducible]
private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["account", "Sequenced", raw] =>
    let n ← raw.toNat?
    let a : Account.Sequenced Nat := ⟨#[], #[n], some n, ⟨n, n + 1, n + 2, n + 3⟩, true, false, false⟩
    let b : Account.Sequenced Nat := { a with hadReset := true }
    let fe := fun inst x y => @Account.instDecidableEqSequenced.decEq Nat inst x y
    let e1 := pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)
    let e2 := pairBool (useDecPoly (F := Account.Sequenced) @Account.instDecidableEqSequenced a a)
      (useDecPoly (F := Account.Sequenced) @Account.instDecidableEqSequenced.decEq a b)
    let r := useReprPoly (F := Account.Sequenced) @Account.instReprSequenced a
    let d1 := usePoly (F := Account.Sequenced) @Account.instInhabitedSequenced.default
    let d2 := useInhPoly (F := Account.Sequenced) @Account.instInhabitedSequenced
    return s!"{e1} | {e2} | {r} | {d1 == d2}"
  | ["account", "AfterCommit", raw] =>
    let n ← raw.toNat?
    let a : Account.AfterCommit Nat := .difference false #[n] ⟨n, n + 1, n + 2, n + 3⟩
    let b : Account.AfterCommit Nat := .prebuilt
    let fe := fun inst x y => @Account.instDecidableEqAfterCommit.decEq Nat inst x y
    let fr := fun inst x p => @Account.instReprAfterCommit.repr Nat inst x p
    let e1 := pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)
    let e2 := useDecPoly (F := Account.AfterCommit) @Account.instDecidableEqAfterCommit.decEq a b
    let d1 := usePoly (F := Account.AfterCommit) @Account.instInhabitedAfterCommit.default
    let d2 := useInhPoly (F := Account.AfterCommit) @Account.instInhabitedAfterCommit
    return s!"{e1} | {e2} | {useRepr3 fr inferInstance a 0} | {d1 == d2}"
  | ["account", "ChannelResets", raw] =>
    let n ← raw.toNat?
    let a : Account.ChannelResets Nat := .endedEarly (some n)
    let b : Account.ChannelResets Nat := .none
    let fe := fun inst x y => @Account.instDecidableEqChannelResets.decEq Nat inst x y
    let fr := fun inst x p => @Account.instReprChannelResets.repr Nat inst x p
    let e1 := pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)
    let e2 := useDecPoly (F := Account.ChannelResets) @Account.instDecidableEqChannelResets.decEq a b
    let d1 := usePoly (F := Account.ChannelResets) @Account.instInhabitedChannelResets.default
    let d2 := useInhPoly (F := Account.ChannelResets) @Account.instInhabitedChannelResets
    return s!"{e1} | {e2} | {useRepr3 fr inferInstance a 0} | {d1 == d2}"
  | ["account", "Op", raw] =>
    let n ← raw.toNat?
    let a : Account.Op Nat := .fetchDifference #[n]
    let b : Account.Op Nat := .gapWait
    let fe := fun inst x y => @Account.instDecidableEqOp.decEq Nat inst x y
    let fr := fun inst x p => @Account.instReprOp.repr Nat inst x p
    let e1 := pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)
    let e2 := useDecPoly (F := Account.Op) @Account.instDecidableEqOp.decEq a b
    let d1 := usePoly (F := Account.Op) @Account.instInhabitedOp.default
    let d2 := useInhPoly (F := Account.Op) @Account.instInhabitedOp
    return s!"{e1} | {e2} | {useRepr3 fr inferInstance a 0} | {d1 == d2}"
  | ["account", "Running", raw] =>
    let n ← raw.toNat?
    let a : Account.Running Nat := .readInputs ⟨n⟩
    let b : Account.Running Nat := .timer ⟨n + 1⟩
    let fe := fun inst x y => @Account.instDecidableEqRunning.decEq Nat inst x y
    let fr := fun inst x p => @Account.instReprRunning.repr Nat inst x p
    let e1 := pairBool (useDec3 fe inferInstance a a) (useDec3 fe inferInstance a b)
    let e2 := useDecPoly (F := Account.Running) @Account.instDecidableEqRunning.decEq a b
    let d1 := usePoly (F := Account.Running) @Account.instInhabitedRunning.default
    let d2 := useInhPoly (F := Account.Running) @Account.instInhabitedRunning
    let tk := (useTokPoly (F := Account.Running) @Account.Running.token a).n
    return s!"{e1} | {e2} | {useRepr3 fr inferInstance a 0} | {d1 == d2} | {tk}"
  | ["account", "EntryStateStepped", raw] =>
    let n ← raw.toNat?
    let enA : Account.Entry Nat := ⟨.custom n, some (.timer ⟨n⟩)⟩
    let enB : Account.Entry Nat := ⟨.gapWait, none⟩
    let stA : Account.State Nat := Account.initial {}
    let stB : Account.State Nat := { stA with nextToken := n }
    let spA : Account.Stepped Nat := ⟨stA, #[.probe ⟨n⟩]⟩
    let spB : Account.Stepped Nat := ⟨stA, #[]⟩
    let feE := fun inst x y => @Account.instDecidableEqEntry.decEq Nat inst x y
    let feS := fun inst x y => @Account.instDecidableEqState.decEq Nat inst x y
    let feP := fun inst x y => @Account.instDecidableEqStepped.decEq Nat inst x y
    let rE := pairBool (useDec3 feE inferInstance enA enA) (useDecPoly (F := Account.Entry) @Account.instDecidableEqEntry.decEq enA enB)
    let rS := pairBool (useDec3 feS inferInstance stA stA) (useDecPoly (F := Account.State) @Account.instDecidableEqState.decEq stA stB)
    let rP := pairBool (useDec3 feP inferInstance spA spA) (useDecPoly (F := Account.Stepped) @Account.instDecidableEqStepped.decEq spA spB)
    let dE := usePoly (F := Account.Entry) @Account.instInhabitedEntry.default == useInhPoly (F := Account.Entry) @Account.instInhabitedEntry
    let dS := usePoly (F := Account.State) @Account.instInhabitedState.default == useInhPoly (F := Account.State) @Account.instInhabitedState
    let dP := usePoly (F := Account.Stepped) @Account.instInhabitedStepped.default == useInhPoly (F := Account.Stepped) @Account.instInhabitedStepped
    return s!"{rE} | {rS} | {rP} | {dE},{dS},{dP}"
  | ["channels", "StepAll", raw] =>
    let n ← raw.toNat?
    let chA : Channels.Channel Nat := { stored := some ⟨n, none⟩ }
    let chB : Channels.Channel Nat := {}
    let sqA : Channels.Sequenced Nat := ⟨n, false, #[]⟩
    let sqB : Channels.Sequenced Nat := { sqA with afterHole := true }
    let stA : Channels.State Nat := Channels.initial {}
    let stB : Channels.State Nat := { stA with nextToken := n }
    let spA : Channels.Stepped Nat := ⟨stA, #[.resetsSettled]⟩
    let spB : Channels.Stepped Nat := ⟨stA, #[]⟩
    let feC := fun inst x y => @Channels.instDecidableEqChannel.decEq Nat inst x y
    let feQ := fun inst x y => @Channels.instDecidableEqSequenced.decEq Nat inst x y
    let feS := fun inst x y => @Channels.instDecidableEqState.decEq Nat inst x y
    let feP := fun inst x y => @Channels.instDecidableEqStepped.decEq Nat inst x y
    let rC := pairBool (useDec3 feC inferInstance chA chA) (useDecPoly (F := Channels.Channel) @Channels.instDecidableEqChannel.decEq chA chB)
    let rQ := pairBool (useDec3 feQ inferInstance sqA sqA) (useDecPoly (F := Channels.Sequenced) @Channels.instDecidableEqSequenced.decEq sqA sqB)
    let rS := pairBool (useDec3 feS inferInstance stA stA) (useDecPoly (F := Channels.State) @Channels.instDecidableEqState.decEq stA stB)
    let rP := pairBool (useDec3 feP inferInstance spA spA) (useDecPoly (F := Channels.Stepped) @Channels.instDecidableEqStepped.decEq spA spB)
    let dC := usePoly (F := Channels.Channel) @Channels.instInhabitedChannel.default == useInhPoly (F := Channels.Channel) @Channels.instInhabitedChannel
    let dQ := usePoly (F := Channels.Sequenced) @Channels.instInhabitedSequenced.default == useInhPoly (F := Channels.Sequenced) @Channels.instInhabitedSequenced
    let dS := usePoly (F := Channels.State) @Channels.instInhabitedState.default == useInhPoly (F := Channels.State) @Channels.instInhabitedState
    let dP := usePoly (F := Channels.Stepped) @Channels.instInhabitedStepped.default == useInhPoly (F := Channels.Stepped) @Channels.instInhabitedStepped
    let rTok := (use1 @Channels.Running.token (.read ⟨n⟩ false)).n
    return s!"{rC} | {rQ} | {rS} | {rP} | {dC},{dQ},{dS},{dP} | {rTok}"
  | ["stepped", "Small", raw] =>
    let n ← raw.toNat?
    let clA : ChatList.Stepped Nat := ⟨ChatList.initial, #[.cancel ⟨n⟩]⟩
    let clB : ChatList.Stepped Nat := ⟨ChatList.initial, #[]⟩
    let cnA : Counters.Stepped Nat := ⟨Counters.initial, #[.cancel ⟨n⟩]⟩
    let cnB : Counters.Stepped Nat := ⟨Counters.initial, #[]⟩
    let obA : Outbox.Stepped Nat := ⟨Outbox.initial, #[.cancel ⟨n⟩]⟩
    let obB : Outbox.Stepped Nat := ⟨Outbox.initial, #[]⟩
    let rsA : ReadState.Stepped Nat := ⟨ReadState.initial, #[.cancel ⟨n⟩]⟩
    let rsB : ReadState.Stepped Nat := ⟨ReadState.initial, #[]⟩
    let rfA : Refs.Stepped Nat := ⟨Refs.initial, #[.cancel ⟨n⟩]⟩
    let rfB : Refs.Stepped Nat := ⟨Refs.initial, #[]⟩
    let feCL := fun inst x y => @ChatList.instDecidableEqStepped.decEq Nat inst x y
    let feCN := fun inst x y => @Counters.instDecidableEqStepped.decEq Nat inst x y
    let feOB := fun inst x y => @Outbox.instDecidableEqStepped.decEq Nat inst x y
    let feRS := fun inst x y => @ReadState.instDecidableEqStepped.decEq Nat inst x y
    let feRF := fun inst x y => @Refs.instDecidableEqStepped.decEq Nat inst x y
    let rCL := pairBool (useDec3 feCL inferInstance clA clA) (useDec3 feCL inferInstance clA clB)
    let rCN := pairBool (useDec3 feCN inferInstance cnA cnA) (useDecPoly (F := Counters.Stepped) @Counters.instDecidableEqStepped.decEq cnA cnB)
    let rOB := pairBool (useDec3 feOB inferInstance obA obA) (useDecPoly (F := Outbox.Stepped) @Outbox.instDecidableEqStepped.decEq obA obB)
    let rRS := pairBool (useDec3 feRS inferInstance rsA rsA) (useDec3 feRS inferInstance rsA rsB)
    let rRF := pairBool (useDec3 feRF inferInstance rfA rfA) (useDec3 feRF inferInstance rfA rfB)
    let dCN := usePoly (F := Counters.Stepped) @Counters.instInhabitedStepped.default == useInhPoly (F := Counters.Stepped) @Counters.instInhabitedStepped
    let dOB := usePoly (F := Outbox.Stepped) @Outbox.instInhabitedStepped.default == useInhPoly (F := Outbox.Stepped) @Outbox.instInhabitedStepped
    return s!"{rCL} | {rCN} | {rOB} | {rRS} | {rRF} | {dCN},{dOB}"
  | ["history", "StepAll", raw] =>
    let n ← raw.toNat?
    let sgA : History.Stage Nat := .reading (some n) (n, n + 5) 1
    let sgB : History.Stage Nat := .committing
    let flA : History.Fill Nat := ⟨⟨n⟩, .thread, histEntry n, sgA⟩
    let flB : History.Fill Nat := { flA with stage := .committing }
    let stA : History.State Nat := History.initial
    let stB : History.State Nat := { stA with nextToken := n }
    let spA : History.Stepped Nat := ⟨stA, #[.cancel ⟨n⟩]⟩
    let spB : History.Stepped Nat := ⟨stA, #[]⟩
    let feSg := fun inst x y => @History.instDecidableEqStage.decEq Nat inst x y
    let frSg := fun inst x p => @History.instReprStage.repr Nat inst x p
    let feFl := fun inst x y => @History.instDecidableEqFill.decEq Nat inst x y
    let feSt := fun inst x y => @History.instDecidableEqState.decEq Nat inst x y
    let feSp := fun inst x y => @History.instDecidableEqStepped.decEq Nat inst x y
    return s!"{pairBool (useDec3 feSg inferInstance sgA sgA) (useDec3 feSg inferInstance sgA sgB)} | {useRepr3 frSg inferInstance sgA 0} | {pairBool (useDec3 feFl inferInstance flA flA) (useDec3 feFl inferInstance flA flB)} | {pairBool (useDec3 feSt inferInstance stA stA) (useDec3 feSt inferInstance stA stB)} | {pairBool (useDec3 feSp inferInstance spA spA) (useDec3 feSp inferInstance spA spB)}"
  | ["topicList", "StepAll", raw] =>
    let n ← raw.toNat?
    let sgA : TopicList.Stage Nat := .confirming n
    let sgB : TopicList.Stage Nat := .request
    let flA : TopicList.Fill Nat := ⟨⟨n⟩, topicHole n, 0, sgA⟩
    let flB : TopicList.Fill Nat := { flA with stage := .committing }
    let stA : TopicList.State Nat := TopicList.initial
    let stB : TopicList.State Nat := { stA with nextToken := n }
    let spA : TopicList.Stepped Nat := ⟨stA, #[.cancel ⟨n⟩]⟩
    let spB : TopicList.Stepped Nat := ⟨stA, #[]⟩
    let feSg := fun inst x y => @TopicList.instDecidableEqStage.decEq Nat inst x y
    let frSg := fun inst x p => @TopicList.instReprStage.repr Nat inst x p
    let feFl := fun inst x y => @TopicList.instDecidableEqFill.decEq Nat inst x y
    let feSt := fun inst x y => @TopicList.instDecidableEqState.decEq Nat inst x y
    let feSp := fun inst x y => @TopicList.instDecidableEqStepped.decEq Nat inst x y
    let dSg := usePoly (F := TopicList.Stage) @TopicList.instInhabitedStage.default
    return s!"{pairBool (useDec3 feSg inferInstance sgA sgA) (useDec3 feSg inferInstance sgA sgB)} | {useRepr3 frSg inferInstance sgA 0} | {cleanFmt (repr dSg)} | {pairBool (useDec3 feFl inferInstance flA flA) (useDec3 feFl inferInstance flA flB)} | {pairBool (useDec3 feSt inferInstance stA stA) (useDec3 feSt inferInstance stA stB)} | {pairBool (useDec3 feSp inferInstance spA spA) (useDec3 feSp inferInstance spA spB)}"
  | ["sched", "StepAll", raw] =>
    let n ← raw.toNat?
    let qA : Sched.Queued Nat Nat := ⟨n, n + 1⟩
    let qB : Sched.Queued Nat Nat := ⟨n, n + 2⟩
    let oA : Sched.Outcome Nat := .again (some n) true
    let oB : Sched.Outcome Nat := .done
    let iA : Sched.Input Nat Nat := .want n (n + 1)
    let iB : Sched.Input Nat Nat := .unwant n
    let eA : Sched.Effect Nat Nat := .send ⟨n⟩ n (n + 1) [qA]
    let eB : Sched.Effect Nat Nat := .cancel ⟨n⟩
    let rA : Sched.Running Nat Nat := ⟨⟨n⟩, n, n + 1, [], 0, .at 0, false⟩
    let rB : Sched.Running Nat Nat := { rA with expired := true }
    let wA : Sched.Waiting Nat := ⟨n, some ⟨n⟩, 1, false⟩
    let wB : Sched.Waiting Nat := ⟨n, none, 0, true⟩
    let sA : Sched.State Nat Nat := Sched.initial
    let sB : Sched.State Nat Nat := { sA with nextToken := n }
    let pA : Sched.Stepped Nat Nat := ⟨sA, #[eB]⟩
    let pB : Sched.Stepped Nat Nat := ⟨sA, #[]⟩
    let feQ := fun iK iW x y => @Sched.instDecidableEqQueued.decEq Nat Nat iK iW x y
    let feO := fun iW x y => @Sched.instDecidableEqOutcome.decEq Nat iW x y
    let frO := fun iW x p => @Sched.instReprOutcome.repr Nat iW x p
    let feI := fun iK iW x y => @Sched.instDecidableEqInput.decEq Nat Nat iK iW x y
    let frI := fun iK iW x p => @Sched.instReprInput.repr Nat Nat iK iW x p
    let feE := fun iK iW x y => @Sched.instDecidableEqEffect.decEq Nat Nat iK iW x y
    let frE := fun iK iW x p => @Sched.instReprEffect.repr Nat Nat iK iW x p
    let feR := fun iK iW x y => @Sched.instDecidableEqRunning.decEq Nat Nat iK iW x y
    let feW := fun iK x y => @Sched.instDecidableEqWaiting.decEq Nat iK x y
    let feS := fun iK iW x y => @Sched.instDecidableEqState.decEq Nat Nat iK iW x y
    let feP := fun iK iW x y => @Sched.instDecidableEqStepped.decEq Nat Nat iK iW x y
    return s!"{pairBool (useDec4 feQ inferInstance inferInstance qA qA) (useDec4 feQ inferInstance inferInstance qA qB)} | {pairBool (useDec3 feO inferInstance oA oA) (useDec3 feO inferInstance oA oB)} | {useRepr3 frO inferInstance oA 0} | {pairBool (useDec4 feI inferInstance inferInstance iA iA) (useDec4 feI inferInstance inferInstance iA iB)} | {useRepr4 frI inferInstance inferInstance iA 0} | {pairBool (useDec4 feE inferInstance inferInstance eA eA) (useDec4 feE inferInstance inferInstance eA eB)} | {useRepr4 frE inferInstance inferInstance eA 0} | {pairBool (useDec4 feR inferInstance inferInstance rA rA) (useDec4 feR inferInstance inferInstance rA rB)} | {pairBool (useDec3 feW inferInstance wA wA) (useDec3 feW inferInstance wA wB)} | {pairBool (useDec4 feS inferInstance inferInstance sA sA) (useDec4 feS inferInstance inferInstance sA sB)} | {pairBool (useDec4 feP inferInstance inferInstance pA pA) (useDec4 feP inferInstance inferInstance pA pB)}"
  | ["misc", "PublicBoxed", raw] =>
    let n ← raw.toNat?
    let spEq := pairBool (useDec2 @SyncCore.instDecidableEqSpan.decEq ⟨n, 1⟩ ⟨n, 1⟩)
      (useDec2 @SyncCore.instDecidableEqSpan.decEq ⟨n, 1⟩ ⟨n, 2⟩)
    let cls := use3 @SyncCore.classify n false ⟨n + 1, 1⟩
    let clsStr := match cls with | .alreadyApplied => "already" | .apply => "apply" | .gap => "gap"
    let aInit := (use1 @Account.Host.initial {}).nextToken
    let cInit := use1 @Channels.Host.channelInitial {}
    let cPend := use1 @Channels.Host.channelContextPending cInit
    let hTag := (Account.Input.prebuiltAdded (use1 @Handle.null ())).ctorIdx
    let oInit := One.initial ⟨.mainApp, 2000, 100, 10000, 1000⟩
    let oHead := (use1 @One.Host.oneHead oInit).isSome
    let pHeld := use2 @Priority.Host.outboxEntryHeld .peerStories true
    let putAll := (use2 @Counters.State.putBackAll Counters.initial [.confirm ⟨n, none, .mention⟩]).wanted.length
    let chTok := (use1 (fun e => @Channels.Effect.token? Nat e) (.readState ⟨n⟩ ⟨n + 1⟩)).map (·.n)
    let dom := (use1 (fun i => @One.inputDomain Nat i) (.account .launched)).ctorIdx
    let isRst := use1 (fun g => @UpdateGroup.isReset Nat g) .reset
    let isWp := use1 (fun k => @UpdateKind.isWebPage Nat k) .webPage
    return s!"{spEq} | {clsStr} | {aInit},{cPend},{oHead},{pHeld},{putAll},{hTag} | {chTok},{dom},{isRst},{isWp}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
