#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func z7aData(_ value: Any?) throws -> Data {
    Data(try XCTUnwrap(value as? [UInt8]))
}

private func z7aChannel(_ id: Int64, isForum: Bool = false) -> TelegramChannel {
    TelegramChannel(
        id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: .personal(id + 2000),
        title: "Ch \(id)",
        username: nil,
        photo: [],
        creationDate: 100,
        version: 1,
        participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: [])),
        flags: isForum ? [.isForum] : [],
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil,
        linkedCommunityId: nil
    )
}

private func z7aGroup(_ id: Int64) -> TelegramGroup {
    TelegramGroup(
        id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id)),
        title: "Grp \(id)",
        photo: [],
        participantCount: 2,
        role: .creator(rank: nil),
        membership: .Member,
        flags: [],
        defaultBannedRights: nil,
        migrationReference: nil,
        creationDate: 100,
        version: 1
    )
}

func observeLinkedZ7PeersA(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    switch kind {
    case "add_peer_member":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            try host.seedUsers([5, 6, 7, 1000], in: account)
            let grp = z7aGroup(20)
            let ch = z7aChannel(30)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [grp, ch], update: { _, u in u })
                tx.updatePeerCachedData(peerIds: Set([grp.id, ch.id]), update: { id, _ in
                    if id == grp.id {
                        return CachedGroupData()
                    }
                    return CachedChannelData().withUpdatedParticipantsSummary(
                        CachedChannelParticipantsSummary(memberCount: 5, adminCount: 1, bannedCount: 0, kickedCount: 0)
                    )
                })
                return true
            })
            let invitedUsers = try z7aData(input["invitedUsers"])
            let creatorPart = try z7aData(input["creatorParticipant"])
            let adminPart = try z7aData(input["adminParticipant"])
            engine.enqueue("messages.addChatUser", [.value(invitedUsers)])
            engine.enqueue("channels.getParticipant", [.value(creatorPart), .value(adminPart)])
            engine.enqueue("channels.inviteToChannel", [.value(invitedUsers), .value(invitedUsers)])

            let grpRes = try host.terminal(_internal_addGroupMember(account: account, peerId: grp.id, memberId: PeerId(5)))
            let chCreator = try host.first(
                _internal_addChannelMember(account: account, peerId: ch.id, memberId: PeerId(5))
                |> map { cur, rendered -> [Any] in
                    let isCreator: Bool
                    if case .creator = cur { isCreator = true } else { isCreator = false }
                    return [isCreator, rendered.peers.keys.map { $0.toInt64() }.sorted()]
                }
                |> `catch` { err -> Signal<[Any], NoError> in .single([String(describing: err)]) }
            )
            let chAdmin = try host.first(
                _internal_addChannelMember(account: account, peerId: ch.id, memberId: PeerId(7))
                |> map { _, rendered -> [Int64] in
                    rendered.peers.keys.map { $0.toInt64() }.sorted()
                }
                |> `catch` { _ -> Signal<[Int64], NoError> in .single([]) }
            )
            let nonChannelErr = try host.first(
                _internal_addChannelMember(account: account, peerId: grp.id, memberId: PeerId(5))
                |> map { _ in "ok" }
                |> `catch` { err -> Signal<String, NoError> in .single(String(describing: err)) }
            )
            let missingErr = try host.first(
                _internal_addChannelMember(account: account, peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(999)), memberId: PeerId(5))
                |> map { _ in "ok" }
                |> `catch` { err -> Signal<String, NoError> in .single(String(describing: err)) }
            )
            let memberCount = try host.first(account.postbox.transaction { tx -> Int32 in
                (tx.getPeerCachedData(peerId: ch.id) as? CachedChannelData)?.participantsSummary.memberCount ?? -1
            })
            out = [
                "grpForbidden": grpRes,
                "chCreator": chCreator,
                "chAdminPeers": chAdmin,
                "nonChannelErr": nonChannelErr,
                "missingErr": missingErr,
                "memberCount": memberCount
            ]
        }
        return out
    case "address_names":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let ch = z7aChannel(40)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [ch], update: { _, u in u })
                return true
            })
            let boolTrue = try z7aData(input["boolTrue"])
            engine.enqueue("channels.reorderUsernames", [.value(boolTrue)])
            let names = [
                TelegramPeerUsername(flags: [.isActive], username: "beta"),
                TelegramPeerUsername(flags: [.isActive], username: "alpha")
            ]
            let reorderOk = try host.terminal(_internal_reorderAddressNames(account: account, domain: .peer(ch.id), names: names))
            let savedUsernames = try host.first(account.postbox.transaction { tx -> [String] in
                (tx.getPeer(ch.id) as? TelegramChannel)?.usernames.map(\.username) ?? []
            })
            out = [
                "reorderOk": reorderOk,
                "savedUsernames": savedUsernames
            ]
        }
        return out
    case "invitations_and_join":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            try host.seedUsers([5, 1000], in: account)
            let callReply = try z7aData(input["callReply"])
            engine.enqueue("phone.getGroupCall", [.value(callReply), .value(callReply)])

            let callBySlug = try host.first(
                _internal_joinCallLinkInformation("slug1", account: account)
                |> map { $0.members.map { $0.id.toInt64() } }
                |> `catch` { _ -> Signal<[Int64], NoError> in .single([]) }
            )
            let msgId = MessageId(peerId: PeerId(5), namespace: Namespaces.Message.Cloud, id: 10)
            let callByMsg = try host.first(
                _internal_joinCallInvitationInformation(account: account, messageId: msgId)
                |> map { $0.members.map { $0.id.toInt64() } }
                |> `catch` { _ -> Signal<[Int64], NoError> in .single([]) }
            )
            out = [
                "callBySlug": callBySlug,
                "callByMsg": callByMsg
            ]
        }
        return out
    case "admin_logs_and_photos":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let ch = z7aChannel(60, isForum: true)
            let selfPhoto = [
                TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: 500, sizeSpec: .small, volumeId: nil, localId: nil), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false),
                TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 640), resource: CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: 999, sizeSpec: .fullSize, volumeId: nil, localId: nil), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            ]
            let selfUser = TelegramUser(id: account.peerId, accessHash: .personal(2000), firstName: "Me", lastName: nil, username: nil, phone: nil, photo: selfPhoto, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [ch, selfUser], update: { _, u in u })
                let seedMsg = StoreMessage(id: MessageId(peerId: ch.id, namespace: Namespaces.Message.Cloud, id: 12), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 12, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(5), text: "root", attributes: [], media: [])
                _ = tx.addMessages([seedMsg], location: .UpperHistoryBlock)
                let threadData = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: PeerId(5), info: .init(title: "Topic12", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 12, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                tx.setMessageHistoryThreadInfo(peerId: ch.id, threadId: 12, info: StoredMessageHistoryThreadInfo(threadData))
                return true
            })
            let adminLogReply = try z7aData(input["adminLogReply"])
            let searchPhotosReply = try z7aData(input["searchPhotosReply"])
            let existingPhotoReply = try z7aData(input["existingPhotoReply"])
            engine.enqueue("channels.getAdminLog", [.value(adminLogReply)])
            engine.enqueue("messages.search", [.value(searchPhotosReply)])
            engine.enqueue("photos.updateProfilePhoto", [.value(existingPhotoReply)])

            let events = try host.first(
                channelAdminLogEvents(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: ch.id, maxId: 0, minId: 0, limit: 10, query: nil, filter: nil, admins: nil)
                |> map { result -> [[Any]] in
                    result.events.map { event -> [Any] in
                        switch event.action {
                        case let .deleteMessage(msg):
                            return ["delete", msg.threadId as Any? ?? NSNull(), msg.associatedThreadInfo?.title as Any? ?? NSNull()]
                        case let .changeWallpaper(prev, new):
                            return ["wallpaper", prev != nil, new != nil]
                        default:
                            return ["other"]
                        }
                    }
                }
                |> `catch` { _ -> Signal<[[Any]], NoError> in .single([]) }
            )
            let photos = try host.first(_internal_requestPeerPhotos(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: ch.id))
            let srcRes = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 500, accessHash: 501, sizeSpec: "a", size: 4, fileReference: nil)
            account.postbox.mediaBox.storeResourceData(srcRes.id, data: Data([1, 2, 3, 4]))
            let repA = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: srcRes, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            let updatedImg = try host.first(_internal_updatePeerPhotoExisting(account: account, reference: .cloud(imageId: 500, accessHash: 501, fileReference: Data()), representations: [repA], videoRepresentations: []))
            out = [
                "events": events,
                "photoCount": photos.count,
                "updatedImgId": updatedImg?.imageId.id as Any? ?? NSNull()
            ]
        }
        return out
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
