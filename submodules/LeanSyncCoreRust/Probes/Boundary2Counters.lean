import SyncCore.Counters.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.Counters.instReprKind.repr
  SyncCore.Counters.instInhabitedKind.default
  SyncCore.Counters.instDecidableEqKey.decEq
  SyncCore.Counters.instReprKey.repr
  SyncCore.Counters.instInhabitedKey.default
  SyncCore.Counters.instDecidableEqRequest.decEq
  SyncCore.Counters.instReprRequest.repr
  SyncCore.Counters.instInhabitedRequest.default
  SyncCore.Counters.instDecidableEqAnswer.decEq
  SyncCore.Counters.instReprAnswer.repr
  SyncCore.Counters.instInhabitedAnswer.default
  SyncCore.Counters.instDecidableEqPlan.decEq
  SyncCore.Counters.instReprPlan.repr
  SyncCore.Counters.instInhabitedPlan.default
  SyncCore.Counters.instDecidableEqCommitResult.decEq
  SyncCore.Counters.instReprCommitResult.repr
  SyncCore.Counters.instInhabitedCommitResult.default
  SyncCore.Counters.instDecidableEqInput.decEq
  SyncCore.Counters.instReprInput.repr
  SyncCore.Counters.instInhabitedInput.default
  SyncCore.Counters.instDecidableEqEffect.decEq
  SyncCore.Counters.instReprEffect.repr
  SyncCore.Counters.instInhabitedEffect.default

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

private def allCountersKind (_ : Nat) : List (SyncCore.Counters.Kind) :=
  [(SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind),
   (SyncCore.Counters.Kind.reaction : SyncCore.Counters.Kind),
   (SyncCore.Counters.Kind.pollVote : SyncCore.Counters.Kind)]

private def printedCountersKind (_ : Nat) : List (SyncCore.Counters.Kind) :=
  [(SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind),
   (SyncCore.Counters.Kind.reaction : SyncCore.Counters.Kind),
   (SyncCore.Counters.Kind.pollVote : SyncCore.Counters.Kind)]

private def allCountersKey (n : Nat) : List (SyncCore.Counters.Key) :=
  [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)),
   (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)),
   (SyncCore.Counters.Key.mk n none (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)),
   (SyncCore.Counters.Key.mk n (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)),
   (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.reaction : SyncCore.Counters.Kind))]

private def printedCountersKey (n : Nat) : List (SyncCore.Counters.Key) :=
  [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)),
   (SyncCore.Counters.Key.mk n none (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]

private def allCountersRequest (n : Nat) : List (SyncCore.Counters.Request) :=
  [(SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.Request.confirm []),
   (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)),
   (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)),
   (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+2) (n+2)),
   (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+3)),
   (SyncCore.Counters.Request.readAll (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1)),
   (SyncCore.Counters.Request.readAll (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1)),
   (SyncCore.Counters.Request.readAll (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+2))]

private def printedCountersRequest (n : Nat) : List (SyncCore.Counters.Request) :=
  [(SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.Request.confirm []),
   (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)),
   (SyncCore.Counters.Request.readAll (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1))]

private def allCountersAnswer (n : Nat) : List (SyncCore.Counters.Answer Nat) :=
  [(@SyncCore.Counters.Answer.answered Nat (n+7)),
   (@SyncCore.Counters.Answer.answered Nat (n+8)),
   (@SyncCore.Counters.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.Counters.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Counters.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedCountersAnswer (n : Nat) : List (SyncCore.Counters.Answer Nat) :=
  [(@SyncCore.Counters.Answer.answered Nat (n+7)),
   (@SyncCore.Counters.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allCountersPlan (n : Nat) : List (SyncCore.Counters.Plan Nat) :=
  [(@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+8)),
   (@SyncCore.Counters.Plan.confirmed Nat [] (n+8)),
   (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+8)),
   (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+8)),
   (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+9)),
   (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2) (n+10)),
   (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2) (n+10)),
   (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+2) (n+2) (n+10)),
   (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+3) (n+10)),
   (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2) (n+11)),
   (@SyncCore.Counters.Plan.read Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+9)),
   (@SyncCore.Counters.Plan.read Nat (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+9)),
   (@SyncCore.Counters.Plan.read Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+2) (n+9)),
   (@SyncCore.Counters.Plan.read Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+10)),
   (@SyncCore.Counters.Plan.rejected Nat (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Counters.Plan.rejected Nat (SyncCore.Counters.Request.confirm []) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Counters.Plan.rejected Nat (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Counters.Plan.rejected Nat (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.Counters.Plan.rejected Nat (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedCountersPlan (n : Nat) : List (SyncCore.Counters.Plan Nat) :=
  [(@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+8)),
   (@SyncCore.Counters.Plan.confirmed Nat [] (n+8)),
   (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+8)),
   (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2) (n+10)),
   (@SyncCore.Counters.Plan.read Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+9)),
   (@SyncCore.Counters.Plan.rejected Nat (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) (SyncCore.RequestError.floodWait (n+1)))]

private def allCountersCommitResult (n : Nat) : List (SyncCore.Counters.CommitResult) :=
  [(SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.done [] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] []),
   (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+2) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.more : SyncCore.Counters.CommitResult)]

private def printedCountersCommitResult (n : Nat) : List (SyncCore.Counters.CommitResult) :=
  [(SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.done [] []),
   (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk (n+2) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (SyncCore.Counters.CommitResult.more : SyncCore.Counters.CommitResult)]

private def allCountersInput (n : Nat) : List (SyncCore.Counters.Input Nat) :=
  [(@SyncCore.Counters.Input.visible Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (@SyncCore.Counters.Input.visible Nat []),
   (@SyncCore.Counters.Input.visible Nat [(SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (@SyncCore.Counters.Input.visible Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (@SyncCore.Counters.Input.stats Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) true),
   (@SyncCore.Counters.Input.stats Nat (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) true),
   (@SyncCore.Counters.Input.stats Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) false),
   (@SyncCore.Counters.Input.jump Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)),
   (@SyncCore.Counters.Input.jump Nat (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)),
   (@SyncCore.Counters.Input.jump Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+2) (n+2)),
   (@SyncCore.Counters.Input.jump Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+3)),
   (@SyncCore.Counters.Input.readAll Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1)),
   (@SyncCore.Counters.Input.readAll Nat (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1)),
   (@SyncCore.Counters.Input.readAll Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+2)),
   (@SyncCore.Counters.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Answer.answered Nat (n+8))),
   (@SyncCore.Counters.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Counters.Answer.answered Nat (n+8))),
   (@SyncCore.Counters.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Answer.answered Nat (n+9))),
   (@SyncCore.Counters.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))),
   (@SyncCore.Counters.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+2) (some (n+3)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])),
   (@SyncCore.Counters.Input.committed Nat (SyncCore.Token.mk (n+1)) (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+2) (some (n+3)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])),
   (@SyncCore.Counters.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Counters.CommitResult.done [] [(SyncCore.Counters.Key.mk (n+2) (some (n+3)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])),
   (@SyncCore.Counters.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Counters.CommitResult.more : SyncCore.Counters.CommitResult)),
   (@SyncCore.Counters.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.Counters.Input.timerFired Nat (SyncCore.Token.mk (n+1)))]

private def printedCountersInput (n : Nat) : List (SyncCore.Counters.Input Nat) :=
  [(@SyncCore.Counters.Input.visible Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (@SyncCore.Counters.Input.visible Nat []),
   (@SyncCore.Counters.Input.visible Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)), (SyncCore.Counters.Key.mk (n+1) (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]),
   (@SyncCore.Counters.Input.stats Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) true),
   (@SyncCore.Counters.Input.stats Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) false),
   (@SyncCore.Counters.Input.jump Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)),
   (@SyncCore.Counters.Input.readAll Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1)),
   (@SyncCore.Counters.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Answer.answered Nat (n+8))),
   (@SyncCore.Counters.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+2) (some (n+3)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])),
   (@SyncCore.Counters.Input.timerFired Nat (SyncCore.Token.mk n))]

private def allCountersEffect (n : Nat) : List (SyncCore.Counters.Effect Nat) :=
  [(@SyncCore.Counters.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])),
   (@SyncCore.Counters.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])),
   (@SyncCore.Counters.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Counters.Request.confirm [])),
   (@SyncCore.Counters.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2))),
   (@SyncCore.Counters.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+9))),
   (@SyncCore.Counters.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+9))),
   (@SyncCore.Counters.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Plan.confirmed Nat [] (n+9))),
   (@SyncCore.Counters.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2) (n+10))),
   (@SyncCore.Counters.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Counters.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Counters.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Counters.Effect.cancel Nat (SyncCore.Token.mk n)),
   (@SyncCore.Counters.Effect.cancel Nat (SyncCore.Token.mk (n+1)))]

private def printedCountersEffect (n : Nat) : List (SyncCore.Counters.Effect Nat) :=
  [(@SyncCore.Counters.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])),
   (@SyncCore.Counters.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+9))),
   (@SyncCore.Counters.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Counters.Effect.cancel Nat (SyncCore.Token.mk n))]

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Counters.Kind"] => return agree (table @SyncCore.Counters.instDecidableEqKind (allCountersKind n) (allCountersKind m)) []
  | ["repr", "Counters.Kind"] => let xs := printedCountersKind n; return agree (shows @SyncCore.Counters.instReprKind.repr xs) [showsAt (@SyncCore.Counters.instReprKind).reprPrec 0 xs]
  | ["argument", "Counters.Kind"] => return showsAt @SyncCore.Counters.instReprKind.repr 1024 (printedCountersKind n)
  | ["match", "Counters.Kind"] => return String.intercalate "," [dispatch (Args := SyncCore.Counters.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.Kind.ctorIdx)
        (@SyncCore.Counters.Kind.ctorElim (motive := fun _ => String)) 0 (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind) rfl (PULift.up "mention"),
      dispatch (Args := SyncCore.Counters.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.Kind.ctorIdx)
        (@SyncCore.Counters.Kind.ctorElim (motive := fun _ => String)) 1 (SyncCore.Counters.Kind.reaction : SyncCore.Counters.Kind) rfl (PULift.up "reaction"),
      dispatch (Args := SyncCore.Counters.Kind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.Kind.ctorIdx)
        (@SyncCore.Counters.Kind.ctorElim (motive := fun _ => String)) 2 (SyncCore.Counters.Kind.pollVote : SyncCore.Counters.Kind) rfl (PULift.up "pollVote")]
  | ["default", "Counters.Kind"] => return shows (@SyncCore.Counters.instReprKind).reprPrec [(@SyncCore.Counters.instInhabitedKind).default, @SyncCore.Counters.instInhabitedKind.default]
  | ["eq", "Counters.Key"] => return agree (table @SyncCore.Counters.instDecidableEqKey (allCountersKey n) (allCountersKey m)) [tableAgain @SyncCore.Counters.instDecidableEqKey.decEq (allCountersKey n) (allCountersKey m)]
  | ["repr", "Counters.Key"] => let xs := printedCountersKey n; return agree (shows @SyncCore.Counters.instReprKey.repr xs) [showsAt (@SyncCore.Counters.instReprKey).reprPrec 0 xs]
  | ["argument", "Counters.Key"] => return showsAt @SyncCore.Counters.instReprKey.repr 1024 (printedCountersKey n)
  | ["default", "Counters.Key"] => return shows (@SyncCore.Counters.instReprKey).reprPrec [(@SyncCore.Counters.instInhabitedKey).default, @SyncCore.Counters.instInhabitedKey.default]
  | ["eq", "Counters.Request"] => return agree (table @SyncCore.Counters.instDecidableEqRequest (allCountersRequest n) (allCountersRequest m)) [tableAgain @SyncCore.Counters.instDecidableEqRequest.decEq (allCountersRequest n) (allCountersRequest m)]
  | ["repr", "Counters.Request"] => let xs := printedCountersRequest n; return agree (shows @SyncCore.Counters.instReprRequest.repr xs) [showsAt (@SyncCore.Counters.instReprRequest).reprPrec 0 xs]
  | ["argument", "Counters.Request"] => return showsAt @SyncCore.Counters.instReprRequest.repr 1024 (printedCountersRequest n)
  | ["match", "Counters.Request"] => return String.intercalate "," [dispatch (Args := SyncCore.Counters.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.Request.ctorIdx)
        (@SyncCore.Counters.Request.ctorElim (motive := fun _ => String)) 0 (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) rfl (PULift.up fun _ => "confirm"),
      dispatch (Args := SyncCore.Counters.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.Request.ctorIdx)
        (@SyncCore.Counters.Request.ctorElim (motive := fun _ => String)) 1 (SyncCore.Counters.Request.fill (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "fill"),
      dispatch (Args := SyncCore.Counters.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.Request.ctorIdx)
        (@SyncCore.Counters.Request.ctorElim (motive := fun _ => String)) 2 (SyncCore.Counters.Request.readAll (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1)) rfl (PULift.up fun _ _ => "readAll")]
  | ["default", "Counters.Request"] => return shows (@SyncCore.Counters.instReprRequest).reprPrec [(@SyncCore.Counters.instInhabitedRequest).default, @SyncCore.Counters.instInhabitedRequest.default]
  | ["eq", "Counters.Answer"] => return agree (tableP (F := SyncCore.Counters.Answer) @SyncCore.Counters.instDecidableEqAnswer (allCountersAnswer n) (allCountersAnswer m)) [tablePAgain (F := SyncCore.Counters.Answer) @SyncCore.Counters.instDecidableEqAnswer.decEq (allCountersAnswer n) (allCountersAnswer m)]
  | ["repr", "Counters.Answer"] => return agree (showsP (F := SyncCore.Counters.Answer) @SyncCore.Counters.instReprAnswer.repr (printedCountersAnswer n)) [showsQ (F := SyncCore.Counters.Answer) @SyncCore.Counters.instReprAnswer (printedCountersAnswer n)]
  | ["argument", "Counters.Answer"] => return showsAtP (F := SyncCore.Counters.Answer) @SyncCore.Counters.instReprAnswer.repr 1024 (printedCountersAnswer n)
  | ["match", "Counters.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.Counters.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Answer.ctorIdx)
        (@SyncCore.Counters.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Counters.Answer.answered Nat (n+7)) rfl (PULift.up fun _ => "answered"),
      dispatch (Args := SyncCore.Counters.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Answer.ctorIdx)
        (@SyncCore.Counters.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Counters.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "Counters.Answer"] => return showsQ (F := SyncCore.Counters.Answer) @SyncCore.Counters.instReprAnswer [inhabitedP (F := SyncCore.Counters.Answer) @SyncCore.Counters.instInhabitedAnswer, defaultP (F := SyncCore.Counters.Answer) @SyncCore.Counters.instInhabitedAnswer.default]
  | ["eq", "Counters.Plan"] => return agree (tableP (F := SyncCore.Counters.Plan) @SyncCore.Counters.instDecidableEqPlan (allCountersPlan n) (allCountersPlan m)) [tablePAgain (F := SyncCore.Counters.Plan) @SyncCore.Counters.instDecidableEqPlan.decEq (allCountersPlan n) (allCountersPlan m)]
  | ["repr", "Counters.Plan"] => return agree (showsP (F := SyncCore.Counters.Plan) @SyncCore.Counters.instReprPlan.repr (printedCountersPlan n)) [showsQ (F := SyncCore.Counters.Plan) @SyncCore.Counters.instReprPlan (printedCountersPlan n)]
  | ["argument", "Counters.Plan"] => return showsAtP (F := SyncCore.Counters.Plan) @SyncCore.Counters.instReprPlan.repr 1024 (printedCountersPlan n)
  | ["match", "Counters.Plan"] => return String.intercalate "," [dispatch (Args := SyncCore.Counters.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Plan.ctorIdx)
        (@SyncCore.Counters.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+8)) rfl (PULift.up fun _ _ => "confirmed"),
      dispatch (Args := SyncCore.Counters.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Plan.ctorIdx)
        (@SyncCore.Counters.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Counters.Plan.filled Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2) (n+10)) rfl (PULift.up fun _ _ _ _ => "filled"),
      dispatch (Args := SyncCore.Counters.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Plan.ctorIdx)
        (@SyncCore.Counters.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Counters.Plan.read Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+9)) rfl (PULift.up fun _ _ _ => "read"),
      dispatch (Args := SyncCore.Counters.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Plan.ctorIdx)
        (@SyncCore.Counters.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Counters.Plan.rejected Nat (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) (SyncCore.RequestError.floodWait (n+1))) rfl (PULift.up fun _ _ => "rejected")]
  | ["default", "Counters.Plan"] => return showsQ (F := SyncCore.Counters.Plan) @SyncCore.Counters.instReprPlan [inhabitedP (F := SyncCore.Counters.Plan) @SyncCore.Counters.instInhabitedPlan, defaultP (F := SyncCore.Counters.Plan) @SyncCore.Counters.instInhabitedPlan.default]
  | ["eq", "Counters.CommitResult"] => return agree (table @SyncCore.Counters.instDecidableEqCommitResult (allCountersCommitResult n) (allCountersCommitResult m)) [tableAgain @SyncCore.Counters.instDecidableEqCommitResult.decEq (allCountersCommitResult n) (allCountersCommitResult m)]
  | ["repr", "Counters.CommitResult"] => let xs := printedCountersCommitResult n; return agree (shows @SyncCore.Counters.instReprCommitResult.repr xs) [showsAt (@SyncCore.Counters.instReprCommitResult).reprPrec 0 xs]
  | ["argument", "Counters.CommitResult"] => return showsAt @SyncCore.Counters.instReprCommitResult.repr 1024 (printedCountersCommitResult n)
  | ["match", "Counters.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.Counters.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.CommitResult.ctorIdx)
        (@SyncCore.Counters.CommitResult.ctorElim (motive := fun _ => String)) 0 (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) rfl (PULift.up fun _ _ => "done"),
      dispatch (Args := SyncCore.Counters.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Counters.CommitResult.ctorIdx)
        (@SyncCore.Counters.CommitResult.ctorElim (motive := fun _ => String)) 1 (SyncCore.Counters.CommitResult.more : SyncCore.Counters.CommitResult) rfl (PULift.up "more")]
  | ["default", "Counters.CommitResult"] => return shows (@SyncCore.Counters.instReprCommitResult).reprPrec [(@SyncCore.Counters.instInhabitedCommitResult).default, @SyncCore.Counters.instInhabitedCommitResult.default]
  | ["eq", "Counters.Input"] => return agree (tableP (F := SyncCore.Counters.Input) @SyncCore.Counters.instDecidableEqInput (allCountersInput n) (allCountersInput m)) [tablePAgain (F := SyncCore.Counters.Input) @SyncCore.Counters.instDecidableEqInput.decEq (allCountersInput n) (allCountersInput m)]
  | ["repr", "Counters.Input"] => return agree (showsP (F := SyncCore.Counters.Input) @SyncCore.Counters.instReprInput.repr (printedCountersInput n)) [showsQ (F := SyncCore.Counters.Input) @SyncCore.Counters.instReprInput (printedCountersInput n)]
  | ["argument", "Counters.Input"] => return showsAtP (F := SyncCore.Counters.Input) @SyncCore.Counters.instReprInput.repr 1024 (printedCountersInput n)
  | ["match", "Counters.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Counters.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Input.ctorIdx)
        (@SyncCore.Counters.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Counters.Input.visible Nat [(SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))]) rfl (PULift.up fun _ => "visible"),
      dispatch (Args := SyncCore.Counters.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Input.ctorIdx)
        (@SyncCore.Counters.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Counters.Input.stats Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) true) rfl (PULift.up fun _ _ => "stats"),
      dispatch (Args := SyncCore.Counters.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Input.ctorIdx)
        (@SyncCore.Counters.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Counters.Input.jump Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "jump"),
      dispatch (Args := SyncCore.Counters.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Input.ctorIdx)
        (@SyncCore.Counters.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Counters.Input.readAll Nat (SyncCore.Counters.Key.mk n (some (n+1)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind)) (n+1)) rfl (PULift.up fun _ _ => "readAll"),
      dispatch (Args := SyncCore.Counters.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Input.ctorIdx)
        (@SyncCore.Counters.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Counters.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Answer.answered Nat (n+8))) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.Counters.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Input.ctorIdx)
        (@SyncCore.Counters.Input.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.Counters.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Counters.CommitResult.done [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] [(SyncCore.Counters.Key.mk (n+2) (some (n+3)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.Counters.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Input.ctorIdx)
        (@SyncCore.Counters.Input.ctorElim (H := Nat) (motive := fun _ => String)) 6 (@SyncCore.Counters.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "Counters.Input"] => return showsQ (F := SyncCore.Counters.Input) @SyncCore.Counters.instReprInput [inhabitedP (F := SyncCore.Counters.Input) @SyncCore.Counters.instInhabitedInput, defaultP (F := SyncCore.Counters.Input) @SyncCore.Counters.instInhabitedInput.default]
  | ["eq", "Counters.Effect"] => return agree (tableP (F := SyncCore.Counters.Effect) @SyncCore.Counters.instDecidableEqEffect (allCountersEffect n) (allCountersEffect m)) [tablePAgain (F := SyncCore.Counters.Effect) @SyncCore.Counters.instDecidableEqEffect.decEq (allCountersEffect n) (allCountersEffect m)]
  | ["repr", "Counters.Effect"] => return agree (showsP (F := SyncCore.Counters.Effect) @SyncCore.Counters.instReprEffect.repr (printedCountersEffect n)) [showsQ (F := SyncCore.Counters.Effect) @SyncCore.Counters.instReprEffect (printedCountersEffect n)]
  | ["argument", "Counters.Effect"] => return showsAtP (F := SyncCore.Counters.Effect) @SyncCore.Counters.instReprEffect.repr 1024 (printedCountersEffect n)
  | ["match", "Counters.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Counters.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Effect.ctorIdx)
        (@SyncCore.Counters.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Counters.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Counters.Request.confirm [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))])) rfl (PULift.up fun _ _ => "send"),
      dispatch (Args := SyncCore.Counters.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Effect.ctorIdx)
        (@SyncCore.Counters.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Counters.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Counters.Plan.confirmed Nat [(SyncCore.Counters.Key.mk (n+1) (some (n+2)) (SyncCore.Counters.Kind.mention : SyncCore.Counters.Kind))] (n+9))) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.Counters.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Effect.ctorIdx)
        (@SyncCore.Counters.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Counters.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.Counters.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Counters.Effect.ctorIdx)
        (@SyncCore.Counters.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Counters.Effect.cancel Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel")]
  | ["default", "Counters.Effect"] => return showsQ (F := SyncCore.Counters.Effect) @SyncCore.Counters.instReprEffect [inhabitedP (F := SyncCore.Counters.Effect) @SyncCore.Counters.instInhabitedEffect, defaultP (F := SyncCore.Counters.Effect) @SyncCore.Counters.instInhabitedEffect.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
