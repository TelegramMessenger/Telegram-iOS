#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func resetPeerId(_ value: Any) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value), id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func resetMessageId(_ peer: Any, _ id: Any) -> MessageId {
    MessageId(peerId: resetPeerId(peer), namespace: Namespaces.Message.Cloud, id: (id as! NSNumber).int32Value)
}

private func resetRanges(_ set: IndexSet) -> [[Int]] {
    set.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
}

private func resetState(_ input: [String: Any], transaction: Transaction) -> Any {
    let peer = resetPeerId(input["peer"]!)
    let holes: (Int64?) -> [[Int]] = { threadId in
        resetRanges(transaction.getHoles(peerId: peer, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere,
            in: 1 ... (Int32.max - 1)))
    }
    let messages: [[Bool]] = (input["ids"] as! [NSNumber]).map { value in
        let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: value.int32Value)
        return [transaction.getMessage(id) != nil, transaction.wasMessageDeletedRecently(id)]
    }
    return [messages, holes(nil), (input["threads"] as! [NSNumber]).map { holes($0.int64Value) },
        transaction.getPeerThreadCombinedState(peerId: peer) != nil] as [Any]
}

func observeLinkedMsgmoreDebugReset(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try host.withAccount { account, engine in
        engine.enqueue("contacts.resolveUsername", (input["replies"] as! [Any]).map { reply in
            if let text = reply as? String {
                return .error(text)
            }
            return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
        })
        let messages = TelegramEngine(account: account).messages
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "store":
                let id = resetMessageId(action[1], action[2])
                let options = action[3] as! [String: Any]
                var attributes: [MessageAttribute] = []
                var threadId: Int64?
                if let thread = options["reply"] as? NSNumber {
                    let threadMessageId = MessageId(peerId: id.peerId, namespace: Namespaces.Message.Cloud, id: thread.int32Value)
                    attributes.append(ReplyMessageAttribute(messageId: threadMessageId, threadMessageId: threadMessageId, quote: nil,
                        isQuote: false, innerSubject: nil))
                }
                if let source = options["source"] as? [Any] {
                    attributes.append(SourceReferenceMessageAttribute(messageId: resetMessageId(source[0], source[1])))
                }
                if let comments = options["comments"] as? [NSNumber] {
                    attributes.append(ReplyThreadMessageAttribute(count: 1, latestUsers: [], commentsPeerId: resetPeerId(comments),
                        maxMessageId: nil, maxReadMessageId: nil))
                }
                if let topic = options["topic"] as? NSNumber {
                    threadId = topic.int64Value
                }
                try host.first(account.postbox.transaction { transaction in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: threadId, timestamp: 100 + id.id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: nil, text: "stored", attributes: attributes, media: [])], location: .Random)
                    if let threadId {
                        transaction.setMessageHistoryThreadInfo(peerId: id.peerId, threadId: threadId, info: StoredMessageHistoryThreadInfo(
                            data: CodableEntry(data: Data()), summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0,
                                isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
                    }
                })
            case "linked":
                let group = (action[2] as? [NSNumber]).map { resetPeerId($0) }
                try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [resetPeerId(action[1])], update: { _, _ in
                        CachedChannelData().withUpdatedLinkedDiscussionPeerId(.known(group))
                    })
                })
            case "threadState":
                try host.first(account.postbox.transaction { transaction in
                    transaction.setPeerThreadCombinedState(peerId: resetPeerId(action[1]),
                        state: StoredPeerThreadCombinedState(data: CodableEntry(data: Data()), validIndexBoundary: nil))
                })
            case "close":
                let threadId = (action[2] as? NSNumber)?.int64Value
                try host.first(account.postbox.transaction { transaction in
                    transaction.closeHistoryRange(peerId: resetPeerId(action[1]), threadId: threadId, namespace: Namespaces.Message.Cloud,
                        space: .everywhere, range: 1 ... (Int32.max - 1))
                })
            case "delete":
                try host.first(account.postbox.transaction { transaction in
                    transaction.deleteMessages([resetMessageId(action[1], action[2])], forEachMedia: nil)
                })
            case "reset":
                #if DEBUG
                let posts = (action[1] as! [[Any]]).map { (username: $0[0] as! String, postId: ($0[1] as! NSNumber).int32Value) }
                trace.append(try host.terminal(messages.debugResetDiscussionCaches(posts: posts, dropPosts: action[2] as! Bool)))
                #else
                throw CocoaError(.featureUnsupported)
                #endif
            case "resetForum":
                #if DEBUG
                trace.append(try host.terminal(messages.debugResetForumHistory(usernames: action[1] as! [String])))
                #else
                throw CocoaError(.featureUnsupported)
                #endif
            case "state":
                let fields = action[1] as! [String: Any]
                trace.append(try host.first(account.postbox.transaction { resetState(fields, transaction: $0) }))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        requests = engine.payloads("contacts.resolveUsername").map { Array($0) }
    }
    return ["trace": trace, "requests": requests]
}
#endif
