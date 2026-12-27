#if RUST_REFERENCE
import FlatBuffers
import FlatSerialization
import Foundation
import Postbox
@testable import TelegramCore

private struct LinkedChannelInfo: Decodable {
    enum Kind: String, Decodable {
        case broadcast, group
    }

    let kind: Kind
    let flags: Int32

    var value: TelegramChannelInfo {
        switch kind {
        case .broadcast: return .broadcast(.init(flags: .init(rawValue: flags)))
        case .group: return .group(.init(flags: .init(rawValue: flags)))
        }
    }
}

private struct LinkedChannelHash: Decodable {
    enum Kind: String, Decodable {
        case personal, genericPublic
    }

    let kind: Kind
    let value: Int64

    var hash: TelegramPeerAccessHash {
        switch kind {
        case .personal: return .personal(value)
        case .genericPublic: return .genericPublic(value)
        }
    }
}

private struct LinkedChannelBan: Decodable {
    let flags: Int32
    let untilDate: Int32

    var value: TelegramChatBannedRights {
        TelegramChatBannedRights(flags: .init(rawValue: flags), untilDate: untilDate)
    }
}

private struct LinkedChannelUsername: Decodable {
    let name: String
    let flags: Int32

    var value: TelegramPeerUsername {
        TelegramPeerUsername(flags: .init(rawValue: flags), username: name)
    }
}

private struct LinkedChannelRecord: Decodable {
    let id: Int64
    let accessHash: LinkedChannelHash?
    let title: String
    let username: String?
    let usernames: [LinkedChannelUsername]
    let creationDate: Int32
    let version: Int32
    let participation: Int32
    let info: LinkedChannelInfo
    let flags: Int32
    let adminRights: Int32?
    let bannedRights: LinkedChannelBan?
    let defaultBannedRights: LinkedChannelBan?
    let storiesHidden: Bool?
    let nameColor: Int32?
    let backgroundEmojiId: Int64?
    let profileColor: Int32?
    let profileBackgroundEmojiId: Int64?
    let emojiStatus: PeerEmojiStatus?
    let approximateBoostLevel: Int32?
    let subscriptionUntilDate: Int32?
    let verificationIconFileId: Int64?
    let sendPaidMessageStars: StarsAmount?
    let linkedMonoforumId: Int64?
    let linkedCommunityId: Int64?

    var value: TelegramChannel {
        TelegramChannel(
            id: PeerId(id), accessHash: accessHash?.hash, title: title, username: username, photo: [],
            creationDate: creationDate, version: version, participationStatus: .init(rawValue: participation),
            info: info.value, flags: .init(rawValue: flags), restrictionInfo: nil,
            adminRights: adminRights.map { TelegramChatAdminRights(rights: .init(rawValue: $0)) },
            bannedRights: bannedRights?.value, defaultBannedRights: defaultBannedRights?.value,
            usernames: usernames.map(\.value), storiesHidden: storiesHidden,
            nameColor: nameColor.map(PeerNameColor.init(rawValue:)), backgroundEmojiId: backgroundEmojiId,
            profileColor: profileColor.map(PeerNameColor.init(rawValue:)),
            profileBackgroundEmojiId: profileBackgroundEmojiId, emojiStatus: emojiStatus,
            approximateBoostLevel: approximateBoostLevel, subscriptionUntilDate: subscriptionUntilDate,
            verificationIconFileId: verificationIconFileId, sendPaidMessageStars: sendPaidMessageStars,
            linkedMonoforumId: linkedMonoforumId.map { PeerId($0) },
            linkedCommunityId: linkedCommunityId.map { PeerId($0) }
        )
    }
}

private func linkedChannelDecode<T: Decodable>(_ input: Any?) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: [input ?? NSNull()])
    return try JSONDecoder().decode([T].self, from: data)[0]
}

private func linkedChannelJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedChannelEncoded<T: Encodable>(_ value: T?) throws -> Any {
    guard let value else { return NSNull() }
    return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
}

private func linkedChannelFlagValues(_ names: [String]) throws -> [Int32] {
    let flags: [String: Int32] = [
        "channel.isVerified": TelegramChannelFlags.isVerified.rawValue,
        "channel.isCreator": TelegramChannelFlags.isCreator.rawValue,
        "channel.isScam": TelegramChannelFlags.isScam.rawValue,
        "channel.hasGeo": TelegramChannelFlags.hasGeo.rawValue,
        "channel.hasVoiceChat": TelegramChannelFlags.hasVoiceChat.rawValue,
        "channel.hasActiveVoiceChat": TelegramChannelFlags.hasActiveVoiceChat.rawValue,
        "channel.isFake": TelegramChannelFlags.isFake.rawValue,
        "channel.isGigagroup": TelegramChannelFlags.isGigagroup.rawValue,
        "channel.copyProtectionEnabled": TelegramChannelFlags.copyProtectionEnabled.rawValue,
        "channel.joinToSend": TelegramChannelFlags.joinToSend.rawValue,
        "channel.requestToJoin": TelegramChannelFlags.requestToJoin.rawValue,
        "channel.isForum": TelegramChannelFlags.isForum.rawValue,
        "channel.autoTranslateEnabled": TelegramChannelFlags.autoTranslateEnabled.rawValue,
        "channel.isMonoforum": TelegramChannelFlags.isMonoforum.rawValue,
        "channel.displayForumAsTabs": TelegramChannelFlags.displayForumAsTabs.rawValue,
        "channel.isInNews": TelegramChannelFlags.isInNews.rawValue,
        "channel.displayForumAsSidebar": TelegramChannelFlags.displayForumAsSidebar.rawValue,
        "broadcast.messagesShouldHaveSignatures": TelegramChannelBroadcastFlags.messagesShouldHaveSignatures.rawValue,
        "broadcast.hasDiscussionGroup": TelegramChannelBroadcastFlags.hasDiscussionGroup.rawValue,
        "broadcast.messagesShouldHaveProfiles": TelegramChannelBroadcastFlags.messagesShouldHaveProfiles.rawValue,
        "broadcast.hasMonoforum": TelegramChannelBroadcastFlags.hasMonoforum.rawValue,
        "group.slowModeEnabled": TelegramChannelGroupFlags.slowModeEnabled.rawValue
    ]
    return try names.map {
        guard let flag = flags[$0] else { throw CocoaError(.featureUnsupported) }
        return flag
    }
}

private func linkedChannelPermissions(_ channel: TelegramChannel, _ input: [String: Any]) throws -> [String: Any] {
    let kinds: [String: TelegramChannelPermission] = [
        "sendText": .sendText, "sendPhoto": .sendPhoto, "sendVideo": .sendVideo, "sendSomething": .sendSomething,
        "pinMessages": .pinMessages, "manageTopics": .manageTopics, "createTopics": .createTopics,
        "inviteMembers": .inviteMembers, "editAllMessages": .editAllMessages, "deleteAllMessages": .deleteAllMessages,
        "banMembers": .banMembers, "addAdmins": .addAdmins, "changeInfo": .changeInfo,
        "canBeAnonymous": .canBeAnonymous, "manageCalls": .manageCalls,
        "postStories": .postStories, "editStories": .editStories, "deleteStories": .deleteStories,
        "manageDirect": .manageDirect, "editRank": .editRank, "manageRanks": .manageRanks,
        "manageWelcomeMessages": .manageWelcomeMessages
    ]
    let permissions: [String] = try linkedChannelDecode(input["permissions"])
    let banMasks: [Int32] = try linkedChannelDecode(input["banMasks"])
    let ignoreDefault: Bool = try linkedChannelDecode(input["ignoreDefault"])
    let allowed = try permissions.map {
        guard let permission = kinds[$0] else { throw CocoaError(.featureUnsupported) }
        return channel.hasPermission(permission, ignoreDefault: ignoreDefault)
    }
    let bans = banMasks.map { mask -> Any in
        let result = channel.hasBannedPermission(.init(rawValue: mask), ignoreDefault: ignoreDefault)
        return linkedChannelJSON(result.map { ["untilDate": $0.0, "personal": $0.1] as [String: Any] })
    }
    return ["allowed": allowed, "bans": bans, "slowMode": channel.isRestrictedBySlowmode]
}

private func linkedChannelSnapshot(_ channel: TelegramChannel) throws -> [String: Any] {
    let info: [String: Any]
    switch channel.info {
    case let .broadcast(value): info = ["kind": "broadcast", "flags": value.flags.rawValue]
    case let .group(value): info = ["kind": "group", "flags": value.flags.rawValue]
    }
    let accessHash: Any
    switch channel.accessHash {
    case let .personal(value)?: accessHash = ["kind": "personal", "value": value] as [String: Any]
    case let .genericPublic(value)?: accessHash = ["kind": "genericPublic", "value": value] as [String: Any]
    case nil: accessHash = NSNull()
    }
    let indexName: [String: Any]
    switch channel.indexName {
    case let .title(title, addresses):
        indexName = ["kind": "title", "title": title, "addresses": addresses]
    case let .personName(first, last, addresses, phone):
        indexName = ["kind": "personName", "first": first, "last": last, "addresses": addresses, "phone": linkedChannelJSON(phone)]
    }
    let ban = { (rights: TelegramChatBannedRights) -> [String: Int32] in
        ["flags": rights.flags.rawValue, "untilDate": rights.untilDate]
    }
    return [
        "id": channel.id.toInt64(), "accessHash": accessHash, "title": channel.title,
        "username": linkedChannelJSON(channel.username), "indexName": indexName,
        "usernames": channel.usernames.map { ["name": $0.username, "flags": $0.flags.rawValue] as [String: Any] },
        "creationDate": channel.creationDate, "version": channel.version, "participation": channel.participationStatus.rawValue,
        "info": info, "flags": channel.flags.rawValue,
        "adminRights": linkedChannelJSON(channel.adminRights?.rights.rawValue),
        "bannedRights": linkedChannelJSON(channel.bannedRights.map(ban)),
        "defaultBannedRights": linkedChannelJSON(channel.defaultBannedRights.map(ban)),
        "storiesHidden": linkedChannelJSON(channel.storiesHidden), "nameColor": linkedChannelJSON(channel.nameColor?.rawValue),
        "backgroundEmojiId": linkedChannelJSON(channel.backgroundEmojiId), "profileColor": linkedChannelJSON(channel.profileColor?.rawValue),
        "profileBackgroundEmojiId": linkedChannelJSON(channel.profileBackgroundEmojiId),
        "emojiStatus": try linkedChannelEncoded(channel.emojiStatus),
        "approximateBoostLevel": linkedChannelJSON(channel.approximateBoostLevel), "subscriptionUntilDate": linkedChannelJSON(channel.subscriptionUntilDate),
        "verificationIconFileId": linkedChannelJSON(channel.verificationIconFileId),
        "sendPaidMessageStars": try linkedChannelEncoded(channel.sendPaidMessageStars),
        "linkedMonoforumId": linkedChannelJSON(channel.linkedMonoforumId?.toInt64()),
        "linkedCommunityId": linkedChannelJSON(channel.linkedCommunityId?.toInt64()),
        "associatedPeerId": linkedChannelJSON(channel.associatedPeerId?.toInt64()),
        "additionalAssociatedPeerId": linkedChannelJSON(channel.additionalAssociatedPeerId?.toInt64()),
        "containerPeerId": linkedChannelJSON(channel.containerPeerId?.toInt64()),
        "notificationSettingsPeerId": linkedChannelJSON(channel.notificationSettingsPeerId?.toInt64())
    ]
}

private func linkedChannelUpdate(_ channel: TelegramChannel, _ update: [String: Any]) throws -> TelegramChannel {
    let value = update["value"]
    switch update["field"] as? String {
    case "flags": return channel.withUpdatedFlags(.init(rawValue: try linkedChannelDecode(value)))
    case "info":
        let info: LinkedChannelInfo = try linkedChannelDecode(value)
        return channel.withUpdatedInfo(info.value)
    case "username": return channel.withUpdatedAddressName(try linkedChannelDecode(value))
    case "usernames":
        let usernames: [LinkedChannelUsername] = try linkedChannelDecode(value)
        return channel.withUpdatedAddressNames(usernames.map(\.value))
    case "linkedCommunityId":
        let id: Int64? = try linkedChannelDecode(value)
        return channel.withUpdatedLinkedCommunityId(id.map { PeerId($0) })
    case "sendPaidMessageStars": return channel.withUpdatedSendPaidMessageStars(try linkedChannelDecode(value))
    case "storiesHidden": return channel.withUpdatedStoriesHidden(try linkedChannelDecode(value))
    case "verificationIconFileId": return channel.withUpdatedVerificationIconFileId(try linkedChannelDecode(value))
    case "backgroundEmojiId": return channel.withUpdatedBackgroundEmojiId(try linkedChannelDecode(value))
    case "subscriptionUntilDate": return channel.withUpdatedSubscriptionUntilDate(try linkedChannelDecode(value))
    default: throw CocoaError(.featureUnsupported)
    }
}

private struct LinkedChannelLegacyRecord: Decodable {
    let int32: [String: Int32]
    let int64: [String: Int64]

    var value: TelegramChannel {
        let encoder = PostboxEncoder()
        for (key, value) in int32 { encoder.encodeInt32(value, forKey: key) }
        for (key, value) in int64 { encoder.encodeInt64(value, forKey: key) }
        return TelegramChannel(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
    }
}

private func linkedChannelPostbox(_ channel: TelegramChannel, _ fields: [String: String]) throws -> [String: Any] {
    initializeAccountManagement()
    let encoder = PostboxEncoder()
    channel.encode(encoder)
    let data = encoder.makeData()
    let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
    var wire: [String: Any] = [:]
    for (key, kind) in fields {
        switch kind {
        case "int32": wire[key] = linkedChannelJSON(decoder.decodeOptionalInt32ForKey(key))
        case "int64": wire[key] = linkedChannelJSON(decoder.decodeOptionalInt64ForKey(key))
        case "bool": wire[key] = linkedChannelJSON(decoder.decodeOptionalBoolForKey(key))
        case "string": wire[key] = linkedChannelJSON(decoder.decodeOptionalStringForKey(key))
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let decoded = TelegramChannel(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
    return ["wire": wire, "decoded": try linkedChannelSnapshot(decoded)]
}

private func linkedChannelFlatBuffers(_ channel: TelegramChannel) throws -> TelegramChannel {
    var builder = FlatBufferBuilder(initialSize: 1024)
    let offset = channel.encodeToFlatBuffers(builder: &builder)
    builder.finish(offset: offset)
    var buffer = ByteBuffer(data: builder.data)
    let record: TelegramCore_TelegramChannel = FlatBuffers_getRoot(byteBuffer: &buffer)
    return try TelegramChannel(flatBuffersObject: record)
}

func observeLinkedChannels(_ input: [String: Any]) throws -> Any {
    let operation = input["op"] as? String
    if operation == "flagValues" {
        return try linkedChannelFlagValues(linkedChannelDecode(input["names"]))
    }
    if operation == "legacyPostbox" {
        let record: LinkedChannelLegacyRecord = try linkedChannelDecode(input["fields"])
        return try linkedChannelSnapshot(record.value)
    }
    let record: LinkedChannelRecord = try linkedChannelDecode(input["channel"])
    let channel = record.value
    switch operation {
    case "permissions": return try linkedChannelPermissions(channel, input)
    case "copy":
        guard let updates = input["updates"] as? [[String: Any]] else { throw CocoaError(.coderReadCorrupt) }
        let updated = try updates.reduce(channel, linkedChannelUpdate)
        return ["original": try linkedChannelSnapshot(channel), "updated": try linkedChannelSnapshot(updated), "sameInstance": channel === updated] as [String: Any]
    case "postbox": return try linkedChannelPostbox(channel, linkedChannelDecode(input["fields"]))
    case "flatBuffers": return try linkedChannelSnapshot(linkedChannelFlatBuffers(channel))
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif
