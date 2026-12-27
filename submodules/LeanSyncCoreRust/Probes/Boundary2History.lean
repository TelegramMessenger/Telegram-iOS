import SyncCore.History.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.History.instDecidableEqKey.decEq
  SyncCore.History.instReprKey.repr
  SyncCore.History.instInhabitedKey.default
  SyncCore.History.instDecidableEqDirection.decEq
  SyncCore.History.instReprDirection.repr
  SyncCore.History.instInhabitedDirection.default
  SyncCore.History.instDecidableEqShape.decEq
  SyncCore.History.instReprShape.repr
  SyncCore.History.instInhabitedShape.default
  SyncCore.History.instDecidableEqEntry.decEq
  SyncCore.History.instReprEntry.repr
  SyncCore.History.instInhabitedEntry.default
  SyncCore.History.instReprSource.repr
  SyncCore.History.instInhabitedSource.default
  SyncCore.History.instDecidableEqBounds.decEq
  SyncCore.History.instReprBounds.repr
  SyncCore.History.instInhabitedBounds.default
  SyncCore.History.instDecidableEqAnswer.decEq
  SyncCore.History.instReprAnswer.repr
  SyncCore.History.instInhabitedAnswer.default
  SyncCore.History.instDecidableEqPlan.decEq
  SyncCore.History.instReprPlan.repr
  SyncCore.History.instInhabitedPlan.default
  SyncCore.History.instReprCommitResult.repr
  SyncCore.History.instInhabitedCommitResult.default
  SyncCore.History.instDecidableEqInput.decEq
  SyncCore.History.instReprInput.repr
  SyncCore.History.instInhabitedInput.default
  SyncCore.History.instDecidableEqEffect.decEq
  SyncCore.History.instReprEffect.repr
  SyncCore.History.instInhabitedEffect.default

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

private def allHistoryKey (n : Nat) : List (SyncCore.History.Key) :=
  [(SyncCore.History.Key.mk n (some (n+1)) (n+2)),
   (SyncCore.History.Key.mk (n+1) (some (n+1)) (n+2)),
   (SyncCore.History.Key.mk n none (n+2)),
   (SyncCore.History.Key.mk n (some (n+2)) (n+2)),
   (SyncCore.History.Key.mk n (some (n+1)) (n+3))]

private def printedHistoryKey (n : Nat) : List (SyncCore.History.Key) :=
  [(SyncCore.History.Key.mk n (some (n+1)) (n+2)),
   (SyncCore.History.Key.mk n none (n+2))]

private def allHistoryDirection (n : Nat) : List (SyncCore.History.Direction) :=
  [(SyncCore.History.Direction.range n (n+1)),
   (SyncCore.History.Direction.range (n+1) (n+1)),
   (SyncCore.History.Direction.range n (n+2)),
   (SyncCore.History.Direction.around n),
   (SyncCore.History.Direction.around (n+1))]

private def printedHistoryDirection (n : Nat) : List (SyncCore.History.Direction) :=
  [(SyncCore.History.Direction.range n (n+1)),
   (SyncCore.History.Direction.around n)]

private def allHistoryShape (_ : Nat) : List (SyncCore.History.Shape) :=
  [(SyncCore.History.Shape.mk true true true true true true),
   (SyncCore.History.Shape.mk false true true true true true),
   (SyncCore.History.Shape.mk true false true true true true),
   (SyncCore.History.Shape.mk true true false true true true),
   (SyncCore.History.Shape.mk true true true false true true),
   (SyncCore.History.Shape.mk true true true true false true),
   (SyncCore.History.Shape.mk true true true true true false)]

private def printedHistoryShape (_ : Nat) : List (SyncCore.History.Shape) :=
  [(SyncCore.History.Shape.mk true true true true true true),
   (SyncCore.History.Shape.mk false false false false false false)]

private def allHistoryEntry (n : Nat) : List (SyncCore.History.Entry) :=
  [(SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)),
   (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)),
   (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+2) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)),
   (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.around n) (n+2) (SyncCore.History.Shape.mk true true true true true true)),
   (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+3) (SyncCore.History.Shape.mk true true true true true true)),
   (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk false true true true true true))]

private def printedHistoryEntry (n : Nat) : List (SyncCore.History.Entry) :=
  [(SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true))]

private def allHistorySource (_ : Nat) : List (SyncCore.History.Source) :=
  [(SyncCore.History.Source.opener : SyncCore.History.Source),
   (SyncCore.History.Source.view : SyncCore.History.Source),
   (SyncCore.History.Source.sparse : SyncCore.History.Source),
   (SyncCore.History.Source.thread : SyncCore.History.Source),
   (SyncCore.History.Source.preload : SyncCore.History.Source),
   (SyncCore.History.Source.validation : SyncCore.History.Source)]

private def printedHistorySource (_ : Nat) : List (SyncCore.History.Source) :=
  [(SyncCore.History.Source.opener : SyncCore.History.Source),
   (SyncCore.History.Source.view : SyncCore.History.Source),
   (SyncCore.History.Source.sparse : SyncCore.History.Source),
   (SyncCore.History.Source.thread : SyncCore.History.Source),
   (SyncCore.History.Source.preload : SyncCore.History.Source),
   (SyncCore.History.Source.validation : SyncCore.History.Source)]

private def allHistoryBounds (n : Nat) : List (SyncCore.History.Bounds) :=
  [(SyncCore.History.Bounds.mk n (Int.ofNat (n+1)) (n+2) (n+3) (n+4) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk (n+1) (Int.ofNat (n+1)) (n+2) (n+3) (n+4) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk n (Int.ofNat (n+2)) (n+2) (n+3) (n+4) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk n (-(Int.ofNat (n+1))) (n+2) (n+3) (n+4) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk n (Int.ofNat (n+1)) (n+3) (n+3) (n+4) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk n (Int.ofNat (n+1)) (n+2) (n+4) (n+4) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk n (Int.ofNat (n+1)) (n+2) (n+3) (n+5) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk n (Int.ofNat (n+1)) (n+2) (n+3) (n+4) (n+6) (n+6)),
   (SyncCore.History.Bounds.mk n (Int.ofNat (n+1)) (n+2) (n+3) (n+4) (n+5) (n+7))]

private def printedHistoryBounds (n : Nat) : List (SyncCore.History.Bounds) :=
  [(SyncCore.History.Bounds.mk n (Int.ofNat (n+1)) (n+2) (n+3) (n+4) (n+5) (n+6)),
   (SyncCore.History.Bounds.mk n (-(Int.ofNat (n+1))) (n+2) (n+3) (n+4) (n+5) (n+6))]

private def allHistoryAnswer (n : Nat) : List (SyncCore.History.Answer Nat) :=
  [(@SyncCore.History.Answer.page Nat (n+7) [(n+1)] (some (n+2)) (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+8) [(n+1)] (some (n+2)) (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [] (some (n+2)) (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+2)] (some (n+2)) (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+1), (n+1)] (some (n+2)) (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+1)] none (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+1)] (some (n+3)) (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+1)] (some (n+2)) none true),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+1)] (some (n+2)) (some (n+4)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+1)] (some (n+2)) (some (n+3)) false),
   (@SyncCore.History.Answer.notModified Nat : SyncCore.History.Answer Nat),
   (@SyncCore.History.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.History.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.History.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError)),
   (@SyncCore.History.Answer.unavailable Nat : SyncCore.History.Answer Nat)]

private def printedHistoryAnswer (n : Nat) : List (SyncCore.History.Answer Nat) :=
  [(@SyncCore.History.Answer.page Nat (n+7) [(n+1)] (some (n+2)) (some (n+3)) true),
   (@SyncCore.History.Answer.page Nat (n+7) [] none none false),
   (@SyncCore.History.Answer.page Nat (n+7) [(n+1), (n+2)] (some (n+2)) (some (n+3)) true),
   (@SyncCore.History.Answer.notModified Nat : SyncCore.History.Answer Nat),
   (@SyncCore.History.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.History.Answer.unavailable Nat : SyncCore.History.Answer Nat)]

private def allHistoryPlan (n : Nat) : List (SyncCore.History.Plan Nat) :=
  [(@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+3)) [(n+3)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+3)) [(n+3)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) none ((n+2), (n+3)) [(n+3)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+9)) ((n+2), (n+3)) [(n+3)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+3), (n+3)) [(n+3)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+4)) [(n+3)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+3)) []),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+3)) [(n+4)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+3)) [(n+3), (n+3)])]

private def printedHistoryPlan (n : Nat) : List (SyncCore.History.Plan Nat) :=
  [(@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+3)) [(n+3)]),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) none ((n+2), (n+3)) []),
   (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (n+8)) ((n+2), (n+3)) [(n+3), (n+4)])]

private def allHistoryCommitResult (_ : Nat) : List (SyncCore.History.CommitResult) :=
  [(SyncCore.History.CommitResult.applied : SyncCore.History.CommitResult),
   (SyncCore.History.CommitResult.stale : SyncCore.History.CommitResult),
   (SyncCore.History.CommitResult.guarded : SyncCore.History.CommitResult),
   (SyncCore.History.CommitResult.raced : SyncCore.History.CommitResult)]

private def printedHistoryCommitResult (_ : Nat) : List (SyncCore.History.CommitResult) :=
  [(SyncCore.History.CommitResult.applied : SyncCore.History.CommitResult),
   (SyncCore.History.CommitResult.stale : SyncCore.History.CommitResult),
   (SyncCore.History.CommitResult.guarded : SyncCore.History.CommitResult),
   (SyncCore.History.CommitResult.raced : SyncCore.History.CommitResult)]

private def allHistoryInput (n : Nat) : List (SyncCore.History.Input Nat) :=
  [(@SyncCore.History.Input.wanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.wanted Nat (SyncCore.History.Source.view : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.wanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.unwanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.unwanted Nat (SyncCore.History.Source.view : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.unwanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.History.Answer.page Nat (n+8) [(n+2)] (some (n+3)) (some (n+4)) true)),
   (@SyncCore.History.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.History.Answer.page Nat (n+8) [(n+2)] (some (n+3)) (some (n+4)) true)),
   (@SyncCore.History.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.History.Answer.page Nat (n+9) [(n+2)] (some (n+3)) (some (n+4)) true)),
   (@SyncCore.History.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.History.Answer.notModified Nat : SyncCore.History.Answer Nat)),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) [(n+1)]),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk (n+1)) [(n+1)]),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) []),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) [(n+2)]),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) [(n+1), (n+1)]),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) [(n+1)]),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk (n+1)) [(n+1)]),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) []),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) [(n+2)]),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) [(n+1), (n+1)]),
   (@SyncCore.History.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.History.Input.confirmFailed Nat (SyncCore.Token.mk (n+1)) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.History.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.History.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.transient : SyncCore.RequestError)),
   (@SyncCore.History.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.History.CommitResult.applied : SyncCore.History.CommitResult)),
   (@SyncCore.History.Input.committed Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.CommitResult.applied : SyncCore.History.CommitResult)),
   (@SyncCore.History.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.History.CommitResult.stale : SyncCore.History.CommitResult)),
   (@SyncCore.History.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.History.Input.timerFired Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.History.Input.resetPeer Nat n),
   (@SyncCore.History.Input.resetPeer Nat (n+1))]

private def printedHistoryInput (n : Nat) : List (SyncCore.History.Input Nat) :=
  [(@SyncCore.History.Input.wanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.unwanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))),
   (@SyncCore.History.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.History.Answer.page Nat (n+8) [(n+2)] (some (n+3)) (some (n+4)) true)),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) [(n+1)]),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) []),
   (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) [(n+1), (n+2)]),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) [(n+1)]),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) []),
   (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) [(n+1), (n+2)]),
   (@SyncCore.History.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.History.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.History.CommitResult.applied : SyncCore.History.CommitResult)),
   (@SyncCore.History.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.History.Input.resetPeer Nat n)]

private def allHistoryEffect (n : Nat) : List (SyncCore.History.Effect Nat) :=
  [(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+2) (Int.ofNat (n+3)) (n+4) (n+5) (n+6) (n+7) (n+8))),
   (@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+2) (Int.ofNat (n+3)) (n+4) (n+5) (n+6) (n+7) (n+8))),
   (@SyncCore.History.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+2) (Int.ofNat (n+3)) (n+4) (n+5) (n+6) (n+7) (n+8))),
   (@SyncCore.History.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+3)) (n+4) (n+5) (n+6) (n+7) (n+8))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+3), (n+3)) [(n+3)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+4)) [(n+3)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+4)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3), (n+3)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3)] none),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3)] (some (n+12))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2)] (some (n+10))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2)] (some (n+10))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2)] (some (n+10))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [] (some (n+10))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+3)] (some (n+10))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2), (n+2)] (some (n+10))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2)] none),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2)] (some (n+11))),
   (@SyncCore.History.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (some (n+9)) ((n+3), (n+4)) [(n+4)])),
   (@SyncCore.History.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (some (n+9)) ((n+3), (n+4)) [(n+4)])),
   (@SyncCore.History.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (some (n+9)) ((n+3), (n+4)) [(n+4)])),
   (@SyncCore.History.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.History.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.History.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.History.Effect.cancel Nat (SyncCore.Token.mk n)),
   (@SyncCore.History.Effect.cancel Nat (SyncCore.Token.mk (n+1)))]

private def printedHistoryEffect (n : Nat) : List (SyncCore.History.Effect Nat) :=
  [(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+2) (Int.ofNat (n+3)) (n+4) (n+5) (n+6) (n+7) (n+8))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3)] (some (n+11))),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [] none),
   (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3), (n+4)] (some (n+11))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2)] (some (n+10))),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [] none),
   (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2), (n+3)] (some (n+10))),
   (@SyncCore.History.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (some (n+9)) ((n+3), (n+4)) [(n+4)])),
   (@SyncCore.History.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.History.Effect.cancel Nat (SyncCore.Token.mk n))]

@[noinline, nospecialize]
private def ranges (low high : List Nat → Option Nat)
    (around : Nat → List Nat → Option Nat → Option Nat → Bool → Option (Nat × Nat))
    (apart : Nat → Nat → Nat) (insert : Nat → Nat → List Nat → List Nat) (order : Nat → List Nat → List Nat)
    (n : Nat) : String :=
  let a := n+5
  let ids := [a-2, a, a+2]
  let spans := [around a [] none none false, around a ids none none true, around a ids (some 3) none false,
    around a ids none (some 2) false, around a ids none (some 3) false, around a ids none none false]
  s!"{[low [], low [a, n, a-1], high [], high [n, a, a-1]]} {spans} {[apart n a, apart a n, apart a a]} {insert a (a-1) [a+1]} {insert a (a+1) [a-1]} {order a [a+4, a-1, a+1, a-4]}"

@[noinline, nospecialize]
private def confirmations
    (plan : History.Direction → Nat × Nat → List Nat → Nat → List Nat × (Nat × Nat)) (n : Nat) : String :=
  let a := n+5
  let ids := [a+4, a-1, a+1, a-4]
  let results := [plan (.around a) (1, a+10) ids 2, plan (.around a) (1, a+10) ids 0,
    plan (.range n (a+10)) (n, a+10) [n+3, n+1] 1, plan (.range (a+10) n) (n, a+10) [n+3, a+8] 1,
    plan (.around a) (1, a+10) [] 2]
  s!"{results}"

@[noinline, nospecialize]
private def closing (closed : History.Entry → History.Bounds → List Nat → Option Nat → Option Nat → Bool → Nat × Nat)
    (n : Nat) : String :=
  let a := n+5
  let key : History.Key := ⟨n, none, 0⟩
  let bounds : History.Bounds := ⟨a, 0, n, a+100, 0, n-2, a+20⟩
  let around (shape : History.Shape) (count : Nat) : History.Entry := ⟨key, .around a, count, shape⟩
  let ids := [a-2, a+2]
  let results := [closed (around {} 10) bounds [] none none false,
    closed (around { occupied := true } 10) bounds [] none none false,
    closed (around { implicit := true } 10) bounds [a] none none false,
    closed (around {} 10) bounds ids (some 2) none false,
    closed (around { sparseAround := true } 10) bounds ids none none false,
    closed (around { sparseAround := true } 4) bounds ids none none false,
    closed (around { aroundInfers := true } 10) bounds ids (some 2) none false,
    closed ⟨key, .range a (a+10), 10, {}⟩ bounds [a+2, a+5] none none false,
    closed ⟨key, .range (a+10) a, 10, {}⟩ bounds [a+2, a+5] none none false]
  s!"{results}"

@[noinline, nospecialize]
private def requests (bounds : History.Direction → Nat → History.Bounds) (n : Nat) : String :=
  let last := History.int32Max
  let asked : List (History.Direction × Nat) := [(.range n (n+15), 10), (.range 1 last, 500), (.range last last, n),
    (.range (n+15) n, 7), (.range last 1, 7), (.range (last+1) last, 7), (.around (n+45), n+4)]
  " ".intercalate (asked.map fun (direction, count) =>
    let b := bounds direction count
    s!"{b.offsetId},{b.addOffset},{b.limit},{b.maxId},{b.minId},{b.lo},{b.hi}")

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "bounds" => return requests History.bounds n
  | "ranges" =>
    return ranges History.listMin History.listMax History.aroundRange History.dist History.insertByDistance
      History.orderByDistance n
  | "confirm" => return confirmations History.confirmPlan n
  | "closed" => return closing History.closedBy n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "History.Key"] => return agree (table @SyncCore.History.instDecidableEqKey (allHistoryKey n) (allHistoryKey m)) [tableAgain @SyncCore.History.instDecidableEqKey.decEq (allHistoryKey n) (allHistoryKey m)]
  | ["repr", "History.Key"] => let xs := printedHistoryKey n; return agree (shows @SyncCore.History.instReprKey.repr xs) [showsAt (@SyncCore.History.instReprKey).reprPrec 0 xs]
  | ["argument", "History.Key"] => return showsAt @SyncCore.History.instReprKey.repr 1024 (printedHistoryKey n)
  | ["default", "History.Key"] => return shows (@SyncCore.History.instReprKey).reprPrec [(@SyncCore.History.instInhabitedKey).default, @SyncCore.History.instInhabitedKey.default]
  | ["eq", "History.Direction"] => return agree (table @SyncCore.History.instDecidableEqDirection (allHistoryDirection n) (allHistoryDirection m)) [tableAgain @SyncCore.History.instDecidableEqDirection.decEq (allHistoryDirection n) (allHistoryDirection m)]
  | ["repr", "History.Direction"] => let xs := printedHistoryDirection n; return agree (shows @SyncCore.History.instReprDirection.repr xs) [showsAt (@SyncCore.History.instReprDirection).reprPrec 0 xs]
  | ["argument", "History.Direction"] => return showsAt @SyncCore.History.instReprDirection.repr 1024 (printedHistoryDirection n)
  | ["match", "History.Direction"] => return String.intercalate "," [dispatch (Args := SyncCore.History.Direction.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Direction.ctorIdx)
        (@SyncCore.History.Direction.ctorElim (motive := fun _ => String)) 0 (SyncCore.History.Direction.range n (n+1)) rfl (PULift.up fun _ _ => "range"),
      dispatch (Args := SyncCore.History.Direction.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Direction.ctorIdx)
        (@SyncCore.History.Direction.ctorElim (motive := fun _ => String)) 1 (SyncCore.History.Direction.around n) rfl (PULift.up fun _ => "around")]
  | ["default", "History.Direction"] => return shows (@SyncCore.History.instReprDirection).reprPrec [(@SyncCore.History.instInhabitedDirection).default, @SyncCore.History.instInhabitedDirection.default]
  | ["eq", "History.Shape"] => return agree (table @SyncCore.History.instDecidableEqShape (allHistoryShape n) (allHistoryShape m)) [tableAgain @SyncCore.History.instDecidableEqShape.decEq (allHistoryShape n) (allHistoryShape m)]
  | ["repr", "History.Shape"] => let xs := printedHistoryShape n; return agree (shows @SyncCore.History.instReprShape.repr xs) [showsAt (@SyncCore.History.instReprShape).reprPrec 0 xs]
  | ["argument", "History.Shape"] => return showsAt @SyncCore.History.instReprShape.repr 1024 (printedHistoryShape n)
  | ["default", "History.Shape"] => return shows (@SyncCore.History.instReprShape).reprPrec [(@SyncCore.History.instInhabitedShape).default, @SyncCore.History.instInhabitedShape.default]
  | ["eq", "History.Entry"] => return agree (table @SyncCore.History.instDecidableEqEntry (allHistoryEntry n) (allHistoryEntry m)) [tableAgain @SyncCore.History.instDecidableEqEntry.decEq (allHistoryEntry n) (allHistoryEntry m)]
  | ["repr", "History.Entry"] => let xs := printedHistoryEntry n; return agree (shows @SyncCore.History.instReprEntry.repr xs) [showsAt (@SyncCore.History.instReprEntry).reprPrec 0 xs]
  | ["argument", "History.Entry"] => return showsAt @SyncCore.History.instReprEntry.repr 1024 (printedHistoryEntry n)
  | ["default", "History.Entry"] => return shows (@SyncCore.History.instReprEntry).reprPrec [(@SyncCore.History.instInhabitedEntry).default, @SyncCore.History.instInhabitedEntry.default]
  | ["eq", "History.Source"] => return agree (table @SyncCore.History.instDecidableEqSource (allHistorySource n) (allHistorySource m)) []
  | ["repr", "History.Source"] => let xs := printedHistorySource n; return agree (shows @SyncCore.History.instReprSource.repr xs) [showsAt (@SyncCore.History.instReprSource).reprPrec 0 xs]
  | ["argument", "History.Source"] => return showsAt @SyncCore.History.instReprSource.repr 1024 (printedHistorySource n)
  | ["match", "History.Source"] => return String.intercalate "," [dispatch (Args := SyncCore.History.Source.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Source.ctorIdx)
        (@SyncCore.History.Source.ctorElim (motive := fun _ => String)) 0 (SyncCore.History.Source.opener : SyncCore.History.Source) rfl (PULift.up "opener"),
      dispatch (Args := SyncCore.History.Source.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Source.ctorIdx)
        (@SyncCore.History.Source.ctorElim (motive := fun _ => String)) 1 (SyncCore.History.Source.view : SyncCore.History.Source) rfl (PULift.up "view"),
      dispatch (Args := SyncCore.History.Source.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Source.ctorIdx)
        (@SyncCore.History.Source.ctorElim (motive := fun _ => String)) 2 (SyncCore.History.Source.sparse : SyncCore.History.Source) rfl (PULift.up "sparse"),
      dispatch (Args := SyncCore.History.Source.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Source.ctorIdx)
        (@SyncCore.History.Source.ctorElim (motive := fun _ => String)) 3 (SyncCore.History.Source.thread : SyncCore.History.Source) rfl (PULift.up "thread"),
      dispatch (Args := SyncCore.History.Source.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Source.ctorIdx)
        (@SyncCore.History.Source.ctorElim (motive := fun _ => String)) 4 (SyncCore.History.Source.preload : SyncCore.History.Source) rfl (PULift.up "preload"),
      dispatch (Args := SyncCore.History.Source.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.Source.ctorIdx)
        (@SyncCore.History.Source.ctorElim (motive := fun _ => String)) 5 (SyncCore.History.Source.validation : SyncCore.History.Source) rfl (PULift.up "validation")]
  | ["default", "History.Source"] => return shows (@SyncCore.History.instReprSource).reprPrec [(@SyncCore.History.instInhabitedSource).default, @SyncCore.History.instInhabitedSource.default]
  | ["eq", "History.Bounds"] => return agree (table @SyncCore.History.instDecidableEqBounds (allHistoryBounds n) (allHistoryBounds m)) [tableAgain @SyncCore.History.instDecidableEqBounds.decEq (allHistoryBounds n) (allHistoryBounds m)]
  | ["repr", "History.Bounds"] => let xs := printedHistoryBounds n; return agree (shows @SyncCore.History.instReprBounds.repr xs) [showsAt (@SyncCore.History.instReprBounds).reprPrec 0 xs]
  | ["argument", "History.Bounds"] => return showsAt @SyncCore.History.instReprBounds.repr 1024 (printedHistoryBounds n)
  | ["default", "History.Bounds"] => return shows (@SyncCore.History.instReprBounds).reprPrec [(@SyncCore.History.instInhabitedBounds).default, @SyncCore.History.instInhabitedBounds.default]
  | ["eq", "History.Answer"] => return agree (tableP (F := SyncCore.History.Answer) @SyncCore.History.instDecidableEqAnswer (allHistoryAnswer n) (allHistoryAnswer m)) [tablePAgain (F := SyncCore.History.Answer) @SyncCore.History.instDecidableEqAnswer.decEq (allHistoryAnswer n) (allHistoryAnswer m)]
  | ["repr", "History.Answer"] => return agree (showsP (F := SyncCore.History.Answer) @SyncCore.History.instReprAnswer.repr (printedHistoryAnswer n)) [showsQ (F := SyncCore.History.Answer) @SyncCore.History.instReprAnswer (printedHistoryAnswer n)]
  | ["argument", "History.Answer"] => return showsAtP (F := SyncCore.History.Answer) @SyncCore.History.instReprAnswer.repr 1024 (printedHistoryAnswer n)
  | ["match", "History.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.History.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Answer.ctorIdx)
        (@SyncCore.History.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.History.Answer.page Nat (n+7) [(n+1)] (some (n+2)) (some (n+3)) true) rfl (PULift.up fun _ _ _ _ _ => "page"),
      dispatch (Args := SyncCore.History.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Answer.ctorIdx)
        (@SyncCore.History.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.History.Answer.notModified Nat : SyncCore.History.Answer Nat) rfl (PULift.up "notModified"),
      dispatch (Args := SyncCore.History.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Answer.ctorIdx)
        (@SyncCore.History.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.History.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed"),
      dispatch (Args := SyncCore.History.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Answer.ctorIdx)
        (@SyncCore.History.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.History.Answer.unavailable Nat : SyncCore.History.Answer Nat) rfl (PULift.up "unavailable")]
  | ["default", "History.Answer"] => return showsQ (F := SyncCore.History.Answer) @SyncCore.History.instReprAnswer [inhabitedP (F := SyncCore.History.Answer) @SyncCore.History.instInhabitedAnswer, defaultP (F := SyncCore.History.Answer) @SyncCore.History.instInhabitedAnswer.default]
  | ["eq", "History.Plan"] => return agree (tableP (F := SyncCore.History.Plan) @SyncCore.History.instDecidableEqPlan (allHistoryPlan n) (allHistoryPlan m)) [tablePAgain (F := SyncCore.History.Plan) @SyncCore.History.instDecidableEqPlan.decEq (allHistoryPlan n) (allHistoryPlan m)]
  | ["repr", "History.Plan"] => return agree (showsP (F := SyncCore.History.Plan) @SyncCore.History.instReprPlan.repr (printedHistoryPlan n)) [showsQ (F := SyncCore.History.Plan) @SyncCore.History.instReprPlan (printedHistoryPlan n)]
  | ["argument", "History.Plan"] => return showsAtP (F := SyncCore.History.Plan) @SyncCore.History.instReprPlan.repr 1024 (printedHistoryPlan n)
  | ["default", "History.Plan"] => return showsQ (F := SyncCore.History.Plan) @SyncCore.History.instReprPlan [inhabitedP (F := SyncCore.History.Plan) @SyncCore.History.instInhabitedPlan, defaultP (F := SyncCore.History.Plan) @SyncCore.History.instInhabitedPlan.default]
  | ["eq", "History.CommitResult"] => return agree (table @SyncCore.History.instDecidableEqCommitResult (allHistoryCommitResult n) (allHistoryCommitResult m)) []
  | ["repr", "History.CommitResult"] => let xs := printedHistoryCommitResult n; return agree (shows @SyncCore.History.instReprCommitResult.repr xs) [showsAt (@SyncCore.History.instReprCommitResult).reprPrec 0 xs]
  | ["argument", "History.CommitResult"] => return showsAt @SyncCore.History.instReprCommitResult.repr 1024 (printedHistoryCommitResult n)
  | ["match", "History.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.History.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.CommitResult.ctorIdx)
        (@SyncCore.History.CommitResult.ctorElim (motive := fun _ => String)) 0 (SyncCore.History.CommitResult.applied : SyncCore.History.CommitResult) rfl (PULift.up "applied"),
      dispatch (Args := SyncCore.History.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.CommitResult.ctorIdx)
        (@SyncCore.History.CommitResult.ctorElim (motive := fun _ => String)) 1 (SyncCore.History.CommitResult.stale : SyncCore.History.CommitResult) rfl (PULift.up "stale"),
      dispatch (Args := SyncCore.History.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.CommitResult.ctorIdx)
        (@SyncCore.History.CommitResult.ctorElim (motive := fun _ => String)) 2 (SyncCore.History.CommitResult.guarded : SyncCore.History.CommitResult) rfl (PULift.up "guarded"),
      dispatch (Args := SyncCore.History.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.History.CommitResult.ctorIdx)
        (@SyncCore.History.CommitResult.ctorElim (motive := fun _ => String)) 3 (SyncCore.History.CommitResult.raced : SyncCore.History.CommitResult) rfl (PULift.up "raced")]
  | ["default", "History.CommitResult"] => return shows (@SyncCore.History.instReprCommitResult).reprPrec [(@SyncCore.History.instInhabitedCommitResult).default, @SyncCore.History.instInhabitedCommitResult.default]
  | ["eq", "History.Input"] => return agree (tableP (F := SyncCore.History.Input) @SyncCore.History.instDecidableEqInput (allHistoryInput n) (allHistoryInput m)) [tablePAgain (F := SyncCore.History.Input) @SyncCore.History.instDecidableEqInput.decEq (allHistoryInput n) (allHistoryInput m)]
  | ["repr", "History.Input"] => return agree (showsP (F := SyncCore.History.Input) @SyncCore.History.instReprInput.repr (printedHistoryInput n)) [showsQ (F := SyncCore.History.Input) @SyncCore.History.instReprInput (printedHistoryInput n)]
  | ["argument", "History.Input"] => return showsAtP (F := SyncCore.History.Input) @SyncCore.History.instReprInput.repr 1024 (printedHistoryInput n)
  | ["match", "History.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.History.Input.wanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))) rfl (PULift.up fun _ _ => "wanted"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.History.Input.unwanted Nat (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))) rfl (PULift.up fun _ _ => "unwanted"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.History.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.History.Answer.page Nat (n+8) [(n+2)] (some (n+3)) (some (n+4)) true)) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.History.Input.candidates Nat (SyncCore.Token.mk n) [(n+1)]) rfl (PULift.up fun _ _ => "candidates"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.History.Input.confirmed Nat (SyncCore.Token.mk n) [(n+1)]) rfl (PULift.up fun _ _ => "confirmed"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.History.Input.confirmFailed Nat (SyncCore.Token.mk n) (SyncCore.RequestError.floodWait (n+1))) rfl (PULift.up fun _ _ => "confirmFailed"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 6 (@SyncCore.History.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.History.CommitResult.applied : SyncCore.History.CommitResult)) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 7 (@SyncCore.History.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired"),
      dispatch (Args := SyncCore.History.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Input.ctorIdx)
        (@SyncCore.History.Input.ctorElim (H := Nat) (motive := fun _ => String)) 8 (@SyncCore.History.Input.resetPeer Nat n) rfl (PULift.up fun _ => "resetPeer")]
  | ["default", "History.Input"] => return showsQ (F := SyncCore.History.Input) @SyncCore.History.instReprInput [inhabitedP (F := SyncCore.History.Input) @SyncCore.History.instInhabitedInput, defaultP (F := SyncCore.History.Input) @SyncCore.History.instInhabitedInput.default]
  | ["eq", "History.Effect"] => return agree (tableP (F := SyncCore.History.Effect) @SyncCore.History.instDecidableEqEffect (allHistoryEffect n) (allHistoryEffect m)) [tablePAgain (F := SyncCore.History.Effect) @SyncCore.History.instDecidableEqEffect.decEq (allHistoryEffect n) (allHistoryEffect m)]
  | ["repr", "History.Effect"] => return agree (showsP (F := SyncCore.History.Effect) @SyncCore.History.instReprEffect.repr (printedHistoryEffect n)) [showsQ (F := SyncCore.History.Effect) @SyncCore.History.instReprEffect (printedHistoryEffect n)]
  | ["argument", "History.Effect"] => return showsAtP (F := SyncCore.History.Effect) @SyncCore.History.instReprEffect.repr 1024 (printedHistoryEffect n)
  | ["match", "History.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.History.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Effect.ctorIdx)
        (@SyncCore.History.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.History.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+2) (Int.ofNat (n+3)) (n+4) (n+5) (n+6) (n+7) (n+8))) rfl (PULift.up fun _ _ _ => "send"),
      dispatch (Args := SyncCore.History.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Effect.ctorIdx)
        (@SyncCore.History.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.History.Effect.readCandidates Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) ((n+2), (n+3)) [(n+3)] (some (n+11))) rfl (PULift.up fun _ _ _ _ _ => "readCandidates"),
      dispatch (Args := SyncCore.History.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Effect.ctorIdx)
        (@SyncCore.History.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.History.Effect.confirm Nat (SyncCore.Token.mk n) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) [(n+2)] (some (n+10))) rfl (PULift.up fun _ _ _ _ => "confirm"),
      dispatch (Args := SyncCore.History.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Effect.ctorIdx)
        (@SyncCore.History.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.History.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.History.Plan.mk Nat (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)) (some (n+9)) ((n+3), (n+4)) [(n+4)])) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.History.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Effect.ctorIdx)
        (@SyncCore.History.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.History.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.History.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Effect.ctorIdx)
        (@SyncCore.History.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.History.Effect.cancel Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel")]
  | ["default", "History.Effect"] => return showsQ (F := SyncCore.History.Effect) @SyncCore.History.instReprEffect [inhabitedP (F := SyncCore.History.Effect) @SyncCore.History.instInhabitedEffect, defaultP (F := SyncCore.History.Effect) @SyncCore.History.instInhabitedEffect.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
