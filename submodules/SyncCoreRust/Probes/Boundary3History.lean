import SyncCore.History.Host

open SyncCore

attribute [local instance_reducible]
  SyncCore.History.instDecidableEqStage.decEq
  SyncCore.History.instReprStage.repr
  SyncCore.History.instInhabitedStage.default
  SyncCore.History.instDecidableEqFill.decEq
  SyncCore.History.instReprFill.repr
  SyncCore.History.instInhabitedFill.default
  SyncCore.History.instDecidableEqWaiting.decEq
  SyncCore.History.instReprWaiting.repr
  SyncCore.History.instInhabitedWaiting.default
  SyncCore.History.instDecidableEqState.decEq
  SyncCore.History.instReprState.repr
  SyncCore.History.instInhabitedState.default
  SyncCore.History.instDecidableEqStepped.decEq
  SyncCore.History.instReprStepped.repr
  SyncCore.History.instInhabitedStepped.default
  SyncCore.History.instDecidableEqIdRange.decEq
  SyncCore.History.instReprIdRange.repr
  SyncCore.History.instInhabitedIdRange.default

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

private def allHistoryStage (n : Nat) : List (SyncCore.History.Stage Nat) :=
  [(@SyncCore.History.Stage.request Nat n),
   (@SyncCore.History.Stage.request Nat (n+1)),
   (@SyncCore.History.Stage.reading Nat (some (n+7)) ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.reading Nat none ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.reading Nat (some (n+8)) ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.reading Nat (some (n+7)) ((n+2), (n+2)) (n+2)),
   (@SyncCore.History.Stage.reading Nat (some (n+7)) ((n+1), (n+3)) (n+2)),
   (@SyncCore.History.Stage.reading Nat (some (n+7)) ((n+1), (n+2)) (n+3)),
   (@SyncCore.History.Stage.confirming Nat (some (n+7)) ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.confirming Nat none ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.confirming Nat (some (n+8)) ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.confirming Nat (some (n+7)) ((n+2), (n+2)) (n+2)),
   (@SyncCore.History.Stage.confirming Nat (some (n+7)) ((n+1), (n+3)) (n+2)),
   (@SyncCore.History.Stage.confirming Nat (some (n+7)) ((n+1), (n+2)) (n+3)),
   (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat)]

private def printedHistoryStage (n : Nat) : List (SyncCore.History.Stage Nat) :=
  [(@SyncCore.History.Stage.request Nat n),
   (@SyncCore.History.Stage.reading Nat (some (n+7)) ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.reading Nat none ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.confirming Nat (some (n+7)) ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.confirming Nat none ((n+1), (n+2)) (n+2)),
   (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat)]

private def allHistoryFill (n : Nat) : List (SyncCore.History.Fill Nat) :=
  [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+3)) (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.request Nat (n+3))),
   (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+3)) (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.request Nat (n+3))),
   (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.History.Source.view : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+3)) (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.request Nat (n+3))),
   (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+3)) (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.request Nat (n+3))),
   (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+3)) (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.request Nat (n+4))),
   (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+3)) (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.reading Nat (some (n+7)) ((n+1), (n+2)) (n+2)))]

private def printedHistoryFill (n : Nat) : List (SyncCore.History.Fill Nat) :=
  [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk n) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) (some (n+3)) (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.request Nat (n+3)))]

private def allHistoryWaiting (n : Nat) : List (SyncCore.History.Waiting) :=
  [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) none (n+2)),
   (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+2))) (n+2)),
   (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+1))) (n+3))]

private def printedHistoryWaiting (n : Nat) : List (SyncCore.History.Waiting) :=
  [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+1))) (n+2)),
   (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk n (some (n+1)) (n+2)) (SyncCore.History.Direction.range (n+1) (n+2)) (n+2) (SyncCore.History.Shape.mk true true true true true true)) none (n+2))]

private def allHistoryState (n : Nat) : List (SyncCore.History.State Nat) :=
  [(@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.view : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))), ((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+2)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat)), (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+4) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4))), ((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+5))]

private def printedHistoryState (n : Nat) : List (SyncCore.History.State Nat) :=
  [(@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)),
   (@SyncCore.History.State.mk Nat [] [] [] [] (n+4)),
   (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))), ((SyncCore.History.Source.view : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true))), ((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) (some (n+2)) (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat)), (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+2)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat)), (@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4)), (SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4))), ((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+4) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4))), ((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) (some (n+4)) (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4))]

private def allHistoryStepped (n : Nat) : List (SyncCore.History.Stepped Nat) :=
  [(@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9)))]),
   (@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9)))]),
   (@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[]),
   (@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9)))]),
   (@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9))), (@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9)))])]

private def printedHistoryStepped (n : Nat) : List (SyncCore.History.Stepped Nat) :=
  [(@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9)))]),
   (@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[]),
   (@SyncCore.History.Stepped.mk Nat (@SyncCore.History.State.mk Nat [((SyncCore.History.Source.opener : SyncCore.History.Source), (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+1) none (n+3)) (SyncCore.History.Direction.range (n+2) (n+3)) (n+3) (SyncCore.History.Shape.mk true true true true true true)))] [(@SyncCore.History.Fill.mk Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Source.opener : SyncCore.History.Source) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)) (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat))] [(SyncCore.History.Waiting.mk (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (some (SyncCore.Token.mk (n+3))) (n+4))] [((SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+3) none (n+5)) (SyncCore.History.Direction.range (n+4) (n+5)) (n+5) (SyncCore.History.Shape.mk true true true true true true)), (SyncCore.Token.mk (n+4)))] (n+4)) #[(@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9))), (@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+2)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9))), (@SyncCore.History.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.History.Entry.mk (SyncCore.History.Key.mk (n+2) none (n+4)) (SyncCore.History.Direction.range (n+3) (n+4)) (n+4) (SyncCore.History.Shape.mk true true true true true true)) (SyncCore.History.Bounds.mk (n+3) (Int.ofNat (n+4)) (n+5) (n+6) (n+7) (n+8) (n+9)))])]

private def allHistoryIdRange (n : Nat) : List (SyncCore.History.IdRange) :=
  [(SyncCore.History.IdRange.mk n (n+1)),
   (SyncCore.History.IdRange.mk (n+1) (n+1)),
   (SyncCore.History.IdRange.mk n (n+2))]

private def printedHistoryIdRange (n : Nat) : List (SyncCore.History.IdRange) :=
  [(SyncCore.History.IdRange.mk n (n+1))]

private def hsNum (n : Nat) : String :=
  if n == 2147483646 then "T" else if n == 2147483647 then "M" else toString n

private def hsIds (l : List Nat) : String := "[" ++ ",".intercalate (l.map toString) ++ "]"

private def hsEntry (e : History.Entry) : String :=
  match e.key.peer, e.direction with
  | 1, .range _ _ => "A"
  | 1, .around _ => "B"
  | 2, _ => "C"
  | 3, _ => "D"
  | 4, _ => "E"
  | 5, _ => "F"
  | _, _ => "?"

private def hsSource : History.Source → String
  | .opener => "o"
  | .view => "v"
  | .sparse => "s"
  | .thread => "t"
  | .preload => "p"
  | .validation => "x"

private def hsContent : Option Nat → String
  | some c => toString c
  | none => "-"

private def hsRange (r : History.IdRange) : String := s!"{r.lo}-{r.hi}"

private def hsBounds (b : History.Bounds) : String :=
  s!"{b.offsetId}/{b.addOffset}/{b.limit}/{hsNum b.maxId}/{b.minId}/{b.lo}-{hsNum b.hi}"

private def hsEffect {H : Type} (content : Option H → String) : History.HostEffect H → String
  | .send t e b => s!"send({t.n},{hsEntry e},{hsBounds b})"
  | .readCandidates t e closed ids c => s!"read({t.n},{hsEntry e},{hsRange closed},{hsIds ids},{content c})"
  | .confirm t e batch c => s!"confirm({t.n},{hsEntry e},{hsIds batch},{content c})"
  | .commit t plan =>
    s!"commit({t.n},{hsEntry plan.entry},{hsRange plan.closed},{hsIds plan.gone},{content plan.content})"
  | .startTimer t millis => s!"timer({t.n},{millis})"
  | .cancel t => s!"cancel({t.n})"

private def hsEffects {H : Type} (content : Option H → String) (l : List (History.HostEffect H)) : String :=
  if l.isEmpty then "-" else " ".intercalate (l.map (hsEffect content))

private def hsStage {H : Type} (content : Option H → String) : History.Stage H → String
  | .request f => s!"q{f}"
  | .reading c closed f => s!"g({content c},{closed.1}-{closed.2},{f})"
  | .confirming c closed f => s!"k({content c},{closed.1}-{closed.2},{f})"
  | .committing => "c"

private def hsState {H : Type} (content : Option H → String) (s : History.State H) : String :=
  let wanted := ",".intercalate (s.wanted.map fun w => s!"{hsSource w.1}:{hsEntry w.2}")
  let running := ",".intercalate (s.running.map fun f =>
    s!"{f.token.n}:{hsSource f.source}:{hsEntry f.entry}:{hsStage content f.stage}")
  let waiting := ",".intercalate (s.waiting.map fun w =>
    let timer := match w.timer with | some t => toString t.n | none => "-"
    s!"{hsEntry w.entry}:{timer}f{w.failures}")
  let paused := ",".intercalate (s.paused.map fun p => s!"{hsEntry p.1}:{p.2.n}")
  s!"w[{wanted}] r[{running}] b[{waiting}] p[{paused}] n{s.nextToken}"

private def hsA (n : Nat) : History.Entry := ⟨⟨1, none, 0⟩, .range (n + 5) 1, 100, { reconciles := true }⟩

private def hsB (n : Nat) : History.Entry := ⟨⟨1, none, 0⟩, .around (n + 45), 100, {}⟩

private def hsC (n : Nat) : History.Entry := ⟨⟨2, none, 0⟩, .range n 20, 100, {}⟩

private def hsD (n : Nat) : History.Entry := ⟨⟨3, none, 0⟩, .around (n + 2), 100, {}⟩

private def hsE (n : Nat) : History.Entry := ⟨⟨4, none, 0⟩, .range (n + 25) 1, 60, {}⟩

private def hsF (n : Nat) : History.Entry := ⟨⟨5, none, 0⟩, .range (n + 25) 1, 60, {}⟩

@[noinline, nospecialize]
private def hsHostEarlier (s : History.State Handle) (i : History.Input Handle) : String :=
  let r := History.Host.historyStep s i
  let content : Option Handle → String := fun c => if c.isSome then "+" else "-"
  hsEffects content r.2.toList ++ " " ++ hsState content r.1

@[noinline, nospecialize]
private def hsHostLater (s : History.State Handle) (i : History.Input Handle) :
    History.State Handle × Array (History.HostEffect Handle) :=
  History.Host.historyStep s i

private def hsHost : History.State Handle → List (History.Input Handle) → List String
  | s, [] => [hsState (fun c => if c.isSome then "+" else "-") s]
  | s, i :: rest =>
    let content : Option Handle → String := fun c => if c.isSome then "+" else "-"
    let first := hsHostEarlier s i
    let next := hsHostLater s i
    let effects := hsEffects content next.2.toList
    let second := effects ++ " " ++ hsState content next.1
    (if first == second then effects else "differ " ++ first ++ " ~ " ++ second) :: hsHost next.1 rest

@[noinline, nospecialize]
private def hsShown (r : History.Stepped Nat) : String :=
  hsEffects hsContent (r.effects.map History.Effect.toHost).toList ++ " " ++ hsState hsContent r.state

@[noinline, nospecialize]
private def hsEarlier (s : History.State Nat) (i : History.Input Nat) : String := hsShown (History.State.step s i)

@[noinline, nospecialize]
private def hsLater (s : History.State Nat) (i : History.Input Nat) : History.Stepped Nat := History.State.step s i

private def hsSegment : History.State Nat → List (History.Input Nat) → List String × History.State Nat
  | s, [] => ([hsState hsContent s], s)
  | s, i :: rest =>
    let first := hsEarlier s i
    let next := hsLater s i
    let effects := hsEffects hsContent (next.effects.map History.Effect.toHost).toList
    let second := effects ++ " " ++ hsState hsContent next.state
    let line := if first == second then effects else "differ " ++ first ++ " ~ " ++ second
    let tail := hsSegment next.state rest
    (line :: tail.1, tail.2)

private def hsSlotCase (n : Nat) : String :=
  let inputs : List (History.Input Handle) :=
    [.wanted .preload (hsA n), .wanted .view (hsB n), .wanted .preload (hsC n), .wanted .preload (hsD n),
     .wanted .preload (hsE n), .wanted .preload (hsF n), .wanted .preload (hsF n), .unwanted .preload (hsE n),
     .unwanted .view (hsB n), .unwanted .preload (hsA n), .unwanted .view (hsE n)]
  " ; ".intercalate (hsHost History.Host.historyInitial inputs)

private def hsFlowCase (n : Nat) : String :=
  let opening : List (History.Input Nat) :=
    [.wanted .view (hsA n), .answered ⟨0⟩ (.page 77 [8, 6] none none false),
     .answered ⟨0⟩ (.page 77 [8, 6] none none false), .candidates ⟨0⟩ [2], .candidates ⟨1⟩ [9, 7], .confirmed ⟨1⟩ [],
     .confirmed ⟨2⟩ [7], .candidates ⟨3⟩ [1], .confirmed ⟨3⟩ [1], .confirmFailed ⟨3⟩ .transient,
     .answered ⟨3⟩ .notModified, .unwanted .view (hsA n), .wanted .view (hsB n), .committed ⟨3⟩ .applied]
  let retrying : List (History.Input Nat) :=
    [.wanted .view (hsA n), .timerFired ⟨99⟩, .answered ⟨5⟩ (.failed .transient), .timerFired ⟨4⟩,
     .answered ⟨7⟩ .notModified, .candidates ⟨8⟩ [], .committed ⟨9⟩ .raced, .timerFired ⟨6⟩,
     .answered ⟨11⟩ (.failed (.floodWait 3)), .timerFired ⟨10⟩, .answered ⟨13⟩ (.page n [] none none false),
     .candidates ⟨14⟩ [3], .confirmFailed ⟨15⟩ .transient]
  let leaving : List (History.Input Nat) := [.resetPeer 1, .unwanted .view (hsB n), .unwanted .view (hsA n)]
  let first := hsSegment History.initial opening
  let second := hsSegment first.2 retrying
  let third := hsSegment second.2 leaving
  " ; ".intercalate (first.1 ++ second.1 ++ third.1)

private def hsEndCase (n : Nat) : String :=
  let inputs : List (History.Input Nat) :=
    [.wanted .view (hsC n), .answered ⟨0⟩ (.failed (.definite 400 "X")), .wanted .opener (hsC n),
     .answered ⟨2⟩ .unavailable, .resetPeer 2, .answered ⟨4⟩ (.page 9 [12, 8] none none false),
     .wanted .view (hsD n), .confirmFailed ⟨6⟩ (.definite 400 "X"), .committed ⟨5⟩ .stale,
     .answered ⟨6⟩ (.page 1 [7] (some 1) none false), .committed ⟨8⟩ .guarded, .timerFired ⟨7⟩,
     .wanted .view (hsA n), .answered ⟨11⟩ (.page 3 [4] none none false), .candidates ⟨12⟩ [n],
     .confirmFailed ⟨13⟩ (.definite 400 "X")]
  " ; ".intercalate (hsSegment History.initial inputs).1

private def hsStaleCase (n : Nat) : String :=
  let fill : History.Fill Nat := ⟨⟨0⟩, .view, hsA n, .committing⟩
  let state : History.State Nat :=
    ⟨[(.view, hsA n)], [fill], [⟨hsA n, none, 2⟩], [(hsA n, ⟨n⟩), (hsC n, ⟨6⟩)], 7⟩
  " ; ".intercalate (hsSegment state [.committed ⟨0⟩ .applied]).1

@[noinline, nospecialize]
private def hsBlank (start : {H : Type} → History.State H)
    (plan : {H : Type} → Inhabited (History.HostPlan H))
    (effect : {H : Type} → Inhabited (History.HostEffect H)) (n : Nat) : String :=
  let blank : History.HostPlan Nat := (@plan Nat).default
  let fallback : History.HostEffect Nat := (@effect Nat).default
  let shape := s!"{blank.entry.key.peer}/{blank.entry.count}/{hsContent blank.content}/{hsRange blank.closed}"
  s!"{hsState hsContent (@start Nat)} {shape}/{hsIds blank.gone} {hsEffect hsContent fallback} {n}"

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "slots" => return hsSlotCase n
  | "flow" => return hsFlowCase n
  | "ends" => return hsEndCase n
  | "stale" => return hsStaleCase n
  | "blank" => return hsBlank @History.initial @History.instInhabitedHostPlan @History.instInhabitedHostEffect n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "History.Stage"] => return agree (tableP (F := SyncCore.History.Stage) @SyncCore.History.instDecidableEqStage (allHistoryStage n) (allHistoryStage m)) [tableP (F := SyncCore.History.Stage) @SyncCore.History.instDecidableEqStage.decEq (allHistoryStage n) (allHistoryStage m)]
  | ["repr", "History.Stage"] => let xs := printedHistoryStage n; return agree (showsP (F := SyncCore.History.Stage) @SyncCore.History.instReprStage.repr xs) [showsQ (F := SyncCore.History.Stage) @SyncCore.History.instReprStage xs]
  | ["argument", "History.Stage"] => return showsAtP (F := SyncCore.History.Stage) @SyncCore.History.instReprStage.repr 1024 (printedHistoryStage n)
  | ["match", "History.Stage"] => return String.intercalate "," [dispatch (Args := SyncCore.History.Stage.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Stage.ctorIdx)
        (@SyncCore.History.Stage.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.History.Stage.request Nat n) rfl (PULift.up fun _ => "request"),
      dispatch (Args := SyncCore.History.Stage.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Stage.ctorIdx)
        (@SyncCore.History.Stage.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.History.Stage.reading Nat (some (n+7)) ((n+1), (n+2)) (n+2)) rfl (PULift.up fun _ _ _ => "reading"),
      dispatch (Args := SyncCore.History.Stage.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Stage.ctorIdx)
        (@SyncCore.History.Stage.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.History.Stage.confirming Nat (some (n+7)) ((n+1), (n+2)) (n+2)) rfl (PULift.up fun _ _ _ => "confirming"),
      dispatch (Args := SyncCore.History.Stage.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.History.Stage.ctorIdx)
        (@SyncCore.History.Stage.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.History.Stage.committing Nat : SyncCore.History.Stage Nat) rfl (PULift.up "committing")]
  | ["default", "History.Stage"] => return showsQ (F := SyncCore.History.Stage) @SyncCore.History.instReprStage [inhabitedP (F := SyncCore.History.Stage) @SyncCore.History.instInhabitedStage, defaultP (F := SyncCore.History.Stage) @SyncCore.History.instInhabitedStage.default]
  | ["eq", "History.Fill"] => return agree (tableP (F := SyncCore.History.Fill) @SyncCore.History.instDecidableEqFill (allHistoryFill n) (allHistoryFill m)) [tableP (F := SyncCore.History.Fill) @SyncCore.History.instDecidableEqFill.decEq (allHistoryFill n) (allHistoryFill m)]
  | ["repr", "History.Fill"] => let xs := printedHistoryFill n; return agree (showsP (F := SyncCore.History.Fill) @SyncCore.History.instReprFill.repr xs) [showsQ (F := SyncCore.History.Fill) @SyncCore.History.instReprFill xs]
  | ["argument", "History.Fill"] => return showsAtP (F := SyncCore.History.Fill) @SyncCore.History.instReprFill.repr 1024 (printedHistoryFill n)
  | ["default", "History.Fill"] => return showsQ (F := SyncCore.History.Fill) @SyncCore.History.instReprFill [inhabitedP (F := SyncCore.History.Fill) @SyncCore.History.instInhabitedFill, defaultP (F := SyncCore.History.Fill) @SyncCore.History.instInhabitedFill.default]
  | ["eq", "History.Waiting"] => return agree (table @SyncCore.History.instDecidableEqWaiting (allHistoryWaiting n) (allHistoryWaiting m)) [table @SyncCore.History.instDecidableEqWaiting.decEq (allHistoryWaiting n) (allHistoryWaiting m)]
  | ["repr", "History.Waiting"] => let xs := printedHistoryWaiting n; return agree (shows @SyncCore.History.instReprWaiting.repr xs) [showsAt (@SyncCore.History.instReprWaiting).reprPrec 0 xs]
  | ["argument", "History.Waiting"] => return showsAt @SyncCore.History.instReprWaiting.repr 1024 (printedHistoryWaiting n)
  | ["default", "History.Waiting"] => return shows (@SyncCore.History.instReprWaiting).reprPrec [(@SyncCore.History.instInhabitedWaiting).default, @SyncCore.History.instInhabitedWaiting.default]
  | ["eq", "History.State"] => return agree (tableP (F := SyncCore.History.State) @SyncCore.History.instDecidableEqState (allHistoryState n) (allHistoryState m)) [tableP (F := SyncCore.History.State) @SyncCore.History.instDecidableEqState.decEq (allHistoryState n) (allHistoryState m)]
  | ["repr", "History.State"] => let xs := printedHistoryState n; return agree (showsP (F := SyncCore.History.State) @SyncCore.History.instReprState.repr xs) [showsQ (F := SyncCore.History.State) @SyncCore.History.instReprState xs]
  | ["argument", "History.State"] => return showsAtP (F := SyncCore.History.State) @SyncCore.History.instReprState.repr 1024 (printedHistoryState n)
  | ["default", "History.State"] => return showsQ (F := SyncCore.History.State) @SyncCore.History.instReprState [inhabitedP (F := SyncCore.History.State) @SyncCore.History.instInhabitedState, defaultP (F := SyncCore.History.State) @SyncCore.History.instInhabitedState.default]
  | ["eq", "History.Stepped"] => return agree (tableP (F := SyncCore.History.Stepped) @SyncCore.History.instDecidableEqStepped (allHistoryStepped n) (allHistoryStepped m)) [tableP (F := SyncCore.History.Stepped) @SyncCore.History.instDecidableEqStepped.decEq (allHistoryStepped n) (allHistoryStepped m)]
  | ["repr", "History.Stepped"] => let xs := printedHistoryStepped n; return agree (showsP (F := SyncCore.History.Stepped) @SyncCore.History.instReprStepped.repr xs) [showsQ (F := SyncCore.History.Stepped) @SyncCore.History.instReprStepped xs]
  | ["argument", "History.Stepped"] => return showsAtP (F := SyncCore.History.Stepped) @SyncCore.History.instReprStepped.repr 1024 (printedHistoryStepped n)
  | ["default", "History.Stepped"] => return showsQ (F := SyncCore.History.Stepped) @SyncCore.History.instReprStepped [inhabitedP (F := SyncCore.History.Stepped) @SyncCore.History.instInhabitedStepped, defaultP (F := SyncCore.History.Stepped) @SyncCore.History.instInhabitedStepped.default]
  | ["eq", "History.IdRange"] => return agree (table @SyncCore.History.instDecidableEqIdRange (allHistoryIdRange n) (allHistoryIdRange m)) [table @SyncCore.History.instDecidableEqIdRange.decEq (allHistoryIdRange n) (allHistoryIdRange m)]
  | ["repr", "History.IdRange"] => let xs := printedHistoryIdRange n; return agree (shows @SyncCore.History.instReprIdRange.repr xs) [showsAt (@SyncCore.History.instReprIdRange).reprPrec 0 xs]
  | ["argument", "History.IdRange"] => return showsAt @SyncCore.History.instReprIdRange.repr 1024 (printedHistoryIdRange n)
  | ["default", "History.IdRange"] => return shows (@SyncCore.History.instReprIdRange).reprPrec [(@SyncCore.History.instInhabitedIdRange).default, @SyncCore.History.instInhabitedIdRange.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
