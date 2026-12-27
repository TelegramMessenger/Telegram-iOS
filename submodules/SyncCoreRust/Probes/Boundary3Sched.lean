import SyncCore.Sched.Step

open SyncCore

attribute [local instance_reducible]
  SyncCore.Sched.instReprClass.repr
  SyncCore.Sched.instInhabitedClass.default
  SyncCore.Sched.instReprOrder.repr
  SyncCore.Sched.instInhabitedOrder.default
  SyncCore.Sched.instReprRequeue.repr
  SyncCore.Sched.instInhabitedRequeue.default
  SyncCore.Sched.instDecidableEqOnDefinite.decEq
  SyncCore.Sched.instReprOnDefinite.repr
  SyncCore.Sched.instInhabitedOnDefinite.default
  SyncCore.Sched.instDecidableEqCancelRule.decEq
  SyncCore.Sched.instReprCancelRule.repr
  SyncCore.Sched.instInhabitedCancelRule.default
  SyncCore.Sched.instDecidableEqLadder.decEq
  SyncCore.Sched.instReprLadder.repr
  SyncCore.Sched.instInhabitedLadder.default
  SyncCore.Sched.instDecidableEqPolicy.decEq
  SyncCore.Sched.instReprPolicy.repr
  SyncCore.Sched.instInhabitedPolicy.default
  SyncCore.Sched.instDecidableEqQueued.decEq
  SyncCore.Sched.instReprQueued.repr
  SyncCore.Sched.instDecidableEqStage.decEq
  SyncCore.Sched.instReprStage.repr
  SyncCore.Sched.instInhabitedStage.default
  SyncCore.Sched.instDecidableEqOutcome.decEq
  SyncCore.Sched.instReprOutcome.repr
  SyncCore.Sched.instInhabitedOutcome.default
  SyncCore.Sched.instDecidableEqInput.decEq
  SyncCore.Sched.instReprInput.repr
  SyncCore.Sched.instDecidableEqEffect.decEq
  SyncCore.Sched.instReprEffect.repr
  SyncCore.Sched.instDecidableEqRunning.decEq
  SyncCore.Sched.instReprRunning.repr
  SyncCore.Sched.instDecidableEqWaiting.decEq
  SyncCore.Sched.instReprWaiting.repr
  SyncCore.Sched.instDecidableEqState.decEq
  SyncCore.Sched.instReprState.repr
  SyncCore.Sched.instDecidableEqStepped.decEq
  SyncCore.Sched.instReprStepped.repr

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def table {α : Type} (same : (a b : α) → Decidable (a = b)) (xs ys : List α) : String :=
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

@[noinline, nospecialize]
private def tableQ {F : Type → Type → Type}
    (same : {K W : Type} → [DecidableEq K] → [DecidableEq W] → (a b : F K W) → Decidable (a = b))
    (xs ys : List (F Nat Nat)) : String :=
  table (@same Nat Nat _ _) xs ys

@[noinline, nospecialize]
private def showsR {F : Type → Type → Type} (print : {K W : Type} → [Repr K] → [Repr W] → F K W → Nat → Std.Format)
    (xs : List (F Nat Nat)) : String :=
  shows (@print Nat Nat _ _) xs

@[noinline, nospecialize]
private def showsS {F : Type → Type → Type} (print : {K W : Type} → [Repr K] → [Repr W] → Repr (F K W))
    (xs : List (F Nat Nat)) : String :=
  shows (@print Nat Nat _ _).reprPrec xs

@[noinline, nospecialize]
private def showsAtQ {F : Type → Type → Type} (print : {K W : Type} → [Repr K] → [Repr W] → F K W → Nat → Std.Format)
    (level : Nat) (xs : List (F Nat Nat)) : String :=
  showsAt (@print Nat Nat _ _) level xs

@[noinline, nospecialize]
private def numbersQ {F : Type → Type → Type} (index : {K W : Type} → F K W → Nat) (xs : List (F Nat Nat)) : String :=
  numbers (@index Nat Nat) xs

@[noinline, nospecialize]
private def inhabitedQ {F : Type → Type → Type} (instanceOf : {K W : Type} → Inhabited (F K W)) : F Nat Nat :=
  (@instanceOf Nat Nat).default

@[noinline, nospecialize]
private def defaultQ {F : Type → Type → Type} (value : {K W : Type} → F K W) : F Nat Nat :=
  @value Nat Nat

private def allSchedClass (_ : Nat) : List (SyncCore.Sched.Class) :=
  [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.visible : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.edit : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.refs : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.background : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.pull : SyncCore.Sched.Class)]

private def printedSchedClass (_ : Nat) : List (SyncCore.Sched.Class) :=
  [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.visible : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.edit : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.refs : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.background : SyncCore.Sched.Class),
   (SyncCore.Sched.Class.pull : SyncCore.Sched.Class)]

private def allSchedOrder (_ : Nat) : List (SyncCore.Sched.Order) :=
  [(SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order),
   (SyncCore.Sched.Order.oldestFirst : SyncCore.Sched.Order),
   (SyncCore.Sched.Order.ranked : SyncCore.Sched.Order),
   (SyncCore.Sched.Order.table : SyncCore.Sched.Order)]

private def printedSchedOrder (_ : Nat) : List (SyncCore.Sched.Order) :=
  [(SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order),
   (SyncCore.Sched.Order.oldestFirst : SyncCore.Sched.Order),
   (SyncCore.Sched.Order.ranked : SyncCore.Sched.Order),
   (SyncCore.Sched.Order.table : SyncCore.Sched.Order)]

private def allSchedRequeue (_ : Nat) : List (SyncCore.Sched.Requeue) :=
  [(SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue),
   (SyncCore.Sched.Requeue.front : SyncCore.Sched.Requeue),
   (SyncCore.Sched.Requeue.back : SyncCore.Sched.Requeue),
   (SyncCore.Sched.Requeue.backIfShown : SyncCore.Sched.Requeue)]

private def printedSchedRequeue (_ : Nat) : List (SyncCore.Sched.Requeue) :=
  [(SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue),
   (SyncCore.Sched.Requeue.front : SyncCore.Sched.Requeue),
   (SyncCore.Sched.Requeue.back : SyncCore.Sched.Requeue),
   (SyncCore.Sched.Requeue.backIfShown : SyncCore.Sched.Requeue)]

private def allSchedOnDefinite (n : Nat) : List (SyncCore.Sched.OnDefinite) :=
  [(SyncCore.Sched.OnDefinite.reject : SyncCore.Sched.OnDefinite),
   (SyncCore.Sched.OnDefinite.pause n),
   (SyncCore.Sched.OnDefinite.pause (n+1)),
   (SyncCore.Sched.OnDefinite.retry : SyncCore.Sched.OnDefinite),
   (SyncCore.Sched.OnDefinite.rejectAndEnd : SyncCore.Sched.OnDefinite)]

private def printedSchedOnDefinite (n : Nat) : List (SyncCore.Sched.OnDefinite) :=
  [(SyncCore.Sched.OnDefinite.reject : SyncCore.Sched.OnDefinite),
   (SyncCore.Sched.OnDefinite.pause n),
   (SyncCore.Sched.OnDefinite.retry : SyncCore.Sched.OnDefinite),
   (SyncCore.Sched.OnDefinite.rejectAndEnd : SyncCore.Sched.OnDefinite)]

private def allSchedCancelRule (n : Nat) : List (SyncCore.Sched.CancelRule) :=
  [(SyncCore.Sched.CancelRule.never : SyncCore.Sched.CancelRule),
   (SyncCore.Sched.CancelRule.onUnwant n),
   (SyncCore.Sched.CancelRule.onUnwant (n+1)),
   (SyncCore.Sched.CancelRule.onSupersede : SyncCore.Sched.CancelRule),
   (SyncCore.Sched.CancelRule.preemptBelow : SyncCore.Sched.CancelRule)]

private def printedSchedCancelRule (n : Nat) : List (SyncCore.Sched.CancelRule) :=
  [(SyncCore.Sched.CancelRule.never : SyncCore.Sched.CancelRule),
   (SyncCore.Sched.CancelRule.onUnwant n),
   (SyncCore.Sched.CancelRule.onSupersede : SyncCore.Sched.CancelRule),
   (SyncCore.Sched.CancelRule.preemptBelow : SyncCore.Sched.CancelRule)]

private def allSchedLadder (n : Nat) : List (SyncCore.Sched.Ladder) :=
  [(SyncCore.Sched.Ladder.mk [n] (n+1)),
   (SyncCore.Sched.Ladder.mk [] (n+1)),
   (SyncCore.Sched.Ladder.mk [(n+1)] (n+1)),
   (SyncCore.Sched.Ladder.mk [n, n] (n+1)),
   (SyncCore.Sched.Ladder.mk [n] (n+2))]

private def printedSchedLadder (n : Nat) : List (SyncCore.Sched.Ladder) :=
  [(SyncCore.Sched.Ladder.mk [n] (n+1)),
   (SyncCore.Sched.Ladder.mk [] (n+1)),
   (SyncCore.Sched.Ladder.mk [n, (n+1), n] (n+1))]

private def allSchedPolicy (n : Nat) : List (SyncCore.Sched.Policy) :=
  [(SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.visible : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+2) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+3) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) false (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.oldestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.front : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+7)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.reject : SyncCore.Sched.OnDefinite) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+8)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.never : SyncCore.Sched.CancelRule) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+9) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) none (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+10), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) none (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+11)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) none (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) none true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+13)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) false (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true none),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+15)))]

private def printedSchedPolicy (n : Nat) : List (SyncCore.Sched.Policy) :=
  [(SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) true (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) (some ((n+9), (n+10))) (some (n+10)) (some (SyncCore.Sched.Ladder.mk [(n+11)] (n+12))) (some (n+12)) true (some (n+14))),
   (SyncCore.Sched.Policy.mk (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) (n+1) (n+2) false (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) (SyncCore.Sched.OnDefinite.pause (n+6)) (SyncCore.Sched.CancelRule.onUnwant (n+7)) (n+8) none none none none false none)]

private def allSchedQueued (n : Nat) : List (SyncCore.Sched.Queued Nat Nat) :=
  [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8)),
   (@SyncCore.Sched.Queued.mk Nat Nat (n+8) (n+8)),
   (@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+9))]

private def printedSchedQueued (n : Nat) : List (SyncCore.Sched.Queued Nat Nat) :=
  [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))]

private def allSchedStage (n : Nat) : List (SyncCore.Sched.Stage) :=
  [(SyncCore.Sched.Stage.at n),
   (SyncCore.Sched.Stage.at (n+1)),
   (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage)]

private def printedSchedStage (n : Nat) : List (SyncCore.Sched.Stage) :=
  [(SyncCore.Sched.Stage.at n),
   (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage)]

private def allSchedOutcome (n : Nat) : List (SyncCore.Sched.Outcome Nat) :=
  [(@SyncCore.Sched.Outcome.next Nat n),
   (@SyncCore.Sched.Outcome.next Nat (n+1)),
   (@SyncCore.Sched.Outcome.commit Nat : SyncCore.Sched.Outcome Nat),
   (@SyncCore.Sched.Outcome.done Nat : SyncCore.Sched.Outcome Nat),
   (@SyncCore.Sched.Outcome.again Nat (some (n+7)) true),
   (@SyncCore.Sched.Outcome.again Nat none true),
   (@SyncCore.Sched.Outcome.again Nat (some (n+8)) true),
   (@SyncCore.Sched.Outcome.again Nat (some (n+7)) false),
   (@SyncCore.Sched.Outcome.transient Nat : SyncCore.Sched.Outcome Nat),
   (@SyncCore.Sched.Outcome.definite Nat : SyncCore.Sched.Outcome Nat)]

private def printedSchedOutcome (n : Nat) : List (SyncCore.Sched.Outcome Nat) :=
  [(@SyncCore.Sched.Outcome.next Nat n),
   (@SyncCore.Sched.Outcome.commit Nat : SyncCore.Sched.Outcome Nat),
   (@SyncCore.Sched.Outcome.done Nat : SyncCore.Sched.Outcome Nat),
   (@SyncCore.Sched.Outcome.again Nat (some (n+7)) true),
   (@SyncCore.Sched.Outcome.again Nat none false),
   (@SyncCore.Sched.Outcome.transient Nat : SyncCore.Sched.Outcome Nat),
   (@SyncCore.Sched.Outcome.definite Nat : SyncCore.Sched.Outcome Nat)]

private def allSchedInput (n : Nat) : List (SyncCore.Sched.Input Nat Nat) :=
  [(@SyncCore.Sched.Input.want Nat Nat (n+7) (n+8)),
   (@SyncCore.Sched.Input.want Nat Nat (n+8) (n+8)),
   (@SyncCore.Sched.Input.want Nat Nat (n+7) (n+9)),
   (@SyncCore.Sched.Input.unwant Nat Nat (n+7)),
   (@SyncCore.Sched.Input.unwant Nat Nat (n+8)),
   (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk n) (SyncCore.Sched.Stage.at (n+1)) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk (n+1)) (SyncCore.Sched.Stage.at (n+1)) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk n) (SyncCore.Sched.Stage.at (n+2)) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk n) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk n) (SyncCore.Sched.Stage.at (n+1)) (@SyncCore.Sched.Outcome.next Nat (n+3))),
   (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk n) (SyncCore.Sched.Stage.at (n+1)) (@SyncCore.Sched.Outcome.commit Nat : SyncCore.Sched.Outcome Nat)),
   (@SyncCore.Sched.Input.timerFired Nat Nat (SyncCore.Token.mk n)),
   (@SyncCore.Sched.Input.timerFired Nat Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Sched.Input.hold Nat Nat (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) true),
   (@SyncCore.Sched.Input.hold Nat Nat (SyncCore.Sched.Class.visible : SyncCore.Sched.Class) true),
   (@SyncCore.Sched.Input.hold Nat Nat (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) false),
   (@SyncCore.Sched.Input.timer Nat Nat (n+7) (n+1)),
   (@SyncCore.Sched.Input.timer Nat Nat (n+8) (n+1)),
   (@SyncCore.Sched.Input.timer Nat Nat (n+7) (n+2)),
   (@SyncCore.Sched.Input.withdraw Nat Nat (n+7)),
   (@SyncCore.Sched.Input.withdraw Nat Nat (n+8)),
   (@SyncCore.Sched.Input.dropSlot Nat Nat (n+7)),
   (@SyncCore.Sched.Input.dropSlot Nat Nat (n+8)),
   (@SyncCore.Sched.Input.clearCooldown Nat Nat (n+7)),
   (@SyncCore.Sched.Input.clearCooldown Nat Nat (n+8))]

private def printedSchedInput (n : Nat) : List (SyncCore.Sched.Input Nat Nat) :=
  [(@SyncCore.Sched.Input.want Nat Nat (n+7) (n+8)),
   (@SyncCore.Sched.Input.unwant Nat Nat (n+7)),
   (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk n) (SyncCore.Sched.Stage.at (n+1)) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Input.timerFired Nat Nat (SyncCore.Token.mk n)),
   (@SyncCore.Sched.Input.hold Nat Nat (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) true),
   (@SyncCore.Sched.Input.hold Nat Nat (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) false),
   (@SyncCore.Sched.Input.timer Nat Nat (n+7) (n+1)),
   (@SyncCore.Sched.Input.withdraw Nat Nat (n+7)),
   (@SyncCore.Sched.Input.dropSlot Nat Nat (n+7)),
   (@SyncCore.Sched.Input.clearCooldown Nat Nat (n+7))]

private def allSchedEffect (n : Nat) : List (SyncCore.Sched.Effect Nat Nat) :=
  [(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+9) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) []),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+11))]),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11)), (@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]),
   (@SyncCore.Sched.Effect.advanced Nat Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (n+9)),
   (@SyncCore.Sched.Effect.advanced Nat Nat (SyncCore.Token.mk (n+1)) (SyncCore.Token.mk (n+1)) (n+9)),
   (@SyncCore.Sched.Effect.advanced Nat Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+2)) (n+9)),
   (@SyncCore.Sched.Effect.advanced Nat Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (n+10)),
   (@SyncCore.Sched.Effect.cancel Nat Nat (SyncCore.Token.mk n)),
   (@SyncCore.Sched.Effect.cancel Nat Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Sched.Effect.startTimer Nat Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Sched.Effect.startTimer Nat Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Sched.Effect.startTimer Nat Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Sched.Effect.ended Nat Nat (n+7) (n+8) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Effect.ended Nat Nat (n+8) (n+8) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Effect.ended Nat Nat (n+7) (n+9) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Effect.ended Nat Nat (n+7) (n+8) (@SyncCore.Sched.Outcome.next Nat (n+3))),
   (@SyncCore.Sched.Effect.ended Nat Nat (n+7) (n+8) (@SyncCore.Sched.Outcome.commit Nat : SyncCore.Sched.Outcome Nat)),
   (@SyncCore.Sched.Effect.fired Nat Nat (SyncCore.Token.mk n) (n+8)),
   (@SyncCore.Sched.Effect.fired Nat Nat (SyncCore.Token.mk (n+1)) (n+8)),
   (@SyncCore.Sched.Effect.fired Nat Nat (SyncCore.Token.mk n) (n+9))]

private def printedSchedEffect (n : Nat) : List (SyncCore.Sched.Effect Nat Nat) :=
  [(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) []),
   (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11)), (@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+11)), (@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]),
   (@SyncCore.Sched.Effect.advanced Nat Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (n+9)),
   (@SyncCore.Sched.Effect.cancel Nat Nat (SyncCore.Token.mk n)),
   (@SyncCore.Sched.Effect.startTimer Nat Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Sched.Effect.ended Nat Nat (n+7) (n+8) (@SyncCore.Sched.Outcome.next Nat (n+2))),
   (@SyncCore.Sched.Effect.fired Nat Nat (SyncCore.Token.mk n) (n+8))]

private def allSchedRunning (n : Nat) : List (SyncCore.Sched.Running Nat Nat) :=
  [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+9) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11)), (@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+5) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+6)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) false)]

private def printedSchedRunning (n : Nat) : List (SyncCore.Sched.Running Nat Nat) :=
  [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [] (n+4) (SyncCore.Sched.Stage.at (n+5)) false),
   (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11)), (@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+11)), (@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))] (n+4) (SyncCore.Sched.Stage.at (n+5)) true)]

private def allSchedWaiting (n : Nat) : List (SyncCore.Sched.Waiting Nat) :=
  [(@SyncCore.Sched.Waiting.mk Nat (n+7) (some (SyncCore.Token.mk (n+1))) (n+2) true),
   (@SyncCore.Sched.Waiting.mk Nat (n+8) (some (SyncCore.Token.mk (n+1))) (n+2) true),
   (@SyncCore.Sched.Waiting.mk Nat (n+7) none (n+2) true),
   (@SyncCore.Sched.Waiting.mk Nat (n+7) (some (SyncCore.Token.mk (n+2))) (n+2) true),
   (@SyncCore.Sched.Waiting.mk Nat (n+7) (some (SyncCore.Token.mk (n+1))) (n+3) true),
   (@SyncCore.Sched.Waiting.mk Nat (n+7) (some (SyncCore.Token.mk (n+1))) (n+2) false)]

private def printedSchedWaiting (n : Nat) : List (SyncCore.Sched.Waiting Nat) :=
  [(@SyncCore.Sched.Waiting.mk Nat (n+7) (some (SyncCore.Token.mk (n+1))) (n+2) true),
   (@SyncCore.Sched.Waiting.mk Nat (n+7) none (n+2) false)]

private def allSchedState (n : Nat) : List (SyncCore.Sched.State Nat Nat) :=
  [(@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+8) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8)), (@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+2)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true), (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+10) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true), (@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+4)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11)), ((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.visible : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class), (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+6))]

private def printedSchedState (n : Nat) : List (SyncCore.Sched.State Nat Nat) :=
  [(@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [] [] [] [] [] (n+5)),
   (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8)), (@SyncCore.Sched.Queued.mk Nat Nat (n+8) (n+8)), (@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true), (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+2)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true), (@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true), (@SyncCore.Sched.Waiting.mk Nat (n+10) (some (SyncCore.Token.mk (n+3))) (n+4) true), (@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11)), ((SyncCore.Token.mk (n+4)), (n+11)), ((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class), (SyncCore.Sched.Class.visible : SyncCore.Sched.Class), (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5))]

private def allSchedStepped (n : Nat) : List (SyncCore.Sched.Stepped Nat Nat) :=
  [(@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))])]),
   (@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))])]),
   (@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[]),
   (@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+2)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))])]),
   (@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))]), (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))])])]

private def printedSchedStepped (n : Nat) : List (SyncCore.Sched.Stepped Nat Nat) :=
  [(@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))])]),
   (@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[]),
   (@SyncCore.Sched.Stepped.mk Nat Nat (@SyncCore.Sched.State.mk Nat Nat [(@SyncCore.Sched.Queued.mk Nat Nat (n+7) (n+8))] [(@SyncCore.Sched.Running.mk Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))] (n+5) (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) true)] [(@SyncCore.Sched.Waiting.mk Nat (n+9) (some (SyncCore.Token.mk (n+3))) (n+4) true)] [((SyncCore.Token.mk (n+3)), (n+11))] [(SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class)] (n+5)) #[(@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))]), (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+2)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))]), (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk (n+1)) (n+9) (n+10) [(@SyncCore.Sched.Queued.mk Nat Nat (n+11) (n+12))])])]

attribute [local instance_reducible]
  Sched.State.queued
  Sched.State.busy
  Sched.State.backingOff
  Sched.State.failuresOf
  Sched.State.waitingBut
  Sched.State.ready
  Sched.State.nextWant
  Sched.State.started
  Sched.State.startAll
  Sched.State.start
  Sched.State.requeue
  Sched.State.waitingButJob
  Sched.State.covered
  Sched.State.enqueue
  Sched.State.superseding
  Sched.State.onWant
  Sched.State.onUnwant
  Sched.State.onDropSlot
  Sched.State.finish
  Sched.State.backOff
  Sched.State.again
  Sched.State.onDefinite
  Sched.State.onOutcome
  Sched.State.onAnswered
  Sched.State.onTimerFired
  Sched.State.apply
  Sched.State.step
  Sched.State.stepAll
  Sched.State.isHeld
  Sched.sameWait
  Sched.putBack

private def base : Sched.Policy :=
  ⟨.catchUp, 0, 2, true, .oldestFirst, .back, .reject, .never, 0, none, none, none, none, false, none⟩

private def policy (k : Nat) : Sched.Policy :=
  match k % 10 with
  | 1 => { base with order := .newestFirst, requeue := .front, cancel := .onSupersede, delay := 50, lease := some 70,
                     cooldown := some 90, onDefinite := .pause 30 }
  | 2 => { base with cls := .visible, group := 1, limit := 1, order := .ranked, cancel := .preemptBelow,
                     onDefinite := .retry, requeue := .keep }
  | 3 => { base with group := 1, idleOnly := true, order := .table, requeue := .backIfShown, onDefinite := .rejectAndEnd,
                     cancel := .onUnwant 5 }
  | _ => base

private def spec (keep persist slot : Bool) : Sched.Spec Nat Nat :=
  { policy := fun k _ => policy k, merge := fun a b => a * 100 + b, rank := fun _ w => w,
    covers := fun k w j v => k == j && w == v, keepWants := keep, sameSlot := fun a b => a / 10 == b / 10,
    wantsPersist := persist, sameWait := fun a b => slot && a / 10 == b / 10,
    batch := fun k _ ready => if k == 40 then ready.map (·.key) else [] }

@[noinline, nospecialize]
private def both (first second : Unit → String) : String :=
  let a := first ()
  let b := second ()
  if a == b then a else "differ " ++ a ++ " ~ " ++ b

private def pq (q : Sched.Queued Nat Nat) : String := s!"{q.key}:{q.want}"

private def pqs (l : List (Sched.Queued Nat Nat)) : String := "[" ++ ",".intercalate (l.map pq) ++ "]"

private def poq : Option (Sched.Queued Nat Nat) → String
  | some q => pq q
  | none => "none"

private def pstage : Sched.Stage → String
  | .at n => s!"a{n}"
  | .committing => "c"

private def prun (r : Sched.Running Nat Nat) : String :=
  s!"{r.token.n}:{r.key}:{r.want}+{pqs r.others}f{r.failures}{pstage r.stage}{if r.expired then "x" else ""}"

private def pw (w : Sched.Waiting Nat) : String :=
  let timer := match w.timer with | some t => toString t.n | none => "-"
  s!"{w.key}:{timer}f{w.failures}{if w.cooldown then "c" else ""}"

private def pws (l : List (Sched.Waiting Nat)) : String := "[" ++ ",".intercalate (l.map pw) ++ "]"

private def prs (l : List (Sched.Running Nat Nat)) : String := "[" ++ ",".intercalate (l.map prun) ++ "]"

private def po : Sched.Outcome Nat → String
  | .next n => s!"next{n}"
  | .commit => "commit"
  | .done => "done"
  | .again w keep => s!"again {w} {keep}"
  | .transient => "transient"
  | .definite => "definite"

private def pe : Sched.Effect Nat Nat → String
  | .send t k w others => s!"send({t.n},{k},{w},{pqs others})"
  | .advanced a b k => s!"advanced({a.n},{b.n},{k})"
  | .cancel t => s!"cancel({t.n})"
  | .startTimer t millis => s!"timer({t.n},{millis})"
  | .ended k w o => s!"ended({k},{w},{po o})"
  | .fired t k => s!"fired({t.n},{k})"

private def ps (s : Sched.State Nat Nat) : String :=
  let timers := ",".intercalate (s.timers.map fun e => s!"{e.1.n}:{e.2}")
  let held := ",".intercalate (s.held.map fun c => toString c.ctorIdx)
  s!"q{pqs s.queue} r{prs s.running} w{pws s.waiting} t[{timers}] h[{held}] n{s.nextToken}"

private def pst (s : Sched.Stepped Nat Nat) : String :=
  if s.effects.isEmpty then ps s.state else ps s.state ++ " > " ++ " ".intercalate (s.effects.toList.map pe)

private def mk (queue : List (Nat × Nat)) (running : List (Sched.Running Nat Nat)) (waiting : List (Sched.Waiting Nat))
    (n : Nat) : Sched.State Nat Nat :=
  ⟨queue.map fun p => ⟨p.1, p.2⟩, running, waiting, [], [], n + 15⟩

private def job (token key want : Nat) (stage : Sched.Stage := .at 0) (others : List (Sched.Queued Nat Nat) := [])
    (failures : Nat := 0) (expired : Bool := false) : Sched.Running Nat Nat :=
  ⟨⟨token⟩, key, want, others, failures, stage, expired⟩

private def wait (key : Nat) (timer : Option Nat) (failures : Nat) (cooldown : Bool := false) : Sched.Waiting Nat :=
  ⟨key, timer.map Token.mk, failures, cooldown⟩

private def mixed (n : Nat) : Sched.State Nat Nat :=
  { mk [(10, 3), (21, 4), (32, 1), (43, 2)]
      [job 1 11 7, job 2 52 9 .committing [⟨60, 8⟩] 2, job 3 70 4 (.at 1) [] 1 true]
      [wait 21 (some 4) 3, wait 33 none 1, wait 80 (some 6) 0 true] n with timers := [(⟨8⟩, 90)] }

@[noinline, nospecialize]
private def readers
    (token : {K W : Type} → Sched.State K W → Token)
    (queued : {K W : Type} → [DecidableEq K] → Sched.State K W → K → Bool)
    (isHeld : {K W : Type} → Sched.State K W → Sched.Class → Bool)
    (policyOf : {K W : Type} → Sched.Spec K W → Sched.Queued K W → Sched.Policy)
    (runningPolicy : {K W : Type} → Sched.Spec K W → Sched.Running K W → Sched.Policy)
    (sameWait : {K W : Type} → [DecidableEq K] → Sched.Spec K W → K → K → Bool)
    (busy : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → Bool)
    (backingOff : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → Bool)
    (failuresOf : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → Nat)
    (waitingBut : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → List (Sched.Waiting K))
    (inFlight : {K W : Type} → Sched.Spec K W → Sched.State K W → Nat → Nat)
    (members : {K W : Type} → Sched.Running K W → List (Sched.Queued K W))
    (foreground : {K W : Type} → Sched.Spec K W → Sched.State K W → Nat → Bool)
    (n : Nat) : String :=
  let sp := spec false false true
  let s := mixed n
  let show3 (p : Sched.Policy) := s!"{p.cls.ctorIdx}/{p.group}/{p.order.ctorIdx}"
  let second := job 2 52 9 .committing [⟨60, 8⟩] 2
  let policies := [show3 (policyOf sp ⟨21, 4⟩), show3 (policyOf sp ⟨32, 1⟩), show3 (policyOf sp ⟨43, 2⟩),
    show3 (runningPolicy sp second)]
  let held := { s with held := [.visible] }
  let fore := [foreground sp s 0, foreground sp s 1, foreground sp (mk [(43, 2)] [] [] n) 1,
    foreground sp (mk [] [second] [] n) 1, foreground sp (mk [] [second] [] n) 0]
  s!"{(token s).n} {[queued s 10, queued s 11]} {[isHeld s .catchUp, isHeld held .visible]} {policies}" ++
    s!" {[sameWait sp 10 11, sameWait sp 10 21]} {[busy sp s 10, busy sp s 60, busy sp s 90]}" ++
    s!" {[backingOff sp s 21, backingOff sp s 33, backingOff sp s 29]}" ++
    s!" {[failuresOf sp s 23, failuresOf sp s 33, failuresOf sp s 99]} {pws (waitingBut sp s 22)}" ++
    s!" {[inFlight sp s 0, inFlight sp s 1, inFlight sp s 2]} {pqs (members second)} {fore}"

@[noinline, nospecialize]
private def choosers
    (ready : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Queued K W → Bool)
    (pick : {K W : Type} → Sched.Spec K W → Sched.Order → List (Sched.Queued K W) → Option (Sched.Queued K W))
    (nextWant : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Option (Sched.Queued K W))
    (n : Nat) : String :=
  let sp := spec false false true
  let s := mixed n
  let readiness := [ready sp s ⟨10, 3⟩, ready sp s ⟨21, 4⟩, ready sp s ⟨32, 1⟩, ready sp s ⟨43, 2⟩,
    ready sp s ⟨90, 5⟩, ready sp { s with held := [.catchUp] } ⟨90, 5⟩]
  let cands : List (Sched.Queued Nat Nat) := [⟨1, n⟩, ⟨2, 2⟩, ⟨3, 8⟩, ⟨4, 2⟩]
  let picks := [Sched.Order.oldestFirst, .newestFirst, .table, .ranked].map (fun o => poq (pick sp o cands)) ++
    [poq (pick sp .table [])]
  let free := { s with running := [job 3 70 4 (.at 1) [] 1 true], waiting := [] }
  let nexts := [poq (nextWant sp s), poq (nextWant sp free), poq (nextWant sp (mk [(21, 4), (32, 1)] [] [] n))]
  s!"{readiness} {picks} {nexts}"

@[noinline, nospecialize]
private def starters
    (started : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Queued K W → Sched.Stepped K W)
    (startAll : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Nat → Sched.Stepped K W)
    (start : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Stepped K W)
    (n : Nat) : String :=
  let batched := mk [(40, 6), (21, 4), (10, 3)] [] [wait 21 none 2, wait 40 none 1] n
  let two := mk [(21, 4), (32, 1)] [] [] n
  let leased := mk [(21, 4)] [] [] n
  let run := fun (_ : Unit) =>
      " ; ".intercalate [pst (started (spec false false true) batched ⟨40, 6⟩),
        pst (started (spec true false true) batched ⟨40, 6⟩),
        pst (started (spec false false true) leased ⟨21, 4⟩),
        pst (startAll (spec false false true) two 0), pst (startAll (spec false false true) two 1),
        pst (start (spec false false true) two)]
  both run run

@[noinline, nospecialize]
private def requeuers
    (putBack : {K W : Type} → [DecidableEq K] → Sched.Spec K W → List (Sched.Queued K W) → Sched.Queued K W → Bool →
      List (Sched.Queued K W))
    (requeue : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Running K W → Sched.State K W)
    (waitingButJob : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Running K W →
      List (Sched.Waiting K))
    (n : Nat) : String :=
  let sp := spec false false true
  let queue : List (Sched.Queued Nat Nat) := [⟨10, 1⟩, ⟨20, 2⟩]
  let old := mk [(90, 1)] [] [] n
  let jobs := [10, 11, 12, 13].map fun key => job 1 key n (.at 0) [⟨80, 6⟩]
  let back (keep persist : Bool) (key : Nat) :=
    pqs (requeue (spec keep persist true) old (jobs.getD (key - 10) (job 1 key n))).queue
  let waits := mk [] [] [wait 15 none 1, wait 25 (some 3) 2, wait 85 none 4] n
  let run := fun (_ : Unit) =>
      " ".intercalate [pqs (putBack sp queue ⟨20, 3⟩ true), pqs (putBack sp queue ⟨30, 3⟩ true),
        pqs (putBack sp queue ⟨30, 3⟩ false), back false false 10, back false false 11, back false false 12,
        back true false 12, back false true 12, back false false 13,
        pws (waitingButJob sp waits (job 1 10 n (.at 0) [⟨80, 6⟩]))]
  both run run

@[noinline, nospecialize]
private def wanters
    (covered : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → W → Bool)
    (enqueue : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → W → Sched.Stepped K W)
    (superseding : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → W →
      Option (Sched.Running K W))
    (drop : {K W : Type} → Sched.State K W → Token → Sched.State K W)
    (onWant : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → W → Sched.Stepped K W)
    (n : Nat) : String :=
  let sp := spec false false true
  let loose := spec false false false
  let held := mk [(10, 3)] [job 1 11 7] [] n
  let pair := mk [(10, 3), (20, 4)] [] [] n
  let delayed := mk [(11, 3), (20, 4)] [] [] n
  let waits := mk [] [] [wait 40 none 2, wait 50 (some 9) 1] n
  let busy := mk [] [job 1 12 2 .committing, job 2 13 9] [] n
  let ranked := mk [] [job 2 13 9, job 3 14 4] [] n
  let single := mk [] [job 2 13 9] [] n
  let idle := mk [] [] [] n
  let token (r : Option (Sched.Running Nat Nat)) := match r with | some r => toString r.token.n | none => "-"
  let chosen := [token (superseding sp busy 11 n), token (superseding loose ranked 12 6),
    token (superseding loose ranked 12 10), token (superseding sp ranked 12 1), token (superseding sp busy 10 n)]
  let run := fun (_ : Unit) =>
      " ; ".intercalate [s!"{[covered sp held 11 7, covered sp held 10 3, covered sp held 10 7]}",
        pst (enqueue sp pair 10 n), pst (enqueue sp pair 30 n), pst (enqueue sp delayed 11 n),
        pst (enqueue sp waits 41 n), pst (enqueue sp waits 51 n), s!"{chosen}", ps (drop ranked ⟨2⟩),
        pst (onWant sp held 11 7), pst (onWant sp single 11 n),
        pst (onWant loose single 12 6), pst (onWant sp idle 10 n)]
  both run run

@[noinline, nospecialize]
private def leavers
    (onUnwant : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → Sched.Stepped K W)
    (onDropSlot : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → K → Sched.Stepped K W)
    (onHold : {K W : Type} → Sched.State K W → Sched.Class → Bool → Sched.Stepped K W)
    (onTimer : {K W : Type} → Sched.State K W → K → Nat → Sched.Stepped K W)
    (n : Nat) : String :=
  let sp := spec false false true
  let s := mk [(10, 3), (20, 4)] [job 1 10 1, job 2 11 2, job 3 12 3 .committing] [wait 15 (some 3) 1, wait 16 none 2] n
  let slots := mk [] [job 2 11 2] [wait 15 (some 3) 1, wait 17 (some 4) 0 true, wait 25 none 1] n
  let held := { mk [] [] [] n with held := [.catchUp] }
  let steady := mk [] [job 1 10 1] [] n
  let committing := mk [] [job 3 12 3 .committing] [] n
  let idle := mk [] [] [] n
  let run := fun (_ : Unit) =>
      " ; ".intercalate [pst (onUnwant sp s 10), pst (onUnwant (spec true false true) s 10), pst (onUnwant sp s 11),
        pst (onUnwant sp s 12), pst (onUnwant sp s 99), pst (onDropSlot sp slots 10),
        pst (onDropSlot sp steady 12), pst (onDropSlot sp committing 10),
        pst (onDropSlot sp slots 90), pst (onHold held .visible true), pst (onHold held .catchUp true),
        pst (onHold held .catchUp false), pst (onTimer idle 10 40)]
  both run run

private def ending (key n : Nat) : Sched.Running Nat Nat := job 2 key n (.at 0) [⟨80, 6⟩] 2

private def endState (key n : Nat) : Sched.State Nat Nat :=
  mk [(30, 1)] [ending key n] [wait 11 none 9, wait 25 none 1] n

@[noinline, nospecialize]
private def finishers
    (advance : {K W : Type} → Sched.State K W → Sched.Running K W → Sched.Stage → Sched.Stepped K W)
    (finish : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Running K W → Sched.Outcome W →
      Sched.Stepped K W)
    (backOff : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Running K W → Sched.Stepped K W)
    (again : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Running K W → Option W → Bool →
      Sched.Stepped K W)
    (n : Nat) : String :=
  let sp := spec false false true
  let s := mk [(10, 9), (80, 1), (30, 2)] [job 2 10 n (.at 0) [⟨80, 6⟩], job 4 11 n]
    [wait 15 (some 3) 1, wait 16 none 2, wait 85 none 1, wait 25 none 1] n
  let first := job 2 10 n (.at 0) [⟨80, 6⟩]
  let second := job 4 11 n
  let ten := endState 10 n
  let eleven := endState 11 n
  let late := job 2 10 n (.at 0) [] 30
  let lateState := mk [] [late] [] n
  let jobTen := ending 10 n
  let jobEleven := ending 11 n
  let run := fun (_ : Unit) =>
      " ; ".intercalate [pst (advance s second .committing), pst (finish sp s first .done),
        pst (finish (spec true false true) s first .done), pst (finish (spec true true true) s first .done),
        pst (finish sp s second .done), pst (backOff sp ten jobTen),
        pst (backOff sp eleven jobEleven),
        pst (backOff sp lateState late),
        pst (again sp ten jobTen (some 7) false), pst (again sp ten jobTen none true)]
  both run run

@[noinline, nospecialize]
private def answerers
    (onDefinite : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Running K W → Sched.Stepped K W)
    (onOutcome : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Running K W →
      Sched.Outcome W → Sched.Stepped K W)
    (onAnswered : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Token → Sched.Stage →
      Sched.Outcome W → Sched.Stepped K W)
    (n : Nat) : String :=
  let sp := spec false false true
  let states := [10, 11, 12, 13].map fun key => (endState key n, ending key n)
  let ten := endState 10 n
  let jobTen := ending 10 n
  let definite (key : Nat) :=
    let pair := states.getD (key - 10) (ten, jobTen)
    pst (onDefinite sp pair.1 pair.2)
  let outcome (o : Sched.Outcome Nat) := pst (onOutcome sp ten jobTen o)
  let answer (token : Nat) (stage : Sched.Stage) := pst (onAnswered sp ten ⟨token⟩ stage .done)
  let run := fun (_ : Unit) =>
      " ; ".intercalate [definite 10, definite 11, definite 12, definite 13, outcome (.next 3), outcome .commit,
        outcome .done, outcome (.again (some 7) false), outcome .transient, outcome .definite, answer 2 (.at 0),
        answer 2 .committing, answer 7 (.at 0)]
  both run run

@[noinline, nospecialize]
private def timers
    (onTimerFired : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Token → Sched.Stepped K W)
    (n : Nat) : String :=
  let s := { mk [(40, 1)] [job 6 11 1, job 7 10 2]
      [wait 15 (some 3) 1, wait 25 (some 3) 0 true, wait 40 (some 3) 2, wait 50 none 4] n with timers := [(⟨8⟩, 90)] }
  let fire (keep : Bool) (t : Nat) := pst (onTimerFired (spec keep false true) s ⟨t⟩)
  let run := fun (_ : Unit) =>
      " ; ".intercalate [fire false 3, fire true 3, fire false 8, fire false 6, fire false 7, fire false 99]
  both run run

@[noinline, nospecialize]
private def drivers
    (initial : {K W : Type} → Sched.State K W)
    (none : {K W : Type} → Sched.State K W → Sched.Stepped K W)
    (andThen : {K W : Type} → Sched.Stepped K W → (Sched.State K W → Sched.Stepped K W) → Sched.Stepped K W)
    (apply : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Input K W → Sched.Stepped K W)
    (step : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → Sched.Input K W → Sched.Stepped K W)
    (stepAll : {K W : Type} → [DecidableEq K] → Sched.Spec K W → Sched.State K W → List (Sched.Input K W) →
      Sched.Stepped K W)
    (n : Nat) : String :=
  let sp := spec false false true
  let empty := mk [] [] [] n
  let one := mk [(10, 5)] [] [] n
  let cooled := mk [] [] [wait 15 (some 3) 0 true, wait 16 Option.none 1, wait 25 Option.none 0 true] n
  let next := fun (s : Sched.State Nat Nat) =>
    (⟨{ s with nextToken := s.nextToken + 1 }, #[.cancel ⟨2⟩]⟩ : Sched.Stepped Nat Nat)
  let pair := mk [(10, 5), (20, 6)] [] [] n
  let leased := mk [] [job 2 11 2] [] n
  let start : Sched.Stepped Nat Nat := ⟨empty, #[.cancel ⟨1⟩]⟩
  let applied (s : Sched.State Nat Nat) (i : Sched.Input Nat Nat) := pst (apply sp s i)
  let run := fun (_ : Unit) =>
      " ; ".intercalate [ps (initial : Sched.State Nat Nat), pst (none empty), pst (andThen start next),
        applied empty (.want 10 n), applied one (.unwant 10), applied empty (.answered ⟨9⟩ (.at 0) .done),
        applied empty (.timerFired ⟨9⟩), applied empty (.hold .visible true), applied empty (.timer 10 40),
        applied pair (.withdraw 10), applied leased (.dropSlot 10),
        applied cooled (.clearCooldown 10), pst (step sp empty (.want 10 n)),
        pst (stepAll sp empty [.want 10 n, .want 20 6, .want 30 7])]
  both run run


private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "read" => return readers @Sched.State.token @Sched.State.queued @Sched.State.isHeld @Sched.policyOf @Sched.runningPolicy @Sched.sameWait @Sched.State.busy @Sched.State.backingOff @Sched.State.failuresOf @Sched.State.waitingBut @Sched.State.inFlight @Sched.Running.members @Sched.State.foreground n
  | "choose" => return choosers @Sched.State.ready @Sched.pick @Sched.State.nextWant n
  | "start" => return starters @Sched.State.started @Sched.State.startAll @Sched.State.start n
  | "requeue" => return requeuers @Sched.putBack @Sched.State.requeue @Sched.State.waitingButJob n
  | "want" => return wanters @Sched.State.covered @Sched.State.enqueue @Sched.State.superseding @Sched.State.drop @Sched.State.onWant n
  | "leave" => return leavers @Sched.State.onUnwant @Sched.State.onDropSlot @Sched.State.onHold @Sched.State.onTimer n
  | "finish" => return finishers @Sched.State.advance @Sched.State.finish @Sched.State.backOff @Sched.State.again n
  | "answer" => return answerers @Sched.State.onDefinite @Sched.State.onOutcome @Sched.State.onAnswered n
  | "timer" => return timers @Sched.State.onTimerFired n
  | "drive" => return drivers @Sched.initial @Sched.Stepped.none @Sched.Stepped.andThen @Sched.State.apply @Sched.State.step @Sched.State.stepAll n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Sched.Class"] => return agree (table @SyncCore.Sched.instDecidableEqClass (allSchedClass n) (allSchedClass m)) []
  | ["repr", "Sched.Class"] => let xs := printedSchedClass n; return agree (shows @SyncCore.Sched.instReprClass.repr xs) [showsAt (@SyncCore.Sched.instReprClass).reprPrec 0 xs]
  | ["argument", "Sched.Class"] => return showsAt @SyncCore.Sched.instReprClass.repr 1024 (printedSchedClass n)
  | ["match", "Sched.Class"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.Class.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Class.ctorIdx)
        (@SyncCore.Sched.Class.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) rfl (PULift.up "catchUp"),
      dispatch (Args := SyncCore.Sched.Class.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Class.ctorIdx)
        (@SyncCore.Sched.Class.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Sched.Class.visible : SyncCore.Sched.Class) rfl (PULift.up "visible"),
      dispatch (Args := SyncCore.Sched.Class.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Class.ctorIdx)
        (@SyncCore.Sched.Class.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Sched.Class.edit : SyncCore.Sched.Class) rfl (PULift.up "edit"),
      dispatch (Args := SyncCore.Sched.Class.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Class.ctorIdx)
        (@SyncCore.Sched.Class.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Sched.Class.refs : SyncCore.Sched.Class) rfl (PULift.up "refs"),
      dispatch (Args := SyncCore.Sched.Class.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Class.ctorIdx)
        (@SyncCore.Sched.Class.ctorElim  (motive := fun _ => String)) 4 (SyncCore.Sched.Class.background : SyncCore.Sched.Class) rfl (PULift.up "background"),
      dispatch (Args := SyncCore.Sched.Class.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Class.ctorIdx)
        (@SyncCore.Sched.Class.ctorElim  (motive := fun _ => String)) 5 (SyncCore.Sched.Class.pull : SyncCore.Sched.Class) rfl (PULift.up "pull")]
  | ["default", "Sched.Class"] => return shows (@SyncCore.Sched.instReprClass).reprPrec [(@SyncCore.Sched.instInhabitedClass).default, @SyncCore.Sched.instInhabitedClass.default]
  | ["eq", "Sched.Order"] => return agree (table @SyncCore.Sched.instDecidableEqOrder (allSchedOrder n) (allSchedOrder m)) []
  | ["repr", "Sched.Order"] => let xs := printedSchedOrder n; return agree (shows @SyncCore.Sched.instReprOrder.repr xs) [showsAt (@SyncCore.Sched.instReprOrder).reprPrec 0 xs]
  | ["argument", "Sched.Order"] => return showsAt @SyncCore.Sched.instReprOrder.repr 1024 (printedSchedOrder n)
  | ["match", "Sched.Order"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.Order.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Order.ctorIdx)
        (@SyncCore.Sched.Order.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Sched.Order.newestFirst : SyncCore.Sched.Order) rfl (PULift.up "newestFirst"),
      dispatch (Args := SyncCore.Sched.Order.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Order.ctorIdx)
        (@SyncCore.Sched.Order.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Sched.Order.oldestFirst : SyncCore.Sched.Order) rfl (PULift.up "oldestFirst"),
      dispatch (Args := SyncCore.Sched.Order.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Order.ctorIdx)
        (@SyncCore.Sched.Order.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Sched.Order.ranked : SyncCore.Sched.Order) rfl (PULift.up "ranked"),
      dispatch (Args := SyncCore.Sched.Order.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Order.ctorIdx)
        (@SyncCore.Sched.Order.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Sched.Order.table : SyncCore.Sched.Order) rfl (PULift.up "table")]
  | ["default", "Sched.Order"] => return shows (@SyncCore.Sched.instReprOrder).reprPrec [(@SyncCore.Sched.instInhabitedOrder).default, @SyncCore.Sched.instInhabitedOrder.default]
  | ["eq", "Sched.Requeue"] => return agree (table @SyncCore.Sched.instDecidableEqRequeue (allSchedRequeue n) (allSchedRequeue m)) []
  | ["repr", "Sched.Requeue"] => let xs := printedSchedRequeue n; return agree (shows @SyncCore.Sched.instReprRequeue.repr xs) [showsAt (@SyncCore.Sched.instReprRequeue).reprPrec 0 xs]
  | ["argument", "Sched.Requeue"] => return showsAt @SyncCore.Sched.instReprRequeue.repr 1024 (printedSchedRequeue n)
  | ["match", "Sched.Requeue"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.Requeue.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Requeue.ctorIdx)
        (@SyncCore.Sched.Requeue.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Sched.Requeue.keep : SyncCore.Sched.Requeue) rfl (PULift.up "keep"),
      dispatch (Args := SyncCore.Sched.Requeue.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Requeue.ctorIdx)
        (@SyncCore.Sched.Requeue.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Sched.Requeue.front : SyncCore.Sched.Requeue) rfl (PULift.up "front"),
      dispatch (Args := SyncCore.Sched.Requeue.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Requeue.ctorIdx)
        (@SyncCore.Sched.Requeue.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Sched.Requeue.back : SyncCore.Sched.Requeue) rfl (PULift.up "back"),
      dispatch (Args := SyncCore.Sched.Requeue.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Requeue.ctorIdx)
        (@SyncCore.Sched.Requeue.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Sched.Requeue.backIfShown : SyncCore.Sched.Requeue) rfl (PULift.up "backIfShown")]
  | ["default", "Sched.Requeue"] => return shows (@SyncCore.Sched.instReprRequeue).reprPrec [(@SyncCore.Sched.instInhabitedRequeue).default, @SyncCore.Sched.instInhabitedRequeue.default]
  | ["eq", "Sched.OnDefinite"] => return agree (table @SyncCore.Sched.instDecidableEqOnDefinite (allSchedOnDefinite n) (allSchedOnDefinite m)) [table @SyncCore.Sched.instDecidableEqOnDefinite.decEq (allSchedOnDefinite n) (allSchedOnDefinite m)]
  | ["repr", "Sched.OnDefinite"] => let xs := printedSchedOnDefinite n; return agree (shows @SyncCore.Sched.instReprOnDefinite.repr xs) [showsAt (@SyncCore.Sched.instReprOnDefinite).reprPrec 0 xs]
  | ["argument", "Sched.OnDefinite"] => return showsAt @SyncCore.Sched.instReprOnDefinite.repr 1024 (printedSchedOnDefinite n)
  | ["match", "Sched.OnDefinite"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.OnDefinite.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.OnDefinite.ctorIdx)
        (@SyncCore.Sched.OnDefinite.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Sched.OnDefinite.reject : SyncCore.Sched.OnDefinite) rfl (PULift.up "reject"),
      dispatch (Args := SyncCore.Sched.OnDefinite.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.OnDefinite.ctorIdx)
        (@SyncCore.Sched.OnDefinite.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Sched.OnDefinite.pause n) rfl (PULift.up fun _ => "pause"),
      dispatch (Args := SyncCore.Sched.OnDefinite.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.OnDefinite.ctorIdx)
        (@SyncCore.Sched.OnDefinite.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Sched.OnDefinite.retry : SyncCore.Sched.OnDefinite) rfl (PULift.up "retry"),
      dispatch (Args := SyncCore.Sched.OnDefinite.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.OnDefinite.ctorIdx)
        (@SyncCore.Sched.OnDefinite.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Sched.OnDefinite.rejectAndEnd : SyncCore.Sched.OnDefinite) rfl (PULift.up "rejectAndEnd")]
  | ["default", "Sched.OnDefinite"] => return shows (@SyncCore.Sched.instReprOnDefinite).reprPrec [(@SyncCore.Sched.instInhabitedOnDefinite).default, @SyncCore.Sched.instInhabitedOnDefinite.default]
  | ["eq", "Sched.CancelRule"] => return agree (table @SyncCore.Sched.instDecidableEqCancelRule (allSchedCancelRule n) (allSchedCancelRule m)) [table @SyncCore.Sched.instDecidableEqCancelRule.decEq (allSchedCancelRule n) (allSchedCancelRule m)]
  | ["repr", "Sched.CancelRule"] => let xs := printedSchedCancelRule n; return agree (shows @SyncCore.Sched.instReprCancelRule.repr xs) [showsAt (@SyncCore.Sched.instReprCancelRule).reprPrec 0 xs]
  | ["argument", "Sched.CancelRule"] => return showsAt @SyncCore.Sched.instReprCancelRule.repr 1024 (printedSchedCancelRule n)
  | ["match", "Sched.CancelRule"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.CancelRule.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.CancelRule.ctorIdx)
        (@SyncCore.Sched.CancelRule.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Sched.CancelRule.never : SyncCore.Sched.CancelRule) rfl (PULift.up "never"),
      dispatch (Args := SyncCore.Sched.CancelRule.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.CancelRule.ctorIdx)
        (@SyncCore.Sched.CancelRule.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Sched.CancelRule.onUnwant n) rfl (PULift.up fun _ => "onUnwant"),
      dispatch (Args := SyncCore.Sched.CancelRule.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.CancelRule.ctorIdx)
        (@SyncCore.Sched.CancelRule.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Sched.CancelRule.onSupersede : SyncCore.Sched.CancelRule) rfl (PULift.up "onSupersede"),
      dispatch (Args := SyncCore.Sched.CancelRule.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.CancelRule.ctorIdx)
        (@SyncCore.Sched.CancelRule.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Sched.CancelRule.preemptBelow : SyncCore.Sched.CancelRule) rfl (PULift.up "preemptBelow")]
  | ["default", "Sched.CancelRule"] => return shows (@SyncCore.Sched.instReprCancelRule).reprPrec [(@SyncCore.Sched.instInhabitedCancelRule).default, @SyncCore.Sched.instInhabitedCancelRule.default]
  | ["eq", "Sched.Ladder"] => return agree (table @SyncCore.Sched.instDecidableEqLadder (allSchedLadder n) (allSchedLadder m)) [table @SyncCore.Sched.instDecidableEqLadder.decEq (allSchedLadder n) (allSchedLadder m)]
  | ["repr", "Sched.Ladder"] => let xs := printedSchedLadder n; return agree (shows @SyncCore.Sched.instReprLadder.repr xs) [showsAt (@SyncCore.Sched.instReprLadder).reprPrec 0 xs]
  | ["argument", "Sched.Ladder"] => return showsAt @SyncCore.Sched.instReprLadder.repr 1024 (printedSchedLadder n)
  | ["default", "Sched.Ladder"] => return shows (@SyncCore.Sched.instReprLadder).reprPrec [(@SyncCore.Sched.instInhabitedLadder).default, @SyncCore.Sched.instInhabitedLadder.default]
  | ["eq", "Sched.Policy"] => return agree (table @SyncCore.Sched.instDecidableEqPolicy (allSchedPolicy n) (allSchedPolicy m)) [table @SyncCore.Sched.instDecidableEqPolicy.decEq (allSchedPolicy n) (allSchedPolicy m)]
  | ["repr", "Sched.Policy"] => let xs := printedSchedPolicy n; return agree (shows @SyncCore.Sched.instReprPolicy.repr xs) [showsAt (@SyncCore.Sched.instReprPolicy).reprPrec 0 xs]
  | ["argument", "Sched.Policy"] => return showsAt @SyncCore.Sched.instReprPolicy.repr 1024 (printedSchedPolicy n)
  | ["default", "Sched.Policy"] => return shows (@SyncCore.Sched.instReprPolicy).reprPrec [(@SyncCore.Sched.instInhabitedPolicy).default, @SyncCore.Sched.instInhabitedPolicy.default]
  | ["eq", "Sched.Queued"] => return agree (tableQ (F := SyncCore.Sched.Queued) @SyncCore.Sched.instDecidableEqQueued (allSchedQueued n) (allSchedQueued m)) [tableQ (F := SyncCore.Sched.Queued) @SyncCore.Sched.instDecidableEqQueued.decEq (allSchedQueued n) (allSchedQueued m)]
  | ["repr", "Sched.Queued"] => let xs := printedSchedQueued n; return agree (showsR (F := SyncCore.Sched.Queued) @SyncCore.Sched.instReprQueued.repr xs) [showsS (F := SyncCore.Sched.Queued) @SyncCore.Sched.instReprQueued xs]
  | ["argument", "Sched.Queued"] => return showsAtQ (F := SyncCore.Sched.Queued) @SyncCore.Sched.instReprQueued.repr 1024 (printedSchedQueued n)
  | ["eq", "Sched.Stage"] => return agree (table @SyncCore.Sched.instDecidableEqStage (allSchedStage n) (allSchedStage m)) [table @SyncCore.Sched.instDecidableEqStage.decEq (allSchedStage n) (allSchedStage m)]
  | ["repr", "Sched.Stage"] => let xs := printedSchedStage n; return agree (shows @SyncCore.Sched.instReprStage.repr xs) [showsAt (@SyncCore.Sched.instReprStage).reprPrec 0 xs]
  | ["argument", "Sched.Stage"] => return showsAt @SyncCore.Sched.instReprStage.repr 1024 (printedSchedStage n)
  | ["match", "Sched.Stage"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.Stage.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Stage.ctorIdx)
        (@SyncCore.Sched.Stage.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Sched.Stage.at n) rfl (PULift.up fun _ => "at"),
      dispatch (Args := SyncCore.Sched.Stage.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Sched.Stage.ctorIdx)
        (@SyncCore.Sched.Stage.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Sched.Stage.committing : SyncCore.Sched.Stage) rfl (PULift.up "committing")]
  | ["default", "Sched.Stage"] => return shows (@SyncCore.Sched.instReprStage).reprPrec [(@SyncCore.Sched.instInhabitedStage).default, @SyncCore.Sched.instInhabitedStage.default]
  | ["eq", "Sched.Outcome"] => return agree (tableP (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instDecidableEqOutcome (allSchedOutcome n) (allSchedOutcome m)) [tableP (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instDecidableEqOutcome.decEq (allSchedOutcome n) (allSchedOutcome m)]
  | ["repr", "Sched.Outcome"] => let xs := printedSchedOutcome n; return agree (showsP (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instReprOutcome.repr xs) [showsQ (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instReprOutcome xs]
  | ["argument", "Sched.Outcome"] => return showsAtP (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instReprOutcome.repr 1024 (printedSchedOutcome n)
  | ["match", "Sched.Outcome"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.Outcome.ctorElimType (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Outcome.ctorIdx)
        (@SyncCore.Sched.Outcome.ctorElim (W := Nat) (motive := fun _ => String)) 0 (@SyncCore.Sched.Outcome.next Nat n) rfl (PULift.up fun _ => "next"),
      dispatch (Args := SyncCore.Sched.Outcome.ctorElimType (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Outcome.ctorIdx)
        (@SyncCore.Sched.Outcome.ctorElim (W := Nat) (motive := fun _ => String)) 1 (@SyncCore.Sched.Outcome.commit Nat : SyncCore.Sched.Outcome Nat) rfl (PULift.up "commit"),
      dispatch (Args := SyncCore.Sched.Outcome.ctorElimType (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Outcome.ctorIdx)
        (@SyncCore.Sched.Outcome.ctorElim (W := Nat) (motive := fun _ => String)) 2 (@SyncCore.Sched.Outcome.done Nat : SyncCore.Sched.Outcome Nat) rfl (PULift.up "done"),
      dispatch (Args := SyncCore.Sched.Outcome.ctorElimType (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Outcome.ctorIdx)
        (@SyncCore.Sched.Outcome.ctorElim (W := Nat) (motive := fun _ => String)) 3 (@SyncCore.Sched.Outcome.again Nat (some (n+7)) true) rfl (PULift.up fun _ _ => "again"),
      dispatch (Args := SyncCore.Sched.Outcome.ctorElimType (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Outcome.ctorIdx)
        (@SyncCore.Sched.Outcome.ctorElim (W := Nat) (motive := fun _ => String)) 4 (@SyncCore.Sched.Outcome.transient Nat : SyncCore.Sched.Outcome Nat) rfl (PULift.up "transient"),
      dispatch (Args := SyncCore.Sched.Outcome.ctorElimType (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Outcome.ctorIdx)
        (@SyncCore.Sched.Outcome.ctorElim (W := Nat) (motive := fun _ => String)) 5 (@SyncCore.Sched.Outcome.definite Nat : SyncCore.Sched.Outcome Nat) rfl (PULift.up "definite")]
  | ["default", "Sched.Outcome"] => return showsQ (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instReprOutcome [inhabitedP (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instInhabitedOutcome, defaultP (F := SyncCore.Sched.Outcome) @SyncCore.Sched.instInhabitedOutcome.default]
  | ["eq", "Sched.Input"] => return agree (tableQ (F := SyncCore.Sched.Input) @SyncCore.Sched.instDecidableEqInput (allSchedInput n) (allSchedInput m)) [tableQ (F := SyncCore.Sched.Input) @SyncCore.Sched.instDecidableEqInput.decEq (allSchedInput n) (allSchedInput m)]
  | ["repr", "Sched.Input"] => let xs := printedSchedInput n; return agree (showsR (F := SyncCore.Sched.Input) @SyncCore.Sched.instReprInput.repr xs) [showsS (F := SyncCore.Sched.Input) @SyncCore.Sched.instReprInput xs]
  | ["argument", "Sched.Input"] => return showsAtQ (F := SyncCore.Sched.Input) @SyncCore.Sched.instReprInput.repr 1024 (printedSchedInput n)
  | ["match", "Sched.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 0 (@SyncCore.Sched.Input.want Nat Nat (n+7) (n+8)) rfl (PULift.up fun _ _ => "want"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 1 (@SyncCore.Sched.Input.unwant Nat Nat (n+7)) rfl (PULift.up fun _ => "unwant"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 2 (@SyncCore.Sched.Input.answered Nat Nat (SyncCore.Token.mk n) (SyncCore.Sched.Stage.at (n+1)) (@SyncCore.Sched.Outcome.next Nat (n+2))) rfl (PULift.up fun _ _ _ => "answered"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 3 (@SyncCore.Sched.Input.timerFired Nat Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 4 (@SyncCore.Sched.Input.hold Nat Nat (SyncCore.Sched.Class.catchUp : SyncCore.Sched.Class) true) rfl (PULift.up fun _ _ => "hold"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 5 (@SyncCore.Sched.Input.timer Nat Nat (n+7) (n+1)) rfl (PULift.up fun _ _ => "timer"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 6 (@SyncCore.Sched.Input.withdraw Nat Nat (n+7)) rfl (PULift.up fun _ => "withdraw"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 7 (@SyncCore.Sched.Input.dropSlot Nat Nat (n+7)) rfl (PULift.up fun _ => "dropSlot"),
      dispatch (Args := SyncCore.Sched.Input.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Input.ctorIdx)
        (@SyncCore.Sched.Input.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 8 (@SyncCore.Sched.Input.clearCooldown Nat Nat (n+7)) rfl (PULift.up fun _ => "clearCooldown")]
  | ["eq", "Sched.Effect"] => return agree (tableQ (F := SyncCore.Sched.Effect) @SyncCore.Sched.instDecidableEqEffect (allSchedEffect n) (allSchedEffect m)) [tableQ (F := SyncCore.Sched.Effect) @SyncCore.Sched.instDecidableEqEffect.decEq (allSchedEffect n) (allSchedEffect m)]
  | ["repr", "Sched.Effect"] => let xs := printedSchedEffect n; return agree (showsR (F := SyncCore.Sched.Effect) @SyncCore.Sched.instReprEffect.repr xs) [showsS (F := SyncCore.Sched.Effect) @SyncCore.Sched.instReprEffect xs]
  | ["argument", "Sched.Effect"] => return showsAtQ (F := SyncCore.Sched.Effect) @SyncCore.Sched.instReprEffect.repr 1024 (printedSchedEffect n)
  | ["match", "Sched.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Sched.Effect.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Effect.ctorIdx)
        (@SyncCore.Sched.Effect.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 0 (@SyncCore.Sched.Effect.send Nat Nat (SyncCore.Token.mk n) (n+8) (n+9) [(@SyncCore.Sched.Queued.mk Nat Nat (n+10) (n+11))]) rfl (PULift.up fun _ _ _ _ => "send"),
      dispatch (Args := SyncCore.Sched.Effect.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Effect.ctorIdx)
        (@SyncCore.Sched.Effect.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 1 (@SyncCore.Sched.Effect.advanced Nat Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (n+9)) rfl (PULift.up fun _ _ _ => "advanced"),
      dispatch (Args := SyncCore.Sched.Effect.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Effect.ctorIdx)
        (@SyncCore.Sched.Effect.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 2 (@SyncCore.Sched.Effect.cancel Nat Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel"),
      dispatch (Args := SyncCore.Sched.Effect.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Effect.ctorIdx)
        (@SyncCore.Sched.Effect.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 3 (@SyncCore.Sched.Effect.startTimer Nat Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.Sched.Effect.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Effect.ctorIdx)
        (@SyncCore.Sched.Effect.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 4 (@SyncCore.Sched.Effect.ended Nat Nat (n+7) (n+8) (@SyncCore.Sched.Outcome.next Nat (n+2))) rfl (PULift.up fun _ _ _ => "ended"),
      dispatch (Args := SyncCore.Sched.Effect.ctorElimType (K := Nat) (W := Nat) (motive := fun _ => String)) (tag := SyncCore.Sched.Effect.ctorIdx)
        (@SyncCore.Sched.Effect.ctorElim (K := Nat) (W := Nat) (motive := fun _ => String)) 5 (@SyncCore.Sched.Effect.fired Nat Nat (SyncCore.Token.mk n) (n+8)) rfl (PULift.up fun _ _ => "fired")]
  | ["eq", "Sched.Running"] => return agree (tableQ (F := SyncCore.Sched.Running) @SyncCore.Sched.instDecidableEqRunning (allSchedRunning n) (allSchedRunning m)) [tableQ (F := SyncCore.Sched.Running) @SyncCore.Sched.instDecidableEqRunning.decEq (allSchedRunning n) (allSchedRunning m)]
  | ["repr", "Sched.Running"] => let xs := printedSchedRunning n; return agree (showsR (F := SyncCore.Sched.Running) @SyncCore.Sched.instReprRunning.repr xs) [showsS (F := SyncCore.Sched.Running) @SyncCore.Sched.instReprRunning xs]
  | ["argument", "Sched.Running"] => return showsAtQ (F := SyncCore.Sched.Running) @SyncCore.Sched.instReprRunning.repr 1024 (printedSchedRunning n)
  | ["eq", "Sched.Waiting"] => return agree (tableP (F := SyncCore.Sched.Waiting) @SyncCore.Sched.instDecidableEqWaiting (allSchedWaiting n) (allSchedWaiting m)) [tableP (F := SyncCore.Sched.Waiting) @SyncCore.Sched.instDecidableEqWaiting.decEq (allSchedWaiting n) (allSchedWaiting m)]
  | ["repr", "Sched.Waiting"] => let xs := printedSchedWaiting n; return agree (showsP (F := SyncCore.Sched.Waiting) @SyncCore.Sched.instReprWaiting.repr xs) [showsQ (F := SyncCore.Sched.Waiting) @SyncCore.Sched.instReprWaiting xs]
  | ["argument", "Sched.Waiting"] => return showsAtP (F := SyncCore.Sched.Waiting) @SyncCore.Sched.instReprWaiting.repr 1024 (printedSchedWaiting n)
  | ["eq", "Sched.State"] => return agree (tableQ (F := SyncCore.Sched.State) @SyncCore.Sched.instDecidableEqState (allSchedState n) (allSchedState m)) [tableQ (F := SyncCore.Sched.State) @SyncCore.Sched.instDecidableEqState.decEq (allSchedState n) (allSchedState m)]
  | ["repr", "Sched.State"] => let xs := printedSchedState n; return agree (showsR (F := SyncCore.Sched.State) @SyncCore.Sched.instReprState.repr xs) [showsS (F := SyncCore.Sched.State) @SyncCore.Sched.instReprState xs]
  | ["argument", "Sched.State"] => return showsAtQ (F := SyncCore.Sched.State) @SyncCore.Sched.instReprState.repr 1024 (printedSchedState n)
  | ["eq", "Sched.Stepped"] => return agree (tableQ (F := SyncCore.Sched.Stepped) @SyncCore.Sched.instDecidableEqStepped (allSchedStepped n) (allSchedStepped m)) [tableQ (F := SyncCore.Sched.Stepped) @SyncCore.Sched.instDecidableEqStepped.decEq (allSchedStepped n) (allSchedStepped m)]
  | ["repr", "Sched.Stepped"] => let xs := printedSchedStepped n; return agree (showsR (F := SyncCore.Sched.Stepped) @SyncCore.Sched.instReprStepped.repr xs) [showsS (F := SyncCore.Sched.Stepped) @SyncCore.Sched.instReprStepped xs]
  | ["argument", "Sched.Stepped"] => return showsAtQ (F := SyncCore.Sched.Stepped) @SyncCore.Sched.instReprStepped.repr 1024 (printedSchedStepped n)
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
