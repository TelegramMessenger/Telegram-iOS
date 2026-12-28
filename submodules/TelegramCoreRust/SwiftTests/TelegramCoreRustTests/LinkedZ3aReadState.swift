#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3aReadUser(_ id: PeerId) -> TelegramUser {
    return TelegramUser(
        id: id,
        accessHash: .personal(id.id._internalGetInt64Value() + 1000),
        firstName: "User",
        lastName: nil,
        username: nil,
        phone: nil,
        photo: [],
        botInfo: nil,
        restrictionInfo: nil,
        flags: [],
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    )
}

func observeLinkedZ3aReadState(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "secretNonSecretPeerRetry":
        var result: [String: Any] = [:]
        try host.withAccount { account, _ in
            let fakeSecretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(81))
            let wrongPeer = z3aReadUser(fakeSecretId)
            let idx = MessageIndex(id: MessageId(peerId: fakeSecretId, namespace: Namespaces.Message.SecretIncoming, id: 1), timestamp: 50)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.updatePeersInternal([wrongPeer], update: { _, updated in updated })
                tx.resetIncomingReadStates([
                    fakeSecretId: [
                        Namespaces.Message.SecretIncoming: .indexBased(maxIncomingReadIndex: idx, maxOutgoingReadIndex: idx, count: 1, markedUnread: false)
                    ]
                ])
                return true
            })
            let succeeded = try host.terminal(synchronizePeerReadState(
                network: account.network,
                postbox: account.postbox,
                stateManager: account.stateManager,
                peerId: fakeSecretId,
                push: true,
                validate: false
            ))
            result = ["succeeded": succeeded]
        }
        return result
    case "pushOtherNamespaceOnly":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let userId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(82))
            let user = z3aReadUser(userId)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                tx.resetIncomingReadStates([
                    userId: [
                        Namespaces.Message.Local: .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 1, maxKnownId: 1, count: 0, markedUnread: false)
                    ]
                ])
                return true
            })
            let succeeded = try host.terminal(synchronizePeerReadState(
                network: account.network,
                postbox: account.postbox,
                stateManager: account.stateManager,
                peerId: userId,
                push: true,
                validate: false
            ))
            result = [
                "succeeded": succeeded,
                "readRequests": engine.payloads("messages.readHistory").count
            ]
        }
        return result
    case "consumeMismatchedActions":
        var result: [String: Any] = [:]
        try host.withAccount { account, _ in
            let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(83))
            let msg1 = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10)
            let msg2 = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 11)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                let s1 = StoreMessage(id: msg1, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "a", attributes: [], media: [])
                let s2 = StoreMessage(id: msg2, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 101, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "b", attributes: [], media: [])
                _ = tx.addMessages([s1, s2], location: .Random)
                tx.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: msg1, action: ReadReactionAction())
                tx.setPendingMessageAction(type: .readReactionOrPollVote, id: msg2, action: ConsumePersonalMessageAction())
                return true
            })
            let d1 = managedConsumePersonalMessagesActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
            let d2 = managedReadReactionOrPollVoteActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
            defer {
                d1.dispose()
                d2.dispose()
            }
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline {
                let cleared = try host.first(account.postbox.transaction { tx -> Bool in
                    tx.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: msg1) == nil
                        && tx.getPendingMessageAction(type: .readReactionOrPollVote, id: msg2) == nil
                })
                if cleared { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            let remaining = try host.first(account.postbox.transaction { tx -> [Bool] in
                [
                    tx.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: msg1) == nil,
                    tx.getPendingMessageAction(type: .readReactionOrPollVote, id: msg2) == nil
                ]
            })
            result = ["cleared": remaining]
        }
        return result
    case "disposeInFlightTagSummary":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let peerId = account.peerId
            let user = z3aReadUser(peerId)
            let held = DispatchGroup()
            held.enter()
            var released = false
            defer {
                if !released { held.leave() }
            }
            let replyBytes = Data((input["searchReply"] as! [NSNumber]).map { $0.uint8Value })
            engine.enqueue("messages.search", [.after(held, delay: .milliseconds(1), replyBytes)])
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                tx.invalidateMessageHistoryTagsSummary(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, tagMask: MessageTags(rawValue: 0), customTag: nil)
                return true
            })
            let disposable = managedSynchronizeMessageHistoryTagSummaries(
                postbox: account.postbox,
                network: account.network,
                stateManager: account.stateManager,
                peerId: peerId,
                threadId: nil
            ).start()
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline {
                if engine.payloads("messages.search").count >= 1 { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            let sentCount = engine.payloads("messages.search").count
            disposable.dispose()
            released = true
            held.leave()
            result = ["sentCount": sentCount]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
