import SyncCore.ChatList.Step

open SyncCore

attribute [local instance_reducible]
  SyncCore.ChatList.instDecidableEqHoleIndex.decEq
  SyncCore.ChatList.instReprHoleIndex.repr
  SyncCore.ChatList.instInhabitedHoleIndex.default
  SyncCore.ChatList.instDecidableEqHole.decEq
  SyncCore.ChatList.instReprHole.repr
  SyncCore.ChatList.instInhabitedHole.default
  SyncCore.ChatList.instDecidableEqAnswer.decEq
  SyncCore.ChatList.instReprAnswer.repr
  SyncCore.ChatList.instInhabitedAnswer.default
  SyncCore.ChatList.instDecidableEqPlan.decEq
  SyncCore.ChatList.instReprPlan.repr
  SyncCore.ChatList.instInhabitedPlan.default
  SyncCore.ChatList.instReprCommitResult.repr
  SyncCore.ChatList.instInhabitedCommitResult.default
  SyncCore.ChatList.instDecidableEqInput.decEq
  SyncCore.ChatList.instReprInput.repr
  SyncCore.ChatList.instInhabitedInput.default
  SyncCore.ChatList.instDecidableEqEffect.decEq
  SyncCore.ChatList.instReprEffect.repr
  SyncCore.ChatList.instInhabitedEffect.default
  SyncCore.ChatList.instDecidableEqRunning.decEq
  SyncCore.ChatList.instReprRunning.repr
  SyncCore.ChatList.instInhabitedRunning.default
  SyncCore.ChatList.instDecidableEqWaiting.decEq
  SyncCore.ChatList.instReprWaiting.repr
  SyncCore.ChatList.instInhabitedWaiting.default
  SyncCore.ChatList.instDecidableEqState.decEq
  SyncCore.ChatList.instReprState.repr
  SyncCore.ChatList.instInhabitedState.default
  SyncCore.ChatList.instDecidableEqStepped.decEq
  SyncCore.ChatList.instReprStepped.repr
  SyncCore.ChatList.instInhabitedStepped.default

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

private def allChatListHoleIndex (n : Nat) : List (SyncCore.ChatList.HoleIndex) :=
  [(SyncCore.ChatList.HoleIndex.mk n (n+1) (n+2)),
   (SyncCore.ChatList.HoleIndex.mk (n+1) (n+1) (n+2)),
   (SyncCore.ChatList.HoleIndex.mk n (n+2) (n+2)),
   (SyncCore.ChatList.HoleIndex.mk n (n+1) (n+3))]

private def printedChatListHoleIndex (n : Nat) : List (SyncCore.ChatList.HoleIndex) :=
  [(SyncCore.ChatList.HoleIndex.mk n (n+1) (n+2))]

private def allChatListHole (n : Nat) : List (SyncCore.ChatList.Hole) :=
  [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))),
   (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))),
   (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+2) (n+2) (n+3)))]

private def printedChatListHole (n : Nat) : List (SyncCore.ChatList.Hole) :=
  [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))]

private def allChatListAnswer (n : Nat) : List (SyncCore.ChatList.Answer Nat) :=
  [(@SyncCore.ChatList.Answer.page Nat (n+7)),
   (@SyncCore.ChatList.Answer.page Nat (n+8)),
   (@SyncCore.ChatList.Answer.notModified Nat : SyncCore.ChatList.Answer Nat),
   (@SyncCore.ChatList.Answer.stale Nat : SyncCore.ChatList.Answer Nat),
   (@SyncCore.ChatList.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.ChatList.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.ChatList.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedChatListAnswer (n : Nat) : List (SyncCore.ChatList.Answer Nat) :=
  [(@SyncCore.ChatList.Answer.page Nat (n+7)),
   (@SyncCore.ChatList.Answer.notModified Nat : SyncCore.ChatList.Answer Nat),
   (@SyncCore.ChatList.Answer.stale Nat : SyncCore.ChatList.Answer Nat),
   (@SyncCore.ChatList.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allChatListPlan (n : Nat) : List (SyncCore.ChatList.Plan Nat) :=
  [(@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (n+8))),
   (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (n+8))),
   (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) none),
   (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (n+9)))]

private def printedChatListPlan (n : Nat) : List (SyncCore.ChatList.Plan Nat) :=
  [(@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (n+8))),
   (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) none)]

private def allChatListCommitResult (_ : Nat) : List (SyncCore.ChatList.CommitResult) :=
  [(SyncCore.ChatList.CommitResult.applied : SyncCore.ChatList.CommitResult),
   (SyncCore.ChatList.CommitResult.holeGone : SyncCore.ChatList.CommitResult)]

private def printedChatListCommitResult (_ : Nat) : List (SyncCore.ChatList.CommitResult) :=
  [(SyncCore.ChatList.CommitResult.applied : SyncCore.ChatList.CommitResult),
   (SyncCore.ChatList.CommitResult.holeGone : SyncCore.ChatList.CommitResult)]

private def allChatListInput (n : Nat) : List (SyncCore.ChatList.Input Nat) :=
  [(@SyncCore.ChatList.Input.wanted Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))),
   (@SyncCore.ChatList.Input.wanted Nat (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))),
   (@SyncCore.ChatList.Input.unwanted Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))),
   (@SyncCore.ChatList.Input.unwanted Nat (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))),
   (@SyncCore.ChatList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Answer.page Nat (n+8))),
   (@SyncCore.ChatList.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.ChatList.Answer.page Nat (n+8))),
   (@SyncCore.ChatList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Answer.page Nat (n+9))),
   (@SyncCore.ChatList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Answer.notModified Nat : SyncCore.ChatList.Answer Nat)),
   (@SyncCore.ChatList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ChatList.CommitResult.applied : SyncCore.ChatList.CommitResult)),
   (@SyncCore.ChatList.Input.committed Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.CommitResult.applied : SyncCore.ChatList.CommitResult)),
   (@SyncCore.ChatList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ChatList.CommitResult.holeGone : SyncCore.ChatList.CommitResult)),
   (@SyncCore.ChatList.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.ChatList.Input.timerFired Nat (SyncCore.Token.mk (n+1)))]

private def printedChatListInput (n : Nat) : List (SyncCore.ChatList.Input Nat) :=
  [(@SyncCore.ChatList.Input.wanted Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))),
   (@SyncCore.ChatList.Input.unwanted Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))),
   (@SyncCore.ChatList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Answer.page Nat (n+8))),
   (@SyncCore.ChatList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ChatList.CommitResult.applied : SyncCore.ChatList.CommitResult)),
   (@SyncCore.ChatList.Input.timerFired Nat (SyncCore.Token.mk n))]

private def allChatListEffect (n : Nat) : List (SyncCore.ChatList.Effect Nat) :=
  [(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))),
   (@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))),
   (@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))),
   (@SyncCore.ChatList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (some (n+9)))),
   (@SyncCore.ChatList.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (some (n+9)))),
   (@SyncCore.ChatList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (some (n+9)))),
   (@SyncCore.ChatList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.ChatList.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.ChatList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.ChatList.Effect.cancel Nat (SyncCore.Token.mk n)),
   (@SyncCore.ChatList.Effect.cancel Nat (SyncCore.Token.mk (n+1)))]

private def printedChatListEffect (n : Nat) : List (SyncCore.ChatList.Effect Nat) :=
  [(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))),
   (@SyncCore.ChatList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (some (n+9)))),
   (@SyncCore.ChatList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.ChatList.Effect.cancel Nat (SyncCore.Token.mk n))]

private def allChatListRunning (n : Nat) : List (SyncCore.ChatList.Running) :=
  [(SyncCore.ChatList.Running.request (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (n+2)),
   (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (n+2)),
   (SyncCore.ChatList.Running.request (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (n+2)),
   (SyncCore.ChatList.Running.request (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (n+3)),
   (SyncCore.ChatList.Running.commit (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))),
   (SyncCore.ChatList.Running.commit (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))),
   (SyncCore.ChatList.Running.commit (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))))]

private def printedChatListRunning (n : Nat) : List (SyncCore.ChatList.Running) :=
  [(SyncCore.ChatList.Running.request (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (n+2)),
   (SyncCore.ChatList.Running.commit (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))))]

private def allChatListWaiting (n : Nat) : List (SyncCore.ChatList.Waiting) :=
  [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) none (n+2)),
   (SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (SyncCore.Token.mk (n+2))) (n+2)),
   (SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (SyncCore.Token.mk (n+1))) (n+3))]

private def printedChatListWaiting (n : Nat) : List (SyncCore.ChatList.Waiting) :=
  [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))) none (n+2))]

private def allChatListState (n : Nat) : List (SyncCore.ChatList.State) :=
  [(SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))), (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] none [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+2)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+3) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+4))]

private def printedChatListState (n : Nat) : List (SyncCore.ChatList.State) :=
  [(SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)),
   (SyncCore.ChatList.State.mk [] none [] (n+3)),
   (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3))), (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+3) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3))]

private def allChatListStepped (n : Nat) : List (SyncCore.ChatList.Stepped Nat) :=
  [(@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))))]),
   (@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))))]),
   (@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))))]),
   (@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5)))), (@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))))])]

private def printedChatListStepped (n : Nat) : List (SyncCore.ChatList.Stepped Nat) :=
  [(@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))))]),
   (@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[]),
   (@SyncCore.ChatList.Stepped.mk Nat (SyncCore.ChatList.State.mk [(SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))] (some (SyncCore.ChatList.Running.request (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (n+3))) [(SyncCore.ChatList.Waiting.mk (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))) (some (SyncCore.Token.mk (n+3))) (n+4))] (n+3)) #[(@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5)))), (@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.ChatList.Hole.mk (n+2) (SyncCore.ChatList.HoleIndex.mk (n+3) (n+4) (n+5))))])]

private def errorText : RequestError → String
  | .transient => "transient"
  | .floodWait seconds => s!"flood{seconds}"
  | .definite code reason => s!"{code}{reason}"

private def holeText (h : ChatList.Hole) : String := s!"{h.folder}:{h.index.timestamp}.{h.index.messageId}.{h.index.peer}"

private def runningText : ChatList.Running → String
  | .request token hole failures => s!"q{token.n}={holeText hole}#{failures}"
  | .commit token hole => s!"c{token.n}={holeText hole}"

private def waitingText (w : ChatList.Waiting) : String :=
  s!"{holeText w.hole}@{(w.timer.map fun t => toString t.n).getD "-"}#{w.failures}"

private def stateText (s : ChatList.State) : String :=
  s!"w[{",".intercalate (s.wanted.map holeText)}] r[{(s.running.map runningText).getD "-"}] b[{",".intercalate (s.waiting.map waitingText)}] n{s.nextToken}"

private def effectText : ChatList.Effect Nat → String
  | .send token hole => s!"send {token.n} {holeText hole}"
  | .commit token plan => s!"commit {token.n} {holeText plan.hole} {plan.content}"
  | .startTimer token millis => s!"timer {token.n} {millis}"
  | .cancel token => s!"cancel {token.n}"

private def effectsText (effects : Array (ChatList.Effect Nat)) : String :=
  ";".intercalate (effects.toList.map effectText)

private def steppedText (r : ChatList.Stepped Nat) : String := s!"{effectsText r.effects} => {stateText r.state}"

private def hole (stamp : Nat) : ChatList.Hole := ⟨0, ⟨stamp, 1, 2⟩⟩
private def low (n : Nat) : ChatList.Hole := hole n
private def middle (n : Nat) : ChatList.Hole := hole (n+2)
private def high (n : Nat) : ChatList.Hole := hole (n+4)
private def archived (n : Nat) : ChatList.Hole := ⟨1, ⟨n+15, 1, 2⟩⟩

private def script (n : Nat) : List (ChatList.Input Nat) :=
  [.wanted (low n), .wanted (high n), .wanted (middle n), .wanted (low n), .answered ⟨0⟩ .stale,
   .unwanted (high n), .answered ⟨3⟩ .notModified, .timerFired ⟨1⟩, .committed ⟨4⟩ .holeGone,
   .answered ⟨5⟩ (.failed .transient), .unwanted (low n), .wanted (low n), .unwanted (low n), .timerFired ⟨6⟩,
   .wanted (archived n), .wanted (high n), .answered ⟨7⟩ (.page 100), .unwanted (archived n), .committed ⟨8⟩ .applied]

private def filled (n : Nat) : ChatList.State :=
  ((script n).take 3).foldl (fun s input => (s.step input).state) ChatList.initial

@[noinline, nospecialize]
private def lookups (token : ChatList.State → Token) (backing : ChatList.State → ChatList.Hole → Bool)
    (failures : ChatList.State → ChatList.Hole → Nat) (nextHole : ChatList.State → Option ChatList.Hole)
    (highest : List ChatList.Hole → Option ChatList.Hole) (runningToken : ChatList.Running → Token)
    (runningHole : ChatList.Running → ChatList.Hole) (s : ChatList.State) (n : Nat) : String :=
  let tie : ChatList.Hole := ⟨1, (low n).index⟩
  let picks := [[], [low n, high n, middle n], [low n, tie], [tie, low n]].map fun list =>
    ((highest list).map holeText).getD "-"
  let running : List ChatList.Running := [.request ⟨n⟩ (low n) 2, .commit ⟨n+1⟩ (high n)]
  let projected := running.map fun r => s!"{(runningToken r).n}={holeText (runningHole r)}"
  s!"{(token s).n} {backing s (low n)} {failures s (low n)} {((nextHole s).map holeText).getD "-"} {picks} {projected}"

@[noinline, nospecialize]
private def handlers (onWanted onUnwanted : {H : Type} → ChatList.State → ChatList.Hole → ChatList.Stepped H)
    (backOff : {H : Type} → ChatList.State → ChatList.Hole → Nat → ChatList.Stepped H)
    (onAnswer : {H : Type} → ChatList.State → ChatList.Hole → Nat → ChatList.Answer H → ChatList.Stepped H)
    (onCommitted : {H : Type} → ChatList.State → ChatList.Hole → ChatList.Stepped H)
    (waiting : ChatList.State → Token → List ChatList.Waiting)
    (onTimer : {H : Type} → ChatList.State → Token → ChatList.Stepped H)
    (nothing : {H : Type} → ChatList.State → ChatList.Stepped H)
    (andThen : {H : Type} → ChatList.Stepped H → (ChatList.State → ChatList.Stepped H) → ChatList.Stepped H)
    (s : ChatList.State) (n : Nat) : String :=
  let results : List (ChatList.Stepped Nat) :=
    [onWanted s (low n), onWanted s (archived n), onUnwanted s (low n), onUnwanted s (middle n),
     backOff s (low n) 3, onAnswer s (low n) 0 (.page 3), onAnswer s (low n) 1 (.failed .transient),
     onCommitted s (low n), onTimer s ⟨0⟩, nothing s,
     andThen ⟨s, #[.cancel ⟨7⟩]⟩ fun t => ⟨{ t with running := none }, #[.cancel ⟨8⟩]⟩]
  let backed : ChatList.Stepped Nat := backOff s (low n) 3
  let after := ",".intercalate ((waiting backed.state ⟨1⟩).map waitingText)
  " / ".intercalate (results.map steppedText) ++ " / " ++ after

@[noinline, nospecialize]
private def consume (step : {H : Type} → ChatList.State → ChatList.Input H → ChatList.Stepped H)
    (state : ChatList.State) (inputs : List (ChatList.Input Nat)) (lines : List String) : String :=
  match inputs with
  | [] => "|".intercalate lines.reverse ++ "|" ++ stateText state
  | input :: rest =>
    let next : ChatList.Stepped Nat := step state input
    consume step next.state rest (effectsText next.effects :: lines)

@[noinline, nospecialize]
private def retain (step : {H : Type} → ChatList.State → ChatList.Input H → ChatList.Stepped H)
    (start : ChatList.State) (inputs : List (ChatList.Input Nat)) : String :=
  let history := inputs.foldl (fun (acc : List (ChatList.State × String)) input =>
    match acc with
    | (state, _) :: _ =>
      let next : ChatList.Stepped Nat := step state input
      (next.state, stateText next.state) :: acc
    | [] => []) [(start, stateText start)]
  let intact := history.all fun (state, text) => stateText state == text
  s!"{intact} " ++ "|".intercalate (history.reverse.map (·.2))

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "consume" => return consume @ChatList.State.step ChatList.initial (script n) []
  | "retain" => return retain @ChatList.State.step ChatList.initial ((script n).take 6)
  | "lookups" =>
    return lookups ChatList.State.token ChatList.State.backingOff ChatList.State.failuresOf ChatList.State.nextHole
      ChatList.highest ChatList.Running.token ChatList.Running.hole (filled n) n
  | "handlers" =>
    return handlers @ChatList.State.onWanted @ChatList.State.onUnwanted @ChatList.State.backOff
      @ChatList.State.onAnswer @ChatList.State.onCommitted ChatList.State.waitingAfterTimer
      @ChatList.State.onTimerFired @ChatList.Stepped.none @ChatList.Stepped.andThen (filled n) n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "ChatList.HoleIndex"] => return agree (table @SyncCore.ChatList.instDecidableEqHoleIndex (allChatListHoleIndex n) (allChatListHoleIndex m)) [tableAgain @SyncCore.ChatList.instDecidableEqHoleIndex.decEq (allChatListHoleIndex n) (allChatListHoleIndex m)]
  | ["repr", "ChatList.HoleIndex"] => let xs := printedChatListHoleIndex n; return agree (shows @SyncCore.ChatList.instReprHoleIndex.repr xs) [showsAt (@SyncCore.ChatList.instReprHoleIndex).reprPrec 0 xs]
  | ["argument", "ChatList.HoleIndex"] => return showsAt @SyncCore.ChatList.instReprHoleIndex.repr 1024 (printedChatListHoleIndex n)
  | ["default", "ChatList.HoleIndex"] => return shows (@SyncCore.ChatList.instReprHoleIndex).reprPrec [(@SyncCore.ChatList.instInhabitedHoleIndex).default, @SyncCore.ChatList.instInhabitedHoleIndex.default]
  | ["eq", "ChatList.Hole"] => return agree (table @SyncCore.ChatList.instDecidableEqHole (allChatListHole n) (allChatListHole m)) [tableAgain @SyncCore.ChatList.instDecidableEqHole.decEq (allChatListHole n) (allChatListHole m)]
  | ["repr", "ChatList.Hole"] => let xs := printedChatListHole n; return agree (shows @SyncCore.ChatList.instReprHole.repr xs) [showsAt (@SyncCore.ChatList.instReprHole).reprPrec 0 xs]
  | ["argument", "ChatList.Hole"] => return showsAt @SyncCore.ChatList.instReprHole.repr 1024 (printedChatListHole n)
  | ["default", "ChatList.Hole"] => return shows (@SyncCore.ChatList.instReprHole).reprPrec [(@SyncCore.ChatList.instInhabitedHole).default, @SyncCore.ChatList.instInhabitedHole.default]
  | ["eq", "ChatList.Answer"] => return agree (tableP (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instDecidableEqAnswer (allChatListAnswer n) (allChatListAnswer m)) [tablePAgain (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instDecidableEqAnswer.decEq (allChatListAnswer n) (allChatListAnswer m)]
  | ["repr", "ChatList.Answer"] => return agree (showsP (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instReprAnswer.repr (printedChatListAnswer n)) [showsQ (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instReprAnswer (printedChatListAnswer n)]
  | ["argument", "ChatList.Answer"] => return showsAtP (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instReprAnswer.repr 1024 (printedChatListAnswer n)
  | ["match", "ChatList.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.ChatList.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Answer.ctorIdx)
        (@SyncCore.ChatList.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.ChatList.Answer.page Nat (n+7)) rfl (PULift.up fun _ => "page"),
      dispatch (Args := SyncCore.ChatList.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Answer.ctorIdx)
        (@SyncCore.ChatList.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.ChatList.Answer.notModified Nat : SyncCore.ChatList.Answer Nat) rfl (PULift.up "notModified"),
      dispatch (Args := SyncCore.ChatList.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Answer.ctorIdx)
        (@SyncCore.ChatList.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.ChatList.Answer.stale Nat : SyncCore.ChatList.Answer Nat) rfl (PULift.up "stale"),
      dispatch (Args := SyncCore.ChatList.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Answer.ctorIdx)
        (@SyncCore.ChatList.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.ChatList.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "ChatList.Answer"] => return showsQ (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instReprAnswer [inhabitedP (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instInhabitedAnswer, defaultP (F := SyncCore.ChatList.Answer) @SyncCore.ChatList.instInhabitedAnswer.default]
  | ["eq", "ChatList.Plan"] => return agree (tableP (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instDecidableEqPlan (allChatListPlan n) (allChatListPlan m)) [tablePAgain (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instDecidableEqPlan.decEq (allChatListPlan n) (allChatListPlan m)]
  | ["repr", "ChatList.Plan"] => return agree (showsP (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instReprPlan.repr (printedChatListPlan n)) [showsQ (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instReprPlan (printedChatListPlan n)]
  | ["argument", "ChatList.Plan"] => return showsAtP (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instReprPlan.repr 1024 (printedChatListPlan n)
  | ["default", "ChatList.Plan"] => return showsQ (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instReprPlan [inhabitedP (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instInhabitedPlan, defaultP (F := SyncCore.ChatList.Plan) @SyncCore.ChatList.instInhabitedPlan.default]
  | ["eq", "ChatList.CommitResult"] => return agree (table @SyncCore.ChatList.instDecidableEqCommitResult (allChatListCommitResult n) (allChatListCommitResult m)) []
  | ["repr", "ChatList.CommitResult"] => let xs := printedChatListCommitResult n; return agree (shows @SyncCore.ChatList.instReprCommitResult.repr xs) [showsAt (@SyncCore.ChatList.instReprCommitResult).reprPrec 0 xs]
  | ["argument", "ChatList.CommitResult"] => return showsAt @SyncCore.ChatList.instReprCommitResult.repr 1024 (printedChatListCommitResult n)
  | ["match", "ChatList.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.ChatList.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ChatList.CommitResult.ctorIdx)
        (@SyncCore.ChatList.CommitResult.ctorElim (motive := fun _ => String)) 0 (SyncCore.ChatList.CommitResult.applied : SyncCore.ChatList.CommitResult) rfl (PULift.up "applied"),
      dispatch (Args := SyncCore.ChatList.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ChatList.CommitResult.ctorIdx)
        (@SyncCore.ChatList.CommitResult.ctorElim (motive := fun _ => String)) 1 (SyncCore.ChatList.CommitResult.holeGone : SyncCore.ChatList.CommitResult) rfl (PULift.up "holeGone")]
  | ["default", "ChatList.CommitResult"] => return shows (@SyncCore.ChatList.instReprCommitResult).reprPrec [(@SyncCore.ChatList.instInhabitedCommitResult).default, @SyncCore.ChatList.instInhabitedCommitResult.default]
  | ["eq", "ChatList.Input"] => return agree (tableP (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instDecidableEqInput (allChatListInput n) (allChatListInput m)) [tablePAgain (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instDecidableEqInput.decEq (allChatListInput n) (allChatListInput m)]
  | ["repr", "ChatList.Input"] => return agree (showsP (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instReprInput.repr (printedChatListInput n)) [showsQ (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instReprInput (printedChatListInput n)]
  | ["argument", "ChatList.Input"] => return showsAtP (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instReprInput.repr 1024 (printedChatListInput n)
  | ["match", "ChatList.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.ChatList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Input.ctorIdx)
        (@SyncCore.ChatList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.ChatList.Input.wanted Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))) rfl (PULift.up fun _ => "wanted"),
      dispatch (Args := SyncCore.ChatList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Input.ctorIdx)
        (@SyncCore.ChatList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.ChatList.Input.unwanted Nat (SyncCore.ChatList.Hole.mk n (SyncCore.ChatList.HoleIndex.mk (n+1) (n+2) (n+3)))) rfl (PULift.up fun _ => "unwanted"),
      dispatch (Args := SyncCore.ChatList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Input.ctorIdx)
        (@SyncCore.ChatList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.ChatList.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Answer.page Nat (n+8))) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.ChatList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Input.ctorIdx)
        (@SyncCore.ChatList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.ChatList.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.ChatList.CommitResult.applied : SyncCore.ChatList.CommitResult)) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.ChatList.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Input.ctorIdx)
        (@SyncCore.ChatList.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.ChatList.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "ChatList.Input"] => return showsQ (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instReprInput [inhabitedP (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instInhabitedInput, defaultP (F := SyncCore.ChatList.Input) @SyncCore.ChatList.instInhabitedInput.default]
  | ["eq", "ChatList.Effect"] => return agree (tableP (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instDecidableEqEffect (allChatListEffect n) (allChatListEffect m)) [tablePAgain (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instDecidableEqEffect.decEq (allChatListEffect n) (allChatListEffect m)]
  | ["repr", "ChatList.Effect"] => return agree (showsP (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instReprEffect.repr (printedChatListEffect n)) [showsQ (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instReprEffect (printedChatListEffect n)]
  | ["argument", "ChatList.Effect"] => return showsAtP (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instReprEffect.repr 1024 (printedChatListEffect n)
  | ["match", "ChatList.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.ChatList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Effect.ctorIdx)
        (@SyncCore.ChatList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.ChatList.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))) rfl (PULift.up fun _ _ => "send"),
      dispatch (Args := SyncCore.ChatList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Effect.ctorIdx)
        (@SyncCore.ChatList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.ChatList.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.ChatList.Plan.mk Nat (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (some (n+9)))) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.ChatList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Effect.ctorIdx)
        (@SyncCore.ChatList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.ChatList.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.ChatList.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.ChatList.Effect.ctorIdx)
        (@SyncCore.ChatList.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.ChatList.Effect.cancel Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel")]
  | ["default", "ChatList.Effect"] => return showsQ (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instReprEffect [inhabitedP (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instInhabitedEffect, defaultP (F := SyncCore.ChatList.Effect) @SyncCore.ChatList.instInhabitedEffect.default]
  | ["eq", "ChatList.Running"] => return agree (table @SyncCore.ChatList.instDecidableEqRunning (allChatListRunning n) (allChatListRunning m)) [tableAgain @SyncCore.ChatList.instDecidableEqRunning.decEq (allChatListRunning n) (allChatListRunning m)]
  | ["repr", "ChatList.Running"] => let xs := printedChatListRunning n; return agree (shows @SyncCore.ChatList.instReprRunning.repr xs) [showsAt (@SyncCore.ChatList.instReprRunning).reprPrec 0 xs]
  | ["argument", "ChatList.Running"] => return showsAt @SyncCore.ChatList.instReprRunning.repr 1024 (printedChatListRunning n)
  | ["match", "ChatList.Running"] => return String.intercalate "," [dispatch (Args := SyncCore.ChatList.Running.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ChatList.Running.ctorIdx)
        (@SyncCore.ChatList.Running.ctorElim (motive := fun _ => String)) 0 (SyncCore.ChatList.Running.request (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4))) (n+2)) rfl (PULift.up fun _ _ _ => "request"),
      dispatch (Args := SyncCore.ChatList.Running.ctorElimType (motive := fun _ => String)) (tag := SyncCore.ChatList.Running.ctorIdx)
        (@SyncCore.ChatList.Running.ctorElim (motive := fun _ => String)) 1 (SyncCore.ChatList.Running.commit (SyncCore.Token.mk n) (SyncCore.ChatList.Hole.mk (n+1) (SyncCore.ChatList.HoleIndex.mk (n+2) (n+3) (n+4)))) rfl (PULift.up fun _ _ => "commit")]
  | ["default", "ChatList.Running"] => return shows (@SyncCore.ChatList.instReprRunning).reprPrec [(@SyncCore.ChatList.instInhabitedRunning).default, @SyncCore.ChatList.instInhabitedRunning.default]
  | ["eq", "ChatList.Waiting"] => return agree (table @SyncCore.ChatList.instDecidableEqWaiting (allChatListWaiting n) (allChatListWaiting m)) [tableAgain @SyncCore.ChatList.instDecidableEqWaiting.decEq (allChatListWaiting n) (allChatListWaiting m)]
  | ["repr", "ChatList.Waiting"] => let xs := printedChatListWaiting n; return agree (shows @SyncCore.ChatList.instReprWaiting.repr xs) [showsAt (@SyncCore.ChatList.instReprWaiting).reprPrec 0 xs]
  | ["argument", "ChatList.Waiting"] => return showsAt @SyncCore.ChatList.instReprWaiting.repr 1024 (printedChatListWaiting n)
  | ["default", "ChatList.Waiting"] => return shows (@SyncCore.ChatList.instReprWaiting).reprPrec [(@SyncCore.ChatList.instInhabitedWaiting).default, @SyncCore.ChatList.instInhabitedWaiting.default]
  | ["eq", "ChatList.State"] => return agree (table @SyncCore.ChatList.instDecidableEqState (allChatListState n) (allChatListState m)) [tableAgain @SyncCore.ChatList.instDecidableEqState.decEq (allChatListState n) (allChatListState m)]
  | ["repr", "ChatList.State"] => let xs := printedChatListState n; return agree (shows @SyncCore.ChatList.instReprState.repr xs) [showsAt (@SyncCore.ChatList.instReprState).reprPrec 0 xs]
  | ["argument", "ChatList.State"] => return showsAt @SyncCore.ChatList.instReprState.repr 1024 (printedChatListState n)
  | ["default", "ChatList.State"] => return shows (@SyncCore.ChatList.instReprState).reprPrec [(@SyncCore.ChatList.instInhabitedState).default, @SyncCore.ChatList.instInhabitedState.default]
  | ["eq", "ChatList.Stepped"] => return agree (tableP (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instDecidableEqStepped (allChatListStepped n) (allChatListStepped m)) [tablePAgain (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instDecidableEqStepped.decEq (allChatListStepped n) (allChatListStepped m)]
  | ["repr", "ChatList.Stepped"] => return agree (showsP (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instReprStepped.repr (printedChatListStepped n)) [showsQ (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instReprStepped (printedChatListStepped n)]
  | ["argument", "ChatList.Stepped"] => return showsAtP (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instReprStepped.repr 1024 (printedChatListStepped n)
  | ["default", "ChatList.Stepped"] => return showsQ (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instReprStepped [inhabitedP (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instInhabitedStepped, defaultP (F := SyncCore.ChatList.Stepped) @SyncCore.ChatList.instInhabitedStepped.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
