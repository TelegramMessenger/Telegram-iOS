#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func secretIndex(_ peerId: PeerId, _ id: Int32, _ timestamp: Int32) -> MessageIndex {
    MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.SecretIncoming, id: id), timestamp: timestamp)
}

private func syncValue(_ transaction: Transaction, _ peerId: PeerId) -> Any {
    switch transaction.getIncomingReadStateSynchronizationOperation(peerId) {
    case let .Push(_, thenSync)?:
        return thenSync ? "push then sync" : "push"
    case .Validate?:
        return "validate"
    case nil:
        return "none"
    }
}

private func performReadOp(_ driver: CoreExecDriver, _ action: [Any]) throws -> Bool {
    switch action[0] as! String {
    case "readUpTo":
        let peerId = coreExecPeerId(action[1])
        let id = Int32(action[2] as! Int)
        try driver.transaction { transaction in
            let _ = transaction.applyInteractiveReadMaxIndex(MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1000 + id))
        }
    case "validate":
        let peerId = coreExecPeerId(action[1])
        try driver.transaction { transaction in
            transaction.setNeedsIncomingReadStateSynchronization(peerId)
        }
    case "markUnread":
        let peerId = coreExecPeerId(action[1])
        let namespace = peerId.namespace == Namespaces.Peer.SecretChat ? Namespaces.Message.SecretIncoming : Namespaces.Message.Cloud
        try driver.transaction { transaction in
            transaction.applyMarkUnread(peerId: peerId, namespace: namespace, value: action[2] as! Bool, interactive: true)
        }
    case "secretChat":
        let peerId = coreExecPeerId(action[1])
        let userId = coreExecPeerId(action[2])
        let date = Int32(action[3] as! Int)
        let chat = TelegramSecretChat(id: peerId, creationDate: 1, regularPeerId: userId, accessHash: 77, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let message = StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.SecretIncoming, id: 5), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: date, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: userId, text: "secret", attributes: [], media: [])
        try driver.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [chat], update: { _, updated in updated })
            let _ = transaction.addMessages([message], location: .UpperHistoryBlock)
            let zero = secretIndex(peerId, 1, 0)
            transaction.resetIncomingReadStates([peerId: [Namespaces.Message.SecretIncoming: .indexBased(maxIncomingReadIndex: zero, maxOutgoingReadIndex: zero, count: date == 0 ? 0 : 1, markedUnread: false)]])
        }
    case "readSecret":
        let peerId = coreExecPeerId(action[1])
        let date = Int32(action[2] as! Int)
        try driver.transaction { transaction in
            let _ = transaction.applyInteractiveReadMaxIndex(secretIndex(peerId, 5, date))
        }
    case "readThread":
        let peerId = coreExecPeerId(action[1])
        let thread = Int64(action[2] as! Int)
        try driver.transaction { transaction in
            addPendingThreadRead(transaction: transaction, peerId: peerId, threadId: thread, maxId: Int32(action[3] as! Int))
        }
    case "readFeeders":
        driver.subscriptions.append(managedSynchronizePeerReadStates(network: driver.network, postbox: driver.account.postbox, stateManager: driver.manager!).start())
        driver.subscriptions.append(managedThreadReadPushes(postbox: driver.account.postbox, network: driver.network, stateManager: driver.manager!).start())
    case "waitSync":
        let peerId = coreExecPeerId(action[1])
        let expected = action[2] as! String
        try driver.wait("sync \(expected)") {
            (try? driver.transaction { syncValue($0, peerId) as! String }) == expected
        }
    case "sync":
        let peerId = coreExecPeerId(action[1])
        let value: String = try driver.transaction { syncValue($0, peerId) as! String }
        driver.observations.append(value)
    case "waitThreadReads":
        let count = action[1] as! Int
        try driver.wait("thread reads \(count)") {
            (try? driver.transaction { $0.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items.count ?? 0 }) == count
        }
    case "pause":
        Thread.sleep(forTimeInterval: 0.3)
    case "dropThreadReads":
        try driver.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.pendingThreadReads, value: nil)
        }
    case "threadReads":
        let items: [[Int64]] = try driver.transaction { transaction in
            (transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []).map { [$0.peerId, $0.threadId, Int64($0.maxId)] }
        }
        driver.observations.append(items)
    case "draft":
        let peerId = coreExecPeerId(action[1])
        let draft: Any = try driver.transaction { transaction -> Any in
            let state = transaction.getPeerChatInterfaceState(peerId)?.data.flatMap { try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: $0) }
            return state?.synchronizeableInputState.map { [$0.text, Int($0.timestamp)] as [Any] as Any } ?? NSNull()
        }
        driver.observations.append(draft)
    case "monoforum":
        let id = coreExecPeerId(action[1])
        let peer = TelegramChannel(id: id, accessHash: .personal(1), title: "Mono", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .left, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        try driver.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
        }
    default:
        return false
    }
    return true
}

func observeLinkedCoreExecReads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try runLinkedCoreExec(input, host: host, extra: performReadOp)
}
#endif
