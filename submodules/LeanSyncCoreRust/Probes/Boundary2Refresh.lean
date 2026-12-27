import SyncCore.Refresh.Step

open SyncCore

attribute [local instance_reducible]
  SyncCore.Refresh.instReprEntry.repr
  SyncCore.Refresh.instInhabitedEntry.default
  SyncCore.Refresh.instDecidableEqRule.decEq
  SyncCore.Refresh.instReprRule.repr
  SyncCore.Refresh.instInhabitedRule.default
  SyncCore.Refresh.instDecidableEqInput.decEq
  SyncCore.Refresh.instReprInput.repr
  SyncCore.Refresh.instInhabitedInput.default
  SyncCore.Refresh.instDecidableEqEffect.decEq
  SyncCore.Refresh.instReprEffect.repr
  SyncCore.Refresh.instInhabitedEffect.default
  SyncCore.Refresh.instDecidableEqEntryState.decEq
  SyncCore.Refresh.instReprEntryState.repr
  SyncCore.Refresh.instInhabitedEntryState.default
  SyncCore.Refresh.instDecidableEqState.decEq
  SyncCore.Refresh.instReprState.repr
  SyncCore.Refresh.instInhabitedState.default
  SyncCore.Refresh.instDecidableEqStepped.decEq
  SyncCore.Refresh.instReprStepped.repr
  SyncCore.Refresh.instInhabitedStepped.default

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

private def allRefreshEntry (_ : Nat) : List (SyncCore.Refresh.Entry) :=
  [(SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.appUpdate : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.promoData : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.contactBirthdays : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.globalNotificationSettings : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.archiveStats : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.suggestedChatListFilters : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.joinedCommunities : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.availableReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.attachMenuBots : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.messageEffects : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.recentReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.topReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.defaultTagReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.recentStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.featuredStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.featuredChannelStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.uniqueStarGifts : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.profilePhotoEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.groupPhotoEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.backgroundIconEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.disabledChannelStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.greetingStickers : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.premiumStickers : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.allPremiumStickers : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.animatedEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.animatedEmojiAnimations : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.genericEmojiEffects : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.iconStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.iconChannelStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.iconTopicEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiStatusGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiProfilePhotoGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiStickerGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.notificationSounds : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.peerColors : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.peerProfileColors : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.starGifts : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.savedMusicIds : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiGame : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.cloudAITextStyles : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.premiumPromo : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.autodownloadSettings : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.webBrowserSettings : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.chatThemes : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.cloudTheme : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.transcriptionModels : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.recentInlineBots : SyncCore.Refresh.Entry)]

private def printedRefreshEntry (_ : Nat) : List (SyncCore.Refresh.Entry) :=
  [(SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.appUpdate : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.promoData : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.contactBirthdays : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.globalNotificationSettings : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.archiveStats : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.suggestedChatListFilters : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.joinedCommunities : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.availableReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.attachMenuBots : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.messageEffects : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.recentReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.topReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.defaultTagReactions : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.recentStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.featuredStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.featuredChannelStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.uniqueStarGifts : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.profilePhotoEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.groupPhotoEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.backgroundIconEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.disabledChannelStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.greetingStickers : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.premiumStickers : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.allPremiumStickers : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.animatedEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.animatedEmojiAnimations : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.genericEmojiEffects : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.iconStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.iconChannelStatusEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.iconTopicEmoji : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiStatusGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiProfilePhotoGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiStickerGroups : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.notificationSounds : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.peerColors : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.peerProfileColors : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.starGifts : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.savedMusicIds : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.emojiGame : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.cloudAITextStyles : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.premiumPromo : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.autodownloadSettings : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.webBrowserSettings : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.chatThemes : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.cloudTheme : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.transcriptionModels : SyncCore.Refresh.Entry),
   (SyncCore.Refresh.Entry.recentInlineBots : SyncCore.Refresh.Entry)]

private def allRefreshRule (n : Nat) : List (SyncCore.Refresh.Rule) :=
  [(SyncCore.Refresh.Rule.mk (some n) true true),
   (SyncCore.Refresh.Rule.mk none true true),
   (SyncCore.Refresh.Rule.mk (some (n+1)) true true),
   (SyncCore.Refresh.Rule.mk (some n) false true),
   (SyncCore.Refresh.Rule.mk (some n) true false)]

private def printedRefreshRule (n : Nat) : List (SyncCore.Refresh.Rule) :=
  [(SyncCore.Refresh.Rule.mk (some n) true true),
   (SyncCore.Refresh.Rule.mk none false false)]

private def allRefreshInput (n : Nat) : List (SyncCore.Refresh.Input) :=
  [(SyncCore.Refresh.Input.launched true),
   (SyncCore.Refresh.Input.launched false),
   (SyncCore.Refresh.Input.due (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry)),
   (SyncCore.Refresh.Input.due (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry)),
   (SyncCore.Refresh.Input.sessionReset : SyncCore.Refresh.Input),
   (SyncCore.Refresh.Input.held true),
   (SyncCore.Refresh.Input.held false),
   (SyncCore.Refresh.Input.answered (SyncCore.Token.mk n) (some (n+1))),
   (SyncCore.Refresh.Input.answered (SyncCore.Token.mk (n+1)) (some (n+1))),
   (SyncCore.Refresh.Input.answered (SyncCore.Token.mk n) none),
   (SyncCore.Refresh.Input.answered (SyncCore.Token.mk n) (some (n+2))),
   (SyncCore.Refresh.Input.failed (SyncCore.Token.mk n)),
   (SyncCore.Refresh.Input.failed (SyncCore.Token.mk (n+1))),
   (SyncCore.Refresh.Input.timerFired (SyncCore.Token.mk n)),
   (SyncCore.Refresh.Input.timerFired (SyncCore.Token.mk (n+1)))]

private def printedRefreshInput (n : Nat) : List (SyncCore.Refresh.Input) :=
  [(SyncCore.Refresh.Input.launched true),
   (SyncCore.Refresh.Input.launched false),
   (SyncCore.Refresh.Input.due (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry)),
   (SyncCore.Refresh.Input.sessionReset : SyncCore.Refresh.Input),
   (SyncCore.Refresh.Input.held true),
   (SyncCore.Refresh.Input.held false),
   (SyncCore.Refresh.Input.answered (SyncCore.Token.mk n) (some (n+1))),
   (SyncCore.Refresh.Input.answered (SyncCore.Token.mk n) none),
   (SyncCore.Refresh.Input.failed (SyncCore.Token.mk n)),
   (SyncCore.Refresh.Input.timerFired (SyncCore.Token.mk n))]

private def allRefreshEffect (n : Nat) : List (SyncCore.Refresh.Effect) :=
  [(SyncCore.Refresh.Effect.send (SyncCore.Token.mk n) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true),
   (SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+1)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true),
   (SyncCore.Refresh.Effect.send (SyncCore.Token.mk n) (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry) true),
   (SyncCore.Refresh.Effect.send (SyncCore.Token.mk n) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) false),
   (SyncCore.Refresh.Effect.startTimer (SyncCore.Token.mk n) (n+1)),
   (SyncCore.Refresh.Effect.startTimer (SyncCore.Token.mk (n+1)) (n+1)),
   (SyncCore.Refresh.Effect.startTimer (SyncCore.Token.mk n) (n+2))]

private def printedRefreshEffect (n : Nat) : List (SyncCore.Refresh.Effect) :=
  [(SyncCore.Refresh.Effect.send (SyncCore.Token.mk n) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true),
   (SyncCore.Refresh.Effect.send (SyncCore.Token.mk n) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) false),
   (SyncCore.Refresh.Effect.startTimer (SyncCore.Token.mk n) (n+1))]

private def allRefreshEntryState (n : Nat) : List (SyncCore.Refresh.EntryState) :=
  [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) false (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true none (n+3) (some (SyncCore.Token.mk (n+4))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+3))) (n+3) (some (SyncCore.Token.mk (n+4))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+4) (some (SyncCore.Token.mk (n+4))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) none true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+5))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) false)]

private def printedRefreshEntryState (n : Nat) : List (SyncCore.Refresh.EntryState) :=
  [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true),
   (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) false none (n+3) none false)]

private def allRefreshState (n : Nat) : List (SyncCore.Refresh.State) :=
  [(SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)),
   (SyncCore.Refresh.State.mk [] true true (n+3)),
   (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)),
   (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true), (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)),
   (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] false true (n+3)),
   (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true false (n+3)),
   (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+4))]

private def printedRefreshState (n : Nat) : List (SyncCore.Refresh.State) :=
  [(SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)),
   (SyncCore.Refresh.State.mk [] false false (n+3)),
   (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true), (SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3))]

private def allRefreshStepped (n : Nat) : List (SyncCore.Refresh.Stepped) :=
  [(SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)) #[(SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+1)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true)]),
   (SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [] true true (n+3)) #[(SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+1)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true)]),
   (SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)) #[]),
   (SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)) #[(SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+2)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true)]),
   (SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)) #[(SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+1)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true), (SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+1)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true)])]

private def printedRefreshStepped (n : Nat) : List (SyncCore.Refresh.Stepped) :=
  [(SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)) #[(SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+1)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true)]),
   (SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)) #[]),
   (SyncCore.Refresh.Stepped.mk (SyncCore.Refresh.State.mk [(SyncCore.Refresh.EntryState.mk (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true (some (SyncCore.Token.mk (n+2))) (n+3) (some (SyncCore.Token.mk (n+4))) true)] true true (n+3)) #[(SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+1)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true), (SyncCore.Refresh.Effect.send (SyncCore.Token.mk (n+2)) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true)])]

private def entryName (e : Refresh.Entry) : String :=
  match ((reprStr e).splitOn ".").getLast? with
  | some name => name
  | none => ""

private def rowText (e : Refresh.EntryState) : String :=
  s!"{entryName e.entry}:{e.due},{(e.inFlight.map fun t => toString t.n).getD "-"},{e.failures},{(e.timer.map fun t => toString t.n).getD "-"},{e.expired}"

private def stateText (s : Refresh.State) : String :=
  let idle (e : Refresh.EntryState) := e.inFlight.isNone && e.timer.isNone && e.failures == 0 && !e.expired
  let due := (s.entries.filter fun e => idle e && e.due).length
  let rows := (s.entries.filter fun e => !idle e).map rowText
  s!"held={s.held} launched={s.launched} n{s.nextToken} waiting={due} [{";".intercalate rows}]"

private def effectText : Refresh.Effect → String
  | .send token entry hash => s!"send {token.n} {entryName entry} {hash}"
  | .startTimer token millis => s!"timer {token.n} {millis}"

private def steppedText (r : Refresh.Stepped) : String :=
  s!"{",".intercalate (r.effects.toList.map effectText)} => {stateText r.state}"

@[noinline, nospecialize]
private def rulesText (rule : Refresh.Entry → Refresh.Rule) (isSend : Refresh.Effect → Bool) : String :=
  let rows := Refresh.Entry.all.map fun e =>
    let r := rule e
    s!"{entryName e}:{r.period.getD 0}{if r.pushSignalled then "p" else ""}{if r.sendsHash then "h" else ""}"
  s!"{" ".intercalate rows} {[Refresh.Effect.send ⟨0⟩ .promoData false, .startTimer ⟨0⟩ 1].map isSend}"

@[noinline, nospecialize]
private def pieces (update : Refresh.State → Refresh.Entry → (Refresh.EntryState → Refresh.EntryState) → Refresh.State)
    (running timed expiring : Refresh.State → Token → Option Refresh.Entry)
    (failures : Refresh.State → Refresh.Entry → Nat)
    (startTimer : Refresh.State → Refresh.Entry → Nat → Refresh.Stepped)
    (startOne : Refresh.State → Refresh.Entry → Refresh.Stepped) (s : Refresh.State) (n : Nat) : String :=
  let tokens : List Token := [⟨0⟩, ⟨3⟩, ⟨n⟩]
  let found := tokens.map fun t =>
    [running s t, timed s t, expiring s t].map fun e => (e.map entryName).getD "-"
  let changed := update s .appUpdate fun e => { e with failures := n }
  let counted := [failures changed .appUpdate, failures s .appUpdate, failures { s with entries := [] } .appUpdate]
  let timer := startTimer s .appUpdate 77
  let timedBack := (timed timer.state ⟨4⟩).map entryName
  let free := update s .promoData fun e => { e with expired := true }
  let marked := update free .contactBirthdays fun e => { e with due := true }
  let attempts := [startOne s .contactBirthdays, startOne marked .contactBirthdays, startOne marked .promoData,
    startOne { s with entries := [] } .promoData]
  s!"{found} {counted} {timedBack.getD "-"} | {steppedText timer} | {" | ".intercalate (attempts.map steppedText)}"

@[noinline, nospecialize]
private def consume (step : Refresh.State → Refresh.Input → Refresh.Stepped) (state : Refresh.State)
    (inputs : List Refresh.Input) (lines : List String) : String :=
  match inputs with
  | [] => " | ".intercalate lines.reverse
  | input :: rest =>
    let next := step state input
    consume step next.state rest (steppedText next :: lines)

private def script (n : Nat) : List Refresh.Input :=
  [.due .appUpdate, .launched true, .held false, .timerFired ⟨3⟩, .failed ⟨0⟩, .answered ⟨1⟩ (some n),
   .answered ⟨2⟩ none, .answered ⟨99⟩ none, .failed ⟨99⟩, .timerFired ⟨99⟩]

private def observeCase (arg : String) : Option String := do
  let [name, raw] := arg.splitOn ":" | none
  let n ← raw.toNat?
  let launched := (Refresh.initial.step (.launched false)).state
  match name with
  | "rules" => return rulesText Refresh.Entry.rule Refresh.Effect.isSend
  | "pieces" =>
    return pieces Refresh.State.update Refresh.State.running? Refresh.State.timed? Refresh.State.expiring?
      Refresh.State.failuresOf Refresh.State.startTimer Refresh.State.startOne launched n
  | "consume" => return consume Refresh.State.step Refresh.initial (script n) []
  | _ => none

private def observeTypes (kind name : String) (n m : Nat) : Option String :=
  match [kind, name] with
  | ["eq", "Refresh.Entry"] => return agree (table @SyncCore.Refresh.instDecidableEqEntry (allRefreshEntry n) (allRefreshEntry m)) []
  | ["repr", "Refresh.Entry"] => let xs := printedRefreshEntry n; return agree (shows @SyncCore.Refresh.instReprEntry.repr xs) [showsAt (@SyncCore.Refresh.instReprEntry).reprPrec 0 xs]
  | ["argument", "Refresh.Entry"] => return showsAt @SyncCore.Refresh.instReprEntry.repr 1024 (printedRefreshEntry n)
  | ["match", "Refresh.Entry"] => return String.intercalate "," [dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 0 (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) rfl (PULift.up "appConfiguration"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 1 (SyncCore.Refresh.Entry.termsOfService : SyncCore.Refresh.Entry) rfl (PULift.up "termsOfService"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 2 (SyncCore.Refresh.Entry.appUpdate : SyncCore.Refresh.Entry) rfl (PULift.up "appUpdate"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 3 (SyncCore.Refresh.Entry.promoData : SyncCore.Refresh.Entry) rfl (PULift.up "promoData"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 4 (SyncCore.Refresh.Entry.contactBirthdays : SyncCore.Refresh.Entry) rfl (PULift.up "contactBirthdays"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 5 (SyncCore.Refresh.Entry.globalNotificationSettings : SyncCore.Refresh.Entry) rfl (PULift.up "globalNotificationSettings"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 6 (SyncCore.Refresh.Entry.archiveStats : SyncCore.Refresh.Entry) rfl (PULift.up "archiveStats"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 7 (SyncCore.Refresh.Entry.suggestedChatListFilters : SyncCore.Refresh.Entry) rfl (PULift.up "suggestedChatListFilters"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 8 (SyncCore.Refresh.Entry.joinedCommunities : SyncCore.Refresh.Entry) rfl (PULift.up "joinedCommunities"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 9 (SyncCore.Refresh.Entry.availableReactions : SyncCore.Refresh.Entry) rfl (PULift.up "availableReactions"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 10 (SyncCore.Refresh.Entry.attachMenuBots : SyncCore.Refresh.Entry) rfl (PULift.up "attachMenuBots"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 11 (SyncCore.Refresh.Entry.messageEffects : SyncCore.Refresh.Entry) rfl (PULift.up "messageEffects"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 12 (SyncCore.Refresh.Entry.recentReactions : SyncCore.Refresh.Entry) rfl (PULift.up "recentReactions"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 13 (SyncCore.Refresh.Entry.topReactions : SyncCore.Refresh.Entry) rfl (PULift.up "topReactions"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 14 (SyncCore.Refresh.Entry.defaultTagReactions : SyncCore.Refresh.Entry) rfl (PULift.up "defaultTagReactions"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 15 (SyncCore.Refresh.Entry.recentStatusEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "recentStatusEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 16 (SyncCore.Refresh.Entry.featuredStatusEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "featuredStatusEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 17 (SyncCore.Refresh.Entry.featuredChannelStatusEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "featuredChannelStatusEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 18 (SyncCore.Refresh.Entry.uniqueStarGifts : SyncCore.Refresh.Entry) rfl (PULift.up "uniqueStarGifts"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 19 (SyncCore.Refresh.Entry.profilePhotoEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "profilePhotoEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 20 (SyncCore.Refresh.Entry.groupPhotoEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "groupPhotoEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 21 (SyncCore.Refresh.Entry.backgroundIconEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "backgroundIconEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 22 (SyncCore.Refresh.Entry.disabledChannelStatusEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "disabledChannelStatusEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 23 (SyncCore.Refresh.Entry.greetingStickers : SyncCore.Refresh.Entry) rfl (PULift.up "greetingStickers"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 24 (SyncCore.Refresh.Entry.premiumStickers : SyncCore.Refresh.Entry) rfl (PULift.up "premiumStickers"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 25 (SyncCore.Refresh.Entry.allPremiumStickers : SyncCore.Refresh.Entry) rfl (PULift.up "allPremiumStickers"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 26 (SyncCore.Refresh.Entry.animatedEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "animatedEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 27 (SyncCore.Refresh.Entry.animatedEmojiAnimations : SyncCore.Refresh.Entry) rfl (PULift.up "animatedEmojiAnimations"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 28 (SyncCore.Refresh.Entry.genericEmojiEffects : SyncCore.Refresh.Entry) rfl (PULift.up "genericEmojiEffects"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 29 (SyncCore.Refresh.Entry.iconStatusEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "iconStatusEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 30 (SyncCore.Refresh.Entry.iconChannelStatusEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "iconChannelStatusEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 31 (SyncCore.Refresh.Entry.iconTopicEmoji : SyncCore.Refresh.Entry) rfl (PULift.up "iconTopicEmoji"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 32 (SyncCore.Refresh.Entry.emojiGroups : SyncCore.Refresh.Entry) rfl (PULift.up "emojiGroups"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 33 (SyncCore.Refresh.Entry.emojiStatusGroups : SyncCore.Refresh.Entry) rfl (PULift.up "emojiStatusGroups"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 34 (SyncCore.Refresh.Entry.emojiProfilePhotoGroups : SyncCore.Refresh.Entry) rfl (PULift.up "emojiProfilePhotoGroups"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 35 (SyncCore.Refresh.Entry.emojiStickerGroups : SyncCore.Refresh.Entry) rfl (PULift.up "emojiStickerGroups"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 36 (SyncCore.Refresh.Entry.notificationSounds : SyncCore.Refresh.Entry) rfl (PULift.up "notificationSounds"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 37 (SyncCore.Refresh.Entry.peerColors : SyncCore.Refresh.Entry) rfl (PULift.up "peerColors"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 38 (SyncCore.Refresh.Entry.peerProfileColors : SyncCore.Refresh.Entry) rfl (PULift.up "peerProfileColors"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 39 (SyncCore.Refresh.Entry.starGifts : SyncCore.Refresh.Entry) rfl (PULift.up "starGifts"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 40 (SyncCore.Refresh.Entry.savedMusicIds : SyncCore.Refresh.Entry) rfl (PULift.up "savedMusicIds"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 41 (SyncCore.Refresh.Entry.emojiGame : SyncCore.Refresh.Entry) rfl (PULift.up "emojiGame"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 42 (SyncCore.Refresh.Entry.cloudAITextStyles : SyncCore.Refresh.Entry) rfl (PULift.up "cloudAITextStyles"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 43 (SyncCore.Refresh.Entry.premiumPromo : SyncCore.Refresh.Entry) rfl (PULift.up "premiumPromo"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 44 (SyncCore.Refresh.Entry.autodownloadSettings : SyncCore.Refresh.Entry) rfl (PULift.up "autodownloadSettings"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 45 (SyncCore.Refresh.Entry.webBrowserSettings : SyncCore.Refresh.Entry) rfl (PULift.up "webBrowserSettings"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 46 (SyncCore.Refresh.Entry.chatThemes : SyncCore.Refresh.Entry) rfl (PULift.up "chatThemes"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 47 (SyncCore.Refresh.Entry.cloudTheme : SyncCore.Refresh.Entry) rfl (PULift.up "cloudTheme"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 48 (SyncCore.Refresh.Entry.transcriptionModels : SyncCore.Refresh.Entry) rfl (PULift.up "transcriptionModels"),
      dispatch (Args := SyncCore.Refresh.Entry.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Entry.ctorIdx)
        (@SyncCore.Refresh.Entry.ctorElim (motive := fun _ => String)) 49 (SyncCore.Refresh.Entry.recentInlineBots : SyncCore.Refresh.Entry) rfl (PULift.up "recentInlineBots")]
  | ["default", "Refresh.Entry"] => return shows (@SyncCore.Refresh.instReprEntry).reprPrec [(@SyncCore.Refresh.instInhabitedEntry).default, @SyncCore.Refresh.instInhabitedEntry.default]
  | ["eq", "Refresh.Rule"] => return agree (table @SyncCore.Refresh.instDecidableEqRule (allRefreshRule n) (allRefreshRule m)) [tableAgain @SyncCore.Refresh.instDecidableEqRule.decEq (allRefreshRule n) (allRefreshRule m)]
  | ["repr", "Refresh.Rule"] => let xs := printedRefreshRule n; return agree (shows @SyncCore.Refresh.instReprRule.repr xs) [showsAt (@SyncCore.Refresh.instReprRule).reprPrec 0 xs]
  | ["argument", "Refresh.Rule"] => return showsAt @SyncCore.Refresh.instReprRule.repr 1024 (printedRefreshRule n)
  | ["default", "Refresh.Rule"] => return shows (@SyncCore.Refresh.instReprRule).reprPrec [(@SyncCore.Refresh.instInhabitedRule).default, @SyncCore.Refresh.instInhabitedRule.default]
  | ["eq", "Refresh.Input"] => return agree (table @SyncCore.Refresh.instDecidableEqInput (allRefreshInput n) (allRefreshInput m)) [tableAgain @SyncCore.Refresh.instDecidableEqInput.decEq (allRefreshInput n) (allRefreshInput m)]
  | ["repr", "Refresh.Input"] => let xs := printedRefreshInput n; return agree (shows @SyncCore.Refresh.instReprInput.repr xs) [showsAt (@SyncCore.Refresh.instReprInput).reprPrec 0 xs]
  | ["argument", "Refresh.Input"] => return showsAt @SyncCore.Refresh.instReprInput.repr 1024 (printedRefreshInput n)
  | ["match", "Refresh.Input"] => return String.intercalate "," [dispatch (Args := SyncCore.Refresh.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Input.ctorIdx)
        (@SyncCore.Refresh.Input.ctorElim (motive := fun _ => String)) 0 (SyncCore.Refresh.Input.launched true) rfl (PULift.up fun _ => "launched"),
      dispatch (Args := SyncCore.Refresh.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Input.ctorIdx)
        (@SyncCore.Refresh.Input.ctorElim (motive := fun _ => String)) 1 (SyncCore.Refresh.Input.due (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry)) rfl (PULift.up fun _ => "due"),
      dispatch (Args := SyncCore.Refresh.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Input.ctorIdx)
        (@SyncCore.Refresh.Input.ctorElim (motive := fun _ => String)) 2 (SyncCore.Refresh.Input.sessionReset : SyncCore.Refresh.Input) rfl (PULift.up "sessionReset"),
      dispatch (Args := SyncCore.Refresh.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Input.ctorIdx)
        (@SyncCore.Refresh.Input.ctorElim (motive := fun _ => String)) 3 (SyncCore.Refresh.Input.held true) rfl (PULift.up fun _ => "held"),
      dispatch (Args := SyncCore.Refresh.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Input.ctorIdx)
        (@SyncCore.Refresh.Input.ctorElim (motive := fun _ => String)) 4 (SyncCore.Refresh.Input.answered (SyncCore.Token.mk n) (some (n+1))) rfl (PULift.up fun _ _ => "answered"),
      dispatch (Args := SyncCore.Refresh.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Input.ctorIdx)
        (@SyncCore.Refresh.Input.ctorElim (motive := fun _ => String)) 5 (SyncCore.Refresh.Input.failed (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "failed"),
      dispatch (Args := SyncCore.Refresh.Input.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Input.ctorIdx)
        (@SyncCore.Refresh.Input.ctorElim (motive := fun _ => String)) 6 (SyncCore.Refresh.Input.timerFired (SyncCore.Token.mk n)) rfl (PULift.up fun _ => "timerFired")]
  | ["default", "Refresh.Input"] => return shows (@SyncCore.Refresh.instReprInput).reprPrec [(@SyncCore.Refresh.instInhabitedInput).default, @SyncCore.Refresh.instInhabitedInput.default]
  | ["eq", "Refresh.Effect"] => return agree (table @SyncCore.Refresh.instDecidableEqEffect (allRefreshEffect n) (allRefreshEffect m)) [tableAgain @SyncCore.Refresh.instDecidableEqEffect.decEq (allRefreshEffect n) (allRefreshEffect m)]
  | ["repr", "Refresh.Effect"] => let xs := printedRefreshEffect n; return agree (shows @SyncCore.Refresh.instReprEffect.repr xs) [showsAt (@SyncCore.Refresh.instReprEffect).reprPrec 0 xs]
  | ["argument", "Refresh.Effect"] => return showsAt @SyncCore.Refresh.instReprEffect.repr 1024 (printedRefreshEffect n)
  | ["match", "Refresh.Effect"] => return String.intercalate "," [dispatch (Args := SyncCore.Refresh.Effect.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Effect.ctorIdx)
        (@SyncCore.Refresh.Effect.ctorElim (motive := fun _ => String)) 0 (SyncCore.Refresh.Effect.send (SyncCore.Token.mk n) (SyncCore.Refresh.Entry.appConfiguration : SyncCore.Refresh.Entry) true) rfl (PULift.up fun _ _ _ => "send"),
      dispatch (Args := SyncCore.Refresh.Effect.ctorElimType (motive := fun _ => String)) (tag := SyncCore.Refresh.Effect.ctorIdx)
        (@SyncCore.Refresh.Effect.ctorElim (motive := fun _ => String)) 1 (SyncCore.Refresh.Effect.startTimer (SyncCore.Token.mk n) (n+1)) rfl (PULift.up fun _ _ => "startTimer")]
  | ["default", "Refresh.Effect"] => return shows (@SyncCore.Refresh.instReprEffect).reprPrec [(@SyncCore.Refresh.instInhabitedEffect).default, @SyncCore.Refresh.instInhabitedEffect.default]
  | ["eq", "Refresh.EntryState"] => return agree (table @SyncCore.Refresh.instDecidableEqEntryState (allRefreshEntryState n) (allRefreshEntryState m)) [tableAgain @SyncCore.Refresh.instDecidableEqEntryState.decEq (allRefreshEntryState n) (allRefreshEntryState m)]
  | ["repr", "Refresh.EntryState"] => let xs := printedRefreshEntryState n; return agree (shows @SyncCore.Refresh.instReprEntryState.repr xs) [showsAt (@SyncCore.Refresh.instReprEntryState).reprPrec 0 xs]
  | ["argument", "Refresh.EntryState"] => return showsAt @SyncCore.Refresh.instReprEntryState.repr 1024 (printedRefreshEntryState n)
  | ["default", "Refresh.EntryState"] => return shows (@SyncCore.Refresh.instReprEntryState).reprPrec [(@SyncCore.Refresh.instInhabitedEntryState).default, @SyncCore.Refresh.instInhabitedEntryState.default]
  | ["eq", "Refresh.State"] => return agree (table @SyncCore.Refresh.instDecidableEqState (allRefreshState n) (allRefreshState m)) [tableAgain @SyncCore.Refresh.instDecidableEqState.decEq (allRefreshState n) (allRefreshState m)]
  | ["repr", "Refresh.State"] => let xs := printedRefreshState n; return agree (shows @SyncCore.Refresh.instReprState.repr xs) [showsAt (@SyncCore.Refresh.instReprState).reprPrec 0 xs]
  | ["argument", "Refresh.State"] => return showsAt @SyncCore.Refresh.instReprState.repr 1024 (printedRefreshState n)
  | ["default", "Refresh.State"] => return shows (@SyncCore.Refresh.instReprState).reprPrec [(@SyncCore.Refresh.instInhabitedState).default, @SyncCore.Refresh.instInhabitedState.default]
  | ["eq", "Refresh.Stepped"] => return agree (table @SyncCore.Refresh.instDecidableEqStepped (allRefreshStepped n) (allRefreshStepped m)) [tableAgain @SyncCore.Refresh.instDecidableEqStepped.decEq (allRefreshStepped n) (allRefreshStepped m)]
  | ["repr", "Refresh.Stepped"] => let xs := printedRefreshStepped n; return agree (shows @SyncCore.Refresh.instReprStepped.repr xs) [showsAt (@SyncCore.Refresh.instReprStepped).reprPrec 0 xs]
  | ["argument", "Refresh.Stepped"] => return showsAt @SyncCore.Refresh.instReprStepped.repr 1024 (printedRefreshStepped n)
  | ["default", "Refresh.Stepped"] => return shows (@SyncCore.Refresh.instReprStepped).reprPrec [(@SyncCore.Refresh.instInhabitedStepped).default, @SyncCore.Refresh.instInhabitedStepped.default]
  | _ => none

private def observe (arg : String) : Option String :=
  match arg.splitOn ":" with
  | [kind, name, first, second] => do observeTypes kind name (← first.toNat?) (← second.toNat?)
  | _ => observeCase arg

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
