#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedEncoded(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func linkedUpdatedUser(_ user: TelegramUser, _ update: [String: Any]) -> TelegramUser {
    let text = update["value"] as? String
    let number = update["value"] as? NSNumber
    let records = (update["value"] as? [String] ?? []).map { linkedDecoder(linkedData($0)) }
    switch update["field"] as! String {
    case "username":
        return user.withUpdatedUsername(text)
    case "usernames":
        return user.withUpdatedUsernames(records.map { TelegramPeerUsername(decoder: $0) })
    case "names":
        let names = update["value"] as! [Any]
        return user.withUpdatedNames(firstName: names[0] as? String, lastName: names[1] as? String)
    case "phone":
        return user.withUpdatedPhone(text)
    case "community":
        return user.withUpdatedLinkedCommunityId(number.map { PeerId($0.int64Value) })
    case "photo":
        return user.withUpdatedPhoto(records.map { TelegramMediaImageRepresentation(decoder: $0) })
    case "status":
        return user.withUpdatedEmojiStatus(number.map { PeerEmojiStatus(content: .emoji(fileId: $0.int64Value), expirationDate: nil) })
    case "flags":
        return user.withUpdatedFlags(UserInfoFlags(rawValue: number!.int32Value))
    case "storiesHidden":
        return user.withUpdatedStoriesHidden(number?.boolValue)
    case "nameColor":
        return user.withUpdatedNameColor(.preset(PeerNameColor(rawValue: number!.int32Value)))
    case "background":
        return user.withUpdatedBackgroundEmojiId(number?.int64Value)
    case "profileColor":
        return user.withUpdatedProfileColor(number.map { PeerNameColor(rawValue: $0.int32Value) })
    default:
        return user.withUpdatedProfileBackgroundEmojiId(number?.int64Value)
    }
}

private func linkedPeerCodecs() -> [String: LinkedCodec] {
    var user = linkedFlat(
        linkedPostbox(TelegramUser.self),
        TelegramCore_TelegramUser.self,
        { (value: TelegramUser, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramUser(flatBuffersObject: $0) }
    )
    user.probe = { value, input in
        let value = value as! TelegramUser
        return [
            "names": [value.nameOrPhone, value.shortNameOrPhone],
            "index": linkedDump(value.indexName),
            "media": linkedOptional(value.associatedMediaIds.map { linkedDump($0) }),
            "related": [linkedDump(value.associatedPeerId as Any), linkedDump(value.notificationSettingsPeerId as Any), linkedDump(value.containerPeerId as Any)],
            "timeout": linkedOptional(value.timeoutAttribute),
            "self": value == value,
            "updated": (input["updates"] as? [[String: Any]] ?? []).map { linkedEncoded(linkedUpdatedUser(value, $0)) }
        ] as [String: Any]
    }
    var community = linkedFlat(
        linkedPostbox(TelegramCommunity.self),
        TelegramCore_TelegramCommunity.self,
        { (value: TelegramCommunity, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramCommunity(flatBuffersObject: $0) }
    )
    community.probe = { value, _ in
        let value = value as! TelegramCommunity
        let permissions: [TelegramCommunityPermission] = [.changeInfo, .banUsers, .manageLinkedPeers, .addAdmins]
        let allowed = permissions.flatMap { [value.hasPermission($0), value.hasPermission($0, ignoreDefault: true)] }
        return [
            "allowed": String(allowed.map { $0 ? "1" : "0" }.joined()),
            "index": linkedDump(value.indexName),
            "related": [linkedDump(value.associatedPeerId as Any), linkedDump(value.notificationSettingsPeerId as Any), linkedDump(value.associatedMediaIds as Any), linkedDump(value.timeoutAttribute as Any)],
            "collapsed": linkedEncoded(value.withUpdatedCollapsedInDialogs(true)),
            "banned": linkedEncoded(value.withUpdatedDefaultBannedRights(nil))
        ] as [String: Any]
    }
    var presence = linkedPostbox(TelegramUserPresence.self)
    presence.probe = { value, input in
        let value = value as! TelegramUserPresence
        let others = (input["records"] as! [String]).map { TelegramUserPresence(decoder: linkedDecoder(linkedData($0))) }
        return String(others.map { value.status < $0.status ? "1" : "0" }.joined())
    }
    let restriction = linkedFlat(
        linkedPostbox(PeerAccessRestrictionInfo.self),
        TelegramCore_PeerAccessRestrictionInfo.self,
        { (value: PeerAccessRestrictionInfo, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try PeerAccessRestrictionInfo(flatBuffersObject: $0) }
    )
    return [
        "user": user,
        "community": community,
        "presence": presence,
        "restriction": restriction,
        "verification": linkedCodable(PeerVerification.self)
    ]
}

private func linkedPeerMade(_ input: [String: Any]) throws -> Any {
    switch input["made"] as! String {
    case "defaults":
        return [
            "flags": [UserInfoFlags().rawValue, BotUserInfoFlags().rawValue, TelegramPeerUsername.Flags().rawValue, TelegramCommunityFlags().rawValue, BotUserInfoFlags.displayForumAsSidebar.rawValue],
            "rule": linkedEncoded(RestrictionRule(platform: "ios"))
        ] as [String: Any]
    default:
        let value = try AdaptedPostboxDecoder().decode(PeerVerification.self, from: linkedData(input["record"] as! String))
        let rebuilt = PeerVerification(botId: value.botId, iconFileId: value.iconFileId, description: value.description, descriptionEntities: value.descriptionEntities)
        return [linkedHex(try AdaptedPostboxEncoder().encode(rebuilt)), rebuilt == value] as [Any]
    }
}

func observeLinkedCodecPeers(_ input: [String: Any]) throws -> Any {
    if input["made"] != nil {
        return try linkedPeerMade(input)
    }
    return try linkedCodecRun(input, linkedPeerCodecs())
}
#endif
