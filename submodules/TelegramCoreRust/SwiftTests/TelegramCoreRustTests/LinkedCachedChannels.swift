#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedCachedChannelDecode<T: Decodable>(_ value: Any?) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: [value ?? NSNull()])
    return try JSONDecoder().decode([T].self, from: data)[0]
}

private func linkedCachedChannelJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedCachedChannelEncode<T: Encodable>(_ value: T?) throws -> Any {
    guard let value else { return NSNull() }
    return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
}

private func linkedCachedChannelPeer(_ value: Any?) throws -> PeerId? {
    let id: Int64? = try linkedCachedChannelDecode(value)
    return id.map { PeerId($0) }
}

private struct LinkedCachedChannelKnown<T: Decodable>: Decodable {
    let value: T?
}

private struct LinkedCachedChannelMessage: Decodable {
    let peer: Int64
    let namespace: Int32
    let id: Int32

    var message: MessageId {
        MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }

    static func observe(_ message: MessageId) -> [String: Any] {
        ["peer": message.peerId.toInt64(), "namespace": message.namespace, "id": message.id]
    }
}

private struct LinkedCachedChannelSummary: Decodable {
    let member: Int32?
    let admin: Int32?
    let banned: Int32?
    let kicked: Int32?

    var summary: CachedChannelParticipantsSummary {
        CachedChannelParticipantsSummary(memberCount: member, adminCount: admin, bannedCount: banned, kickedCount: kicked)
    }

    static func observe(_ summary: CachedChannelParticipantsSummary) -> [String: Any] {
        [
            "member": linkedCachedChannelJSON(summary.memberCount), "admin": linkedCachedChannelJSON(summary.adminCount),
            "banned": linkedCachedChannelJSON(summary.bannedCount), "kicked": linkedCachedChannelJSON(summary.kickedCount)
        ]
    }
}

private struct LinkedCachedChannelCall: Decodable {
    let id: String
    let accessHash: String
    let title: String?
    let scheduleTimestamp: Int32?
    let subscribed: Bool
    let isStream: Bool?

    func call() throws -> CachedChannelData.ActiveCall {
        guard let callId = Int64(id), let hash = Int64(accessHash) else { throw CocoaError(.coderReadCorrupt) }
        return .init(id: callId, accessHash: hash, title: title, scheduleTimestamp: scheduleTimestamp, subscribedToScheduled: subscribed, isStream: isStream)
    }

    static func observe(_ call: CachedChannelData.ActiveCall) -> [String: Any] {
        [
            "id": String(call.id), "accessHash": String(call.accessHash), "title": linkedCachedChannelJSON(call.title),
            "scheduleTimestamp": linkedCachedChannelJSON(call.scheduleTimestamp), "subscribed": call.subscribedToScheduled,
            "isStream": linkedCachedChannelJSON(call.isStream)
        ]
    }
}

private struct LinkedCachedChannelCallReference: Decodable {
    let id: String
    let accessHash: String

    func refresh(_ previous: CachedChannelData.ActiveCall?) throws -> CachedChannelData.ActiveCall {
        guard let callId = Int64(id), let hash = Int64(accessHash) else { throw CocoaError(.coderReadCorrupt) }
        return .init(fullPeerCallId: callId, accessHash: hash, previous: previous)
    }
}

private struct LinkedCachedChannelLocation: Decodable {
    let latitude: Double
    let longitude: Double
    let address: String

    var location: PeerGeoLocation {
        PeerGeoLocation(latitude: latitude, longitude: longitude, address: address)
    }

    static func observe(_ location: PeerGeoLocation) -> [String: Any] {
        ["latitude": location.latitude, "longitude": location.longitude, "address": location.address]
    }
}

private struct LinkedCachedChannelBot: Decodable {
    let peer: Int64
    let description: String

    var bot: CachedPeerBotInfo {
        CachedPeerBotInfo(
            peerId: PeerId(peer),
            botInfo: BotInfo(description: description, photo: nil, video: nil, commands: [], menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil)
        )
    }
}

private struct LinkedCachedChannelMedia: Decodable {
    let namespace: Int32
    let id: Int64

    var photo: TelegramMediaImage {
        TelegramMediaImage(
            imageId: MediaId(namespace: namespace, id: id), representations: [], immediateThumbnailData: nil,
            reference: nil, partialReference: nil, flags: []
        )
    }
}

private struct LinkedCachedChannelPack: Decodable {
    let namespace: Int32
    let id: Int64
    let flags: Int32
    let accessHash: Int64
    let title: String
    let shortName: String
    let hash: Int32
    let count: Int32

    var pack: StickerPackCollectionInfo {
        StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: namespace, id: id), flags: .init(rawValue: flags), accessHash: accessHash,
            title: title, shortName: shortName, thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: hash, count: count
        )
    }
}

private struct LinkedCachedChannelLegacy: Decodable {
    let int32: [String: Int32]?
    let int64: [String: Int64]?
    let strings: [String: String]?
    let stringArrays: [String: [String]]?
    let status: [String: Int32]?
    let reactionSettings: [String: PeerReactionSettings]?
    let allowedReactionSets: [String: PeerAllowedReactions]?

    func channel() -> CachedChannelData {
        let encoder = PostboxEncoder()
        for (key, value) in int32 ?? [:] { encoder.encodeInt32(value, forKey: key) }
        for (key, value) in int64 ?? [:] { encoder.encodeInt64(value, forKey: key) }
        for (key, value) in strings ?? [:] { encoder.encodeString(value, forKey: key) }
        for (key, value) in stringArrays ?? [:] { encoder.encodeStringArray(value, forKey: key) }
        for (key, value) in status ?? [:] { encoder.encodeObject(PeerStatusSettings(flags: .init(rawValue: value)), forKey: key) }
        for (key, value) in reactionSettings ?? [:] { encoder.encode(value, forKey: key) }
        for (key, value) in allowedReactionSets ?? [:] { encoder.encode(value, forKey: key) }
        return CachedChannelData(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
    }
}

private func linkedCachedChannelUpdate(_ channel: CachedChannelData, _ update: [String: Any]) throws -> CachedChannelData {
    let value = update["value"]
    switch update["field"] as? String {
    case "isNotAccessible": return channel.withUpdatedIsNotAccessible(try linkedCachedChannelDecode(value))
    case "flags": return channel.withUpdatedFlags(.init(rawValue: try linkedCachedChannelDecode(value)))
    case "about": return channel.withUpdatedAbout(try linkedCachedChannelDecode(value))
    case "summary":
        let spec: LinkedCachedChannelSummary = try linkedCachedChannelDecode(value)
        return channel.withUpdatedParticipantsSummary(spec.summary)
    case "exportedInvitation": return channel.withUpdatedExportedInvitation(try linkedCachedChannelDecode(value))
    case "botInfos":
        let specs: [LinkedCachedChannelBot] = try linkedCachedChannelDecode(value)
        return channel.withUpdatedBotInfos(specs.map(\.bot))
    case "peerStatusFlags":
        let flags: Int32? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedPeerStatusSettings(flags.map { PeerStatusSettings(flags: .init(rawValue: $0)) })
    case "pinnedMessage":
        let spec: LinkedCachedChannelMessage? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedPinnedMessageId(spec?.message)
    case "stickerPack":
        let spec: LinkedCachedChannelPack? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedStickerPack(spec?.pack)
    case "minAvailableMessage":
        let spec: LinkedCachedChannelMessage? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedMinAvailableMessageId(spec?.message)
    case "migration":
        let spec: LinkedCachedChannelMessage? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedMigrationReference(spec.map { ChannelMigrationReference(maxMessageId: $0.message) })
    case "discussion":
        let state: LinkedCachedChannelKnown<Int64>? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedLinkedDiscussionPeerId(state.map { .known($0.value.map { PeerId($0) }) } ?? .unknown)
    case "location":
        let spec: LinkedCachedChannelLocation? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedPeerGeoLocation(spec?.location)
    case "slowModeTimeout": return channel.withUpdatedSlowModeTimeout(try linkedCachedChannelDecode(value))
    case "slowModeValidUntil": return channel.withUpdatedSlowModeValidUntilTimestamp(try linkedCachedChannelDecode(value))
    case "hasScheduledMessages": return channel.withUpdatedHasScheduledMessages(try linkedCachedChannelDecode(value))
    case "autoremoveTimeout":
        let state: LinkedCachedChannelKnown<Int32>? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedAutoremoveTimeout(state.map { .known($0.value.map { .init(peerValue: $0) }) } ?? .unknown)
    case "statsDatacenterId": return channel.withUpdatedStatsDatacenterId(try linkedCachedChannelDecode(value))
    case "invitedBy": return channel.withUpdatedInvitedBy(try linkedCachedChannelPeer(value))
    case "invitedOn": return channel.withUpdatedInvitedOn(try linkedCachedChannelDecode(value))
    case "photo":
        let spec: LinkedCachedChannelMedia? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedPhoto(spec?.photo)
    case "activeCall":
        let spec: LinkedCachedChannelCall? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedActiveCall(try spec?.call())
    case "callJoinPeerId": return channel.withUpdatedCallJoinPeerId(try linkedCachedChannelPeer(value))
    case "pendingSuggestions": return channel.withUpdatedPendingSuggestions(try linkedCachedChannelDecode(value))
    case "chatTheme": return channel.withUpdatedChatTheme(try linkedCachedChannelDecode(value))
    case "inviteRequestsPending": return channel.withUpdatedInviteRequestsPending(try linkedCachedChannelDecode(value))
    case "sendAsPeerId": return channel.withUpdatedSendAsPeerId(try linkedCachedChannelPeer(value))
    case "reactionSettings":
        let settings: PeerReactionSettings? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedReactionSettings(settings.map { .known($0) } ?? .unknown)
    case "membersHidden":
        let hidden: Bool? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedMembersHidden(hidden.map { .known(PeerMembersHidden(value: $0)) } ?? .unknown)
    case "viewForumAsMessages":
        let messages: Bool? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedViewForumAsMessages(messages.map { .known($0) } ?? .unknown)
    case "wallpaperColor":
        let color: UInt32? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedWallpaper(color.map { .color($0) })
    case "boostsToUnrestrict": return channel.withUpdatedBoostsToUnrestrict(try linkedCachedChannelDecode(value))
    case "appliedBoosts": return channel.withUpdatedAppliedBoosts(try linkedCachedChannelDecode(value))
    case "emojiPack":
        let spec: LinkedCachedChannelPack? = try linkedCachedChannelDecode(value)
        return channel.withUpdatedEmojiPack(spec?.pack)
    case "verification": return channel.withUpdatedVerification(try linkedCachedChannelDecode(value))
    case "starGiftsCount": return channel.withUpdatedStarGiftsCount(try linkedCachedChannelDecode(value))
    case "sendPaidMessageStars": return channel.withUpdatedSendPaidMessageStars(try linkedCachedChannelDecode(value))
    case "mainProfileTab": return channel.withUpdatedMainProfileTab(try linkedCachedChannelDecode(value))
    case "guardBotId": return channel.withUpdatedGuardBotId(try linkedCachedChannelPeer(value))
    case "shareTheme": return channel.withUpdatedShareTheme(try linkedCachedChannelDecode(value))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedCachedChannelSnapshot(_ channel: CachedChannelData, _ fields: [String]) throws -> [String: Any] {
    var result: [String: Any] = [:]
    for field in fields {
        switch field {
        case "isNotAccessible": result[field] = channel.isNotAccessible
        case "flags": result[field] = channel.flags.rawValue
        case "summary": result[field] = LinkedCachedChannelSummary.observe(channel.participantsSummary)
        case "peerStatusFlags": result[field] = linkedCachedChannelJSON(channel.peerStatusSettings?.flags.rawValue)
        case "pinnedMessage": result[field] = linkedCachedChannelJSON(channel.pinnedMessageId.map(LinkedCachedChannelMessage.observe))
        case "minAvailableMessage": result[field] = linkedCachedChannelJSON(channel.minAvailableMessageId.map(LinkedCachedChannelMessage.observe))
        case "associatedHistoryMessage": result[field] = linkedCachedChannelJSON(channel.associatedHistoryMessageId.map(LinkedCachedChannelMessage.observe))
        case "discussion":
            switch channel.linkedDiscussionPeerId {
            case .unknown: result[field] = NSNull()
            case let .known(peer): result[field] = ["value": linkedCachedChannelJSON(peer?.toInt64())]
            }
        case "autoremoveTimeout":
            switch channel.autoremoveTimeout {
            case .unknown: result[field] = NSNull()
            case let .known(value): result[field] = ["value": linkedCachedChannelJSON(value?.peerValue)]
            }
        case "location": result[field] = linkedCachedChannelJSON(channel.peerGeoLocation.map(LinkedCachedChannelLocation.observe))
        case "activeCall": result[field] = linkedCachedChannelJSON(channel.activeCall.map(LinkedCachedChannelCall.observe))
        case "statsDatacenterId": result[field] = channel.statsDatacenterId
        case "hasScheduledMessages": result[field] = channel.hasScheduledMessages
        case "invitedBy": result[field] = linkedCachedChannelJSON(channel.invitedBy?.toInt64())
        case "sendAsPeerId": result[field] = linkedCachedChannelJSON(channel.sendAsPeerId?.toInt64())
        case "callJoinPeerId": result[field] = linkedCachedChannelJSON(channel.callJoinPeerId?.toInt64())
        case "botPeerIds": result[field] = channel.botInfos.map { $0.peerId.toInt64() }
        case "peerIds": result[field] = channel.peerIds.map { $0.toInt64() }.sorted()
        case "messageIds": result[field] = channel.messageIds.sorted().map(LinkedCachedChannelMessage.observe)
        case "chatTheme": result[field] = try linkedCachedChannelEncode(channel.chatTheme)
        case "reactionSettings": result[field] = try linkedCachedChannelEncode(channel.reactionSettings.knownValue)
        case "membersHidden": result[field] = linkedCachedChannelJSON(channel.membersHidden.knownValue?.value)
        case "viewForumAsMessages": result[field] = linkedCachedChannelJSON(channel.viewForumAsMessages.knownValue)
        case "wallpaperColor":
            if case let .color(color)? = channel.wallpaper {
                result[field] = color
            } else {
                result[field] = NSNull()
            }
        case "starGiftsCount": result[field] = linkedCachedChannelJSON(channel.starGiftsCount)
        case "sendPaidMessageStars": result[field] = try linkedCachedChannelEncode(channel.sendPaidMessageStars)
        case "mainProfileTab": result[field] = linkedCachedChannelJSON(channel.mainProfileTab?.rawValue)
        case "shareTheme": result[field] = try linkedCachedChannelEncode(channel.shareTheme)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return result
}

private func linkedCachedChannelWire(_ data: Data, _ fields: [String: String]) throws -> [String: Any] {
    var result: [String: Any] = [:]
    for (key, type) in fields {
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
        switch type {
        case "nil": result[key] = decoder.decodeNilForKey(key)
        case "present": result[key] = decoder.containsKey(key)
        case "int32": result[key] = linkedCachedChannelJSON(decoder.decodeOptionalInt32ForKey(key))
        case "int64": result[key] = linkedCachedChannelJSON(decoder.decodeOptionalInt64ForKey(key))
        case "decimal": result[key] = linkedCachedChannelJSON(decoder.decodeOptionalInt64ForKey(key).map { String($0) })
        case "bool": result[key] = linkedCachedChannelJSON(decoder.decodeOptionalBoolForKey(key))
        case "string": result[key] = linkedCachedChannelJSON(decoder.decodeOptionalStringForKey(key))
        case "strings": result[key] = linkedCachedChannelJSON(decoder.decodeOptionalStringArrayForKey(key))
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return result
}

private func linkedCachedChannelPostbox<T: PostboxCoding>(_ value: T) -> Data {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return encoder.makeData()
}

private func linkedCachedChannelSummary(_ input: [String: Any]) throws -> [String: Any] {
    let spec: LinkedCachedChannelSummary = try linkedCachedChannelDecode(input["summary"])
    let original = spec.summary
    let updates = input["updates"] as? [[String: Any]] ?? []
    let updated = try updates.reduce(original) { summary, update in
        let value: Int32? = try linkedCachedChannelDecode(update["value"])
        switch update["field"] as? String {
        case "member": return summary.withUpdatedMemberCount(value)
        case "admin": return summary.withUpdatedAdminCount(value)
        case "banned": return summary.withUpdatedBannedCount(value)
        case "kicked": return summary.withUpdatedKickedCount(value)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let data = linkedCachedChannelPostbox(updated)
    let restored = CachedChannelParticipantsSummary(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
    return [
        "original": LinkedCachedChannelSummary.observe(original), "updated": LinkedCachedChannelSummary.observe(updated),
        "restored": LinkedCachedChannelSummary.observe(restored), "wire": try linkedCachedChannelWire(data, linkedCachedChannelDecode(input["wire"]))
    ]
}

private func linkedCachedChannelCall(_ input: [String: Any]) throws -> [String: Any] {
    let previous: LinkedCachedChannelCall? = try linkedCachedChannelDecode(input["previous"])
    let next: LinkedCachedChannelCallReference = try linkedCachedChannelDecode(input["next"])
    let original = try previous?.call()
    let updated = try next.refresh(original)
    let data = linkedCachedChannelPostbox(updated)
    return [
        "previous": linkedCachedChannelJSON(original.map(LinkedCachedChannelCall.observe)),
        "refreshed": LinkedCachedChannelCall.observe(updated),
        "restored": LinkedCachedChannelCall.observe(.init(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))),
        "wire": try linkedCachedChannelWire(data, linkedCachedChannelDecode(input["wire"]))
    ]
}

func observeLinkedCachedChannels(_ input: [String: Any]) throws -> Any {
    let operation = input["op"] as? String
    if operation == "summary" { return try linkedCachedChannelSummary(input) }
    if operation == "refreshCall" { return try linkedCachedChannelCall(input) }

    let legacy: LinkedCachedChannelLegacy? = try linkedCachedChannelDecode(input["legacy"])
    let initial = legacy?.channel() ?? CachedChannelData()
    let setup = input["setup"] as? [[String: Any]] ?? []
    let original = try setup.reduce(initial, linkedCachedChannelUpdate)
    let fields = input["fields"] as? [String] ?? []
    switch operation {
    case "snapshot": return try linkedCachedChannelSnapshot(original, fields)
    case "copy":
        let updates = input["updates"] as? [[String: Any]] ?? []
        let updated = try updates.reduce(original, linkedCachedChannelUpdate)
        return [
            "original": try linkedCachedChannelSnapshot(original, fields), "updated": try linkedCachedChannelSnapshot(updated, fields),
            "sameInstance": updated === original
        ] as [String: Any]
    case "postbox":
        initializeAccountManagement()
        let data = linkedCachedChannelPostbox(original)
        let restored = CachedChannelData(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        return [
            "wire": try linkedCachedChannelWire(data, linkedCachedChannelDecode(input["wire"])),
            "restored": try linkedCachedChannelSnapshot(restored, fields), "equal": original.isEqual(to: restored)
        ] as [String: Any]
    case "equal":
        let updates = input["updates"] as? [[String: Any]] ?? []
        return original.isEqual(to: try updates.reduce(original, linkedCachedChannelUpdate))
    case "equalToGroup": return original.isEqual(to: CachedGroupData())
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif
