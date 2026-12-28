#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedUpdatedChannel(_ channel: TelegramChannel, _ update: [Any]) -> TelegramChannel {
    let text = update[1] as? String
    let number = update[1] as? NSNumber
    switch update[0] as! String {
    case "username":
        return channel.withUpdatedAddressName(text)
    case "usernames":
        return channel.withUpdatedAddressNames((update[1] as! [String]).map { TelegramPeerUsername(decoder: linkedDecoder(linkedData($0))) })
    case "defaultRights":
        return channel.withUpdatedDefaultBannedRights(text.map { TelegramChatBannedRights(decoder: linkedDecoder(linkedData($0))) })
    case "flags":
        return channel.withUpdatedFlags(TelegramChannelFlags(rawValue: number!.int32Value))
    case "info":
        return channel.withUpdatedInfo(number!.int32Value == 0 ? .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])) : .group(TelegramChannelGroupInfo(flags: [.slowModeEnabled])))
    case "community":
        return channel.withUpdatedLinkedCommunityId(number.map { PeerId($0.int64Value) })
    case "stars":
        return channel.withUpdatedSendPaidMessageStars(number.map { StarsAmount(value: $0.int64Value, nanos: 0) })
    case "storiesHidden":
        return channel.withUpdatedStoriesHidden(number?.boolValue)
    case "nameColor":
        return channel.withUpdatedNameColor(number.map { PeerNameColor(rawValue: $0.int32Value) })
    case "background":
        return channel.withUpdatedBackgroundEmojiId(number?.int64Value)
    case "profileColor":
        return channel.withUpdatedProfileColor(number.map { PeerNameColor(rawValue: $0.int32Value) })
    case "profileBackground":
        return channel.withUpdatedProfileBackgroundEmojiId(number?.int64Value)
    case "status":
        return channel.withUpdatedEmojiStatus(number.map { PeerEmojiStatus(content: .emoji(fileId: $0.int64Value), expirationDate: nil) })
    case "boost":
        return channel.withUpdatedApproximateBoostLevel(number?.int32Value)
    case "subscription":
        return channel.withUpdatedSubscriptionUntilDate(number?.int32Value)
    default:
        return channel.withUpdatedVerificationIconFileId(number?.int64Value)
    }
}

private func linkedChannelCodecs() -> [String: LinkedCodec] {
    var channel = linkedFlat(
        linkedPostbox(TelegramChannel.self),
        TelegramCore_TelegramChannel.self,
        { (value: TelegramChannel, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramChannel(flatBuffersObject: $0) }
    )
    channel.probe = { value, input in
        let value = value as! TelegramChannel
        return [
            "related": [linkedDump(value.associatedPeerId as Any), linkedDump(value.additionalAssociatedPeerId as Any), linkedDump(value.containerPeerId as Any), linkedDump(value.notificationSettingsPeerId as Any)],
            "index": linkedDump(value.indexName),
            "media": linkedDump(value.associatedMediaIds as Any),
            "timeout": linkedDump(value.timeoutAttribute as Any),
            "rights": TelegramChatAdminRightsFlags.peerSpecific(peer: .channel(value)).rawValue,
            "updated": (input["updates"] as? [[Any]] ?? []).map { linkedHex(linkedRecord(linkedUpdatedChannel(value, $0).encode)) }
        ] as [String: Any]
    }
    return [
        "channel": channel,
        "admin": linkedFlat(
            linkedPostbox(TelegramChatAdminRights.self),
            TelegramCore_TelegramChatAdminRights.self,
            { (value: TelegramChatAdminRights, builder) in value.encodeToFlatBuffers(builder: &builder) },
            { try TelegramChatAdminRights(flatBuffersObject: $0) }
        ),
        "adminCodable": linkedCodable(TelegramChatAdminRights.self),
        "banned": linkedFlat(
            linkedPostbox(TelegramChatBannedRights.self),
            TelegramCore_TelegramChatBannedRights.self,
            { (value: TelegramChatBannedRights, builder) in value.encodeToFlatBuffers(builder: &builder) },
            { try TelegramChatBannedRights(flatBuffersObject: $0) }
        )
    ]
}

private func linkedRightsSets(_ counted: [NSNumber]) -> Any {
    let empty = linkedRecord { _ in }
    return [
        "sets": [TelegramChatAdminRightsFlags.all, .allChannel, .allCommunity, .internal_groupSpecific, .internal_broadcastSpecific, TelegramChatAdminRightsFlags()].map { $0.rawValue },
        "peers": [
            TelegramChatAdminRightsFlags.peerSpecific(peer: EnginePeer(TelegramCommunity(decoder: linkedDecoder(empty)))).rawValue,
            TelegramChatAdminRightsFlags.peerSpecific(peer: EnginePeer(TelegramUser(decoder: linkedDecoder(empty)))).rawValue
        ],
        "counts": counted.map { TelegramChatAdminRightsFlags(rawValue: $0.int32Value).count },
        "defaults": [TelegramChannelBroadcastFlags().rawValue, TelegramChannelGroupFlags().rawValue, TelegramChannelFlags().rawValue, TelegramChatBannedRightsFlags().rawValue]
    ] as [String: Any]
}

func observeLinkedCodecChannels(_ input: [String: Any]) throws -> Any {
    if let counted = input["counted"] as? [NSNumber] {
        _ = contractLogger
        initializeAccountManagement()
        return linkedRightsSets(counted)
    }
    return try linkedCodecRun(input, linkedChannelCodecs())
}
#endif
