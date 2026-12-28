#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func message(_ value: Message?) -> Any {
    opt(value.map { [$0.id.id, $0.text, opt($0.threadId)] as [Any] })
}

private func participant(_ value: RenderedChannelParticipant) -> Any {
    key(value.peer.id)
}

private func pack(_ value: StickerPackReference?) -> Any {
    guard let value else {
        return NSNull()
    }
    if case let .id(id, accessHash) = value {
        return [id, accessHash] as [Any]
    }
    return "other"
}

private func rights(_ value: TelegramChatBannedRights) -> Any {
    [value.flags.rawValue, value.untilDate] as [Any]
}

private func location(_ value: PeerGeoLocation?) -> Any {
    opt(value.map { [$0.latitude, $0.longitude, $0.address] as [Any] })
}

private func invitation(_ value: ExportedInvitation) -> Any {
    switch value {
    case let .link(link, _, _, _, _, adminId, date, _, _, _, _, _, _):
        return [link, key(adminId), date] as [Any]
    case .publicJoinRequest:
        return "public"
    }
}

private func topic(_ value: EngineMessageHistoryThread.Info?) -> Any {
    opt(value.map { [$0.title, opt($0.icon), $0.iconColor] as [Any] })
}

private func topic(_ value: AdminLogEventAction.ForumTopicInfo) -> Any {
    [topic(value.info), value.isClosed, value.isHidden] as [Any]
}

private func reactions(_ value: PeerAllowedReactions) -> Any {
    switch value {
    case .all:
        return "all"
    case .empty:
        return "none"
    case let .limited(list):
        return list.map { String(describing: $0) }
    }
}

private func wallpaper(_ value: TelegramWallpaper?) -> Any {
    guard let value else {
        return NSNull()
    }
    switch value {
    case .builtin:
        return "builtin"
    case let .color(color):
        return ["color", color] as [Any]
    case let .gradient(gradient):
        return ["gradient", gradient.colors] as [Any]
    case .image:
        return "image"
    case .file:
        return "file"
    case let .emoticon(emoticon):
        return ["emoticon", emoticon] as [Any]
    }
}

private func status(_ value: PeerEmojiStatus?) -> Any {
    guard let value else {
        return NSNull()
    }
    if case let .emoji(fileId) = value.content {
        return [fileId, opt(value.expirationDate)] as [Any]
    }
    return "other"
}

private func action(_ value: AdminLogEventAction) -> [Any] {
    switch value {
    case let .changeTitle(prev, new): return ["title", prev, new]
    case let .changeAbout(prev, new): return ["about", prev, new]
    case let .changeUsername(prev, new): return ["username", prev, new]
    case let .changePhoto(prev, new): return ["photo", prev.0.map { $0.dimensions.width }, new.0.map { $0.dimensions.width }, prev.1.count, new.1.count]
    case let .toggleInvites(value): return ["invites", value]
    case let .toggleSignatures(value): return ["signatures", value]
    case let .toggleSignatureProfiles(value): return ["signatureProfiles", value]
    case let .updatePinned(value): return ["pinned", message(value)]
    case let .editMessage(prev, new): return ["edit", message(prev), message(new)]
    case let .deleteMessage(value): return ["delete", message(value)]
    case .participantJoin: return ["join"]
    case .participantLeave: return ["leave"]
    case let .participantInvite(value): return ["invite", participant(value)]
    case let .participantToggleBan(prev, new): return ["ban", participant(prev), participant(new)]
    case let .participantToggleAdmin(prev, new): return ["admin", participant(prev), participant(new)]
    case let .changeStickerPack(prev, new): return ["stickers", pack(prev), pack(new)]
    case let .togglePreHistoryHidden(value): return ["preHistory", value]
    case let .updateDefaultBannedRights(prev, new): return ["rights", rights(prev), rights(new)]
    case let .pollStopped(value): return ["poll", message(value)]
    case let .linkedPeerUpdated(previous, updated): return ["linked", opt(previous.map { key($0.id) }), opt(updated.map { key($0.id) })]
    case let .changeGeoLocation(previous, updated): return ["location", location(previous), location(updated)]
    case let .updateSlowmode(previous, updated): return ["slowmode", opt(previous), opt(updated)]
    case .startGroupCall: return ["startCall"]
    case .endGroupCall: return ["endCall"]
    case let .groupCallUpdateParticipantMuteStatus(peerId, isMuted): return ["mute", key(peerId), isMuted]
    case let .updateGroupCallSettings(joinMuted): return ["callSettings", joinMuted]
    case let .groupCallUpdateParticipantVolume(peerId, volume): return ["volume", key(peerId), volume]
    case let .deleteExportedInvitation(value): return ["inviteDelete", invitation(value)]
    case let .revokeExportedInvitation(value): return ["inviteRevoke", invitation(value)]
    case let .editExportedInvitation(previous, updated): return ["inviteEdit", invitation(previous), invitation(updated)]
    case let .participantJoinedViaInvite(value, folder): return ["joinedViaInvite", invitation(value), folder]
    case let .changeHistoryTTL(previous, updated): return ["ttl", opt(previous), opt(updated)]
    case let .changeTheme(previous, updated): return ["theme", opt(previous), opt(updated)]
    case let .participantJoinByRequest(value, approvedBy): return ["joinByRequest", invitation(value), key(approvedBy)]
    case let .toggleCopyProtection(value): return ["copyProtection", value]
    case let .sendMessage(value): return ["send", message(value)]
    case let .changeAvailableReactions(previous, updated): return ["reactions", reactions(previous), reactions(updated)]
    case let .changeUsernames(prev, new): return ["usernames", prev, new]
    case let .createTopic(info): return ["createTopic", topic(info)]
    case let .deleteTopic(info): return ["deleteTopic", topic(info)]
    case let .editTopic(prev, new): return ["editTopic", topic(prev), topic(new)]
    case let .pinTopic(prev, new): return ["pinTopic", topic(prev), topic(new)]
    case let .toggleForum(isForum): return ["forum", isForum]
    case let .toggleAntiSpam(isEnabled): return ["antiSpam", isEnabled]
    case let .changeNameColor(prevColor, prevIcon, newColor, newIcon): return ["nameColor", prevColor.rawValue, opt(prevIcon), newColor.rawValue, opt(newIcon)]
    case let .changeProfileColor(prevColor, prevIcon, newColor, newIcon): return ["profileColor", opt(prevColor?.rawValue), opt(prevIcon), opt(newColor?.rawValue), opt(newIcon)]
    case let .changeWallpaper(prev, new): return ["wallpaper", wallpaper(prev), wallpaper(new)]
    case let .changeStatus(prev, new): return ["status", status(prev), status(new)]
    case let .changeEmojiPack(prev, new): return ["emojiPack", pack(prev), pack(new)]
    case let .participantSubscriptionExtended(prev, new): return ["extended", participant(prev), participant(new)]
    case let .toggleAutoTranslation(value): return ["autoTranslation", value]
    case let .editRank(peerId, prev, new): return ["rank", key(peerId), prev, new]
    }
}

func observeLinkedEngineAdminActions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, scripted in
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(6))
        let channel = TelegramChannel(id: channelId, accessHash: .personal(66), title: "c", username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        _ = try host.terminal(account.postbox.transaction { updatePeersCustom(transaction: $0, peers: [channel], update: { _, updated in updated }) })
        scripted.enqueue("channels.getAdminLog", [.value(Data((input["reply"] as! [NSNumber]).map { $0.uint8Value }))])
        let signal = channelAdminLogEvents(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: channelId, maxId: Int64.max, minId: 0)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<AdminLogEventsResult?, NoError> in
            return .single(nil)
        }
        let result = try XCTUnwrap(try host.first(signal))
        let events = result.events.map { [$0.id, $0.date, key($0.peerId), action($0.action)] as [Any] }
        let first = result.events[0]
        let second = result.events[1]
        output = [
            "events": events,
            "peers": result.peers.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) },
            "compare": [first == first, first == second, first < second, second < first],
            "flags": [AdminLogEventsFlags.flags.rawValue, AdminLogEventsFlags.all.rawValue],
        ] as [String: Any]
    }
    return output
}
#endif
