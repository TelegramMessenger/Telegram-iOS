#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func r2ReplayPeer(_ namespace: PeerId.Namespace, _ value: Any?) -> PeerId {
    PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value((value as! NSNumber).int64Value))
}

private func r2ReplayContext(_ transaction: Transaction, _ account: Account, _ manager: AccountManager<TelegramAccountManagerTypes>) -> ReplayContext {
    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: []))
    let state = initialStateWithPeerIds(transaction, peerIds: Set(), activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
    let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
    return ReplayContext(accountManager: manager, postbox: account.postbox, accountPeerId: account.peerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified, prepass: ReplayPrepass.prepare(transaction: transaction, finalState: finalState), storyReactionContext: nil, storyRefreshContext: nil, storyViewRefreshContext: nil)
}

private func r2ReplayDraft(_ transaction: Transaction, _ key: PeerAndThreadId) -> Any {
    var result: Any = NSNull()
    transaction.combineTypingDrafts(locations: Set([key]), update: { _, current in
        if let current {
            result = ["id": current.id, "text": current.text, "stopped": current.isStopped] as [String: Any]
        }
        return current
    })
    return result
}

private func r2ReplayChannel(_ transaction: Transaction, _ peerId: PeerId) -> Any {
    guard let state = transaction.getPeerChatState(peerId) as? ChannelState else {
        return NSNull()
    }
    return [
        "pts": state.pts,
        "invalidatedPts": state.invalidatedPts.map { $0 as Any } ?? NSNull(),
        "synchronizedUntil": state.synchronizedUntilMessageId.map { $0 as Any } ?? NSNull()
    ] as [String: Any]
}

func observeLinkedR2Replay(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, _ in
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("r2-replay-\(UUID().uuidString)")
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer {
            host.drainManager(manager)
            try? FileManager.default.removeItem(at: dir)
        }
        switch input["case"] as! String {
        case "state_operations_as_content":
            let channel = r2ReplayPeer(Namespaces.Peer.CloudChannel, input["channel"])
            let pts = (input["channelPts"] as! NSNumber).int32Value
            let invalidated = (input["invalidatedPts"] as! NSNumber).int32Value
            let until = (input["until"] as! NSNumber).int32Value
            let next = (input["state"] as! [NSNumber]).map(\.int32Value)
            output = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                let context = r2ReplayContext(transaction, account, manager)
                context.applyContentOperations([
                    .UpdateState(AuthorizedAccountState.State(pts: next[0], qts: next[1], date: next[2], seq: next[3])),
                    .UpdateChannelState(channel, pts),
                    .UpdateChannelInvalidationPts(channel, invalidated),
                    .UpdateChannelSynchronizedUntilMessage(channel, until)
                ])
                let stored = (transaction.getState() as! AuthorizedAccountState).state!
                return [
                    "state": [stored.pts, stored.qts, stored.date, stored.seq],
                    "channel": r2ReplayChannel(transaction, channel),
                    "raise": context.synchronizedUntilRaises[channel].map { $0 as Any } ?? NSNull()
                ]
            })
        case "cancels_offset_pending":
            let user = r2ReplayPeer(Namespaces.Peer.CloudUser, input["user"])
            let cancels = (input["cancels"] as! [NSNumber]).map(\.int32Value)
            let pendingAt = (input["pendingAt"] as! NSNumber).int32Value
            let key = PeerAndThreadId(peerId: user, threadId: nil)
            output = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                _ = transaction.addMessages([
                    StoreMessage(id: MessageId(peerId: user, namespace: Namespaces.Message.Local, id: 5), customStableId: nil, globallyUniqueId: 77, groupingKey: nil, threadId: nil, timestamp: pendingAt, flags: [.Unsent], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "pending", attributes: [], media: [])
                ], location: .Random)
                let context = r2ReplayContext(transaction, account, manager)
                context.liveTypingDraftUpdates[key] = cancels.map { .cancel(updatedTimestamp: $0) }
                context.applyLiveTypingDraftUpdates()
                return [
                    "pendingTimestamp": transaction.getMessage(MessageId(peerId: user, namespace: Namespaces.Message.Local, id: 5))!.timestamp,
                    "draft": r2ReplayDraft(transaction, key)
                ]
            })
        default:
            let user = r2ReplayPeer(Namespaces.Peer.CloudUser, input["user"])
            let key = PeerAndThreadId(peerId: user, threadId: nil)
            let text = input["text"] as! String
            output = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                let context = r2ReplayContext(transaction, account, manager)
                context.liveTypingDraftUpdates[key] = [.update(ReplayContext.LiveTypingDraftUpdate.Update(id: 91, threadId: nil, authorId: user, timestamp: 1000, canStop: false, keepOnStop: false, content: .plain(text: text, entities: [])))]
                context.applyLiveTypingDraftUpdates()
                let seeded = r2ReplayDraft(transaction, key)
                context.liveTypingDraftUpdates[key] = []
                context.applyLiveTypingDraftUpdates()
                return ["seeded": seeded, "afterEmpty": r2ReplayDraft(transaction, key)]
            })
        }
    }
    return output
}
#endif
