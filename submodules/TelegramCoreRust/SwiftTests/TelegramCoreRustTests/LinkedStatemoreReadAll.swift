#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func int(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func thread(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func kind(_ value: Any?) -> MessageCounterKind {
    switch value as! String {
    case "mention":
        return .mention
    case "reaction":
        return .reaction
    default:
        return .pollVote
    }
}

private func messageId(_ value: Any?) -> MessageId {
    let pair = value as! [NSNumber]
    return MessageId(peerId: PeerId(pair[0].int64Value), namespace: Namespaces.Message.Cloud, id: pair[1].int32Value)
}

private func content(_ name: String, attributes: inout [MessageAttribute], media: inout [Media]) {
    switch name {
    case "mention":
        attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false))
    case "pendingMention":
        attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: false, pending: true))
    case "consumedMention":
        attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false))
    case "reaction":
        let value = MessageReaction.Reaction.builtin("a")
        attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: value, count: 1, chosenOrder: nil)],
            recentPeers: [ReactionsMessageAttribute.RecentPeer(value: value, isLarge: false, isUnseen: true, isMy: false, peerId: PeerId(22), timestamp: 5)], topPeers: []))
    case "poll":
        let results = TelegramMediaPollResults(voters: [], totalVoters: 1, recentVoters: [], solution: nil, hasUnseenVotes: true, canViewStats: false)
        media.append(TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 5), publicity: .public, kind: .poll(multipleAnswers: false),
            text: "?", textEntities: [], options: [], correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0))
    default:
        preconditionFailure()
    }
}

private func state(_ transaction: Transaction, _ id: MessageId) -> Any {
    guard let message = transaction.getMessage(id) else {
        return NSNull()
    }
    var result: [Any] = []
    for attribute in message.attributes {
        if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute {
            result.append(["mention", attribute.consumed, attribute.pending] as [Any])
        } else if let attribute = attribute as? ReactionsMessageAttribute {
            result.append(["reaction", attribute.hasUnseen] as [Any])
        }
    }
    for case let poll as TelegramMediaPoll in message.media {
        result.append(["poll", poll.results.hasUnseenVotes == true] as [Any])
    }
    result.append(transaction.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id) != nil)
    return result
}

private func queued(_ transaction: Transaction, _ peerId: PeerId) -> [String: Any] {
    var result: [String: Any] = [:]
    for (name, tag) in [("mention", OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages), ("reaction", OperationLogTags.SynchronizeMarkAllUnseenReactions), ("pollVote", OperationLogTags.SynchronizeMarkAllUnseenPollVotes)] {
        var entries: [[Any]] = []
        transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
            var values: (Int64?, Int32, Int32?)?
            if let operation = entry.contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation {
                values = (operation.threadId, operation.maxId, operation.counterVersion)
            } else if let operation = entry.contents as? SynchronizeMarkAllUnseenReactionsOperation {
                values = (operation.threadId, operation.maxId, operation.counterVersion)
            }
            if let values {
                entries.append([values.0.map { $0 as Any } ?? NSNull(), values.1, values.2.map { $0 as Any } ?? NSNull()])
            }
            return true
        })
        result[name] = entries
    }
    return result
}

private func counter(_ transaction: Transaction, _ key: MessageCounterKey) -> Any {
    guard let stats = transaction.getMessageCounterStats(key) else {
        return NSNull()
    }
    let holes = transaction.getMessageCounterHoles(key).map { [Int64($0.lowerBound), Int64($0.upperBound)] }.sorted { $0[0] < $1[0] }
    return [stats.count, stats.knownMembers, stats.lowest.map { $0 as Any } ?? NSNull(), stats.confirmed, holes] as [Any]
}

private func key(_ fields: Fields) -> MessageCounterKey {
    MessageCounterKey(peerId: PeerId(int(fields["peer"])), threadId: thread(fields["thread"]), kind: kind(fields["kind"]))
}

func observeLinkedStatemoreReadAll(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    let clock = messageCounterClearClock
    defer { messageCounterClearClock = clock }
    let now = Atomic<Double>(value: 0)
    messageCounterClearClock = { now.with { $0 } }
    try host.withAccount { account, _ in
        let forum = PeerId(int(input["forum"]))
        _ = try host.first(account.postbox.transaction { transaction in
            let channel = TelegramChannel(id: forum, accessHash: .personal(1), title: "Forum", username: nil, photo: [], creationDate: 0, version: 0,
                participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil,
                bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
        })
        try host.seedUsers([41], in: account)
        var keys: [MessageCounterKey] = []
        var last: Int32?
        for step in input["steps"] as! [Fields] {
            let result: Any = try host.first(account.postbox.transaction { transaction -> Any in
                switch step["op"] as! String {
                case "clock":
                    _ = now.swap((step["now"] as! NSNumber).doubleValue)
                case "messages":
                    let messages = (step["rows"] as! [[Any]]).map { row -> StoreMessage in
                        let id = messageId(row[0])
                        var attributes: [MessageAttribute] = []
                        var media: [Media] = []
                        for name in row[2] as! [String] {
                            content(name, attributes: &attributes, media: &media)
                        }
                        return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread(row[1]),
                            timestamp: 100 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
                            text: "m", attributes: attributes, media: media)
                    }
                    let _ = transaction.addMessages(messages, location: .Random)
                case "count":
                    let counts = step["counts"] as! [NSNumber]
                    writeServerMessageCounters(transaction: transaction, peerId: PeerId(int(step["peer"])), threadId: thread(step["thread"]),
                        topMessageId: (step["top"] as! NSNumber).int32Value,
                        counters: ServerMessageCounters(mentions: counts[0].int32Value, reactions: counts[1].int32Value, pollVotes: counts[2].int32Value), kind: .page)
                case "keys":
                    keys = (step["keys"] as! [Fields]).map(key)
                case "snapshot":
                    return [
                        "keys": keys.map { counter(transaction, $0) },
                        "messages": (step["ids"] as! [Any]).map { state(transaction, messageId($0)) },
                        "queued": queued(transaction, PeerId(int(step["peer"])))
                    ] as [String: Any]
                case "markMentions":
                    markMentionsSeenInteractively(transaction: transaction, ids: (step["ids"] as! [Any]).map(messageId))
                case "readMentions":
                    return markAllMentionsSeenInteractively(transaction: transaction, peerId: PeerId(int(step["peer"])), threadId: thread(step["thread"])).map(\.id).sorted()
                case "readReactions":
                    return markAllReactionsAndPollVotesSeenInteractively(transaction: transaction, peerId: PeerId(int(step["peer"])), threadId: thread(step["thread"])).map(\.id).sorted()
                case "zero":
                    last = zeroMessageCounterForReadAll(transaction: transaction, peerId: PeerId(int(step["peer"])), threadId: thread(step["thread"]), kind: kind(step["kind"]))
                    return last != nil
                case "confirm":
                    let version: Int32?
                    switch step["version"] as! String {
                    case "last":
                        version = last
                    case "stale":
                        version = last.map { $0 - 1 }
                    default:
                        version = nil
                    }
                    confirmMessageCounterReadAll(transaction: transaction, key: key(step), version: version)
                case "acknowledge":
                    acknowledgeMessageCounterRead(transaction: transaction, id: messageId(step["id"]))
                case "move":
                    let target = key(step)
                    transaction.setUnstoredMessageCounterMembership(target, id: (step["id"] as! NSNumber).int32Value, isMember: true)
                case "forget":
                    forgetMessageCountersMovedAfterClears(transaction: transaction)
                default:
                    preconditionFailure()
                }
                return NSNull()
            })
            if !(result is NSNull) {
                trace.append(result)
            }
        }
    }
    return ["trace": trace]
}
#endif
