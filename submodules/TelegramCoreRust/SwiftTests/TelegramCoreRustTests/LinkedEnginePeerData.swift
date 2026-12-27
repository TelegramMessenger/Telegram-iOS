#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]
private typealias Items = TelegramEngine.EngineData.Item.Peer

private func field<T>(_ input: Fields, _ key: String) throws -> T {
    guard let value = input[key] as? T else {
        throw CocoaError(.coderValueNotFound)
    }
    return value
}

private func optional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func known<T>(_ value: EnginePeerCachedInfoItem<T>, _ encode: (T) -> Any) -> Any {
    switch value {
    case .unknown: return ["unknown"]
    case let .known(value): return ["known", encode(value)]
    }
}

private func peerId(_ input: Fields, _ key: String = "id") throws -> PeerId {
    PeerId(try field(input, key) as Int64)
}

private func stars(_ input: Fields?) throws -> StarsAmount? {
    guard let input else { return nil }
    return StarsAmount(value: try field(input, "value"), nanos: try field(input, "nanos"))
}

private func peer(_ input: Fields, host: OfflineAccountCase) throws -> Peer {
    let id = try peerId(input)
    let flags = input["flags"] as? Int32 ?? 0
    switch try field(input, "kind") as String {
    case "user":
        return host.fixtureUser(id.toInt64()).withUpdatedFlags(.init(rawValue: flags))
    case "channel":
        return TelegramChannel(
            id: id, accessHash: .personal(try field(input, "hash")), title: try field(input, "title"),
            username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
            info: .group(.init(flags: [])), flags: .init(rawValue: flags), restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: try stars(input["price"] as? Fields),
            linkedMonoforumId: (input["linked"] as? Int64).map(PeerId.init)
        )
    case "group":
        return TelegramGroup(
            id: id, title: try field(input, "title"), photo: [], participantCount: try field(input, "count"),
            role: .member, membership: .Member, flags: .init(rawValue: flags), defaultBannedRights: nil,
            migrationReference: nil, creationDate: 0, version: 0
        )
    case "secret":
        return TelegramSecretChat(
            id: id, creationDate: try field(input, "created"), regularPeerId: try peerId(input, "regular"),
            accessHash: try field(input, "hash"), role: .participant, embeddedState: .terminated,
            messageAutoremoveTimeout: nil
        )
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func image(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id),
        representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func userPhoto(_ value: Any?) -> CachedPeerProfilePhoto {
    guard let value else { return .unknown }
    return .known((value as? Int64).map(image))
}

private func participant(_ input: Fields) throws -> GroupParticipant {
    let id = try peerId(input)
    let rank = input["rank"] as? String
    switch try field(input, "role") as String {
    case "creator": return .creator(id: id, rank: rank)
    case "admin": return .admin(id: id, invitedBy: try peerId(input, "inviter"), invitedAt: try field(input, "date"), rank: rank)
    case "member": return .member(id: id, invitedBy: try peerId(input, "inviter"), invitedAt: try field(input, "date"), rank: rank)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func cached(_ input: Fields) throws -> CachedPeerData {
    let flags = input["flags"] as? Int32 ?? 0
    let about = input["about"] as? String
    switch try field(input, "kind") as String {
    case "user":
        return CachedUserData().withUpdatedFlags(.init(rawValue: flags)).withUpdatedAbout(about)
            .withUpdatedIsBlocked(input["blocked"] as? Bool ?? false)
            .withUpdatedPhoto(userPhoto(input["photo"]))
            .withUpdatedPersonalPhoto(userPhoto(input["personalPhoto"]))
            .withUpdatedFallbackPhoto(userPhoto(input["publicPhoto"]))
            .withUpdatedVideoCallsAvailable(input["videoCalls"] as? Bool ?? false)
            .withUpdatedCallsPrivate(input["callsPrivate"] as? Bool ?? false)
            .withUpdatedVoiceMessagesAvailable(input["voiceMessages"] as? Bool ?? true)
            .withUpdatedCommonGroupCount(input["commonGroups"] as? Int32 ?? 0)
            .withUpdatedSendPaidMessageStars(try stars(input["price"] as? Fields))
    case "channel":
        let discussion: CachedChannelData.LinkedDiscussionPeerId
        if let value = input["discussion"] {
            discussion = .known((value as? Int64).map(PeerId.init))
        } else {
            discussion = .unknown
        }
        return CachedChannelData().withUpdatedFlags(.init(rawValue: flags)).withUpdatedAbout(about)
            .withUpdatedParticipantsSummary(.init(memberCount: input["count"] as? Int32, adminCount: nil, bannedCount: nil, kickedCount: nil))
            .withUpdatedPhoto((input["photo"] as? Int64).map(image))
            .withUpdatedLinkedDiscussionPeerId(discussion)
            .withUpdatedBoostsToUnrestrict(input["boostsNeeded"] as? Int32)
            .withUpdatedAppliedBoosts(input["boostsApplied"] as? Int32)
            .withUpdatedSendPaidMessageStars(try stars(input["price"] as? Fields))
    case "group":
        let participants = try (input["participants"] as? [Fields]).map { records in
            CachedGroupParticipants(participants: try records.map(participant), version: try field(input, "version"))
        }
        return CachedGroupData().withUpdatedFlags(.init(rawValue: flags)).withUpdatedAbout(about)
            .withUpdatedPhoto((input["photo"] as? Int64).map(image))
            .withUpdatedParticipants(participants)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func notifications(_ input: Fields?) -> TelegramPeerNotificationSettings {
    guard let input else { return .defaultSettings }
    let defaults = TelegramPeerNotificationSettings.defaultSettings
    let mute = input["until"] as? Int32
    let sound = input["sound"]
    let previews = input["previews"] as? Bool
    return TelegramPeerNotificationSettings(
        muteState: mute.map { .muted(until: $0) } ?? defaults.muteState,
        messageSound: (sound as? Int64).map { .cloud(fileId: $0) } ?? (sound is NSNull ? PeerMessageSound.none : defaults.messageSound),
        displayPreviews: previews.map { $0 ? .show : .hide } ?? defaults.displayPreviews,
        storySettings: defaults.storySettings
    )
}

private func notificationValue(_ value: EnginePeer.NotificationSettings) -> Any {
    let mute: Any
    switch value.muteState {
    case .default: mute = "default"
    case .unmuted: mute = "unmuted"
    case let .muted(until): mute = until
    }
    let sound: Any
    switch value.messageSound {
    case .default: sound = "default"
    case .none: sound = "none"
    case let .cloud(fileId): sound = ["cloud", fileId] as [Any]
    case let .bundledModern(id): sound = ["modern", id] as [Any]
    case let .bundledClassic(id): sound = ["classic", id] as [Any]
    }
    let previews: String
    switch value.displayPreviews {
    case .default: previews = "default"
    case .show: previews = "show"
    case .hide: previews = "hide"
    }
    return [mute, sound, previews]
}

private func query(_ name: String, ids: [PeerId], data: TelegramEngine.EngineData, host: OfflineAccountCase) throws -> [Any] {
    func read<T: TelegramEngineDataItem & TelegramEngineMapKeyDataItem>(_ build: (PeerId) -> T, _ encode: (T.Result) -> Any) throws -> [Any] {
        try host.first(data.get(EngineDataList(ids.map(build)))).map(encode)
    }
    func photo(_ value: EnginePeerCachedInfoItem<TelegramMediaImage?>) -> Any {
        known(value) { optional($0?.imageId.id) }
    }
    func price(_ value: StarsAmount?) -> Any {
        optional(value.map { ["value": $0.value, "nanos": $0.nanos] as Fields })
    }
    switch name {
    case "peer": return try read(Items.Peer.init(id:)) { optional($0?.id.toInt64()) }
    case "main": return try read(Items.MainPeer.init(id:)) { optional($0?.id.toInt64()) }
    case "rendered": return try read(Items.RenderedPeer.init(id:)) { value in
        optional(value.map {
            [$0.peerId.toInt64(), $0.peers.keys.map { $0.toInt64() }.sorted(), optional($0.chatOrMonoforumMainPeer?.id.toInt64())] as [Any]
        })
    }
    case "presence": return try read(Items.Presence.init(id:)) { value in
        optional(value.map {
            let status: Any
            switch $0.status {
            case let .present(until): status = ["present", until] as [Any]
            case let .recently(hidden): status = ["recently", hidden] as [Any]
            case let .lastWeek(hidden): status = ["lastWeek", hidden] as [Any]
            case let .lastMonth(hidden): status = ["lastMonth", hidden] as [Any]
            case .longTimeAgo: status = ["longTimeAgo"]
            }
            return [$0.lastActivity, status]
        })
    }
    case "notifications": return try read(Items.NotificationSettings.init(id:), notificationValue)
    case "contact": return try read(Items.IsContact.init(id:)) { $0 }
    case "autoTranslate": return try read(Items.AutoTranslateEnabled.init(id:)) { $0 }
    case "count": return try read(Items.ParticipantCount.init(id:), optional)
    case "about": return try read(Items.AboutText.init(id:)) { known($0, optional) }
    case "discussion": return try read(Items.LinkedDiscussionPeerId.init(id:)) { known($0) { optional($0?.toInt64()) } }
    case "participants": return try read(Items.LegacyGroupParticipants.init(id:)) { value in
        known(value) { participants in
            participants.map { participant -> [Any] in
                switch participant {
                case let .creator(id, rank): return ["creator", id.toInt64(), optional(rank)]
                case let .admin(id, inviter, date, rank): return ["admin", id.toInt64(), inviter.toInt64(), date, optional(rank)]
                case let .member(id, inviter, date, rank): return ["member", id.toInt64(), inviter.toInt64(), date, optional(rank)]
                }
            }
        }
    }
    case "photo": return try read(Items.Photo.init(id:), photo)
    case "personalPhoto": return try read(Items.PersonalPhoto.init(id:), photo)
    case "publicPhoto": return try read(Items.PublicPhoto.init(id:), photo)
    case "paidStars": return try read(Items.SendPaidMessageStars.init(id:), price)
    case "channelPrice": return try read(Items.SendMessageToChannelPrice.init(id:), price)
    case "canAvoidRestrictions": return try read(Items.CanAvoidGroupRestrictions.init(id:)) { $0 }
    case "copyProtection": return try read(Items.CopyProtectionEnabled.init(id:)) { $0 }
    case "myCopyProtection": return try read(Items.MyCopyProtectionEnabled.init(id:)) { $0 }
    case "translationHidden": return try read(Items.TranslationHidden.init(id:)) { $0 }
    case "premiumRequired": return try read(Items.IsPremiumRequiredForMessaging.init(id:)) { $0 }
    case "blocked": return try read(Items.IsBlocked.init(id:)) { known($0) { $0 } }
    case "storiesBlocked": return try read(Items.IsBlockedFromStories.init(id:)) { known($0) { $0 } }
    case "videoCalls": return try read(Items.AreVideoCallsAvailable.init(id:)) { $0 }
    case "voiceCalls": return try read(Items.AreVoiceCallsAvailable.init(id:)) { $0 }
    case "voiceMessages": return try read(Items.AreVoiceMessagesAvailable.init(id:)) { $0 }
    case "commonGroups": return try read(Items.CommonGroupCount.init(id:), optional)
    case "storyStats":
        let items = ids.map(Items.StoryStats.init(id:))
        let values = try host.first(data.get(EngineDataMap(items)))
        return items.map { item in
            [item.mapKey.toInt64(), optional((values[item.mapKey] ?? nil).map {
                [$0.totalCount, $0.unseenCount, $0.hasUnseenCloseFriends, $0.hasLiveItems] as [Any]
            })] as [Any]
        }
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func storedThread(_ input: Fields) throws -> StoredMessageHistoryThreadInfo? {
    switch try field(input, "kind") as String {
    case "remove":
        return nil
    case "unrelated":
        guard let entry = CodableEntry(EngineDisplaySavedChatsAsTopics(value: try field(input, "value"))) else {
            throw CocoaError(.coderInvalidValue)
        }
        return StoredMessageHistoryThreadInfo(data: entry, summary: .init(totalUnreadCount: try field(input, "unread"),
            isMarkedUnread: try field(input, "marked"), mutedUntil: try field(input, "until"), maxOutgoingReadId: try field(input, "outgoing")))
    case "topic":
        let value = MessageHistoryThreadData(
            creationDate: try field(input, "created"), isOwnedByMe: try field(input, "owned"), author: try peerId(input, "author"),
            info: .init(title: try field(input, "title"), icon: input["icon"] as? Int64, iconColor: try field(input, "color")),
            incomingUnreadCount: try field(input, "unread"), isMarkedUnread: try field(input, "marked"),
            maxIncomingReadId: try field(input, "incoming"), maxKnownMessageId: try field(input, "known"),
            maxOutgoingReadId: try field(input, "outgoing"), isClosed: try field(input, "closed"), isHidden: try field(input, "hidden"),
            notificationSettings: notifications(input["settings"] as? Fields), isMessageFeeRemoved: try field(input, "feeRemoved")
        )
        guard let record = StoredMessageHistoryThreadInfo(value) else { throw CocoaError(.coderInvalidValue) }
        return record
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func threadValue(_ value: MessageHistoryThreadData) -> [Any] {
    [value.info.title, value.author.toInt64(), optional(value.info.icon), value.info.iconColor, value.isOwnedByMe,
     value.isClosed, value.isHidden, value.isMessageFeeRemoved, value.incomingUnreadCount, value.isMarkedUnread,
     value.maxIncomingReadId, value.maxKnownMessageId, value.maxOutgoingReadId, value.creationDate]
}

private func story(_ input: Fields) throws -> StoryItemsTableEntry {
    let id: Int32 = try field(input, "id")
    let expires: Int32 = try field(input, "expires")
    let close: Bool = try field(input, "close")
    let live: Bool = try field(input, "live")
    let item = Stories.StoredItem.placeholder(.init(id: id, timestamp: try field(input, "timestamp"),
        expirationTimestamp: expires, isCloseFriends: close, isLiveItem: live))
    guard let entry = CodableEntry(item) else { throw CocoaError(.coderInvalidValue) }
    return StoryItemsTableEntry(value: entry, id: id, expirationTimestamp: expires, isCloseFriends: close, isLiveStream: live)
}

private func privacyValue(_ value: TelegramPaidReactionPrivacy) -> Any {
    switch value {
    case .default: return ["default"]
    case .anonymous: return ["anonymous"]
    case let .peer(id): return ["peer", id.toInt64()] as [Any]
    }
}

private func privacyEntry(_ input: Fields) throws -> CodableEntry? {
    let entry: CodableEntry?
    switch try field(input, "kind") as String {
    case "remove": return nil
    case "default": entry = CodableEntry(StarsReactionDefaultToPrivateData(privacy: .default))
    case "anonymous": entry = CodableEntry(StarsReactionDefaultToPrivateData(privacy: .anonymous))
    case "peer": entry = CodableEntry(StarsReactionDefaultToPrivateData(privacy: .peer(try peerId(input))))
    case "unrelated": entry = CodableEntry(EngineDisplaySavedChatsAsTopics(value: try field(input, "value")))
    default: throw CocoaError(.featureUnsupported)
    }
    guard let entry else { throw CocoaError(.coderInvalidValue) }
    return entry
}

func observeLinkedEnginePeerData(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let data = TelegramEngine(account: account).data
        let actions: [Fields] = try field(input, "actions")
        func write(_ apply: @escaping (Transaction) -> Void) throws {
            trace.append(try host.terminal(account.postbox.transaction(apply)))
        }
        for action in actions {
            switch try field(action, "op") as String {
            case "peers":
                let rows: [Fields] = try field(action, "rows")
                let peers = try rows.map { try peer($0, host: host) }
                try write { updatePeersCustom(transaction: $0, peers: peers, update: { _, updated in updated }) }
            case "cache":
                let rows: [Fields] = try field(action, "rows")
                let entries = try Dictionary(uniqueKeysWithValues: rows.map { (try peerId($0), try cached($0)) })
                try write { $0.updatePeerCachedData(peerIds: Set(entries.keys)) { id, _ in entries[id] } }
            case "presence":
                let id = try peerId(action)
                let until: Int32 = try field(action, "until")
                let activity: Int32 = try field(action, "activity")
                let presence = TelegramUserPresence(status: .present(until: until), lastActivity: activity)
                try write { $0.updatePeerPresencesInternal(presences: [id: presence], merge: { _, updated in updated }) }
            case "contacts":
                let ids: [Int64] = try field(action, "ids")
                try write { $0.replaceContactPeerIds(Set(ids.map(PeerId.init))) }
            case "notifications":
                let id = try peerId(action)
                let settings = notifications(action["settings"] as? Fields)
                try write { $0.updateCurrentPeerNotificationSettings([id: settings]) }
            case "query":
                let ids: [Int64] = try field(action, "ids")
                let names: [String] = try field(action, "items")
                trace.append(try names.map { try query($0, ids: ids.map(PeerId.init), data: data, host: host) })
            case "threads":
                let rows: [Fields] = try field(action, "rows")
                let records = try rows.map { (try peerId($0), try field($0, "thread") as Int64, try storedThread($0), $0["message"] as? Fields) }
                let messages = try records.compactMap { (id, thread, _, message) -> StoreMessage? in
                    guard let message else { return nil }
                    return StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: try field(message, "id")),
                        customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: try field(message, "timestamp"),
                        flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
                        text: try field(message, "text"), attributes: [], media: [])
                }
                try write { transaction in
                    if !messages.isEmpty { _ = transaction.addMessages(messages, location: .UpperHistoryBlock) }
                    for (id, thread, record, _) in records {
                        transaction.setMessageHistoryThreadInfo(peerId: id, threadId: thread, info: record)
                    }
                }
            case "queryThreads":
                let rows: [Fields] = try field(action, "rows")
                let items = try rows.map { try Items.ThreadData(id: peerId($0), threadId: field($0, "thread")) }
                let values = try host.first(data.get(EngineDataMap(items)))
                trace.append(try items.map { item -> [Any] in
                    let key = item.mapKey
                    let settings = try host.first(data.get(Items.ThreadNotificationSettings(id: key.id, threadId: key.threadId)))
                    return [key.id.toInt64(), key.threadId, optional((values[key] ?? nil).map(threadValue)), notificationValue(settings)]
                })
            case "storyItems":
                let id = try peerId(action)
                let rows: [Fields] = try field(action, "rows")
                let records = try rows.map(story)
                try write { $0.setStoryItems(peerId: id, items: records) }
            case "inexactStoryMax":
                let id = try peerId(action)
                if let max = action["max"] as? Int32 {
                    let live: Bool = try field(action, "live")
                    try write { $0.setStoryItemsInexactMaxId(peerId: id, id: max, hasLiveItems: live) }
                } else {
                    try write { $0.clearStoryItemsInexactMaxId(peerId: id) }
                }
            case "storyRead":
                let id = try peerId(action)
                let state = Stories.PeerState(maxReadId: try field(action, "max")).postboxRepresentation
                try write { $0.setPeerStoryState(peerId: id, state: state) }
            case "privacy":
                let entry = try privacyEntry(action)
                let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.starsReactionDefaultToPrivate,
                    key: StarsReactionDefaultToPrivateData.key())
                try write {
                    if let entry { $0.putItemCacheEntry(id: id, entry: entry) }
                    else { $0.removeItemCacheEntry(id: id) }
                }
            case "queryPrivacy":
                trace.append(privacyValue(try host.first(data.get(Items.StarsReactionDefaultPrivacy()))))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
