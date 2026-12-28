#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func z4MsgId(_ raw: Any?) -> MessageId {
    let parts = raw as! [Int64]
    return MessageId(peerId: PeerId(parts[0]), namespace: Int32(parts[1]), id: Int32(parts[2]))
}

private func z4MakeChannel(id: PeerId, flags: TelegramChannelFlags) -> TelegramChannel {
    TelegramChannel(
        id: id,
        accessHash: .personal(id.id._internalGetInt64Value() + 2000),
        title: "Channel",
        username: nil,
        photo: [],
        creationDate: 0,
        version: 1,
        participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: [])),
        flags: flags,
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

private func z4MakePoll(id: Int64, hasUnseenVotes: Bool) -> TelegramMediaPoll {
    let option = TelegramMediaPollOption(text: "A", entities: [], opaqueIdentifier: Data([1]), date: nil, addedBy: nil)
    let results = TelegramMediaPollResults(voters: nil, totalVoters: 1, recentVoters: [], solution: nil, hasUnseenVotes: hasUnseenVotes, canViewStats: false)
    return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: [option], correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
}

private func z4MakeImage(id: Int64, account: Account) -> TelegramMediaImage {
    let resource = LocalFileMediaResource(fileId: id, size: 4)
    account.postbox.mediaBox.storeResourceData(resource.id, data: Data([1, 2, 3, 4]), synchronous: true)
    let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 8, height: 8), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func z4MakeStoreMessage(_ spec: [String: Any], account: Account) -> StoreMessage {
    let id = z4MsgId(spec["id"])
    let timestamp = Int32(spec["timestamp"] as? Int64 ?? 100)
    let incoming = spec["incoming"] as? Bool ?? false
    var flags = StoreMessageFlags()
    if incoming {
        flags.insert(.Incoming)
    }
    var attributes: [MessageAttribute] = []
    var media: [Media] = []
    if let marker = spec["ephemeralMarker"] as? [String: Any] {
        attributes.append(EphemeralOutgoingMessageAttribute(botPeerId: PeerId(marker["bot"] as! Int64), randomId: marker["random"] as! Int64, state: .init(rawValue: marker["state"] as! Int32)!, isWelcomeTemplate: marker["welcome"] as! Bool))
    }
    if let autoclear = spec["autoclear"] as? Int64 {
        attributes.append(AutoclearTimeoutMessageAttribute(timeout: Int32(autoclear), countdownBeginTime: nil))
    }
    if let unseenReaction = spec["unseenReaction"] as? Bool {
        let peerId = PeerId(41)
        attributes.append(ReactionsMessageAttribute(
            canViewList: true,
            isTags: false,
            reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)],
            recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: unseenReaction, isMy: false, peerId: peerId, timestamp: 100)],
            topPeers: []
        ))
    }
    if let pollId = spec["pollId"] as? Int64 {
        let unseen = spec["unseenVotes"] as? Bool ?? false
        media.append(z4MakePoll(id: pollId, hasUnseenVotes: unseen))
    }
    if let imageId = spec["imageId"] as? Int64 {
        media.append(z4MakeImage(id: imageId, account: account))
    }
    let forwardInfo: StoreMessageForwardInfo? = (spec["forwarded"] as? Bool == true)
        ? StoreMessageForwardInfo(authorId: PeerId(41), sourceId: nil, sourceMessageId: nil, date: 90, authorSignature: "Sig", psaType: nil, flags: [])
        : nil
    let groupingKey = spec["groupingKey"] as? Int64
    let threadId = spec["threadId"] as? Int64
    let globallyUniqueId = spec["globallyUniqueId"] as? Int64
    return StoreMessage(
        id: id,
        customStableId: nil,
        globallyUniqueId: globallyUniqueId,
        groupingKey: groupingKey,
        threadId: threadId,
        timestamp: timestamp,
        flags: flags,
        tags: [],
        globalTags: [],
        localTags: [],
        forwardInfo: forwardInfo,
        authorId: PeerId(41),
        text: spec["text"] as? String ?? "Msg",
        attributes: attributes,
        media: media
    )
}

func observeLinkedZ4EphemeralConsume(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, network in
        try host.seedUsers([41, 42, 1000], in: account)
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(63))
        let forumId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(70))
        let monoforumId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(71))
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(80))
        _ = try host.first(account.postbox.transaction { transaction in
            let peers: [Peer] = [
                TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1),
                z4MakeChannel(id: forumId, flags: [.isForum]),
                z4MakeChannel(id: monoforumId, flags: [.isMonoforum]),
                TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: PeerId(41), accessHash: 500, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil)
            ]
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [groupId]) { _, _ in CachedGroupData() }
            transaction.setPeerChatState(secretId, state: SecretChatState(role: .creator, embeddedState: .terminated, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil))
        })
        if let replies = input["replies"] as? [String: [Any]] {
            for (method, values) in replies {
                network.enqueue(method, values.map { value in
                    if let err = value as? String {
                        return .error(err)
                    }
                    return .value(Data(value as! [UInt8]))
                })
            }
        }
        let messages = TelegramEngine(account: account).messages
        for action in input["actions"] as! [[String: Any]] {
            switch action["op"] as! String {
            case "insert":
                let rows = (action["rows"] as! [[String: Any]]).map { z4MakeStoreMessage($0, account: account) }
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages(rows, location: .Random)
                })
            case "retryEphemeral":
                let result = try host.first(messages.retryEphemeralOutgoingMessage(messageId: z4MsgId(action["id"])))
                trace.append(result.map { [$0.peerId.toInt64(), Int64($0.namespace), Int64($0.id)] } as Any)
            case "consumeContent":
                _ = try host.first(_internal_markMessageContentAsConsumedInteractively(postbox: account.postbox, messageId: z4MsgId(action["id"])))
                let info: [Any] = try host.first(account.postbox.transaction { transaction in
                    let msg = transaction.getMessage(z4MsgId(action["id"]))
                    let ac = msg?.attributes.compactMap { $0 as? AutoclearTimeoutMessageAttribute }.first
                    return [ac?.timeout as Any, ac?.countdownBeginTime != nil]
                })
                trace.append(info)
            case "markReactionsSeen":
                let id = z4MsgId(action["id"])
                _ = try host.first(_internal_markReactionsOrPollVotesAsSeenInteractively(postbox: account.postbox, messageId: id))
                let info: [Any] = try host.first(account.postbox.transaction { transaction in
                    let msg = transaction.getMessage(id)
                    let reactions = msg?.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first
                    let poll = msg?.media.compactMap { $0 as? TelegramMediaPoll }.first
                    let hasAction = transaction.getPendingMessageAction(type: .readReactionOrPollVote, id: id) != nil
                    return [reactions?.hasUnseen as Any, poll?.results.hasUnseenVotes as Any, msg?.forwardInfo?.authorSignature as Any, hasAction]
                })
                trace.append(info)
            case "clearCloudDrafts":
                trace.append(try host.terminal(_internal_clearCloudDraftsInteractively(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)))
            case "deleteGroup":
                let ids = (action["ids"] as! [Any]).map { z4MsgId($0) }
                let deleteAll = action["deleteAll"] as! Bool
                let remaining: [Int32] = try host.first(account.postbox.transaction { transaction in
                    deleteMessagesInteractively(transaction: transaction, stateManager: account.stateManager, postbox: account.postbox, messageIds: ids, type: .forLocalPeer, deleteAllInGroup: deleteAll, removeIfPossiblyDelivered: true)
                    return (action["check"] as! [Any]).compactMap { raw in
                        let id = z4MsgId(raw)
                        return transaction.getMessage(id) != nil ? id.id : nil
                    }
                })
                trace.append(remaining)
            case "clearHistoryToTop":
                let peerId = PeerId(action["peer"] as! Int64)
                let mode = action["mode"] as! String
                let top = Int32(action["top"] as! Int64)
                let namespaces: MessageIdNamespaces = mode == "all" ? .all : .just([Namespaces.Message.Cloud, Namespaces.Message.Local])
                let existsAfter: [Bool] = try host.first(account.postbox.transaction { transaction in
                    _internal_clearHistory(transaction: transaction, mediaBox: account.postbox.mediaBox, peerId: peerId, threadId: nil, namespaces: namespaces, claim: .toTop(top))
                    return (action["check"] as! [Any]).map { transaction.getMessage(z4MsgId($0)) != nil }
                })
                trace.append(existsAfter)
            case "clearHistoryInRange":
                let peerId = PeerId(action["peer"] as! Int64)
                let minTs = Int32(action["minTs"] as! Int64)
                let maxTs = Int32(action["maxTs"] as! Int64)
                let existsAfter: [Bool] = try host.first(account.postbox.transaction { transaction in
                    _internal_clearHistoryInRange(transaction: transaction, mediaBox: account.postbox.mediaBox, peerId: peerId, threadId: nil, minTimestamp: minTs, maxTimestamp: maxTs, namespaces: .all)
                    return (action["check"] as! [Any]).map { transaction.getMessage(z4MsgId($0)) != nil }
                })
                trace.append(existsAfter)
            case "readMsg":
                let exists = try host.first(account.postbox.transaction { $0.getMessage(z4MsgId(action["id"])) != nil })
                trace.append(exists)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            payloads[method] = network.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": payloads]
}
#endif
