#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func historyEntry(_ value: Any) -> MessageHistoryHolesViewEntry {
    let fields = value as! [String: Any]
    let peerId = coreExecPeerId(fields["peer"]!)
    let threadId = (fields["thread"] as? Int).map { Int64($0) }
    func id(_ value: Any) -> MessageId {
        MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(value as! Int))
    }
    let direction: MessageHistoryViewRelativeHoleDirection
    if let around = fields["around"] {
        direction = .aroundId(id(around))
    } else {
        direction = .range(start: id(fields["from"]!), end: id(fields["to"]!))
    }
    let space: MessageHistoryHoleOperationSpace
    if let tag = fields["tag"] as? Int {
        space = .tag(MessageTags(rawValue: UInt32(tag)))
    } else {
        space = .everywhere
    }
    return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: threadId)), direction: direction, space: space, count: fields["count"] as? Int ?? 100, userId: nil)
}

private final class HistoryOps {
    private var ended: [Int: Atomic<Int>] = [:]
    private var results: [Atomic<[Any]?>] = []
    private var threadCommits: [Atomic<Int>] = []

    private func describe(_ result: FetchMessageHistoryHoleResult?) -> Any {
        guard let result else {
            return NSNull()
        }
        return [result.removedIndices.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }, result.strictRemovedIndices.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }, result.ids.map { Int($0.id) }.sorted()] as [Any]
    }

    private func fill(_ driver: CoreExecDriver, _ signal: Signal<FetchMessageHistoryHoleResult?, NoError>) {
        let box = Atomic<[Any]?>(value: nil)
        driver.subscriptions.append(signal.start(next: { result in
            let _ = box.swap([self.describe(result)])
        }))
        self.results.append(box)
    }

    func perform(_ driver: CoreExecDriver, _ action: [Any]) throws -> Bool {
        guard let manager = driver.manager else {
            return false
        }
        switch action[0] as! String {
        case "show", "preload":
            let entries = (action[1] as! [Any]).map(historyEntry)
            for (index, entry) in entries.enumerated() {
                let key = (action.count > 2 ? action[2] as! Int : 0) + index
                let count = self.ended[key] ?? Atomic<Int>(value: 0)
                self.ended[key] = count
                driver.subscriptions.append(manager.historyFillEnded(entry).start(next: { _ in
                    let _ = count.modify { $0 + 1 }
                }))
            }
            if action[0] as! String == "show" {
                manager.showHistoryHoles(Set(entries), pendingReferences: PendingMessageReferences())
            } else {
                manager.showPreloadHoles(entries)
            }
        case "hide":
            manager.showHistoryHoles([], pendingReferences: nil)
            manager.showPreloadHoles([])
        case "ended":
            let count = self.ended[action[1] as! Int]!
            try driver.wait("fill end") { count.with { $0 } >= 1 }
        case "opener":
            self.fill(driver, manager.fillOpenerHole(historyEntry(action[1]), occupied: action[2] as! Bool))
        case "sparse":
            self.fill(driver, manager.fillSparseHole(historyEntry(action[1])))
        case "result":
            let box = self.results[action[1] as! Int]
            try driver.wait("fill result") { box.with { $0 } != nil }
            driver.observations.append(box.with { $0 }![0])
        case "thread":
            manager.showThreadHole(context: action[1] as! Int, entry: action[2] is NSNull ? nil : historyEntry(action[2]))
        case "watchThread":
            let count = Atomic<Int>(value: 0)
            driver.subscriptions.append(manager.historyThreadCommits(peerId: coreExecPeerId(action[1]), threadId: Int64(action[2] as! Int)).start(next: { _ in
                let _ = count.modify { $0 + 1 }
            }))
            self.threadCommits.append(count)
        case "threadCommitted":
            let count = self.threadCommits[action[1] as! Int]
            try driver.wait("thread commit") { count.with { $0 } >= 1 }
        case "validate":
            let batches = (action[2] as! [[String: Any]]).map { fields -> SyncCoreHistoryValidation in
                let peerId = coreExecPeerId(fields["peer"]!)
                return SyncCoreHistoryValidation(peerId: peerId, threadId: (fields["thread"] as? Int).map { Int64($0) }, tag: (fields["tag"] as? Int).map { MessageTags(rawValue: UInt32($0)) }, ids: (fields["ids"] as! [Int]).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32($0)) })
            }
            manager.showHistoryValidations(view: Int32(action[1] as! Int), batches: batches)
        case "resetPeer":
            manager.resetHistoryPeer(coreExecPeerId(action[1]))
        case "holeCount":
            let peerId = coreExecPeerId(action[1])
            let count = action[2] as! Int
            try driver.wait("\(count) hole ranges") {
                (try? driver.transaction { $0.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud).rangeView.count }) == count
            }
        case "waitMessage":
            let peerId = coreExecPeerId(action[1])
            let id = action[2] as! Int
            try driver.wait("message \(id)") {
                (try? driver.messages(peerId).contains { $0[0] as! Int == id }) == true
            }
        case "threadHoles":
            let peerId = coreExecPeerId(action[1])
            let threadId = Int64(action[2] as! Int)
            driver.observations.append(try driver.transaction { transaction in
                transaction.getHoles(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, in: 1 ... (Int32.max - 1)).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
            })
        default:
            return false
        }
        return true
    }
}

func observeLinkedCoreExecHistory(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let ops = HistoryOps()
    return try runLinkedCoreExec(input, host: host, extra: ops.perform)
}
#endif
