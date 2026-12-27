import SyncCore.Refs.Step
import SyncCore.Refs.Host

open SyncCore

attribute [local instance_reducible]
  SyncCore.Refs.instReprKind.repr
  SyncCore.Refs.instInhabitedKind.default
  SyncCore.Refs.instDecidableEqKey.decEq
  SyncCore.Refs.instReprKey.repr
  SyncCore.Refs.instInhabitedKey.default
  SyncCore.Refs.instDecidableEqRequest.decEq
  SyncCore.Refs.instReprRequest.repr
  SyncCore.Refs.instInhabitedRequest.default
  SyncCore.Refs.instDecidableEqAnswer.decEq
  SyncCore.Refs.instReprAnswer.repr
  SyncCore.Refs.instInhabitedAnswer.default
  SyncCore.Refs.instDecidableEqPlan.decEq
  SyncCore.Refs.instReprPlan.repr
  SyncCore.Refs.instInhabitedPlan.default
  SyncCore.Refs.instReprCommitResult.repr
  SyncCore.Refs.instInhabitedCommitResult.default
  SyncCore.Refs.instDecidableEqInput.decEq
  SyncCore.Refs.instReprInput.repr
  SyncCore.Refs.instInhabitedInput.default
  SyncCore.Refs.instDecidableEqEffect.decEq
  SyncCore.Refs.instReprEffect.repr
  SyncCore.Refs.instInhabitedEffect.default
  SyncCore.Refs.instDecidableEqWant.decEq
  SyncCore.Refs.instReprWant.repr
  SyncCore.Refs.instInhabitedWant.default
  SyncCore.Refs.instReprStage.repr
  SyncCore.Refs.instInhabitedStage.default
  SyncCore.Refs.instDecidableEqOp.decEq
  SyncCore.Refs.instReprOp.repr
  SyncCore.Refs.instInhabitedOp.default
  SyncCore.Refs.instDecidableEqWaiting.decEq
  SyncCore.Refs.instReprWaiting.repr
  SyncCore.Refs.instInhabitedWaiting.default
  SyncCore.Refs.instDecidableEqState.decEq
  SyncCore.Refs.instReprState.repr
  SyncCore.Refs.instInhabitedState.default
  SyncCore.Refs.instDecidableEqStepped.decEq
  SyncCore.Refs.instReprStepped.repr
  SyncCore.Refs.instInhabitedStepped.default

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

private def allRefsKind (_ : Nat) : List (SyncCore.Refs.Kind) :=
  [(SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.message : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.story : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.topic : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.emoji : SyncCore.Refs.Kind)]

private def printedRefsKind (_ : Nat) : List (SyncCore.Refs.Kind) :=
  [(SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.message : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.story : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.topic : SyncCore.Refs.Kind),
   (SyncCore.Refs.Kind.emoji : SyncCore.Refs.Kind)]

private def allRefsKey (n : Nat) : List (SyncCore.Refs.Key) :=
  [(SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)),
   (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)),
   (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.message : SyncCore.Refs.Kind))]

private def printedRefsKey (n : Nat) : List (SyncCore.Refs.Key) :=
  [(SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind))]

private def allRefsRequest (n : Nat) : List (SyncCore.Refs.Request) :=
  [(SyncCore.Refs.Request.mk n),
   (SyncCore.Refs.Request.mk (n+1))]

private def printedRefsRequest (n : Nat) : List (SyncCore.Refs.Request) :=
  [(SyncCore.Refs.Request.mk n)]

private def allRefsAnswer (n : Nat) : List (SyncCore.Refs.Answer Nat) :=
  [(@SyncCore.Refs.Answer.resolved Nat (n+7)),
   (@SyncCore.Refs.Answer.resolved Nat (n+8)),
   (@SyncCore.Refs.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.Refs.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Refs.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedRefsAnswer (n : Nat) : List (SyncCore.Refs.Answer Nat) :=
  [(@SyncCore.Refs.Answer.resolved Nat (n+7)),
   (@SyncCore.Refs.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allRefsPlan (n : Nat) : List (SyncCore.Refs.Plan Nat) :=
  [(@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (n+9)),
   (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (n+9)),
   (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) (n+9)),
   (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (n+10)),
   (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (SyncCore.RequestError.floodWait (n+3))),
   (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedRefsPlan (n : Nat) : List (SyncCore.Refs.Plan Nat) :=
  [(@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (n+9)),
   (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (SyncCore.RequestError.floodWait (n+2)))]

private def allRefsCommitResult (_ : Nat) : List (SyncCore.Refs.CommitResult) :=
  [(SyncCore.Refs.CommitResult.applied : SyncCore.Refs.CommitResult),
   (SyncCore.Refs.CommitResult.tooOld : SyncCore.Refs.CommitResult)]

private def printedRefsCommitResult (_ : Nat) : List (SyncCore.Refs.CommitResult) :=
  [(SyncCore.Refs.CommitResult.applied : SyncCore.Refs.CommitResult),
   (SyncCore.Refs.CommitResult.tooOld : SyncCore.Refs.CommitResult)]

private def allRefsInput (n : Nat) : List (SyncCore.Refs.Input Nat) :=
  [(@SyncCore.Refs.Input.wanted Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true),
   (@SyncCore.Refs.Input.wanted Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true),
   (@SyncCore.Refs.Input.wanted Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true),
   (@SyncCore.Refs.Input.wanted Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) false),
   (@SyncCore.Refs.Input.dropped Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind))),
   (@SyncCore.Refs.Input.dropped Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind))),
   (@SyncCore.Refs.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Answer.resolved Nat (n+8))),
   (@SyncCore.Refs.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Refs.Answer.resolved Nat (n+8))),
   (@SyncCore.Refs.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Answer.resolved Nat (n+9))),
   (@SyncCore.Refs.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))),
   (@SyncCore.Refs.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Refs.CommitResult.applied : SyncCore.Refs.CommitResult)),
   (@SyncCore.Refs.Input.committed Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.CommitResult.applied : SyncCore.Refs.CommitResult)),
   (@SyncCore.Refs.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Refs.CommitResult.tooOld : SyncCore.Refs.CommitResult)),
   (@SyncCore.Refs.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.Refs.Input.timerFired Nat (SyncCore.Token.mk (n+1)))]

private def printedRefsInput (n : Nat) : List (SyncCore.Refs.Input Nat) :=
  [(@SyncCore.Refs.Input.wanted Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true),
   (@SyncCore.Refs.Input.wanted Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) false),
   (@SyncCore.Refs.Input.dropped Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind))),
   (@SyncCore.Refs.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Answer.resolved Nat (n+8))),
   (@SyncCore.Refs.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Refs.CommitResult.applied : SyncCore.Refs.CommitResult)),
   (@SyncCore.Refs.Input.timerFired Nat (SyncCore.Token.mk n))]

private def allRefsEffect (n : Nat) : List (SyncCore.Refs.Effect Nat) :=
  [(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+2))),
   (@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+2))),
   (@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+2))),
   (@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3))),
   (@SyncCore.Refs.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) (n+10))),
   (@SyncCore.Refs.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) (n+10))),
   (@SyncCore.Refs.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) (n+10))),
   (@SyncCore.Refs.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (SyncCore.RequestError.transient : SyncCore.RequestError))),
   (@SyncCore.Refs.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Refs.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Refs.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Refs.Effect.cancel Nat (SyncCore.Token.mk n)),
   (@SyncCore.Refs.Effect.cancel Nat (SyncCore.Token.mk (n+1)))]

private def printedRefsEffect (n : Nat) : List (SyncCore.Refs.Effect Nat) :=
  [(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+2))),
   (@SyncCore.Refs.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) (n+10))),
   (@SyncCore.Refs.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Refs.Effect.cancel Nat (SyncCore.Token.mk n))]

private def allRefsWant (n : Nat) : List (SyncCore.Refs.Want) :=
  [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true),
   (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true),
   (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true),
   (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) false)]

private def printedRefsWant (n : Nat) : List (SyncCore.Refs.Want) :=
  [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true),
   (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) false)]

private def allRefsStage (_ : Nat) : List (SyncCore.Refs.Stage) :=
  [(SyncCore.Refs.Stage.request : SyncCore.Refs.Stage),
   (SyncCore.Refs.Stage.committing : SyncCore.Refs.Stage)]

private def printedRefsStage (_ : Nat) : List (SyncCore.Refs.Stage) :=
  [(SyncCore.Refs.Stage.request : SyncCore.Refs.Stage),
   (SyncCore.Refs.Stage.committing : SyncCore.Refs.Stage)]

private def allRefsOp (n : Nat) : List (SyncCore.Refs.Op) :=
  [(SyncCore.Refs.Op.mk (SyncCore.Token.mk n) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true) (n+2) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage)),
   (SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true) (n+2) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage)),
   (SyncCore.Refs.Op.mk (SyncCore.Token.mk n) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true) (n+2) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage)),
   (SyncCore.Refs.Op.mk (SyncCore.Token.mk n) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage)),
   (SyncCore.Refs.Op.mk (SyncCore.Token.mk n) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true) (n+2) (SyncCore.Refs.Stage.committing : SyncCore.Refs.Stage))]

private def printedRefsOp (n : Nat) : List (SyncCore.Refs.Op) :=
  [(SyncCore.Refs.Op.mk (SyncCore.Token.mk n) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) true) (n+2) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))]

private def allRefsWaiting (n : Nat) : List (SyncCore.Refs.Waiting) :=
  [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) none (n+2)),
   (SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+2))) (n+2)),
   (SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+1))) (n+3))]

private def printedRefsWaiting (n : Nat) : List (SyncCore.Refs.Waiting) :=
  [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) none (n+2))]

private def allRefsState (n : Nat) : List (SyncCore.Refs.State) :=
  [(SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true), (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+2)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage)), (SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+3) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+4))]

private def printedRefsState (n : Nat) : List (SyncCore.Refs.State) :=
  [(SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.Refs.State.mk [] [] [] (n+3)),
   (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true), (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage)), (SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+2)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+3) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3))]

private def allRefsStepped (n : Nat) : List (SyncCore.Refs.Stepped Nat) :=
  [(@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3)))]),
   (@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3)))]),
   (@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3)))]),
   (@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3))), (@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3)))])]

private def printedRefsStepped (n : Nat) : List (SyncCore.Refs.Stepped Nat) :=
  [(@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3)))]),
   (@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.Refs.Stepped.mk Nat (SyncCore.Refs.State.mk [(SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true)] [(SyncCore.Refs.Op.mk (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Want.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+3) true) (n+3) (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage))] [(SyncCore.Refs.Waiting.mk (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3))), (@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.Refs.Key.mk (n+2) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+3)))])]

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood{seconds}"
  | .definite code reason => s!"{code}{reason}"

private def kindText : Refs.Kind → String
  | .reply => "reply"
  | .message => "message"
  | .story => "story"
  | .topic => "topic"
  | .emoji => "emoji"

private def keyText (k : Refs.Key) : String := s!"{k.peer}.{kindText k.kind}"

private def wantText (w : Refs.Want) : String := s!"{keyText w.key}:{w.gen}{if w.visible then "v" else "h"}"

private def opText (o : Refs.Op) : String :=
  s!"{o.token.n}={wantText o.want}#{o.failures}{if o.stage = .request then "q" else "c"}"

private def stateText (s : Refs.State) : String :=
  let waiting := s.waiting.map fun w =>
    s!"{keyText w.key}@{(w.timer.map fun t => toString t.n).getD "-"}#{w.failures}"
  s!"w[{",".intercalate (s.wanted.map wantText)}] r[{",".intercalate (s.running.map opText)}] b[{",".intercalate waiting}] n{s.nextToken}"

private def planText : Refs.Plan Nat → String
  | .resolved k gen content => s!"resolved {keyText k} {gen} {content}"
  | .rejected k gen error => s!"rejected {keyText k} {gen} {errorText error}"

private def effectText : Refs.Effect Nat → String
  | .send token key request => s!"send {token.n} {keyText key} {request.gen}"
  | .commit token plan => s!"commit {token.n} {planText plan}"
  | .startTimer token millis => s!"timer {token.n} {millis}"
  | .cancel token => s!"cancel {token.n}"

private def effectsText (effects : Array (Refs.Effect Nat)) : String :=
  ";".intercalate (effects.toList.map effectText)

private def steppedText (r : Refs.Stepped Nat) : String := s!"{effectsText r.effects} => {stateText r.state}"

private def replyKey (n : Nat) : Refs.Key := ⟨n, .reply⟩
private def messageKey (n : Nat) : Refs.Key := ⟨n+1, .message⟩
private def storyKey (n : Nat) : Refs.Key := ⟨n+2, .story⟩
private def topicKey (n : Nat) : Refs.Key := ⟨n+3, .topic⟩
private def emojiKey : Refs.Key := ⟨0, .emoji⟩

private def script (n : Nat) : List (Refs.Input Nat) :=
  [.wanted (replyKey n) n false, .wanted (messageKey n) n false, .wanted (storyKey n) n false,
   .wanted (topicKey n) n false, .wanted emojiKey n true, .wanted (replyKey n) (n-2) false,
   .wanted (topicKey n) (n+2) true, .answered ⟨0⟩ (.failed .transient), .answered ⟨1⟩ (.resolved 100),
   .answered ⟨2⟩ (.failed (.definite 400 "X")), .committed ⟨5⟩ .tooOld, .committed ⟨6⟩ .applied,
   .timerFired ⟨3⟩, .dropped (topicKey n), .answered ⟨9⟩ (.failed (.floodWait 2)),
   .answered ⟨7⟩ (.resolved 200), .dropped emojiKey, .committed ⟨11⟩ .applied, .timerFired ⟨99⟩]

private def filled (n : Nat) : Refs.State :=
  ((script n).take 5).foldl (fun s input => (s.step input).state) Refs.initial

@[noinline, nospecialize]
private def lookups (token : Refs.State → Token) (busy backing : Refs.State → Refs.Key → Bool)
    (ready covers : Refs.State → Refs.Want → Bool) (failures : Refs.State → Refs.Key → Nat)
    (nextWant : Refs.State → Option Refs.Want) (s : Refs.State) (n : Nat) : String :=
  let asks : List Refs.Want := [⟨replyKey n, n, false⟩, ⟨replyKey n, n+1, false⟩, ⟨emojiKey, n, true⟩, ⟨⟨n+8, .story⟩, 1, true⟩]
  let answers := asks.map fun w => s!"{busy s w.key},{backing s w.key},{ready s w},{covers s w},{failures s w.key}"
  s!"{(token s).n} {"/".intercalate answers} {((nextWant s).map wantText).getD "-"}"

@[noinline, nospecialize]
private def rules (request : Refs.Want → Refs.Request) (within : Refs.Want → Refs.Want → Bool)
    (put : List Refs.Want → Refs.Want → List Refs.Want)
    (held : {H : Type} → Refs.Input H → Bool)
    (stepHeld : {H : Type} → Refs.State → Bool → Refs.Input H → Refs.Stepped H)
    (host : Refs.State → Bool → Refs.Input Handle → Refs.State × Array (Refs.Effect Handle)) (n : Nat) : String :=
  let a : Refs.Want := ⟨replyKey n, n, false⟩
  let b : Refs.Want := ⟨replyKey n, n+1, true⟩
  let c : Refs.Want := ⟨messageKey n, 1, false⟩
  let requests := [a, b].map fun w => (request w).gen
  let inside := [(a, a), (a, b), (b, a), (b, b)].map fun (x, y) => within x y
  let queues := [put [] a, put [a, c] b, put [c] b].map fun q => ",".intercalate (q.map wantText)
  let inputs : List (Refs.Input Nat) := [.wanted (replyKey n) n false, .wanted (replyKey n) n true, .dropped (replyKey n), .timerFired ⟨0⟩]
  let holds := inputs.map fun x => held x
  let gated := [(true, false), (false, false), (true, true)].map fun (hold, visible) =>
    let out : Refs.Stepped Nat := stepHeld Refs.initial hold (.wanted (replyKey n) n visible)
    steppedText out
  let hosted := [(true, false), (false, false)].map fun (hold, visible) =>
    let out := host Refs.initial hold (.wanted (replyKey n) n visible)
    s!"{out.2.size} {stateText out.1}"
  s!"{requests} {inside} {queues} {holds} {" / ".intercalate gated} {" / ".intercalate hosted}"

@[noinline, nospecialize]
private def moves (drop : Refs.State → Token → Refs.State)
    (advance : Refs.State → Refs.Op → Refs.State)
    (startOne : {H : Type} → Refs.State → Option (Refs.Stepped H))
    (startAll : {H : Type} → Refs.State → Nat → Refs.Stepped H)
    (nothing : {H : Type} → Refs.State → Refs.Stepped H)
    (andThen : {H : Type} → Refs.Stepped H → (Refs.State → Refs.Stepped H) → Refs.Stepped H)
    (s : Refs.State) : String :=
  let freed := drop s ⟨1⟩
  let full : Option (Refs.Stepped Nat) := startOne s
  let one : Option (Refs.Stepped Nat) := startOne freed
  let zero : Refs.Stepped Nat := startAll freed 0
  let many : Refs.Stepped Nat := startAll freed 5
  let advanced := match s.running with
    | op :: _ => stateText (advance s op)
    | [] => ""
  let empty : Refs.Stepped Nat := nothing s
  let chained : Refs.Stepped Nat := andThen ⟨s, #[.cancel ⟨7⟩]⟩ fun t => ⟨drop t ⟨0⟩, #[.cancel ⟨8⟩]⟩
  " / ".intercalate [stateText freed, (full.map steppedText).getD "none", (one.map steppedText).getD "none",
    steppedText zero, steppedText many, advanced, steppedText empty, steppedText chained]

@[noinline, nospecialize]
private def handlers (onWant : {H : Type} → Refs.State → Refs.Want → Refs.Stepped H)
    (onDropped : {H : Type} → Refs.State → Refs.Key → Refs.Stepped H)
    (backOff : {H : Type} → Refs.State → Refs.Op → Nat → Refs.Stepped H)
    (commit : {H : Type} → Refs.State → Refs.Op → Refs.Plan H → Refs.Stepped H)
    (onAnswer : {H : Type} → Refs.State → Refs.Op → Refs.Answer H → Refs.Stepped H)
    (onCommitted : {H : Type} → Refs.State → Refs.Op → Refs.CommitResult → Refs.Stepped H)
    (onTimer : {H : Type} → Refs.State → Token → Refs.Stepped H)
    (s : Refs.State) (n : Nat) : String :=
  match s.running with
  | [] => ""
  | op :: _ =>
    let results : List (Refs.Stepped Nat) :=
      [onWant s ⟨emojiKey, n+1, false⟩, onDropped s (replyKey n), backOff s op 3,
       commit s op (.rejected (replyKey n) 1 .transient), onAnswer s op (.resolved 9), onCommitted s op .applied,
       onCommitted s op .tooOld, onTimer s ⟨0⟩]
    " / ".intercalate (results.map steppedText)

@[noinline, nospecialize]
private def consume (step : {H : Type} → Refs.State → Refs.Input H → Refs.Stepped H)
    (state : Refs.State) (inputs : List (Refs.Input Nat)) (lines : List String) : String :=
  match inputs with
  | [] => "|".intercalate lines.reverse ++ "|" ++ stateText state
  | input :: rest =>
    let next : Refs.Stepped Nat := step state input
    consume step next.state rest (effectsText next.effects :: lines)

@[noinline, nospecialize]
private def retain (step : {H : Type} → Refs.State → Refs.Input H → Refs.Stepped H)
    (start : Refs.State) (inputs : List (Refs.Input Nat)) : String :=
  let history := inputs.foldl (fun (acc : List (Refs.State × String)) input =>
    match acc with
    | (state, _) :: _ =>
      let next : Refs.Stepped Nat := step state input
      (next.state, stateText next.state) :: acc
    | [] => []) [(start, stateText start)]
  let intact := history.all fun (state, text) => stateText state == text
  s!"{intact} " ++ "|".intercalate (history.reverse.map (·.2))

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "consume" => return consume @Refs.State.step Refs.initial (script n) []
  | "retain" => return retain @Refs.State.step Refs.initial ((script n).take 8)
  | "lookups" =>
    return lookups Refs.State.token Refs.State.busy Refs.State.backingOff Refs.State.ready Refs.State.covers
      Refs.State.failuresOf Refs.State.nextWant (filled n) n
  | "rules" =>
    return rules Refs.Want.request Refs.Want.within Refs.putBack @Refs.refsInputHeld @Refs.State.stepHeld
      Refs.Host.refsStep n
  | "moves" =>
    return moves Refs.State.drop Refs.State.advance @Refs.State.startOne @Refs.State.startAll @Refs.Stepped.none
      @Refs.Stepped.andThen (filled n)
  | "handlers" =>
    return handlers @Refs.State.onWant @Refs.State.onDropped @Refs.State.backOff @Refs.State.commit
      @Refs.State.onAnswer @Refs.State.onCommitted @Refs.State.onTimerFired (filled n) n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Refs.Kind"] => return agree (table @SyncCore.Refs.instDecidableEqKind (allRefsKind n) (allRefsKind m)) []
  | ["repr", "Refs.Kind"] => let xs := printedRefsKind n; return agree (shows @SyncCore.Refs.instReprKind.repr xs) [showsAt (@SyncCore.Refs.instReprKind).reprPrec 0 xs]
  | ["argument", "Refs.Kind"] => return showsAt @SyncCore.Refs.instReprKind.repr 1024 (printedRefsKind n)
  | ["match", "Refs.Kind"] => return String.intercalate "," [dispatch (Args := SyncCore.Refs.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.Kind.ctorIdx)
        (@SyncCore.Refs.Kind.ctorElim (motive := fun _ => String)) 0 (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind) rfl (PULift.up "reply"),
      dispatch (Args := SyncCore.Refs.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.Kind.ctorIdx)
        (@SyncCore.Refs.Kind.ctorElim (motive := fun _ => String)) 1 (SyncCore.Refs.Kind.message : SyncCore.Refs.Kind) rfl (PULift.up "message"),
      dispatch (Args := SyncCore.Refs.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.Kind.ctorIdx)
        (@SyncCore.Refs.Kind.ctorElim (motive := fun _ => String)) 2 (SyncCore.Refs.Kind.story : SyncCore.Refs.Kind) rfl (PULift.up "story"),
      dispatch (Args := SyncCore.Refs.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.Kind.ctorIdx)
        (@SyncCore.Refs.Kind.ctorElim (motive := fun _ => String)) 3 (SyncCore.Refs.Kind.topic : SyncCore.Refs.Kind) rfl (PULift.up "topic"),
      dispatch (Args := SyncCore.Refs.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.Kind.ctorIdx)
        (@SyncCore.Refs.Kind.ctorElim (motive := fun _ => String)) 4 (SyncCore.Refs.Kind.emoji : SyncCore.Refs.Kind) rfl (PULift.up "emoji")]
  | ["default", "Refs.Kind"] => return shows (@SyncCore.Refs.instReprKind).reprPrec [(@SyncCore.Refs.instInhabitedKind).default, @SyncCore.Refs.instInhabitedKind.default]
  | ["eq", "Refs.Key"] => return agree (table @SyncCore.Refs.instDecidableEqKey (allRefsKey n) (allRefsKey m)) [tableAgain @SyncCore.Refs.instDecidableEqKey.decEq (allRefsKey n) (allRefsKey m)]
  | ["repr", "Refs.Key"] => let xs := printedRefsKey n; return agree (shows @SyncCore.Refs.instReprKey.repr xs) [showsAt (@SyncCore.Refs.instReprKey).reprPrec 0 xs]
  | ["argument", "Refs.Key"] => return showsAt @SyncCore.Refs.instReprKey.repr 1024 (printedRefsKey n)
  | ["default", "Refs.Key"] => return shows (@SyncCore.Refs.instReprKey).reprPrec [(@SyncCore.Refs.instInhabitedKey).default, @SyncCore.Refs.instInhabitedKey.default]
  | ["eq", "Refs.Request"] => return agree (table @SyncCore.Refs.instDecidableEqRequest (allRefsRequest n) (allRefsRequest m)) [tableAgain @SyncCore.Refs.instDecidableEqRequest.decEq (allRefsRequest n) (allRefsRequest m)]
  | ["repr", "Refs.Request"] => let xs := printedRefsRequest n; return agree (shows @SyncCore.Refs.instReprRequest.repr xs) [showsAt (@SyncCore.Refs.instReprRequest).reprPrec 0 xs]
  | ["argument", "Refs.Request"] => return showsAt @SyncCore.Refs.instReprRequest.repr 1024 (printedRefsRequest n)
  | ["default", "Refs.Request"] => return shows (@SyncCore.Refs.instReprRequest).reprPrec [(@SyncCore.Refs.instInhabitedRequest).default, @SyncCore.Refs.instInhabitedRequest.default]
  | ["eq", "Refs.Answer"] => return agree (tableP (F := SyncCore.Refs.Answer) @SyncCore.Refs.instDecidableEqAnswer (allRefsAnswer n) (allRefsAnswer m)) [tablePAgain (F := SyncCore.Refs.Answer) @SyncCore.Refs.instDecidableEqAnswer.decEq (allRefsAnswer n) (allRefsAnswer m)]
  | ["repr", "Refs.Answer"] => return agree (showsP (F := SyncCore.Refs.Answer) @SyncCore.Refs.instReprAnswer.repr (printedRefsAnswer n)) [showsQ (F := SyncCore.Refs.Answer) @SyncCore.Refs.instReprAnswer (printedRefsAnswer n)]
  | ["argument", "Refs.Answer"] => return showsAtP (F := SyncCore.Refs.Answer) @SyncCore.Refs.instReprAnswer.repr 1024 (printedRefsAnswer n)
  | ["match", "Refs.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.Refs.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Answer.ctorIdx)
        (@SyncCore.Refs.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Refs.Answer.resolved Nat (n+7)) rfl (PULift.up fun _ => "resolved"),
      dispatch (Args := SyncCore.Refs.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Answer.ctorIdx)
        (@SyncCore.Refs.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Refs.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "Refs.Answer"] => return showsQ (F := SyncCore.Refs.Answer) @SyncCore.Refs.instReprAnswer [inhabitedP (F := SyncCore.Refs.Answer) @SyncCore.Refs.instInhabitedAnswer, defaultP (F := SyncCore.Refs.Answer) @SyncCore.Refs.instInhabitedAnswer.default]
  | ["eq", "Refs.Plan"] => return agree (tableP (F := SyncCore.Refs.Plan) @SyncCore.Refs.instDecidableEqPlan (allRefsPlan n) (allRefsPlan m)) [tablePAgain (F := SyncCore.Refs.Plan) @SyncCore.Refs.instDecidableEqPlan.decEq (allRefsPlan n) (allRefsPlan m)]
  | ["repr", "Refs.Plan"] => return agree (showsP (F := SyncCore.Refs.Plan) @SyncCore.Refs.instReprPlan.repr (printedRefsPlan n)) [showsQ (F := SyncCore.Refs.Plan) @SyncCore.Refs.instReprPlan (printedRefsPlan n)]
  | ["argument", "Refs.Plan"] => return showsAtP (F := SyncCore.Refs.Plan) @SyncCore.Refs.instReprPlan.repr 1024 (printedRefsPlan n)
  | ["match", "Refs.Plan"] => return String.intercalate "," [dispatch (Args := SyncCore.Refs.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Plan.ctorIdx)
        (@SyncCore.Refs.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (n+9)) rfl (PULift.up fun _ _ _ => "resolved"),
      dispatch (Args := SyncCore.Refs.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Plan.ctorIdx)
        (@SyncCore.Refs.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Refs.Plan.rejected Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) (SyncCore.RequestError.floodWait (n+2))) rfl (PULift.up fun _ _ _ => "rejected")]
  | ["default", "Refs.Plan"] => return showsQ (F := SyncCore.Refs.Plan) @SyncCore.Refs.instReprPlan [inhabitedP (F := SyncCore.Refs.Plan) @SyncCore.Refs.instInhabitedPlan, defaultP (F := SyncCore.Refs.Plan) @SyncCore.Refs.instInhabitedPlan.default]
  | ["eq", "Refs.CommitResult"] => return agree (table @SyncCore.Refs.instDecidableEqCommitResult (allRefsCommitResult n) (allRefsCommitResult m)) []
  | ["repr", "Refs.CommitResult"] => let xs := printedRefsCommitResult n; return agree (shows @SyncCore.Refs.instReprCommitResult.repr xs) [showsAt (@SyncCore.Refs.instReprCommitResult).reprPrec 0 xs]
  | ["argument", "Refs.CommitResult"] => return showsAt @SyncCore.Refs.instReprCommitResult.repr 1024 (printedRefsCommitResult n)
  | ["match", "Refs.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.Refs.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.CommitResult.ctorIdx)
        (@SyncCore.Refs.CommitResult.ctorElim (motive := fun _ => String)) 0 (SyncCore.Refs.CommitResult.applied : SyncCore.Refs.CommitResult) rfl (PULift.up "applied"),
      dispatch (Args := SyncCore.Refs.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.CommitResult.ctorIdx)
        (@SyncCore.Refs.CommitResult.ctorElim (motive := fun _ => String)) 1 (SyncCore.Refs.CommitResult.tooOld : SyncCore.Refs.CommitResult) rfl (PULift.up "tooOld")]
  | ["default", "Refs.CommitResult"] => return shows (@SyncCore.Refs.instReprCommitResult).reprPrec [(@SyncCore.Refs.instInhabitedCommitResult).default, @SyncCore.Refs.instInhabitedCommitResult.default]
  | ["eq", "Refs.Input"] => return agree (tableP (F := SyncCore.Refs.Input) @SyncCore.Refs.instDecidableEqInput (allRefsInput n) (allRefsInput m)) [tablePAgain (F := SyncCore.Refs.Input) @SyncCore.Refs.instDecidableEqInput.decEq (allRefsInput n) (allRefsInput m)]
  | ["repr", "Refs.Input"] => return agree (showsP (F := SyncCore.Refs.Input) @SyncCore.Refs.instReprInput.repr (printedRefsInput n)) [showsQ (F := SyncCore.Refs.Input) @SyncCore.Refs.instReprInput (printedRefsInput n)]
  | ["argument", "Refs.Input"] => return showsAtP (F := SyncCore.Refs.Input) @SyncCore.Refs.instReprInput.repr 1024 (printedRefsInput n)
  | ["match", "Refs.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Refs.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Input.ctorIdx)
        (@SyncCore.Refs.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Refs.Input.wanted Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+1) true) rfl (PULift.up fun _ _ _ => "wanted"),
      dispatch (Args := SyncCore.Refs.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Input.ctorIdx)
        (@SyncCore.Refs.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Refs.Input.dropped Nat (SyncCore.Refs.Key.mk n (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind))) rfl (PULift.up fun _ => "dropped"),
      dispatch (Args := SyncCore.Refs.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Input.ctorIdx)
        (@SyncCore.Refs.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Refs.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Answer.resolved Nat (n+8))) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.Refs.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Input.ctorIdx)
        (@SyncCore.Refs.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Refs.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Refs.CommitResult.applied : SyncCore.Refs.CommitResult)) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.Refs.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Input.ctorIdx)
        (@SyncCore.Refs.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Refs.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "Refs.Input"] => return showsQ (F := SyncCore.Refs.Input) @SyncCore.Refs.instReprInput [inhabitedP (F := SyncCore.Refs.Input) @SyncCore.Refs.instInhabitedInput, defaultP (F := SyncCore.Refs.Input) @SyncCore.Refs.instInhabitedInput.default]
  | ["eq", "Refs.Effect"] => return agree (tableP (F := SyncCore.Refs.Effect) @SyncCore.Refs.instDecidableEqEffect (allRefsEffect n) (allRefsEffect m)) [tablePAgain (F := SyncCore.Refs.Effect) @SyncCore.Refs.instDecidableEqEffect.decEq (allRefsEffect n) (allRefsEffect m)]
  | ["repr", "Refs.Effect"] => return agree (showsP (F := SyncCore.Refs.Effect) @SyncCore.Refs.instReprEffect.repr (printedRefsEffect n)) [showsQ (F := SyncCore.Refs.Effect) @SyncCore.Refs.instReprEffect (printedRefsEffect n)]
  | ["argument", "Refs.Effect"] => return showsAtP (F := SyncCore.Refs.Effect) @SyncCore.Refs.instReprEffect.repr 1024 (printedRefsEffect n)
  | ["match", "Refs.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Refs.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Effect.ctorIdx)
        (@SyncCore.Refs.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Refs.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (SyncCore.Refs.Request.mk (n+2))) rfl (PULift.up fun _ _ _ => "send"),
      dispatch (Args := SyncCore.Refs.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Effect.ctorIdx)
        (@SyncCore.Refs.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Refs.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Refs.Plan.resolved Nat (SyncCore.Refs.Key.mk (n+1) (SyncCore.Refs.Kind.reply : SyncCore.Refs.Kind)) (n+2) (n+10))) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.Refs.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Effect.ctorIdx)
        (@SyncCore.Refs.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Refs.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.Refs.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Refs.Effect.ctorIdx)
        (@SyncCore.Refs.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Refs.Effect.cancel Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel")]
  | ["default", "Refs.Effect"] => return showsQ (F := SyncCore.Refs.Effect) @SyncCore.Refs.instReprEffect [inhabitedP (F := SyncCore.Refs.Effect) @SyncCore.Refs.instInhabitedEffect, defaultP (F := SyncCore.Refs.Effect) @SyncCore.Refs.instInhabitedEffect.default]
  | ["eq", "Refs.Want"] => return agree (table @SyncCore.Refs.instDecidableEqWant (allRefsWant n) (allRefsWant m)) [tableAgain @SyncCore.Refs.instDecidableEqWant.decEq (allRefsWant n) (allRefsWant m)]
  | ["repr", "Refs.Want"] => let xs := printedRefsWant n; return agree (shows @SyncCore.Refs.instReprWant.repr xs) [showsAt (@SyncCore.Refs.instReprWant).reprPrec 0 xs]
  | ["argument", "Refs.Want"] => return showsAt @SyncCore.Refs.instReprWant.repr 1024 (printedRefsWant n)
  | ["default", "Refs.Want"] => return shows (@SyncCore.Refs.instReprWant).reprPrec [(@SyncCore.Refs.instInhabitedWant).default, @SyncCore.Refs.instInhabitedWant.default]
  | ["eq", "Refs.Stage"] => return agree (table @SyncCore.Refs.instDecidableEqStage (allRefsStage n) (allRefsStage m)) []
  | ["repr", "Refs.Stage"] => let xs := printedRefsStage n; return agree (shows @SyncCore.Refs.instReprStage.repr xs) [showsAt (@SyncCore.Refs.instReprStage).reprPrec 0 xs]
  | ["argument", "Refs.Stage"] => return showsAt @SyncCore.Refs.instReprStage.repr 1024 (printedRefsStage n)
  | ["match", "Refs.Stage"] => return String.intercalate "," [dispatch (Args := SyncCore.Refs.Stage.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.Stage.ctorIdx)
        (@SyncCore.Refs.Stage.ctorElim (motive := fun _ => String)) 0 (SyncCore.Refs.Stage.request : SyncCore.Refs.Stage) rfl (PULift.up "request"),
      dispatch (Args := SyncCore.Refs.Stage.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refs.Stage.ctorIdx)
        (@SyncCore.Refs.Stage.ctorElim (motive := fun _ => String)) 1 (SyncCore.Refs.Stage.committing : SyncCore.Refs.Stage) rfl (PULift.up "committing")]
  | ["default", "Refs.Stage"] => return shows (@SyncCore.Refs.instReprStage).reprPrec [(@SyncCore.Refs.instInhabitedStage).default, @SyncCore.Refs.instInhabitedStage.default]
  | ["eq", "Refs.Op"] => return agree (table @SyncCore.Refs.instDecidableEqOp (allRefsOp n) (allRefsOp m)) [tableAgain @SyncCore.Refs.instDecidableEqOp.decEq (allRefsOp n) (allRefsOp m)]
  | ["repr", "Refs.Op"] => let xs := printedRefsOp n; return agree (shows @SyncCore.Refs.instReprOp.repr xs) [showsAt (@SyncCore.Refs.instReprOp).reprPrec 0 xs]
  | ["argument", "Refs.Op"] => return showsAt @SyncCore.Refs.instReprOp.repr 1024 (printedRefsOp n)
  | ["default", "Refs.Op"] => return shows (@SyncCore.Refs.instReprOp).reprPrec [(@SyncCore.Refs.instInhabitedOp).default, @SyncCore.Refs.instInhabitedOp.default]
  | ["eq", "Refs.Waiting"] => return agree (table @SyncCore.Refs.instDecidableEqWaiting (allRefsWaiting n) (allRefsWaiting m)) [tableAgain @SyncCore.Refs.instDecidableEqWaiting.decEq (allRefsWaiting n) (allRefsWaiting m)]
  | ["repr", "Refs.Waiting"] => let xs := printedRefsWaiting n; return agree (shows @SyncCore.Refs.instReprWaiting.repr xs) [showsAt (@SyncCore.Refs.instReprWaiting).reprPrec 0 xs]
  | ["argument", "Refs.Waiting"] => return showsAt @SyncCore.Refs.instReprWaiting.repr 1024 (printedRefsWaiting n)
  | ["default", "Refs.Waiting"] => return shows (@SyncCore.Refs.instReprWaiting).reprPrec [(@SyncCore.Refs.instInhabitedWaiting).default, @SyncCore.Refs.instInhabitedWaiting.default]
  | ["eq", "Refs.State"] => return agree (table @SyncCore.Refs.instDecidableEqState (allRefsState n) (allRefsState m)) [tableAgain @SyncCore.Refs.instDecidableEqState.decEq (allRefsState n) (allRefsState m)]
  | ["repr", "Refs.State"] => let xs := printedRefsState n; return agree (shows @SyncCore.Refs.instReprState.repr xs) [showsAt (@SyncCore.Refs.instReprState).reprPrec 0 xs]
  | ["argument", "Refs.State"] => return showsAt @SyncCore.Refs.instReprState.repr 1024 (printedRefsState n)
  | ["default", "Refs.State"] => return shows (@SyncCore.Refs.instReprState).reprPrec [(@SyncCore.Refs.instInhabitedState).default, @SyncCore.Refs.instInhabitedState.default]
  | ["eq", "Refs.Stepped"] => return agree (tableP (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instDecidableEqStepped (allRefsStepped n) (allRefsStepped m)) [tablePAgain (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instDecidableEqStepped.decEq (allRefsStepped n) (allRefsStepped m)]
  | ["repr", "Refs.Stepped"] => return agree (showsP (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instReprStepped.repr (printedRefsStepped n)) [showsQ (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instReprStepped (printedRefsStepped n)]
  | ["argument", "Refs.Stepped"] => return showsAtP (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instReprStepped.repr 1024 (printedRefsStepped n)
  | ["default", "Refs.Stepped"] => return showsQ (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instReprStepped [inhabitedP (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instInhabitedStepped, defaultP (F := SyncCore.Refs.Stepped) @SyncCore.Refs.instInhabitedStepped.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
