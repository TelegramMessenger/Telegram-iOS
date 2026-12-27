import SyncCore.Account.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.Account.instDecidableEqRequest.decEq
  SyncCore.Account.instReprRequest.repr
  SyncCore.Account.instInhabitedRequest.default
  SyncCore.Account.instDecidableEqAnswer.decEq
  SyncCore.Account.instReprAnswer.repr
  SyncCore.Account.instInhabitedAnswer.default
  SyncCore.Account.instReprPlanOrigin.repr
  SyncCore.Account.instInhabitedPlanOrigin.default
  SyncCore.Account.instDecidableEqWritePlan.decEq
  SyncCore.Account.instReprWritePlan.repr
  SyncCore.Account.instInhabitedWritePlan.default
  SyncCore.Account.instDecidableEqCommitResult.decEq
  SyncCore.Account.instReprCommitResult.repr
  SyncCore.Account.instInhabitedCommitResult.default
  SyncCore.Account.instDecidableEqPollInputs.decEq
  SyncCore.Account.instReprPollInputs.repr
  SyncCore.Account.instInhabitedPollInputs.default
  SyncCore.Account.instDecidableEqInput.decEq
  SyncCore.Account.instReprInput.repr
  SyncCore.Account.instInhabitedInput.default
  SyncCore.Account.instDecidableEqEffect.decEq
  SyncCore.Account.instReprEffect.repr
  SyncCore.Account.instInhabitedEffect.default
  SyncCore.Account.instReprPolicyKind.repr
  SyncCore.Account.instInhabitedPolicyKind.default
  SyncCore.Account.instDecidableEqPolicy.decEq
  SyncCore.Account.instReprPolicy.repr
  SyncCore.Account.instInhabitedPolicy.default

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

private def allAccountRequest (n : Nat) : List (SyncCore.Account.Request) :=
  [(SyncCore.Account.Request.firstPage n (n+1)),
   (SyncCore.Account.Request.firstPage (n+1) (n+1)),
   (SyncCore.Account.Request.firstPage n (n+2)),
   (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)) (some (n+1))),
   (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk (n+1) (n+1) (n+2) (n+3)) (some (n+1))),
   (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)) none),
   (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)) (some (n+2)))]

private def printedAccountRequest (n : Nat) : List (SyncCore.Account.Request) :=
  [(SyncCore.Account.Request.firstPage n (n+1)),
   (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)) (some (n+1))),
   (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)) none)]

private def allAccountAnswer (n : Nat) : List (SyncCore.Account.Answer Nat) :=
  [(@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))),
   (@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk (n+1) (n+1) (n+2) (n+3))),
   (@SyncCore.Account.Answer.differenceEmpty Nat n (n+1) (n+9)),
   (@SyncCore.Account.Answer.differenceEmpty Nat (n+1) (n+1) (n+9)),
   (@SyncCore.Account.Answer.differenceEmpty Nat n (n+2) (n+9)),
   (@SyncCore.Account.Answer.differenceEmpty Nat n (n+1) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+3) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+11)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+3) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+11)),
   (@SyncCore.Account.Answer.differenceTooLong Nat n),
   (@SyncCore.Account.Answer.differenceTooLong Nat (n+1)),
   (@SyncCore.Account.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.Account.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Account.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedAccountAnswer (n : Nat) : List (SyncCore.Account.Answer Nat) :=
  [(@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))),
   (@SyncCore.Account.Answer.differenceEmpty Nat n (n+1) (n+9)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[] #[] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[] #[] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)),
   (@SyncCore.Account.Answer.differenceTooLong Nat n),
   (@SyncCore.Account.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allAccountPlanOrigin (_ : Nat) : List (SyncCore.Account.PlanOrigin) :=
  [(SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin),
   (SyncCore.Account.PlanOrigin.difference : SyncCore.Account.PlanOrigin)]

private def printedAccountPlanOrigin (_ : Nat) : List (SyncCore.Account.PlanOrigin) :=
  [(SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin),
   (SyncCore.Account.PlanOrigin.difference : SyncCore.Account.PlanOrigin)]

private def allAccountWritePlan (n : Nat) : List (SyncCore.Account.WritePlan Nat) :=
  [(@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.difference : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+2) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.unguarded : SyncCore.StateGuard) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+10)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9), (n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10), (n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] none (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+7)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) none),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+8) (n+8) (n+9) (n+10))))]

private def printedAccountWritePlan (n : Nat) : List (SyncCore.Account.WritePlan Nat) :=
  [(@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9)] #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10)))),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[] #[] #[] #[] none none),
   (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) #[(n+9), (n+10)] #[(n+10), (n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (n+6)) (some (SyncCore.AccountState.mk (n+7) (n+8) (n+9) (n+10))))]

private def allAccountCommitResult (n : Nat) : List (SyncCore.Account.CommitResult Nat) :=
  [(@SyncCore.Account.CommitResult.applied Nat (some (n+7)) true),
   (@SyncCore.Account.CommitResult.applied Nat none true),
   (@SyncCore.Account.CommitResult.applied Nat (some (n+8)) true),
   (@SyncCore.Account.CommitResult.applied Nat (some (n+7)) false),
   (@SyncCore.Account.CommitResult.rejected Nat (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)))),
   (@SyncCore.Account.CommitResult.rejected Nat none),
   (@SyncCore.Account.CommitResult.rejected Nat (some (SyncCore.AccountState.mk (n+1) (n+1) (n+2) (n+3)))),
   (@SyncCore.Account.CommitResult.discarded Nat : SyncCore.Account.CommitResult Nat)]

private def printedAccountCommitResult (n : Nat) : List (SyncCore.Account.CommitResult Nat) :=
  [(@SyncCore.Account.CommitResult.applied Nat (some (n+7)) true),
   (@SyncCore.Account.CommitResult.applied Nat none false),
   (@SyncCore.Account.CommitResult.rejected Nat (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)))),
   (@SyncCore.Account.CommitResult.rejected Nat none),
   (@SyncCore.Account.CommitResult.discarded Nat : SyncCore.Account.CommitResult Nat)]

private def allAccountPollInputs (n : Nat) : List (SyncCore.Account.PollInputs) :=
  [(SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))) (some (n+1))),
   (SyncCore.Account.PollInputs.mk none (some (n+1))),
   (SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk (n+1) (n+1) (n+2) (n+3))) (some (n+1))),
   (SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))) none),
   (SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))) (some (n+2)))]

private def printedAccountPollInputs (n : Nat) : List (SyncCore.Account.PollInputs) :=
  [(SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))) (some (n+1))),
   (SyncCore.Account.PollInputs.mk none none)]

private def allAccountInput (n : Nat) : List (SyncCore.Account.Input Nat) :=
  [(@SyncCore.Account.Input.launched Nat : SyncCore.Account.Input Nat),
   (@SyncCore.Account.Input.storeChanged Nat (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)))),
   (@SyncCore.Account.Input.storeChanged Nat none),
   (@SyncCore.Account.Input.storeChanged Nat (some (SyncCore.AccountState.mk (n+1) (n+1) (n+2) (n+3)))),
   (@SyncCore.Account.Input.pushed Nat #[(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8))] (n+8)),
   (@SyncCore.Account.Input.pushed Nat #[] (n+8)),
   (@SyncCore.Account.Input.pushed Nat #[(@SyncCore.UpdateGroup.withPts Nat #[] (n+8))] (n+8)),
   (@SyncCore.Account.Input.pushed Nat #[(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)), (@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8))] (n+8)),
   (@SyncCore.Account.Input.pushed Nat #[(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8))] (n+9)),
   (@SyncCore.Account.Input.pollInputs Nat (SyncCore.Token.mk n) (SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) (some (n+2)))),
   (@SyncCore.Account.Input.pollInputs Nat (SyncCore.Token.mk (n+1)) (SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) (some (n+2)))),
   (@SyncCore.Account.Input.pollInputs Nat (SyncCore.Token.mk n) (SyncCore.Account.PollInputs.mk none (some (n+2)))),
   (@SyncCore.Account.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk (n+2) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Account.Answer.differenceEmpty Nat n (n+1) (n+9))),
   (@SyncCore.Account.Input.committed Nat (SyncCore.Token.mk n) (@SyncCore.Account.CommitResult.applied Nat (some (n+8)) true)),
   (@SyncCore.Account.Input.committed Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Account.CommitResult.applied Nat (some (n+8)) true)),
   (@SyncCore.Account.Input.committed Nat (SyncCore.Token.mk n) (@SyncCore.Account.CommitResult.applied Nat none true)),
   (@SyncCore.Account.Input.committed Nat (SyncCore.Token.mk n) (@SyncCore.Account.CommitResult.rejected Nat (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))))),
   (@SyncCore.Account.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Input.timerFired Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Account.Input.resetDone Nat (SyncCore.Token.mk n) (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.resetDone Nat (SyncCore.Token.mk (n+1)) (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.resetDone Nat (SyncCore.Token.mk n) none),
   (@SyncCore.Account.Input.resetDone Nat (SyncCore.Token.mk n) (some (SyncCore.AccountState.mk (n+2) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.dispatched Nat (SyncCore.Token.mk n) (some (n+8))),
   (@SyncCore.Account.Input.dispatched Nat (SyncCore.Token.mk (n+1)) (some (n+8))),
   (@SyncCore.Account.Input.dispatched Nat (SyncCore.Token.mk n) none),
   (@SyncCore.Account.Input.dispatched Nat (SyncCore.Token.mk n) (some (n+9))),
   (@SyncCore.Account.Input.chainEnded Nat (SyncCore.Token.mk n) true),
   (@SyncCore.Account.Input.chainEnded Nat (SyncCore.Token.mk (n+1)) true),
   (@SyncCore.Account.Input.chainEnded Nat (SyncCore.Token.mk n) false),
   (@SyncCore.Account.Input.channelResetsEnded Nat (some (n+7))),
   (@SyncCore.Account.Input.channelResetsEnded Nat none),
   (@SyncCore.Account.Input.channelResetsEnded Nat (some (n+8))),
   (@SyncCore.Account.Input.customAdded Nat n),
   (@SyncCore.Account.Input.customAdded Nat (n+1)),
   (@SyncCore.Account.Input.customDone Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Input.customDone Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Account.Input.barrierAdded Nat n),
   (@SyncCore.Account.Input.barrierAdded Nat (n+1)),
   (@SyncCore.Account.Input.barrierRemoved Nat n),
   (@SyncCore.Account.Input.barrierRemoved Nat (n+1)),
   (@SyncCore.Account.Input.probed Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Input.probed Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Account.Input.prebuiltAdded Nat (n+7)),
   (@SyncCore.Account.Input.prebuiltAdded Nat (n+8))]

private def printedAccountInput (n : Nat) : List (SyncCore.Account.Input Nat) :=
  [(@SyncCore.Account.Input.launched Nat : SyncCore.Account.Input Nat),
   (@SyncCore.Account.Input.storeChanged Nat (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)))),
   (@SyncCore.Account.Input.storeChanged Nat none),
   (@SyncCore.Account.Input.pushed Nat #[(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8))] (n+8)),
   (@SyncCore.Account.Input.pushed Nat #[] (n+8)),
   (@SyncCore.Account.Input.pushed Nat #[(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)), (@SyncCore.UpdateGroup.withPts Nat #[] (n+8))] (n+8)),
   (@SyncCore.Account.Input.pollInputs Nat (SyncCore.Token.mk n) (SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) (some (n+2)))),
   (@SyncCore.Account.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.committed Nat (SyncCore.Token.mk n) (@SyncCore.Account.CommitResult.applied Nat (some (n+8)) true)),
   (@SyncCore.Account.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Input.resetDone Nat (SyncCore.Token.mk n) (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))),
   (@SyncCore.Account.Input.resetDone Nat (SyncCore.Token.mk n) none),
   (@SyncCore.Account.Input.dispatched Nat (SyncCore.Token.mk n) (some (n+8))),
   (@SyncCore.Account.Input.dispatched Nat (SyncCore.Token.mk n) none),
   (@SyncCore.Account.Input.chainEnded Nat (SyncCore.Token.mk n) true),
   (@SyncCore.Account.Input.chainEnded Nat (SyncCore.Token.mk n) false),
   (@SyncCore.Account.Input.channelResetsEnded Nat (some (n+7))),
   (@SyncCore.Account.Input.channelResetsEnded Nat none),
   (@SyncCore.Account.Input.customAdded Nat n),
   (@SyncCore.Account.Input.customDone Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Input.barrierAdded Nat n),
   (@SyncCore.Account.Input.barrierRemoved Nat n),
   (@SyncCore.Account.Input.probed Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Input.prebuiltAdded Nat (n+7))]

private def allAccountEffect (n : Nat) : List (SyncCore.Account.Effect Nat) :=
  [(@SyncCore.Account.Effect.readPollInputs Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Effect.readPollInputs Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Account.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Account.Request.firstPage (n+1) (n+2))),
   (@SyncCore.Account.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Account.Request.firstPage (n+1) (n+2))),
   (@SyncCore.Account.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Account.Request.firstPage (n+2) (n+2))),
   (@SyncCore.Account.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)) (some (n+1)))),
   (@SyncCore.Account.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.unguarded : SyncCore.StateGuard) #[(n+10)] #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (n+7)) (some (SyncCore.AccountState.mk (n+8) (n+9) (n+10) (n+11))))),
   (@SyncCore.Account.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.unguarded : SyncCore.StateGuard) #[(n+10)] #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (n+7)) (some (SyncCore.AccountState.mk (n+8) (n+9) (n+10) (n+11))))),
   (@SyncCore.Account.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.difference : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.unguarded : SyncCore.StateGuard) #[(n+10)] #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (n+7)) (some (SyncCore.AccountState.mk (n+8) (n+9) (n+10) (n+11))))),
   (@SyncCore.Account.Effect.replayPrebuilt Nat (SyncCore.Token.mk n) (n+8)),
   (@SyncCore.Account.Effect.replayPrebuilt Nat (SyncCore.Token.mk (n+1)) (n+8)),
   (@SyncCore.Account.Effect.replayPrebuilt Nat (SyncCore.Token.mk n) (n+9)),
   (@SyncCore.Account.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Account.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Account.Effect.waitBeforeReset Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.waitBeforeReset Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Account.Effect.waitBeforeReset Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Account.Effect.resetAccount Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.resetAccount Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Account.Effect.resetAccount Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Account.Effect.firstLaunchCommit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5))),
   (@SyncCore.Account.Effect.firstLaunchCommit Nat (SyncCore.Token.mk (n+1)) (SyncCore.Token.mk (n+1)) (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5))),
   (@SyncCore.Account.Effect.firstLaunchCommit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+2)) (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5))),
   (@SyncCore.Account.Effect.firstLaunchCommit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (SyncCore.AccountState.mk (n+3) (n+3) (n+4) (n+5))),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[(n+8)]),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk (n+1)) #[(n+8)]),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[]),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[(n+9)]),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[(n+8), (n+8)]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[(n+8)]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk (n+1)) #[(n+8)]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[(n+9)]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[(n+8), (n+8)]),
   (@SyncCore.Account.Effect.runCustom Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.runCustom Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Account.Effect.runCustom Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Account.Effect.probe Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Effect.probe Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Account.Effect.barrierPassed Nat #[n] #[(n+8)]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[] #[(n+8)]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[(n+1)] #[(n+8)]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[n, n] #[(n+8)]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[n] #[]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[n] #[(n+9)]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[n] #[(n+8), (n+8)]),
   (@SyncCore.Account.Effect.status Nat (SyncCore.SyncStatus.catchingUp : SyncCore.SyncStatus)),
   (@SyncCore.Account.Effect.status Nat (SyncCore.SyncStatus.idle : SyncCore.SyncStatus))]

private def printedAccountEffect (n : Nat) : List (SyncCore.Account.Effect Nat) :=
  [(@SyncCore.Account.Effect.readPollInputs Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Account.Request.firstPage (n+1) (n+2))),
   (@SyncCore.Account.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.unguarded : SyncCore.StateGuard) #[(n+10)] #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (n+7)) (some (SyncCore.AccountState.mk (n+8) (n+9) (n+10) (n+11))))),
   (@SyncCore.Account.Effect.replayPrebuilt Nat (SyncCore.Token.mk n) (n+8)),
   (@SyncCore.Account.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.waitBeforeReset Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.resetAccount Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.firstLaunchCommit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5))),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[(n+8)]),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[]),
   (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[(n+8), (n+9)]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[(n+8)]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[]),
   (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[(n+8), (n+9)]),
   (@SyncCore.Account.Effect.runCustom Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Account.Effect.probe Nat (SyncCore.Token.mk n)),
   (@SyncCore.Account.Effect.barrierPassed Nat #[n] #[(n+8)]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[] #[]),
   (@SyncCore.Account.Effect.barrierPassed Nat #[n, (n+1)] #[(n+8), (n+9)]),
   (@SyncCore.Account.Effect.status Nat (SyncCore.SyncStatus.catchingUp : SyncCore.SyncStatus))]

private def allAccountPolicyKind (_ : Nat) : List (SyncCore.Account.PolicyKind) :=
  [(SyncCore.Account.PolicyKind.mainApp : SyncCore.Account.PolicyKind),
   (SyncCore.Account.PolicyKind.notificationExtension : SyncCore.Account.PolicyKind)]

private def printedAccountPolicyKind (_ : Nat) : List (SyncCore.Account.PolicyKind) :=
  [(SyncCore.Account.PolicyKind.mainApp : SyncCore.Account.PolicyKind),
   (SyncCore.Account.PolicyKind.notificationExtension : SyncCore.Account.PolicyKind)]

private def allAccountPolicy (n : Nat) : List (SyncCore.Account.Policy) :=
  [(SyncCore.Account.Policy.mk n (SyncCore.Account.PolicyKind.mainApp : SyncCore.Account.PolicyKind)),
   (SyncCore.Account.Policy.mk (n+1) (SyncCore.Account.PolicyKind.mainApp : SyncCore.Account.PolicyKind)),
   (SyncCore.Account.Policy.mk n (SyncCore.Account.PolicyKind.notificationExtension : SyncCore.Account.PolicyKind))]

private def printedAccountPolicy (n : Nat) : List (SyncCore.Account.Policy) :=
  [(SyncCore.Account.Policy.mk n (SyncCore.Account.PolicyKind.mainApp : SyncCore.Account.PolicyKind))]

@[noinline, nospecialize]
private def tokens (of : {H : Type} → Account.Effect H → Option Token) (n : Nat) : String :=
  let plan : Account.WritePlan Nat := ⟨.batch, .noState, #[], #[], #[], #[], none, none⟩
  let effects : List (Account.Effect Nat) :=
    [.readPollInputs ⟨n+1⟩, .send ⟨n+2⟩ .firstLaunchBatch, .commit ⟨n+3⟩ plan, .replayPrebuilt ⟨n+4⟩ n,
     .startTimer ⟨n+5⟩ n, .waitBeforeReset ⟨n+6⟩ n, .resetAccount ⟨n+7⟩ n,
     .firstLaunchCommit ⟨n+8⟩ ⟨n+80⟩ ⟨n, n, n, n⟩, .dispatch ⟨n+9⟩ #[], .endChain ⟨n+10⟩ #[],
     .runCustom ⟨n+11⟩ n, .probe ⟨n+12⟩, .barrierPassed #[n] #[], .status .idle]
  " ".intercalate (effects.map fun e => ((of e).map fun t => toString t.n).getD "-")

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "tokens" => return tokens @Account.Effect.token? n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Account.Request"] => return agree (table @SyncCore.Account.instDecidableEqRequest (allAccountRequest n) (allAccountRequest m)) [tableAgain @SyncCore.Account.instDecidableEqRequest.decEq (allAccountRequest n) (allAccountRequest m)]
  | ["repr", "Account.Request"] => let xs := printedAccountRequest n; return agree (shows @SyncCore.Account.instReprRequest.repr xs) [showsAt (@SyncCore.Account.instReprRequest).reprPrec 0 xs]
  | ["argument", "Account.Request"] => return showsAt @SyncCore.Account.instReprRequest.repr 1024 (printedAccountRequest n)
  | ["match", "Account.Request"] => return String.intercalate "," [dispatch (Args := SyncCore.Account.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Account.Request.ctorIdx)
        (@SyncCore.Account.Request.ctorElim (motive := fun _ => String)) 0 (SyncCore.Account.Request.firstPage n (n+1)) rfl (PULift.up fun _ _ => "firstPage"),
      dispatch (Args := SyncCore.Account.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Account.Request.ctorIdx)
        (@SyncCore.Account.Request.ctorElim (motive := fun _ => String)) 1 (SyncCore.Account.Request.getDifference (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)) (some (n+1))) rfl (PULift.up fun _ _ => "getDifference")]
  | ["default", "Account.Request"] => return shows (@SyncCore.Account.instReprRequest).reprPrec [(@SyncCore.Account.instInhabitedRequest).default, @SyncCore.Account.instInhabitedRequest.default]
  | ["eq", "Account.Answer"] => return agree (tableP (F := SyncCore.Account.Answer) @SyncCore.Account.instDecidableEqAnswer (allAccountAnswer n) (allAccountAnswer m)) [tablePAgain (F := SyncCore.Account.Answer) @SyncCore.Account.instDecidableEqAnswer.decEq (allAccountAnswer n) (allAccountAnswer m)]
  | ["repr", "Account.Answer"] => return agree (showsP (F := SyncCore.Account.Answer) @SyncCore.Account.instReprAnswer.repr (printedAccountAnswer n)) [showsQ (F := SyncCore.Account.Answer) @SyncCore.Account.instReprAnswer (printedAccountAnswer n)]
  | ["argument", "Account.Answer"] => return showsAtP (F := SyncCore.Account.Answer) @SyncCore.Account.instReprAnswer.repr 1024 (printedAccountAnswer n)
  | ["match", "Account.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.Account.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Answer.ctorIdx)
        (@SyncCore.Account.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))) rfl (PULift.up fun _ => "firstPage"),
      dispatch (Args := SyncCore.Account.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Answer.ctorIdx)
        (@SyncCore.Account.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Account.Answer.differenceEmpty Nat n (n+1) (n+9)) rfl (PULift.up fun _ _ _ => "differenceEmpty"),
      dispatch (Args := SyncCore.Account.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Answer.ctorIdx)
        (@SyncCore.Account.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Account.Answer.difference Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)) rfl (PULift.up fun _ _ _ _ => "difference"),
      dispatch (Args := SyncCore.Account.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Answer.ctorIdx)
        (@SyncCore.Account.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Account.Answer.differenceSlice Nat #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+2))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+10))] (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5)) (n+10)) rfl (PULift.up fun _ _ _ _ => "differenceSlice"),
      dispatch (Args := SyncCore.Account.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Answer.ctorIdx)
        (@SyncCore.Account.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Account.Answer.differenceTooLong Nat n) rfl (PULift.up fun _ => "differenceTooLong"),
      dispatch (Args := SyncCore.Account.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Answer.ctorIdx)
        (@SyncCore.Account.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.Account.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "Account.Answer"] => return showsQ (F := SyncCore.Account.Answer) @SyncCore.Account.instReprAnswer [inhabitedP (F := SyncCore.Account.Answer) @SyncCore.Account.instInhabitedAnswer, defaultP (F := SyncCore.Account.Answer) @SyncCore.Account.instInhabitedAnswer.default]
  | ["eq", "Account.PlanOrigin"] => return agree (table @SyncCore.Account.instDecidableEqPlanOrigin (allAccountPlanOrigin n) (allAccountPlanOrigin m)) []
  | ["repr", "Account.PlanOrigin"] => let xs := printedAccountPlanOrigin n; return agree (shows @SyncCore.Account.instReprPlanOrigin.repr xs) [showsAt (@SyncCore.Account.instReprPlanOrigin).reprPrec 0 xs]
  | ["argument", "Account.PlanOrigin"] => return showsAt @SyncCore.Account.instReprPlanOrigin.repr 1024 (printedAccountPlanOrigin n)
  | ["match", "Account.PlanOrigin"] => return String.intercalate "," [dispatch (Args := SyncCore.Account.PlanOrigin.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Account.PlanOrigin.ctorIdx)
        (@SyncCore.Account.PlanOrigin.ctorElim (motive := fun _ => String)) 0 (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) rfl (PULift.up "batch"),
      dispatch (Args := SyncCore.Account.PlanOrigin.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Account.PlanOrigin.ctorIdx)
        (@SyncCore.Account.PlanOrigin.ctorElim (motive := fun _ => String)) 1 (SyncCore.Account.PlanOrigin.difference : SyncCore.Account.PlanOrigin) rfl (PULift.up "difference")]
  | ["default", "Account.PlanOrigin"] => return shows (@SyncCore.Account.instReprPlanOrigin).reprPrec [(@SyncCore.Account.instInhabitedPlanOrigin).default, @SyncCore.Account.instInhabitedPlanOrigin.default]
  | ["eq", "Account.WritePlan"] => return agree (tableP (F := SyncCore.Account.WritePlan) @SyncCore.Account.instDecidableEqWritePlan (allAccountWritePlan n) (allAccountWritePlan m)) [tablePAgain (F := SyncCore.Account.WritePlan) @SyncCore.Account.instDecidableEqWritePlan.decEq (allAccountWritePlan n) (allAccountWritePlan m)]
  | ["repr", "Account.WritePlan"] => return agree (showsP (F := SyncCore.Account.WritePlan) @SyncCore.Account.instReprWritePlan.repr (printedAccountWritePlan n)) [showsQ (F := SyncCore.Account.WritePlan) @SyncCore.Account.instReprWritePlan (printedAccountWritePlan n)]
  | ["argument", "Account.WritePlan"] => return showsAtP (F := SyncCore.Account.WritePlan) @SyncCore.Account.instReprWritePlan.repr 1024 (printedAccountWritePlan n)
  | ["default", "Account.WritePlan"] => return showsQ (F := SyncCore.Account.WritePlan) @SyncCore.Account.instReprWritePlan [inhabitedP (F := SyncCore.Account.WritePlan) @SyncCore.Account.instInhabitedWritePlan, defaultP (F := SyncCore.Account.WritePlan) @SyncCore.Account.instInhabitedWritePlan.default]
  | ["eq", "Account.CommitResult"] => return agree (tableP (F := SyncCore.Account.CommitResult) @SyncCore.Account.instDecidableEqCommitResult (allAccountCommitResult n) (allAccountCommitResult m)) [tablePAgain (F := SyncCore.Account.CommitResult) @SyncCore.Account.instDecidableEqCommitResult.decEq (allAccountCommitResult n) (allAccountCommitResult m)]
  | ["repr", "Account.CommitResult"] => return agree (showsP (F := SyncCore.Account.CommitResult) @SyncCore.Account.instReprCommitResult.repr (printedAccountCommitResult n)) [showsQ (F := SyncCore.Account.CommitResult) @SyncCore.Account.instReprCommitResult (printedAccountCommitResult n)]
  | ["argument", "Account.CommitResult"] => return showsAtP (F := SyncCore.Account.CommitResult) @SyncCore.Account.instReprCommitResult.repr 1024 (printedAccountCommitResult n)
  | ["match", "Account.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.Account.CommitResult.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.CommitResult.ctorIdx)
        (@SyncCore.Account.CommitResult.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Account.CommitResult.applied Nat (some (n+7)) true) rfl (PULift.up fun _ _ => "applied"),
      dispatch (Args := SyncCore.Account.CommitResult.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.CommitResult.ctorIdx)
        (@SyncCore.Account.CommitResult.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Account.CommitResult.rejected Nat (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)))) rfl (PULift.up fun _ => "rejected"),
      dispatch (Args := SyncCore.Account.CommitResult.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.CommitResult.ctorIdx)
        (@SyncCore.Account.CommitResult.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Account.CommitResult.discarded Nat : SyncCore.Account.CommitResult Nat) rfl (PULift.up "discarded")]
  | ["default", "Account.CommitResult"] => return showsQ (F := SyncCore.Account.CommitResult) @SyncCore.Account.instReprCommitResult [inhabitedP (F := SyncCore.Account.CommitResult) @SyncCore.Account.instInhabitedCommitResult, defaultP (F := SyncCore.Account.CommitResult) @SyncCore.Account.instInhabitedCommitResult.default]
  | ["eq", "Account.PollInputs"] => return agree (table @SyncCore.Account.instDecidableEqPollInputs (allAccountPollInputs n) (allAccountPollInputs m)) [tableAgain @SyncCore.Account.instDecidableEqPollInputs.decEq (allAccountPollInputs n) (allAccountPollInputs m)]
  | ["repr", "Account.PollInputs"] => let xs := printedAccountPollInputs n; return agree (shows @SyncCore.Account.instReprPollInputs.repr xs) [showsAt (@SyncCore.Account.instReprPollInputs).reprPrec 0 xs]
  | ["argument", "Account.PollInputs"] => return showsAt @SyncCore.Account.instReprPollInputs.repr 1024 (printedAccountPollInputs n)
  | ["default", "Account.PollInputs"] => return shows (@SyncCore.Account.instReprPollInputs).reprPrec [(@SyncCore.Account.instInhabitedPollInputs).default, @SyncCore.Account.instInhabitedPollInputs.default]
  | ["eq", "Account.Input"] => return agree (tableP (F := SyncCore.Account.Input) @SyncCore.Account.instDecidableEqInput (allAccountInput n) (allAccountInput m)) [tablePAgain (F := SyncCore.Account.Input) @SyncCore.Account.instDecidableEqInput.decEq (allAccountInput n) (allAccountInput m)]
  | ["repr", "Account.Input"] => return agree (showsP (F := SyncCore.Account.Input) @SyncCore.Account.instReprInput.repr (printedAccountInput n)) [showsQ (F := SyncCore.Account.Input) @SyncCore.Account.instReprInput (printedAccountInput n)]
  | ["argument", "Account.Input"] => return showsAtP (F := SyncCore.Account.Input) @SyncCore.Account.instReprInput.repr 1024 (printedAccountInput n)
  | ["match", "Account.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Account.Input.launched Nat : SyncCore.Account.Input Nat) rfl (PULift.up "launched"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Account.Input.storeChanged Nat (some (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)))) rfl (PULift.up fun _ => "storeChanged"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Account.Input.pushed Nat #[(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8))] (n+8)) rfl (PULift.up fun _ _ => "pushed"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Account.Input.pollInputs Nat (SyncCore.Token.mk n) (SyncCore.Account.PollInputs.mk (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4))) (some (n+2)))) rfl (PULift.up fun _ _ => "pollInputs"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Account.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Account.Answer.firstPage Nat (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.Account.Input.committed Nat (SyncCore.Token.mk n) (@SyncCore.Account.CommitResult.applied Nat (some (n+8)) true)) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 6 (@SyncCore.Account.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 7 (@SyncCore.Account.Input.resetDone Nat (SyncCore.Token.mk n) (some (SyncCore.AccountState.mk (n+1) (n+2) (n+3) (n+4)))) rfl (PULift.up fun _ _ => "resetDone"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 8 (@SyncCore.Account.Input.dispatched Nat (SyncCore.Token.mk n) (some (n+8))) rfl (PULift.up fun _ _ => "dispatched"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 9 (@SyncCore.Account.Input.chainEnded Nat (SyncCore.Token.mk n) true) rfl (PULift.up fun _ _ => "chainEnded"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 10 (@SyncCore.Account.Input.channelResetsEnded Nat (some (n+7))) rfl (PULift.up fun _ => "channelResetsEnded"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 11 (@SyncCore.Account.Input.customAdded Nat n) rfl (PULift.up fun _ => "customAdded"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 12 (@SyncCore.Account.Input.customDone Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "customDone"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 13 (@SyncCore.Account.Input.barrierAdded Nat n) rfl (PULift.up fun _ => "barrierAdded"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 14 (@SyncCore.Account.Input.barrierRemoved Nat n) rfl (PULift.up fun _ => "barrierRemoved"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 15 (@SyncCore.Account.Input.probed Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "probed"),
      dispatch (Args := SyncCore.Account.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Input.ctorIdx)
        (@SyncCore.Account.Input.ctorElim (H := Nat) (motive := fun _ => String)) 16 (@SyncCore.Account.Input.prebuiltAdded Nat (n+7)) rfl (PULift.up fun _ => "prebuiltAdded")]
  | ["default", "Account.Input"] => return showsQ (F := SyncCore.Account.Input) @SyncCore.Account.instReprInput [inhabitedP (F := SyncCore.Account.Input) @SyncCore.Account.instInhabitedInput, defaultP (F := SyncCore.Account.Input) @SyncCore.Account.instInhabitedInput.default]
  | ["eq", "Account.Effect"] => return agree (tableP (F := SyncCore.Account.Effect) @SyncCore.Account.instDecidableEqEffect (allAccountEffect n) (allAccountEffect m)) [tablePAgain (F := SyncCore.Account.Effect) @SyncCore.Account.instDecidableEqEffect.decEq (allAccountEffect n) (allAccountEffect m)]
  | ["repr", "Account.Effect"] => return agree (showsP (F := SyncCore.Account.Effect) @SyncCore.Account.instReprEffect.repr (printedAccountEffect n)) [showsQ (F := SyncCore.Account.Effect) @SyncCore.Account.instReprEffect (printedAccountEffect n)]
  | ["argument", "Account.Effect"] => return showsAtP (F := SyncCore.Account.Effect) @SyncCore.Account.instReprEffect.repr 1024 (printedAccountEffect n)
  | ["match", "Account.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Account.Effect.readPollInputs Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "readPollInputs"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Account.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Account.Request.firstPage (n+1) (n+2))) rfl (PULift.up fun _ _ => "send"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Account.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Account.WritePlan.mk Nat (SyncCore.Account.PlanOrigin.batch : SyncCore.Account.PlanOrigin) (SyncCore.StateGuard.unguarded : SyncCore.StateGuard) #[(n+10)] #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (n+7)) (some (SyncCore.AccountState.mk (n+8) (n+9) (n+10) (n+11))))) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Account.Effect.replayPrebuilt Nat (SyncCore.Token.mk n) (n+8)) rfl (PULift.up fun _ _ => "replayPrebuilt"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Account.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.Account.Effect.waitBeforeReset Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "waitBeforeReset"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 6 (@SyncCore.Account.Effect.resetAccount Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "resetAccount"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 7 (@SyncCore.Account.Effect.firstLaunchCommit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (SyncCore.AccountState.mk (n+2) (n+3) (n+4) (n+5))) rfl (PULift.up fun _ _ _ => "firstLaunchCommit"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 8 (@SyncCore.Account.Effect.dispatch Nat (SyncCore.Token.mk n) #[(n+8)]) rfl (PULift.up fun _ _ => "dispatch"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 9 (@SyncCore.Account.Effect.endChain Nat (SyncCore.Token.mk n) #[(n+8)]) rfl (PULift.up fun _ _ => "endChain"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 10 (@SyncCore.Account.Effect.runCustom Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "runCustom"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 11 (@SyncCore.Account.Effect.probe Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "probe"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 12 (@SyncCore.Account.Effect.barrierPassed Nat #[n] #[(n+8)]) rfl (PULift.up fun _ _ => "barrierPassed"),
      dispatch (Args := SyncCore.Account.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Account.Effect.ctorIdx)
        (@SyncCore.Account.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 13 (@SyncCore.Account.Effect.status Nat (SyncCore.SyncStatus.catchingUp : SyncCore.SyncStatus)) rfl (PULift.up fun _ => "status")]
  | ["default", "Account.Effect"] => return showsQ (F := SyncCore.Account.Effect) @SyncCore.Account.instReprEffect [inhabitedP (F := SyncCore.Account.Effect) @SyncCore.Account.instInhabitedEffect, defaultP (F := SyncCore.Account.Effect) @SyncCore.Account.instInhabitedEffect.default]
  | ["eq", "Account.PolicyKind"] => return agree (table @SyncCore.Account.instDecidableEqPolicyKind (allAccountPolicyKind n) (allAccountPolicyKind m)) []
  | ["repr", "Account.PolicyKind"] => let xs := printedAccountPolicyKind n; return agree (shows @SyncCore.Account.instReprPolicyKind.repr xs) [showsAt (@SyncCore.Account.instReprPolicyKind).reprPrec 0 xs]
  | ["argument", "Account.PolicyKind"] => return showsAt @SyncCore.Account.instReprPolicyKind.repr 1024 (printedAccountPolicyKind n)
  | ["match", "Account.PolicyKind"] => return String.intercalate "," [dispatch (Args := SyncCore.Account.PolicyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Account.PolicyKind.ctorIdx)
        (@SyncCore.Account.PolicyKind.ctorElim (motive := fun _ => String)) 0 (SyncCore.Account.PolicyKind.mainApp : SyncCore.Account.PolicyKind) rfl (PULift.up "mainApp"),
      dispatch (Args := SyncCore.Account.PolicyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Account.PolicyKind.ctorIdx)
        (@SyncCore.Account.PolicyKind.ctorElim (motive := fun _ => String)) 1 (SyncCore.Account.PolicyKind.notificationExtension : SyncCore.Account.PolicyKind) rfl (PULift.up "notificationExtension")]
  | ["default", "Account.PolicyKind"] => return shows (@SyncCore.Account.instReprPolicyKind).reprPrec [(@SyncCore.Account.instInhabitedPolicyKind).default, @SyncCore.Account.instInhabitedPolicyKind.default]
  | ["eq", "Account.Policy"] => return agree (table @SyncCore.Account.instDecidableEqPolicy (allAccountPolicy n) (allAccountPolicy m)) [tableAgain @SyncCore.Account.instDecidableEqPolicy.decEq (allAccountPolicy n) (allAccountPolicy m)]
  | ["repr", "Account.Policy"] => let xs := printedAccountPolicy n; return agree (shows @SyncCore.Account.instReprPolicy.repr xs) [showsAt (@SyncCore.Account.instReprPolicy).reprPrec 0 xs]
  | ["argument", "Account.Policy"] => return showsAt @SyncCore.Account.instReprPolicy.repr 1024 (printedAccountPolicy n)
  | ["default", "Account.Policy"] => return shows (@SyncCore.Account.instReprPolicy).reprPrec [(@SyncCore.Account.instInhabitedPolicy).default, @SyncCore.Account.instInhabitedPolicy.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
