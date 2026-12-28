#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let refreshEntries: [SyncCoreRefreshEntry] = [
    .appConfiguration, .termsOfService, .appUpdate, .promoData, .contactBirthdays, .globalNotificationSettings, .archiveStats,
    .suggestedChatListFilters, .joinedCommunities, .availableReactions, .attachMenuBots, .messageEffects, .recentReactions,
    .topReactions, .defaultTagReactions, .recentStatusEmoji, .featuredStatusEmoji, .featuredChannelStatusEmoji, .uniqueStarGifts,
    .profilePhotoEmoji, .groupPhotoEmoji, .backgroundIconEmoji, .disabledChannelStatusEmoji, .greetingStickers, .premiumStickers,
    .allPremiumStickers, .animatedEmoji, .animatedEmojiAnimations, .genericEmojiEffects, .iconStatusEmoji,
    .iconChannelStatusEmoji, .iconTopicEmoji, .emojiGroups, .emojiStatusGroups, .emojiProfilePhotoGroups, .emojiStickerGroups,
    .notificationSounds, .peerColors, .peerProfileColors, .starGifts, .savedMusicIds, .emojiGame, .cloudAITextStyles,
    .premiumPromo, .autodownloadSettings, .webBrowserSettings, .chatThemes, .cloudTheme, .transcriptionModels, .recentInlineBots
]

private func refreshEntry(_ name: Any) -> SyncCoreRefreshEntry {
    refreshEntries.first { "\($0)" == name as! String }!
}

private func refreshEnvironment(_ driver: CoreExecDriver, _ value: Any) -> SyncCoreRefreshEnvironment? {
    guard let options = value as? [String: Any] else {
        return nil
    }
    return SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: options["transcription"] != nil, chatThemesEnabled: options["themes"] != nil, accountManager: options["accountManager"] != nil ? driver.accountManager : nil, entries: (options["entries"] as? [Any]).map { Set($0.map(refreshEntry)) })
}

private func describeOutcome(_ outcome: RefreshOutcome) -> String {
    switch outcome {
    case let .answered(nextMillis):
        return "answered:\(nextMillis.map { "\($0)" } ?? "nil")"
    case .refused:
        return "refused"
    case .failed:
        return "failed"
    }
}

private func refreshPass(_ driver: CoreExecDriver, _ action: [Any]) throws {
    let methods = action[4] as! [String]
    let before = methods.map { driver.engine.payloads($0).count }
    let outcome = Atomic<String?>(value: nil)
    let disposable = syncCoreRefreshPass(entry: refreshEntry(action[1]), sendsHash: action[2] as! Bool, postbox: driver.account.postbox, network: driver.network, accountPeerId: driver.account.peerId, environment: refreshEnvironment(driver, action[3]), transcriptionModelsSchedule: TranscriptionModelsSchedule()).start(next: { value in
        let _ = outcome.modify { $0 ?? describeOutcome(value) }
    })
    defer { disposable.dispose() }
    try driver.wait("refresh \(action[1])") { outcome.with { $0 } != nil }
    var sent: [String: Any] = [:]
    for (method, count) in zip(methods, before) {
        sent[method] = driver.engine.payloads(method).dropFirst(count).map { $0.map { Int($0) } }
    }
    driver.observations.append([outcome.with { $0 }!, sent] as [Any])
}

private func updateName(_ update: Api.Update) -> String {
    let text = "\(update)"
    return String(text.prefix { $0 != "(" })
}

private func refreshUpdate(_ name: String) -> Api.Update {
    switch name {
    case "updateAttachMenuBots":
        return .updateAttachMenuBots
    case "updateConfig":
        return .updateConfig
    case "updateSavedRingtones":
        return .updateSavedRingtones
    case "updateRecentEmojiStatuses":
        return .updateRecentEmojiStatuses
    case "updateRecentReactions":
        return .updateRecentReactions
    case "updateAiComposeTones":
        return .updateAiComposeTones
    default:
        return .updateLangPackTooLong(.init(langCode: "en"))
    }
}

private func performRefreshOp(_ driver: CoreExecDriver, _ action: [Any]) throws -> Bool {
    switch action[0] as! String {
    case "refreshPass":
        try refreshPass(driver, action)
    case "refreshTriggers":
        driver.observations.append(syncCoreRefreshTriggers((action[1] as! [String]).map(refreshUpdate)).map { "\($0)" })
    case "refreshDifference":
        guard let difference = Api.parse(Buffer(data: coreExecBytes(action[1]))) as? Api.updates.Difference else {
            throw CocoaError(.coderReadCorrupt)
        }
        driver.observations.append(syncCoreRefreshDifferenceUpdates(difference).map(updateName))
    case "refreshInput":
        let outcome: RefreshOutcome
        switch action[1] as! String {
        case "answered":
            outcome = .answered(nextMillis: action[2] as? Int)
        case "refused":
            outcome = .refused
        default:
            outcome = .failed
        }
        switch syncCoreRefreshInput(token: SyncCoreToken(n: 7), outcome: outcome) {
        case let .answered(token, next):
            driver.observations.append(["answered", Int(token.n), next.map { Int($0) as Any } ?? NSNull()] as [Any])
        case let .failed(token):
            driver.observations.append(["failed", Int(token.n)] as [Any])
        default:
            driver.observations.append(["other"])
        }
    case "refreshEnvironment":
        driver.manager!.setRefreshEnvironment(refreshEnvironment(driver, action[1])!)
    case "refreshDue":
        driver.manager!.refreshDue(refreshEntry(action[1]))
    default:
        return false
    }
    return true
}

func observeLinkedCoreExecRefresh(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try runLinkedCoreExec(input, host: host, extra: performRefreshOp)
}
#endif
