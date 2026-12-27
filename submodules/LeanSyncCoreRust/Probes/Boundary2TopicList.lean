import SyncCore.TopicList.Step

open SyncCore

attribute [local instance_reducible]
  SyncCore.TopicList.instDecidableEqTopicIndex.decEq
  SyncCore.TopicList.instReprTopicIndex.repr
  SyncCore.TopicList.instInhabitedTopicIndex.default
  SyncCore.TopicList.instDecidableEqHole.decEq
  SyncCore.TopicList.instReprHole.repr
  SyncCore.TopicList.instInhabitedHole.default
  SyncCore.TopicList.instDecidableEqAnswer.decEq
  SyncCore.TopicList.instReprAnswer.repr
  SyncCore.TopicList.instInhabitedAnswer.default
  SyncCore.TopicList.instDecidableEqPlan.decEq
  SyncCore.TopicList.instReprPlan.repr
  SyncCore.TopicList.instInhabitedPlan.default
  SyncCore.TopicList.instReprCommitResult.repr
  SyncCore.TopicList.instInhabitedCommitResult.default
  SyncCore.TopicList.instDecidableEqInput.decEq
  SyncCore.TopicList.instReprInput.repr
  SyncCore.TopicList.instInhabitedInput.default
  SyncCore.TopicList.instDecidableEqEffect.decEq
  SyncCore.TopicList.instReprEffect.repr
  SyncCore.TopicList.instInhabitedEffect.default
  SyncCore.TopicList.instDecidableEqStage.decEq
  SyncCore.TopicList.instReprStage.repr
  SyncCore.TopicList.instInhabitedStage.default
  SyncCore.TopicList.instDecidableEqFill.decEq
  SyncCore.TopicList.instReprFill.repr
  SyncCore.TopicList.instInhabitedFill.default
  SyncCore.TopicList.instDecidableEqWaiting.decEq
  SyncCore.TopicList.instReprWaiting.repr
  SyncCore.TopicList.instInhabitedWaiting.default
  SyncCore.TopicList.instDecidableEqState.decEq
  SyncCore.TopicList.instReprState.repr
  SyncCore.TopicList.instInhabitedState.default
  SyncCore.TopicList.instDecidableEqStepped.decEq
  SyncCore.TopicList.instReprStepped.repr
  SyncCore.TopicList.instInhabitedStepped.default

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

private def allTopicListTopicIndex (n : Nat) : List (SyncCore.TopicList.TopicIndex) :=
  [(SyncCore.TopicList.TopicIndex.mk n (n+1) (n+2)),
   (SyncCore.TopicList.TopicIndex.mk (n+1) (n+1) (n+2)),
   (SyncCore.TopicList.TopicIndex.mk n (n+2) (n+2)),
   (SyncCore.TopicList.TopicIndex.mk n (n+1) (n+3))]

private def printedTopicListTopicIndex (n : Nat) : List (SyncCore.TopicList.TopicIndex) :=
  [(SyncCore.TopicList.TopicIndex.mk n (n+1) (n+2))]

private def allTopicListHole (n : Nat) : List (SyncCore.TopicList.Hole) :=
  [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))),
   (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))),
   (SyncCore.TopicList.Hole.mk n none),
   (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+2) (n+3))))]

private def printedTopicListHole (n : Nat) : List (SyncCore.TopicList.Hole) :=
  [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))),
   (SyncCore.TopicList.Hole.mk n none)]

private def allTopicListAnswer (n : Nat) : List (SyncCore.TopicList.Answer Nat) :=
  [(@SyncCore.TopicList.Answer.page Nat (n+7) [(n+1)]),
   (@SyncCore.TopicList.Answer.page Nat (n+8) [(n+1)]),
   (@SyncCore.TopicList.Answer.page Nat (n+7) []),
   (@SyncCore.TopicList.Answer.page Nat (n+7) [(n+2)]),
   (@SyncCore.TopicList.Answer.page Nat (n+7) [(n+1), (n+1)]),
   (@SyncCore.TopicList.Answer.stale Nat : SyncCore.TopicList.Answer Nat),
   (@SyncCore.TopicList.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.TopicList.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.TopicList.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedTopicListAnswer (n : Nat) : List (SyncCore.TopicList.Answer Nat) :=
  [(@SyncCore.TopicList.Answer.page Nat (n+7) [(n+1)]),
   (@SyncCore.TopicList.Answer.page Nat (n+7) []),
   (@SyncCore.TopicList.Answer.page Nat (n+7) [(n+1), (n+2)]),
   (@SyncCore.TopicList.Answer.stale Nat : SyncCore.TopicList.Answer Nat),
   (@SyncCore.TopicList.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allTopicListPlan (n : Nat) : List (SyncCore.TopicList.Plan Nat) :=
  [(@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) [(n+2)]),
   (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) [(n+2)]),
   (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+9) [(n+2)]),
   (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) []),
   (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) [(n+3)]),
   (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) [(n+2), (n+2)])]

private def printedTopicListPlan (n : Nat) : List (SyncCore.TopicList.Plan Nat) :=
  [(@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) [(n+2)]),
   (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) []),
   (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (n+8) [(n+2), (n+3)])]

private def allTopicListCommitResult (_ : Nat) : List (SyncCore.TopicList.CommitResult) :=
  [(SyncCore.TopicList.CommitResult.applied : SyncCore.TopicList.CommitResult),
   (SyncCore.TopicList.CommitResult.boundaryMoved : SyncCore.TopicList.CommitResult)]

private def printedTopicListCommitResult (_ : Nat) : List (SyncCore.TopicList.CommitResult) :=
  [(SyncCore.TopicList.CommitResult.applied : SyncCore.TopicList.CommitResult),
   (SyncCore.TopicList.CommitResult.boundaryMoved : SyncCore.TopicList.CommitResult)]

private def allTopicListInput (n : Nat) : List (SyncCore.TopicList.Input Nat) :=
  [(@SyncCore.TopicList.Input.wanted Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))),
   (@SyncCore.TopicList.Input.wanted Nat (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))),
   (@SyncCore.TopicList.Input.unwanted Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))),
   (@SyncCore.TopicList.Input.unwanted Nat (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))),
   (@SyncCore.TopicList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Answer.page Nat (n+8) [(n+2)])),
   (@SyncCore.TopicList.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.TopicList.Answer.page Nat (n+8) [(n+2)])),
   (@SyncCore.TopicList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Answer.page Nat (n+9) [(n+2)])),
   (@SyncCore.TopicList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Answer.stale Nat : SyncCore.TopicList.Answer Nat)),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) []),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+3)]),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2), (n+2)]),
   (@SyncCore.TopicList.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.TopicList.Input.confirmFailed Nat (SyncCore.Token.mk (n+1)) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.TopicList.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.TopicList.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.transient : SyncCore.RequestError)),
   (@SyncCore.TopicList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.CommitResult.applied : SyncCore.TopicList.CommitResult)),
   (@SyncCore.TopicList.Input.committed Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.CommitResult.applied : SyncCore.TopicList.CommitResult)),
   (@SyncCore.TopicList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.CommitResult.boundaryMoved : SyncCore.TopicList.CommitResult)),
   (@SyncCore.TopicList.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.TopicList.Input.timerFired Nat (SyncCore.Token.mk (n+1)))]

private def printedTopicListInput (n : Nat) : List (SyncCore.TopicList.Input Nat) :=
  [(@SyncCore.TopicList.Input.wanted Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))),
   (@SyncCore.TopicList.Input.unwanted Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))),
   (@SyncCore.TopicList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Answer.page Nat (n+8) [(n+2)])),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) []),
   (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2), (n+3)]),
   (@SyncCore.TopicList.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.TopicList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.CommitResult.applied : SyncCore.TopicList.CommitResult)),
   (@SyncCore.TopicList.Input.timerFired Nat (SyncCore.Token.mk n))]

private def allTopicListEffect (n : Nat) : List (SyncCore.TopicList.Effect Nat) :=
  [(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4))))),
   (@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4))))),
   (@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4))))),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) []),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+3)]),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2), (n+2)]),
   (@SyncCore.TopicList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+9) [(n+3)])),
   (@SyncCore.TopicList.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+9) [(n+3)])),
   (@SyncCore.TopicList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+9) [(n+3)])),
   (@SyncCore.TopicList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.TopicList.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.TopicList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.TopicList.Effect.cancel Nat (SyncCore.Token.mk n)),
   (@SyncCore.TopicList.Effect.cancel Nat (SyncCore.Token.mk (n+1)))]

private def printedTopicListEffect (n : Nat) : List (SyncCore.TopicList.Effect Nat) :=
  [(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4))))),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) []),
   (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2), (n+3)]),
   (@SyncCore.TopicList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+9) [(n+3)])),
   (@SyncCore.TopicList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.TopicList.Effect.cancel Nat (SyncCore.Token.mk n))]

private def allTopicListStage (n : Nat) : List (SyncCore.TopicList.Stage Nat) :=
  [(@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat),
   (@SyncCore.TopicList.Stage.confirming Nat (n+7)),
   (@SyncCore.TopicList.Stage.confirming Nat (n+8)),
   (@SyncCore.TopicList.Stage.committing Nat : SyncCore.TopicList.Stage Nat)]

private def printedTopicListStage (n : Nat) : List (SyncCore.TopicList.Stage Nat) :=
  [(@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat),
   (@SyncCore.TopicList.Stage.confirming Nat (n+7)),
   (@SyncCore.TopicList.Stage.committing Nat : SyncCore.TopicList.Stage Nat)]

private def allTopicListFill (n : Nat) : List (SyncCore.TopicList.Fill Nat) :=
  [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+2) (@SyncCore.TopicList.Stage.confirming Nat (n+10))),
   (@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+2) (@SyncCore.TopicList.Stage.confirming Nat (n+10))),
   (@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+2) (@SyncCore.TopicList.Stage.confirming Nat (n+10))),
   (@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+3) (@SyncCore.TopicList.Stage.confirming Nat (n+10))),
   (@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+2) (@SyncCore.TopicList.Stage.confirming Nat (n+11))),
   (@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+2) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))]

private def printedTopicListFill (n : Nat) : List (SyncCore.TopicList.Fill Nat) :=
  [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+2) (@SyncCore.TopicList.Stage.confirming Nat (n+10)))]

private def allTopicListWaiting (n : Nat) : List (SyncCore.TopicList.Waiting) :=
  [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) none (n+2)),
   (SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (some (SyncCore.Token.mk (n+2))) (n+2)),
   (SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (some (SyncCore.Token.mk (n+1))) (n+3))]

private def printedTopicListWaiting (n : Nat) : List (SyncCore.TopicList.Waiting) :=
  [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))) none (n+2))]

private def allTopicListState (n : Nat) : List (SyncCore.TopicList.State Nat) :=
  [(@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))), (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+2)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat)), (@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+3) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+4))]

private def printedTopicListState (n : Nat) : List (SyncCore.TopicList.State Nat) :=
  [(@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [] [] [] (n+3)),
   (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3)))), (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat)), (@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+2)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+3) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3))]

private def allTopicListStepped (n : Nat) : List (SyncCore.TopicList.Stepped Nat) :=
  [(@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))))]),
   (@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))))]),
   (@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))))]),
   (@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5))))), (@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))))])]

private def printedTopicListStepped (n : Nat) : List (SyncCore.TopicList.Stepped Nat) :=
  [(@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))))]),
   (@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.TopicList.Stepped.mk Nat (@SyncCore.TopicList.State.mk Nat [(SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))] [(@SyncCore.TopicList.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) none) (n+3) (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat))] [(SyncCore.TopicList.Waiting.mk (SyncCore.TopicList.Hole.mk (n+2) none) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5))))), (@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.TopicList.Hole.mk (n+2) (some (SyncCore.TopicList.TopicIndex.mk (n+3) (n+4) (n+5)))))])]

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood{seconds}"
  | .definite code reason => s!"{code}{reason}"

private def holeText (h : TopicList.Hole) : String :=
  match h.index with
  | some i => s!"{h.peer}/{i.timestamp}.{i.messageId}.{i.thread}"
  | none => s!"{h.peer}"

private def stageText : TopicList.Stage Nat → String
  | .request => "q"
  | .confirming content => s!"f{content}"
  | .committing => "c"

private def fillText (f : TopicList.Fill Nat) : String := s!"{f.token.n}={holeText f.hole}#{f.failures}{stageText f.stage}"

private def waitingText (w : TopicList.Waiting) : String :=
  s!"{holeText w.hole}@{(w.timer.map fun t => toString t.n).getD "-"}#{w.failures}"

private def stateText (s : TopicList.State Nat) : String :=
  s!"w[{",".intercalate (s.wanted.map holeText)}] r[{",".intercalate (s.running.map fillText)}] b[{",".intercalate (s.waiting.map waitingText)}] n{s.nextToken}"

private def effectText : TopicList.Effect Nat → String
  | .send token hole => s!"send {token.n} {holeText hole}"
  | .confirm token hole ids => s!"confirm {token.n} {holeText hole} {ids}"
  | .commit token plan => s!"commit {token.n} {holeText plan.hole} {plan.content} {plan.removed}"
  | .startTimer token millis => s!"timer {token.n} {millis}"
  | .cancel token => s!"cancel {token.n}"

private def effectsText (effects : Array (TopicList.Effect Nat)) : String :=
  ";".intercalate (effects.toList.map effectText)

private def steppedText (r : TopicList.Stepped Nat) : String := s!"{effectsText r.effects} => {stateText r.state}"

private def aHole (n : Nat) : TopicList.Hole := ⟨n, none⟩
private def bHole (n : Nat) : TopicList.Hole := ⟨n+1, some ⟨n+5, n+6, n+7⟩⟩
private def cHole (n : Nat) : TopicList.Hole := ⟨n+2, none⟩
private def dHole (n : Nat) : TopicList.Hole := ⟨n+3, none⟩
private def laterHole (n : Nat) : TopicList.Hole := ⟨n, some ⟨1, 2, 3⟩⟩

private def script (n : Nat) : List (TopicList.Input Nat) :=
  [.wanted (aHole n), .wanted (bHole n), .wanted (cHole n), .wanted (dHole n), .wanted (aHole n),
   .wanted (laterHole n), .answered ⟨0⟩ (.page 100 []), .answered ⟨1⟩ (.page 200 [4, 9]), .answered ⟨2⟩ .stale,
   .confirmed ⟨4⟩ (cHole n) [9], .confirmed ⟨4⟩ (bHole n) [9], .committed ⟨3⟩ .applied,
   .answered ⟨6⟩ (.page 300 [1]), .confirmFailed ⟨9⟩ .transient, .timerFired ⟨5⟩, .unwanted (dHole n),
   .timerFired ⟨10⟩, .unwanted (cHole n), .unwanted (bHole n), .answered ⟨8⟩ (.failed (.floodWait 4)),
   .committed ⟨7⟩ .boundaryMoved, .timerFired ⟨12⟩, .answered ⟨13⟩ (.page 400 [])]

private def filled (n : Nat) : TopicList.State Nat :=
  ((script n).take 4).foldl (fun s input => (s.step input).state) TopicList.initial

@[noinline, nospecialize]
private def lookups (token : {H : Type} → TopicList.State H → Token)
    (backing ready : {H : Type} → TopicList.State H → TopicList.Hole → Bool)
    (failures : {H : Type} → TopicList.State H → TopicList.Hole → Nat)
    (nextHole : {H : Type} → TopicList.State H → Option TopicList.Hole)
    (above : TopicList.TopicIndex → TopicList.TopicIndex → Bool)
    (start : {H : Type} → TopicList.State H) (s : TopicList.State Nat) (n : Nat) : String :=
  let asks := [aHole n, laterHole n, dHole n, ⟨n+8, none⟩]
  let answers := asks.map fun h => s!"{backing s h},{ready s h},{failures s h}"
  let index : TopicList.TopicIndex := ⟨n, n, n⟩
  let others : List TopicList.TopicIndex := [⟨n-1, n+4, n+4⟩, ⟨n, n-1, n+4⟩, ⟨n, n, n-1⟩, index, ⟨n+1, 0, 0⟩]
  let order := others.map fun o => above index o
  let fresh : TopicList.State Nat := start
  s!"{(token s).n} {"/".intercalate answers} {((nextHole s).map holeText).getD "-"} {order} {stateText fresh}"

@[noinline, nospecialize]
private def moves (drop : {H : Type} → TopicList.State H → Token → TopicList.State H)
    (advance : {H : Type} → TopicList.State H → TopicList.Fill H → TopicList.Stage H → TopicList.State H)
    (startOne : {H : Type} → TopicList.State H → Option (TopicList.Stepped H))
    (startAll : {H : Type} → TopicList.State H → Nat → TopicList.Stepped H)
    (nothing : {H : Type} → TopicList.State H → TopicList.Stepped H)
    (andThen : {H : Type} → TopicList.Stepped H → (TopicList.State H → TopicList.Stepped H) → TopicList.Stepped H)
    (s : TopicList.State Nat) : String :=
  let freed := drop s ⟨1⟩
  let full : Option (TopicList.Stepped Nat) := startOne s
  let one : Option (TopicList.Stepped Nat) := startOne freed
  let zero : TopicList.Stepped Nat := startAll freed 0
  let many : TopicList.Stepped Nat := startAll freed 5
  let advanced := match s.running with
    | op :: _ => stateText (advance s op .committing)
    | [] => ""
  let empty : TopicList.Stepped Nat := nothing s
  let chained : TopicList.Stepped Nat := andThen ⟨s, #[.cancel ⟨7⟩]⟩ fun t => ⟨drop t ⟨0⟩, #[.cancel ⟨8⟩]⟩
  " / ".intercalate [stateText freed, (full.map steppedText).getD "none", (one.map steppedText).getD "none",
    steppedText zero, steppedText many, advanced, steppedText empty, steppedText chained]

@[noinline, nospecialize]
private def handlers (onWanted onUnwanted : {H : Type} → TopicList.State H → TopicList.Hole → TopicList.Stepped H)
    (backOff : {H : Type} → TopicList.State H → TopicList.Fill H → Nat → TopicList.Stepped H)
    (commit : {H : Type} → TopicList.State H → TopicList.Fill H → H → List Nat → TopicList.Stepped H)
    (onAnswer : {H : Type} → TopicList.State H → TopicList.Fill H → TopicList.Answer H → TopicList.Stepped H)
    (onCommitted : {H : Type} → TopicList.State H → TopicList.Fill H → TopicList.Stepped H)
    (waiting : {H : Type} → TopicList.State H → Token → List TopicList.Waiting)
    (onTimer : {H : Type} → TopicList.State H → Token → TopicList.Stepped H)
    (s : TopicList.State Nat) (n : Nat) : String :=
  match s.running with
  | [] => ""
  | op :: _ =>
    let results : List (TopicList.Stepped Nat) :=
      [onWanted s (aHole n), onWanted s ⟨n+8, none⟩, onUnwanted s (aHole n), backOff s op 3, commit s op 9 [1, 2],
       onAnswer s op (.page 9 [7]), onCommitted s op, onTimer s ⟨0⟩]
    let backed : TopicList.Stepped Nat := backOff s op 3
    let after := ",".intercalate ((waiting backed.state ⟨3⟩).map waitingText)
    " / ".intercalate (results.map steppedText) ++ " / " ++ after

@[noinline, nospecialize]
private def consume (step : {H : Type} → TopicList.State H → TopicList.Input H → TopicList.Stepped H)
    (state : TopicList.State Nat) (inputs : List (TopicList.Input Nat)) (lines : List String) : String :=
  match inputs with
  | [] => "|".intercalate lines.reverse ++ "|" ++ stateText state
  | input :: rest =>
    let next : TopicList.Stepped Nat := step state input
    consume step next.state rest (effectsText next.effects :: lines)

@[noinline, nospecialize]
private def retain (step : {H : Type} → TopicList.State H → TopicList.Input H → TopicList.Stepped H)
    (start : TopicList.State Nat) (inputs : List (TopicList.Input Nat)) : String :=
  let history := inputs.foldl (fun (acc : List (TopicList.State Nat × String)) input =>
    match acc with
    | (state, _) :: _ =>
      let next : TopicList.Stepped Nat := step state input
      (next.state, stateText next.state) :: acc
    | [] => []) [(start, stateText start)]
  let intact := history.all fun (state, text) => stateText state == text
  s!"{intact} " ++ "|".intercalate (history.reverse.map (·.2))

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "consume" => return consume @TopicList.State.step TopicList.initial (script n) []
  | "retain" => return retain @TopicList.State.step TopicList.initial ((script n).take 9)
  | "lookups" =>
    return lookups @TopicList.State.token @TopicList.State.backingOff @TopicList.State.ready
      @TopicList.State.failuresOf @TopicList.State.nextHole TopicList.TopicIndex.above @TopicList.initial (filled n) n
  | "moves" =>
    return moves @TopicList.State.drop @TopicList.State.advance @TopicList.State.startOne @TopicList.State.startAll
      @TopicList.Stepped.none @TopicList.Stepped.andThen (filled n)
  | "handlers" =>
    return handlers @TopicList.State.onWanted @TopicList.State.onUnwanted @TopicList.State.backOff
      @TopicList.State.commit @TopicList.State.onAnswer @TopicList.State.onCommitted
      @TopicList.State.waitingAfterTimer @TopicList.State.onTimerFired (filled n) n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "TopicList.TopicIndex"] => return agree (table @SyncCore.TopicList.instDecidableEqTopicIndex (allTopicListTopicIndex n) (allTopicListTopicIndex m)) [tableAgain @SyncCore.TopicList.instDecidableEqTopicIndex.decEq (allTopicListTopicIndex n) (allTopicListTopicIndex m)]
  | ["repr", "TopicList.TopicIndex"] => let xs := printedTopicListTopicIndex n; return agree (shows @SyncCore.TopicList.instReprTopicIndex.repr xs) [showsAt (@SyncCore.TopicList.instReprTopicIndex).reprPrec 0 xs]
  | ["argument", "TopicList.TopicIndex"] => return showsAt @SyncCore.TopicList.instReprTopicIndex.repr 1024 (printedTopicListTopicIndex n)
  | ["default", "TopicList.TopicIndex"] => return shows (@SyncCore.TopicList.instReprTopicIndex).reprPrec [(@SyncCore.TopicList.instInhabitedTopicIndex).default, @SyncCore.TopicList.instInhabitedTopicIndex.default]
  | ["eq", "TopicList.Hole"] => return agree (table @SyncCore.TopicList.instDecidableEqHole (allTopicListHole n) (allTopicListHole m)) [tableAgain @SyncCore.TopicList.instDecidableEqHole.decEq (allTopicListHole n) (allTopicListHole m)]
  | ["repr", "TopicList.Hole"] => let xs := printedTopicListHole n; return agree (shows @SyncCore.TopicList.instReprHole.repr xs) [showsAt (@SyncCore.TopicList.instReprHole).reprPrec 0 xs]
  | ["argument", "TopicList.Hole"] => return showsAt @SyncCore.TopicList.instReprHole.repr 1024 (printedTopicListHole n)
  | ["default", "TopicList.Hole"] => return shows (@SyncCore.TopicList.instReprHole).reprPrec [(@SyncCore.TopicList.instInhabitedHole).default, @SyncCore.TopicList.instInhabitedHole.default]
  | ["eq", "TopicList.Answer"] => return agree (tableP (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instDecidableEqAnswer (allTopicListAnswer n) (allTopicListAnswer m)) [tablePAgain (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instDecidableEqAnswer.decEq (allTopicListAnswer n) (allTopicListAnswer m)]
  | ["repr", "TopicList.Answer"] => return agree (showsP (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instReprAnswer.repr (printedTopicListAnswer n)) [showsQ (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instReprAnswer (printedTopicListAnswer n)]
  | ["argument", "TopicList.Answer"] => return showsAtP (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instReprAnswer.repr 1024 (printedTopicListAnswer n)
  | ["match", "TopicList.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.TopicList.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Answer.ctorIdx)
        (@SyncCore.TopicList.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.TopicList.Answer.page Nat (n+7) [(n+1)]) rfl (PULift.up fun _ _ => "page"),
      dispatch (Args := SyncCore.TopicList.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Answer.ctorIdx)
        (@SyncCore.TopicList.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.TopicList.Answer.stale Nat : SyncCore.TopicList.Answer Nat) rfl (PULift.up "stale"),
      dispatch (Args := SyncCore.TopicList.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Answer.ctorIdx)
        (@SyncCore.TopicList.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.TopicList.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "TopicList.Answer"] => return showsQ (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instReprAnswer [inhabitedP (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instInhabitedAnswer, defaultP (F := SyncCore.TopicList.Answer) @SyncCore.TopicList.instInhabitedAnswer.default]
  | ["eq", "TopicList.Plan"] => return agree (tableP (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instDecidableEqPlan (allTopicListPlan n) (allTopicListPlan m)) [tablePAgain (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instDecidableEqPlan.decEq (allTopicListPlan n) (allTopicListPlan m)]
  | ["repr", "TopicList.Plan"] => return agree (showsP (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instReprPlan.repr (printedTopicListPlan n)) [showsQ (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instReprPlan (printedTopicListPlan n)]
  | ["argument", "TopicList.Plan"] => return showsAtP (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instReprPlan.repr 1024 (printedTopicListPlan n)
  | ["default", "TopicList.Plan"] => return showsQ (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instReprPlan [inhabitedH (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instInhabitedPlan, defaultH (F := SyncCore.TopicList.Plan) @SyncCore.TopicList.instInhabitedPlan.default]
  | ["eq", "TopicList.CommitResult"] => return agree (table @SyncCore.TopicList.instDecidableEqCommitResult (allTopicListCommitResult n) (allTopicListCommitResult m)) []
  | ["repr", "TopicList.CommitResult"] => let xs := printedTopicListCommitResult n; return agree (shows @SyncCore.TopicList.instReprCommitResult.repr xs) [showsAt (@SyncCore.TopicList.instReprCommitResult).reprPrec 0 xs]
  | ["argument", "TopicList.CommitResult"] => return showsAt @SyncCore.TopicList.instReprCommitResult.repr 1024 (printedTopicListCommitResult n)
  | ["match", "TopicList.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.TopicList.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.TopicList.CommitResult.ctorIdx)
        (@SyncCore.TopicList.CommitResult.ctorElim (motive := fun _ => String)) 0 (SyncCore.TopicList.CommitResult.applied : SyncCore.TopicList.CommitResult) rfl (PULift.up "applied"),
      dispatch (Args := SyncCore.TopicList.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.TopicList.CommitResult.ctorIdx)
        (@SyncCore.TopicList.CommitResult.ctorElim (motive := fun _ => String)) 1 (SyncCore.TopicList.CommitResult.boundaryMoved : SyncCore.TopicList.CommitResult) rfl (PULift.up "boundaryMoved")]
  | ["default", "TopicList.CommitResult"] => return shows (@SyncCore.TopicList.instReprCommitResult).reprPrec [(@SyncCore.TopicList.instInhabitedCommitResult).default, @SyncCore.TopicList.instInhabitedCommitResult.default]
  | ["eq", "TopicList.Input"] => return agree (tableP (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instDecidableEqInput (allTopicListInput n) (allTopicListInput m)) [tablePAgain (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instDecidableEqInput.decEq (allTopicListInput n) (allTopicListInput m)]
  | ["repr", "TopicList.Input"] => return agree (showsP (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instReprInput.repr (printedTopicListInput n)) [showsQ (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instReprInput (printedTopicListInput n)]
  | ["argument", "TopicList.Input"] => return showsAtP (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instReprInput.repr 1024 (printedTopicListInput n)
  | ["match", "TopicList.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.TopicList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Input.ctorIdx)
        (@SyncCore.TopicList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.TopicList.Input.wanted Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))) rfl (PULift.up fun _ => "wanted"),
      dispatch (Args := SyncCore.TopicList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Input.ctorIdx)
        (@SyncCore.TopicList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.TopicList.Input.unwanted Nat (SyncCore.TopicList.Hole.mk n (some (SyncCore.TopicList.TopicIndex.mk (n+1) (n+2) (n+3))))) rfl (PULift.up fun _ => "unwanted"),
      dispatch (Args := SyncCore.TopicList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Input.ctorIdx)
        (@SyncCore.TopicList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.TopicList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Answer.page Nat (n+8) [(n+2)])) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.TopicList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Input.ctorIdx)
        (@SyncCore.TopicList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.TopicList.Input.confirmed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]) rfl (PULift.up fun _ _ _ => "confirmed"),
      dispatch (Args := SyncCore.TopicList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Input.ctorIdx)
        (@SyncCore.TopicList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.TopicList.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+1))) rfl (PULift.up fun _ _ => "confirmFailed"),
      dispatch (Args := SyncCore.TopicList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Input.ctorIdx)
        (@SyncCore.TopicList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.TopicList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.TopicList.CommitResult.applied : SyncCore.TopicList.CommitResult)) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.TopicList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Input.ctorIdx)
        (@SyncCore.TopicList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 6 (@SyncCore.TopicList.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "TopicList.Input"] => return showsQ (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instReprInput [inhabitedP (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instInhabitedInput, defaultP (F := SyncCore.TopicList.Input) @SyncCore.TopicList.instInhabitedInput.default]
  | ["eq", "TopicList.Effect"] => return agree (tableP (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instDecidableEqEffect (allTopicListEffect n) (allTopicListEffect m)) [tablePAgain (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instDecidableEqEffect.decEq (allTopicListEffect n) (allTopicListEffect m)]
  | ["repr", "TopicList.Effect"] => return agree (showsP (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instReprEffect.repr (printedTopicListEffect n)) [showsQ (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instReprEffect (printedTopicListEffect n)]
  | ["argument", "TopicList.Effect"] => return showsAtP (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instReprEffect.repr 1024 (printedTopicListEffect n)
  | ["match", "TopicList.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.TopicList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Effect.ctorIdx)
        (@SyncCore.TopicList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.TopicList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4))))) rfl (PULift.up fun _ _ => "send"),
      dispatch (Args := SyncCore.TopicList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Effect.ctorIdx)
        (@SyncCore.TopicList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.TopicList.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) [(n+2)]) rfl (PULift.up fun _ _ _ => "confirm"),
      dispatch (Args := SyncCore.TopicList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Effect.ctorIdx)
        (@SyncCore.TopicList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.TopicList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.TopicList.Plan.mk Nat (SyncCore.TopicList.Hole.mk (n+1) (some (SyncCore.TopicList.TopicIndex.mk (n+2) (n+3) (n+4)))) (n+9) [(n+3)])) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.TopicList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Effect.ctorIdx)
        (@SyncCore.TopicList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.TopicList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.TopicList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Effect.ctorIdx)
        (@SyncCore.TopicList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.TopicList.Effect.cancel Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel")]
  | ["default", "TopicList.Effect"] => return showsQ (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instReprEffect [inhabitedP (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instInhabitedEffect, defaultP (F := SyncCore.TopicList.Effect) @SyncCore.TopicList.instInhabitedEffect.default]
  | ["eq", "TopicList.Stage"] => return agree (tableP (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instDecidableEqStage (allTopicListStage n) (allTopicListStage m)) [tablePAgain (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instDecidableEqStage.decEq (allTopicListStage n) (allTopicListStage m)]
  | ["repr", "TopicList.Stage"] => return agree (showsP (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instReprStage.repr (printedTopicListStage n)) [showsQ (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instReprStage (printedTopicListStage n)]
  | ["argument", "TopicList.Stage"] => return showsAtP (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instReprStage.repr 1024 (printedTopicListStage n)
  | ["match", "TopicList.Stage"] => return String.intercalate "," [dispatch (Args := SyncCore.TopicList.Stage.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Stage.ctorIdx)
        (@SyncCore.TopicList.Stage.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.TopicList.Stage.request Nat : SyncCore.TopicList.Stage Nat) rfl (PULift.up "request"),
      dispatch (Args := SyncCore.TopicList.Stage.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Stage.ctorIdx)
        (@SyncCore.TopicList.Stage.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.TopicList.Stage.confirming Nat (n+7)) rfl (PULift.up fun _ => "confirming"),
      dispatch (Args := SyncCore.TopicList.Stage.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.TopicList.Stage.ctorIdx)
        (@SyncCore.TopicList.Stage.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.TopicList.Stage.committing Nat : SyncCore.TopicList.Stage Nat) rfl (PULift.up "committing")]
  | ["default", "TopicList.Stage"] => return showsQ (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instReprStage [inhabitedP (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instInhabitedStage, defaultP (F := SyncCore.TopicList.Stage) @SyncCore.TopicList.instInhabitedStage.default]
  | ["eq", "TopicList.Fill"] => return agree (tableP (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instDecidableEqFill (allTopicListFill n) (allTopicListFill m)) [tablePAgain (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instDecidableEqFill.decEq (allTopicListFill n) (allTopicListFill m)]
  | ["repr", "TopicList.Fill"] => return agree (showsP (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instReprFill.repr (printedTopicListFill n)) [showsQ (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instReprFill (printedTopicListFill n)]
  | ["argument", "TopicList.Fill"] => return showsAtP (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instReprFill.repr 1024 (printedTopicListFill n)
  | ["default", "TopicList.Fill"] => return showsQ (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instReprFill [inhabitedP (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instInhabitedFill, defaultP (F := SyncCore.TopicList.Fill) @SyncCore.TopicList.instInhabitedFill.default]
  | ["eq", "TopicList.Waiting"] => return agree (table @SyncCore.TopicList.instDecidableEqWaiting (allTopicListWaiting n) (allTopicListWaiting m)) [tableAgain @SyncCore.TopicList.instDecidableEqWaiting.decEq (allTopicListWaiting n) (allTopicListWaiting m)]
  | ["repr", "TopicList.Waiting"] => let xs := printedTopicListWaiting n; return agree (shows @SyncCore.TopicList.instReprWaiting.repr xs) [showsAt (@SyncCore.TopicList.instReprWaiting).reprPrec 0 xs]
  | ["argument", "TopicList.Waiting"] => return showsAt @SyncCore.TopicList.instReprWaiting.repr 1024 (printedTopicListWaiting n)
  | ["default", "TopicList.Waiting"] => return shows (@SyncCore.TopicList.instReprWaiting).reprPrec [(@SyncCore.TopicList.instInhabitedWaiting).default, @SyncCore.TopicList.instInhabitedWaiting.default]
  | ["eq", "TopicList.State"] => return agree (tableP (F := SyncCore.TopicList.State) @SyncCore.TopicList.instDecidableEqState (allTopicListState n) (allTopicListState m)) [tablePAgain (F := SyncCore.TopicList.State) @SyncCore.TopicList.instDecidableEqState.decEq (allTopicListState n) (allTopicListState m)]
  | ["repr", "TopicList.State"] => return agree (showsP (F := SyncCore.TopicList.State) @SyncCore.TopicList.instReprState.repr (printedTopicListState n)) [showsQ (F := SyncCore.TopicList.State) @SyncCore.TopicList.instReprState (printedTopicListState n)]
  | ["argument", "TopicList.State"] => return showsAtP (F := SyncCore.TopicList.State) @SyncCore.TopicList.instReprState.repr 1024 (printedTopicListState n)
  | ["default", "TopicList.State"] => return showsQ (F := SyncCore.TopicList.State) @SyncCore.TopicList.instReprState [inhabitedP (F := SyncCore.TopicList.State) @SyncCore.TopicList.instInhabitedState, defaultP (F := SyncCore.TopicList.State) @SyncCore.TopicList.instInhabitedState.default]
  | ["eq", "TopicList.Stepped"] => return agree (tableP (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instDecidableEqStepped (allTopicListStepped n) (allTopicListStepped m)) [tablePAgain (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instDecidableEqStepped.decEq (allTopicListStepped n) (allTopicListStepped m)]
  | ["repr", "TopicList.Stepped"] => return agree (showsP (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instReprStepped.repr (printedTopicListStepped n)) [showsQ (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instReprStepped (printedTopicListStepped n)]
  | ["argument", "TopicList.Stepped"] => return showsAtP (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instReprStepped.repr 1024 (printedTopicListStepped n)
  | ["default", "TopicList.Stepped"] => return showsQ (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instReprStepped [inhabitedP (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instInhabitedStepped, defaultP (F := SyncCore.TopicList.Stepped) @SyncCore.TopicList.instInhabitedStepped.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
