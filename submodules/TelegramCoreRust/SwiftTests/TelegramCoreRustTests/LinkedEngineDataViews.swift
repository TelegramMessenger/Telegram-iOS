#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Items = TelegramEngine.EngineData.Item.Peer
private typealias Messages = TelegramEngine.EngineData.Item.Messages

private struct Note: Codable {
    let text: String
}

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

private func valueKey(_ value: Int32) -> ValueBoxKey {
    let key = ValueBoxKey(length: 4)
    key.setInt32(0, value: value)
    return key
}

private func user(_ id: PeerId, flags: UserInfoFlags) -> TelegramUser {
    TelegramUser(id: id, accessHash: nil, firstName: "U\(id.id._internalGetInt64Value())", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
        restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func seed(_ a: [Any], transaction: Transaction) {
    func peer(_ value: Peer) {
        transaction.updatePeersInternal([value], update: { _, updated in updated })
    }
    switch a[0] as! String {
    case "user":
        let fields = a[2] as! [String: Any]
        var flags = UserInfoFlags()
        if fields["premium"] as? Bool ?? false {
            flags.insert(.isPremium)
        }
        if fields["requirePremium"] as? Bool ?? false {
            flags.insert(.requirePremium)
        }
        peer(user(peerId(a[1]), flags: flags))
    case "secret":
        peer(TelegramSecretChat(id: peerId(a[1]), creationDate: 1, regularPeerId: peerId(a[2]), accessHash: 2, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil))
    case "cache":
        let id = peerId(a[1])
        let fields = a[3] as! [String: Any]
        let theme = (fields["theme"] as? String).map { ChatTheme.emoticon($0) }
        let data: CachedPeerData
        switch a[2] as! String {
        case "user":
            var value = CachedUserData()
            if let theme {
                value = value.withUpdatedChatTheme(theme)
            }
            if let required = fields["premiumRequired"] as? Bool {
                var flags = value.flags
                if required {
                    flags.insert(.premiumRequired)
                }
                value = value.withUpdatedFlags(flags)
            }
            data = value
        case "group":
            var value = CachedGroupData()
            if let theme {
                value = value.withUpdatedChatTheme(theme)
            }
            if let roster = fields["roster"] as? [[Any]] {
                value = value.withUpdatedParticipants(CachedGroupParticipants(participants: roster.map { item -> GroupParticipant in
                    switch item[0] as! String {
                    case "creator": return .creator(id: peerId(item[1]), rank: item[2] as? String)
                    case "admin": return .admin(id: peerId(item[1]), invitedBy: peerId(item[3]), invitedAt: Int32(int(item[4])), rank: item[2] as? String)
                    default: return .member(id: peerId(item[1]), invitedBy: peerId(item[3]), invitedAt: Int32(int(item[4])), rank: item[2] as? String)
                    }
                }, version: 1))
            }
            data = value
        case "secret":
            data = CachedSecretChatData(peerStatusSettings: nil)
        default:
            var value = CachedChannelData()
            if let theme {
                value = value.withUpdatedChatTheme(theme)
            }
            data = value
        }
        transaction.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in data })
    case "presence":
        transaction.updatePeerPresencesInternal(presences: [peerId(a[1]): TelegramUserPresence(status: .present(until: Int32(int(a[2]))), lastActivity: Int32(int(a[3])))], merge: { _, updated in updated })
    case "notify":
        transaction.updateCurrentPeerNotificationSettings([peerId(a[1]): TelegramPeerNotificationSettings(muteState: .muted(until: Int32(int(a[2]))), messageSound: .default, displayPreviews: .default, storySettings: .default)])
    case "cachedItem":
        transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Int8(int(a[1])), key: valueKey(Int32(int(a[2])))), entry: CodableEntry(Note(text: a[3] as! String))!)
    case "notice":
        transaction.setNoticeEntry(key: NoticeEntryKey(namespace: valueKey(Int32(int(a[1]))), key: valueKey(Int32(int(a[2])))), value: CodableEntry(Note(text: a[3] as! String)))
    case "displayTags":
        var state = ChatListFiltersState.default
        state.displayTags = a[1] as! Bool
        transaction.setPreferencesEntry(key: PreferencesKeys.chatListFilters, value: PreferencesEntry(state))
    case "chatList":
        transaction.updatePeerChatListInclusion(peerId(a[1]), inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: Int32(int(a[2]))), pinningIndex: nil, minTimestamp: nil))
    case "message":
        let id = MessageId(peerId: peerId(a[1]), namespace: Namespaces.Message.Cloud, id: Int32(int(a[2])))
        _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
            timestamp: 1000 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: a[3] as! String, attributes: [], media: [])], location: .Random)
    default:
        preconditionFailure()
    }
}

private func describe(_ peer: EnginePeer) -> Any {
    key(peer.id)
}

private func describe(_ rendered: EngineRenderedPeer) -> Any {
    [key(rendered.peerId), rendered.peers.keys.sorted().map(key)] as [Any]
}

private func describe(_ presence: EnginePeer.Presence) -> Any {
    var until: Any = NSNull()
    if case let .present(value) = presence.status {
        until = value
    }
    return [until, presence.lastActivity] as [Any]
}

private func describe(_ settings: EnginePeer.NotificationSettings) -> Any {
    switch settings.muteState {
    case .default: return "default"
    case let .muted(until): return ["muted", until] as [Any]
    case .unmuted: return "unmuted"
    }
}

private func describe(_ theme: ChatTheme) -> Any {
    if case let .emoticon(value) = theme {
        return value
    }
    return "other"
}

private func describe(_ participant: EngineLegacyGroupParticipant) -> Any {
    [key(participant.peerId), opt(participant.rank), EngineLegacyGroupParticipant(participant._asParticipant()) == participant] as [Any]
}

private func maps(_ ids: [PeerId], engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    func read<I: TelegramEngineDataItem & TelegramEngineMapKeyDataItem>(_ name: String, _ item: (PeerId) -> I, _ describe: (I.Result) -> Any) throws where I.Key == PeerId {
        let map = try host.first(engine.data.get(EngineDataMap(ids.map(item))))
        result[name] = ids.map { id in opt(map[id].map(describe)) }
    }
    try read("peer", Items.Peer.init) { opt($0.map(describe)) }
    try read("mainPeer", Items.MainPeer.init) { opt($0.map(describe)) }
    try read("renderedPeer", Items.RenderedPeer.init) { opt($0.map(describe)) }
    try read("presence", Items.Presence.init) { opt($0.map(describe)) }
    try read("notifications", Items.NotificationSettings.init) { describe($0) }
    try read("theme", Items.ChatTheme.init) { opt($0.map(describe)) }
    try read("premiumRequired", Items.IsPremiumRequiredForMessaging.init) { $0 }
    try read("participants", Items.LegacyGroupParticipants.init) { value in
        switch value {
        case .unknown: return "unknown"
        case let .known(list): return ["known", list.map(describe)] as [Any]
        }
    }
    try read("chatListIndex", Messages.ChatListIndex.init) { value in
        if case let .chatList(index)? = value {
            return key(index.messageIndex.id.peerId) + [Int64(index.messageIndex.id.id)]
        }
        return NSNull()
    }
    try read("chatListGroup", Messages.ChatListGroup.init) { value in
        switch value {
        case .none: return NSNull()
        case .some(.root): return "root"
        case .some(.archive): return "archive"
        }
    }
    try read("topMessage", Messages.TopMessage.init) { opt($0.map { $0.text }) }
    return result
}

private func channelParticipant(_ a: [Any]) -> Any {
    let id = peerId(a[1])
    let rank = a[2] as? String
    let original: ChannelParticipant
    if a[0] as! String == "creator" {
        original = .creator(id: id, adminInfo: nil, rank: rank)
    } else {
        let fields = a[3] as! [String: Any]
        let admin = fields["promotedBy"].map { ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: [.canBanUsers]), promotedBy: peerId($0), canBeEditedByAccountPeer: true) }
        let ban = fields["restrictedBy"].map { ChannelParticipantBannedInfo(rights: TelegramChatBannedRights(flags: [.banSendText], untilDate: 9), restrictedBy: peerId($0), timestamp: 8, isMember: false) }
        original = .member(id: id, invitedAt: Int32(int(fields["invitedAt"]!)), adminInfo: admin, banInfo: ban, rank: rank, subscriptionUntilDate: (fields["until"] as? NSNumber)?.int32Value)
    }
    let value = EngineChannelParticipant(original)
    let shape: Any
    switch value {
    case let .creator(_, adminInfo, rank):
        shape = ["creator", adminInfo != nil, opt(rank)] as [Any]
    case let .member(_, invitedAt, adminInfo, banInfo, rank, until):
        shape = ["member", invitedAt, opt(adminInfo.map { key($0.promotedBy) }), opt(banInfo.map { key($0.restrictedBy) }), opt(rank), opt(until)] as [Any]
    }
    return [key(value.peerId), shape, value._asParticipant() == original] as [Any]
}

private func limits() -> Any {
    let engine = EngineConfiguration.Limits(maxGroupMemberCount: 1, maxSupergroupMemberCount: 2, maxMessageForwardBatchSize: 3, maxRecentStickerCount: 4,
        maxMessageEditingInterval: 5, canRemoveIncomingMessagesInPrivateChats: true, maxMessageRevokeInterval: 6, maxMessageRevokeIntervalInPrivateChats: 7)
    let value = engine._asLimits()
    let defaults = EngineConfiguration.UserLimits.defaultValue
    return [
        [value.maxGroupMemberCount, value.maxSupergroupMemberCount, value.maxMessageForwardBatchSize, value.maxRecentStickerCount,
            value.maxMessageEditingInterval, value.canRemoveIncomingMessagesInPrivateChats, value.maxMessageRevokeInterval,
            value.maxMessageRevokeIntervalInPrivateChats] as [Any],
        EngineConfiguration.Limits(value) == engine,
        [defaults.maxPinnedChatCount, defaults.maxPinnedSavedChatCount, defaults.maxArchivedPinnedChatCount, defaults.maxChannelsCount,
            defaults.maxPublicLinksCount, defaults.maxSavedGifCount, defaults.maxFavedStickerCount, defaults.maxFoldersCount, defaults.maxFolderChatsCount,
            defaults.maxCaptionLength, defaults.maxUploadFileParts, defaults.maxAboutLength, defaults.maxAnimatedEmojisInText, defaults.maxReactionsPerMessage,
            defaults.maxSharedFolderInviteLinks, defaults.maxSharedFolderJoin, defaults.maxStoryCaptionLength, defaults.maxExpiringStoriesCount,
            defaults.maxStoriesWeeklyCount, defaults.maxStoriesMonthlyCount, defaults.maxStoriesSuggestedReactions, defaults.maxStoriesLinksCount,
            defaults.maxGiveawayChannelsCount, defaults.maxGiveawayCountriesCount, defaults.maxGiveawayPeriodSeconds,
            defaults.maxChannelRecommendationsCount, defaults.maxConferenceParticipantCount, defaults.maxBotsCreated, defaults.maxOwnedAITextStyles,
            defaults.maxMessageLength]
    ] as [Any]
}

private func readState(_ a: [Any]) -> Any {
    let states: [(MessageId.Namespace, PeerReadState)] = (a[0] as! [String]).enumerated().map { position, kind in
        let namespace = Int32(position)
        if kind == "index" {
            let index = MessageIndex(id: MessageId(peerId: PeerId(1), namespace: namespace, id: 5), timestamp: 6)
            return (namespace, .indexBased(maxIncomingReadIndex: index, maxOutgoingReadIndex: index, count: 2, markedUnread: false))
        }
        let read = Int32(kind == "read" ? 4 : 0)
        return (namespace, .idBased(maxIncomingReadId: read, maxOutgoingReadId: 0, maxKnownId: 4, count: 3, markedUnread: false))
    }
    let value = EnginePeerReadCounters(state: CombinedPeerReadState(states: states), isMuted: false)
    return [value.hasEverRead, value.count] as [Any]
}

func observeLinkedEngineDataViews(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = TelegramEngine(account: account)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "seed":
                _ = try host.terminal(account.postbox.transaction { transaction in
                    for item in a[1] as! [[Any]] {
                        seed(item, transaction: transaction)
                    }
                })
            case "maps":
                trace.append(try maps((a[1] as! [Any]).map(peerId), engine: engine, host: host))
            case "items":
                let cached = try host.first(engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: Int8(int(a[1])), id: valueKey(Int32(int(a[2]))))))
                let notice = try host.first(engine.data.get(TelegramEngine.EngineData.Item.Notices.Notice(key: NoticeEntryKey(namespace: valueKey(Int32(int(a[3]))), key: valueKey(Int32(int(a[4])))))))
                let tags = try host.first(engine.data.get(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags()))
                trace.append([opt(cached?.get(Note.self)?.text), opt(notice?.get(Note.self)?.text), tags] as [Any])
            case "channelParticipants":
                trace.append((a[1] as! [[Any]]).map(channelParticipant))
            case "limits":
                trace.append(limits())
            case "readStates":
                trace.append((a[1] as! [[Any]]).map(readState))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
