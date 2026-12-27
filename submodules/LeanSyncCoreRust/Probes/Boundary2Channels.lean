import SyncCore.Channels.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.Channels.instDecidableEqChannelState.decEq
  SyncCore.Channels.instReprChannelState.repr
  SyncCore.Channels.instInhabitedChannelState.default
  SyncCore.Channels.instDecidableEqRequest.decEq
  SyncCore.Channels.instReprRequest.repr
  SyncCore.Channels.instInhabitedRequest.default
  SyncCore.Channels.instDecidableEqAnswer.decEq
  SyncCore.Channels.instReprAnswer.repr
  SyncCore.Channels.instInhabitedAnswer.default
  SyncCore.Channels.instReprPlanOrigin.repr
  SyncCore.Channels.instInhabitedPlanOrigin.default
  SyncCore.Channels.instDecidableEqWritePlan.decEq
  SyncCore.Channels.instReprWritePlan.repr
  SyncCore.Channels.instInhabitedWritePlan.default
  SyncCore.Channels.instDecidableEqCommitResult.decEq
  SyncCore.Channels.instReprCommitResult.repr
  SyncCore.Channels.instInhabitedCommitResult.default
  SyncCore.Channels.instDecidableEqChannelGroup.decEq
  SyncCore.Channels.instReprChannelGroup.repr
  SyncCore.Channels.instInhabitedChannelGroup.default
  SyncCore.Channels.instDecidableEqInput.decEq
  SyncCore.Channels.instReprInput.repr
  SyncCore.Channels.instInhabitedInput.default
  SyncCore.Channels.instDecidableEqEffect.decEq
  SyncCore.Channels.instReprEffect.repr
  SyncCore.Channels.instInhabitedEffect.default
  SyncCore.Channels.instReprPolicyKind.repr
  SyncCore.Channels.instInhabitedPolicyKind.default
  SyncCore.Channels.instDecidableEqPolicy.decEq
  SyncCore.Channels.instReprPolicy.repr
  SyncCore.Channels.instInhabitedPolicy.default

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

private def allChannelsChannelState (n : Nat) : List (SyncCore.Channels.ChannelState) :=
  [(SyncCore.Channels.ChannelState.mk n (some (n+1))),
   (SyncCore.Channels.ChannelState.mk (n+1) (some (n+1))),
   (SyncCore.Channels.ChannelState.mk n none),
   (SyncCore.Channels.ChannelState.mk n (some (n+2)))]

private def printedChannelsChannelState (n : Nat) : List (SyncCore.Channels.ChannelState) :=
  [(SyncCore.Channels.ChannelState.mk n (some (n+1))),
   (SyncCore.Channels.ChannelState.mk n none)]

private def allChannelsRequest (n : Nat) : List (SyncCore.Channels.Request) :=
  [(SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk n) (n+1) (n+2)),
   (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+1) (n+2)),
   (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk n) (n+2) (n+2)),
   (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk n) (n+1) (n+3)),
   (SyncCore.Channels.Request.dialog (SyncCore.ChannelId.mk n)),
   (SyncCore.Channels.Request.dialog (SyncCore.ChannelId.mk (n+1)))]

private def printedChannelsRequest (n : Nat) : List (SyncCore.Channels.Request) :=
  [(SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk n) (n+1) (n+2)),
   (SyncCore.Channels.Request.dialog (SyncCore.ChannelId.mk n))]

private def allChannelsAnswer (n : Nat) : List (SyncCore.Channels.Answer Nat) :=
  [(@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat (n+1) true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n false (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true none #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+3)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+13)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat none (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some (n+1)) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) none (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+2)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) none #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+3)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat none (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some (n+1)) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) none #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+11)),
   (@SyncCore.Channels.Answer.unavailable Nat : SyncCore.Channels.Answer Nat),
   (@SyncCore.Channels.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.Channels.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Channels.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedChannelsAnswer (n : Nat) : List (SyncCore.Channels.Answer Nat) :=
  [(@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n false none #[] #[] (n+12)),
   (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat none none none #[] (n+11)),
   (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat none none #[] (n+10)),
   (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)),
   (@SyncCore.Channels.Answer.unavailable Nat : SyncCore.Channels.Answer Nat),
   (@SyncCore.Channels.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allChannelsPlanOrigin (_ : Nat) : List (SyncCore.Channels.PlanOrigin) :=
  [(SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin),
   (SyncCore.Channels.PlanOrigin.difference : SyncCore.Channels.PlanOrigin),
   (SyncCore.Channels.PlanOrigin.tooLong : SyncCore.Channels.PlanOrigin),
   (SyncCore.Channels.PlanOrigin.reset : SyncCore.Channels.PlanOrigin)]

private def printedChannelsPlanOrigin (_ : Nat) : List (SyncCore.Channels.PlanOrigin) :=
  [(SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin),
   (SyncCore.Channels.PlanOrigin.difference : SyncCore.Channels.PlanOrigin),
   (SyncCore.Channels.PlanOrigin.tooLong : SyncCore.Channels.PlanOrigin),
   (SyncCore.Channels.PlanOrigin.reset : SyncCore.Channels.PlanOrigin)]

private def allChannelsWritePlan (n : Nat) : List (SyncCore.Channels.WritePlan Nat) :=
  [(@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.difference : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+2)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) none #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+3) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10), (n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] none (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some none) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+8) (some (n+8))))]

private def printedChannelsWritePlan (n : Nat) : List (SyncCore.Channels.WritePlan Nat) :=
  [(@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) none #[] #[] #[] none (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8)))),
   (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+3)))) #[(n+10), (n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+4))) (n+5)) (n+5) (some (n+6)) (n+14)), (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+5)) (n+5) (some (n+6)) (n+14))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+5) (n+6))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+14))] (some (some (n+6))) (SyncCore.Channels.ChannelState.mk (n+7) (some (n+8))))]

private def allChannelsCommitResult (n : Nat) : List (SyncCore.Channels.CommitResult) :=
  [(SyncCore.Channels.CommitResult.applied : SyncCore.Channels.CommitResult),
   (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk n (some (n+1))))),
   (SyncCore.Channels.CommitResult.rejected none),
   (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+1)))))]

private def printedChannelsCommitResult (n : Nat) : List (SyncCore.Channels.CommitResult) :=
  [(SyncCore.Channels.CommitResult.applied : SyncCore.Channels.CommitResult),
   (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk n (some (n+1))))),
   (SyncCore.Channels.CommitResult.rejected none)]

private def allChannelsChannelGroup (n : Nat) : List (SyncCore.Channels.ChannelGroup Nat) :=
  [(@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) none true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) false #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true (some (n+3))),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true (some (n+3))),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) none true (some (n+3))),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+2)))) true (some (n+3))),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) false (some (n+3))),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true none),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true (some (n+4)))]

private def printedChannelsChannelGroup (n : Nat) : List (SyncCore.Channels.ChannelGroup Nat) :=
  [(@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) none false #[]),
   (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true (some (n+3))),
   (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) none false none)]

private def allChannelsInput (n : Nat) : List (SyncCore.Channels.Input Nat) :=
  [(@SyncCore.Channels.Input.pushed Nat (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]) (n+8)),
   (@SyncCore.Channels.Input.pushed Nat (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]) (n+8)),
   (@SyncCore.Channels.Input.pushed Nat (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true (some (n+3))) (n+8)),
   (@SyncCore.Channels.Input.pushed Nat (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]) (n+9)),
   (@SyncCore.Channels.Input.resetAsked Nat [(SyncCore.ChannelId.mk n)] true),
   (@SyncCore.Channels.Input.resetAsked Nat [] true),
   (@SyncCore.Channels.Input.resetAsked Nat [(SyncCore.ChannelId.mk (n+1))] true),
   (@SyncCore.Channels.Input.resetAsked Nat [(SyncCore.ChannelId.mk n), (SyncCore.ChannelId.mk n)] true),
   (@SyncCore.Channels.Input.resetAsked Nat [(SyncCore.ChannelId.mk n)] false),
   (@SyncCore.Channels.Input.sighted Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.sighted Nat (SyncCore.ChannelId.mk (n+1))),
   (@SyncCore.Channels.Input.watched Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.watched Nat (SyncCore.ChannelId.mk (n+1))),
   (@SyncCore.Channels.Input.unwatched Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.unwatched Nat (SyncCore.ChannelId.mk (n+1))),
   (@SyncCore.Channels.Input.opened Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.opened Nat (SyncCore.ChannelId.mk (n+1))),
   (@SyncCore.Channels.Input.storeChanged Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))),
   (@SyncCore.Channels.Input.storeChanged Nat (SyncCore.ChannelId.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))),
   (@SyncCore.Channels.Input.storeChanged Nat (SyncCore.ChannelId.mk n) none),
   (@SyncCore.Channels.Input.storeChanged Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+2))))),
   (@SyncCore.Channels.Input.stateRead Nat (SyncCore.Token.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))),
   (@SyncCore.Channels.Input.stateRead Nat (SyncCore.Token.mk (n+1)) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))),
   (@SyncCore.Channels.Input.stateRead Nat (SyncCore.Token.mk n) none),
   (@SyncCore.Channels.Input.stateRead Nat (SyncCore.Token.mk n) (some (SyncCore.Channels.ChannelState.mk (n+2) (some (n+2))))),
   (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3)) (@SyncCore.Channels.Answer.difference Nat (n+2) true (some (n+4)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (n+14))),
   (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk (n+1)) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3)) (@SyncCore.Channels.Answer.difference Nat (n+2) true (some (n+4)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (n+14))),
   (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+2)) (n+2) (n+3)) (@SyncCore.Channels.Answer.difference Nat (n+2) true (some (n+4)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (n+14))),
   (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.dialog (SyncCore.ChannelId.mk n)) (@SyncCore.Channels.Answer.difference Nat (n+2) true (some (n+4)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (n+14))),
   (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3)) (@SyncCore.Channels.Answer.difference Nat (n+3) true (some (n+4)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (n+14))),
   (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3)) (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11))),
   (@SyncCore.Channels.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))))),
   (@SyncCore.Channels.Input.committed Nat (SyncCore.Token.mk (n+1)) (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))))),
   (@SyncCore.Channels.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Channels.CommitResult.rejected none)),
   (@SyncCore.Channels.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Channels.CommitResult.applied : SyncCore.Channels.CommitResult)),
   (@SyncCore.Channels.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.Channels.Input.timerFired Nat (SyncCore.Token.mk (n+1)))]

private def printedChannelsInput (n : Nat) : List (SyncCore.Channels.Input Nat) :=
  [(@SyncCore.Channels.Input.pushed Nat (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]) (n+8)),
   (@SyncCore.Channels.Input.resetAsked Nat [(SyncCore.ChannelId.mk n)] true),
   (@SyncCore.Channels.Input.resetAsked Nat [] false),
   (@SyncCore.Channels.Input.resetAsked Nat [(SyncCore.ChannelId.mk n), (SyncCore.ChannelId.mk (n+1))] true),
   (@SyncCore.Channels.Input.sighted Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.watched Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.unwatched Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.opened Nat (SyncCore.ChannelId.mk n)),
   (@SyncCore.Channels.Input.storeChanged Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))),
   (@SyncCore.Channels.Input.storeChanged Nat (SyncCore.ChannelId.mk n) none),
   (@SyncCore.Channels.Input.stateRead Nat (SyncCore.Token.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))),
   (@SyncCore.Channels.Input.stateRead Nat (SyncCore.Token.mk n) none),
   (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3)) (@SyncCore.Channels.Answer.difference Nat (n+2) true (some (n+4)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (n+14))),
   (@SyncCore.Channels.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))))),
   (@SyncCore.Channels.Input.timerFired Nat (SyncCore.Token.mk n))]

private def allChannelsEffect (n : Nat) : List (SyncCore.Channels.Effect Nat) :=
  [(@SyncCore.Channels.Effect.readState Nat (SyncCore.Token.mk n) (SyncCore.ChannelId.mk (n+1))),
   (@SyncCore.Channels.Effect.readState Nat (SyncCore.Token.mk (n+1)) (SyncCore.ChannelId.mk (n+1))),
   (@SyncCore.Channels.Effect.readState Nat (SyncCore.Token.mk n) (SyncCore.ChannelId.mk (n+2))),
   (@SyncCore.Channels.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3))),
   (@SyncCore.Channels.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3))),
   (@SyncCore.Channels.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+2)) (n+2) (n+3))),
   (@SyncCore.Channels.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.dialog (SyncCore.ChannelId.mk n))),
   (@SyncCore.Channels.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+2)) (some (SyncCore.Channels.ChannelState.mk (n+3) (some (n+4)))) #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (some (n+7))) (SyncCore.Channels.ChannelState.mk (n+8) (some (n+9))))),
   (@SyncCore.Channels.Effect.commit Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+2)) (some (SyncCore.Channels.ChannelState.mk (n+3) (some (n+4)))) #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (some (n+7))) (SyncCore.Channels.ChannelState.mk (n+8) (some (n+9))))),
   (@SyncCore.Channels.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.difference : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+2)) (some (SyncCore.Channels.ChannelState.mk (n+3) (some (n+4)))) #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (some (n+7))) (SyncCore.Channels.ChannelState.mk (n+8) (some (n+9))))),
   (@SyncCore.Channels.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Channels.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Channels.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Channels.Effect.resetsSettled Nat : SyncCore.Channels.Effect Nat)]

private def printedChannelsEffect (n : Nat) : List (SyncCore.Channels.Effect Nat) :=
  [(@SyncCore.Channels.Effect.readState Nat (SyncCore.Token.mk n) (SyncCore.ChannelId.mk (n+1))),
   (@SyncCore.Channels.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3))),
   (@SyncCore.Channels.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+2)) (some (SyncCore.Channels.ChannelState.mk (n+3) (some (n+4)))) #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (some (n+7))) (SyncCore.Channels.ChannelState.mk (n+8) (some (n+9))))),
   (@SyncCore.Channels.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Channels.Effect.resetsSettled Nat : SyncCore.Channels.Effect Nat)]

private def allChannelsPolicyKind (_ : Nat) : List (SyncCore.Channels.PolicyKind) :=
  [(SyncCore.Channels.PolicyKind.mainApp : SyncCore.Channels.PolicyKind),
   (SyncCore.Channels.PolicyKind.notificationExtension : SyncCore.Channels.PolicyKind)]

private def printedChannelsPolicyKind (_ : Nat) : List (SyncCore.Channels.PolicyKind) :=
  [(SyncCore.Channels.PolicyKind.mainApp : SyncCore.Channels.PolicyKind),
   (SyncCore.Channels.PolicyKind.notificationExtension : SyncCore.Channels.PolicyKind)]

private def allChannelsPolicy (n : Nat) : List (SyncCore.Channels.Policy) :=
  [(SyncCore.Channels.Policy.mk n (SyncCore.Channels.PolicyKind.mainApp : SyncCore.Channels.PolicyKind)),
   (SyncCore.Channels.Policy.mk (n+1) (SyncCore.Channels.PolicyKind.mainApp : SyncCore.Channels.PolicyKind)),
   (SyncCore.Channels.Policy.mk n (SyncCore.Channels.PolicyKind.notificationExtension : SyncCore.Channels.PolicyKind))]

private def printedChannelsPolicy (n : Nat) : List (SyncCore.Channels.Policy) :=
  [(SyncCore.Channels.Policy.mk n (SyncCore.Channels.PolicyKind.mainApp : SyncCore.Channels.PolicyKind))]

@[noinline, nospecialize]
private def owners (request : Channels.Request → ChannelId) (group : {H : Type} → Channels.ChannelGroup H → ChannelId)
    (token : {H : Type} → Channels.Effect H → Option Token) (n : Nat) : String :=
  let requests := [Channels.Request.difference ⟨n⟩ (n+1) (n+2), .dialog ⟨n+3⟩].map fun r => (request r).id
  let groups : List (Channels.ChannelGroup Nat) := [.updates ⟨n+4⟩ none true #[], .tooLong ⟨n+5⟩ none false none]
  let plan : Channels.WritePlan Nat := ⟨.push, ⟨n⟩, none, #[], #[], #[], none, ⟨n, none⟩⟩
  let effects : List (Channels.Effect Nat) :=
    [.readState ⟨n+1⟩ ⟨n+9⟩, .send ⟨n+2⟩ (.dialog ⟨n⟩), .commit ⟨n+3⟩ plan, .startTimer ⟨n+4⟩ n, .resetsSettled]
  let tokens := effects.map fun e => ((token e).map fun t => toString t.n).getD "-"
  s!"{requests} {groups.map fun g => (group g).id} {" ".intercalate tokens}"

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "owners" => return owners Channels.Request.channel @Channels.ChannelGroup.channel @Channels.Effect.token? n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Channels.ChannelState"] => return agree (table @SyncCore.Channels.instDecidableEqChannelState (allChannelsChannelState n) (allChannelsChannelState m)) [tableAgain @SyncCore.Channels.instDecidableEqChannelState.decEq (allChannelsChannelState n) (allChannelsChannelState m)]
  | ["repr", "Channels.ChannelState"] => let xs := printedChannelsChannelState n; return agree (shows @SyncCore.Channels.instReprChannelState.repr xs) [showsAt (@SyncCore.Channels.instReprChannelState).reprPrec 0 xs]
  | ["argument", "Channels.ChannelState"] => return showsAt @SyncCore.Channels.instReprChannelState.repr 1024 (printedChannelsChannelState n)
  | ["default", "Channels.ChannelState"] => return shows (@SyncCore.Channels.instReprChannelState).reprPrec [(@SyncCore.Channels.instInhabitedChannelState).default, @SyncCore.Channels.instInhabitedChannelState.default]
  | ["eq", "Channels.Request"] => return agree (table @SyncCore.Channels.instDecidableEqRequest (allChannelsRequest n) (allChannelsRequest m)) [tableAgain @SyncCore.Channels.instDecidableEqRequest.decEq (allChannelsRequest n) (allChannelsRequest m)]
  | ["repr", "Channels.Request"] => let xs := printedChannelsRequest n; return agree (shows @SyncCore.Channels.instReprRequest.repr xs) [showsAt (@SyncCore.Channels.instReprRequest).reprPrec 0 xs]
  | ["argument", "Channels.Request"] => return showsAt @SyncCore.Channels.instReprRequest.repr 1024 (printedChannelsRequest n)
  | ["match", "Channels.Request"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.Request.ctorIdx)
        (@SyncCore.Channels.Request.ctorElim (motive := fun _ => String)) 0 (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk n) (n+1) (n+2)) rfl (PULift.up fun _ _ _ => "difference"),
      dispatch (Args := SyncCore.Channels.Request.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.Request.ctorIdx)
        (@SyncCore.Channels.Request.ctorElim (motive := fun _ => String)) 1 (SyncCore.Channels.Request.dialog (SyncCore.ChannelId.mk n)) rfl (PULift.up fun _ => "dialog")]
  | ["default", "Channels.Request"] => return shows (@SyncCore.Channels.instReprRequest).reprPrec [(@SyncCore.Channels.instInhabitedRequest).default, @SyncCore.Channels.instInhabitedRequest.default]
  | ["eq", "Channels.Answer"] => return agree (tableP (F := SyncCore.Channels.Answer) @SyncCore.Channels.instDecidableEqAnswer (allChannelsAnswer n) (allChannelsAnswer m)) [tablePAgain (F := SyncCore.Channels.Answer) @SyncCore.Channels.instDecidableEqAnswer.decEq (allChannelsAnswer n) (allChannelsAnswer m)]
  | ["repr", "Channels.Answer"] => return agree (showsP (F := SyncCore.Channels.Answer) @SyncCore.Channels.instReprAnswer.repr (printedChannelsAnswer n)) [showsQ (F := SyncCore.Channels.Answer) @SyncCore.Channels.instReprAnswer (printedChannelsAnswer n)]
  | ["argument", "Channels.Answer"] => return showsAtP (F := SyncCore.Channels.Answer) @SyncCore.Channels.instReprAnswer.repr 1024 (printedChannelsAnswer n)
  | ["match", "Channels.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Answer.ctorIdx)
        (@SyncCore.Channels.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Channels.Answer.difference Nat n true (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+4) (n+5))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+13))] (n+12)) rfl (PULift.up fun _ _ _ _ _ _ => "difference"),
      dispatch (Args := SyncCore.Channels.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Answer.ctorIdx)
        (@SyncCore.Channels.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Channels.Answer.tooLong Nat (some n) (some (n+1)) (some (n+2)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+3))) (n+4)) (n+4) (some (n+5)) (n+13))] (n+11)) rfl (PULift.up fun _ _ _ _ _ => "tooLong"),
      dispatch (Args := SyncCore.Channels.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Answer.ctorIdx)
        (@SyncCore.Channels.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Channels.Answer.dialog Nat (some n) (some (n+1)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+3)) (n+3) (some (n+4)) (n+12))] (n+10)) rfl (PULift.up fun _ _ _ _ => "dialog"),
      dispatch (Args := SyncCore.Channels.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Answer.ctorIdx)
        (@SyncCore.Channels.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Channels.Answer.unavailable Nat : SyncCore.Channels.Answer Nat) rfl (PULift.up "unavailable"),
      dispatch (Args := SyncCore.Channels.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Answer.ctorIdx)
        (@SyncCore.Channels.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Channels.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "Channels.Answer"] => return showsQ (F := SyncCore.Channels.Answer) @SyncCore.Channels.instReprAnswer [inhabitedP (F := SyncCore.Channels.Answer) @SyncCore.Channels.instInhabitedAnswer, defaultP (F := SyncCore.Channels.Answer) @SyncCore.Channels.instInhabitedAnswer.default]
  | ["eq", "Channels.PlanOrigin"] => return agree (table @SyncCore.Channels.instDecidableEqPlanOrigin (allChannelsPlanOrigin n) (allChannelsPlanOrigin m)) []
  | ["repr", "Channels.PlanOrigin"] => let xs := printedChannelsPlanOrigin n; return agree (shows @SyncCore.Channels.instReprPlanOrigin.repr xs) [showsAt (@SyncCore.Channels.instReprPlanOrigin).reprPrec 0 xs]
  | ["argument", "Channels.PlanOrigin"] => return showsAt @SyncCore.Channels.instReprPlanOrigin.repr 1024 (printedChannelsPlanOrigin n)
  | ["match", "Channels.PlanOrigin"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.PlanOrigin.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.PlanOrigin.ctorIdx)
        (@SyncCore.Channels.PlanOrigin.ctorElim (motive := fun _ => String)) 0 (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) rfl (PULift.up "push"),
      dispatch (Args := SyncCore.Channels.PlanOrigin.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.PlanOrigin.ctorIdx)
        (@SyncCore.Channels.PlanOrigin.ctorElim (motive := fun _ => String)) 1 (SyncCore.Channels.PlanOrigin.difference : SyncCore.Channels.PlanOrigin) rfl (PULift.up "difference"),
      dispatch (Args := SyncCore.Channels.PlanOrigin.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.PlanOrigin.ctorIdx)
        (@SyncCore.Channels.PlanOrigin.ctorElim (motive := fun _ => String)) 2 (SyncCore.Channels.PlanOrigin.tooLong : SyncCore.Channels.PlanOrigin) rfl (PULift.up "tooLong"),
      dispatch (Args := SyncCore.Channels.PlanOrigin.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.PlanOrigin.ctorIdx)
        (@SyncCore.Channels.PlanOrigin.ctorElim (motive := fun _ => String)) 3 (SyncCore.Channels.PlanOrigin.reset : SyncCore.Channels.PlanOrigin) rfl (PULift.up "reset")]
  | ["default", "Channels.PlanOrigin"] => return shows (@SyncCore.Channels.instReprPlanOrigin).reprPrec [(@SyncCore.Channels.instInhabitedPlanOrigin).default, @SyncCore.Channels.instInhabitedPlanOrigin.default]
  | ["eq", "Channels.WritePlan"] => return agree (tableP (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instDecidableEqWritePlan (allChannelsWritePlan n) (allChannelsWritePlan m)) [tablePAgain (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instDecidableEqWritePlan.decEq (allChannelsWritePlan n) (allChannelsWritePlan m)]
  | ["repr", "Channels.WritePlan"] => return agree (showsP (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instReprWritePlan.repr (printedChannelsWritePlan n)) [showsQ (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instReprWritePlan (printedChannelsWritePlan n)]
  | ["argument", "Channels.WritePlan"] => return showsAtP (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instReprWritePlan.repr 1024 (printedChannelsWritePlan n)
  | ["default", "Channels.WritePlan"] => return showsQ (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instReprWritePlan [inhabitedP (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instInhabitedWritePlan, defaultP (F := SyncCore.Channels.WritePlan) @SyncCore.Channels.instInhabitedWritePlan.default]
  | ["eq", "Channels.CommitResult"] => return agree (table @SyncCore.Channels.instDecidableEqCommitResult (allChannelsCommitResult n) (allChannelsCommitResult m)) [tableAgain @SyncCore.Channels.instDecidableEqCommitResult.decEq (allChannelsCommitResult n) (allChannelsCommitResult m)]
  | ["repr", "Channels.CommitResult"] => let xs := printedChannelsCommitResult n; return agree (shows @SyncCore.Channels.instReprCommitResult.repr xs) [showsAt (@SyncCore.Channels.instReprCommitResult).reprPrec 0 xs]
  | ["argument", "Channels.CommitResult"] => return showsAt @SyncCore.Channels.instReprCommitResult.repr 1024 (printedChannelsCommitResult n)
  | ["match", "Channels.CommitResult"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.CommitResult.ctorIdx)
        (@SyncCore.Channels.CommitResult.ctorElim (motive := fun _ => String)) 0 (SyncCore.Channels.CommitResult.applied : SyncCore.Channels.CommitResult) rfl (PULift.up "applied"),
      dispatch (Args := SyncCore.Channels.CommitResult.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.CommitResult.ctorIdx)
        (@SyncCore.Channels.CommitResult.ctorElim (motive := fun _ => String)) 1 (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk n (some (n+1))))) rfl (PULift.up fun _ => "rejected")]
  | ["default", "Channels.CommitResult"] => return shows (@SyncCore.Channels.instReprCommitResult).reprPrec [(@SyncCore.Channels.instInhabitedCommitResult).default, @SyncCore.Channels.instInhabitedCommitResult.default]
  | ["eq", "Channels.ChannelGroup"] => return agree (tableP (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instDecidableEqChannelGroup (allChannelsChannelGroup n) (allChannelsChannelGroup m)) [tablePAgain (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instDecidableEqChannelGroup.decEq (allChannelsChannelGroup n) (allChannelsChannelGroup m)]
  | ["repr", "Channels.ChannelGroup"] => return agree (showsP (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instReprChannelGroup.repr (printedChannelsChannelGroup n)) [showsQ (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instReprChannelGroup (printedChannelsChannelGroup n)]
  | ["argument", "Channels.ChannelGroup"] => return showsAtP (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instReprChannelGroup.repr 1024 (printedChannelsChannelGroup n)
  | ["match", "Channels.ChannelGroup"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.ChannelGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.ChannelGroup.ctorIdx)
        (@SyncCore.Channels.ChannelGroup.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]) rfl (PULift.up fun _ _ _ _ => "updates"),
      dispatch (Args := SyncCore.Channels.ChannelGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.ChannelGroup.ctorIdx)
        (@SyncCore.Channels.ChannelGroup.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Channels.ChannelGroup.tooLong Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true (some (n+3))) rfl (PULift.up fun _ _ _ _ => "tooLong")]
  | ["default", "Channels.ChannelGroup"] => return showsQ (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instReprChannelGroup [inhabitedP (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instInhabitedChannelGroup, defaultP (F := SyncCore.Channels.ChannelGroup) @SyncCore.Channels.instInhabitedChannelGroup.default]
  | ["eq", "Channels.Input"] => return agree (tableP (F := SyncCore.Channels.Input) @SyncCore.Channels.instDecidableEqInput (allChannelsInput n) (allChannelsInput m)) [tablePAgain (F := SyncCore.Channels.Input) @SyncCore.Channels.instDecidableEqInput.decEq (allChannelsInput n) (allChannelsInput m)]
  | ["repr", "Channels.Input"] => return agree (showsP (F := SyncCore.Channels.Input) @SyncCore.Channels.instReprInput.repr (printedChannelsInput n)) [showsQ (F := SyncCore.Channels.Input) @SyncCore.Channels.instReprInput (printedChannelsInput n)]
  | ["argument", "Channels.Input"] => return showsAtP (F := SyncCore.Channels.Input) @SyncCore.Channels.instReprInput.repr 1024 (printedChannelsInput n)
  | ["match", "Channels.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Channels.Input.pushed Nat (@SyncCore.Channels.ChannelGroup.updates Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))) true #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+3) (n+4))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+12))]) (n+8)) rfl (PULift.up fun _ _ => "pushed"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Channels.Input.resetAsked Nat [(SyncCore.ChannelId.mk n)] true) rfl (PULift.up fun _ _ => "resetAsked"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Channels.Input.sighted Nat (SyncCore.ChannelId.mk n)) rfl (PULift.up fun _ => "sighted"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Channels.Input.watched Nat (SyncCore.ChannelId.mk n)) rfl (PULift.up fun _ => "watched"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Channels.Input.unwatched Nat (SyncCore.ChannelId.mk n)) rfl (PULift.up fun _ => "unwatched"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.Channels.Input.opened Nat (SyncCore.ChannelId.mk n)) rfl (PULift.up fun _ => "opened"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 6 (@SyncCore.Channels.Input.storeChanged Nat (SyncCore.ChannelId.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))) rfl (PULift.up fun _ _ => "storeChanged"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 7 (@SyncCore.Channels.Input.stateRead Nat (SyncCore.Token.mk n) (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2))))) rfl (PULift.up fun _ _ => "stateRead"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 8 (@SyncCore.Channels.Input.answered Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3)) (@SyncCore.Channels.Answer.difference Nat (n+2) true (some (n+4)) #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (n+14))) rfl (PULift.up fun _ _ _ => "answered"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 9 (@SyncCore.Channels.Input.committed Nat (SyncCore.Token.mk n) (SyncCore.Channels.CommitResult.rejected (some (SyncCore.Channels.ChannelState.mk (n+1) (some (n+2)))))) rfl (PULift.up fun _ _ => "committed"),
      dispatch (Args := SyncCore.Channels.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Input.ctorIdx)
        (@SyncCore.Channels.Input.ctorElim (H := Nat) (motive := fun _ => String)) 10 (@SyncCore.Channels.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "Channels.Input"] => return showsQ (F := SyncCore.Channels.Input) @SyncCore.Channels.instReprInput [inhabitedP (F := SyncCore.Channels.Input) @SyncCore.Channels.instInhabitedInput, defaultP (F := SyncCore.Channels.Input) @SyncCore.Channels.instInhabitedInput.default]
  | ["eq", "Channels.Effect"] => return agree (tableP (F := SyncCore.Channels.Effect) @SyncCore.Channels.instDecidableEqEffect (allChannelsEffect n) (allChannelsEffect m)) [tablePAgain (F := SyncCore.Channels.Effect) @SyncCore.Channels.instDecidableEqEffect.decEq (allChannelsEffect n) (allChannelsEffect m)]
  | ["repr", "Channels.Effect"] => return agree (showsP (F := SyncCore.Channels.Effect) @SyncCore.Channels.instReprEffect.repr (printedChannelsEffect n)) [showsQ (F := SyncCore.Channels.Effect) @SyncCore.Channels.instReprEffect (printedChannelsEffect n)]
  | ["argument", "Channels.Effect"] => return showsAtP (F := SyncCore.Channels.Effect) @SyncCore.Channels.instReprEffect.repr 1024 (printedChannelsEffect n)
  | ["match", "Channels.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Effect.ctorIdx)
        (@SyncCore.Channels.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Channels.Effect.readState Nat (SyncCore.Token.mk n) (SyncCore.ChannelId.mk (n+1))) rfl (PULift.up fun _ _ => "readState"),
      dispatch (Args := SyncCore.Channels.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Effect.ctorIdx)
        (@SyncCore.Channels.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Channels.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Channels.Request.difference (SyncCore.ChannelId.mk (n+1)) (n+2) (n+3))) rfl (PULift.up fun _ _ => "send"),
      dispatch (Args := SyncCore.Channels.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Effect.ctorIdx)
        (@SyncCore.Channels.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Channels.Effect.commit Nat (SyncCore.Token.mk n) (@SyncCore.Channels.WritePlan.mk Nat (SyncCore.Channels.PlanOrigin.push : SyncCore.Channels.PlanOrigin) (SyncCore.ChannelId.mk (n+2)) (some (SyncCore.Channels.ChannelState.mk (n+3) (some (n+4)))) #[(n+11)] #[(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+5))) (n+6)) (n+6) (some (n+7)) (n+15))] #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+6) (n+7))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+15))] (some (some (n+7))) (SyncCore.Channels.ChannelState.mk (n+8) (some (n+9))))) rfl (PULift.up fun _ _ => "commit"),
      dispatch (Args := SyncCore.Channels.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Effect.ctorIdx)
        (@SyncCore.Channels.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Channels.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.Channels.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Channels.Effect.ctorIdx)
        (@SyncCore.Channels.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Channels.Effect.resetsSettled Nat : SyncCore.Channels.Effect Nat) rfl (PULift.up "resetsSettled")]
  | ["default", "Channels.Effect"] => return showsQ (F := SyncCore.Channels.Effect) @SyncCore.Channels.instReprEffect [inhabitedP (F := SyncCore.Channels.Effect) @SyncCore.Channels.instInhabitedEffect, defaultP (F := SyncCore.Channels.Effect) @SyncCore.Channels.instInhabitedEffect.default]
  | ["eq", "Channels.PolicyKind"] => return agree (table @SyncCore.Channels.instDecidableEqPolicyKind (allChannelsPolicyKind n) (allChannelsPolicyKind m)) []
  | ["repr", "Channels.PolicyKind"] => let xs := printedChannelsPolicyKind n; return agree (shows @SyncCore.Channels.instReprPolicyKind.repr xs) [showsAt (@SyncCore.Channels.instReprPolicyKind).reprPrec 0 xs]
  | ["argument", "Channels.PolicyKind"] => return showsAt @SyncCore.Channels.instReprPolicyKind.repr 1024 (printedChannelsPolicyKind n)
  | ["match", "Channels.PolicyKind"] => return String.intercalate "," [dispatch (Args := SyncCore.Channels.PolicyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.PolicyKind.ctorIdx)
        (@SyncCore.Channels.PolicyKind.ctorElim (motive := fun _ => String)) 0 (SyncCore.Channels.PolicyKind.mainApp : SyncCore.Channels.PolicyKind) rfl (PULift.up "mainApp"),
      dispatch (Args := SyncCore.Channels.PolicyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Channels.PolicyKind.ctorIdx)
        (@SyncCore.Channels.PolicyKind.ctorElim (motive := fun _ => String)) 1 (SyncCore.Channels.PolicyKind.notificationExtension : SyncCore.Channels.PolicyKind) rfl (PULift.up "notificationExtension")]
  | ["default", "Channels.PolicyKind"] => return shows (@SyncCore.Channels.instReprPolicyKind).reprPrec [(@SyncCore.Channels.instInhabitedPolicyKind).default, @SyncCore.Channels.instInhabitedPolicyKind.default]
  | ["eq", "Channels.Policy"] => return agree (table @SyncCore.Channels.instDecidableEqPolicy (allChannelsPolicy n) (allChannelsPolicy m)) [tableAgain @SyncCore.Channels.instDecidableEqPolicy.decEq (allChannelsPolicy n) (allChannelsPolicy m)]
  | ["repr", "Channels.Policy"] => let xs := printedChannelsPolicy n; return agree (shows @SyncCore.Channels.instReprPolicy.repr xs) [showsAt (@SyncCore.Channels.instReprPolicy).reprPrec 0 xs]
  | ["argument", "Channels.Policy"] => return showsAt @SyncCore.Channels.instReprPolicy.repr 1024 (printedChannelsPolicy n)
  | ["default", "Channels.Policy"] => return shows (@SyncCore.Channels.instReprPolicy).reprPrec [(@SyncCore.Channels.instInhabitedPolicy).default, @SyncCore.Channels.instInhabitedPolicy.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
