#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Items = TelegramEngine.EngineData.Item.Configuration

private struct Note: Codable {
    let text: String
}

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int32 {
    (value as! NSNumber).int32Value
}

private func limits(_ value: EngineConfiguration.Limits) -> Any {
    [value.maxGroupMemberCount, value.maxSupergroupMemberCount, value.maxMessageForwardBatchSize, value.maxRecentStickerCount,
        value.maxMessageEditingInterval, value.canRemoveIncomingMessagesInPrivateChats, value.maxMessageRevokeInterval,
        value.maxMessageRevokeIntervalInPrivateChats] as [Any]
}

private func userLimits(_ value: EngineConfiguration.UserLimits) -> Any {
    [value.maxPinnedChatCount, value.maxPinnedSavedChatCount, value.maxArchivedPinnedChatCount, value.maxChannelsCount,
        value.maxPublicLinksCount, value.maxSavedGifCount, value.maxFavedStickerCount, value.maxFoldersCount, value.maxFolderChatsCount,
        value.maxCaptionLength, value.maxUploadFileParts, value.maxAboutLength, value.maxAnimatedEmojisInText, value.maxReactionsPerMessage,
        value.maxSharedFolderInviteLinks, value.maxSharedFolderJoin, value.maxStoryCaptionLength, value.maxExpiringStoriesCount,
        value.maxStoriesWeeklyCount, value.maxStoriesMonthlyCount, value.maxStoriesSuggestedReactions, value.maxStoriesLinksCount,
        value.maxGiveawayChannelsCount, value.maxGiveawayCountriesCount, value.maxGiveawayPeriodSeconds,
        value.maxChannelRecommendationsCount, value.maxConferenceParticipantCount, value.maxBotsCreated, value.maxOwnedAITextStyles,
        value.maxMessageLength]
}

private func scope(_ name: String) -> PeerColorsScope {
    name == "replies" ? .replies : .profile
}

private func preferenceKey(_ value: Int32) -> ValueBoxKey {
    let key = ValueBoxKey(length: 4)
    key.setInt32(0, value: value)
    return key
}

private func store(_ name: String, _ value: Any, transaction: Transaction) {
    func set<T: Codable>(_ key: ValueBoxKey, _ value: T) {
        transaction.setPreferencesEntry(key: key, value: PreferencesEntry(value))
    }
    let row = value as? [Any] ?? []
    switch name {
    case "app": set(PreferencesKeys.appConfiguration, AppConfiguration(data: JSON(string: value as! String), hash: 9))
    case "limits": set(PreferencesKeys.limitsConfiguration, LimitsConfiguration(maxGroupMemberCount: int(row[0]), maxSupergroupMemberCount: int(row[1]),
        maxMessageForwardBatchSize: int(row[2]), maxRecentStickerCount: int(row[3]), maxMessageEditingInterval: int(row[4]),
        canRemoveIncomingMessagesInPrivateChats: row[5] as! Bool, maxMessageRevokeInterval: int(row[6]), maxMessageRevokeIntervalInPrivateChats: int(row[7])))
    case "suggested": set(PreferencesKeys.suggestedLocalization, SuggestedLocalizationEntry(languageCode: row[0] as! String, isSeen: row[1] as! Bool))
    case "searchBots": set(PreferencesKeys.searchBotsConfiguration, SearchBotsConfiguration(imageBotUsername: row[0] as? String, gifBotUsername: row[1] as? String, venueBotUsername: row[2] as? String))
    case "preference": set(preferenceKey(int(row[0])), Note(text: row[1] as! String))
    case "localizations": set(PreferencesKeys.localizationListState, LocalizationListState(availableOfficialLocalizations: row.map { code in
        LocalizationInfo(languageCode: code as! String, baseLanguageCode: nil, customPluralizationCode: nil, title: "T", localizedTitle: "L", isOfficial: true, totalStringCount: 2, translatedStringCount: 1, platformUrl: "u")
    }, availableSavedLocalizations: []))
    case "promo": set(PreferencesKeys.premiumPromo, PremiumPromoConfiguration(status: value as! String, statusEntities: [], videos: [:], premiumProductOptions: []))
    case "autoremove": set(PreferencesKeys.globalMessageAutoremoveTimeoutSettings, GlobalMessageAutoremoveTimeoutSettings(messageAutoremoveTimeout: int(value)))
    case "links": set(PreferencesKeys.linksConfiguration, LinksConfiguration(autologinToken: value as? String))
    case "privacy": set(PreferencesKeys.globalPrivacySettings, GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: row[0] as! Bool, keepArchivedUnmuted: row[1] as! Bool,
        keepArchivedFolders: row[2] as! Bool, hideReadTime: row[3] as! Bool, nonContactChatsPrivacy: .paidMessages(StarsAmount(value: Int64(int(row[4])), nanos: 0)), disallowedGifts: [], displayGiftButton: true))
    case "stories": set(PreferencesKeys.storiesConfiguration, Stories.ConfigurationState(stealthModeState: Stories.StealthModeState(activeUntilTimestamp: int(row[0]), cooldownUntilTimestamp: int(row[1]))))
    case "trial": set(PreferencesKeys.audioTranscriptionTrialState, AudioTranscription.TrialState(cooldownUntilTime: int(row[0]), remainingCount: int(row[1])))
    case "colors":
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: (row[0] as! String) == "replies" ? 0 : 1)
        transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.peerColorOptions, key: key), entry: CodableEntry(EngineAvailableColorOptions(hash: int(row[1]), options: []))!)
    case "contacts": set(PreferencesKeys.contactsSettings, ContactsSettings(synchronizeContacts: value as! Bool))
    case "emoji": set(PreferencesKeys.emojiGameInfo(), EmojiGameInfo.available(EmojiGameInfo.Info(gameHash: row[0] as! String, previousStake: Int64(int(row[1])), currentStreak: int(row[2]), parameters: [int(row[3])], playsLeft: nil)))
    case "globalNotifications":
        var settings = GlobalNotificationSettings.defaultSettings
        settings.toBeSynchronized = nil
        settings.remote.contactsJoined = value as! Bool
        set(PreferencesKeys.globalNotifications, settings)
    case "searchState": set(PreferencesKeys.globalPostSearchState(), TelegramGlobalPostSearchState(totalFreeSearches: int(row[0]), remainingFreeSearches: int(row[1]), price: StarsAmount(value: Int64(int(row[2])), nanos: 0), unlockTimestamp: nil))
    default: preconditionFailure()
    }
}

private func privacy(_ value: GlobalPrivacySettings.NonContactChatsPrivacy) -> Any {
    switch value {
    case .everybody: return "everybody"
    case .requirePremium: return "premium"
    case let .paidMessages(amount): return ["paid", amount.value] as [Any]
    }
}

private func readAll(_ engine: TelegramEngine, host: OfflineAccountCase) throws -> [String: Any] {
    var result: [String: Any] = [:]
    func read<I: TelegramEngineDataItem>(_ name: String, _ item: I, _ describe: (I.Result) -> Any) throws {
        result[name] = describe(try host.first(engine.data.get(item)))
    }
    try read("App", Items.App()) { [$0.hash, opt($0.data?["dialogs_pinned_limit_default"] as? Double)] as [Any] }
    try read("Limits", Items.Limits(), limits)
    try read("UserLimitsFree", Items.UserLimits(isPremium: false), userLimits)
    try read("UserLimitsPremium", Items.UserLimits(isPremium: true), userLimits)
    try read("SuggestedLocalization", Items.SuggestedLocalization()) { opt($0.map { [$0.languageCode, $0.isSeen] as [Any] }) }
    try read("SearchBots", Items.SearchBots()) { [opt($0.imageBotUsername), opt($0.gifBotUsername), opt($0.venueBotUsername)] as [Any] }
    try read("Preference", Items.ApplicationSpecificPreference(key: preferenceKey(9000))) { opt($0?.get(Note.self)?.text) }
    try read("ContentSettings", Items.ContentSettings()) { [$0.ignoreContentRestrictionReasons.sorted(), $0.addContentRestrictionReasons] as [Any] }
    try read("LocalizationList", Items.LocalizationList()) { $0.availableOfficialLocalizations.map { $0.languageCode } }
    try read("PremiumPromo", Items.PremiumPromo()) { $0.status }
    try read("GlobalAutoremoveTimeout", Items.GlobalAutoremoveTimeout()) { opt($0) }
    try read("Links", Items.Links()) { opt($0.autologinToken) }
    try read("GlobalPrivacy", Items.GlobalPrivacy()) { value in
        [value.automaticallyArchiveAndMuteNonContacts, value.keepArchivedUnmuted, value.keepArchivedFolders, value.hideReadTime,
            privacy(value.nonContactChatsPrivacy), value.displayGiftButton] as [Any]
    }
    try read("StoryConfigurationState", Items.StoryConfigurationState()) { [opt($0.stealthModeState.activeUntilTimestamp), opt($0.stealthModeState.cooldownUntilTimestamp)] as [Any] }
    try read("AudioTranscriptionTrial", Items.AudioTranscriptionTrial()) { [opt($0.cooldownUntilTime), $0.remainingCount] as [Any] }
    for name in ["replies", "profile"] {
        try read("Colors " + name, Items.AvailableColorOptions(scope: scope(name))) { [$0.hash, $0.options.count] as [Any] }
    }
    try read("ContactsSettings", Items.ContactsSettings()) { $0.synchronizeContacts }
    try read("EmojiGame", Items.EmojiGame()) { value in
        if case let .available(info) = value { return [info.gameHash, info.previousStake, info.currentStreak, info.parameters, opt(info.playsLeft)] as [Any] }
        return "unavailable"
    }
    try read("GlobalNotifications", TelegramEngine.EngineData.Item.NotificationSettings.Global()) { $0.contactsJoined }
    try read("GlobalPostSearchState", TelegramEngine.EngineData.Item.Messages.GlobalPostSearchState()) {
        opt($0.map { [$0.totalFreeSearches, $0.remainingFreeSearches, $0.price.value, opt($0.unlockTimestamp)] as [Any] })
    }
    return result
}

private func limit(_ value: Int32) -> Items.ApplicationSpecificPreference {
    Items.ApplicationSpecificPreference(key: preferenceKey(value))
}

private func text(_ value: PreferencesEntry?) -> Any {
    opt(value?.get(Note.self)?.text)
}

private func arities(_ engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let data = engine.data
    let a = limit(9001), b = limit(9002), c = limit(9003), d = limit(9004), e = limit(9005), f = limit(9006)
    let g = limit(9007), h = limit(9008), i = limit(9009), j = limit(9010), k = limit(9011)
    var result: [Any] = []
    func add<T>(_ signal: Signal<T, NoError>, _ describe: (T) -> [Any]) throws {
        result.append(describe(try host.first(signal)))
    }
    try add(data.get(a)) { [text($0)] }
    try add(data.get(a, b)) { [text($0.0), text($0.1)] }
    try add(data.get(a, b, c)) { [text($0.0), text($0.1), text($0.2)] }
    try add(data.get(a, b, c, d)) { [text($0.0), text($0.1), text($0.2), text($0.3)] }
    try add(data.get(a, b, c, d, e)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4)] }
    try add(data.get(a, b, c, d, e, f)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4), text($0.5)] }
    try add(data.subscribe(a)) { [text($0)] }
    try add(data.subscribe(a, b)) { [text($0.0), text($0.1)] }
    try add(data.subscribe(a, b, c)) { [text($0.0), text($0.1), text($0.2)] }
    try add(data.subscribe(a, b, c, d)) { [text($0.0), text($0.1), text($0.2), text($0.3)] }
    try add(data.subscribe(a, b, c, d, e)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4)] }
    try add(data.subscribe(a, b, c, d, e, f)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4), text($0.5)] }
    try add(data.subscribe(a, b, c, d, e, f, g)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4), text($0.5), text($0.6)] }
    try add(data.subscribe(a, b, c, d, e, f, g, h)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4), text($0.5), text($0.6), text($0.7)] }
    try add(data.subscribe(a, b, c, d, e, f, g, h, i)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4), text($0.5), text($0.6), text($0.7), text($0.8)] }
    try add(data.subscribe(a, b, c, d, e, f, g, h, i, j)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4), text($0.5), text($0.6), text($0.7), text($0.8), text($0.9)] }
    try add(data.subscribe(a, b, c, d, e, f, g, h, i, j, k)) { [text($0.0), text($0.1), text($0.2), text($0.3), text($0.4), text($0.5), text($0.6), text($0.7), text($0.8), text($0.9), text($0.10)] }
    let list = try host.first(data.get(EngineDataList([TelegramEngine.EngineData.Item.Peer.IsContact(id: PeerId(1)), TelegramEngine.EngineData.Item.Peer.IsContact(id: PeerId(2))])))
    let present = try host.first(data.get(EngineDataOptional(Optional(a))))
    let absent = try host.first(data.get(EngineDataOptional(Optional<Items.ApplicationSpecificPreference>.none)))
    result.append([list, opt(present.map(text)), opt(absent.map(text))] as [Any])
    return result
}

func observeLinkedEngineDataConfig(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let api = TelegramEngine(account: account)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "store":
                _ = try host.terminal(account.postbox.transaction { store(a[1] as! String, a[2], transaction: $0) })
            case "read":
                trace.append(try readAll(api, host: host))
            case "arities":
                trace.append(try arities(api, host: host))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
