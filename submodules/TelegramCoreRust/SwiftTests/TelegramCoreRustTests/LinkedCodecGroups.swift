#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
import TelegramApi
@testable import TelegramCore

private func linkedGroupCodecs() -> [String: LinkedCodec] {
    var group = linkedFlat(
        linkedPostbox(TelegramGroup.self),
        TelegramCore_TelegramGroup.self,
        { (value: TelegramGroup, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramGroup(flatBuffersObject: $0) }
    )
    group.probe = { value, _ in
        let value = value as! TelegramGroup
        return [value.isEqual(TelegramUser(decoder: linkedDecoder(linkedRecord { _ in }))), value.isEqual(value)]
    }
    let role = linkedFlat(
        linkedPostbox(TelegramGroupRole.self),
        TelegramCore_TelegramGroupRole.self,
        { (value: TelegramGroupRole, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramGroupRole(flatBuffersObject: $0) }
    )
    let data = linkedPostbox(CachedGroupData.self).probing { (value: CachedGroupData) in
        [
            "peers": linkedDump(value.peerIds),
            "messages": linkedDump(value.messageIds),
            "group": value.isEqual(to: value),
            "other": value.isEqual(to: CachedCommunityData())
        ] as [String: Any]
    }
    let community = linkedPostbox(CachedCommunityData.self).probing { (value: CachedCommunityData) in
        [
            value.withUpdatedAbout("n"),
            value.withUpdatedPhoto(nil),
            value.withUpdatedLinkedPeers([]),
            value.withUpdatedAdminsCount(11),
            value.withUpdatedKickedCount(12),
            value.withUpdatedPendingRequests(13),
            value.withUpdatedPeerStatusSettings(nil)
        ].map { updated in [linkedHex(linkedRecord(updated.encode)), value.isEqual(to: updated)] as [Any] }
            + [[value.isEqual(to: CachedGroupData()), linkedDump(value.peerIds)]]
    }
    let participant = linkedPostbox(GroupParticipant.self).probing { (value: GroupParticipant) in
        [
            linkedDump(value.peerId),
            linkedDump(value.invitedBy),
            linkedDump(value.rank as Any),
            linkedHex(linkedRecord(value.withUpdated(rank: "n").encode)),
            linkedHex(linkedRecord(value.withUpdated(rank: nil).encode))
        ] as [Any]
    }
    var invitation = linkedCodable(ExportedInvitation.self)
    invitation.probe = { value, _ in
        linkedHex(try AdaptedPostboxEncoder().encode((value as! ExportedInvitation).withUpdated(isRevoked: true)))
    }
    return [
        "group": group,
        "role": role,
        "data": data,
        "community": community,
        "participant": participant,
        "participants": linkedPostbox(CachedGroupParticipants.self),
        "invitation": invitation,
        "contact": linkedPostbox(ImportableDeviceContactData.self)
    ]
}

private func linkedApiReactions() throws -> Any {
    let some: Api.ChatReactions = .chatReactionsSome(.init(reactions: [
        .reactionEmoji(.init(emoticon: "a")),
        .reactionEmpty,
        .reactionCustomEmoji(.init(documentId: 5)),
        .reactionPaid
    ]))
    return try [some, .chatReactionsAll(.init(flags: 0)), .chatReactionsNone].map { reactions in
        linkedHex(try AdaptedPostboxEncoder().encode(PeerAllowedReactions(apiReactions: reactions)))
    }
}

func observeLinkedCodecGroups(_ input: [String: Any]) throws -> Any {
    if input["api"] != nil {
        _ = contractLogger
        initializeAccountManagement()
        return try linkedApiReactions()
    }
    return try linkedCodecRun(input, linkedGroupCodecs())
}
#endif
