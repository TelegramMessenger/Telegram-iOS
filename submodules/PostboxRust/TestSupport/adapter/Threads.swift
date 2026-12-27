import Foundation
import SwiftSignalKit
@testable import Postbox

private func threadRanges(_ holes: IndexSet) -> [[Int]] {
    holes.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
}

private func threadObservation(_ view: PostboxView) -> Any {
    switch view {
    case let v as CombinedReadStateView:
        return v.state?.count as Any
    case let v as MessageHistoryThreadHolesView:
        return [v.holes.map(threadRanges) as Any, v.newestId as Any]
    case let v as MessageHistoryThreadIndexView:
        let rows = v.items.map { item -> [Any] in
            [item.id, item.index.id.id, item.pinnedIndex as Any, item.topMessage?.text as Any, hex(item.info.data)]
        }
        return [v.isLoading, rows] as [Any]
    case let v as MessageHistorySavedMessagesIndexView:
        let rows = v.items.map { item -> [Any] in
            [item.id, item.index.id.id, item.pinnedIndex as Any, item.topMessage?.text as Any,
             item.unreadCount, item.markedUnread, (item.peer as? FixturePeer)?.title as Any]
        }
        return [v.isLoading, rows] as [Any]
    default: fatalError("unknown thread view")
    }
}

func threadsProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId(namespace: ._internalFromInt32Value(op[1] as! Int32), id: ._internalFromInt64Value(9500))
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func index(_ n: Int32) -> MessageIndex { MessageIndex(id: id(n), timestamp: 1000 + n) }
    func transact(_ actions: [[Any]]) -> [Any] {
        first(box.transaction { tx -> [Any] in
            var reads: [Any] = []
            for a in actions {
                let name = a[0] as! String
                let thread = (a.count > 1 ? a[1] as? Int64 : nil) ?? 0
                switch name {
                case "peers":
                    let sources = (a[2] as! [Int64]).map { FixturePeer(id: PeerId($0), title: "source-\($0)") }
                    tx.updatePeersInternal([FixturePeer(id: peer, title: "owner", isForum: a[1] as! Bool)] + sources) { _, new in new }
                case "put", "edit":
                    let n = a[2] as! Int32
                    let message = StoreMessage(id: id(n), customStableId: nil, globallyUniqueId: nil,
                        groupingKey: nil, threadId: thread, timestamp: index(n).timestamp, flags: [], tags: [],
                        globalTags: [], localTags: [], forwardInfo: nil, authorId: peer, text: a[3] as! String,
                        attributes: [], media: [])
                    if name == "put" {
                        _ = tx.addMessages([message], location: .Random)
                    } else {
                        tx.updateMessage(id(n)) { _ in .update(message) }
                    }
                case "delete":
                    tx.deleteMessages((a[1] as! [Int32]).map(id), forEachMedia: nil)
                case "topic":
                    let info = (a[2] as? Int32).map { count in
                        StoredMessageHistoryThreadInfo(data: CodableEntry(data: bytes(a[4] as! String)),
                            summary: .init(totalUnreadCount: count, isMarkedUnread: a[3] as! Bool,
                                           mutedUntil: nil, maxOutgoingReadId: 0))
                    }
                    tx.setMessageHistoryThreadInfo(peerId: peer, threadId: thread, info: info)
                case "pin":
                    tx.setPeerPinnedThreads(peerId: peer, threadIds: a[1] as! [Int64])
                case "boundary":
                    let state = (a[2] as? Int32).map { n in
                        StoredPeerThreadCombinedState(data: CodableEntry(data: Data()),
                            validIndexBoundary: .init(timestamp: 0, threadId: thread, messageId: n))
                    }
                    tx.setPeerThreadCombinedState(peerId: peer, state: state)
                case "index":
                    let rows = tx.getMessageHistoryThreadIndex(peerId: peer, limit: a[1] as! Int).map { item -> [Any] in
                        [item.threadId, item.index.id.id, item.info.summary.totalUnreadCount,
                         item.info.summary.isMarkedUnread, hex(item.info.data.data)]
                    }
                    reads.append(rows)
                    reads.append(tx.getPeerPinnedThreads(peerId: peer))
                    reads.append(tx.getPeerThreadCombinedState(peerId: peer)?.validIndexBoundary?.messageId as Any)
                case "range":
                    let lo = a[2] as! Int32
                    let hi = a[3] as! Int32
                    let limit = a[4] as! Int
                    let indices = tx.messageIndicesInThread(peerId: peer, threadId: thread, namespace: 0,
                        tag: nil, range: lo...hi, limit: limit, fromUpperBound: a[5] as! Bool)
                    reads.append(indices.map { $0.id.id })
                    reads.append(tx.getMessageHistoryThreadTopMessage(peerId: peer, threadId: thread, namespaces: [0])?.id.id as Any)
                    reads.append(tx.getThreadMessageCount(peerId: peer, threadId: thread, namespace: 0,
                        fromIdExclusive: lo, toIndex: index(hi)) as Any)
                case "open", "close":
                    let range = (a[2] as! Int32)...(a[3] as! Int32)
                    if name == "open" {
                        tx.addHole(peerId: peer, threadId: thread, namespace: 0, space: .everywhere, range: range)
                    } else {
                        tx.closeHistoryRange(peerId: peer, threadId: thread, namespace: 0, space: .everywhere, range: range)
                    }
                case "holes":
                    reads.append(threadRanges(tx.getThreadIndexHoles(peerId: peer, threadId: thread, namespace: 0)))
                    let hole = tx.getThreadIndexHole(peerId: peer, threadId: thread, namespace: 0, containing: a[2] as! Int32)[.everywhere]
                    reads.append(hole.map { [$0.lowerBound, $0.upperBound] } as Any)
                    reads.append(tx.holeLowerBoundForTopValidRange(peerId: peer, threadId: thread, namespace: 0, space: .everywhere))
                default: fatalError("unknown thread action")
                }
            }
            return reads
        })
    }
    let key: PostboxViewKey
    switch op[2] as! String {
    case "tx": return transact(op.dropFirst(3).map { $0 as! [Any] })
    case "forum": key = .messageHistoryThreadIndex(id: peer, summaryComponents: .init())
    case "saved": key = .savedMessagesIndex(peerId: peer)
    case "unread": key = .combinedReadState(peerId: peer, handleThreads: true)
    case "holes": key = .messageHistoryThreadHoles(peerId: peer, threadId: op[3] as! Int64, namespace: 0)
    default: fatalError("unknown thread operation")
    }
    let values = Atomic<[Any]>(value: [])
    let ready = DispatchSemaphore(value: 0)
    let subscription = box.combinedView(keys: [key]).start(next: { combined in
        let value = threadObservation(combined.views[key]!)
        _ = values.modify { $0 + [value] }
        ready.signal()
    })
    defer { subscription.dispose() }
    guard ready.wait(timeout: .now() + 15) == .success else { fatalError("thread subscription timeout") }
    var batches: [Any] = [values.swap([])]
    for actions in op.dropFirst(op[2] as! String == "holes" ? 4 : 3) {
        _ = transact(actions as! [[Any]])
        barrier()
        batches.append(values.swap([]))
    }
    return batches
}
