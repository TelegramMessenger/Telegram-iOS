import SyncCore.Writes.Host

open SyncCore

attribute [local instance_reducible]
  SyncCore.Writes.instDecidableEqL1Call.decEq
  SyncCore.Writes.instReprL1Call.repr
  SyncCore.Writes.instInhabitedL1Call.default
  SyncCore.Writes.instDecidableEqWriteStep.decEq
  SyncCore.Writes.instReprWriteStep.repr
  SyncCore.Writes.instInhabitedWriteStep.default
  SyncCore.Writes.instDecidableEqTopView.decEq
  SyncCore.Writes.instReprTopView.repr
  SyncCore.Writes.instInhabitedTopView.default
  SyncCore.Writes.instDecidableEqTopArgs.decEq
  SyncCore.Writes.instReprTopArgs.repr
  SyncCore.Writes.instInhabitedTopArgs.default
  SyncCore.Writes.instDecidableEqFillCommitView.decEq
  SyncCore.Writes.instReprFillCommitView.repr
  SyncCore.Writes.instInhabitedFillCommitView.default
  SyncCore.Writes.instDecidableEqFillOutcome.decEq
  SyncCore.Writes.instReprFillOutcome.repr
  SyncCore.Writes.instInhabitedFillOutcome.default
  SyncCore.Writes.instDecidableEqCloseView.decEq
  SyncCore.Writes.instReprCloseView.repr
  SyncCore.Writes.instInhabitedCloseView.default
  SyncCore.Writes.instDecidableEqRaiseView.decEq
  SyncCore.Writes.instReprRaiseView.repr
  SyncCore.Writes.instInhabitedRaiseView.default
  SyncCore.Writes.instDecidableEqResetView.decEq
  SyncCore.Writes.instReprResetView.repr
  SyncCore.Writes.instInhabitedResetView.default
  SyncCore.Writes.instDecidableEqResetArgs.decEq
  SyncCore.Writes.instReprResetArgs.repr
  SyncCore.Writes.instInhabitedResetArgs.default
  SyncCore.Writes.instDecidableEqResetWrite.decEq
  SyncCore.Writes.instReprResetWrite.repr
  SyncCore.Writes.instInhabitedResetWrite.default
  SyncCore.Writes.instDecidableEqPrevView.decEq
  SyncCore.Writes.instReprPrevView.repr
  SyncCore.Writes.instInhabitedPrevView.default
  SyncCore.Writes.instDecidableEqCall.decEq
  SyncCore.Writes.instReprCall.repr
  SyncCore.Writes.instInhabitedCall.default
  SyncCore.Writes.instDecidableEqStep.decEq
  SyncCore.Writes.instReprStep.repr
  SyncCore.Writes.instInhabitedStep.default
  SyncCore.Writes.instDecidableEqOutcome.decEq
  SyncCore.Writes.instReprOutcome.repr
  SyncCore.Writes.instInhabitedOutcome.default
  SyncCore.Writes.instDecidableEqFillRead.decEq
  SyncCore.Writes.instReprFillRead.repr
  SyncCore.Writes.instInhabitedFillRead.default
  SyncCore.Writes.instDecidableEqCloseRead.decEq
  SyncCore.Writes.instReprCloseRead.repr
  SyncCore.Writes.instInhabitedCloseRead.default
  SyncCore.Writes.instDecidableEqRaiseRead.decEq
  SyncCore.Writes.instReprRaiseRead.repr
  SyncCore.Writes.instInhabitedRaiseRead.default
  SyncCore.Writes.instDecidableEqResetCalls.decEq
  SyncCore.Writes.instReprResetCalls.repr
  SyncCore.Writes.instInhabitedResetCalls.default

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

private def allWritesL1Call (n : Nat) : List (SyncCore.Writes.L1Call) :=
  [(SyncCore.Writes.L1Call.storeUpper [n]),
   (SyncCore.Writes.L1Call.storeUpper []),
   (SyncCore.Writes.L1Call.storeUpper [(n+1)]),
   (SyncCore.Writes.L1Call.storeUpper [n, n]),
   (SyncCore.Writes.L1Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.L1Call.addHole (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.L1Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+2) (n+2)),
   (SyncCore.Writes.L1Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+3)),
   (SyncCore.Writes.L1Call.addHoleEverywhere n (n+1)),
   (SyncCore.Writes.L1Call.addHoleEverywhere (n+1) (n+1)),
   (SyncCore.Writes.L1Call.addHoleEverywhere n (n+2)),
   (SyncCore.Writes.L1Call.setAnchor n),
   (SyncCore.Writes.L1Call.setAnchor (n+1)),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) [(n+1)] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+2)] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+1)] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+3), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+4))),
   (SyncCore.Writes.L1Call.deleteIds [n]),
   (SyncCore.Writes.L1Call.deleteIds []),
   (SyncCore.Writes.L1Call.deleteIds [(n+1)]),
   (SyncCore.Writes.L1Call.deleteIds [n, n]),
   (SyncCore.Writes.L1Call.markUnverified [n]),
   (SyncCore.Writes.L1Call.markUnverified []),
   (SyncCore.Writes.L1Call.markUnverified [(n+1)]),
   (SyncCore.Writes.L1Call.markUnverified [n, n]),
   (SyncCore.Writes.L1Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.L1Call.closeRange (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.L1Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+2) (n+2)),
   (SyncCore.Writes.L1Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+3)),
   (SyncCore.Writes.L1Call.raiseMark n [((n+1), (n+2))] (n+2)),
   (SyncCore.Writes.L1Call.raiseMark (n+1) [((n+1), (n+2))] (n+2)),
   (SyncCore.Writes.L1Call.raiseMark n [] (n+2)),
   (SyncCore.Writes.L1Call.raiseMark n [((n+2), (n+2))] (n+2)),
   (SyncCore.Writes.L1Call.raiseMark n [((n+1), (n+2)), ((n+1), (n+2))] (n+2)),
   (SyncCore.Writes.L1Call.raiseMark n [((n+1), (n+2))] (n+3)),
   (SyncCore.Writes.L1Call.storeRandom [n]),
   (SyncCore.Writes.L1Call.storeRandom []),
   (SyncCore.Writes.L1Call.storeRandom [(n+1)]),
   (SyncCore.Writes.L1Call.storeRandom [n, n]),
   (SyncCore.Writes.L1Call.deleteAsReceived [n]),
   (SyncCore.Writes.L1Call.deleteAsReceived []),
   (SyncCore.Writes.L1Call.deleteAsReceived [(n+1)]),
   (SyncCore.Writes.L1Call.deleteAsReceived [n, n]),
   (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call),
   (SyncCore.Writes.L1Call.markUnverifiedAll : SyncCore.Writes.L1Call)]

private def printedWritesL1Call (n : Nat) : List (SyncCore.Writes.L1Call) :=
  [(SyncCore.Writes.L1Call.storeUpper [n]),
   (SyncCore.Writes.L1Call.storeUpper []),
   (SyncCore.Writes.L1Call.storeUpper [n, (n+1), n]),
   (SyncCore.Writes.L1Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.L1Call.addHoleEverywhere n (n+1)),
   (SyncCore.Writes.L1Call.setAnchor n),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+2), (n+1)] ((n+2), (n+3))),
   (SyncCore.Writes.L1Call.deleteIds [n]),
   (SyncCore.Writes.L1Call.deleteIds []),
   (SyncCore.Writes.L1Call.deleteIds [n, (n+1), n]),
   (SyncCore.Writes.L1Call.markUnverified [n]),
   (SyncCore.Writes.L1Call.markUnverified []),
   (SyncCore.Writes.L1Call.markUnverified [n, (n+1), n]),
   (SyncCore.Writes.L1Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.L1Call.raiseMark n [((n+1), (n+2))] (n+2)),
   (SyncCore.Writes.L1Call.raiseMark n [] (n+2)),
   (SyncCore.Writes.L1Call.raiseMark n [((n+1), (n+2)), ((n+2), (n+2)), ((n+1), (n+2))] (n+2)),
   (SyncCore.Writes.L1Call.storeRandom [n]),
   (SyncCore.Writes.L1Call.storeRandom []),
   (SyncCore.Writes.L1Call.storeRandom [n, (n+1), n]),
   (SyncCore.Writes.L1Call.deleteAsReceived [n]),
   (SyncCore.Writes.L1Call.deleteAsReceived []),
   (SyncCore.Writes.L1Call.deleteAsReceived [n, (n+1), n]),
   (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call),
   (SyncCore.Writes.L1Call.markUnverifiedAll : SyncCore.Writes.L1Call)]

private def allWritesWriteStep (n : Nat) : List (SyncCore.Writes.WriteStep) :=
  [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [n])),
   (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [])),
   (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2))),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) [(n+1)] ((n+2), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] ((n+2), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+2)] ((n+2), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+1)] ((n+2), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+3), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+4)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3)) (n+4) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3)) (n+3) false),
   (SyncCore.Writes.WriteStep.raiseOverMainHoles n),
   (SyncCore.Writes.WriteStep.raiseOverMainHoles (n+1))]

private def printedWritesWriteStep (n : Nat) : List (SyncCore.Writes.WriteStep) :=
  [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [n])),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] ((n+2), (n+3)) (n+3) false),
   (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+2), (n+1)] ((n+2), (n+3)) (n+3) true),
   (SyncCore.Writes.WriteStep.raiseOverMainHoles n)]

private def allWritesTopView (n : Nat) : List (SyncCore.Writes.TopView) :=
  [(SyncCore.Writes.TopView.mk (some n) (some (n+1))),
   (SyncCore.Writes.TopView.mk none (some (n+1))),
   (SyncCore.Writes.TopView.mk (some (n+1)) (some (n+1))),
   (SyncCore.Writes.TopView.mk (some n) none),
   (SyncCore.Writes.TopView.mk (some n) (some (n+2)))]

private def printedWritesTopView (n : Nat) : List (SyncCore.Writes.TopView) :=
  [(SyncCore.Writes.TopView.mk (some n) (some (n+1))),
   (SyncCore.Writes.TopView.mk none none)]

private def allWritesTopArgs (n : Nat) : List (SyncCore.Writes.TopArgs) :=
  [(SyncCore.Writes.TopArgs.mk n true true),
   (SyncCore.Writes.TopArgs.mk (n+1) true true),
   (SyncCore.Writes.TopArgs.mk n false true),
   (SyncCore.Writes.TopArgs.mk n true false)]

private def printedWritesTopArgs (n : Nat) : List (SyncCore.Writes.TopArgs) :=
  [(SyncCore.Writes.TopArgs.mk n true true),
   (SyncCore.Writes.TopArgs.mk n false false)]

private def allWritesFillCommitView (n : Nat) : List (SyncCore.Writes.FillCommitView) :=
  [(SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk false true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true false true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true false ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+4), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+5)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) false (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true none [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some []) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+7)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6), (n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] false [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+9)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8), (n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+10) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+11) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+12)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11), (n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+13)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12), (n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+14) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) []),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+15)]),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14), (n+14)])]

private def printedWritesFillCommitView (n : Nat) : List (SyncCore.Writes.FillCommitView) :=
  [(SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6)] true [(n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11)] [(n+12)] (n+13) [(n+14)]),
   (SyncCore.Writes.FillCommitView.mk false false false ((n+3), (n+4)) false none [] false [] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [] [] (n+13) []),
   (SyncCore.Writes.FillCommitView.mk true true true ((n+3), (n+4)) true (some [(n+5)]) [(n+6), (n+7), (n+6)] true [(n+8), (n+9), (n+8)] (n+9) (SyncCore.Index.Space.mk (n+10) (n+11) (n+12)) [(n+11), (n+12), (n+11)] [(n+12), (n+13), (n+12)] (n+13) [(n+14), (n+15), (n+14)])]

private def allWritesFillOutcome (n : Nat) : List (SyncCore.Writes.FillOutcome) :=
  [(SyncCore.Writes.FillOutcome.guarded : SyncCore.Writes.FillOutcome),
   (SyncCore.Writes.FillOutcome.raced : SyncCore.Writes.FillOutcome),
   (SyncCore.Writes.FillOutcome.stale [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]),
   (SyncCore.Writes.FillOutcome.stale []),
   (SyncCore.Writes.FillOutcome.stale [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [n]))]),
   (SyncCore.Writes.FillOutcome.stale [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call)), (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]),
   (SyncCore.Writes.FillOutcome.applied [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]),
   (SyncCore.Writes.FillOutcome.applied []),
   (SyncCore.Writes.FillOutcome.applied [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [n]))]),
   (SyncCore.Writes.FillOutcome.applied [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call)), (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))])]

private def printedWritesFillOutcome (n : Nat) : List (SyncCore.Writes.FillOutcome) :=
  [(SyncCore.Writes.FillOutcome.guarded : SyncCore.Writes.FillOutcome),
   (SyncCore.Writes.FillOutcome.raced : SyncCore.Writes.FillOutcome),
   (SyncCore.Writes.FillOutcome.stale [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]),
   (SyncCore.Writes.FillOutcome.stale []),
   (SyncCore.Writes.FillOutcome.stale [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call)), (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [n])), (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]),
   (SyncCore.Writes.FillOutcome.applied [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]),
   (SyncCore.Writes.FillOutcome.applied []),
   (SyncCore.Writes.FillOutcome.applied [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call)), (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [n])), (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))])]

private def allWritesCloseView (n : Nat) : List (SyncCore.Writes.CloseView) :=
  [(SyncCore.Writes.CloseView.mk n [((n+1), (n+2))]),
   (SyncCore.Writes.CloseView.mk (n+1) [((n+1), (n+2))]),
   (SyncCore.Writes.CloseView.mk n []),
   (SyncCore.Writes.CloseView.mk n [((n+2), (n+2))]),
   (SyncCore.Writes.CloseView.mk n [((n+1), (n+2)), ((n+1), (n+2))])]

private def printedWritesCloseView (n : Nat) : List (SyncCore.Writes.CloseView) :=
  [(SyncCore.Writes.CloseView.mk n [((n+1), (n+2))]),
   (SyncCore.Writes.CloseView.mk n []),
   (SyncCore.Writes.CloseView.mk n [((n+1), (n+2)), ((n+2), (n+2)), ((n+1), (n+2))])]

private def allWritesRaiseView (n : Nat) : List (SyncCore.Writes.RaiseView) :=
  [(SyncCore.Writes.RaiseView.mk (some n) [((n+1), (n+2))]),
   (SyncCore.Writes.RaiseView.mk none [((n+1), (n+2))]),
   (SyncCore.Writes.RaiseView.mk (some (n+1)) [((n+1), (n+2))]),
   (SyncCore.Writes.RaiseView.mk (some n) []),
   (SyncCore.Writes.RaiseView.mk (some n) [((n+2), (n+2))]),
   (SyncCore.Writes.RaiseView.mk (some n) [((n+1), (n+2)), ((n+1), (n+2))])]

private def printedWritesRaiseView (n : Nat) : List (SyncCore.Writes.RaiseView) :=
  [(SyncCore.Writes.RaiseView.mk (some n) [((n+1), (n+2))]),
   (SyncCore.Writes.RaiseView.mk none []),
   (SyncCore.Writes.RaiseView.mk (some n) [((n+1), (n+2)), ((n+2), (n+2)), ((n+1), (n+2))])]

private def allWritesResetView (n : Nat) : List (SyncCore.Writes.ResetView) :=
  [(SyncCore.Writes.ResetView.mk (some n) (some (n+1)) [(n+2)]),
   (SyncCore.Writes.ResetView.mk none (some (n+1)) [(n+2)]),
   (SyncCore.Writes.ResetView.mk (some (n+1)) (some (n+1)) [(n+2)]),
   (SyncCore.Writes.ResetView.mk (some n) none [(n+2)]),
   (SyncCore.Writes.ResetView.mk (some n) (some (n+2)) [(n+2)]),
   (SyncCore.Writes.ResetView.mk (some n) (some (n+1)) []),
   (SyncCore.Writes.ResetView.mk (some n) (some (n+1)) [(n+3)]),
   (SyncCore.Writes.ResetView.mk (some n) (some (n+1)) [(n+2), (n+2)])]

private def printedWritesResetView (n : Nat) : List (SyncCore.Writes.ResetView) :=
  [(SyncCore.Writes.ResetView.mk (some n) (some (n+1)) [(n+2)]),
   (SyncCore.Writes.ResetView.mk none none []),
   (SyncCore.Writes.ResetView.mk (some n) (some (n+1)) [(n+2), (n+3), (n+2)])]

private def allWritesResetArgs (n : Nat) : List (SyncCore.Writes.ResetArgs) :=
  [(SyncCore.Writes.ResetArgs.unlisted true),
   (SyncCore.Writes.ResetArgs.unlisted false),
   (SyncCore.Writes.ResetArgs.chat n [(n+1)] true),
   (SyncCore.Writes.ResetArgs.chat (n+1) [(n+1)] true),
   (SyncCore.Writes.ResetArgs.chat n [] true),
   (SyncCore.Writes.ResetArgs.chat n [(n+2)] true),
   (SyncCore.Writes.ResetArgs.chat n [(n+1), (n+1)] true),
   (SyncCore.Writes.ResetArgs.chat n [(n+1)] false),
   (SyncCore.Writes.ResetArgs.channelPast n [(n+1)]),
   (SyncCore.Writes.ResetArgs.channelPast (n+1) [(n+1)]),
   (SyncCore.Writes.ResetArgs.channelPast n []),
   (SyncCore.Writes.ResetArgs.channelPast n [(n+2)]),
   (SyncCore.Writes.ResetArgs.channelPast n [(n+1), (n+1)]),
   (SyncCore.Writes.ResetArgs.channelAt n [(n+1)]),
   (SyncCore.Writes.ResetArgs.channelAt (n+1) [(n+1)]),
   (SyncCore.Writes.ResetArgs.channelAt n []),
   (SyncCore.Writes.ResetArgs.channelAt n [(n+2)]),
   (SyncCore.Writes.ResetArgs.channelAt n [(n+1), (n+1)]),
   (SyncCore.Writes.ResetArgs.channelMoved n [(n+1)] true true),
   (SyncCore.Writes.ResetArgs.channelMoved (n+1) [(n+1)] true true),
   (SyncCore.Writes.ResetArgs.channelMoved n [] true true),
   (SyncCore.Writes.ResetArgs.channelMoved n [(n+2)] true true),
   (SyncCore.Writes.ResetArgs.channelMoved n [(n+1), (n+1)] true true),
   (SyncCore.Writes.ResetArgs.channelMoved n [(n+1)] false true),
   (SyncCore.Writes.ResetArgs.channelMoved n [(n+1)] true false),
   (SyncCore.Writes.ResetArgs.channelNoTop : SyncCore.Writes.ResetArgs)]

private def printedWritesResetArgs (n : Nat) : List (SyncCore.Writes.ResetArgs) :=
  [(SyncCore.Writes.ResetArgs.unlisted true),
   (SyncCore.Writes.ResetArgs.unlisted false),
   (SyncCore.Writes.ResetArgs.chat n [(n+1)] true),
   (SyncCore.Writes.ResetArgs.chat n [] false),
   (SyncCore.Writes.ResetArgs.chat n [(n+1), (n+2), (n+1)] true),
   (SyncCore.Writes.ResetArgs.channelPast n [(n+1)]),
   (SyncCore.Writes.ResetArgs.channelPast n []),
   (SyncCore.Writes.ResetArgs.channelPast n [(n+1), (n+2), (n+1)]),
   (SyncCore.Writes.ResetArgs.channelAt n [(n+1)]),
   (SyncCore.Writes.ResetArgs.channelAt n []),
   (SyncCore.Writes.ResetArgs.channelAt n [(n+1), (n+2), (n+1)]),
   (SyncCore.Writes.ResetArgs.channelMoved n [(n+1)] true true),
   (SyncCore.Writes.ResetArgs.channelMoved n [] false false),
   (SyncCore.Writes.ResetArgs.channelMoved n [(n+1), (n+2), (n+1)] true true),
   (SyncCore.Writes.ResetArgs.channelNoTop : SyncCore.Writes.ResetArgs)]

private def allWritesResetWrite (n : Nat) : List (SyncCore.Writes.ResetWrite) :=
  [(SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n]), (SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)]), (SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)]), (SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)]), (SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] []),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [])]),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)]), (SyncCore.Writes.L1Call.storeUpper [(n+4)])])]

private def printedWritesResetWrite (n : Nat) : List (SyncCore.Writes.ResetWrite) :=
  [(SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetWrite.mk [] [] [] [] []),
   (SyncCore.Writes.ResetWrite.mk [(SyncCore.Writes.L1Call.storeUpper [n]), (SyncCore.Writes.L1Call.storeUpper []), (SyncCore.Writes.L1Call.storeUpper [n])] [(SyncCore.Writes.L1Call.storeUpper [(n+1)]), (SyncCore.Writes.L1Call.storeUpper []), (SyncCore.Writes.L1Call.storeUpper [(n+1)])] [(SyncCore.Writes.L1Call.storeUpper [(n+2)]), (SyncCore.Writes.L1Call.storeUpper []), (SyncCore.Writes.L1Call.storeUpper [(n+2)])] [(SyncCore.Writes.L1Call.storeUpper [(n+3)]), (SyncCore.Writes.L1Call.storeUpper []), (SyncCore.Writes.L1Call.storeUpper [(n+3)])] [(SyncCore.Writes.L1Call.storeUpper [(n+4)]), (SyncCore.Writes.L1Call.storeUpper []), (SyncCore.Writes.L1Call.storeUpper [(n+4)])])]

private def allWritesPrevView (n : Nat) : List (SyncCore.Writes.PrevView) :=
  [(SyncCore.Writes.PrevView.mk n (some (n+1))),
   (SyncCore.Writes.PrevView.mk (n+1) (some (n+1))),
   (SyncCore.Writes.PrevView.mk n none),
   (SyncCore.Writes.PrevView.mk n (some (n+2)))]

private def printedWritesPrevView (n : Nat) : List (SyncCore.Writes.PrevView) :=
  [(SyncCore.Writes.PrevView.mk n (some (n+1))),
   (SyncCore.Writes.PrevView.mk n none)]

private def allWritesCall (n : Nat) : List (SyncCore.Writes.Call) :=
  [(SyncCore.Writes.Call.storeUpper [n]),
   (SyncCore.Writes.Call.storeUpper []),
   (SyncCore.Writes.Call.storeUpper [(n+1)]),
   (SyncCore.Writes.Call.storeUpper [n, n]),
   (SyncCore.Writes.Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.Call.addHole (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+2) (n+2)),
   (SyncCore.Writes.Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+3)),
   (SyncCore.Writes.Call.addHoleEverywhere n (n+1)),
   (SyncCore.Writes.Call.addHoleEverywhere (n+1) (n+1)),
   (SyncCore.Writes.Call.addHoleEverywhere n (n+2)),
   (SyncCore.Writes.Call.setAnchor n),
   (SyncCore.Writes.Call.setAnchor (n+1)),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+2)] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+3) (n+3))),
   (SyncCore.Writes.Call.deleteIds [n]),
   (SyncCore.Writes.Call.deleteIds []),
   (SyncCore.Writes.Call.deleteIds [(n+1)]),
   (SyncCore.Writes.Call.deleteIds [n, n]),
   (SyncCore.Writes.Call.markUnverified [n]),
   (SyncCore.Writes.Call.markUnverified []),
   (SyncCore.Writes.Call.markUnverified [(n+1)]),
   (SyncCore.Writes.Call.markUnverified [n, n]),
   (SyncCore.Writes.Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.Call.closeRange (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+2) (n+2)),
   (SyncCore.Writes.Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+3)),
   (SyncCore.Writes.Call.raiseMark n [(SyncCore.Index.IdRange.mk (n+1) (n+2))] (n+2)),
   (SyncCore.Writes.Call.raiseMark (n+1) [(SyncCore.Index.IdRange.mk (n+1) (n+2))] (n+2)),
   (SyncCore.Writes.Call.raiseMark n [] (n+2)),
   (SyncCore.Writes.Call.raiseMark n [(SyncCore.Index.IdRange.mk (n+2) (n+2))] (n+2)),
   (SyncCore.Writes.Call.raiseMark n [(SyncCore.Index.IdRange.mk (n+1) (n+2)), (SyncCore.Index.IdRange.mk (n+1) (n+2))] (n+2)),
   (SyncCore.Writes.Call.raiseMark n [(SyncCore.Index.IdRange.mk (n+1) (n+2))] (n+3)),
   (SyncCore.Writes.Call.storeRandom [n]),
   (SyncCore.Writes.Call.storeRandom []),
   (SyncCore.Writes.Call.storeRandom [(n+1)]),
   (SyncCore.Writes.Call.storeRandom [n, n]),
   (SyncCore.Writes.Call.deleteAsReceived [n]),
   (SyncCore.Writes.Call.deleteAsReceived []),
   (SyncCore.Writes.Call.deleteAsReceived [(n+1)]),
   (SyncCore.Writes.Call.deleteAsReceived [n, n]),
   (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call),
   (SyncCore.Writes.Call.markUnverifiedAll : SyncCore.Writes.Call)]

private def printedWritesCall (n : Nat) : List (SyncCore.Writes.Call) :=
  [(SyncCore.Writes.Call.storeUpper [n]),
   (SyncCore.Writes.Call.storeUpper []),
   (SyncCore.Writes.Call.storeUpper [n, (n+1), n]),
   (SyncCore.Writes.Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.Call.addHoleEverywhere n (n+1)),
   (SyncCore.Writes.Call.setAnchor n),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+2), (n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3))),
   (SyncCore.Writes.Call.deleteIds [n]),
   (SyncCore.Writes.Call.deleteIds []),
   (SyncCore.Writes.Call.deleteIds [n, (n+1), n]),
   (SyncCore.Writes.Call.markUnverified [n]),
   (SyncCore.Writes.Call.markUnverified []),
   (SyncCore.Writes.Call.markUnverified [n, (n+1), n]),
   (SyncCore.Writes.Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)),
   (SyncCore.Writes.Call.raiseMark n [(SyncCore.Index.IdRange.mk (n+1) (n+2))] (n+2)),
   (SyncCore.Writes.Call.raiseMark n [] (n+2)),
   (SyncCore.Writes.Call.raiseMark n [(SyncCore.Index.IdRange.mk (n+1) (n+2)), (SyncCore.Index.IdRange.mk (n+2) (n+2)), (SyncCore.Index.IdRange.mk (n+1) (n+2))] (n+2)),
   (SyncCore.Writes.Call.storeRandom [n]),
   (SyncCore.Writes.Call.storeRandom []),
   (SyncCore.Writes.Call.storeRandom [n, (n+1), n]),
   (SyncCore.Writes.Call.deleteAsReceived [n]),
   (SyncCore.Writes.Call.deleteAsReceived []),
   (SyncCore.Writes.Call.deleteAsReceived [n, (n+1), n]),
   (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call),
   (SyncCore.Writes.Call.markUnverifiedAll : SyncCore.Writes.Call)]

private def allWritesStep (n : Nat) : List (SyncCore.Writes.Step) :=
  [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [n])),
   (SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [])),
   (SyncCore.Writes.Step.call (SyncCore.Writes.Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2))),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk (n+1) (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+2)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+3) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+4) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) false),
   (SyncCore.Writes.Step.raiseOverMainHoles n),
   (SyncCore.Writes.Step.raiseOverMainHoles (n+1))]

private def printedWritesStep (n : Nat) : List (SyncCore.Writes.Step) :=
  [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [n])),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) false),
   (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1), (n+2), (n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true),
   (SyncCore.Writes.Step.raiseOverMainHoles n)]

private def allWritesOutcome (n : Nat) : List (SyncCore.Writes.Outcome) :=
  [(SyncCore.Writes.Outcome.guarded : SyncCore.Writes.Outcome),
   (SyncCore.Writes.Outcome.raced : SyncCore.Writes.Outcome),
   (SyncCore.Writes.Outcome.stale [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]),
   (SyncCore.Writes.Outcome.stale []),
   (SyncCore.Writes.Outcome.stale [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [n]))]),
   (SyncCore.Writes.Outcome.stale [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call)), (SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]),
   (SyncCore.Writes.Outcome.applied [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]),
   (SyncCore.Writes.Outcome.applied []),
   (SyncCore.Writes.Outcome.applied [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [n]))]),
   (SyncCore.Writes.Outcome.applied [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call)), (SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))])]

private def printedWritesOutcome (n : Nat) : List (SyncCore.Writes.Outcome) :=
  [(SyncCore.Writes.Outcome.guarded : SyncCore.Writes.Outcome),
   (SyncCore.Writes.Outcome.raced : SyncCore.Writes.Outcome),
   (SyncCore.Writes.Outcome.stale [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]),
   (SyncCore.Writes.Outcome.stale []),
   (SyncCore.Writes.Outcome.stale [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call)), (SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [n])), (SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]),
   (SyncCore.Writes.Outcome.applied [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]),
   (SyncCore.Writes.Outcome.applied []),
   (SyncCore.Writes.Outcome.applied [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call)), (SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [n])), (SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))])]

private def allWritesFillRead (n : Nat) : List (SyncCore.Writes.FillRead) :=
  [(SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk false true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true false true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true false (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+4) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) false true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true false [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+7)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6), (n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+8)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7), (n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] false [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+10)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9), (n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+11) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+12) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+13)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12), (n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+14)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13), (n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+15) [(n+15)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) []),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+16)]),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15), (n+15)])]

private def printedWritesFillRead (n : Nat) : List (SyncCore.Writes.FillRead) :=
  [(SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6)] [(n+7)] true [(n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12)] [(n+13)] (n+14) [(n+15)]),
   (SyncCore.Writes.FillRead.mk false false false (SyncCore.Index.IdRange.mk (n+3) (n+4)) false false [] [] false [] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [] [] (n+14) []),
   (SyncCore.Writes.FillRead.mk true true true (SyncCore.Index.IdRange.mk (n+3) (n+4)) true true [(n+6), (n+7), (n+6)] [(n+7), (n+8), (n+7)] true [(n+9), (n+10), (n+9)] (n+10) (SyncCore.Index.Space.mk (n+11) (n+12) (n+13)) [(n+12), (n+13), (n+12)] [(n+13), (n+14), (n+13)] (n+14) [(n+15), (n+16), (n+15)])]

private def allWritesCloseRead (n : Nat) : List (SyncCore.Writes.CloseRead) :=
  [(SyncCore.Writes.CloseRead.mk n [(SyncCore.Index.IdRange.mk (n+1) (n+2))]),
   (SyncCore.Writes.CloseRead.mk (n+1) [(SyncCore.Index.IdRange.mk (n+1) (n+2))]),
   (SyncCore.Writes.CloseRead.mk n []),
   (SyncCore.Writes.CloseRead.mk n [(SyncCore.Index.IdRange.mk (n+2) (n+2))]),
   (SyncCore.Writes.CloseRead.mk n [(SyncCore.Index.IdRange.mk (n+1) (n+2)), (SyncCore.Index.IdRange.mk (n+1) (n+2))])]

private def printedWritesCloseRead (n : Nat) : List (SyncCore.Writes.CloseRead) :=
  [(SyncCore.Writes.CloseRead.mk n [(SyncCore.Index.IdRange.mk (n+1) (n+2))]),
   (SyncCore.Writes.CloseRead.mk n []),
   (SyncCore.Writes.CloseRead.mk n [(SyncCore.Index.IdRange.mk (n+1) (n+2)), (SyncCore.Index.IdRange.mk (n+2) (n+2)), (SyncCore.Index.IdRange.mk (n+1) (n+2))])]

private def allWritesRaiseRead (n : Nat) : List (SyncCore.Writes.RaiseRead) :=
  [(SyncCore.Writes.RaiseRead.mk (some n) [(SyncCore.Index.IdRange.mk (n+1) (n+2))]),
   (SyncCore.Writes.RaiseRead.mk none [(SyncCore.Index.IdRange.mk (n+1) (n+2))]),
   (SyncCore.Writes.RaiseRead.mk (some (n+1)) [(SyncCore.Index.IdRange.mk (n+1) (n+2))]),
   (SyncCore.Writes.RaiseRead.mk (some n) []),
   (SyncCore.Writes.RaiseRead.mk (some n) [(SyncCore.Index.IdRange.mk (n+2) (n+2))]),
   (SyncCore.Writes.RaiseRead.mk (some n) [(SyncCore.Index.IdRange.mk (n+1) (n+2)), (SyncCore.Index.IdRange.mk (n+1) (n+2))])]

private def printedWritesRaiseRead (n : Nat) : List (SyncCore.Writes.RaiseRead) :=
  [(SyncCore.Writes.RaiseRead.mk (some n) [(SyncCore.Index.IdRange.mk (n+1) (n+2))]),
   (SyncCore.Writes.RaiseRead.mk none []),
   (SyncCore.Writes.RaiseRead.mk (some n) [(SyncCore.Index.IdRange.mk (n+1) (n+2)), (SyncCore.Index.IdRange.mk (n+2) (n+2)), (SyncCore.Index.IdRange.mk (n+1) (n+2))])]

private def allWritesResetCalls (n : Nat) : List (SyncCore.Writes.ResetCalls) :=
  [(SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n]), (SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)]), (SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)]), (SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)]), (SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [])]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)]), (SyncCore.Writes.Call.storeUpper [(n+4)])])]

private def printedWritesResetCalls (n : Nat) : List (SyncCore.Writes.ResetCalls) :=
  [(SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)])]),
   (SyncCore.Writes.ResetCalls.mk #[] #[] #[] #[] #[]),
   (SyncCore.Writes.ResetCalls.mk #[(SyncCore.Writes.Call.storeUpper [n]), (SyncCore.Writes.Call.storeUpper []), (SyncCore.Writes.Call.storeUpper [n])] #[(SyncCore.Writes.Call.storeUpper [(n+1)]), (SyncCore.Writes.Call.storeUpper []), (SyncCore.Writes.Call.storeUpper [(n+1)])] #[(SyncCore.Writes.Call.storeUpper [(n+2)]), (SyncCore.Writes.Call.storeUpper []), (SyncCore.Writes.Call.storeUpper [(n+2)])] #[(SyncCore.Writes.Call.storeUpper [(n+3)]), (SyncCore.Writes.Call.storeUpper []), (SyncCore.Writes.Call.storeUpper [(n+3)])] #[(SyncCore.Writes.Call.storeUpper [(n+4)]), (SyncCore.Writes.Call.storeUpper []), (SyncCore.Writes.Call.storeUpper [(n+4)])])]

private def wrNum (n : Nat) : String := if n == 2147483646 then "T" else toString n

private def wrSpace (s : Index.Space) : String := s!"{s.thread}.{s.tag}.{s.custom}"

private def wrIds (l : List Nat) : String := "[" ++ ",".intercalate (l.map toString) ++ "]"

private def wrRanges (l : List Index.IdRange) : String := "[" ++ ",".intercalate (l.map fun r => s!"{r.lo}-{r.hi}") ++ "]"

private def wrCall : Writes.Call → String
  | .storeUpper ids => "U" ++ wrIds ids
  | .addHole sp lo hi => s!"H({wrSpace sp},{wrNum lo},{wrNum hi})"
  | .addHoleEverywhere lo hi => s!"V({wrNum lo},{wrNum hi})"
  | .setAnchor a => s!"a={wrNum a}"
  | .storeFill sp page closed => s!"F({wrSpace sp},{wrIds page},{closed.lo}-{closed.hi})"
  | .deleteIds ids => "D" ++ wrIds ids
  | .markUnverified ids => "M" ++ wrIds ids
  | .closeRange sp lo hi => s!"C({wrSpace sp},{wrNum lo},{wrNum hi})"
  | .raiseMark th closed top => s!"R({th},{wrRanges closed},{top})"
  | .storeRandom ids => "N" ++ wrIds ids
  | .deleteAsReceived ids => "G" ++ wrIds ids
  | .dropAnchor => "drop"
  | .markUnverifiedAll => "unv"

private def wrCalls (a : Array Writes.Call) : String := "[" ++ ", ".intercalate (a.toList.map wrCall) ++ "]"

private def wrStep : Writes.Step → String
  | .call c => wrCall c
  | .closeFill sp answer closed n channel => s!"close({wrSpace sp},{wrIds answer},{closed.lo}-{closed.hi},{n},{channel})"
  | .raiseOverMainHoles n => s!"raise({n})"

private def wrSteps (l : List Writes.Step) : String := "[" ++ ", ".intercalate (l.map wrStep) ++ "]"

private def wrOutcome : Writes.Outcome → String
  | .guarded => "guarded"
  | .raced => "raced"
  | .stale steps => "stale" ++ wrSteps steps
  | .applied steps => "applied" ++ wrSteps steps

private def wrReset (r : Writes.ResetCalls) : String :=
  s!"{wrCalls r.holes}{wrCalls r.tops}{wrCalls r.tail}{wrCalls r.anchor}{wrCalls r.close}"

@[noinline, nospecialize]
private def wrTwice (earlier later : Unit → List String) : String :=
  let first := " ; ".intercalate (earlier ())
  let second := " ; ".intercalate (later ())
  if first == second then first else "differ " ++ first ++ " ~ " ++ second

@[noinline, nospecialize]
private def wrBoth (run : Unit → List String) : String := wrTwice run run

private def wrBase (n : Nat) : Writes.FillRead :=
  ⟨false, false, true, ⟨1, n + 15⟩, false, false, [], [], false, [5, 8], 100, ⟨0, 0, 0⟩, [5, 8], [], 0, []⟩

private def wrConfirming (n : Nat) : Writes.FillRead :=
  { wrBase n with reconciles := true, candsRead := true, cands := [6, 14], batch := [6], confirmed := true,
                  gone := [7], reopened := [6, 13, 0] }

private def wrCommitCase (n : Nat) : String :=
  let base := wrBase n
  let confirming := wrConfirming n
  let full := { base with reconciles := true, candsRead := true, filled := ⟨n, 12⟩ }
  let top := { base with filled := ⟨1, 2147483646⟩, page := [8, 5] }
  let unbounded := { base with filled := ⟨1, 2147483652⟩ }
  let unconfirmed := [{ confirming with batch := [] }, { confirming with candsRead := false },
    { confirming with confirmed := false }]
  let tops := [top, { top with page := [] }, { top with sp := ⟨4, 0, 0⟩ }]
  wrBoth fun _ =>
    let commit (r : Writes.FillRead) (lo hi : Nat) := wrOutcome (Writes.Host.writesFillCommit r lo hi)
    [commit base n 12, commit base 0 12, commit base n 25, commit base 12 n, commit base 6 12,
     commit unbounded n 2147483648, commit confirming n 12] ++ unconfirmed.map (fun r => commit r n 12) ++
      [commit full n 12] ++ tops.map (fun r => commit r n 12)

private def wrStaleCase (n : Nat) : String :=
  let gap := { wrBase n with gapMoved := true, invalidated := true }
  let raced := [{ gap with next := 12 }, { gap with invalidated := false }, { gap with shapeOk := false },
    { gap with filled := ⟨6, 20⟩ }, { gap with filled := ⟨1, 11⟩ }, { gap with reconciles := true },
    { gap with answer := [3] }]
  let base := wrBase n
  wrBoth fun _ =>
    let commit (r : Writes.FillRead) (lo hi : Nat) := wrOutcome (Writes.Host.writesFillCommit r lo hi)
    commit gap n 12 :: raced.map (fun r => commit r n 12) ++
      [commit gap 12 n, wrOutcome (Writes.Host.writesFillUnguarded base 12 n)]

private def wrRangeCase (n : Nat) : String :=
  let wide := { wrConfirming n with filled := ⟨0, 2147483652⟩, gone := [], reopened := [] }
  let ends := { wrBase n with reopened := [0, 2147483647, 7] }
  wrBoth fun _ =>
    [wrOutcome (Writes.Host.writesFillUnguarded wide 2147483648 2147483649),
     wrOutcome (Writes.Host.writesFillUnguarded ends 0 2147483648)]

private def wrCloseCase (n : Nat) : String :=
  let kept : Writes.CloseRead := ⟨30, [⟨15, 16⟩]⟩
  let low : Writes.CloseRead := ⟨10, [⟨6, 7⟩]⟩
  let thread : Index.Space := ⟨n - 1, 0, 0⟩
  let tagged : Index.Space := ⟨n - 1, 1, 0⟩
  let answer : Array Nat := #[5, 9]
  let parts : Array Index.IdRange := #[⟨1, 2⟩, ⟨5, 6⟩]
  let seen : Array Nat := #[6]
  wrBoth fun _ =>
    let steps (v : Writes.CloseRead) (sp : Index.Space) (a : Array Nat) (n₀ : Nat) (channel : Bool) :=
      wrCalls (Writes.Host.writesCloseSteps v sp a n 20 n₀ channel)
    [steps kept thread answer 10 true, steps kept thread answer 30 true, steps low thread answer 0 true,
     steps kept thread #[25] 10 true, steps kept thread #[] 10 true, steps kept thread answer 10 false,
     steps kept tagged answer 10 true, steps kept ⟨0, 0, 0⟩ answer 10 true,
     wrCalls (Writes.Host.writesThreadClose thread parts seen true),
     wrCalls (Writes.Host.writesThreadClose thread parts seen false)]

private def wrRaiseCase (n : Nat) : String :=
  let anchored : Writes.RaiseRead := ⟨some n, [⟨2, 3⟩, ⟨7, 8⟩]⟩
  let free : Writes.RaiseRead := ⟨none, [⟨1, 1⟩]⟩
  wrBoth fun _ =>
    [wrCalls (Writes.Host.writesRaiseSteps anchored 10), wrCalls (Writes.Host.writesRaiseSteps anchored n),
     wrCalls (Writes.Host.writesRaiseSteps free 3), wrCalls (Writes.Host.writesRaiseSteps free 0)]

private def wrTopCase (n : Nat) : String :=
  let cases : List (Writes.TopView × Writes.TopArgs) :=
    [(⟨none, some 12⟩, ⟨n, true, false⟩), (⟨none, none⟩, ⟨n, true, false⟩), (⟨some 4, none⟩, ⟨n, false, true⟩),
     (⟨some 4, some 2⟩, ⟨n, false, false⟩), (⟨none, some 1⟩, ⟨n, false, true⟩)]
  wrBoth fun _ => cases.map fun c => wrCalls (Writes.Host.writesDialogTop c.1 c.2)

private def wrPreviousCase (n : Nat) : String :=
  let fresh : Writes.PrevView := ⟨1, none⟩
  let behind : Writes.PrevView := ⟨n - 5, some 4⟩
  let ahead : Writes.PrevView := ⟨12, some n⟩
  let tags : Array Nat := #[1, 2]
  wrBoth fun _ =>
    [wrCalls (Writes.Host.writesPreviousState fresh 0), wrCalls (Writes.Host.writesPreviousState behind n),
     wrCalls (Writes.Host.writesPreviousState ahead n),
     wrCalls (Writes.Host.writesPreviousState fresh 2147483656),
     wrCalls (Writes.Host.writesTopicReset tags 4 0), wrCalls (Writes.Host.writesTopicReset tags 4 n)]

private def wrAccountCase (n : Nat) : String :=
  let empty : Writes.ResetView := ⟨none, none, []⟩
  let stored : Writes.ResetView := ⟨none, some 12, []⟩
  let ghosts : Writes.ResetView := ⟨none, none, [13]⟩
  let lone : Writes.ResetView := ⟨none, none, [3]⟩
  let chats : List (Writes.ResetView × Writes.ResetArgs) :=
    [(empty, .unlisted true), (empty, .unlisted false), (stored, .chat n [9, 7] true), (empty, .chat 0 [] true),
     (empty, .chat n [] true), (ghosts, .chat n [9, 11] false), (lone, .chat 0 [] false), (empty, .chat n [] false)]
  wrBoth fun _ => chats.map fun c => wrReset (Writes.Host.writesResetChat c.1 c.2)

private def wrChannelCase (n : Nat) : String :=
  let above : Writes.ResetView := ⟨some 15, some 8, []⟩
  let level : Writes.ResetView := ⟨some n, some n, []⟩
  let below : Writes.ResetView := ⟨some 4, some 8, []⟩
  let newer : Writes.ResetView := ⟨some 15, some 12, []⟩
  let chats : List (Writes.ResetView × Writes.ResetArgs) :=
    [(above, .channelPast n [n]), (above, .channelAt n [n]), (level, .channelAt n [n]), (below, .channelAt n [n]),
     (newer, .channelAt n [n]), (above, .channelAt n []), (above, .channelMoved n [n] false false),
     (above, .channelMoved n [n] true false), (above, .channelMoved n [n] true true), (above, .channelNoTop)]
  wrBoth fun _ => chats.map fun c => wrReset (Writes.Host.writesResetChat c.1 c.2)

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "commit" => return wrCommitCase n
  | "stale" => return wrStaleCase n
  | "close" => return wrCloseCase n
  | "raise" => return wrRaiseCase n
  | "top" => return wrTopCase n
  | "previous" => return wrPreviousCase n
  | "account" => return wrAccountCase n
  | "channel" => return wrChannelCase n
  | "range" => return wrRangeCase n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Writes.L1Call"] => return agree (table @SyncCore.Writes.instDecidableEqL1Call (allWritesL1Call n) (allWritesL1Call m)) [table @SyncCore.Writes.instDecidableEqL1Call.decEq (allWritesL1Call n) (allWritesL1Call m)]
  | ["repr", "Writes.L1Call"] => let xs := printedWritesL1Call n; return agree (shows @SyncCore.Writes.instReprL1Call.repr xs) [showsAt (@SyncCore.Writes.instReprL1Call).reprPrec 0 xs]
  | ["argument", "Writes.L1Call"] => return showsAt @SyncCore.Writes.instReprL1Call.repr 1024 (printedWritesL1Call n)
  | ["match", "Writes.L1Call"] => return String.intercalate "," [dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Writes.L1Call.storeUpper [n]) rfl (PULift.up fun _ => "storeUpper"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Writes.L1Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "addHole"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Writes.L1Call.addHoleEverywhere n (n+1)) rfl (PULift.up fun _ _ => "addHoleEverywhere"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Writes.L1Call.setAnchor n) rfl (PULift.up fun _ => "setAnchor"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 4 (SyncCore.Writes.L1Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3))) rfl (PULift.up fun _ _ _ => "storeFill"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 5 (SyncCore.Writes.L1Call.deleteIds [n]) rfl (PULift.up fun _ => "deleteIds"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 6 (SyncCore.Writes.L1Call.markUnverified [n]) rfl (PULift.up fun _ => "markUnverified"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 7 (SyncCore.Writes.L1Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "closeRange"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 8 (SyncCore.Writes.L1Call.raiseMark n [((n+1), (n+2))] (n+2)) rfl (PULift.up fun _ _ _ => "raiseMark"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 9 (SyncCore.Writes.L1Call.storeRandom [n]) rfl (PULift.up fun _ => "storeRandom"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 10 (SyncCore.Writes.L1Call.deleteAsReceived [n]) rfl (PULift.up fun _ => "deleteAsReceived"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 11 (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call) rfl (PULift.up "dropAnchor"),
      dispatch (Args := SyncCore.Writes.L1Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.L1Call.ctorIdx)
        (@SyncCore.Writes.L1Call.ctorElim  (motive := fun _ => String)) 12 (SyncCore.Writes.L1Call.markUnverifiedAll : SyncCore.Writes.L1Call) rfl (PULift.up "markUnverifiedAll")]
  | ["default", "Writes.L1Call"] => return shows (@SyncCore.Writes.instReprL1Call).reprPrec [(@SyncCore.Writes.instInhabitedL1Call).default, @SyncCore.Writes.instInhabitedL1Call.default]
  | ["eq", "Writes.WriteStep"] => return agree (table @SyncCore.Writes.instDecidableEqWriteStep (allWritesWriteStep n) (allWritesWriteStep m)) [table @SyncCore.Writes.instDecidableEqWriteStep.decEq (allWritesWriteStep n) (allWritesWriteStep m)]
  | ["repr", "Writes.WriteStep"] => let xs := printedWritesWriteStep n; return agree (shows @SyncCore.Writes.instReprWriteStep.repr xs) [showsAt (@SyncCore.Writes.instReprWriteStep).reprPrec 0 xs]
  | ["argument", "Writes.WriteStep"] => return showsAt @SyncCore.Writes.instReprWriteStep.repr 1024 (printedWritesWriteStep n)
  | ["match", "Writes.WriteStep"] => return String.intercalate "," [dispatch (Args := SyncCore.Writes.WriteStep.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.WriteStep.ctorIdx)
        (@SyncCore.Writes.WriteStep.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [n])) rfl (PULift.up fun _ => "call"),
      dispatch (Args := SyncCore.Writes.WriteStep.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.WriteStep.ctorIdx)
        (@SyncCore.Writes.WriteStep.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Writes.WriteStep.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] ((n+2), (n+3)) (n+3) true) rfl (PULift.up fun _ _ _ _ _ => "closeFill"),
      dispatch (Args := SyncCore.Writes.WriteStep.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.WriteStep.ctorIdx)
        (@SyncCore.Writes.WriteStep.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Writes.WriteStep.raiseOverMainHoles n) rfl (PULift.up fun _ => "raiseOverMainHoles")]
  | ["default", "Writes.WriteStep"] => return shows (@SyncCore.Writes.instReprWriteStep).reprPrec [(@SyncCore.Writes.instInhabitedWriteStep).default, @SyncCore.Writes.instInhabitedWriteStep.default]
  | ["eq", "Writes.TopView"] => return agree (table @SyncCore.Writes.instDecidableEqTopView (allWritesTopView n) (allWritesTopView m)) [table @SyncCore.Writes.instDecidableEqTopView.decEq (allWritesTopView n) (allWritesTopView m)]
  | ["repr", "Writes.TopView"] => let xs := printedWritesTopView n; return agree (shows @SyncCore.Writes.instReprTopView.repr xs) [showsAt (@SyncCore.Writes.instReprTopView).reprPrec 0 xs]
  | ["argument", "Writes.TopView"] => return showsAt @SyncCore.Writes.instReprTopView.repr 1024 (printedWritesTopView n)
  | ["default", "Writes.TopView"] => return shows (@SyncCore.Writes.instReprTopView).reprPrec [(@SyncCore.Writes.instInhabitedTopView).default, @SyncCore.Writes.instInhabitedTopView.default]
  | ["eq", "Writes.TopArgs"] => return agree (table @SyncCore.Writes.instDecidableEqTopArgs (allWritesTopArgs n) (allWritesTopArgs m)) [table @SyncCore.Writes.instDecidableEqTopArgs.decEq (allWritesTopArgs n) (allWritesTopArgs m)]
  | ["repr", "Writes.TopArgs"] => let xs := printedWritesTopArgs n; return agree (shows @SyncCore.Writes.instReprTopArgs.repr xs) [showsAt (@SyncCore.Writes.instReprTopArgs).reprPrec 0 xs]
  | ["argument", "Writes.TopArgs"] => return showsAt @SyncCore.Writes.instReprTopArgs.repr 1024 (printedWritesTopArgs n)
  | ["default", "Writes.TopArgs"] => return shows (@SyncCore.Writes.instReprTopArgs).reprPrec [(@SyncCore.Writes.instInhabitedTopArgs).default, @SyncCore.Writes.instInhabitedTopArgs.default]
  | ["eq", "Writes.FillCommitView"] => return agree (table @SyncCore.Writes.instDecidableEqFillCommitView (allWritesFillCommitView n) (allWritesFillCommitView m)) [table @SyncCore.Writes.instDecidableEqFillCommitView.decEq (allWritesFillCommitView n) (allWritesFillCommitView m)]
  | ["repr", "Writes.FillCommitView"] => let xs := printedWritesFillCommitView n; return agree (shows @SyncCore.Writes.instReprFillCommitView.repr xs) [showsAt (@SyncCore.Writes.instReprFillCommitView).reprPrec 0 xs]
  | ["argument", "Writes.FillCommitView"] => return showsAt @SyncCore.Writes.instReprFillCommitView.repr 1024 (printedWritesFillCommitView n)
  | ["default", "Writes.FillCommitView"] => return shows (@SyncCore.Writes.instReprFillCommitView).reprPrec [(@SyncCore.Writes.instInhabitedFillCommitView).default, @SyncCore.Writes.instInhabitedFillCommitView.default]
  | ["eq", "Writes.FillOutcome"] => return agree (table @SyncCore.Writes.instDecidableEqFillOutcome (allWritesFillOutcome n) (allWritesFillOutcome m)) [table @SyncCore.Writes.instDecidableEqFillOutcome.decEq (allWritesFillOutcome n) (allWritesFillOutcome m)]
  | ["repr", "Writes.FillOutcome"] => let xs := printedWritesFillOutcome n; return agree (shows @SyncCore.Writes.instReprFillOutcome.repr xs) [showsAt (@SyncCore.Writes.instReprFillOutcome).reprPrec 0 xs]
  | ["argument", "Writes.FillOutcome"] => return showsAt @SyncCore.Writes.instReprFillOutcome.repr 1024 (printedWritesFillOutcome n)
  | ["match", "Writes.FillOutcome"] => return String.intercalate "," [dispatch (Args := SyncCore.Writes.FillOutcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.FillOutcome.ctorIdx)
        (@SyncCore.Writes.FillOutcome.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Writes.FillOutcome.guarded : SyncCore.Writes.FillOutcome) rfl (PULift.up "guarded"),
      dispatch (Args := SyncCore.Writes.FillOutcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.FillOutcome.ctorIdx)
        (@SyncCore.Writes.FillOutcome.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Writes.FillOutcome.raced : SyncCore.Writes.FillOutcome) rfl (PULift.up "raced"),
      dispatch (Args := SyncCore.Writes.FillOutcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.FillOutcome.ctorIdx)
        (@SyncCore.Writes.FillOutcome.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Writes.FillOutcome.stale [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]) rfl (PULift.up fun _ => "stale"),
      dispatch (Args := SyncCore.Writes.FillOutcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.FillOutcome.ctorIdx)
        (@SyncCore.Writes.FillOutcome.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Writes.FillOutcome.applied [(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor : SyncCore.Writes.L1Call))]) rfl (PULift.up fun _ => "applied")]
  | ["default", "Writes.FillOutcome"] => return shows (@SyncCore.Writes.instReprFillOutcome).reprPrec [(@SyncCore.Writes.instInhabitedFillOutcome).default, @SyncCore.Writes.instInhabitedFillOutcome.default]
  | ["eq", "Writes.CloseView"] => return agree (table @SyncCore.Writes.instDecidableEqCloseView (allWritesCloseView n) (allWritesCloseView m)) [table @SyncCore.Writes.instDecidableEqCloseView.decEq (allWritesCloseView n) (allWritesCloseView m)]
  | ["repr", "Writes.CloseView"] => let xs := printedWritesCloseView n; return agree (shows @SyncCore.Writes.instReprCloseView.repr xs) [showsAt (@SyncCore.Writes.instReprCloseView).reprPrec 0 xs]
  | ["argument", "Writes.CloseView"] => return showsAt @SyncCore.Writes.instReprCloseView.repr 1024 (printedWritesCloseView n)
  | ["default", "Writes.CloseView"] => return shows (@SyncCore.Writes.instReprCloseView).reprPrec [(@SyncCore.Writes.instInhabitedCloseView).default, @SyncCore.Writes.instInhabitedCloseView.default]
  | ["eq", "Writes.RaiseView"] => return agree (table @SyncCore.Writes.instDecidableEqRaiseView (allWritesRaiseView n) (allWritesRaiseView m)) [table @SyncCore.Writes.instDecidableEqRaiseView.decEq (allWritesRaiseView n) (allWritesRaiseView m)]
  | ["repr", "Writes.RaiseView"] => let xs := printedWritesRaiseView n; return agree (shows @SyncCore.Writes.instReprRaiseView.repr xs) [showsAt (@SyncCore.Writes.instReprRaiseView).reprPrec 0 xs]
  | ["argument", "Writes.RaiseView"] => return showsAt @SyncCore.Writes.instReprRaiseView.repr 1024 (printedWritesRaiseView n)
  | ["default", "Writes.RaiseView"] => return shows (@SyncCore.Writes.instReprRaiseView).reprPrec [(@SyncCore.Writes.instInhabitedRaiseView).default, @SyncCore.Writes.instInhabitedRaiseView.default]
  | ["eq", "Writes.ResetView"] => return agree (table @SyncCore.Writes.instDecidableEqResetView (allWritesResetView n) (allWritesResetView m)) [table @SyncCore.Writes.instDecidableEqResetView.decEq (allWritesResetView n) (allWritesResetView m)]
  | ["repr", "Writes.ResetView"] => let xs := printedWritesResetView n; return agree (shows @SyncCore.Writes.instReprResetView.repr xs) [showsAt (@SyncCore.Writes.instReprResetView).reprPrec 0 xs]
  | ["argument", "Writes.ResetView"] => return showsAt @SyncCore.Writes.instReprResetView.repr 1024 (printedWritesResetView n)
  | ["default", "Writes.ResetView"] => return shows (@SyncCore.Writes.instReprResetView).reprPrec [(@SyncCore.Writes.instInhabitedResetView).default, @SyncCore.Writes.instInhabitedResetView.default]
  | ["eq", "Writes.ResetArgs"] => return agree (table @SyncCore.Writes.instDecidableEqResetArgs (allWritesResetArgs n) (allWritesResetArgs m)) [table @SyncCore.Writes.instDecidableEqResetArgs.decEq (allWritesResetArgs n) (allWritesResetArgs m)]
  | ["repr", "Writes.ResetArgs"] => let xs := printedWritesResetArgs n; return agree (shows @SyncCore.Writes.instReprResetArgs.repr xs) [showsAt (@SyncCore.Writes.instReprResetArgs).reprPrec 0 xs]
  | ["argument", "Writes.ResetArgs"] => return showsAt @SyncCore.Writes.instReprResetArgs.repr 1024 (printedWritesResetArgs n)
  | ["match", "Writes.ResetArgs"] => return String.intercalate "," [dispatch (Args := SyncCore.Writes.ResetArgs.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.ResetArgs.ctorIdx)
        (@SyncCore.Writes.ResetArgs.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Writes.ResetArgs.unlisted true) rfl (PULift.up fun _ => "unlisted"),
      dispatch (Args := SyncCore.Writes.ResetArgs.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.ResetArgs.ctorIdx)
        (@SyncCore.Writes.ResetArgs.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Writes.ResetArgs.chat n [(n+1)] true) rfl (PULift.up fun _ _ _ => "chat"),
      dispatch (Args := SyncCore.Writes.ResetArgs.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.ResetArgs.ctorIdx)
        (@SyncCore.Writes.ResetArgs.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Writes.ResetArgs.channelPast n [(n+1)]) rfl (PULift.up fun _ _ => "channelPast"),
      dispatch (Args := SyncCore.Writes.ResetArgs.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.ResetArgs.ctorIdx)
        (@SyncCore.Writes.ResetArgs.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Writes.ResetArgs.channelAt n [(n+1)]) rfl (PULift.up fun _ _ => "channelAt"),
      dispatch (Args := SyncCore.Writes.ResetArgs.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.ResetArgs.ctorIdx)
        (@SyncCore.Writes.ResetArgs.ctorElim  (motive := fun _ => String)) 4 (SyncCore.Writes.ResetArgs.channelMoved n [(n+1)] true true) rfl (PULift.up fun _ _ _ _ => "channelMoved"),
      dispatch (Args := SyncCore.Writes.ResetArgs.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.ResetArgs.ctorIdx)
        (@SyncCore.Writes.ResetArgs.ctorElim  (motive := fun _ => String)) 5 (SyncCore.Writes.ResetArgs.channelNoTop : SyncCore.Writes.ResetArgs) rfl (PULift.up "channelNoTop")]
  | ["default", "Writes.ResetArgs"] => return shows (@SyncCore.Writes.instReprResetArgs).reprPrec [(@SyncCore.Writes.instInhabitedResetArgs).default, @SyncCore.Writes.instInhabitedResetArgs.default]
  | ["eq", "Writes.ResetWrite"] => return agree (table @SyncCore.Writes.instDecidableEqResetWrite (allWritesResetWrite n) (allWritesResetWrite m)) [table @SyncCore.Writes.instDecidableEqResetWrite.decEq (allWritesResetWrite n) (allWritesResetWrite m)]
  | ["repr", "Writes.ResetWrite"] => let xs := printedWritesResetWrite n; return agree (shows @SyncCore.Writes.instReprResetWrite.repr xs) [showsAt (@SyncCore.Writes.instReprResetWrite).reprPrec 0 xs]
  | ["argument", "Writes.ResetWrite"] => return showsAt @SyncCore.Writes.instReprResetWrite.repr 1024 (printedWritesResetWrite n)
  | ["default", "Writes.ResetWrite"] => return shows (@SyncCore.Writes.instReprResetWrite).reprPrec [(@SyncCore.Writes.instInhabitedResetWrite).default, @SyncCore.Writes.instInhabitedResetWrite.default]
  | ["eq", "Writes.PrevView"] => return agree (table @SyncCore.Writes.instDecidableEqPrevView (allWritesPrevView n) (allWritesPrevView m)) [table @SyncCore.Writes.instDecidableEqPrevView.decEq (allWritesPrevView n) (allWritesPrevView m)]
  | ["repr", "Writes.PrevView"] => let xs := printedWritesPrevView n; return agree (shows @SyncCore.Writes.instReprPrevView.repr xs) [showsAt (@SyncCore.Writes.instReprPrevView).reprPrec 0 xs]
  | ["argument", "Writes.PrevView"] => return showsAt @SyncCore.Writes.instReprPrevView.repr 1024 (printedWritesPrevView n)
  | ["default", "Writes.PrevView"] => return shows (@SyncCore.Writes.instReprPrevView).reprPrec [(@SyncCore.Writes.instInhabitedPrevView).default, @SyncCore.Writes.instInhabitedPrevView.default]
  | ["eq", "Writes.Call"] => return agree (table @SyncCore.Writes.instDecidableEqCall (allWritesCall n) (allWritesCall m)) [table @SyncCore.Writes.instDecidableEqCall.decEq (allWritesCall n) (allWritesCall m)]
  | ["repr", "Writes.Call"] => let xs := printedWritesCall n; return agree (shows @SyncCore.Writes.instReprCall.repr xs) [showsAt (@SyncCore.Writes.instReprCall).reprPrec 0 xs]
  | ["argument", "Writes.Call"] => return showsAt @SyncCore.Writes.instReprCall.repr 1024 (printedWritesCall n)
  | ["match", "Writes.Call"] => return String.intercalate "," [dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Writes.Call.storeUpper [n]) rfl (PULift.up fun _ => "storeUpper"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Writes.Call.addHole (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "addHole"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Writes.Call.addHoleEverywhere n (n+1)) rfl (PULift.up fun _ _ => "addHoleEverywhere"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Writes.Call.setAnchor n) rfl (PULift.up fun _ => "setAnchor"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 4 (SyncCore.Writes.Call.storeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3))) rfl (PULift.up fun _ _ _ => "storeFill"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 5 (SyncCore.Writes.Call.deleteIds [n]) rfl (PULift.up fun _ => "deleteIds"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 6 (SyncCore.Writes.Call.markUnverified [n]) rfl (PULift.up fun _ => "markUnverified"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 7 (SyncCore.Writes.Call.closeRange (SyncCore.Index.Space.mk n (n+1) (n+2)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "closeRange"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 8 (SyncCore.Writes.Call.raiseMark n [(SyncCore.Index.IdRange.mk (n+1) (n+2))] (n+2)) rfl (PULift.up fun _ _ _ => "raiseMark"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 9 (SyncCore.Writes.Call.storeRandom [n]) rfl (PULift.up fun _ => "storeRandom"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 10 (SyncCore.Writes.Call.deleteAsReceived [n]) rfl (PULift.up fun _ => "deleteAsReceived"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 11 (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call) rfl (PULift.up "dropAnchor"),
      dispatch (Args := SyncCore.Writes.Call.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Call.ctorIdx)
        (@SyncCore.Writes.Call.ctorElim  (motive := fun _ => String)) 12 (SyncCore.Writes.Call.markUnverifiedAll : SyncCore.Writes.Call) rfl (PULift.up "markUnverifiedAll")]
  | ["default", "Writes.Call"] => return shows (@SyncCore.Writes.instReprCall).reprPrec [(@SyncCore.Writes.instInhabitedCall).default, @SyncCore.Writes.instInhabitedCall.default]
  | ["eq", "Writes.Step"] => return agree (table @SyncCore.Writes.instDecidableEqStep (allWritesStep n) (allWritesStep m)) [table @SyncCore.Writes.instDecidableEqStep.decEq (allWritesStep n) (allWritesStep m)]
  | ["repr", "Writes.Step"] => let xs := printedWritesStep n; return agree (shows @SyncCore.Writes.instReprStep.repr xs) [showsAt (@SyncCore.Writes.instReprStep).reprPrec 0 xs]
  | ["argument", "Writes.Step"] => return showsAt @SyncCore.Writes.instReprStep.repr 1024 (printedWritesStep n)
  | ["match", "Writes.Step"] => return String.intercalate "," [dispatch (Args := SyncCore.Writes.Step.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Step.ctorIdx)
        (@SyncCore.Writes.Step.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [n])) rfl (PULift.up fun _ => "call"),
      dispatch (Args := SyncCore.Writes.Step.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Step.ctorIdx)
        (@SyncCore.Writes.Step.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Writes.Step.closeFill (SyncCore.Index.Space.mk n (n+1) (n+2)) [(n+1)] (SyncCore.Index.IdRange.mk (n+2) (n+3)) (n+3) true) rfl (PULift.up fun _ _ _ _ _ => "closeFill"),
      dispatch (Args := SyncCore.Writes.Step.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Step.ctorIdx)
        (@SyncCore.Writes.Step.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Writes.Step.raiseOverMainHoles n) rfl (PULift.up fun _ => "raiseOverMainHoles")]
  | ["default", "Writes.Step"] => return shows (@SyncCore.Writes.instReprStep).reprPrec [(@SyncCore.Writes.instInhabitedStep).default, @SyncCore.Writes.instInhabitedStep.default]
  | ["eq", "Writes.Outcome"] => return agree (table @SyncCore.Writes.instDecidableEqOutcome (allWritesOutcome n) (allWritesOutcome m)) [table @SyncCore.Writes.instDecidableEqOutcome.decEq (allWritesOutcome n) (allWritesOutcome m)]
  | ["repr", "Writes.Outcome"] => let xs := printedWritesOutcome n; return agree (shows @SyncCore.Writes.instReprOutcome.repr xs) [showsAt (@SyncCore.Writes.instReprOutcome).reprPrec 0 xs]
  | ["argument", "Writes.Outcome"] => return showsAt @SyncCore.Writes.instReprOutcome.repr 1024 (printedWritesOutcome n)
  | ["match", "Writes.Outcome"] => return String.intercalate "," [dispatch (Args := SyncCore.Writes.Outcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Outcome.ctorIdx)
        (@SyncCore.Writes.Outcome.ctorElim  (motive := fun _ => String)) 0 (SyncCore.Writes.Outcome.guarded : SyncCore.Writes.Outcome) rfl (PULift.up "guarded"),
      dispatch (Args := SyncCore.Writes.Outcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Outcome.ctorIdx)
        (@SyncCore.Writes.Outcome.ctorElim  (motive := fun _ => String)) 1 (SyncCore.Writes.Outcome.raced : SyncCore.Writes.Outcome) rfl (PULift.up "raced"),
      dispatch (Args := SyncCore.Writes.Outcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Outcome.ctorIdx)
        (@SyncCore.Writes.Outcome.ctorElim  (motive := fun _ => String)) 2 (SyncCore.Writes.Outcome.stale [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]) rfl (PULift.up fun _ => "stale"),
      dispatch (Args := SyncCore.Writes.Outcome.ctorElimType  (motive := fun _ => String)) (tag := SyncCore.Writes.Outcome.ctorIdx)
        (@SyncCore.Writes.Outcome.ctorElim  (motive := fun _ => String)) 3 (SyncCore.Writes.Outcome.applied [(SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor : SyncCore.Writes.Call))]) rfl (PULift.up fun _ => "applied")]
  | ["default", "Writes.Outcome"] => return shows (@SyncCore.Writes.instReprOutcome).reprPrec [(@SyncCore.Writes.instInhabitedOutcome).default, @SyncCore.Writes.instInhabitedOutcome.default]
  | ["eq", "Writes.FillRead"] => return agree (table @SyncCore.Writes.instDecidableEqFillRead (allWritesFillRead n) (allWritesFillRead m)) [table @SyncCore.Writes.instDecidableEqFillRead.decEq (allWritesFillRead n) (allWritesFillRead m)]
  | ["repr", "Writes.FillRead"] => let xs := printedWritesFillRead n; return agree (shows @SyncCore.Writes.instReprFillRead.repr xs) [showsAt (@SyncCore.Writes.instReprFillRead).reprPrec 0 xs]
  | ["argument", "Writes.FillRead"] => return showsAt @SyncCore.Writes.instReprFillRead.repr 1024 (printedWritesFillRead n)
  | ["default", "Writes.FillRead"] => return shows (@SyncCore.Writes.instReprFillRead).reprPrec [(@SyncCore.Writes.instInhabitedFillRead).default, @SyncCore.Writes.instInhabitedFillRead.default]
  | ["eq", "Writes.CloseRead"] => return agree (table @SyncCore.Writes.instDecidableEqCloseRead (allWritesCloseRead n) (allWritesCloseRead m)) [table @SyncCore.Writes.instDecidableEqCloseRead.decEq (allWritesCloseRead n) (allWritesCloseRead m)]
  | ["repr", "Writes.CloseRead"] => let xs := printedWritesCloseRead n; return agree (shows @SyncCore.Writes.instReprCloseRead.repr xs) [showsAt (@SyncCore.Writes.instReprCloseRead).reprPrec 0 xs]
  | ["argument", "Writes.CloseRead"] => return showsAt @SyncCore.Writes.instReprCloseRead.repr 1024 (printedWritesCloseRead n)
  | ["default", "Writes.CloseRead"] => return shows (@SyncCore.Writes.instReprCloseRead).reprPrec [(@SyncCore.Writes.instInhabitedCloseRead).default, @SyncCore.Writes.instInhabitedCloseRead.default]
  | ["eq", "Writes.RaiseRead"] => return agree (table @SyncCore.Writes.instDecidableEqRaiseRead (allWritesRaiseRead n) (allWritesRaiseRead m)) [table @SyncCore.Writes.instDecidableEqRaiseRead.decEq (allWritesRaiseRead n) (allWritesRaiseRead m)]
  | ["repr", "Writes.RaiseRead"] => let xs := printedWritesRaiseRead n; return agree (shows @SyncCore.Writes.instReprRaiseRead.repr xs) [showsAt (@SyncCore.Writes.instReprRaiseRead).reprPrec 0 xs]
  | ["argument", "Writes.RaiseRead"] => return showsAt @SyncCore.Writes.instReprRaiseRead.repr 1024 (printedWritesRaiseRead n)
  | ["default", "Writes.RaiseRead"] => return shows (@SyncCore.Writes.instReprRaiseRead).reprPrec [(@SyncCore.Writes.instInhabitedRaiseRead).default, @SyncCore.Writes.instInhabitedRaiseRead.default]
  | ["eq", "Writes.ResetCalls"] => return agree (table @SyncCore.Writes.instDecidableEqResetCalls (allWritesResetCalls n) (allWritesResetCalls m)) [table @SyncCore.Writes.instDecidableEqResetCalls.decEq (allWritesResetCalls n) (allWritesResetCalls m)]
  | ["repr", "Writes.ResetCalls"] => let xs := printedWritesResetCalls n; return agree (shows @SyncCore.Writes.instReprResetCalls.repr xs) [showsAt (@SyncCore.Writes.instReprResetCalls).reprPrec 0 xs]
  | ["argument", "Writes.ResetCalls"] => return showsAt @SyncCore.Writes.instReprResetCalls.repr 1024 (printedWritesResetCalls n)
  | ["default", "Writes.ResetCalls"] => return shows (@SyncCore.Writes.instReprResetCalls).reprPrec [(@SyncCore.Writes.instInhabitedResetCalls).default, @SyncCore.Writes.instInhabitedResetCalls.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
