import SyncCore.Types

open SyncCore

attribute [local instance_reducible]
  SyncCore.instDecidableEqUserId.decEq
  SyncCore.instReprUserId.repr
  SyncCore.instInhabitedUserId.default
  SyncCore.instDecidableEqChatId.decEq
  SyncCore.instReprChatId.repr
  SyncCore.instInhabitedChatId.default
  SyncCore.instDecidableEqChannelId.decEq
  SyncCore.instReprChannelId.repr
  SyncCore.instInhabitedChannelId.default
  SyncCore.instDecidableEqPeerId.decEq
  SyncCore.instReprPeerId.repr
  SyncCore.instInhabitedPeerId.default
  SyncCore.instDecidableEqMessageId.decEq
  SyncCore.instReprMessageId.repr
  SyncCore.instInhabitedMessageId.default
  SyncCore.instDecidableEqAccountState.decEq
  SyncCore.instReprAccountState.repr
  SyncCore.instInhabitedAccountState.default
  SyncCore.instDecidableEqToken.decEq
  SyncCore.instReprToken.repr
  SyncCore.instInhabitedToken.default
  SyncCore.instReprSyncStatus.repr
  SyncCore.instInhabitedSyncStatus.default
  SyncCore.instDecidableEqStateGuard.decEq
  SyncCore.instReprStateGuard.repr
  SyncCore.instInhabitedStateGuard.default
  SyncCore.instDecidableEqRequestError.decEq
  SyncCore.instReprRequestError.repr
  SyncCore.instInhabitedRequestError.default
  SyncCore.instDecidableEqMessageRecord.decEq
  SyncCore.instReprMessageRecord.repr
  SyncCore.instInhabitedMessageRecord.default
  SyncCore.instDecidableEqUpdateKind.decEq
  SyncCore.instReprUpdateKind.repr
  SyncCore.instInhabitedUpdateKind.default
  SyncCore.instDecidableEqUpdateRecord.decEq
  SyncCore.instReprUpdateRecord.repr
  SyncCore.instInhabitedUpdateRecord.default
  SyncCore.instDecidableEqUpdateGroup.decEq
  SyncCore.instReprUpdateGroup.repr
  SyncCore.instInhabitedUpdateGroup.default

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

private def allUserId (n : Nat) : List (SyncCore.UserId) :=
  [(SyncCore.UserId.mk n),
   (SyncCore.UserId.mk (n+1))]

private def printedUserId (n : Nat) : List (SyncCore.UserId) :=
  [(SyncCore.UserId.mk n)]

private def allChatId (n : Nat) : List (SyncCore.ChatId) :=
  [(SyncCore.ChatId.mk n),
   (SyncCore.ChatId.mk (n+1))]

private def printedChatId (n : Nat) : List (SyncCore.ChatId) :=
  [(SyncCore.ChatId.mk n)]

private def allChannelId (n : Nat) : List (SyncCore.ChannelId) :=
  [(SyncCore.ChannelId.mk n),
   (SyncCore.ChannelId.mk (n+1))]

private def printedChannelId (n : Nat) : List (SyncCore.ChannelId) :=
  [(SyncCore.ChannelId.mk n)]

private def allPeerId (n : Nat) : List (SyncCore.PeerId) :=
  [(SyncCore.PeerId.user (SyncCore.UserId.mk n)),
   (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))),
   (SyncCore.PeerId.chat (SyncCore.ChatId.mk n)),
   (SyncCore.PeerId.chat (SyncCore.ChatId.mk (n+1))),
   (SyncCore.PeerId.channel (SyncCore.ChannelId.mk n)),
   (SyncCore.PeerId.channel (SyncCore.ChannelId.mk (n+1)))]

private def printedPeerId (n : Nat) : List (SyncCore.PeerId) :=
  [(SyncCore.PeerId.user (SyncCore.UserId.mk n)),
   (SyncCore.PeerId.chat (SyncCore.ChatId.mk n)),
   (SyncCore.PeerId.channel (SyncCore.ChannelId.mk n))]

private def allMessageId (n : Nat) : List (SyncCore.MessageId) :=
  [(SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)),
   (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)),
   (SyncCore.MessageId.mk (SyncCore.PeerId.chat (SyncCore.ChatId.mk n)) (n+1)),
   (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+2))]

private def printedMessageId (n : Nat) : List (SyncCore.MessageId) :=
  [(SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1))]

private def allAccountState (n : Nat) : List (SyncCore.AccountState) :=
  [(SyncCore.AccountState.mk n (n+1) (n+2) (n+3)),
   (SyncCore.AccountState.mk (n+1) (n+1) (n+2) (n+3)),
   (SyncCore.AccountState.mk n (n+2) (n+2) (n+3)),
   (SyncCore.AccountState.mk n (n+1) (n+3) (n+3)),
   (SyncCore.AccountState.mk n (n+1) (n+2) (n+4))]

private def printedAccountState (n : Nat) : List (SyncCore.AccountState) :=
  [(SyncCore.AccountState.mk n (n+1) (n+2) (n+3))]

private def allToken (n : Nat) : List (SyncCore.Token) :=
  [(SyncCore.Token.mk n),
   (SyncCore.Token.mk (n+1))]

private def printedToken (n : Nat) : List (SyncCore.Token) :=
  [(SyncCore.Token.mk n)]

private def allSyncStatus (_ : Nat) : List (SyncCore.SyncStatus) :=
  [(SyncCore.SyncStatus.catchingUp : SyncCore.SyncStatus),
   (SyncCore.SyncStatus.idle : SyncCore.SyncStatus)]

private def printedSyncStatus (_ : Nat) : List (SyncCore.SyncStatus) :=
  [(SyncCore.SyncStatus.catchingUp : SyncCore.SyncStatus),
   (SyncCore.SyncStatus.idle : SyncCore.SyncStatus)]

private def allStateGuard (n : Nat) : List (SyncCore.StateGuard) :=
  [(SyncCore.StateGuard.unguarded : SyncCore.StateGuard),
   (SyncCore.StateGuard.noState : SyncCore.StateGuard),
   (SyncCore.StateGuard.state (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))),
   (SyncCore.StateGuard.state (SyncCore.AccountState.mk (n+1) (n+1) (n+2) (n+3)))]

private def printedStateGuard (n : Nat) : List (SyncCore.StateGuard) :=
  [(SyncCore.StateGuard.unguarded : SyncCore.StateGuard),
   (SyncCore.StateGuard.noState : SyncCore.StateGuard),
   (SyncCore.StateGuard.state (SyncCore.AccountState.mk n (n+1) (n+2) (n+3)))]

private def allRequestError (n : Nat) : List (SyncCore.RequestError) :=
  [(SyncCore.RequestError.transient : SyncCore.RequestError),
   (SyncCore.RequestError.floodWait n),
   (SyncCore.RequestError.floodWait (n+1)),
   (SyncCore.RequestError.definite n "s"),
   (SyncCore.RequestError.definite (n+1) "s"),
   (SyncCore.RequestError.definite n "t")]

private def printedRequestError (n : Nat) : List (SyncCore.RequestError) :=
  [(SyncCore.RequestError.transient : SyncCore.RequestError),
   (SyncCore.RequestError.floodWait n),
   (SyncCore.RequestError.definite n "s")]

private def allMessageRecord (n : Nat) : List (SyncCore.MessageRecord Nat) :=
  [(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10)),
   (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)) (n+1) (some (n+2)) (n+10)),
   (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+2) (some (n+2)) (n+10)),
   (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) none (n+10)),
   (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+3)) (n+10)),
   (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+11))]

private def printedMessageRecord (n : Nat) : List (SyncCore.MessageRecord Nat) :=
  [(@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10)),
   (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) none (n+10))]

private def allUpdateKind (n : Nat) : List (SyncCore.UpdateKind Nat) :=
  [(@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))),
   (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)) (n+1) (some (n+2)) (n+10))),
   (@SyncCore.UpdateKind.edit Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))),
   (@SyncCore.UpdateKind.edit Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+1)) (n+1) (some (n+2)) (n+10))),
   (@SyncCore.UpdateKind.delete Nat #[n]),
   (@SyncCore.UpdateKind.delete Nat #[]),
   (@SyncCore.UpdateKind.delete Nat #[(n+1)]),
   (@SyncCore.UpdateKind.delete Nat #[n, n]),
   (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat),
   (@SyncCore.UpdateKind.other Nat : SyncCore.UpdateKind Nat)]

private def printedUpdateKind (n : Nat) : List (SyncCore.UpdateKind Nat) :=
  [(@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))),
   (@SyncCore.UpdateKind.edit Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))),
   (@SyncCore.UpdateKind.delete Nat #[n]),
   (@SyncCore.UpdateKind.delete Nat #[]),
   (@SyncCore.UpdateKind.delete Nat #[n, (n+1)]),
   (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat),
   (@SyncCore.UpdateKind.other Nat : SyncCore.UpdateKind Nat)]

private def allUpdateRecord (n : Nat) : List (SyncCore.UpdateRecord Nat) :=
  [(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+2)) (n+2) (some (n+3)) (n+11))) (n+9)),
   (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+2)) (n+2) (some (n+3)) (n+11))) (n+9)),
   (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk (n+1) (n+1))) (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+2)) (n+2) (some (n+3)) (n+11))) (n+9)),
   (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+2))) (n+2)) (n+2) (some (n+3)) (n+11))) (n+9)),
   (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.edit Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))) (n+9)),
   (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+2)) (n+2) (some (n+3)) (n+11))) (n+10))]

private def printedUpdateRecord (n : Nat) : List (SyncCore.UpdateRecord Nat) :=
  [(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+2)) (n+2) (some (n+3)) (n+11))) (n+9)),
   (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk (n+1))) (n+2)) (n+2) (some (n+3)) (n+11))) (n+9))]

private def allUpdateGroup (n : Nat) : List (SyncCore.UpdateGroup Nat) :=
  [(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withPts Nat #[] (n+8)),
   (@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+9)),
   (@SyncCore.UpdateGroup.withQts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withQts Nat #[] (n+8)),
   (@SyncCore.UpdateGroup.withQts Nat #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withQts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withQts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+9)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+2) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+3) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+11)),
   (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+1) (n+9)),
   (@SyncCore.UpdateGroup.withDate Nat #[] (n+1) (n+9)),
   (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+1) (n+9)),
   (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+1) (n+9)),
   (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+2) (n+9)),
   (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+1) (n+10)),
   (@SyncCore.UpdateGroup.reset Nat : SyncCore.UpdateGroup Nat),
   (@SyncCore.UpdateGroup.coveredReset Nat : SyncCore.UpdateGroup Nat),
   (@SyncCore.UpdateGroup.updatePts Nat (SyncCore.Span.mk n (n+1)) (n+8)),
   (@SyncCore.UpdateGroup.updatePts Nat (SyncCore.Span.mk (n+1) (n+1)) (n+8)),
   (@SyncCore.UpdateGroup.updatePts Nat (SyncCore.Span.mk n (n+1)) (n+9))]

private def printedUpdateGroup (n : Nat) : List (SyncCore.UpdateGroup Nat) :=
  [(@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withPts Nat #[] (n+8)),
   (@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withQts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withQts Nat #[] (n+8)),
   (@SyncCore.UpdateGroup.withQts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)),
   (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+1) (n+9)),
   (@SyncCore.UpdateGroup.withDate Nat #[] (n+1) (n+9)),
   (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9)), (@SyncCore.UpdateRecord.mk Nat none (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+1) (n+9)),
   (@SyncCore.UpdateGroup.reset Nat : SyncCore.UpdateGroup Nat),
   (@SyncCore.UpdateGroup.coveredReset Nat : SyncCore.UpdateGroup Nat),
   (@SyncCore.UpdateGroup.updatePts Nat (SyncCore.Span.mk n (n+1)) (n+8))]

@[noinline, nospecialize]
private def webPages (test : {H : Type} → UpdateKind H → Bool) (n : Nat) : String :=
  let m : MessageRecord Nat := ⟨⟨.user ⟨n⟩, n⟩, n, none, n⟩
  let kinds : List (UpdateKind Nat) := [.newMessage m, .edit m, .delete #[n], .webPage, .other]
  s!"{kinds.map fun k => test k}"

@[noinline, nospecialize]
private def resets (test : {H : Type} → UpdateGroup H → Bool) (n : Nat) : String :=
  let span : Span := ⟨n, 1⟩
  let groups : List (UpdateGroup Nat) :=
    [.withPts #[] n, .withQts #[] n, .withSeq #[] span n n, .withDate #[] n n, .reset, .coveredReset, .updatePts span n]
  s!"{groups.map fun g => test g}"

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  match name with
  | "webPages" => return webPages @UpdateKind.isWebPage n
  | "resets" => return resets @UpdateGroup.isReset n
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "UserId"] => return agree (table @SyncCore.instDecidableEqUserId (allUserId n) (allUserId m)) [tableAgain @SyncCore.instDecidableEqUserId.decEq (allUserId n) (allUserId m)]
  | ["repr", "UserId"] => let xs := printedUserId n; return agree (shows @SyncCore.instReprUserId.repr xs) [showsAt (@SyncCore.instReprUserId).reprPrec 0 xs]
  | ["argument", "UserId"] => return showsAt @SyncCore.instReprUserId.repr 1024 (printedUserId n)
  | ["default", "UserId"] => return shows (@SyncCore.instReprUserId).reprPrec [(@SyncCore.instInhabitedUserId).default, @SyncCore.instInhabitedUserId.default]
  | ["eq", "ChatId"] => return agree (table @SyncCore.instDecidableEqChatId (allChatId n) (allChatId m)) [tableAgain @SyncCore.instDecidableEqChatId.decEq (allChatId n) (allChatId m)]
  | ["repr", "ChatId"] => let xs := printedChatId n; return agree (shows @SyncCore.instReprChatId.repr xs) [showsAt (@SyncCore.instReprChatId).reprPrec 0 xs]
  | ["argument", "ChatId"] => return showsAt @SyncCore.instReprChatId.repr 1024 (printedChatId n)
  | ["default", "ChatId"] => return shows (@SyncCore.instReprChatId).reprPrec [(@SyncCore.instInhabitedChatId).default, @SyncCore.instInhabitedChatId.default]
  | ["eq", "ChannelId"] => return agree (table @SyncCore.instDecidableEqChannelId (allChannelId n) (allChannelId m)) [tableAgain @SyncCore.instDecidableEqChannelId.decEq (allChannelId n) (allChannelId m)]
  | ["repr", "ChannelId"] => let xs := printedChannelId n; return agree (shows @SyncCore.instReprChannelId.repr xs) [showsAt (@SyncCore.instReprChannelId).reprPrec 0 xs]
  | ["argument", "ChannelId"] => return showsAt @SyncCore.instReprChannelId.repr 1024 (printedChannelId n)
  | ["default", "ChannelId"] => return shows (@SyncCore.instReprChannelId).reprPrec [(@SyncCore.instInhabitedChannelId).default, @SyncCore.instInhabitedChannelId.default]
  | ["eq", "PeerId"] => return agree (table @SyncCore.instDecidableEqPeerId (allPeerId n) (allPeerId m)) [tableAgain @SyncCore.instDecidableEqPeerId.decEq (allPeerId n) (allPeerId m)]
  | ["repr", "PeerId"] => let xs := printedPeerId n; return agree (shows @SyncCore.instReprPeerId.repr xs) [showsAt (@SyncCore.instReprPeerId).reprPrec 0 xs]
  | ["argument", "PeerId"] => return showsAt @SyncCore.instReprPeerId.repr 1024 (printedPeerId n)
  | ["match", "PeerId"] => return String.intercalate "," [dispatch (Args := SyncCore.PeerId.ctorElimType (motive := fun _ => String)) (tag := SyncCore.PeerId.ctorIdx)
        (@SyncCore.PeerId.ctorElim (motive := fun _ => String)) 0 (SyncCore.PeerId.user (SyncCore.UserId.mk n)) rfl (PULift.up fun _ => "user"),
      dispatch (Args := SyncCore.PeerId.ctorElimType (motive := fun _ => String)) (tag := SyncCore.PeerId.ctorIdx)
        (@SyncCore.PeerId.ctorElim (motive := fun _ => String)) 1 (SyncCore.PeerId.chat (SyncCore.ChatId.mk n)) rfl (PULift.up fun _ => "chat"),
      dispatch (Args := SyncCore.PeerId.ctorElimType (motive := fun _ => String)) (tag := SyncCore.PeerId.ctorIdx)
        (@SyncCore.PeerId.ctorElim (motive := fun _ => String)) 2 (SyncCore.PeerId.channel (SyncCore.ChannelId.mk n)) rfl (PULift.up fun _ => "channel")]
  | ["default", "PeerId"] => return shows (@SyncCore.instReprPeerId).reprPrec [(@SyncCore.instInhabitedPeerId).default, @SyncCore.instInhabitedPeerId.default]
  | ["eq", "MessageId"] => return agree (table @SyncCore.instDecidableEqMessageId (allMessageId n) (allMessageId m)) [tableAgain @SyncCore.instDecidableEqMessageId.decEq (allMessageId n) (allMessageId m)]
  | ["repr", "MessageId"] => let xs := printedMessageId n; return agree (shows @SyncCore.instReprMessageId.repr xs) [showsAt (@SyncCore.instReprMessageId).reprPrec 0 xs]
  | ["argument", "MessageId"] => return showsAt @SyncCore.instReprMessageId.repr 1024 (printedMessageId n)
  | ["default", "MessageId"] => return shows (@SyncCore.instReprMessageId).reprPrec [(@SyncCore.instInhabitedMessageId).default, @SyncCore.instInhabitedMessageId.default]
  | ["eq", "AccountState"] => return agree (table @SyncCore.instDecidableEqAccountState (allAccountState n) (allAccountState m)) [tableAgain @SyncCore.instDecidableEqAccountState.decEq (allAccountState n) (allAccountState m)]
  | ["repr", "AccountState"] => let xs := printedAccountState n; return agree (shows @SyncCore.instReprAccountState.repr xs) [showsAt (@SyncCore.instReprAccountState).reprPrec 0 xs]
  | ["argument", "AccountState"] => return showsAt @SyncCore.instReprAccountState.repr 1024 (printedAccountState n)
  | ["default", "AccountState"] => return shows (@SyncCore.instReprAccountState).reprPrec [(@SyncCore.instInhabitedAccountState).default, @SyncCore.instInhabitedAccountState.default]
  | ["eq", "Token"] => return agree (table @SyncCore.instDecidableEqToken (allToken n) (allToken m)) [tableAgain @SyncCore.instDecidableEqToken.decEq (allToken n) (allToken m)]
  | ["repr", "Token"] => let xs := printedToken n; return agree (shows @SyncCore.instReprToken.repr xs) [showsAt (@SyncCore.instReprToken).reprPrec 0 xs]
  | ["argument", "Token"] => return showsAt @SyncCore.instReprToken.repr 1024 (printedToken n)
  | ["default", "Token"] => return shows (@SyncCore.instReprToken).reprPrec [(@SyncCore.instInhabitedToken).default, @SyncCore.instInhabitedToken.default]
  | ["eq", "SyncStatus"] => return agree (table @SyncCore.instDecidableEqSyncStatus (allSyncStatus n) (allSyncStatus m)) []
  | ["repr", "SyncStatus"] => let xs := printedSyncStatus n; return agree (shows @SyncCore.instReprSyncStatus.repr xs) [showsAt (@SyncCore.instReprSyncStatus).reprPrec 0 xs]
  | ["argument", "SyncStatus"] => return showsAt @SyncCore.instReprSyncStatus.repr 1024 (printedSyncStatus n)
  | ["match", "SyncStatus"] => return String.intercalate "," [dispatch (Args := SyncCore.SyncStatus.ctorElimType (motive := fun _ => String)) (tag := SyncCore.SyncStatus.ctorIdx)
        (@SyncCore.SyncStatus.ctorElim (motive := fun _ => String)) 0 (SyncCore.SyncStatus.catchingUp : SyncCore.SyncStatus) rfl (PULift.up "catchingUp"),
      dispatch (Args := SyncCore.SyncStatus.ctorElimType (motive := fun _ => String)) (tag := SyncCore.SyncStatus.ctorIdx)
        (@SyncCore.SyncStatus.ctorElim (motive := fun _ => String)) 1 (SyncCore.SyncStatus.idle : SyncCore.SyncStatus) rfl (PULift.up "idle")]
  | ["default", "SyncStatus"] => return shows (@SyncCore.instReprSyncStatus).reprPrec [(@SyncCore.instInhabitedSyncStatus).default, @SyncCore.instInhabitedSyncStatus.default]
  | ["eq", "StateGuard"] => return agree (table @SyncCore.instDecidableEqStateGuard (allStateGuard n) (allStateGuard m)) [tableAgain @SyncCore.instDecidableEqStateGuard.decEq (allStateGuard n) (allStateGuard m)]
  | ["repr", "StateGuard"] => let xs := printedStateGuard n; return agree (shows @SyncCore.instReprStateGuard.repr xs) [showsAt (@SyncCore.instReprStateGuard).reprPrec 0 xs]
  | ["argument", "StateGuard"] => return showsAt @SyncCore.instReprStateGuard.repr 1024 (printedStateGuard n)
  | ["match", "StateGuard"] => return String.intercalate "," [dispatch (Args := SyncCore.StateGuard.ctorElimType (motive := fun _ => String)) (tag := SyncCore.StateGuard.ctorIdx)
        (@SyncCore.StateGuard.ctorElim (motive := fun _ => String)) 0 (SyncCore.StateGuard.unguarded : SyncCore.StateGuard) rfl (PULift.up "unguarded"),
      dispatch (Args := SyncCore.StateGuard.ctorElimType (motive := fun _ => String)) (tag := SyncCore.StateGuard.ctorIdx)
        (@SyncCore.StateGuard.ctorElim (motive := fun _ => String)) 1 (SyncCore.StateGuard.noState : SyncCore.StateGuard) rfl (PULift.up "noState"),
      dispatch (Args := SyncCore.StateGuard.ctorElimType (motive := fun _ => String)) (tag := SyncCore.StateGuard.ctorIdx)
        (@SyncCore.StateGuard.ctorElim (motive := fun _ => String)) 2 (SyncCore.StateGuard.state (SyncCore.AccountState.mk n (n+1) (n+2) (n+3))) rfl (PULift.up fun _ => "state")]
  | ["default", "StateGuard"] => return shows (@SyncCore.instReprStateGuard).reprPrec [(@SyncCore.instInhabitedStateGuard).default, @SyncCore.instInhabitedStateGuard.default]
  | ["eq", "RequestError"] => return agree (table @SyncCore.instDecidableEqRequestError (allRequestError n) (allRequestError m)) [tableAgain @SyncCore.instDecidableEqRequestError.decEq (allRequestError n) (allRequestError m)]
  | ["repr", "RequestError"] => let xs := printedRequestError n; return agree (shows @SyncCore.instReprRequestError.repr xs) [showsAt (@SyncCore.instReprRequestError).reprPrec 0 xs]
  | ["argument", "RequestError"] => return showsAt @SyncCore.instReprRequestError.repr 1024 (printedRequestError n)
  | ["match", "RequestError"] => return String.intercalate "," [dispatch (Args := SyncCore.RequestError.ctorElimType (motive := fun _ => String)) (tag := SyncCore.RequestError.ctorIdx)
        (@SyncCore.RequestError.ctorElim (motive := fun _ => String)) 0 (SyncCore.RequestError.transient : SyncCore.RequestError) rfl (PULift.up "transient"),
      dispatch (Args := SyncCore.RequestError.ctorElimType (motive := fun _ => String)) (tag := SyncCore.RequestError.ctorIdx)
        (@SyncCore.RequestError.ctorElim (motive := fun _ => String)) 1 (SyncCore.RequestError.floodWait n) rfl (PULift.up fun _ => "floodWait"),
      dispatch (Args := SyncCore.RequestError.ctorElimType (motive := fun _ => String)) (tag := SyncCore.RequestError.ctorIdx)
        (@SyncCore.RequestError.ctorElim (motive := fun _ => String)) 2 (SyncCore.RequestError.definite n "s") rfl (PULift.up fun _ _ => "definite")]
  | ["default", "RequestError"] => return shows (@SyncCore.instReprRequestError).reprPrec [(@SyncCore.instInhabitedRequestError).default, @SyncCore.instInhabitedRequestError.default]
  | ["eq", "MessageRecord"] => return agree (tableP (F := SyncCore.MessageRecord) @SyncCore.instDecidableEqMessageRecord (allMessageRecord n) (allMessageRecord m)) [tablePAgain (F := SyncCore.MessageRecord) @SyncCore.instDecidableEqMessageRecord.decEq (allMessageRecord n) (allMessageRecord m)]
  | ["repr", "MessageRecord"] => return agree (showsP (F := SyncCore.MessageRecord) @SyncCore.instReprMessageRecord.repr (printedMessageRecord n)) [showsQ (F := SyncCore.MessageRecord) @SyncCore.instReprMessageRecord (printedMessageRecord n)]
  | ["argument", "MessageRecord"] => return showsAtP (F := SyncCore.MessageRecord) @SyncCore.instReprMessageRecord.repr 1024 (printedMessageRecord n)
  | ["default", "MessageRecord"] => return showsQ (F := SyncCore.MessageRecord) @SyncCore.instReprMessageRecord [inhabitedH (F := SyncCore.MessageRecord) @SyncCore.instInhabitedMessageRecord, defaultH (F := SyncCore.MessageRecord) @SyncCore.instInhabitedMessageRecord.default]
  | ["eq", "UpdateKind"] => return agree (tableP (F := SyncCore.UpdateKind) @SyncCore.instDecidableEqUpdateKind (allUpdateKind n) (allUpdateKind m)) [tablePAgain (F := SyncCore.UpdateKind) @SyncCore.instDecidableEqUpdateKind.decEq (allUpdateKind n) (allUpdateKind m)]
  | ["repr", "UpdateKind"] => return agree (showsP (F := SyncCore.UpdateKind) @SyncCore.instReprUpdateKind.repr (printedUpdateKind n)) [showsQ (F := SyncCore.UpdateKind) @SyncCore.instReprUpdateKind (printedUpdateKind n)]
  | ["argument", "UpdateKind"] => return showsAtP (F := SyncCore.UpdateKind) @SyncCore.instReprUpdateKind.repr 1024 (printedUpdateKind n)
  | ["match", "UpdateKind"] => return String.intercalate "," [dispatch (Args := SyncCore.UpdateKind.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateKind.ctorIdx)
        (@SyncCore.UpdateKind.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.UpdateKind.newMessage Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))) rfl (PULift.up fun _ => "newMessage"),
      dispatch (Args := SyncCore.UpdateKind.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateKind.ctorIdx)
        (@SyncCore.UpdateKind.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.UpdateKind.edit Nat (@SyncCore.MessageRecord.mk Nat (SyncCore.MessageId.mk (SyncCore.PeerId.user (SyncCore.UserId.mk n)) (n+1)) (n+1) (some (n+2)) (n+10))) rfl (PULift.up fun _ => "edit"),
      dispatch (Args := SyncCore.UpdateKind.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateKind.ctorIdx)
        (@SyncCore.UpdateKind.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.UpdateKind.delete Nat #[n]) rfl (PULift.up fun _ => "delete"),
      dispatch (Args := SyncCore.UpdateKind.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateKind.ctorIdx)
        (@SyncCore.UpdateKind.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) rfl (PULift.up "webPage"),
      dispatch (Args := SyncCore.UpdateKind.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateKind.ctorIdx)
        (@SyncCore.UpdateKind.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.UpdateKind.other Nat : SyncCore.UpdateKind Nat) rfl (PULift.up "other")]
  | ["default", "UpdateKind"] => return showsQ (F := SyncCore.UpdateKind) @SyncCore.instReprUpdateKind [inhabitedP (F := SyncCore.UpdateKind) @SyncCore.instInhabitedUpdateKind, defaultP (F := SyncCore.UpdateKind) @SyncCore.instInhabitedUpdateKind.default]
  | ["eq", "UpdateRecord"] => return agree (tableP (F := SyncCore.UpdateRecord) @SyncCore.instDecidableEqUpdateRecord (allUpdateRecord n) (allUpdateRecord m)) [tablePAgain (F := SyncCore.UpdateRecord) @SyncCore.instDecidableEqUpdateRecord.decEq (allUpdateRecord n) (allUpdateRecord m)]
  | ["repr", "UpdateRecord"] => return agree (showsP (F := SyncCore.UpdateRecord) @SyncCore.instReprUpdateRecord.repr (printedUpdateRecord n)) [showsQ (F := SyncCore.UpdateRecord) @SyncCore.instReprUpdateRecord (printedUpdateRecord n)]
  | ["argument", "UpdateRecord"] => return showsAtP (F := SyncCore.UpdateRecord) @SyncCore.instReprUpdateRecord.repr 1024 (printedUpdateRecord n)
  | ["default", "UpdateRecord"] => return showsQ (F := SyncCore.UpdateRecord) @SyncCore.instReprUpdateRecord [inhabitedH (F := SyncCore.UpdateRecord) @SyncCore.instInhabitedUpdateRecord, defaultH (F := SyncCore.UpdateRecord) @SyncCore.instInhabitedUpdateRecord.default]
  | ["eq", "UpdateGroup"] => return agree (tableP (F := SyncCore.UpdateGroup) @SyncCore.instDecidableEqUpdateGroup (allUpdateGroup n) (allUpdateGroup m)) [tablePAgain (F := SyncCore.UpdateGroup) @SyncCore.instDecidableEqUpdateGroup.decEq (allUpdateGroup n) (allUpdateGroup m)]
  | ["repr", "UpdateGroup"] => return agree (showsP (F := SyncCore.UpdateGroup) @SyncCore.instReprUpdateGroup.repr (printedUpdateGroup n)) [showsQ (F := SyncCore.UpdateGroup) @SyncCore.instReprUpdateGroup (printedUpdateGroup n)]
  | ["argument", "UpdateGroup"] => return showsAtP (F := SyncCore.UpdateGroup) @SyncCore.instReprUpdateGroup.repr 1024 (printedUpdateGroup n)
  | ["match", "UpdateGroup"] => return String.intercalate "," [dispatch (Args := SyncCore.UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateGroup.ctorIdx)
        (@SyncCore.UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.UpdateGroup.withPts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)) rfl (PULift.up fun _ _ => "withPts"),
      dispatch (Args := SyncCore.UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateGroup.ctorIdx)
        (@SyncCore.UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.UpdateGroup.withQts Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+8)) rfl (PULift.up fun _ _ => "withQts"),
      dispatch (Args := SyncCore.UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateGroup.ctorIdx)
        (@SyncCore.UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.UpdateGroup.withSeq Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (SyncCore.Span.mk (n+1) (n+2)) (n+2) (n+10)) rfl (PULift.up fun _ _ _ _ => "withSeq"),
      dispatch (Args := SyncCore.UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateGroup.ctorIdx)
        (@SyncCore.UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.UpdateGroup.withDate Nat #[(@SyncCore.UpdateRecord.mk Nat (some (SyncCore.Span.mk n (n+1))) (@SyncCore.UpdateKind.webPage Nat : SyncCore.UpdateKind Nat) (n+9))] (n+1) (n+9)) rfl (PULift.up fun _ _ _ => "withDate"),
      dispatch (Args := SyncCore.UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateGroup.ctorIdx)
        (@SyncCore.UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.UpdateGroup.reset Nat : SyncCore.UpdateGroup Nat) rfl (PULift.up "reset"),
      dispatch (Args := SyncCore.UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateGroup.ctorIdx)
        (@SyncCore.UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String)) 5 (@SyncCore.UpdateGroup.coveredReset Nat : SyncCore.UpdateGroup Nat) rfl (PULift.up "coveredReset"),
      dispatch (Args := SyncCore.UpdateGroup.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.UpdateGroup.ctorIdx)
        (@SyncCore.UpdateGroup.ctorElim (H := Nat) (motive := fun _ => String)) 6 (@SyncCore.UpdateGroup.updatePts Nat (SyncCore.Span.mk n (n+1)) (n+8)) rfl (PULift.up fun _ _ => "updatePts")]
  | ["default", "UpdateGroup"] => return showsQ (F := SyncCore.UpdateGroup) @SyncCore.instReprUpdateGroup [inhabitedP (F := SyncCore.UpdateGroup) @SyncCore.instInhabitedUpdateGroup, defaultP (F := SyncCore.UpdateGroup) @SyncCore.instInhabitedUpdateGroup.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
