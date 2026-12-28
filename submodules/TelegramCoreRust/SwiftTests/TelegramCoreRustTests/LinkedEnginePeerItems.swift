#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]
private typealias Items = TelegramEngine.EngineData.Item.Peer

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func stars(_ value: Int64) -> StarsAmount {
    StarsAmount(value: value, nanos: 0)
}

private func image(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func pack(_ fields: Fields) -> StickerPackCollectionInfo {
    StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: int(fields["id"]!)), flags: [], accessHash: 1,
        title: fields["title"] as! String, shortName: "s", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 0)
}

private func reactions(_ value: Any) -> PeerReactionSettings {
    let fields = value as! Fields
    let allowed: PeerAllowedReactions
    if let values = fields["limited"] as? [String] {
        allowed = .limited(values.map { .builtin($0) })
    } else if fields["all"] as? Bool ?? false {
        allowed = .all
    } else {
        allowed = .empty
    }
    return PeerReactionSettings(allowedReactions: allowed, maxReactionCount: fields["max"].map { Int32(int($0)) }, starsAllowed: fields["stars"] as? Bool)
}

private func statusSettings(_ fields: Fields) -> PeerStatusSettings {
    PeerStatusSettings(flags: PeerStatusSettings.Flags(rawValue: Int32(int(fields["flags"]!))), requestChatTitle: nil,
        managingBot: fields["bot"].map { PeerStatusSettings.ManagingBot(id: peerId($0), manageUrl: nil, isPaused: false, canReply: true) })
}

private func invitation(_ link: String) -> ExportedInvitation {
    .link(link: link, title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: PeerId(1000), date: 1, startDate: nil, expireDate: nil, usageLimit: nil, count: nil, requestedCount: nil, pricing: nil)
}

private func call(_ fields: Fields) -> CachedChannelData.ActiveCall {
    CachedChannelData.ActiveCall(id: int(fields["id"]!), accessHash: 2, title: fields["title"] as? String, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: nil)
}

private func verification(_ text: String) -> PeerVerification {
    PeerVerification(botId: PeerId(1000), iconFileId: 3, description: text, descriptionEntities: [])
}

private let recipients = TelegramBusinessRecipients(categories: [], additionalPeers: Set(), excludePeers: Set(), exclude: false)

private func userData(_ fields: Fields) -> CachedUserData {
    var data = CachedUserData()
    func apply<T>(_ name: String, _ value: (Any) -> T, _ update: (CachedUserData, T) -> CachedUserData) {
        if let raw = fields[name] {
            data = update(data, value(raw))
        }
    }
    let string: (Any) -> String = { $0 as! String }
    let flag: (Any) -> Bool = { $0 as! Bool }
    let count: (Any) -> Int32 = { Int32(int($0)) }
    apply("about", string) { $0.withUpdatedAbout($1) }
    apply("flags", { CachedUserFlags(rawValue: Int32(int($0))) }) { $0.withUpdatedFlags($1) }
    apply("status", { statusSettings($0 as! Fields) }) { $0.withUpdatedPeerStatusSettings($1) }
    apply("blocked", flag) { $0.withUpdatedIsBlocked($1) }
    apply("commonGroups", count) { $0.withUpdatedCommonGroupCount($1) }
    apply("gifts", count) { $0.withUpdatedStarGiftsCount($1) }
    apply("voiceCalls", flag) { $0.withUpdatedVoiceCallsAvailable($1) }
    apply("videoCalls", flag) { $0.withUpdatedVideoCallsAvailable($1) }
    apply("callsPrivate", flag) { $0.withUpdatedCallsPrivate($1) }
    apply("voiceMessages", flag) { $0.withUpdatedVoiceMessagesAvailable($1) }
    apply("theme", string) { $0.withUpdatedChatTheme(.emoticon($1)) }
    apply("wallpaper", { UInt32(int($0)) }) { $0.withUpdatedWallpaper(.color($1)) }
    apply("photo", { image(int($0)) }) { $0.withUpdatedPhoto(.known($1)) }
    apply("personalPhoto", { image(int($0)) }) { $0.withUpdatedPersonalPhoto(.known($1)) }
    apply("publicPhoto", { image(int($0)) }) { $0.withUpdatedFallbackPhoto(.known($1)) }
    apply("birthday", { $0 as! [NSNumber] }) { $0.withUpdatedBirthday(TelegramBirthday(day: $1[0].int32Value, month: $1[1].int32Value, year: $1[2].int32Value)) }
    apply("paid", { stars(int($0)) }) { $0.withUpdatedSendPaidMessageStars($1) }
    apply("hours", string) { $0.withUpdatedBusinessHours(TelegramBusinessHours(timezoneId: $1, weeklyTimeIntervals: [])) }
    apply("address", string) { $0.withUpdatedBusinessLocation(TelegramBusinessLocation(address: $1, coordinates: nil)) }
    apply("greeting", count) { $0.withUpdatedGreetingMessage(TelegramBusinessGreetingMessage(shortcutId: $1, recipients: recipients, inactivityDays: 7)) }
    apply("away", count) { $0.withUpdatedAwayMessage(TelegramBusinessAwayMessage(shortcutId: $1, recipients: recipients, schedule: .always, sendWhenOffline: true)) }
    apply("intro", string) { $0.withUpdatedBusinessIntro(TelegramBusinessIntro(title: $1, text: "t", stickerFile: nil)) }
    apply("connected", peerId) { $0.withUpdatedConnectedBot(TelegramAccountConnectedBot(id: $1, recipients: recipients, rights: [])) }
    apply("personalChannel", peerId) { $0.withUpdatedPersonalChannel(TelegramPersonalChannel(peerId: $1, subscriberCount: 5, topMessageId: 6)) }
    apply("preview", { $0 as! [String] }) { $0.withUpdatedBotPreview(CachedUserData.BotPreview(items: [], alternativeLanguageCodes: $1)) }
    apply("starRef", count) { $0.withUpdatedStarRefProgram(TelegramStarRefProgram(botId: PeerId(1000), commissionPermille: $1, durationMonths: nil, endDate: nil, dailyRevenuePerUser: nil)) }
    apply("verification", string) { $0.withUpdatedVerification(verification($1)) }
    apply("disallowedGifts", count) { $0.withUpdatedDisallowedGifts(TelegramDisallowedGifts(rawValue: $1)) }
    apply("groupRights", count) { $0.withUpdatedBotGroupAdminRights(TelegramChatAdminRights(rights: TelegramChatAdminRightsFlags(rawValue: $1))) }
    apply("channelRights", count) { $0.withUpdatedBotChannelAdminRights(TelegramChatAdminRights(rights: TelegramChatAdminRightsFlags(rawValue: $1))) }
    apply("tab", count) { $0.withUpdatedMainProfileTab(TelegramProfileTab(rawValue: $1)!) }
    apply("botInfo", { $0 as! Fields }) { value, info in
        value.withUpdatedBotInfo(BotInfo(description: "d", photo: nil, video: nil,
            commands: (info["commands"] as! [String]).map { BotCommand(text: $0, description: "") },
            menuButton: .webView(text: info["menu"] as! String, url: "u"), privacyPolicyUrl: info["privacy"] as? String,
            appSettings: BotAppSettings(placeholderData: nil, backgroundColor: Int32(int(info["color"]!)), backgroundDarkColor: nil, headerColor: nil, headerDarkColor: nil),
            verifierSettings: nil))
    }
    return data
}

private func channelData(_ fields: Fields) -> CachedChannelData {
    var data = CachedChannelData()
    func apply<T>(_ name: String, _ value: (Any) -> T, _ update: (CachedChannelData, T) -> CachedChannelData) {
        if let raw = fields[name] {
            data = update(data, value(raw))
        }
    }
    let string: (Any) -> String = { $0 as! String }
    let count: (Any) -> Int32 = { Int32(int($0)) }
    apply("about", string) { $0.withUpdatedAbout($1) }
    apply("flags", { CachedChannelFlags(rawValue: Int32(int($0))) }) { $0.withUpdatedFlags($1) }
    apply("members", count) { $0.withUpdatedParticipantsSummary($0.participantsSummary.withUpdatedMemberCount($1)) }
    apply("status", { statusSettings($0 as! Fields) }) { $0.withUpdatedPeerStatusSettings($1) }
    apply("invite", string) { $0.withUpdatedExportedInvitation(invitation($1)) }
    apply("stickers", { pack($0 as! Fields) }) { $0.withUpdatedStickerPack($1) }
    apply("emoji", { pack($0 as! Fields) }) { $0.withUpdatedEmojiPack($1) }
    apply("discussion", peerId) { $0.withUpdatedLinkedDiscussionPeerId(.known($1)) }
    apply("datacenter", count) { $0.withUpdatedStatsDatacenterId($1) }
    apply("photo", { image(int($0)) }) { $0.withUpdatedPhoto($1) }
    apply("call", { call($0 as! Fields) }) { $0.withUpdatedActiveCall($1) }
    apply("joinAs", peerId) { $0.withUpdatedCallJoinPeerId($1) }
    apply("theme", string) { $0.withUpdatedChatTheme(.emoticon($1)) }
    apply("wallpaper", { UInt32(int($0)) }) { $0.withUpdatedWallpaper(.color($1)) }
    apply("reactions", reactions) { $0.withUpdatedReactionSettings(.known($1)) }
    apply("boostsToUnrestrict", count) { $0.withUpdatedBoostsToUnrestrict($1) }
    apply("appliedBoosts", count) { $0.withUpdatedAppliedBoosts($1) }
    apply("slowTimeout", count) { $0.withUpdatedSlowModeTimeout($1) }
    apply("slowUntil", count) { $0.withUpdatedSlowModeValidUntilTimestamp($1) }
    apply("verification", string) { $0.withUpdatedVerification(verification($1)) }
    apply("gifts", count) { $0.withUpdatedStarGiftsCount($1) }
    apply("tab", count) { $0.withUpdatedMainProfileTab(TelegramProfileTab(rawValue: $1)!) }
    return data
}

private func groupData(_ fields: Fields) -> CachedGroupData {
    var data = CachedGroupData()
    func apply<T>(_ name: String, _ value: (Any) -> T, _ update: (CachedGroupData, T) -> CachedGroupData) {
        if let raw = fields[name] {
            data = update(data, value(raw))
        }
    }
    let string: (Any) -> String = { $0 as! String }
    apply("about", string) { $0.withUpdatedAbout($1) }
    apply("flags", { CachedGroupFlags(rawValue: Int32(int($0))) }) { $0.withUpdatedFlags($1) }
    apply("status", { statusSettings($0 as! Fields) }) { $0.withUpdatedPeerStatusSettings($1) }
    apply("invite", string) { $0.withUpdatedExportedInvitation(invitation($1)) }
    apply("photo", { image(int($0)) }) { $0.withUpdatedPhoto($1) }
    apply("call", { call($0 as! Fields) }) { $0.withUpdatedActiveCall($1) }
    apply("joinAs", peerId) { $0.withUpdatedCallJoinPeerId($1) }
    apply("theme", string) { $0.withUpdatedChatTheme(.emoticon($1)) }
    apply("reactions", reactions) { $0.withUpdatedReactionSettings(.known($1)) }
    apply("roster", { $0 as! [[Any]] }) { value, roster in
        value.withUpdatedParticipants(CachedGroupParticipants(participants: roster.map { item -> GroupParticipant in
            switch item[0] as! String {
            case "creator": return .creator(id: peerId(item[1]), rank: nil)
            case "admin": return .admin(id: peerId(item[1]), invitedBy: peerId(item[2]), invitedAt: 4, rank: "a")
            default: return .member(id: peerId(item[1]), invitedBy: peerId(item[2]), invitedAt: 3, rank: nil)
            }
        }, version: 1))
    }
    return data
}

private func settings(_ value: EnginePeer.NotificationSettings) -> Any {
    String(describing: value.muteState)
}

private func known<T>(_ value: EnginePeerCachedInfoItem<T>, _ describe: (T) -> Any) -> Any {
    switch value {
    case .unknown: return "unknown"
    case let .known(value): return ["known", describe(value)]
    }
}

private func photo(_ value: TelegramMediaImage?) -> Any {
    opt(value.map { $0.imageId.id })
}

private func describe(_ value: PeerReactionSettings) -> Any {
    [describe(value.allowedReactions), opt(value.maxReactionCount), opt(value.starsAllowed)] as [Any]
}

private func describe(_ value: PeerAllowedReactions) -> Any {
    switch value {
    case .all: return "all"
    case .empty: return "empty"
    case let .limited(values): return values.map { reaction -> Any in
        if case let .builtin(text) = reaction { return text }
        return "other"
    }
    }
}

private func describe(_ value: EngineGroupCallDescription) -> Any {
    [value.id, value.accessHash, opt(value.title), opt(value.scheduleTimestamp), value.subscribedToScheduled, opt(value.isStream)] as [Any]
}

private func describe(_ value: ExportedInvitation) -> Any {
    if case let .link(link, _, _, _, _, _, _, _, _, _, _, _, _) = value { return link }
    return "public"
}

private func describe(_ value: ChatTheme) -> Any {
    if case let .emoticon(text) = value { return text }
    return "other"
}

private func describe(_ value: TelegramWallpaper) -> Any {
    if case let .color(color) = value { return color }
    return "other"
}

private func describe(_ value: EngineLegacyGroupParticipant) -> Any {
    switch value {
    case let .member(id, invitedBy, invitedAt, rank): return ["member", key(id), key(invitedBy), invitedAt, opt(rank)] as [Any]
    case let .creator(id, rank): return ["creator", key(id), opt(rank)] as [Any]
    case let .admin(id, invitedBy, invitedAt, rank): return ["admin", key(id), key(invitedBy), invitedAt, opt(rank)] as [Any]
    }
}

private func describe(_ value: PeerStatusSettings) -> Any {
    [value.flags.rawValue, opt(value.managingBot.map { key($0.id) })] as [Any]
}

private func describe(_ value: EnginePeer.StatusSettings) -> Any {
    [value.flags.rawValue] as [Any]
}

private func describe(_ value: CachedPeerData) -> Any {
    String(describing: type(of: value))
}

private func items(_ ids: [PeerId], engine: TelegramEngine, host: OfflineAccountCase) throws -> Fields {
    var result: Fields = [:]
    func read<I>(_ name: String, _ make: (PeerId) -> I, _ describe: @escaping (I.Result) -> Any) throws where I: TelegramEngineDataItem & TelegramEngineMapKeyDataItem, I.Key == PeerId {
        let value = try host.first(engine.data.get(EngineDataMap(ids.map(make))))
        result[name] = ids.map { id in opt(value[id].map(describe)) }
    }
    func single<I>(_ name: String, _ make: (PeerId) -> I, _ describe: @escaping (I.Result) -> Any) throws where I: TelegramEngineDataItem {
        result[name] = try ids.map { id in describe(try host.first(engine.data.get(make(id)))) }
    }
    try read("CachedData", Items.CachedData.init) { opt($0.map(describe)) }
    try read("ParticipantCount", Items.ParticipantCount.init) { opt($0) }
    try read("MigratedFromGroupId", Items.MigratedFromGroupId.init) { opt($0.map(key)) }
    try read("Wallpaper", Items.Wallpaper.init) { opt($0.map(describe)) }
    try read("SendPaidMessageStars", Items.SendPaidMessageStars.init) { opt($0.map { $0.value }) }
    try read("SendMessageToChannelPrice", Items.SendMessageToChannelPrice.init) { opt($0.map { $0.value }) }
    try read("GroupCallDescription", Items.GroupCallDescription.init) { opt($0.map(describe)) }
    try read("ExportedInvitation", Items.ExportedInvitation.init) { opt($0.map(describe)) }
    try read("StatsDatacenterId", Items.StatsDatacenterId.init) { opt($0) }
    try read("ChatTheme", Items.ChatTheme.init) { opt($0.map(describe)) }
    try read("IsContact", Items.IsContact.init) { $0 }
    try read("CanSetStickerPack", Items.CanSetStickerPack.init) { $0 }
    try read("StickerPack", Items.StickerPack.init) { opt($0.map { [$0.id.id, $0.title] as [Any] }) }
    try read("EmojiPack", Items.EmojiPack.init) { opt($0.map { [$0.id.id, $0.title] as [Any] }) }
    try read("AllowedReactions", Items.AllowedReactions.init) { known($0, describe) }
    try read("ReactionSettings", Items.ReactionSettings.init) { known($0, describe) }
    try read("CallJoinAsPeerId", Items.CallJoinAsPeerId.init) { opt($0.map(key)) }
    try read("CommonGroupCount", Items.CommonGroupCount.init) { opt($0) }
    try read("StarGiftsCount", Items.StarGiftsCount.init) { opt($0) }
    try read("LinkedDiscussionPeerId", Items.LinkedDiscussionPeerId.init) { known($0) { opt($0.map(key)) } }
    try read("StatusSettings", Items.StatusSettings.init) { opt($0.map(describe)) }
    try read("PeerSettings", Items.PeerSettings.init) { opt($0.map(describe)) }
    try read("AreVideoCallsAvailable", Items.AreVideoCallsAvailable.init) { $0 }
    try read("AreVoiceCallsAvailable", Items.AreVoiceCallsAvailable.init) { $0 }
    try read("AreVoiceMessagesAvailable", Items.AreVoiceMessagesAvailable.init) { $0 }
    try read("AboutText", Items.AboutText.init) { known($0) { opt($0) } }
    try read("Photo", Items.Photo.init) { known($0, photo) }
    try read("PersonalPhoto", Items.PersonalPhoto.init) { known($0, photo) }
    try read("PublicPhoto", Items.PublicPhoto.init) { known($0, photo) }
    try read("Birthday", Items.Birthday.init) { opt($0.map { [$0.day, $0.month, opt($0.year)] as [Any] }) }
    try read("CanViewStats", Items.CanViewStats.init) { $0 }
    try read("CanViewRevenue", Items.CanViewRevenue.init) { $0 }
    try read("CanManageEmojiStatus", Items.CanManageEmojiStatus.init) { $0 }
    try read("CanViewStarsRevenue", Items.CanViewStarsRevenue.init) { $0 }
    try read("StarGiftsAvailable", Items.StarGiftsAvailable.init) { $0 }
    try read("PaidMediaAllowed", Items.PaidMediaAllowed.init) { $0 }
    try read("BoostsToUnrestrict", Items.BoostsToUnrestrict.init) { opt($0) }
    try read("AppliedBoosts", Items.AppliedBoosts.init) { opt($0) }
    try read("MessageReadStatsAreHidden", Items.MessageReadStatsAreHidden.init) { opt($0) }
    try read("CanDeleteHistory", Items.CanDeleteHistory.init) { $0 }
    try read("AntiSpamEnabled", Items.AntiSpamEnabled.init) { $0 }
    try read("IsBlocked", Items.IsBlocked.init) { known($0) { $0 } }
    try read("IsBlockedFromStories", Items.IsBlockedFromStories.init) { known($0) { $0 } }
    try read("TranslationHidden", Items.TranslationHidden.init) { $0 }
    try read("SlowmodeTimeout", Items.SlowmodeTimeout.init) { opt($0) }
    try read("SlowmodeValidUntilTimeout", Items.SlowmodeValidUntilTimeout.init) { opt($0) }
    try read("CanAvoidGroupRestrictions", Items.CanAvoidGroupRestrictions.init) { $0 }
    try read("IsPremiumRequiredForMessaging", Items.IsPremiumRequiredForMessaging.init) { $0 }
    try read("LegacyGroupParticipants", Items.LegacyGroupParticipants.init) { known($0) { $0.map(describe) } }
    try read("SecretChatKeyFingerprint", Items.SecretChatKeyFingerprint.init) { opt($0.map { [$0.sha1.k0, $0.sha1.k1, $0.sha1.k2, $0.sha256.k0, $0.sha256.k1, $0.sha256.k2, $0.sha256.k3] as [Any] }) }
    try read("SecretChatLayer", Items.SecretChatLayer.init) { opt($0) }
    try read("StoryStats", Items.StoryStats.init) { opt($0.map { [$0.totalCount, $0.unseenCount, $0.hasUnseenCloseFriends, $0.hasLiveItems] as [Any] }) }
    try read("BusinessHours", Items.BusinessHours.init) { opt($0.map { $0.timezoneId }) }
    try read("BusinessLocation", Items.BusinessLocation.init) { opt($0.map { $0.address }) }
    try read("BusinessGreetingMessage", Items.BusinessGreetingMessage.init) { opt($0.map { $0.shortcutId }) }
    try read("BusinessAwayMessage", Items.BusinessAwayMessage.init) { opt($0.map { $0.shortcutId }) }
    try read("BusinessIntro", Items.BusinessIntro.init) { value in
        if case let .known(intro) = value { return ["known", opt(intro.map { $0.title })] as [Any] }
        return "unknown"
    }
    try read("BusinessConnectedBot", Items.BusinessConnectedBot.init) { opt($0.map { key($0.id) }) }
    try read("ChatManagingBot", Items.ChatManagingBot.init) { opt($0.map { key($0.id) }) }
    try read("BotBiometricsState", Items.BotBiometricsState.init) { opt($0.map { [$0.accessRequested, $0.accessGranted] as [Any] }) }
    try read("BusinessChatLinks", Items.BusinessChatLinks.init) { opt($0.map { $0.links.map { $0.url } }) }
    try read("PersonalChannel", Items.PersonalChannel.init) { value in
        if case let .known(channel) = value { return ["known", opt(channel.map { [key($0.peerId), opt($0.subscriberCount), opt($0.topMessageId)] as [Any] })] as [Any] }
        return "unknown"
    }
    try read("AdsRestricted", Items.AdsRestricted.init) { $0 }
    try read("AdsEnabled", Items.AdsEnabled.init) { $0 }
    try read("CopyProtectionEnabled", Items.CopyProtectionEnabled.init) { $0 }
    try read("MyCopyProtectionEnabled", Items.MyCopyProtectionEnabled.init) { $0 }
    try read("BotPreview", Items.BotPreview.init) { opt($0.map { $0.alternativeLanguageCodes }) }
    try read("BotMenu", Items.BotMenu.init) { value in
        opt(value.map { button -> Any in
            if case let .webView(text, _) = button { return text }
            return "commands"
        })
    }
    try read("BotAppSettings", Items.BotAppSettings.init) { opt($0.flatMap { $0.backgroundColor }) }
    try read("BotCommands", Items.BotCommands.init) { opt($0.map { $0.map { $0.text } }) }
    try read("ProfileMainTab", Items.ProfileMainTab.init) { opt($0.map { $0.rawValue }) }
    try read("BotPrivacyPolicyUrl", Items.BotPrivacyPolicyUrl.init) { opt($0) }
    try read("BotGroupAdminRights", Items.BotGroupAdminRights.init) { opt($0.map { $0.rights.rawValue }) }
    try read("BotChannelAdminRights", Items.BotChannelAdminRights.init) { opt($0.map { $0.rights.rawValue }) }
    try read("AutoTranslateEnabled", Items.AutoTranslateEnabled.init) { $0 }
    try single("StarRefProgram", { Items.StarRefProgram(id: $0) }) { opt($0.map { $0.commissionPermille }) }
    try single("Verification", { Items.Verification(id: $0) }) { opt($0.map { $0.description }) }
    try single("DisallowedGifts", { Items.DisallowedGifts(id: $0) }) { opt($0.map { $0.rawValue }) }
    return result
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        _ = try host.terminal(account.postbox.transaction(body))
        return NSNull()
    }
    switch a[0] as! String {
    case "user":
        let id = peerId(a[1])
        let premium = a[2] as! Bool
        let flags = UserInfoFlags(rawValue: Int32(int(a[3])))
        return try write { transaction in
            var user = TelegramUser(id: id, accessHash: .personal(1), firstName: "u", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
                restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            if premium {
                user = user.withUpdatedFlags(flags.union(.isPremium))
            }
            updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
        }
    case "channel":
        let id = peerId(a[1])
        let fields = a[2] as! Fields
        return try write { transaction in
            let channel = TelegramChannel(id: id, accessHash: .personal(1), title: "c", username: nil, photo: [], creationDate: 1, version: 1,
                participationStatus: .member, info: .group(.init(flags: [])), flags: TelegramChannelFlags(rawValue: Int32(int(fields["flags"]!))),
                restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                sendPaidMessageStars: fields["paid"].map { stars(int($0)) }, linkedMonoforumId: nil, linkedCommunityId: nil)
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
        }
    case "group":
        let id = peerId(a[1])
        let flags = TelegramGroupFlags(rawValue: Int32(int(a[2])))
        return try write { transaction in
            let group = TelegramGroup(id: id, title: "g", photo: [], participantCount: 9, role: .member, membership: .Member, flags: flags,
                defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
            updatePeersCustom(transaction: transaction, peers: [group], update: { _, updated in updated })
        }
    case "secret":
        let id = peerId(a[1])
        let state = a[2] as! String
        let digest = UInt8(int(a[3]))
        let user = peerId(a[4])
        return try write { transaction in
            let embedded: SecretChatEmbeddedState
            switch state {
            case "handshake": embedded = .handshake(.accepting)
            case "basic": embedded = .basicLayer
            case "terminated": embedded = .terminated
            default: embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer101, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil))
            }
            let fingerprint = digest == 0 ? nil : SecretChatKeyFingerprint(sha1: SecretChatKeySha1Fingerprint(digest: Data(repeating: digest, count: 20)), sha256: SecretChatKeySha256Fingerprint(digest: Data(repeating: digest, count: 32)))
            let chat = TelegramSecretChat(id: id, creationDate: 1, regularPeerId: user, accessHash: 1, role: .creator, embeddedState: embedded.peerState, messageAutoremoveTimeout: nil)
            updatePeersCustom(transaction: transaction, peers: [chat], update: { _, updated in updated })
            transaction.setPeerChatState(id, state: SecretChatState(role: .creator, embeddedState: embedded, keychain: SecretChatKeychain(keys: []), keyFingerprint: fingerprint, messageAutoremoveTimeout: nil))
        }
    case "cache":
        let id = peerId(a[1])
        let kind = a[2] as! String
        let fields = a[3] as! Fields
        let data: CachedPeerData
        switch kind {
        case "user": data = userData(fields)
        case "channel": data = channelData(fields)
        default: data = groupData(fields)
        }
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in data }) }
    case "contacts":
        let ids = Set((a[1] as! [Any]).map { peerId($0) })
        return try write { $0.replaceContactPeerIds(ids) }
    case "items":
        return try items((a[1] as! [Any]).map { peerId($0) }, engine: engine, host: host)
    case "threads":
        let id = peerId(a[1])
        let threadId = int(a[2])
        let value = try host.first(engine.data.get(Items.ThreadData(id: id, threadId: threadId)))
        let notifications = try host.first(engine.data.get(Items.ThreadNotificationSettings(id: id, threadId: threadId)))
        let map = try host.first(engine.data.get(EngineDataMap([Items.ThreadData(id: id, threadId: threadId)])))
        return [opt(value.map { [$0.info.title, $0.maxKnownMessageId] as [Any] }), settings(notifications),
            map.keys.map { [key($0.id), $0.threadId] as [Any] }] as [Any]
    case "thread":
        let id = peerId(a[1])
        let threadId = int(a[2])
        let title = a[3] as! String
        let mutedUntil = Int32(int(a[4]))
        return try write { transaction in
            let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(1000), info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 8, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings(muteState: .muted(until: mutedUntil), messageSound: .default, displayPreviews: .default, storySettings: .default), isMessageFeeRemoved: false)
            let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: Int32(threadId)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: 1000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "topic", attributes: [], media: [])], location: .Random)
            transaction.setMessageHistoryThreadInfo(peerId: id, threadId: threadId, info: StoredMessageHistoryThreadInfo(data))
        }
    case "preferences":
        let id = peerId(a[1])
        let value = a[2] as! String
        return try write { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.displaySavedChatsAsTopics(), value: PreferencesEntry(EngineDisplaySavedChatsAsTopics(value: true)))
            transaction.setPreferencesEntry(key: PreferencesKeys.botBiometricsState(peerId: id), value: PreferencesEntry(TelegramBotBiometricsState(deviceId: Data([1]), accessRequested: true, accessGranted: false, opaqueToken: nil)))
            transaction.setPreferencesEntry(key: PreferencesKeys.botStorageState(peerId: id), value: PreferencesEntry(TelegramBotStorageState(data: ["k": value])))
            transaction.setPreferencesEntry(key: PreferencesKeys.businessLinks(), value: PreferencesEntry(TelegramBusinessChatLinks(links: [.init(url: value, message: "", entities: [], title: nil, viewCount: 0)])))
            transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.starsReactionDefaultToPrivate, key: StarsReactionDefaultToPrivateData.key()),
                entry: CodableEntry(StarsReactionDefaultToPrivateData(privacy: .anonymous))!)
        }
    case "globals":
        let ids = (a[1] as! [Any]).map { peerId($0) }
        let topics = try host.first(engine.data.get(Items.DisplaySavedChatsAsTopics()))
        let privacy = try host.first(engine.data.get(Items.StarsReactionDefaultPrivacy()))
        let storage = try ids.map { opt(try host.first(engine.data.get(Items.BotStorageValue(id: $0, key: "k")))) }
        let storageMap = try host.first(engine.data.get(EngineDataMap(ids.map { Items.BotStorageValue(id: $0, key: "k") })))
        return [topics, String(describing: privacy), storage, storageMap.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) }] as [Any]
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEnginePeerItems(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let api = TelegramEngine(account: account)
        for a in input["actions"] as! [[Any]] {
            trace.append(try apply(a, account: account, engine: api, host: host))
        }
    }
    return trace
}
#endif
