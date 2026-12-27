import SyncCore.Outbox.Boundary

open SyncCore

attribute [local instance_reducible]
  SyncCore.Outbox.instReprTag.repr
  SyncCore.Outbox.instInhabitedTag.default
  SyncCore.Outbox.instReprKeyKind.repr
  SyncCore.Outbox.instInhabitedKeyKind.default
  SyncCore.Outbox.instReprCoalescing.repr
  SyncCore.Outbox.instInhabitedCoalescing.default
  SyncCore.Outbox.instReprMerge.repr
  SyncCore.Outbox.instInhabitedMerge.default
  SyncCore.Outbox.instDecidableEqTagRule.decEq
  SyncCore.Outbox.instReprTagRule.repr
  SyncCore.Outbox.instInhabitedTagRule.default
  SyncCore.Outbox.instDecidableEqEntryKey.decEq
  SyncCore.Outbox.instReprEntryKey.repr
  SyncCore.Outbox.instInhabitedEntryKey.default
  SyncCore.Outbox.instDecidableEqSlot.decEq
  SyncCore.Outbox.instReprSlot.repr
  SyncCore.Outbox.instInhabitedSlot.default
  SyncCore.Outbox.instDecidableEqEntry.decEq
  SyncCore.Outbox.instReprEntry.repr
  SyncCore.Outbox.instInhabitedEntry.default
  SyncCore.Outbox.instDecidableEqAnswer.decEq
  SyncCore.Outbox.instReprAnswer.repr
  SyncCore.Outbox.instInhabitedAnswer.default
  SyncCore.Outbox.instDecidableEqPlan.decEq
  SyncCore.Outbox.instReprPlan.repr
  SyncCore.Outbox.instInhabitedPlan.default
  SyncCore.Outbox.instDecidableEqInput.decEq
  SyncCore.Outbox.instReprInput.repr
  SyncCore.Outbox.instInhabitedInput.default
  SyncCore.Outbox.instDecidableEqEffect.decEq
  SyncCore.Outbox.instReprEffect.repr
  SyncCore.Outbox.instInhabitedEffect.default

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

private def allOutboxTag (_ : Nat) : List (SyncCore.Outbox.Tag) :=
  [(SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.groupedPeers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.installedStickers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.installedMasks : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.installedEmoji : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.featuredSeen : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.savedStickers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.savedGifs : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.recentStickers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.consumeContents : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.drafts : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.cloudRemove : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.viewedStories : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.chatListFilters : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.appLog : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.peerStories : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.localization : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.emojiKeywords : SyncCore.Outbox.Tag)]

private def printedOutboxTag (_ : Nat) : List (SyncCore.Outbox.Tag) :=
  [(SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.groupedPeers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.installedStickers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.installedMasks : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.installedEmoji : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.featuredSeen : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.savedStickers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.savedGifs : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.recentStickers : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.consumeContents : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.drafts : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.cloudRemove : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.viewedStories : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.chatListFilters : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.appLog : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.peerStories : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.localization : SyncCore.Outbox.Tag),
   (SyncCore.Outbox.Tag.emojiKeywords : SyncCore.Outbox.Tag)]

private def allOutboxKeyKind (_ : Nat) : List (SyncCore.Outbox.KeyKind) :=
  [(SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.peer : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.thread : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.folder : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.language : SyncCore.Outbox.KeyKind)]

private def printedOutboxKeyKind (_ : Nat) : List (SyncCore.Outbox.KeyKind) :=
  [(SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.peer : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.thread : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.folder : SyncCore.Outbox.KeyKind),
   (SyncCore.Outbox.KeyKind.language : SyncCore.Outbox.KeyKind)]

private def allOutboxCoalescing (_ : Nat) : List (SyncCore.Outbox.Coalescing) :=
  [(SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.replaceKeepBase : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.keepHighest : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.union : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.append : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.keepExisting : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.onePendingSync : SyncCore.Outbox.Coalescing)]

private def printedOutboxCoalescing (_ : Nat) : List (SyncCore.Outbox.Coalescing) :=
  [(SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.replaceKeepBase : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.keepHighest : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.union : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.append : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.keepExisting : SyncCore.Outbox.Coalescing),
   (SyncCore.Outbox.Coalescing.onePendingSync : SyncCore.Outbox.Coalescing)]

private def allOutboxMerge (_ : Nat) : List (SyncCore.Outbox.Merge) :=
  [(SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.serverWins : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.lastWriter : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.fireAndForget : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.apply : SyncCore.Outbox.Merge)]

private def printedOutboxMerge (_ : Nat) : List (SyncCore.Outbox.Merge) :=
  [(SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.serverWins : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.lastWriter : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.fireAndForget : SyncCore.Outbox.Merge),
   (SyncCore.Outbox.Merge.apply : SyncCore.Outbox.Merge)]

private def allOutboxTagRule (n : Nat) : List (SyncCore.Outbox.TagRule) :=
  [(SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) true (n+3) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) true),
   (SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.peer : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) true (n+3) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) true),
   (SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replaceKeepBase : SyncCore.Outbox.Coalescing) true (n+3) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) true),
   (SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) false (n+3) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) true),
   (SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) true (n+4) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) true),
   (SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) true (n+3) (SyncCore.Outbox.Merge.serverWins : SyncCore.Outbox.Merge) true),
   (SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) true (n+3) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) false)]

private def printedOutboxTagRule (n : Nat) : List (SyncCore.Outbox.TagRule) :=
  [(SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) true (n+3) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) true),
   (SyncCore.Outbox.TagRule.mk (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) false (n+3) (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) false)]

private def allOutboxEntryKey (n : Nat) : List (SyncCore.Outbox.EntryKey) :=
  [(SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey),
   (SyncCore.Outbox.EntryKey.peer n),
   (SyncCore.Outbox.EntryKey.peer (n+1)),
   (SyncCore.Outbox.EntryKey.thread n (some (n+1))),
   (SyncCore.Outbox.EntryKey.thread (n+1) (some (n+1))),
   (SyncCore.Outbox.EntryKey.thread n none),
   (SyncCore.Outbox.EntryKey.thread n (some (n+2))),
   (SyncCore.Outbox.EntryKey.folder n),
   (SyncCore.Outbox.EntryKey.folder (n+1)),
   (SyncCore.Outbox.EntryKey.language n),
   (SyncCore.Outbox.EntryKey.language (n+1))]

private def printedOutboxEntryKey (n : Nat) : List (SyncCore.Outbox.EntryKey) :=
  [(SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey),
   (SyncCore.Outbox.EntryKey.peer n),
   (SyncCore.Outbox.EntryKey.thread n (some (n+1))),
   (SyncCore.Outbox.EntryKey.thread n none),
   (SyncCore.Outbox.EntryKey.folder n),
   (SyncCore.Outbox.EntryKey.language n)]

private def allOutboxSlot (n : Nat) : List (SyncCore.Outbox.Slot) :=
  [(SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.peer (n+1))),
   (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.peer (n+1))),
   (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.peer (n+2))),
   (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey))]

private def printedOutboxSlot (n : Nat) : List (SyncCore.Outbox.Slot) :=
  [(SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.peer (n+1)))]

private def allOutboxEntry (n : Nat) : List (SyncCore.Outbox.Entry) :=
  [(SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)),
   (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)),
   (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+2) (n+2)),
   (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+3))]

private def printedOutboxEntry (n : Nat) : List (SyncCore.Outbox.Entry) :=
  [(SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2))]

private def allOutboxAnswer (n : Nat) : List (SyncCore.Outbox.Answer Nat) :=
  [(@SyncCore.Outbox.Answer.ok Nat (n+7)),
   (@SyncCore.Outbox.Answer.ok Nat (n+8)),
   (@SyncCore.Outbox.Answer.failed Nat (SyncCore.RequestError.floodWait n)),
   (@SyncCore.Outbox.Answer.failed Nat (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Outbox.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedOutboxAnswer (n : Nat) : List (SyncCore.Outbox.Answer Nat) :=
  [(@SyncCore.Outbox.Answer.ok Nat (n+7)),
   (@SyncCore.Outbox.Answer.failed Nat (SyncCore.RequestError.floodWait n))]

private def allOutboxPlan (n : Nat) : List (SyncCore.Outbox.Plan Nat) :=
  [(@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (n+8)),
   (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (n+8)),
   (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (n+9)),
   (@SyncCore.Outbox.Plan.rejected Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Outbox.Plan.rejected Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (SyncCore.RequestError.floodWait (n+1))),
   (@SyncCore.Outbox.Plan.rejected Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (SyncCore.RequestError.floodWait (n+2))),
   (@SyncCore.Outbox.Plan.rejected Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (SyncCore.RequestError.transient : SyncCore.RequestError))]

private def printedOutboxPlan (n : Nat) : List (SyncCore.Outbox.Plan Nat) :=
  [(@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (n+8)),
   (@SyncCore.Outbox.Plan.rejected Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (SyncCore.RequestError.floodWait (n+1)))]

private def allOutboxInput (n : Nat) : List (SyncCore.Outbox.Input Nat) :=
  [(@SyncCore.Outbox.Input.added Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) true),
   (@SyncCore.Outbox.Input.added Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) true),
   (@SyncCore.Outbox.Input.added Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) false),
   (@SyncCore.Outbox.Input.removed Nat (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey))),
   (@SyncCore.Outbox.Input.removed Nat (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey))),
   (@SyncCore.Outbox.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Outbox.Answer.ok Nat (n+8))),
   (@SyncCore.Outbox.Input.answered Nat (SyncCore.Token.mk (n+1)) (@SyncCore.Outbox.Answer.ok Nat (n+8))),
   (@SyncCore.Outbox.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Outbox.Answer.ok Nat (n+9))),
   (@SyncCore.Outbox.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Outbox.Answer.failed Nat (SyncCore.RequestError.transient : SyncCore.RequestError))),
   (@SyncCore.Outbox.Input.committed Nat (SyncCore.Token.mk n)),
   (@SyncCore.Outbox.Input.committed Nat (SyncCore.Token.mk (n+1))),
   (@SyncCore.Outbox.Input.timerFired Nat (SyncCore.Token.mk n)),
   (@SyncCore.Outbox.Input.timerFired Nat (SyncCore.Token.mk (n+1)))]

private def printedOutboxInput (n : Nat) : List (SyncCore.Outbox.Input Nat) :=
  [(@SyncCore.Outbox.Input.added Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) true),
   (@SyncCore.Outbox.Input.added Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) false),
   (@SyncCore.Outbox.Input.removed Nat (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey))),
   (@SyncCore.Outbox.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Outbox.Answer.ok Nat (n+8))),
   (@SyncCore.Outbox.Input.committed Nat (SyncCore.Token.mk n)),
   (@SyncCore.Outbox.Input.timerFired Nat (SyncCore.Token.mk n))]

private def allOutboxEffect (n : Nat) : List (SyncCore.Outbox.Effect Nat) :=
  [(@SyncCore.Outbox.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+2) (n+3))),
   (@SyncCore.Outbox.Effect.send Nat (SyncCore.Token.mk (n+1)) (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+2) (n+3))),
   (@SyncCore.Outbox.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+2) (n+3))),
   (@SyncCore.Outbox.Effect.commit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+3) (n+4)) (n+10))),
   (@SyncCore.Outbox.Effect.commit Nat (SyncCore.Token.mk (n+1)) (SyncCore.Token.mk (n+1)) (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+3) (n+4)) (n+10))),
   (@SyncCore.Outbox.Effect.commit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+2)) (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+3) (n+4)) (n+10))),
   (@SyncCore.Outbox.Effect.commit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+3) (n+4)) (n+10))),
   (@SyncCore.Outbox.Effect.commit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (@SyncCore.Outbox.Plan.rejected Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (SyncCore.RequestError.transient : SyncCore.RequestError))),
   (@SyncCore.Outbox.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Outbox.Effect.startTimer Nat (SyncCore.Token.mk (n+1)) (n+1)),
   (@SyncCore.Outbox.Effect.startTimer Nat (SyncCore.Token.mk n) (n+2)),
   (@SyncCore.Outbox.Effect.cancel Nat (SyncCore.Token.mk n)),
   (@SyncCore.Outbox.Effect.cancel Nat (SyncCore.Token.mk (n+1)))]

private def printedOutboxEffect (n : Nat) : List (SyncCore.Outbox.Effect Nat) :=
  [(@SyncCore.Outbox.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+2) (n+3))),
   (@SyncCore.Outbox.Effect.commit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+3) (n+4)) (n+10))),
   (@SyncCore.Outbox.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)),
   (@SyncCore.Outbox.Effect.cancel Nat (SyncCore.Token.mk n))]

@[noinline, nospecialize]
private def ruleTable (rule : Outbox.Tag → Outbox.TagRule) : String :=
  let tags : List Outbox.Tag := [.pinnedChats, .pinnedSavedChats, .groupedPeers, .installedStickers, .installedMasks,
    .installedEmoji, .featuredSeen, .savedStickers, .savedGifs, .recentStickers, .consumeContents, .drafts, .cloudRemove,
    .viewedStories, .chatListFilters, .appLog, .peerStories, .localization, .emojiKeywords]
  let rows := tags.map fun tag =>
    let r := rule tag
    s!"{r.key.ctorIdx},{r.coalescing.ctorIdx},{r.cancelRunning},{r.delay},{r.merge.ctorIdx},{r.background}"
  "|".intercalate rows

private def observeCase (arg : String) : Option String := do
  match arg with
  | "rules" => return ruleTable Outbox.Tag.rule
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Outbox.Tag"] => return agree (table @SyncCore.Outbox.instDecidableEqTag (allOutboxTag n) (allOutboxTag m)) []
  | ["repr", "Outbox.Tag"] => let xs := printedOutboxTag n; return agree (shows @SyncCore.Outbox.instReprTag.repr xs) [showsAt (@SyncCore.Outbox.instReprTag).reprPrec 0 xs]
  | ["argument", "Outbox.Tag"] => return showsAt @SyncCore.Outbox.instReprTag.repr 1024 (printedOutboxTag n)
  | ["match", "Outbox.Tag"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 0 (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) rfl (PULift.up "pinnedChats"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 1 (SyncCore.Outbox.Tag.pinnedSavedChats : SyncCore.Outbox.Tag) rfl (PULift.up "pinnedSavedChats"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 2 (SyncCore.Outbox.Tag.groupedPeers : SyncCore.Outbox.Tag) rfl (PULift.up "groupedPeers"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 3 (SyncCore.Outbox.Tag.installedStickers : SyncCore.Outbox.Tag) rfl (PULift.up "installedStickers"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 4 (SyncCore.Outbox.Tag.installedMasks : SyncCore.Outbox.Tag) rfl (PULift.up "installedMasks"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 5 (SyncCore.Outbox.Tag.installedEmoji : SyncCore.Outbox.Tag) rfl (PULift.up "installedEmoji"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 6 (SyncCore.Outbox.Tag.featuredSeen : SyncCore.Outbox.Tag) rfl (PULift.up "featuredSeen"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 7 (SyncCore.Outbox.Tag.savedStickers : SyncCore.Outbox.Tag) rfl (PULift.up "savedStickers"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 8 (SyncCore.Outbox.Tag.savedGifs : SyncCore.Outbox.Tag) rfl (PULift.up "savedGifs"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 9 (SyncCore.Outbox.Tag.recentStickers : SyncCore.Outbox.Tag) rfl (PULift.up "recentStickers"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 10 (SyncCore.Outbox.Tag.consumeContents : SyncCore.Outbox.Tag) rfl (PULift.up "consumeContents"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 11 (SyncCore.Outbox.Tag.drafts : SyncCore.Outbox.Tag) rfl (PULift.up "drafts"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 12 (SyncCore.Outbox.Tag.cloudRemove : SyncCore.Outbox.Tag) rfl (PULift.up "cloudRemove"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 13 (SyncCore.Outbox.Tag.viewedStories : SyncCore.Outbox.Tag) rfl (PULift.up "viewedStories"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 14 (SyncCore.Outbox.Tag.chatListFilters : SyncCore.Outbox.Tag) rfl (PULift.up "chatListFilters"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 15 (SyncCore.Outbox.Tag.appLog : SyncCore.Outbox.Tag) rfl (PULift.up "appLog"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 16 (SyncCore.Outbox.Tag.peerStories : SyncCore.Outbox.Tag) rfl (PULift.up "peerStories"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 17 (SyncCore.Outbox.Tag.localization : SyncCore.Outbox.Tag) rfl (PULift.up "localization"),
      dispatch (Args := SyncCore.Outbox.Tag.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Tag.ctorIdx)
        (@SyncCore.Outbox.Tag.ctorElim (motive := fun _ => String)) 18 (SyncCore.Outbox.Tag.emojiKeywords : SyncCore.Outbox.Tag) rfl (PULift.up "emojiKeywords")]
  | ["default", "Outbox.Tag"] => return shows (@SyncCore.Outbox.instReprTag).reprPrec [(@SyncCore.Outbox.instInhabitedTag).default, @SyncCore.Outbox.instInhabitedTag.default]
  | ["eq", "Outbox.KeyKind"] => return agree (table @SyncCore.Outbox.instDecidableEqKeyKind (allOutboxKeyKind n) (allOutboxKeyKind m)) []
  | ["repr", "Outbox.KeyKind"] => let xs := printedOutboxKeyKind n; return agree (shows @SyncCore.Outbox.instReprKeyKind.repr xs) [showsAt (@SyncCore.Outbox.instReprKeyKind).reprPrec 0 xs]
  | ["argument", "Outbox.KeyKind"] => return showsAt @SyncCore.Outbox.instReprKeyKind.repr 1024 (printedOutboxKeyKind n)
  | ["match", "Outbox.KeyKind"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.KeyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.KeyKind.ctorIdx)
        (@SyncCore.Outbox.KeyKind.ctorElim (motive := fun _ => String)) 0 (SyncCore.Outbox.KeyKind.global : SyncCore.Outbox.KeyKind) rfl (PULift.up "global"),
      dispatch (Args := SyncCore.Outbox.KeyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.KeyKind.ctorIdx)
        (@SyncCore.Outbox.KeyKind.ctorElim (motive := fun _ => String)) 1 (SyncCore.Outbox.KeyKind.peer : SyncCore.Outbox.KeyKind) rfl (PULift.up "peer"),
      dispatch (Args := SyncCore.Outbox.KeyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.KeyKind.ctorIdx)
        (@SyncCore.Outbox.KeyKind.ctorElim (motive := fun _ => String)) 2 (SyncCore.Outbox.KeyKind.thread : SyncCore.Outbox.KeyKind) rfl (PULift.up "thread"),
      dispatch (Args := SyncCore.Outbox.KeyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.KeyKind.ctorIdx)
        (@SyncCore.Outbox.KeyKind.ctorElim (motive := fun _ => String)) 3 (SyncCore.Outbox.KeyKind.folder : SyncCore.Outbox.KeyKind) rfl (PULift.up "folder"),
      dispatch (Args := SyncCore.Outbox.KeyKind.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.KeyKind.ctorIdx)
        (@SyncCore.Outbox.KeyKind.ctorElim (motive := fun _ => String)) 4 (SyncCore.Outbox.KeyKind.language : SyncCore.Outbox.KeyKind) rfl (PULift.up "language")]
  | ["default", "Outbox.KeyKind"] => return shows (@SyncCore.Outbox.instReprKeyKind).reprPrec [(@SyncCore.Outbox.instInhabitedKeyKind).default, @SyncCore.Outbox.instInhabitedKeyKind.default]
  | ["eq", "Outbox.Coalescing"] => return agree (table @SyncCore.Outbox.instDecidableEqCoalescing (allOutboxCoalescing n) (allOutboxCoalescing m)) []
  | ["repr", "Outbox.Coalescing"] => let xs := printedOutboxCoalescing n; return agree (shows @SyncCore.Outbox.instReprCoalescing.repr xs) [showsAt (@SyncCore.Outbox.instReprCoalescing).reprPrec 0 xs]
  | ["argument", "Outbox.Coalescing"] => return showsAt @SyncCore.Outbox.instReprCoalescing.repr 1024 (printedOutboxCoalescing n)
  | ["match", "Outbox.Coalescing"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.Coalescing.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Coalescing.ctorIdx)
        (@SyncCore.Outbox.Coalescing.ctorElim (motive := fun _ => String)) 0 (SyncCore.Outbox.Coalescing.replace : SyncCore.Outbox.Coalescing) rfl (PULift.up "replace"),
      dispatch (Args := SyncCore.Outbox.Coalescing.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Coalescing.ctorIdx)
        (@SyncCore.Outbox.Coalescing.ctorElim (motive := fun _ => String)) 1 (SyncCore.Outbox.Coalescing.replaceKeepBase : SyncCore.Outbox.Coalescing) rfl (PULift.up "replaceKeepBase"),
      dispatch (Args := SyncCore.Outbox.Coalescing.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Coalescing.ctorIdx)
        (@SyncCore.Outbox.Coalescing.ctorElim (motive := fun _ => String)) 2 (SyncCore.Outbox.Coalescing.keepHighest : SyncCore.Outbox.Coalescing) rfl (PULift.up "keepHighest"),
      dispatch (Args := SyncCore.Outbox.Coalescing.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Coalescing.ctorIdx)
        (@SyncCore.Outbox.Coalescing.ctorElim (motive := fun _ => String)) 3 (SyncCore.Outbox.Coalescing.union : SyncCore.Outbox.Coalescing) rfl (PULift.up "union"),
      dispatch (Args := SyncCore.Outbox.Coalescing.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Coalescing.ctorIdx)
        (@SyncCore.Outbox.Coalescing.ctorElim (motive := fun _ => String)) 4 (SyncCore.Outbox.Coalescing.append : SyncCore.Outbox.Coalescing) rfl (PULift.up "append"),
      dispatch (Args := SyncCore.Outbox.Coalescing.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Coalescing.ctorIdx)
        (@SyncCore.Outbox.Coalescing.ctorElim (motive := fun _ => String)) 5 (SyncCore.Outbox.Coalescing.keepExisting : SyncCore.Outbox.Coalescing) rfl (PULift.up "keepExisting"),
      dispatch (Args := SyncCore.Outbox.Coalescing.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Coalescing.ctorIdx)
        (@SyncCore.Outbox.Coalescing.ctorElim (motive := fun _ => String)) 6 (SyncCore.Outbox.Coalescing.onePendingSync : SyncCore.Outbox.Coalescing) rfl (PULift.up "onePendingSync")]
  | ["default", "Outbox.Coalescing"] => return shows (@SyncCore.Outbox.instReprCoalescing).reprPrec [(@SyncCore.Outbox.instInhabitedCoalescing).default, @SyncCore.Outbox.instInhabitedCoalescing.default]
  | ["eq", "Outbox.Merge"] => return agree (table @SyncCore.Outbox.instDecidableEqMerge (allOutboxMerge n) (allOutboxMerge m)) []
  | ["repr", "Outbox.Merge"] => let xs := printedOutboxMerge n; return agree (shows @SyncCore.Outbox.instReprMerge.repr xs) [showsAt (@SyncCore.Outbox.instReprMerge).reprPrec 0 xs]
  | ["argument", "Outbox.Merge"] => return showsAt @SyncCore.Outbox.instReprMerge.repr 1024 (printedOutboxMerge n)
  | ["match", "Outbox.Merge"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.Merge.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Merge.ctorIdx)
        (@SyncCore.Outbox.Merge.ctorElim (motive := fun _ => String)) 0 (SyncCore.Outbox.Merge.threeWay : SyncCore.Outbox.Merge) rfl (PULift.up "threeWay"),
      dispatch (Args := SyncCore.Outbox.Merge.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Merge.ctorIdx)
        (@SyncCore.Outbox.Merge.ctorElim (motive := fun _ => String)) 1 (SyncCore.Outbox.Merge.serverWins : SyncCore.Outbox.Merge) rfl (PULift.up "serverWins"),
      dispatch (Args := SyncCore.Outbox.Merge.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Merge.ctorIdx)
        (@SyncCore.Outbox.Merge.ctorElim (motive := fun _ => String)) 2 (SyncCore.Outbox.Merge.lastWriter : SyncCore.Outbox.Merge) rfl (PULift.up "lastWriter"),
      dispatch (Args := SyncCore.Outbox.Merge.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Merge.ctorIdx)
        (@SyncCore.Outbox.Merge.ctorElim (motive := fun _ => String)) 3 (SyncCore.Outbox.Merge.fireAndForget : SyncCore.Outbox.Merge) rfl (PULift.up "fireAndForget"),
      dispatch (Args := SyncCore.Outbox.Merge.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.Merge.ctorIdx)
        (@SyncCore.Outbox.Merge.ctorElim (motive := fun _ => String)) 4 (SyncCore.Outbox.Merge.apply : SyncCore.Outbox.Merge) rfl (PULift.up "apply")]
  | ["default", "Outbox.Merge"] => return shows (@SyncCore.Outbox.instReprMerge).reprPrec [(@SyncCore.Outbox.instInhabitedMerge).default, @SyncCore.Outbox.instInhabitedMerge.default]
  | ["eq", "Outbox.TagRule"] => return agree (table @SyncCore.Outbox.instDecidableEqTagRule (allOutboxTagRule n) (allOutboxTagRule m)) [tableAgain @SyncCore.Outbox.instDecidableEqTagRule.decEq (allOutboxTagRule n) (allOutboxTagRule m)]
  | ["repr", "Outbox.TagRule"] => let xs := printedOutboxTagRule n; return agree (shows @SyncCore.Outbox.instReprTagRule.repr xs) [showsAt (@SyncCore.Outbox.instReprTagRule).reprPrec 0 xs]
  | ["argument", "Outbox.TagRule"] => return showsAt @SyncCore.Outbox.instReprTagRule.repr 1024 (printedOutboxTagRule n)
  | ["default", "Outbox.TagRule"] => return shows (@SyncCore.Outbox.instReprTagRule).reprPrec [(@SyncCore.Outbox.instInhabitedTagRule).default, @SyncCore.Outbox.instInhabitedTagRule.default]
  | ["eq", "Outbox.EntryKey"] => return agree (table @SyncCore.Outbox.instDecidableEqEntryKey (allOutboxEntryKey n) (allOutboxEntryKey m)) [tableAgain @SyncCore.Outbox.instDecidableEqEntryKey.decEq (allOutboxEntryKey n) (allOutboxEntryKey m)]
  | ["repr", "Outbox.EntryKey"] => let xs := printedOutboxEntryKey n; return agree (shows @SyncCore.Outbox.instReprEntryKey.repr xs) [showsAt (@SyncCore.Outbox.instReprEntryKey).reprPrec 0 xs]
  | ["argument", "Outbox.EntryKey"] => return showsAt @SyncCore.Outbox.instReprEntryKey.repr 1024 (printedOutboxEntryKey n)
  | ["match", "Outbox.EntryKey"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.EntryKey.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.EntryKey.ctorIdx)
        (@SyncCore.Outbox.EntryKey.ctorElim (motive := fun _ => String)) 0 (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey) rfl (PULift.up "global"),
      dispatch (Args := SyncCore.Outbox.EntryKey.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.EntryKey.ctorIdx)
        (@SyncCore.Outbox.EntryKey.ctorElim (motive := fun _ => String)) 1 (SyncCore.Outbox.EntryKey.peer n) rfl (PULift.up fun _ => "peer"),
      dispatch (Args := SyncCore.Outbox.EntryKey.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.EntryKey.ctorIdx)
        (@SyncCore.Outbox.EntryKey.ctorElim (motive := fun _ => String)) 2 (SyncCore.Outbox.EntryKey.thread n (some (n+1))) rfl (PULift.up fun _ _ => "thread"),
      dispatch (Args := SyncCore.Outbox.EntryKey.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.EntryKey.ctorIdx)
        (@SyncCore.Outbox.EntryKey.ctorElim (motive := fun _ => String)) 3 (SyncCore.Outbox.EntryKey.folder n) rfl (PULift.up fun _ => "folder"),
      dispatch (Args := SyncCore.Outbox.EntryKey.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Outbox.EntryKey.ctorIdx)
        (@SyncCore.Outbox.EntryKey.ctorElim (motive := fun _ => String)) 4 (SyncCore.Outbox.EntryKey.language n) rfl (PULift.up fun _ => "language")]
  | ["default", "Outbox.EntryKey"] => return shows (@SyncCore.Outbox.instReprEntryKey).reprPrec [(@SyncCore.Outbox.instInhabitedEntryKey).default, @SyncCore.Outbox.instInhabitedEntryKey.default]
  | ["eq", "Outbox.Slot"] => return agree (table @SyncCore.Outbox.instDecidableEqSlot (allOutboxSlot n) (allOutboxSlot m)) [tableAgain @SyncCore.Outbox.instDecidableEqSlot.decEq (allOutboxSlot n) (allOutboxSlot m)]
  | ["repr", "Outbox.Slot"] => let xs := printedOutboxSlot n; return agree (shows @SyncCore.Outbox.instReprSlot.repr xs) [showsAt (@SyncCore.Outbox.instReprSlot).reprPrec 0 xs]
  | ["argument", "Outbox.Slot"] => return showsAt @SyncCore.Outbox.instReprSlot.repr 1024 (printedOutboxSlot n)
  | ["default", "Outbox.Slot"] => return shows (@SyncCore.Outbox.instReprSlot).reprPrec [(@SyncCore.Outbox.instInhabitedSlot).default, @SyncCore.Outbox.instInhabitedSlot.default]
  | ["eq", "Outbox.Entry"] => return agree (table @SyncCore.Outbox.instDecidableEqEntry (allOutboxEntry n) (allOutboxEntry m)) [tableAgain @SyncCore.Outbox.instDecidableEqEntry.decEq (allOutboxEntry n) (allOutboxEntry m)]
  | ["repr", "Outbox.Entry"] => let xs := printedOutboxEntry n; return agree (shows @SyncCore.Outbox.instReprEntry.repr xs) [showsAt (@SyncCore.Outbox.instReprEntry).reprPrec 0 xs]
  | ["argument", "Outbox.Entry"] => return showsAt @SyncCore.Outbox.instReprEntry.repr 1024 (printedOutboxEntry n)
  | ["default", "Outbox.Entry"] => return shows (@SyncCore.Outbox.instReprEntry).reprPrec [(@SyncCore.Outbox.instInhabitedEntry).default, @SyncCore.Outbox.instInhabitedEntry.default]
  | ["eq", "Outbox.Answer"] => return agree (tableP (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instDecidableEqAnswer (allOutboxAnswer n) (allOutboxAnswer m)) [tablePAgain (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instDecidableEqAnswer.decEq (allOutboxAnswer n) (allOutboxAnswer m)]
  | ["repr", "Outbox.Answer"] => return agree (showsP (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instReprAnswer.repr (printedOutboxAnswer n)) [showsQ (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instReprAnswer (printedOutboxAnswer n)]
  | ["argument", "Outbox.Answer"] => return showsAtP (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instReprAnswer.repr 1024 (printedOutboxAnswer n)
  | ["match", "Outbox.Answer"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Answer.ctorIdx)
        (@SyncCore.Outbox.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Outbox.Answer.ok Nat (n+7)) rfl (PULift.up fun _ => "ok"),
      dispatch (Args := SyncCore.Outbox.Answer.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Answer.ctorIdx)
        (@SyncCore.Outbox.Answer.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Outbox.Answer.failed Nat (SyncCore.RequestError.floodWait n)) rfl (PULift.up fun _ => "failed")]
  | ["default", "Outbox.Answer"] => return showsQ (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instReprAnswer [inhabitedP (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instInhabitedAnswer, defaultP (F := SyncCore.Outbox.Answer) @SyncCore.Outbox.instInhabitedAnswer.default]
  | ["eq", "Outbox.Plan"] => return agree (tableP (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instDecidableEqPlan (allOutboxPlan n) (allOutboxPlan m)) [tablePAgain (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instDecidableEqPlan.decEq (allOutboxPlan n) (allOutboxPlan m)]
  | ["repr", "Outbox.Plan"] => return agree (showsP (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instReprPlan.repr (printedOutboxPlan n)) [showsQ (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instReprPlan (printedOutboxPlan n)]
  | ["argument", "Outbox.Plan"] => return showsAtP (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instReprPlan.repr 1024 (printedOutboxPlan n)
  | ["match", "Outbox.Plan"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Plan.ctorIdx)
        (@SyncCore.Outbox.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (n+8)) rfl (PULift.up fun _ _ => "applied"),
      dispatch (Args := SyncCore.Outbox.Plan.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Plan.ctorIdx)
        (@SyncCore.Outbox.Plan.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Outbox.Plan.rejected Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) (SyncCore.RequestError.floodWait (n+1))) rfl (PULift.up fun _ _ => "rejected")]
  | ["default", "Outbox.Plan"] => return showsQ (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instReprPlan [inhabitedP (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instInhabitedPlan, defaultP (F := SyncCore.Outbox.Plan) @SyncCore.Outbox.instInhabitedPlan.default]
  | ["eq", "Outbox.Input"] => return agree (tableP (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instDecidableEqInput (allOutboxInput n) (allOutboxInput m)) [tablePAgain (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instDecidableEqInput.decEq (allOutboxInput n) (allOutboxInput m)]
  | ["repr", "Outbox.Input"] => return agree (showsP (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instReprInput.repr (printedOutboxInput n)) [showsQ (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instReprInput (printedOutboxInput n)]
  | ["argument", "Outbox.Input"] => return showsAtP (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instReprInput.repr 1024 (printedOutboxInput n)
  | ["match", "Outbox.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Input.ctorIdx)
        (@SyncCore.Outbox.Input.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Outbox.Input.added Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+1) (n+2)) true) rfl (PULift.up fun _ _ => "added"),
      dispatch (Args := SyncCore.Outbox.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Input.ctorIdx)
        (@SyncCore.Outbox.Input.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Outbox.Input.removed Nat (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey))) rfl (PULift.up fun _ => "removed"),
      dispatch (Args := SyncCore.Outbox.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Input.ctorIdx)
        (@SyncCore.Outbox.Input.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Outbox.Input.answered Nat (SyncCore.Token.mk n) (@SyncCore.Outbox.Answer.ok Nat (n+8))) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.Outbox.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Input.ctorIdx)
        (@SyncCore.Outbox.Input.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Outbox.Input.committed Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "committed"),
      dispatch (Args := SyncCore.Outbox.Input.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Input.ctorIdx)
        (@SyncCore.Outbox.Input.ctorElim (H := Nat) (motive := fun _ => String)) 4 (@SyncCore.Outbox.Input.timerFired Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "Outbox.Input"] => return showsQ (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instReprInput [inhabitedP (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instInhabitedInput, defaultP (F := SyncCore.Outbox.Input) @SyncCore.Outbox.instInhabitedInput.default]
  | ["eq", "Outbox.Effect"] => return agree (tableP (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instDecidableEqEffect (allOutboxEffect n) (allOutboxEffect m)) [tablePAgain (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instDecidableEqEffect.decEq (allOutboxEffect n) (allOutboxEffect m)]
  | ["repr", "Outbox.Effect"] => return agree (showsP (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instReprEffect.repr (printedOutboxEffect n)) [showsQ (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instReprEffect (printedOutboxEffect n)]
  | ["argument", "Outbox.Effect"] => return showsAtP (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instReprEffect.repr 1024 (printedOutboxEffect n)
  | ["match", "Outbox.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Outbox.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Effect.ctorIdx)
        (@SyncCore.Outbox.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 0 (@SyncCore.Outbox.Effect.send Nat (SyncCore.Token.mk n) (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+2) (n+3))) rfl (PULift.up fun _ _ => "send"),
      dispatch (Args := SyncCore.Outbox.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Effect.ctorIdx)
        (@SyncCore.Outbox.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 1 (@SyncCore.Outbox.Effect.commit Nat (SyncCore.Token.mk n) (SyncCore.Token.mk (n+1)) (@SyncCore.Outbox.Plan.applied Nat (SyncCore.Outbox.Entry.mk (SyncCore.Outbox.Slot.mk (SyncCore.Outbox.Tag.pinnedChats : SyncCore.Outbox.Tag) (SyncCore.Outbox.EntryKey.global : SyncCore.Outbox.EntryKey)) (n+3) (n+4)) (n+10))) rfl (PULift.up fun _ _ _ => "commit"),
      dispatch (Args := SyncCore.Outbox.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Effect.ctorIdx)
        (@SyncCore.Outbox.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 2 (@SyncCore.Outbox.Effect.startTimer Nat (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer"),
      dispatch (Args := SyncCore.Outbox.Effect.ctorElimType (H := Nat) (motive := fun _ => String)) (tag := SyncCore.Outbox.Effect.ctorIdx)
        (@SyncCore.Outbox.Effect.ctorElim (H := Nat) (motive := fun _ => String)) 3 (@SyncCore.Outbox.Effect.cancel Nat (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "cancel")]
  | ["default", "Outbox.Effect"] => return showsQ (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instReprEffect [inhabitedP (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instInhabitedEffect, defaultP (F := SyncCore.Outbox.Effect) @SyncCore.Outbox.instInhabitedEffect.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
