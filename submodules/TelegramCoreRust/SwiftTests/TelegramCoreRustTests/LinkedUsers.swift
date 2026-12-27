#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias UserFields = [String: Any]

private func linkedAliases(_ value: Any) -> [TelegramPeerUsername] {
    (value as! [UserFields]).map {
        TelegramPeerUsername(flags: .init(rawValue: $0["f"] as! Int32), username: $0["un"] as! String)
    }
}

private func linkedStatus(_ value: Any) throws -> PeerEmojiStatus {
    try JSONDecoder().decode(PeerEmojiStatus.self, from: JSONSerialization.data(withJSONObject: value))
}

private func linkedUser(_ fields: UserFields) throws -> TelegramUser {
    let encoder = PostboxEncoder()
    for (key, value) in fields {
        switch key {
        case "i", "ah", "bgem", "pgem", "vfid", "lcid":
            encoder.encodeInt64(value as! Int64, forKey: key)
        case "fn", "ln", "p", "un":
            encoder.encodeString(value as! String, forKey: key)
        case "sth":
            encoder.encodeBool(value as! Bool, forKey: key)
        case "uns":
            encoder.encodeObjectArray(linkedAliases(value), forKey: key)
        case "bi":
            let bot = value as! UserFields
            encoder.encodeObject(BotUserInfo(flags: .init(rawValue: bot["f"] as! Int32), inlinePlaceholder: bot["ip"] as? String), forKey: key)
        case "emjs":
            encoder.encode(try linkedStatus(value), forKey: key)
        default:
            encoder.encodeInt32(value as! Int32, forKey: key)
        }
    }
    return TelegramUser(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
}

private func linkedUserFlags() -> [String: Int32] {
    [
        "empty": UserInfoFlags().rawValue, "isVerified": UserInfoFlags.isVerified.rawValue,
        "isSupport": UserInfoFlags.isSupport.rawValue, "isScam": UserInfoFlags.isScam.rawValue,
        "isFake": UserInfoFlags.isFake.rawValue, "isPremium": UserInfoFlags.isPremium.rawValue,
        "isCloseFriend": UserInfoFlags.isCloseFriend.rawValue, "requirePremium": UserInfoFlags.requirePremium.rawValue,
        "mutualContact": UserInfoFlags.mutualContact.rawValue, "requireStars": UserInfoFlags.requireStars.rawValue
    ]
}

private func linkedBotFlags() -> [String: Int32] {
    [
        "empty": BotUserInfoFlags().rawValue,
        "hasAccessToChatHistory": BotUserInfoFlags.hasAccessToChatHistory.rawValue,
        "worksWithGroups": BotUserInfoFlags.worksWithGroups.rawValue,
        "requiresGeolocationForInlineRequests": BotUserInfoFlags.requiresGeolocationForInlineRequests.rawValue,
        "canBeAddedToAttachMenu": BotUserInfoFlags.canBeAddedToAttachMenu.rawValue,
        "canEdit": BotUserInfoFlags.canEdit.rawValue, "isBusiness": BotUserInfoFlags.isBusiness.rawValue,
        "hasWebApp": BotUserInfoFlags.hasWebApp.rawValue, "hasForum": BotUserInfoFlags.hasForum.rawValue,
        "forumManagedByUser": BotUserInfoFlags.forumManagedByUser.rawValue,
        "canManageBots": BotUserInfoFlags.canManageBots.rawValue, "isGuestChat": BotUserInfoFlags.isGuestChat.rawValue,
        "isGuardBot": BotUserInfoFlags.isGuardBot.rawValue, "forumSidebar": BotUserInfoFlags.forumSidebar.rawValue,
        "displayForumAsSidebar": BotUserInfoFlags.displayForumAsSidebar.rawValue
    ]
}

func observeLinkedUsers(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    let original = try linkedUser(input["fields"] as! UserFields)
    var user = original
    var reference = original
    var output: [Any] = []
    for action in input["actions"] as! [UserFields] {
        let value = action["value"]
        switch action["op"] as! String {
        case "userFlags": output.append(linkedUserFlags())
        case "botFlags": output.append(linkedBotFlags())
        case "aliasFlags":
            output.append(["isEditable": TelegramPeerUsername.Flags.isEditable.rawValue, "isActive": TelegramPeerUsername.Flags.isActive.rawValue])
        case "names": user = user.withUpdatedNames(firstName: action["first"] as? String, lastName: action["last"] as? String)
        case "phone": user = user.withUpdatedPhone(value as? String)
        case "username": user = user.withUpdatedUsername(value as? String)
        case "aliases": user = user.withUpdatedUsernames(linkedAliases(value!))
        case "community": user = user.withUpdatedLinkedCommunityId((value as? Int64).map(PeerId.init))
        case "setFlags": user = user.withUpdatedFlags(.init(rawValue: value as! Int32))
        case "hidden": user = user.withUpdatedStoriesHidden(value as? Bool)
        case "nameColor": user = user.withUpdatedNameColor(.preset(PeerNameColor(rawValue: value as! Int32)))
        case "profileColor": user = user.withUpdatedProfileColor((value as? Int32).map(PeerNameColor.init(rawValue:)))
        case "background": user = user.withUpdatedBackgroundEmojiId(value as? Int64)
        case "profileBackground": user = user.withUpdatedProfileBackgroundEmojiId(value as? Int64)
        case "status": user = user.withUpdatedEmojiStatus(try (value as? UserFields).map(linkedStatus))
        case "photo":
            user = user.withUpdatedPhoto((value as! [UserFields]).map {
                TelegramMediaImageRepresentation(
                    dimensions: PixelDimensions(width: $0["w"] as! Int32, height: $0["h"] as! Int32),
                    resource: LocalFileMediaResource(fileId: $0["id"] as! Int64),
                    progressiveSizes: $0["sizes"] as! [Int32],
                    immediateThumbnailData: ($0["bytes"] as? [UInt8]).map { Data($0) },
                    hasVideo: $0["video"] as! Bool, isPersonal: $0["personal"] as! Bool,
                    typeHint: .init(rawValue: $0["type"] as! Int32)!
                )
            })
        case "original": user = original
        case "save": reference = user
        case "roundtrip":
            let encoder = PostboxEncoder()
            user.encode(encoder)
            user = TelegramUser(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
        case "stored":
            let encoder = PostboxEncoder()
            user.encode(encoder)
            let raw = PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
            output.append([
                (action["int"] as! [String]).map { raw.decodeOptionalInt32ForKey($0) },
                (action["long"] as! [String]).map { raw.decodeOptionalInt64ForKey($0) },
                (action["nil"] as! [String]).map { raw.decodeNilForKey($0) }
            ] as [Any])
        case "display":
            output.append([user.nameOrPhone, user.shortNameOrPhone])
        case "index":
            let index = user.indexName
            switch index {
            case let .personName(first, last, aliases, phone):
                output.append([first, last, aliases, phone as Any, index.isEmpty, index.indexName(.firstNameFirst), index.indexName(.lastNameFirst)] as [Any])
            case let .title(title, aliases):
                output.append([title, aliases] as [Any])
            }
        case "identity":
            let hash = user.accessHash.map { hash -> [Any] in
                switch hash {
                case let .personal(number): return ["personal", number]
                case let .genericPublic(number): return ["genericPublic", number]
                }
            }
            output.append([user.id.toInt64(), hash as Any, user.firstName as Any, user.lastName as Any, user.phone as Any,
                           user.username as Any, user.linkedCommunityId?.toInt64() as Any, user.containerPeerId?.toInt64() as Any,
                           user.flags.rawValue, user.verificationIconFileId as Any] as [Any])
        case "accounts":
            output.append([user.usernames.map { [$0.username, $0.flags.rawValue] as [Any] },
                           user.botInfo?.flags.rawValue as Any, user.botInfo?.inlinePlaceholder as Any] as [Any])
        case "profile":
            var color: Int32?
            if case let .preset(preset)? = user.nameColor { color = preset.rawValue }
            output.append([user.storiesHidden as Any, color as Any, user.backgroundEmojiId as Any,
                           user.profileColor?.rawValue as Any, user.profileBackgroundEmojiId as Any, user.subscriberCount as Any] as [Any])
        case "photos":
            output.append(user.photo.map { photo -> [Any] in
                [photo.dimensions.width, photo.dimensions.height, (photo.resource as? LocalFileMediaResource)?.fileId as Any,
                 photo.progressiveSizes, photo.immediateThumbnailData.map { Array($0) } as Any,
                 photo.hasVideo, photo.isPersonal, photo.typeHint.rawValue]
            })
        case "media":
            let status = try user.emojiStatus.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
            output.append([status as Any, user.timeoutAttribute as Any,
                           user.associatedMediaIds?.map { [Int64($0.namespace), $0.id] } as Any] as [Any])
        case "compare":
            let other = try (value as? UserFields).map(linkedUser) ?? reference
            output.append([user === other, user == other, user.isEqual(other)])
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return output
}
#endif
