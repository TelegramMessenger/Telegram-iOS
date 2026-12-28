#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func counterKind(_ name: String) -> MessageCounterKind {
    switch name {
    case "mention":
        return .mention
    case "reaction":
        return .reaction
    default:
        return .pollVote
    }
}

private func counterKey(_ value: Any) -> MessageCounterKey {
    let fields = value as! [Any]
    return MessageCounterKey(peerId: coreExecPeerId(fields[0]), threadId: (fields[1] as? Int).map { Int64($0) }, kind: counterKind(fields[2] as! String))
}

private func statsValue(_ stats: MessageCounterStats?) -> Any {
    guard let stats else {
        return NSNull()
    }
    return [Int(stats.count), Int(stats.knownMembers), stats.lowest.map { Int($0) as Any } ?? NSNull(), stats.confirmed] as [Any]
}

private final class CounterOps {
    private var fills: [Atomic<Bool>] = []

    private func readAlls(_ driver: CoreExecDriver, _ kind: MessageCounterKind, _ peerId: PeerId) throws -> [[Any]] {
        try driver.transaction { transaction in
            var result: [[Any]] = []
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: messageCounterReadAllTag(kind), { entry in
                if let operation = entry.contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation {
                    result.append([operation.threadId.map { Int($0) as Any } ?? NSNull(), Int(operation.maxId)])
                }
                if let operation = entry.contents as? SynchronizeMarkAllUnseenReactionsOperation {
                    result.append([operation.threadId.map { Int($0) as Any } ?? NSNull(), Int(operation.maxId)])
                }
                return true
            })
            return result
        }
    }

    func perform(_ driver: CoreExecDriver, _ action: [Any]) throws -> Bool {
        switch action[0] as! String {
        case "counters":
            driver.manager!.showMessageCounters(context: action[1] as! Int, keys: Set((action[2] as! [Any]).map(counterKey)))
        case "fill":
            let done = Atomic<Bool>(value: false)
            let range = action[2] as! [Int32]
            driver.subscriptions.append((driver.manager!.fillMessageCounter(key: counterKey(action[1]), range: range[0] ... range[1]) |> take(1)).start(next: { _ in
                let _ = done.swap(true)
            }))
            self.fills.append(done)
        case "filled":
            let done = self.fills[action[1] as! Int]
            try driver.wait("fill ended") { done.with { $0 } }
        case "resetKey":
            let key = counterKey(action[1])
            try driver.transaction { transaction in
                transaction.resetMessageCounter(key, holeUpperBound: Int32(action[2] as! Int), count: Int32(action[3] as! Int), confirmed: action[4] as! Bool, answerMessageIds: action[5] as! [Int32])
            }
        case "member":
            let key = counterKey(action[1])
            try driver.transaction { transaction in
                transaction.setUnstoredMessageCounterMembership(key, id: Int32(action[2] as! Int), isMember: action[3] as! Bool)
            }
        case "waitStats":
            let key = counterKey(action[1])
            let expected = action[2] as! NSArray
            try driver.wait("stats \(expected)") {
                let value: Any? = try? driver.transaction({ (transaction: Transaction) -> Any in statsValue(transaction.getMessageCounterStats(key)) })
                return (value as? NSArray)?.isEqual(expected) == true
            }
        case "stats":
            let key = counterKey(action[1])
            let value: Any = try driver.transaction { statsValue($0.getMessageCounterStats(key)) }
            driver.observations.append(value)
        case "counterHoles":
            let key = counterKey(action[1])
            driver.observations.append(try driver.transaction { transaction in
                transaction.getMessageCounterHoles(key).map { [Int($0.lowerBound), Int($0.upperBound)] }.sorted { $0[0] < $1[0] }
            })
        case "monoforum":
            let id = coreExecPeerId(action[1])
            let peer = TelegramChannel(id: id, accessHash: .personal(1), title: "Mono", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            try driver.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
                transaction.setPeerChatState(id, state: ChannelState(pts: Int32(action[2] as! Int), invalidatedPts: nil, synchronizedUntilMessageId: nil))
            }
        case "readAll":
            let kind = counterKind(action[1] as! String)
            let peerId = coreExecPeerId(action[2])
            let threadId = (action[3] as? Int).map { Int64($0) }
            let maxId = Int32(action[4] as! Int)
            try driver.transaction { transaction in
                let version = transaction.getMessageCounterVersion(MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind))
                if kind == .mention {
                    addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: version)
                } else if kind == .reaction {
                    addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: version)
                } else {
                    addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: version)
                }
            }
        case "readAllLoop":
            let kind = counterKind(action[1] as! String)
            let postbox = driver.account.postbox
            let network = driver.network
            let manager = driver.manager!
            if kind == .mention {
                driver.subscriptions.append(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: postbox, network: network, stateManager: manager).start())
            } else if kind == .reaction {
                driver.subscriptions.append(managedSynchronizeMarkAllUnseenReactionsOperations(postbox: postbox, network: network, stateManager: manager).start())
            } else {
                driver.subscriptions.append(managedSynchronizeMarkAllUnseenPollVotesOperations(postbox: postbox, network: network, stateManager: manager).start())
            }
        case "readAlls":
            driver.observations.append(try self.readAlls(driver, counterKind(action[1] as! String), coreExecPeerId(action[2])))
        case "waitReadAlls":
            let kind = counterKind(action[1] as! String)
            let peerId = coreExecPeerId(action[2])
            let count = action[3] as! Int
            try driver.wait("read-alls \(count)") {
                (try? self.readAlls(driver, kind, peerId).count) == count
            }
        case "showReadAll":
            driver.manager!.showStoredReadAlls(kind: counterKey(action[1]).kind, stored: [counterKey(action[1]): MessageCounterStoredReadAll(tagLocalIndex: Int32(action[2] as! Int), version: nil)])
        case "oldFill":
            let key = counterKey(action[1])
            let _ = try driver.host.terminal(fillMessageCounterHole(postbox: driver.account.postbox, network: driver.network, accountPeerId: driver.account.peerId, key: key) |> map { _ -> Int in } )
        case "quiet":
            let _ = try driver.host.first(driver.manager!.channelWorkSettled(includingTimers: true))
        default:
            return false
        }
        return true
    }
}

func observeLinkedCoreExecCounters(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let ops = CounterOps()
    return try runLinkedCoreExec(input, host: host, extra: { driver, action in
        try ops.perform(driver, action)
    })
}
#endif
