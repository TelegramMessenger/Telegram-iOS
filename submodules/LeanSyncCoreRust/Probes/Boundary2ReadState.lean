import SyncCore.ReadState.Step

open SyncCore

attribute [local instance_reducible]
  SyncCore.ReadState.instDecidableEqKey.decEq
  SyncCore.ReadState.instReprKey.repr
  SyncCore.ReadState.instInhabitedKey.default
  SyncCore.ReadState.instDecidableEqRequest.decEq
  SyncCore.ReadState.instReprRequest.repr
  SyncCore.ReadState.instInhabitedRequest.default
  SyncCore.ReadState.instDecidableEqAnswer.decEq
  SyncCore.ReadState.instReprAnswer.repr
  SyncCore.ReadState.instInhabitedAnswer.default
  SyncCore.ReadState.instDecidableEqPlan.decEq
  SyncCore.ReadState.instReprPlan.repr
  SyncCore.ReadState.instInhabitedPlan.default
  SyncCore.ReadState.instReprCommitResult.repr
  SyncCore.ReadState.instInhabitedCommitResult.default
  SyncCore.ReadState.instDecidableEqInput.decEq
  SyncCore.ReadState.instReprInput.repr
  SyncCore.ReadState.instInhabitedInput.default
  SyncCore.ReadState.instDecidableEqEffect.decEq
  SyncCore.ReadState.instReprEffect.repr
  SyncCore.ReadState.instInhabitedEffect.default
  SyncCore.ReadState.instDecidableEqWant.decEq
  SyncCore.ReadState.instReprWant.repr
  SyncCore.ReadState.instInhabitedWant.default
  SyncCore.ReadState.instReprStage.repr
  SyncCore.ReadState.instInhabitedStage.default
  SyncCore.ReadState.instDecidableEqOp.decEq
  SyncCore.ReadState.instReprOp.repr
  SyncCore.ReadState.instInhabitedOp.default
  SyncCore.ReadState.instDecidableEqWaiting.decEq
  SyncCore.ReadState.instReprWaiting.repr
  SyncCore.ReadState.instInhabitedWaiting.default
  SyncCore.ReadState.instDecidableEqState.decEq
  SyncCore.ReadState.instReprState.repr
  SyncCore.ReadState.instInhabitedState.default
  SyncCore.ReadState.instDecidableEqStepped.decEq
  SyncCore.ReadState.instReprStepped.repr
  SyncCore.ReadState.instInhabitedStepped.default

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def table {α : Type} (same : (a b : α) → Decidable (a = b)) (xs ys : List α) : String :=
  String.intercalate "/" (xs.map fun x => String.intercalate "," (ys.zipIdx.filterMap fun (y, index) =>
    if @decide _ (same x y) then some (toString index) else none))

@[noinline, nospecialize]
private def tableAgain {α : Type} (same : (a b : α) → Decidable (a = b)) (xs ys : List α) : String :=
  String.intercalate "/" (xs.map fun x => String.intercalate "," (ys.zipIdx.filterMap fun (y, index) =>
    if @decide _ (same x y) then some (toString index) else none))

@[noinline, nospecialize]
private def shows {α : Type} (print : α → Nat → Std.Format) (xs : List α) : String :=
  String.intercalate " | " (xs.map fun x => clean (print x 0))

@[noinline, nospecialize]
private def showsAt {α : Type} (print : α → Nat → Std.Format) (level : Nat) (xs : List α) : String :=
  String.intercalate " | " (xs.map fun x => clean (print x level))

@[noinline, nospecialize]
private def agree (first : String) (rest : List String) : String :=
  if rest.all (· == first) then first else "differ " ++ String.intercalate " ~ " (first :: rest)

@[noinline, nospecialize]
private def numbers {α : Type} (index : α → Nat) (xs : List α) : String :=
  String.intercalate "," (xs.map fun x => toString (index x))

@[noinline, nospecialize]
private def dispatch {α : Type} {Args : Nat → Type} {tag : α → Nat}
    (elim : (i : Nat) → (v : α) → i = tag v → Args i → String)
    (i : Nat) (v : α) (h : tag v = i) (k : Args i) : String :=
  elim i v h.symm k

@[noinline, nospecialize]
private def tableP {F : Type → Type} (same : {H : Type} → [DecidableEq H] → (a b : F H) → Decidable (a = b))
    (xs ys : List (F Nat)) : String :=
  table (@same Nat _) xs ys

@[noinline, nospecialize]
private def tablePAgain {F : Type → Type} (same : {H : Type} → [DecidableEq H] → (a b : F H) → Decidable (a = b))
    (xs ys : List (F Nat)) : String :=
  tableAgain (@same Nat _) xs ys

@[noinline, nospecialize]
private def showsP {F : Type → Type} (print : {H : Type} → [Repr H] → F H → Nat → Std.Format)
    (xs : List (F Nat)) : String :=
  shows (@print Nat _) xs

@[noinline, nospecialize]
private def showsQ {F : Type → Type} (print : {H : Type} → [Repr H] → Repr (F H)) (xs : List (F Nat)) : String :=
  shows (@print Nat _).reprPrec xs

@[noinline, nospecialize]
private def showsAtP {F : Type → Type} (print : {H : Type} → [Repr H] → F H → Nat → Std.Format) (level : Nat)
    (xs : List (F Nat)) : String :=
  showsAt (@print Nat _) level xs

@[noinline, nospecialize]
private def numbersP {F : Type → Type} (index : {H : Type} → F H → Nat) (xs : List (F Nat)) : String :=
  numbers (@index Nat) xs

@[noinline, nospecialize]
private def inhabitedP {F : Type → Type} (instanceOf : {H : Type} → Inhabited (F H)) : F Nat :=
  (@instanceOf Nat).default

@[noinline, nospecialize]
private def defaultP {F : Type → Type} (value : {H : Type} → F H) : F Nat :=
  @value Nat

@[noinline, nospecialize]
private def inhabitedH {F : Type → Type} (instanceOf : {H : Type} → [Inhabited H] → Inhabited (F H)) : F Nat :=
  (@instanceOf Nat _).default

@[noinline, nospecialize]
private def defaultH {F : Type → Type} (value : {H : Type} → [Inhabited H] → F H) : F Nat :=
  @value Nat _

private def allReadStateKey (n : Nat) : List (SyncCore.ReadState.Key) :=
  [(SyncCore.ReadState.Key.mk n (some (n+1))),
   (SyncCore.ReadState.Key.mk (n+1) (some (n+1))),
   (SyncCore.ReadState.Key.mk n none),
   (SyncCore.ReadState.Key.mk n (some (n+2)))]

private def printedReadStateKey (n : Nat) : List (SyncCore.ReadState.Key) :=
  [(SyncCore.ReadState.Key.mk n (some (n+1))),
   (SyncCore.ReadState.Key.mk n none)]

private def allReadStateRequest (n : Nat) : List (SyncCore.ReadState.Request) :=
  [(SyncCore.ReadState.Request.push n),
   (SyncCore.ReadState.Request.push (n+1)),
   (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request)]

private def printedReadStateRequest (n : Nat) : List (SyncCore.ReadState.Request) :=
  [(SyncCore.ReadState.Request.push n),
   (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request)]

private def allReadStateAnswer (n : Nat) : List (SyncCore.ReadState.Answer Nat) :=
  [(@SyncCore.ReadState.Answer.pushed Nat (n+7)),
   (@SyncCore.ReadState.Answer.pushed Nat (n+8)),
   (@SyncCore.ReadState.Answer.state Nat n (n+8)),
   (@SyncCore.ReadState.Answer.state Nat (n+1) (n+8)),
   (@SyncCore.ReadState.Answer.state Nat n (n+9)),
   (@SyncCore.ReadState.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.ReadState.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.ReadState.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedReadStateAnswer (n : Nat) : List (SyncCore.ReadState.Answer Nat) :=
  [(@SyncCore.ReadState.Answer.pushed Nat (n+7)),
   (@SyncCore.ReadState.Answer.state Nat n (n+8)),
   (@SyncCore.ReadState.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allReadStatePlan (n : Nat) : List (SyncCore.ReadState.Plan Nat) :=
  [(@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+9)),
   (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1) (n+9)),
   (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+2) (n+9)),
   (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+10)),
   (@SyncCore.ReadState.Plan.validated Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+9)),
   (@SyncCore.ReadState.Plan.validated Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1) (n+9)),
   (@SyncCore.ReadState.Plan.validated Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+2) (n+9)),
   (@SyncCore.ReadState.Plan.validated Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+10)),
   (@SyncCore.ReadState.Plan.rejected Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.ReadState.Plan.rejected Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.ReadState.Plan.rejected Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+2) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.ReadState.Plan.rejected Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (SyncCore.RequestError.floodWait (n+3))),
   (@SyncCore.ReadState.Plan.rejected Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedReadStatePlan (n : Nat) : List (SyncCore.ReadState.Plan Nat) :=
  [(@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+9)),
   (@SyncCore.ReadState.Plan.validated Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+9)),
   (@SyncCore.ReadState.Plan.rejected Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (SyncCore.RequestError.floodWait (n+2)))]

private def allReadStateCommitResult (_ : Nat) : List (SyncCore.ReadState.CommitResult) :=
  [(SyncCore.ReadState.CommitResult.applied : SyncCore.ReadState.CommitResult),
   (SyncCore.ReadState.CommitResult.superseded : SyncCore.ReadState.CommitResult)]

private def printedReadStateCommitResult (_ : Nat) : List (SyncCore.ReadState.CommitResult) :=
  [(SyncCore.ReadState.CommitResult.applied : SyncCore.ReadState.CommitResult),
   (SyncCore.ReadState.CommitResult.superseded : SyncCore.ReadState.CommitResult)]

private def allReadStateInput (n : Nat) : List (SyncCore.ReadState.Input Nat) :=
  [(@SyncCore.ReadState.Input.changed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1)),
   (@SyncCore.ReadState.Input.changed Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1)),
   (@SyncCore.ReadState.Input.changed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+2)),
   (@SyncCore.ReadState.Input.validate Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1)),
   (@SyncCore.ReadState.Input.validate Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1)),
   (@SyncCore.ReadState.Input.validate Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+2)),
   (@SyncCore.ReadState.Input.dropped Nat (SyncCore.ReadState.Key.mk n (some (n+1)))),
   (@SyncCore.ReadState.Input.dropped Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+1)))),
   (@SyncCore.ReadState.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Answer.pushed Nat (n+8))),
   (@SyncCore.ReadState.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.ReadState.Answer.pushed Nat (n+8))),
   (@SyncCore.ReadState.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Answer.pushed Nat (n+9))),
   (@SyncCore.ReadState.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Answer.state Nat n (n+8))),
   (@SyncCore.ReadState.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ReadState.CommitResult.applied : SyncCore.ReadState.CommitResult)),
   (@SyncCore.ReadState.Input.committed Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.CommitResult.applied : SyncCore.ReadState.CommitResult)),
   (@SyncCore.ReadState.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ReadState.CommitResult.superseded : SyncCore.ReadState.CommitResult)),
   (@SyncCore.ReadState.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.ReadState.Input.timerFired Nat (SyncCore.Token.mk (n+1)))]

private def printedReadStateInput (n : Nat) : List (SyncCore.ReadState.Input Nat) :=
  [(@SyncCore.ReadState.Input.changed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1)),
   (@SyncCore.ReadState.Input.validate Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1)),
   (@SyncCore.ReadState.Input.dropped Nat (SyncCore.ReadState.Key.mk n (some (n+1)))),
   (@SyncCore.ReadState.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Answer.pushed Nat (n+8))),
   (@SyncCore.ReadState.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ReadState.CommitResult.applied : SyncCore.ReadState.CommitResult)),
   (@SyncCore.ReadState.Input.timerFired Nat (SyncCore.Token.mk n))]

private def allReadStateEffect (n : Nat) : List (SyncCore.ReadState.Effect Nat) :=
  [(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (SyncCore.ReadState.Request.push (n+2))),
   (@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (SyncCore.ReadState.Request.push (n+2))),
   (@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ReadState.Key.mk (n+2) (some (n+2))) (SyncCore.ReadState.Request.push (n+2))),
   (@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (SyncCore.ReadState.Request.push (n+3))),
   (@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request)),
   (@SyncCore.ReadState.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) (n+10))),
   (@SyncCore.ReadState.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) (n+10))),
   (@SyncCore.ReadState.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk (n+2) (some (n+2))) (n+2) (n+10))),
   (@SyncCore.ReadState.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Plan.validated Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+9))),
   (@SyncCore.ReadState.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.ReadState.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.ReadState.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.ReadState.Effect.cancel Nat (SyncCore.Token.mk n)),
   (@SyncCore.ReadState.Effect.cancel Nat (SyncCore.Token.mk (n+1)))]

private def printedReadStateEffect (n : Nat) : List (SyncCore.ReadState.Effect Nat) :=
  [(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (SyncCore.ReadState.Request.push (n+2))),
   (@SyncCore.ReadState.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) (n+10))),
   (@SyncCore.ReadState.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.ReadState.Effect.cancel Nat (SyncCore.Token.mk n))]

private def allReadStateWant (n : Nat) : List (SyncCore.ReadState.Want) :=
  [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true),
   (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1) true),
   (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+2) true),
   (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) false)]

private def printedReadStateWant (n : Nat) : List (SyncCore.ReadState.Want) :=
  [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true),
   (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) false)]

private def allReadStateStage (_ : Nat) : List (SyncCore.ReadState.Stage) :=
  [(SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage),
   (SyncCore.ReadState.Stage.committing : SyncCore.ReadState.Stage)]

private def printedReadStateStage (_ : Nat) : List (SyncCore.ReadState.Stage) :=
  [(SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage),
   (SyncCore.ReadState.Stage.committing : SyncCore.ReadState.Stage)]

private def allReadStateOp (n : Nat) : List (SyncCore.ReadState.Op) :=
  [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk n) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) true) (n+2) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage)),
   (SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) true) (n+2) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage)),
   (SyncCore.ReadState.Op.mk (SyncCore.Token.mk n) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+2))) (n+2) true) (n+2) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage)),
   (SyncCore.ReadState.Op.mk (SyncCore.Token.mk n) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage)),
   (SyncCore.ReadState.Op.mk (SyncCore.Token.mk n) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) true) (n+2) (SyncCore.ReadState.Stage.committing : SyncCore.ReadState.Stage))]

private def printedReadStateOp (n : Nat) : List (SyncCore.ReadState.Op) :=
  [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk n) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) true) (n+2) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))]

private def allReadStateWaiting (n : Nat) : List (SyncCore.ReadState.Waiting) :=
  [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk n (some (n+1))) none (n+2)),
   (SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (some (SyncCore.Token.mk (n+2))) (n+2)),
   (SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (some (SyncCore.Token.mk (n+1))) (n+3))]

private def printedReadStateWaiting (n : Nat) : List (SyncCore.ReadState.Waiting) :=
  [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk n (some (n+1))) none (n+2))]

private def allReadStateState (n : Nat) : List (SyncCore.ReadState.State) :=
  [(SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true), (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+2)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage)), (SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+3) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+4))]

private def printedReadStateState (n : Nat) : List (SyncCore.ReadState.State) :=
  [(SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ReadState.State.mk [] [] [] (n+3)),
   (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) true), (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+1) (some (n+1))) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage)), (SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+2)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+3) (some (n+3))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3))]

private def allReadStateStepped (n : Nat) : List (SyncCore.ReadState.Stepped Nat) :=
  [(@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n none) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request))]),
   (@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request))]),
   (@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n none) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n none) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request))]),
   (@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n none) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request)), (@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request))])]

private def printedReadStateStepped (n : Nat) : List (SyncCore.ReadState.Stepped Nat) :=
  [(@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n none) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request))]),
   (@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n none) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.ReadState.Stepped.mk Nat (SyncCore.ReadState.State.mk [(SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk n none) (n+1) true)] [(SyncCore.ReadState.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Want.mk (SyncCore.ReadState.Key.mk (n+2) none) (n+3) true) (n+3) (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage))] [(SyncCore.ReadState.Waiting.mk (SyncCore.ReadState.Key.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request)), (@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.ReadState.Key.mk (n+2) (some (n+3))) (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request))])]

private def keyText (k : ReadState.Key) : String :=
  match k.thread with
  | some thread => s!"{k.peer}.{thread}"
  | none => s!"{k.peer}"

private def wantText (w : ReadState.Want) : String :=
  s!"{keyText w.key}:{w.mark}{if w.push then "p" else "v"}"

private def opText (o : ReadState.Op) : String :=
  s!"{o.token.n}={wantText o.want}#{o.failures}{if o.stage = .request then "q" else "c"}"

private def stateText (s : ReadState.State) : String :=
  let waiting := s.waiting.map fun w =>
    s!"{keyText w.key}@{(w.timer.map fun t => toString t.n).getD "-"}#{w.failures}"
  s!"w[{",".intercalate (s.wanted.map wantText)}] r[{",".intercalate (s.running.map opText)}] b[{",".intercalate waiting}] n{s.nextToken}"

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood{seconds}"
  | .definite code reason => s!"{code}{reason}"

private def planText : ReadState.Plan Nat → String
  | .pushed k mark content => s!"pushed {keyText k} {mark} {content}"
  | .validated k mark content => s!"validated {keyText k} {mark} {content}"
  | .rejected k mark error => s!"rejected {keyText k} {mark} {errorText error}"

private def effectText : ReadState.Effect Nat → String
  | .send token key (.push mark) => s!"send {token.n} {keyText key} push {mark}"
  | .send token key .validate => s!"send {token.n} {keyText key} validate"
  | .commit token plan => s!"commit {token.n} {planText plan}"
  | .startTimer token millis => s!"timer {token.n} {millis}"
  | .cancel token => s!"cancel {token.n}"

private def effectsText (effects : Array (ReadState.Effect Nat)) : String :=
  ";".intercalate (effects.toList.map effectText)

private def steppedText (r : ReadState.Stepped Nat) : String :=
  s!"{effectsText r.effects} => {stateText r.state}"

private def readKey (n : Nat) : ReadState.Key := ⟨n+2, none⟩
private def threadKey (n : Nat) : ReadState.Key := ⟨n+3, some (n-2)⟩
private def thirdKey (n : Nat) : ReadState.Key := ⟨n+4, none⟩
private def fourthKey (n : Nat) : ReadState.Key := ⟨n+5, none⟩

private def script (n : Nat) : List (ReadState.Input Nat) :=
  [.changed (readKey n) n, .changed (threadKey n) n, .changed (thirdKey n) n, .changed (fourthKey n) n,
   .validate (readKey n) (n-1), .changed (readKey n) (n+4), .validate (fourthKey n) (n+3),
   .answered ⟨0⟩ (.pushed 100), .answered ⟨1⟩ (.state (n-1) 200), .answered ⟨2⟩ (.failed (.definite 400 "X")),
   .answered ⟨4⟩ (.failed .transient), .committed ⟨3⟩ .applied, .timerFired ⟨6⟩, .dropped (thirdKey n),
   .dropped (threadKey n), .answered ⟨9⟩ (.state (n+3) 300), .committed ⟨5⟩ .superseded,
   .answered ⟨8⟩ (.failed (.floodWait 3))]

@[noinline, nospecialize]
private def consume (step : {H : Type} → ReadState.State → ReadState.Input H → ReadState.Stepped H)
    (state : ReadState.State) (inputs : List (ReadState.Input Nat)) (lines : List String) : String :=
  match inputs with
  | [] => "|".intercalate lines.reverse ++ "|" ++ stateText state
  | input :: rest =>
    let next : ReadState.Stepped Nat := step state input
    consume step next.state rest (effectsText next.effects :: lines)

@[noinline, nospecialize]
private def retain (step : {H : Type} → ReadState.State → ReadState.Input H → ReadState.Stepped H)
    (start : ReadState.State) (inputs : List (ReadState.Input Nat)) : String :=
  let history := inputs.foldl (fun (acc : List (ReadState.State × String)) input =>
    match acc with
    | (state, _) :: _ =>
      let next : ReadState.Stepped Nat := step state input
      (next.state, stateText next.state) :: acc
    | [] => []) [(start, stateText start)]
  let intact := history.all fun (state, text) => stateText state == text
  s!"{intact} " ++ "|".intercalate (history.reverse.map (·.2))

private def filled (n : Nat) : ReadState.State :=
  ((script n).take 4).foldl (fun s input => (s.step input).state) ReadState.initial

@[noinline, nospecialize]
private def lookups (token : ReadState.State → Token) (busy backing : ReadState.State → ReadState.Key → Bool)
    (ready covers : ReadState.State → ReadState.Want → Bool) (failures : ReadState.State → ReadState.Key → Nat)
    (nextWant : ReadState.State → Option ReadState.Want) (s : ReadState.State) (n : Nat) : String :=
  let asks : List ReadState.Want := [⟨readKey n, n, false⟩, ⟨readKey n, n+1, false⟩, ⟨fourthKey n, n, true⟩, ⟨⟨n+8, none⟩, 1, true⟩]
  let answers := asks.map fun w => s!"{busy s w.key},{backing s w.key},{ready s w},{covers s w},{failures s w.key}"
  s!"{(token s).n} {"/".intercalate answers} {((nextWant s).map wantText).getD "-"}"

@[noinline, nospecialize]
private def rules (request : ReadState.Want → ReadState.Request) (within : ReadState.Want → ReadState.Want → Bool)
    (definite : RequestError → Bool) (put : List ReadState.Want → ReadState.Want → List ReadState.Want) (n : Nat) : String :=
  let a : ReadState.Want := ⟨readKey n, n, true⟩
  let b : ReadState.Want := ⟨readKey n, n+1, false⟩
  let c : ReadState.Want := ⟨threadKey n, 1, false⟩
  let requests := [a, b].map fun w => match request w with
    | .push mark => s!"push {mark}"
    | .validate => "validate"
  let inside := [(a, a), (a, b), (b, a), (b, b)].map fun (x, y) => within x y
  let errors := [RequestError.transient, .floodWait 1, .definite 400 "X"].map definite
  let queues := [put [] a, put [a, c] b, put [c] b].map fun q => ",".intercalate (q.map wantText)
  s!"{requests} {inside} {errors} {queues}"

@[noinline, nospecialize]
private def moves (drop : ReadState.State → Token → ReadState.State)
    (advance : ReadState.State → ReadState.Op → ReadState.State)
    (startOne : {H : Type} → ReadState.State → Option (ReadState.Stepped H))
    (startAll : {H : Type} → ReadState.State → Nat → ReadState.Stepped H)
    (nothing : {H : Type} → ReadState.State → ReadState.Stepped H)
    (andThen : {H : Type} → ReadState.Stepped H → (ReadState.State → ReadState.Stepped H) → ReadState.Stepped H)
    (s : ReadState.State) : String :=
  let freed := drop s ⟨1⟩
  let full : Option (ReadState.Stepped Nat) := startOne s
  let one : Option (ReadState.Stepped Nat) := startOne freed
  let zero : ReadState.Stepped Nat := startAll freed 0
  let many : ReadState.Stepped Nat := startAll freed 5
  let advanced := match s.running with
    | op :: _ => stateText (advance s op)
    | [] => ""
  let empty : ReadState.Stepped Nat := nothing s
  let chained : ReadState.Stepped Nat := andThen ⟨s, #[.cancel ⟨7⟩]⟩ fun t => ⟨drop t ⟨0⟩, #[.cancel ⟨8⟩]⟩
  " / ".intercalate [stateText freed, (full.map steppedText).getD "none", (one.map steppedText).getD "none",
    steppedText zero, steppedText many, advanced, steppedText empty, steppedText chained]

@[noinline, nospecialize]
private def handlers (onWant : {H : Type} → ReadState.State → ReadState.Want → ReadState.Stepped H)
    (onDropped : {H : Type} → ReadState.State → ReadState.Key → ReadState.Stepped H)
    (backOff : {H : Type} → ReadState.State → ReadState.Op → Nat → ReadState.Stepped H)
    (toPush : {H : Type} → ReadState.State → ReadState.Op → ReadState.Stepped H)
    (commit : {H : Type} → ReadState.State → ReadState.Op → ReadState.Plan H → ReadState.Stepped H)
    (onAnswer : {H : Type} → ReadState.State → ReadState.Op → ReadState.Answer H → ReadState.Stepped H)
    (onCommitted : {H : Type} → ReadState.State → ReadState.Op → ReadState.Stepped H)
    (onTimer : {H : Type} → ReadState.State → Token → ReadState.Stepped H)
    (s : ReadState.State) (n : Nat) : String :=
  match s.running with
  | [] => ""
  | op :: _ =>
    let results : List (ReadState.Stepped Nat) :=
      [onWant s ⟨fourthKey n, n+1, false⟩, onDropped s (readKey n), backOff s op 3, toPush s op,
       commit s op (.pushed (readKey n) 1 2), onAnswer s op (.state n 9), onCommitted s op, onTimer s ⟨0⟩]
    " / ".intercalate (results.map steppedText)

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "consume" => return consume @ReadState.State.step ReadState.initial (script n) []
  | "retain" => return retain @ReadState.State.step ReadState.initial ((script n).take 7)
  | "lookups" =>
    return lookups ReadState.State.token ReadState.State.busy ReadState.State.backingOff ReadState.State.ready
      ReadState.State.covers ReadState.State.failuresOf ReadState.State.nextWant (filled n) n
  | "rules" => return rules ReadState.Want.request ReadState.Want.within RequestError.isDefinite ReadState.putBack n
  | "moves" =>
    return moves ReadState.State.drop ReadState.State.advance @ReadState.State.startOne @ReadState.State.startAll
      @ReadState.Stepped.none @ReadState.Stepped.andThen (filled n)
  | "handlers" =>
    return handlers @ReadState.State.onWant @ReadState.State.onDropped @ReadState.State.backOff
      @ReadState.State.toPush @ReadState.State.commit @ReadState.State.onAnswer @ReadState.State.onCommitted
      @ReadState.State.onTimerFired (filled n) n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "ReadState.Key"] => return agree (table @SyncCore.ReadState.instDecidableEqKey (allReadStateKey n) (allReadStateKey m)) [tableAgain @SyncCore.ReadState.instDecidableEqKey.decEq (allReadStateKey n) (allReadStateKey m)]
  | ["repr", "ReadState.Key"] => let xs := printedReadStateKey n; return agree (shows @SyncCore.ReadState.instReprKey.repr xs) [showsAt (@SyncCore.ReadState.instReprKey).reprPrec 0 xs]
  | ["argument", "ReadState.Key"] => return showsAt @SyncCore.ReadState.instReprKey.repr 1024 (printedReadStateKey n)
  | ["default", "ReadState.Key"] => return shows (@SyncCore.ReadState.instReprKey).reprPrec [(@SyncCore.ReadState.instInhabitedKey).default, @SyncCore.ReadState.instInhabitedKey.default]
  | ["eq", "ReadState.Request"] => return agree (table @SyncCore.ReadState.instDecidableEqRequest (allReadStateRequest n) (allReadStateRequest m)) [tableAgain @SyncCore.ReadState.instDecidableEqRequest.decEq (allReadStateRequest n) (allReadStateRequest m)]
  | ["repr", "ReadState.Request"] => let xs := printedReadStateRequest n; return agree (shows @SyncCore.ReadState.instReprRequest.repr xs) [showsAt (@SyncCore.ReadState.instReprRequest).reprPrec 0 xs]
  | ["argument", "ReadState.Request"] => return showsAt @SyncCore.ReadState.instReprRequest.repr 1024 (printedReadStateRequest n)
  | ["match", "ReadState.Request"] => return String.intercalate "," [dispatch (Args := SyncCore.ReadState.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ReadState.Request.ctorIdx)
        (@SyncCore.ReadState.Request.ctorElim (motive := fun _ => String)) 0 (SyncCore.ReadState.Request.push n) rfl (PULift.up fun _ => "push"),
      dispatch (Args := SyncCore.ReadState.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ReadState.Request.ctorIdx)
        (@SyncCore.ReadState.Request.ctorElim (motive := fun _ => String)) 1 (SyncCore.ReadState.Request.validate : SyncCore.ReadState.Request) rfl (PULift.up "validate")]
  | ["default", "ReadState.Request"] => return shows (@SyncCore.ReadState.instReprRequest).reprPrec [(@SyncCore.ReadState.instInhabitedRequest).default, @SyncCore.ReadState.instInhabitedRequest.default]
  | ["eq", "ReadState.Answer"] => return agree (tableP (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instDecidableEqAnswer (allReadStateAnswer n) (allReadStateAnswer m)) [tablePAgain (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instDecidableEqAnswer.decEq (allReadStateAnswer n) (allReadStateAnswer m)]
  | ["repr", "ReadState.Answer"] => return agree (showsP (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instReprAnswer.repr (printedReadStateAnswer n)) [showsQ (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instReprAnswer (printedReadStateAnswer n)]
  | ["argument", "ReadState.Answer"] => return showsAtP (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instReprAnswer.repr 1024 (printedReadStateAnswer n)
  | ["match", "ReadState.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.ReadState.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Answer.ctorIdx)
        (@SyncCore.ReadState.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.ReadState.Answer.pushed Nat (n+7)) rfl (PULift.up fun _ => "pushed"),
      dispatch (Args := SyncCore.ReadState.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Answer.ctorIdx)
        (@SyncCore.ReadState.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.ReadState.Answer.state Nat n (n+8)) rfl (PULift.up fun _ _ => "state"),
      dispatch (Args := SyncCore.ReadState.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Answer.ctorIdx)
        (@SyncCore.ReadState.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.ReadState.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "ReadState.Answer"] => return showsQ (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instReprAnswer [inhabitedP (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instInhabitedAnswer, defaultP (F := SyncCore.ReadState.Answer) @SyncCore.ReadState.instInhabitedAnswer.default]
  | ["eq", "ReadState.Plan"] => return agree (tableP (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instDecidableEqPlan (allReadStatePlan n) (allReadStatePlan m)) [tablePAgain (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instDecidableEqPlan.decEq (allReadStatePlan n) (allReadStatePlan m)]
  | ["repr", "ReadState.Plan"] => return agree (showsP (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instReprPlan.repr (printedReadStatePlan n)) [showsQ (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instReprPlan (printedReadStatePlan n)]
  | ["argument", "ReadState.Plan"] => return showsAtP (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instReprPlan.repr 1024 (printedReadStatePlan n)
  | ["match", "ReadState.Plan"] => return String.intercalate "," [dispatch (Args := SyncCore.ReadState.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Plan.ctorIdx)
        (@SyncCore.ReadState.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+9)) rfl (PULift.up fun _ _ _ => "pushed"),
      dispatch (Args := SyncCore.ReadState.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Plan.ctorIdx)
        (@SyncCore.ReadState.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.ReadState.Plan.validated Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (n+9)) rfl (PULift.up fun _ _ _ => "validated"),
      dispatch (Args := SyncCore.ReadState.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Plan.ctorIdx)
        (@SyncCore.ReadState.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.ReadState.Plan.rejected Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1) (SyncCore.RequestError.floodWait (n+2))) rfl (PULift.up fun _ _ _ => "rejected")]
  | ["default", "ReadState.Plan"] => return showsQ (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instReprPlan [inhabitedP (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instInhabitedPlan, defaultP (F := SyncCore.ReadState.Plan) @SyncCore.ReadState.instInhabitedPlan.default]
  | ["eq", "ReadState.CommitResult"] => return agree (table @SyncCore.ReadState.instDecidableEqCommitResult (allReadStateCommitResult n) (allReadStateCommitResult m)) []
  | ["repr", "ReadState.CommitResult"] => let xs := printedReadStateCommitResult n; return agree (shows @SyncCore.ReadState.instReprCommitResult.repr xs) [showsAt (@SyncCore.ReadState.instReprCommitResult).reprPrec 0 xs]
  | ["argument", "ReadState.CommitResult"] => return showsAt @SyncCore.ReadState.instReprCommitResult.repr 1024 (printedReadStateCommitResult n)
  | ["match", "ReadState.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.ReadState.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ReadState.CommitResult.ctorIdx)
        (@SyncCore.ReadState.CommitResult.ctorElim (motive := fun _ => String)) 0 (SyncCore.ReadState.CommitResult.applied : SyncCore.ReadState.CommitResult) rfl (PULift.up "applied"),
      dispatch (Args := SyncCore.ReadState.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ReadState.CommitResult.ctorIdx)
        (@SyncCore.ReadState.CommitResult.ctorElim (motive := fun _ => String)) 1 (SyncCore.ReadState.CommitResult.superseded : SyncCore.ReadState.CommitResult) rfl (PULift.up "superseded")]
  | ["default", "ReadState.CommitResult"] => return shows (@SyncCore.ReadState.instReprCommitResult).reprPrec [(@SyncCore.ReadState.instInhabitedCommitResult).default, @SyncCore.ReadState.instInhabitedCommitResult.default]
  | ["eq", "ReadState.Input"] => return agree (tableP (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instDecidableEqInput (allReadStateInput n) (allReadStateInput m)) [tablePAgain (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instDecidableEqInput.decEq (allReadStateInput n) (allReadStateInput m)]
  | ["repr", "ReadState.Input"] => return agree (showsP (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instReprInput.repr (printedReadStateInput n)) [showsQ (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instReprInput (printedReadStateInput n)]
  | ["argument", "ReadState.Input"] => return showsAtP (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instReprInput.repr 1024 (printedReadStateInput n)
  | ["match", "ReadState.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.ReadState.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Input.ctorIdx)
        (@SyncCore.ReadState.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.ReadState.Input.changed Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1)) rfl (PULift.up fun _ _ => "changed"),
      dispatch (Args := SyncCore.ReadState.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Input.ctorIdx)
        (@SyncCore.ReadState.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.ReadState.Input.validate Nat (SyncCore.ReadState.Key.mk n (some (n+1))) (n+1)) rfl (PULift.up fun _ _ => "validate"),
      dispatch (Args := SyncCore.ReadState.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Input.ctorIdx)
        (@SyncCore.ReadState.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.ReadState.Input.dropped Nat (SyncCore.ReadState.Key.mk n (some (n+1)))) rfl (PULift.up fun _ => "dropped"),
      dispatch (Args := SyncCore.ReadState.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Input.ctorIdx)
        (@SyncCore.ReadState.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.ReadState.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Answer.pushed Nat (n+8))) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.ReadState.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Input.ctorIdx)
        (@SyncCore.ReadState.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.ReadState.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ReadState.CommitResult.applied : SyncCore.ReadState.CommitResult)) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.ReadState.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Input.ctorIdx)
        (@SyncCore.ReadState.Input.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.ReadState.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "ReadState.Input"] => return showsQ (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instReprInput [inhabitedP (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instInhabitedInput, defaultP (F := SyncCore.ReadState.Input) @SyncCore.ReadState.instInhabitedInput.default]
  | ["eq", "ReadState.Effect"] => return agree (tableP (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instDecidableEqEffect (allReadStateEffect n) (allReadStateEffect m)) [tablePAgain (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instDecidableEqEffect.decEq (allReadStateEffect n) (allReadStateEffect m)]
  | ["repr", "ReadState.Effect"] => return agree (showsP (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instReprEffect.repr (printedReadStateEffect n)) [showsQ (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instReprEffect (printedReadStateEffect n)]
  | ["argument", "ReadState.Effect"] => return showsAtP (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instReprEffect.repr 1024 (printedReadStateEffect n)
  | ["match", "ReadState.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.ReadState.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Effect.ctorIdx)
        (@SyncCore.ReadState.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.ReadState.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (SyncCore.ReadState.Request.push (n+2))) rfl (PULift.up fun _ _ _ => "send"),
      dispatch (Args := SyncCore.ReadState.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Effect.ctorIdx)
        (@SyncCore.ReadState.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.ReadState.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ReadState.Plan.pushed Nat (SyncCore.ReadState.Key.mk (n+1) (some (n+2))) (n+2) (n+10))) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.ReadState.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Effect.ctorIdx)
        (@SyncCore.ReadState.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.ReadState.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.ReadState.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ReadState.Effect.ctorIdx)
        (@SyncCore.ReadState.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.ReadState.Effect.cancel Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel")]
  | ["default", "ReadState.Effect"] => return showsQ (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instReprEffect [inhabitedP (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instInhabitedEffect, defaultP (F := SyncCore.ReadState.Effect) @SyncCore.ReadState.instInhabitedEffect.default]
  | ["eq", "ReadState.Want"] => return agree (table @SyncCore.ReadState.instDecidableEqWant (allReadStateWant n) (allReadStateWant m)) [tableAgain @SyncCore.ReadState.instDecidableEqWant.decEq (allReadStateWant n) (allReadStateWant m)]
  | ["repr", "ReadState.Want"] => let xs := printedReadStateWant n; return agree (shows @SyncCore.ReadState.instReprWant.repr xs) [showsAt (@SyncCore.ReadState.instReprWant).reprPrec 0 xs]
  | ["argument", "ReadState.Want"] => return showsAt @SyncCore.ReadState.instReprWant.repr 1024 (printedReadStateWant n)
  | ["default", "ReadState.Want"] => return shows (@SyncCore.ReadState.instReprWant).reprPrec [(@SyncCore.ReadState.instInhabitedWant).default, @SyncCore.ReadState.instInhabitedWant.default]
  | ["eq", "ReadState.Stage"] => return agree (table @SyncCore.ReadState.instDecidableEqStage (allReadStateStage n) (allReadStateStage m)) []
  | ["repr", "ReadState.Stage"] => let xs := printedReadStateStage n; return agree (shows @SyncCore.ReadState.instReprStage.repr xs) [showsAt (@SyncCore.ReadState.instReprStage).reprPrec 0 xs]
  | ["argument", "ReadState.Stage"] => return showsAt @SyncCore.ReadState.instReprStage.repr 1024 (printedReadStateStage n)
  | ["match", "ReadState.Stage"] => return String.intercalate "," [dispatch (Args := SyncCore.ReadState.Stage.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ReadState.Stage.ctorIdx)
        (@SyncCore.ReadState.Stage.ctorElim (motive := fun _ => String)) 0 (SyncCore.ReadState.Stage.request : SyncCore.ReadState.Stage) rfl (PULift.up "request"),
      dispatch (Args := SyncCore.ReadState.Stage.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ReadState.Stage.ctorIdx)
        (@SyncCore.ReadState.Stage.ctorElim (motive := fun _ => String)) 1 (SyncCore.ReadState.Stage.committing : SyncCore.ReadState.Stage) rfl (PULift.up "committing")]
  | ["default", "ReadState.Stage"] => return shows (@SyncCore.ReadState.instReprStage).reprPrec [(@SyncCore.ReadState.instInhabitedStage).default, @SyncCore.ReadState.instInhabitedStage.default]
  | ["eq", "ReadState.Op"] => return agree (table @SyncCore.ReadState.instDecidableEqOp (allReadStateOp n) (allReadStateOp m)) [tableAgain @SyncCore.ReadState.instDecidableEqOp.decEq (allReadStateOp n) (allReadStateOp m)]
  | ["repr", "ReadState.Op"] => let xs := printedReadStateOp n; return agree (shows @SyncCore.ReadState.instReprOp.repr xs) [showsAt (@SyncCore.ReadState.instReprOp).reprPrec 0 xs]
  | ["argument", "ReadState.Op"] => return showsAt @SyncCore.ReadState.instReprOp.repr 1024 (printedReadStateOp n)
  | ["default", "ReadState.Op"] => return shows (@SyncCore.ReadState.instReprOp).reprPrec [(@SyncCore.ReadState.instInhabitedOp).default, @SyncCore.ReadState.instInhabitedOp.default]
  | ["eq", "ReadState.Waiting"] => return agree (table @SyncCore.ReadState.instDecidableEqWaiting (allReadStateWaiting n) (allReadStateWaiting m)) [tableAgain @SyncCore.ReadState.instDecidableEqWaiting.decEq (allReadStateWaiting n) (allReadStateWaiting m)]
  | ["repr", "ReadState.Waiting"] => let xs := printedReadStateWaiting n; return agree (shows @SyncCore.ReadState.instReprWaiting.repr xs) [showsAt (@SyncCore.ReadState.instReprWaiting).reprPrec 0 xs]
  | ["argument", "ReadState.Waiting"] => return showsAt @SyncCore.ReadState.instReprWaiting.repr 1024 (printedReadStateWaiting n)
  | ["default", "ReadState.Waiting"] => return shows (@SyncCore.ReadState.instReprWaiting).reprPrec [(@SyncCore.ReadState.instInhabitedWaiting).default, @SyncCore.ReadState.instInhabitedWaiting.default]
  | ["eq", "ReadState.State"] => return agree (table @SyncCore.ReadState.instDecidableEqState (allReadStateState n) (allReadStateState m)) [tableAgain @SyncCore.ReadState.instDecidableEqState.decEq (allReadStateState n) (allReadStateState m)]
  | ["repr", "ReadState.State"] => let xs := printedReadStateState n; return agree (shows @SyncCore.ReadState.instReprState.repr xs) [showsAt (@SyncCore.ReadState.instReprState).reprPrec 0 xs]
  | ["argument", "ReadState.State"] => return showsAt @SyncCore.ReadState.instReprState.repr 1024 (printedReadStateState n)
  | ["default", "ReadState.State"] => return shows (@SyncCore.ReadState.instReprState).reprPrec [(@SyncCore.ReadState.instInhabitedState).default, @SyncCore.ReadState.instInhabitedState.default]
  | ["eq", "ReadState.Stepped"] => return agree (tableP (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instDecidableEqStepped (allReadStateStepped n) (allReadStateStepped m)) [tablePAgain (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instDecidableEqStepped.decEq (allReadStateStepped n) (allReadStateStepped m)]
  | ["repr", "ReadState.Stepped"] => return agree (showsP (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instReprStepped.repr (printedReadStateStepped n)) [showsQ (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instReprStepped (printedReadStateStepped n)]
  | ["argument", "ReadState.Stepped"] => return showsAtP (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instReprStepped.repr 1024 (printedReadStateStepped n)
  | ["default", "ReadState.Stepped"] => return showsQ (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instReprStepped [inhabitedP (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instInhabitedStepped, defaultP (F := SyncCore.ReadState.Stepped) @SyncCore.ReadState.instInhabitedStepped.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
