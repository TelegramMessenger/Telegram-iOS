import Foundation
import Postbox
import SwiftSignalKit

private let globalPeer = PeerId(901)

private func globalId(_ n: Int32) -> MessageId {
    MessageId(peerId: globalPeer, namespace: 0, id: n)
}

private func globalIndex(_ pair: [Int32]) -> MessageIndex {
    MessageIndex(id: globalId(pair[0]), timestamp: pair[1])
}

private func globalKey(_ selector: [Any]) -> PostboxViewKey {
    let mask = MessageTags(rawValue: 8)
    switch selector[0] as! String {
    case "page":
        let anchor = (selector[2] as? [Int32]).map(globalIndex) ?? .absoluteUpperBound()
        return .globalMessageTags(globalTag: GlobalMessageTags(rawValue: 1), position: anchor,
            count: selector[1] as! Int, groupingPredicate: nil)
    case "groups": return .synchronizeGroupMessageStats
    case "empty": return .historyTagInfo(peerId: globalPeer, tag: mask)
    case "count":
        return .historyTagSummaryView(tag: mask, peerId: globalPeer, threadId: nil, namespace: 0, customTag: nil)
    case "invalid":
        return .invalidatedMessageHistoryTagSummaries(peerId: (selector[1] as? Int64).map(PeerId.init),
            threadId: selector[2] as? Int64, tagMask: mask, namespace: 0)
    default: fatalError("unknown global view")
    }
}

private func globalSnapshot(_ view: PostboxView) -> Any {
    switch view {
    case let page as GlobalMessageTagsView:
        let rows = page.entries.map { entry -> [Int32] in
            switch entry {
            case let .message(m): return [m.id.id, m.timestamp]
            case let .hole(i): return [-1, i.timestamp]
            }
        }
        return [page.earlier?.id.id as Any, rows, page.later?.id.id as Any]
    case let groups as SynchronizeGroupMessageStatsView:
        return groups.groupsAndNamespaces.map { [$0.groupId.rawValue, $0.namespace] }.sorted { $0.lexicographicallyPrecedes($1) }
    case let empty as HistoryTagInfoView: return empty.isEmpty
    case let count as MessageHistoryTagSummaryView: return count.count as Any
    case let invalid as InvalidatedMessageHistoryTagSummariesView:
        return invalid.entries.sorted { $0.key < $1.key }.map { item -> [Any] in
            [item.key.peerId.toInt64(), item.key.threadId as Any, item.key.customTag.map { hex($0.makeData()) } as Any, item.version]
        }
    default: fatalError("unknown global snapshot")
    }
}

private func globalWrite(_ tx: Transaction, _ action: [Any]) {
    let name = action[0] as! String
    func n(_ i: Int) -> Int32 { action[i] as! Int32 }
    switch name {
    case "mark", "confirm":
        let group = PeerGroupId(rawValue: n(1))
        if name == "mark" {
            tx.setNeedsPeerGroupMessageStatsSynchronization(groupId: group, namespace: n(2))
        } else {
            tx.confirmSynchronizedPeerGroupMessageStats(groupId: group, namespace: n(2))
        }
    case "invalidate", "resolve", "clear":
        let peer = PeerId(action[1] as! Int64)
        let thread = action[2] as? Int64
        let mask = MessageTags(rawValue: action[3] as! UInt32)
        let tag = (action[4] as? String).map { MemoryBuffer(data: bytes($0)) }
        if name == "invalidate" {
            tx.invalidateMessageHistoryTagsSummary(peerId: peer, threadId: thread, namespace: 0, tagMask: mask, customTag: tag)
        } else if name == "resolve" {
            let key = InvalidatedMessageHistoryTagsSummaryKey(peerId: peer, namespace: 0, tagMask: mask, threadId: thread, customTag: tag)
            tx.removeInvalidatedMessageHistoryTagsSummaryEntry(.init(key: key, version: n(5)))
        } else {
            tx.removeInvalidatedMessageHistoryTagsSummaryEntriesWithCustomTags(peerId: peer, threadId: thread, namespace: 0, tagMask: mask)
        }
    case "hole":
        let old = (action[1] as? [Int32]).map(globalIndex) ?? .absoluteUpperBound()
        let next = (action[2] as? [Int32]).map(globalIndex)
        tx.replaceGlobalMessageTagsHole(globalTags: GlobalMessageTags(rawValue: 1), index: old, with: next, messages: [])
    case "delete": tx.deleteMessages((action[1] as! [Int32]).map(globalId), forEachMedia: nil)
    case "offset":
        tx.offsetPendingMessagesTimestamps(lowerBound: globalId(n(1)), excludeIds: Set((action[2] as! [Int32]).map(globalId)), timestamp: n(3))
    case "add", "pending", "edit":
        let message = StoreMessage(id: globalId(n(1)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: nil, timestamp: n(2), flags: name == "pending" ? [.Unsent] : [],
            tags: MessageTags(rawValue: action[3] as! UInt32), globalTags: GlobalMessageTags(rawValue: action[4] as! UInt32),
            localTags: [], forwardInfo: nil, authorId: nil, text: "global", attributes: [], media: [])
        if name == "edit" {
            tx.updateMessage(globalId(n(1))) { _ in .update(message) }
        } else {
            _ = tx.addMessages([message], location: .Random)
        }
    default: fatalError("unknown global write")
    }
}

func globalProbe(_ op: [Any]) -> [Any] {
    let key = globalKey(op[1] as! [Any])
    let snapshots = Atomic<[Any]>(value: [])
    let subscription = box.combinedView(keys: [key]).start(next: { combined in
        let result = globalSnapshot(combined.views[key]!)
        _ = snapshots.modify { $0 + [result] }
    })
    defer { subscription.dispose() }
    barrier()
    for batch in op.dropFirst(2) {
        first(box.transaction { tx -> Void in
            for action in batch as! [[Any]] { globalWrite(tx, action) }
        })
        barrier()
    }
    return snapshots.swap([])
}
