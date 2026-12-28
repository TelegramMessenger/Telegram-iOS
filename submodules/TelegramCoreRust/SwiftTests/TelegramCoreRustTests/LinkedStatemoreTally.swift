#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func tallyOpRequire<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func tallyOpPeer(_ value: Any) throws -> PeerId {
    let pair: [Int64] = try tallyOpRequire(value)
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(Int32(pair[0])), id: PeerId.Id._internalFromInt64Value(pair[1]))
}

private func tallyOpThread(_ value: Any) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func tallyOpKind(_ value: Any) throws -> MessageCounterKind {
    switch value as? String {
    case "mention": return .mention
    case "reaction": return .reaction
    case "poll": return .pollVote
    default: throw CocoaError(.featureUnsupported)
    }
}

private func tallyOpKindNames(_ kinds: [MessageCounterKind]) -> [String] {
    kinds.map { kind in
        kind == .mention ? "mention" : (kind == .reaction ? "reaction" : "poll")
    }
}

private func tallyOpKey(_ peer: Any, _ thread: Any, _ kind: Any) throws -> MessageCounterKey {
    MessageCounterKey(peerId: try tallyOpPeer(peer), threadId: tallyOpThread(thread), kind: try tallyOpKind(kind))
}

private func tallyOpMessageId(_ peer: Any, _ id: Any) throws -> MessageId {
    MessageId(peerId: try tallyOpPeer(peer), namespace: Namespaces.Message.Cloud, id: try tallyOpRequire(id))
}

private func tallyOpState(_ transaction: Transaction, _ key: MessageCounterKey) -> Any {
    guard let stats = transaction.getMessageCounterStats(key) else {
        return NSNull()
    }
    let holes = transaction.getMessageCounterHoles(key).map { [$0.lowerBound, $0.upperBound] }
    return [stats.count, stats.knownMembers, stats.confirmed, holes, transaction.getMessageCounterMembers(key, from: 0, limit: 0)] as [Any]
}

private func tallyOpPoll(_ unseen: Bool?) -> TelegramMediaPoll {
    TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 9), publicity: .anonymous,
        kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil,
        results: TelegramMediaPollResults(voters: nil, totalVoters: 4, recentVoters: [], solution: nil, hasUnseenVotes: unseen, canViewStats: false),
        isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 5)
}

private func tallyOpContents(_ spec: [String: Any]) throws -> ([MessageAttribute], [Media]) {
    var attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: [])]
    if let mention = spec["mention"] as? [Bool] {
        attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: mention[0], pending: mention[1]))
    }
    if let reactions = spec["reaction"] as? [Bool] {
        let peers = reactions.enumerated().map { index, unseen in
            ReactionsMessageAttribute.RecentPeer(value: .builtin("a"), isLarge: false, isUnseen: unseen, isMy: false,
                peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(Int64(index + 1))), timestamp: nil)
        }
        attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: peers, topPeers: []))
    }
    var media: [Media] = []
    if let poll = spec["poll"] {
        media.append(tallyOpPoll(poll as? Bool))
    }
    return (attributes, media)
}

private func tallyOpDescribe(_ attributes: [MessageAttribute], _ media: [Media]) -> [String: Any] {
    var result: [String: Any] = ["attributes": attributes.count, "media": media.count]
    for attribute in attributes {
        if let mention = attribute as? ConsumablePersonalMentionMessageAttribute {
            result["mention"] = [mention.consumed, mention.pending]
        } else if let reactions = attribute as? ReactionsMessageAttribute {
            result["reaction"] = reactions.recentPeers.map(\.isUnseen)
        }
    }
    for item in media {
        if let poll = item as? TelegramMediaPoll {
            result["poll"] = poll.results.hasUnseenVotes.map { $0 as Any } ?? NSNull()
        }
    }
    return result
}

private func tallyOpApply(_ op: [Any], transaction: Transaction, mark: inout Int64) throws -> Any? {
    let name: String = try tallyOpRequire(op[0])
    switch name {
    case "channel":
        let peerId = try tallyOpPeer(op[1])
        let layout: String = try tallyOpRequire(op[2])
        var flags: TelegramChannelFlags = []
        if layout == "forum" { flags.insert(.isForum) }
        if layout == "monoforum" { flags.insert(.isMonoforum) }
        let channel = TelegramChannel(id: peerId, accessHash: .personal(77), title: "Group", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
        if let pts = op[3] as? NSNumber {
            transaction.setPeerChatState(peerId, state: ChannelState(pts: pts.int32Value, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        }
        return nil
    case "accountPts":
        let state = transaction.getState() as? AuthorizedAccountState ?? AuthorizedAccountState(isTestingEnvironment: true,
            masterDatacenterId: 2, peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1000)),
            state: nil, invalidatedChannels: [])
        transaction.setState(state.changedState(AuthorizedAccountState.State(pts: try tallyOpRequire(op[1]), qts: 0, date: 1, seq: 0)))
        return nil
    case "kinds":
        return tallyOpKindNames(serverMessageCounterKinds(transaction: transaction, peerId: try tallyOpPeer(op[1]), threadId: tallyOpThread(op[2])))
    case "mark":
        mark = transaction.messageCounterChangeMark()
        return nil
    case "write":
        let counts: [Int32] = try tallyOpRequire(op[4])
        writeServerMessageCounters(transaction: transaction, peerId: try tallyOpPeer(op[1]), threadId: tallyOpThread(op[2]),
            topMessageId: try tallyOpRequire(op[3]), counters: ServerMessageCounters(mentions: counts[0], reactions: counts[1], pollVotes: counts[2]),
            kind: (op[5] as? String) == "reset" ? .reset : .page, answerMessageIds: op[6] as? [Int32],
            pageMark: (op[7] as? Bool) == true ? mark : nil, aheadPts: (op[8] as? NSNumber)?.int32Value)
        return nil
    case "one":
        writeServerMessageCounter(transaction: transaction, peerId: try tallyOpPeer(op[1]), threadId: tallyOpThread(op[2]),
            counterKind: try tallyOpKind(op[3]), topMessageId: try tallyOpRequire(op[4]), count: try tallyOpRequire(op[5]), kind: .page)
        return nil
    case "state":
        return tallyOpState(transaction, try tallyOpKey(op[1], op[2], op[3]))
    case "version":
        return transaction.getMessageCounterVersion(try tallyOpKey(op[1], op[2], op[3])).map { $0 as Any } ?? NSNull()
    case "member":
        let kinds: [String] = try tallyOpRequire(op[4])
        updateUnstoredMessageCounters(transaction: transaction, id: try tallyOpMessageId(op[1], op[3]), threadId: tallyOpThread(op[2]),
            kinds: try kinds.map { try tallyOpKind($0) }, isMember: try tallyOpRequire(op[5]))
        return nil
    case "scheduledMember":
        updateUnstoredMessageCounters(transaction: transaction,
            id: MessageId(peerId: try tallyOpPeer(op[1]), namespace: Namespaces.Message.ScheduledCloud, id: try tallyOpRequire(op[2])),
            threadId: nil, kinds: [.mention], isMember: true)
        return nil
    case "queueRemove":
        let peerId = try tallyOpPeer(op[1])
        let ids: [Int32] = try tallyOpRequire(op[3])
        cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: peerId, threadId: tallyOpThread(op[2]),
            messageIds: ids.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) }, type: .forEveryone)
        return nil
    case "queueClear":
        let peerId = try tallyOpPeer(op[1])
        cloudChatAddClearHistoryOperation(transaction: transaction, peerId: peerId, threadId: tallyOpThread(op[2]),
            explicitTopMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: try tallyOpRequire(op[3])),
            minTimestamp: (op[4] as? NSNumber)?.int32Value, maxTimestamp: nil, type: .forEveryone)
        return nil
    case "queued":
        return messageDeletionQueued(transaction: transaction, id: try tallyOpMessageId(op[1], op[3]), threadId: tallyOpThread(op[2]))
    case "readAll":
        let peerId = try tallyOpPeer(op[1])
        let maxId: MessageId.Id = 50
        switch try tallyOpKind(op[2]) {
        case .mention:
            addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: tallyOpThread(op[3]), counterVersion: nil)
        case .reaction:
            addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: tallyOpThread(op[3]))
        default:
            addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: tallyOpThread(op[3]))
        }
        return nil
    case "pendingRead":
        return messageCounterHasPendingLocalRead(transaction: transaction, key: try tallyOpKey(op[1], op[2], op[3]))
    case "queuedReadAll":
        return messageCounterHasQueuedReadAll(transaction: transaction, key: try tallyOpKey(op[1], op[2], op[3]))
    case "store":
        let peerId = try tallyOpPeer(op[1])
        let id: Int32 = try tallyOpRequire(op[2])
        let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil,
            globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100 + id, flags: [.Incoming], tags: [], globalTags: [],
            localTags: [], forwardInfo: nil, authorId: nil, text: "m",
            attributes: (op[3] as? Bool) == true ? [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)] : [], media: [])], location: .Random)
        return nil
    case "pendingAction":
        let id = try tallyOpMessageId(op[1], op[2])
        if (op[3] as? String) == "consume" {
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: ConsumePersonalMessageAction())
        } else {
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: id, action: ReadReactionAction())
        }
        return nil
    case "aheadPts":
        return messageCounterAheadPts(transaction: transaction, peerId: try tallyOpPeer(op[1]), answerPts: (op[2] as? NSNumber)?.int32Value)
            .map { $0 as Any } ?? NSNull()
    case "forgetUnattributed":
        forgetMessageCountersOfUnattributedIds(transaction: transaction)
        return nil
    case "forgetTooLong":
        let peers: [Any] = try tallyOpRequire(op[1])
        forgetChannelMessageCountersOnTooLong(transaction: transaction, channels: Set(try peers.map { try tallyOpPeer($0) }))
        return nil
    case "forget":
        forgetMessageCounter(transaction: transaction, key: try tallyOpKey(op[1], op[2], op[3]), reason: .batchOrder)
        return nil
    case "catchUp":
        forgetMessageCountersMovedBeforeCatchingUp(transaction: transaction)
        return nil
    case "keptOut":
        messageCounterKeptOut(transaction: transaction, id: try tallyOpMessageId(op[1], op[3]), threadId: tallyOpThread(op[2]), kind: try tallyOpKind(op[4]))
        return nil
    case "drift":
        guard let drift = messageCounterDrift(transaction: transaction, key: try tallyOpKey(op[1], op[2], op[3]),
            serverCount: try tallyOpRequire(op[4]), answerPts: (op[5] as? NSNumber)?.int32Value) else {
            return NSNull()
        }
        return [drift.stored, drift.server, drift.answerPts.map { $0 as Any } ?? NSNull(), drift.storedPts.map { $0 as Any } ?? NSNull(),
            drift.description.replacingOccurrences(of: "\(drift.key)", with: "<key>")] as [Any]
    case "kindsOf":
        let spec: [String: Any] = try tallyOpRequire(op[1])
        let (attributes, media) = try tallyOpContents(spec)
        let kinds = messageCounterKinds(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser,
            id: PeerId.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 1), attributes: attributes, media: media)
        return tallyOpKindNames(MessageCounterKind.all.filter { kinds.contains($0) })
    case "keptVersion":
        let names: [String] = try tallyOpRequire(op[1])
        let spec: [String: Any] = try tallyOpRequire(op[2])
        let (attributes, media) = try tallyOpContents(spec)
        var kinds: MessageCounterKind = []
        for kind in names {
            kinds.insert(try tallyOpKind(kind))
        }
        let result = messageCounterKeptOutVersion(kinds: kinds, attributes: attributes, media: media)
        return tallyOpDescribe(result.0, result.1)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedStatemoreTally(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let transactions: [[[Any]]] = try tallyOpRequire(input["transactions"])
    var output: [[Any]] = []
    try host.withAccount { account, _ in
        var mark: Int64 = 0
        for operations in transactions {
            let results: [Any] = try host.first(account.postbox.transaction { transaction -> Result<[Any], Error> in
                Result {
                    var results: [Any] = []
                    for operation in operations {
                        if let value = try tallyOpApply(operation, transaction: transaction, mark: &mark) {
                            results.append(value)
                        }
                    }
                    return results
                }
            }).get()
            output.append(results)
        }
    }
    return output
}
#endif
