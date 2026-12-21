import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// What the refresh machine's executors need from the account that the state manager does not have (launch sync time,
/// Part 4): app configuration's `confirmed` (the server keys every account shares), whether the transcription models and
/// the chat themes are asked for (neither on a test DC), the account manager (the app-wide settings some entries store),
/// and the event hub's writers for what is kept in memory only (terms of service, the app update notice, contacts'
/// birthdays). `AccountTaskManager` hands it over for the main app; until it does, the core runs no refresh.
/// `entries`: the entries refreshed; any other answers at once with no request (nil: all). A test or the truth server
/// names the ones it scripts, since an unscripted request is never answered.
final class SyncCoreRefreshEnvironment {
    let appConfigurationConfirmed: ((AppConfiguration) -> Signal<Void, NoError>)?
    let transcriptionModelsEnabled: Bool
    let chatThemesEnabled: Bool
    let accountManager: AccountManager<TelegramAccountManagerTypes>?
    let termsOfServiceUpdated: (TermsOfServiceUpdate?) -> Void
    let appUpdateInfoUpdated: (AppUpdateInfo?) -> Void
    let contactBirthdaysUpdated: ([EnginePeer.Id: TelegramBirthday]) -> Void
    let entries: Set<SyncCoreRefreshEntry>?

    init(
        appConfigurationConfirmed: ((AppConfiguration) -> Signal<Void, NoError>)?,
        transcriptionModelsEnabled: Bool,
        chatThemesEnabled: Bool = false,
        accountManager: AccountManager<TelegramAccountManagerTypes>? = nil,
        termsOfServiceUpdated: @escaping (TermsOfServiceUpdate?) -> Void = { _ in },
        appUpdateInfoUpdated: @escaping (AppUpdateInfo?) -> Void = { _ in },
        contactBirthdaysUpdated: @escaping ([EnginePeer.Id: TelegramBirthday]) -> Void = { _ in },
        entries: Set<SyncCoreRefreshEntry>? = nil
    ) {
        self.appConfigurationConfirmed = appConfigurationConfirmed
        self.transcriptionModelsEnabled = transcriptionModelsEnabled
        self.chatThemesEnabled = chatThemesEnabled
        self.accountManager = accountManager
        self.termsOfServiceUpdated = termsOfServiceUpdated
        self.appUpdateInfoUpdated = appUpdateInfoUpdated
        self.contactBirthdaysUpdated = contactBirthdaysUpdated
        self.entries = entries
    }
}

/// The refresh entries `updates` make due: `updateAttachMenuBots` the attach-menu bots, `updateConfig` the app
/// configuration and the promo data, and the change pushes that carry nothing but the change (`updateSavedRingtones`,
/// `updateRecentEmojiStatuses`, `updateRecentReactions`, `updateAiComposeTones`) their lists. Read where the host
/// receives them (every pushed group, every difference answer), so a group the account machine drops (one arriving in a
/// gap wait, Q5) or queues behind a catch-up still triggers them: a difference carries no pts-less update, so a trigger
/// dropped with its group would wait for the next launch or period.
func syncCoreRefreshTriggers(_ updates: [Api.Update]) -> [SyncCoreRefreshEntry] {
    var result: [SyncCoreRefreshEntry] = []
    for update in updates {
        let entries: [SyncCoreRefreshEntry]
        switch update {
        case .updateAttachMenuBots:
            entries = [.attachMenuBots]
        case .updateConfig:
            entries = [.appConfiguration, .promoData]
        case .updateSavedRingtones:
            entries = [.notificationSounds]
        case .updateRecentEmojiStatuses:
            entries = [.recentStatusEmoji]
        case .updateRecentReactions:
            entries = [.recentReactions]
        case .updateAiComposeTones:
            entries = [.cloudAITextStyles]
        default:
            continue
        }
        for entry in entries where !result.contains(entry) {
            result.append(entry)
        }
    }
    return result
}

/// The other updates of a getDifference answer (a slice's or the final one's).
func syncCoreRefreshDifferenceUpdates(_ difference: Api.updates.Difference) -> [Api.Update] {
    switch difference {
    case let .difference(data):
        return data.otherUpdates
    case let .differenceSlice(data):
        return data.otherUpdates
    case .differenceEmpty, .differenceTooLong:
        return []
    }
}

/// A refresh's outcome as the machine's input: a definite refusal ends the round as an answer does (the entry's period
/// runs on); only a transient failure is retried after the backoff.
func syncCoreRefreshInput(token: SyncCoreToken, outcome: RefreshOutcome) -> SyncCoreRefreshInput {
    switch outcome {
    case let .answered(nextMillis):
        return .answered(token: token, next: nextMillis.map { UInt64(clamping: max(0, $0)) })
    case .refused:
        return .answered(token: token, next: nil)
    case .failed:
        return .failed(token: token)
    }
}

extension AccountStateManager.Impl {
    /// `send`: the entry's one-shot refresh (`synchronize…Once`), its outcome fed back on the queue once. A signal that
    /// ends without one is a failure, so the entry's slot is freed and it is retried. What runs on after the outcome is
    /// the host's until the signal ends (`refreshTailEnded`), so its teardown ends it.
    func syncCoreRefreshSend(_ host: any SyncCoreHosting, token: SyncCoreToken, entry: SyncCoreRefreshEntry, sendsHash: Bool) {
        let queue = self.queue
        let signal = syncCoreRefreshPass(entry: entry, sendsHash: sendsHash, postbox: self.postbox, network: self.network, accountPeerId: self.accountPeerId, environment: self.refreshEnvironment, transcriptionModelsSchedule: self.transcriptionModelsSchedule)
        let reported = Atomic<Bool>(value: false)
        host.refreshInFlight(token).set(signal.start(next: { [weak host] outcome in
            if reported.swap(true) {
                return
            }
            queue.async {
                host?.feedRefresh(syncCoreRefreshInput(token: token, outcome: outcome))
            }
        }, completed: { [weak host] in
            let unreported = !reported.swap(true)
            queue.async {
                if unreported {
                    host?.feedRefresh(.failed(token: token))
                }
                host?.refreshTailEnded(token)
            }
        }))
    }
}

/// An entry's single pass (its `synchronize…Once`), as the executor runs it. An entry outside the environment's `entries`,
/// or one whose environment input is missing (no account manager), answers at once with no request.
func syncCoreRefreshPass(entry: SyncCoreRefreshEntry, sendsHash: Bool, postbox: Postbox, network: Network, accountPeerId: PeerId, environment: SyncCoreRefreshEnvironment?, transcriptionModelsSchedule: TranscriptionModelsSchedule) -> Signal<RefreshOutcome, NoError> {
    if let entries = environment?.entries, !entries.contains(entry) {
        return .single(.answered(nextMillis: nil))
    }
    let nothing: Signal<RefreshOutcome, NoError> = .single(.answered(nextMillis: nil))
    switch entry {
    case .appConfiguration:
        return updateAppConfigurationOnceReporting(postbox: postbox, network: network, sendsHash: sendsHash, confirmed: environment?.appConfigurationConfirmed)
    case .termsOfService:
        let apply = environment?.termsOfServiceUpdated ?? { _ in }
        return synchronizeTermsOfServiceOnce(network: network, apply: apply)
    case .appUpdate:
        let apply = environment?.appUpdateInfoUpdated ?? { _ in }
        return synchronizeAppUpdateInfoOnce(network: network, apply: apply)
    case .promoData:
        return synchronizePromoDataOnce(accountPeerId: accountPeerId, postbox: postbox, network: network)
    case .contactBirthdays:
        let apply = environment?.contactBirthdaysUpdated ?? { _ in }
        return synchronizeContactBirthdaysOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, apply: apply)
    case .globalNotificationSettings:
        return synchronizeGlobalNotificationSettingsOnce(postbox: postbox, network: network)
    case .archiveStats:
        return synchronizeArchiveStatsOnce(postbox: postbox, network: network)
    case .suggestedChatListFilters:
        return synchronizeSuggestedChatListFiltersOnce(postbox: postbox, network: network)
    case .joinedCommunities:
        return synchronizeJoinedCommunitiesOnce(postbox: postbox, network: network, accountPeerId: accountPeerId)
    case .availableReactions:
        return synchronizeAvailableReactionsOnce(postbox: postbox, network: network, sendsHash: sendsHash)
    case .attachMenuBots:
        return synchronizeAttachMenuBotsOnce(accountPeerId: accountPeerId, postbox: postbox, network: network, force: !sendsHash)
    case .messageEffects:
        return synchronizeMessageEffectsOnce(postbox: postbox, network: network, sendsHash: sendsHash)
    case .recentReactions:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .recentReactions, sendsHash: sendsHash)
    case .topReactions:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .topReactions, sendsHash: sendsHash)
    case .defaultTagReactions:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .defaultTagReactions, sendsHash: sendsHash)
    case .recentStatusEmoji:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .recentStatusEmoji, sendsHash: sendsHash)
    case .featuredStatusEmoji:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .featuredStatusEmoji, sendsHash: sendsHash)
    case .featuredChannelStatusEmoji:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .featuredChannelStatusEmoji, sendsHash: sendsHash)
    case .uniqueStarGifts:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .uniqueStarGifts, sendsHash: sendsHash)
    case .profilePhotoEmoji:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .profilePhotoEmoji, sendsHash: sendsHash)
    case .groupPhotoEmoji:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .groupPhotoEmoji, sendsHash: sendsHash)
    case .backgroundIconEmoji:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .backgroundIconEmoji, sendsHash: sendsHash)
    case .disabledChannelStatusEmoji:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .disabledChannelStatusEmoji, sendsHash: sendsHash)
    case .greetingStickers:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .greetingStickers, sendsHash: sendsHash)
    case .premiumStickers:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .premiumStickers, sendsHash: sendsHash)
    case .allPremiumStickers:
        return synchronizeOrderedListOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, list: .allPremiumStickers, sendsHash: sendsHash)
    case .animatedEmoji:
        return synchronizeStickerSetOnce(postbox: postbox, network: network, set: .animatedEmoji, sendsHash: sendsHash)
    case .animatedEmojiAnimations:
        return synchronizeStickerSetOnce(postbox: postbox, network: network, set: .animatedEmojiAnimations, sendsHash: sendsHash)
    case .genericEmojiEffects:
        return synchronizeStickerSetOnce(postbox: postbox, network: network, set: .genericEmojiEffects, sendsHash: sendsHash)
    case .iconStatusEmoji:
        return synchronizeStickerSetOnce(postbox: postbox, network: network, set: .iconStatusEmoji, sendsHash: sendsHash)
    case .iconChannelStatusEmoji:
        return synchronizeStickerSetOnce(postbox: postbox, network: network, set: .iconChannelStatusEmoji, sendsHash: sendsHash)
    case .iconTopicEmoji:
        return synchronizeStickerSetOnce(postbox: postbox, network: network, set: .iconTopicEmoji, sendsHash: sendsHash)
    case .emojiGroups:
        return synchronizeEmojiSearchCategoriesOnce(postbox: postbox, network: network, kind: .emoji, sendsHash: sendsHash)
    case .emojiStatusGroups:
        return synchronizeEmojiSearchCategoriesOnce(postbox: postbox, network: network, kind: .status, sendsHash: sendsHash)
    case .emojiProfilePhotoGroups:
        return synchronizeEmojiSearchCategoriesOnce(postbox: postbox, network: network, kind: .avatar, sendsHash: sendsHash)
    case .emojiStickerGroups:
        return synchronizeEmojiSearchCategoriesOnce(postbox: postbox, network: network, kind: .combinedChatStickers, sendsHash: sendsHash)
    case .notificationSounds:
        return synchronizeNotificationSoundListOnce(postbox: postbox, network: network, sendsHash: sendsHash)
    case .peerColors:
        return synchronizePeerColorsOnce(postbox: postbox, network: network, scope: .replies, sendsHash: sendsHash)
    case .peerProfileColors:
        return synchronizePeerColorsOnce(postbox: postbox, network: network, scope: .profile, sendsHash: sendsHash)
    case .starGifts:
        return synchronizeStarGiftsOnce(postbox: postbox, network: network, accountPeerId: accountPeerId, sendsHash: sendsHash)
    case .savedMusicIds:
        return synchronizeSavedMusicIdsOnce(postbox: postbox, network: network)
    case .emojiGame:
        return synchronizeEmojiGameInfoOnce(postbox: postbox, network: network)
    case .cloudAITextStyles:
        return synchronizeCloudAITextStylesOnce(postbox: postbox, network: network, sendsHash: sendsHash)
    case .premiumPromo:
        return synchronizePremiumPromoOnce(accountPeerId: accountPeerId, postbox: postbox, network: network)
    case .autodownloadSettings:
        guard let accountManager = environment?.accountManager else {
            return nothing
        }
        return synchronizeAutodownloadSettingsOnce(accountManager: accountManager, network: network)
    case .webBrowserSettings:
        return synchronizeWebBrowserSettingsOnce(postbox: postbox, network: network, sendsHash: sendsHash)
    case .chatThemes:
        guard let accountManager = environment?.accountManager else {
            return nothing
        }
        return synchronizeChatThemesOnce(accountManager: accountManager, network: network, sendsHash: sendsHash, enabled: environment?.chatThemesEnabled ?? false)
    case .cloudTheme:
        guard let accountManager = environment?.accountManager else {
            return nothing
        }
        return synchronizeCloudThemeOnce(accountManager: accountManager, postbox: postbox, network: network)
    case .transcriptionModels:
        return synchronizeTranscriptionModelsOnce(postbox: postbox, network: network, schedule: transcriptionModelsSchedule, enabled: environment?.transcriptionModelsEnabled ?? false)
    case .recentInlineBots:
        return synchronizeRecentlyUsedInlineBotsOnce(postbox: postbox, network: network, accountPeerId: accountPeerId)
    }
}
