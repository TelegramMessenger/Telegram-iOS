import SyncCore.Types

/-!
The refresh machine's boundary (launch sync time, Part 4; `docs/superpowers/specs/2026-11-23-launch-sync-time-design.md`
§5). Pull syncs that `AccountTaskManager` ran from the first idle on, on the core path: each entry is a request whose
answer the host stores (a list, a configuration, a schedule), refreshed at the launch, on its rule's period or the
executor's schedule, on a change push, a session reset (for an entry whose change push carries no pts, which a lost
session loses), or a named state event. Every entry is background: held while any catch-up runs (the priority machine's
hold, fed as `held`), at most `cap` in flight within their lease (a request out for `leaseMillis` frees its slot and
runs on: Part 4e), one per entry; a failure retries after `Account.retryDelay`, never giving up. Part 4a's five entries,
one per rule shape, and Part 4b's: every other pull sync of the launch batch.
-/

namespace SyncCore.Refresh

/-- The pull syncs on the machine, in send order. -/
inductive Entry where
  /-- `help.getAppConfig` with the stored hash, hourly and on `updateConfig`. -/
  | appConfiguration
  /-- `help.getTermsOfServiceUpdate` (kept in memory only: fetched every launch), hourly. -/
  | termsOfService
  /-- `help.getAppUpdate` (in memory only), every 12 h. -/
  | appUpdate
  /-- `help.getPromoData`, every 10 min, on `updateConfig` and on a proxy change. -/
  | promoData
  /-- `contacts.getBirthdays` (in memory only), every 8 h. -/
  | contactBirthdays
  /-- The five global notification settings requests, only when the account stores none; at the launch only. -/
  | globalNotificationSettings
  /-- `messages.getPeerDialogs` of each flagged chat-list group with holes; at the launch and when a group is
  flagged. -/
  | archiveStats
  /-- `messages.getSuggestedDialogFilters`, at the launch only. -/
  | suggestedChatListFilters
  /-- `communities.getJoinedCommunities`, at the launch only. -/
  | joinedCommunities
  /-- `messages.getAvailableReactions` with the stored hash, hourly. -/
  | availableReactions
  /-- `messages.getAttachMenuBots`, hash 0 (a removed bot keeps the stored hash), every 2 h, on `updateAttachMenuBots`
  and on a session reset (that push carries no pts). -/
  | attachMenuBots
  /-- `messages.getAvailableEffects` with the stored hash, hourly. -/
  | messageEffects
  /-- `messages.getRecentReactions` with the ids hash, every 3 h, on `updateRecentReactions` and a session reset. -/
  | recentReactions
  /-- `messages.getTopReactions` with the ids hash, every 3 h and on a premium change. -/
  | topReactions
  /-- `messages.getDefaultTagReactions` with the ids hash, every 3 h. -/
  | defaultTagReactions
  /-- `account.getRecentEmojiStatuses` with the ids hash, every 3 h, on `updateRecentEmojiStatuses` and a session
  reset. -/
  | recentStatusEmoji
  /-- `account.getDefaultEmojiStatuses` with the ids hash, every 3 h. -/
  | featuredStatusEmoji
  /-- `account.getChannelDefaultEmojiStatuses` with the ids hash, every 3 h. -/
  | featuredChannelStatusEmoji
  /-- `account.getCollectibleEmojiStatuses` with the ids hash, hourly. -/
  | uniqueStarGifts
  /-- `account.getDefaultProfilePhotoEmojis` with the ids hash, every 3 h. -/
  | profilePhotoEmoji
  /-- `account.getDefaultGroupPhotoEmojis` with the ids hash, every 3 h. -/
  | groupPhotoEmoji
  /-- `account.getDefaultBackgroundEmojis` with the ids hash, every 3 h. -/
  | backgroundIconEmoji
  /-- `account.getChannelRestrictedStatusEmojis` with the ids hash, every 3 h. -/
  | disabledChannelStatusEmoji
  /-- `messages.getStickers` (greeting) with the ids hash, every 3 h. -/
  | greetingStickers
  /-- `messages.getStickers` (premium) with the ids hash, every 3 h. -/
  | premiumStickers
  /-- `messages.getStickers` (all premium) with the ids hash, every 3 h. -/
  | allPremiumStickers
  /-- `messages.getStickerSet` (animated emoji) with the stored pack hash, every 2 h. -/
  | animatedEmoji
  /-- `messages.getStickerSet` (animated emoji animations) with the stored pack hash, every 2 h. -/
  | animatedEmojiAnimations
  /-- `messages.getStickerSet` (generic emoji effects) with the stored pack hash, every 2 h. -/
  | genericEmojiEffects
  /-- `messages.getStickerSet` (default status icons) with the stored pack hash, at the launch only. -/
  | iconStatusEmoji
  /-- `messages.getStickerSet` (default channel status icons) with the stored pack hash, at the launch only. -/
  | iconChannelStatusEmoji
  /-- `messages.getStickerSet` (default topic icons) with the stored pack hash, at the launch only. -/
  | iconTopicEmoji
  /-- `messages.getEmojiGroups` with the stored hash, hourly. -/
  | emojiGroups
  /-- `messages.getEmojiStatusGroups` with the stored hash, hourly. -/
  | emojiStatusGroups
  /-- `messages.getEmojiProfilePhotoGroups` with the stored hash, hourly. -/
  | emojiProfilePhotoGroups
  /-- `messages.getEmojiStickerGroups` with the stored hash, hourly. -/
  | emojiStickerGroups
  /-- `account.getSavedRingtones` with the stored hash, hourly, on `updateSavedRingtones` and a session reset. -/
  | notificationSounds
  /-- `help.getPeerColors` with the stored hash, every 2 h. -/
  | peerColors
  /-- `help.getPeerProfileColors` with the stored hash, every 2 h. -/
  | peerProfileColors
  /-- `payments.getStarGifts` with the stored hash, hourly. -/
  | starGifts
  /-- `account.getSavedMusicIds`, hash 0 (the list keeps no hash), every 30 min. -/
  | savedMusicIds
  /-- `messages.getEmojiGameInfo`, hourly and on a session reset (its push carries the value, no pts). -/
  | emojiGame
  /-- `aicompose.getTones` with the stored hash, hourly, on `updateAiComposeTones` and a session reset. -/
  | cloudAITextStyles
  /-- `help.getPremiumPromo`, every 10 h. -/
  | premiumPromo
  /-- `account.getAutoDownloadSettings`, hourly. -/
  | autodownloadSettings
  /-- `account.getWebBrowserSettings` with the stored hash, hourly and on a session reset (its pushes carry the
  value, no pts). -/
  | webBrowserSettings
  /-- `account.getChatThemes` with the stored hash, hourly (nothing on a test DC). -/
  | chatThemes
  /-- `account.getTheme` for the selected cloud theme (nothing without one), hourly and on a session reset. -/
  | cloudTheme
  /-- `messages.getTranscriptionModels`, on the executor's schedule (the stored list's age) and on a refresh request. -/
  | transcriptionModels
  /-- `contacts.getTopPeers` (inline bots), hash 0 (a not-modified answer would clear the list), at the launch only. -/
  | recentInlineBots
  deriving DecidableEq, Repr, Inhabited

/-- An entry's rule: its period in milliseconds (none: the launch and its triggers only, or the executor's schedule),
whether a change push without a pts signals it (so a session reset makes it due), and whether its request sends the
stored hash. -/
structure Rule where
  period : Option Nat
  pushSignalled : Bool
  sendsHash : Bool
  deriving DecidableEq, Repr, Inhabited

def Entry.rule : Entry → Rule
  | .appConfiguration => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .termsOfService => { period := some 3600000, pushSignalled := false, sendsHash := false }
  | .appUpdate => { period := some 43200000, pushSignalled := false, sendsHash := false }
  | .promoData => { period := some 600000, pushSignalled := false, sendsHash := false }
  | .contactBirthdays => { period := some 28800000, pushSignalled := false, sendsHash := false }
  | .globalNotificationSettings => { period := none, pushSignalled := false, sendsHash := false }
  | .archiveStats => { period := none, pushSignalled := false, sendsHash := false }
  | .suggestedChatListFilters => { period := none, pushSignalled := false, sendsHash := false }
  | .joinedCommunities => { period := none, pushSignalled := false, sendsHash := false }
  | .availableReactions => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .attachMenuBots => { period := some 7200000, pushSignalled := true, sendsHash := false }
  | .messageEffects => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .recentReactions => { period := some 10800000, pushSignalled := true, sendsHash := true }
  | .topReactions => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .defaultTagReactions => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .recentStatusEmoji => { period := some 10800000, pushSignalled := true, sendsHash := true }
  | .featuredStatusEmoji => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .featuredChannelStatusEmoji => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .uniqueStarGifts => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .profilePhotoEmoji => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .groupPhotoEmoji => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .backgroundIconEmoji => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .disabledChannelStatusEmoji => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .greetingStickers => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .premiumStickers => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .allPremiumStickers => { period := some 10800000, pushSignalled := false, sendsHash := true }
  | .animatedEmoji => { period := some 7200000, pushSignalled := false, sendsHash := true }
  | .animatedEmojiAnimations => { period := some 7200000, pushSignalled := false, sendsHash := true }
  | .genericEmojiEffects => { period := some 7200000, pushSignalled := false, sendsHash := true }
  | .iconStatusEmoji => { period := none, pushSignalled := false, sendsHash := true }
  | .iconChannelStatusEmoji => { period := none, pushSignalled := false, sendsHash := true }
  | .iconTopicEmoji => { period := none, pushSignalled := false, sendsHash := true }
  | .emojiGroups => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .emojiStatusGroups => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .emojiProfilePhotoGroups => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .emojiStickerGroups => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .notificationSounds => { period := some 3600000, pushSignalled := true, sendsHash := true }
  | .peerColors => { period := some 7200000, pushSignalled := false, sendsHash := true }
  | .peerProfileColors => { period := some 7200000, pushSignalled := false, sendsHash := true }
  | .starGifts => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .savedMusicIds => { period := some 1800000, pushSignalled := false, sendsHash := false }
  | .emojiGame => { period := some 3600000, pushSignalled := true, sendsHash := false }
  | .cloudAITextStyles => { period := some 3600000, pushSignalled := true, sendsHash := true }
  | .premiumPromo => { period := some 36000000, pushSignalled := false, sendsHash := false }
  | .autodownloadSettings => { period := some 3600000, pushSignalled := false, sendsHash := false }
  | .webBrowserSettings => { period := some 3600000, pushSignalled := true, sendsHash := true }
  | .chatThemes => { period := some 3600000, pushSignalled := false, sendsHash := true }
  | .cloudTheme => { period := some 3600000, pushSignalled := true, sendsHash := false }
  | .transcriptionModels => { period := none, pushSignalled := false, sendsHash := false }
  | .recentInlineBots => { period := none, pushSignalled := false, sendsHash := false }

/-- Every entry, in the order a release sends them. -/
def Entry.all : List Entry :=
  [.appConfiguration, .termsOfService, .appUpdate, .promoData, .contactBirthdays, .globalNotificationSettings,
   .archiveStats, .suggestedChatListFilters, .joinedCommunities, .availableReactions, .attachMenuBots,
   .messageEffects, .recentReactions, .topReactions, .defaultTagReactions, .recentStatusEmoji, .featuredStatusEmoji,
   .featuredChannelStatusEmoji, .uniqueStarGifts, .profilePhotoEmoji, .groupPhotoEmoji, .backgroundIconEmoji,
   .disabledChannelStatusEmoji, .greetingStickers, .premiumStickers, .allPremiumStickers, .animatedEmoji,
   .animatedEmojiAnimations, .genericEmojiEffects, .iconStatusEmoji, .iconChannelStatusEmoji, .iconTopicEmoji,
   .emojiGroups, .emojiStatusGroups, .emojiProfilePhotoGroups, .emojiStickerGroups, .notificationSounds, .peerColors,
   .peerProfileColors, .starGifts, .savedMusicIds, .emojiGame, .cloudAITextStyles, .premiumPromo,
   .autodownloadSettings, .webBrowserSettings, .chatThemes, .cloudTheme, .transcriptionModels, .recentInlineBots]

inductive Input where
  /-- The core launched (the main app, once its stored state is known); `held`: a catch-up runs. Every entry is due. -/
  | launched (held : Bool)
  /-- A trigger: a change push, a state event, a refresh request. -/
  | due (entry : Entry)
  /-- A session reset, covered or not: every push-signalled entry is due. -/
  | sessionReset
  /-- The priority machine held (a catch-up started) or released. -/
  | held (on : Bool)
  /-- The entry's request was answered and stored; `next`: the executor's wait until the next refresh, replacing the
  rule's period. -/
  | answered (token : Token) (next : Option Nat)
  /-- The request failed (a transient error): retried after the backoff. -/
  | failed (token : Token)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect where
  /-- Run the entry's request and store its answer; `sendsHash` per its rule. -/
  | send (token : Token) (entry : Entry) (sendsHash : Bool)
  | startTimer (token : Token) (millis : Nat)
  deriving DecidableEq, Repr, Inhabited

def Effect.isSend : Effect → Bool
  | .send .. => true
  | .startTimer .. => false

end SyncCore.Refresh
