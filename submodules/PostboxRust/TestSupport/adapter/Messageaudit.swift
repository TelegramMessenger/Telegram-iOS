import Foundation
import SwiftSignalKit
@testable import Postbox

private let auditStore: PostboxImpl = {
    let queue = Queue(name: "messageaudit.fixture")
    let path = directory + "/messageaudit"
    var store: PostboxImpl!
    queue.sync {
        let db = SqliteValueBox(basePath: path, queue: queue, isTemporary: true, isReadOnly: false, useCaches: true,
            removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        store = PostboxImpl(queue: queue, basePath: path, seedConfiguration: seed, valueBox: db,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil,
            useCaches: true, isInTransaction: Atomic(value: false))
    }
    return store
}()

private func auditMessage(_ id: StoreMessageId, _ timestamp: Int32, group: Int64? = nil, thread: Int64? = nil) -> StoreMessage {
    StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: group, threadId: thread,
        timestamp: timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
        authorId: nil, text: "audit", attributes: [], media: [])
}

private func auditRecent(_ id: MessageId) -> [Any] {
    var clock = 10.0
    let edited = RecentlyEditedMessages(now: { clock })
    let deleted = RecentlyDeletedMessages(lifetime: 5, now: { clock })
    let record = RecentRecord<Int32, Int>(lifetime: 5, capacity: 2, now: { clock })
    edited.add(auditMessage(.Id(id), 100))
    edited.add(auditMessage(.Partial(id.peerId, id.namespace), 200))
    deleted.add(globalIds: [id.id])
    deleted.add(globalIds: [])
    record.add(id.id, 1)
    record.remove(id.id)
    var result: [Any] = [edited.edit(of: id, since: 9)?.timestamp as Any, deleted.contains(id, matchesGlobalId: true), record.value(of: id.id, since: 9) as Any]
    clock = 11
    record.add(id.id, 2)
    record.add(id.id + 1, 3)
    clock = 15
    deleted.add(ids: [MessageId(peerId: id.peerId, namespace: id.namespace, id: 99)])
    result.append(deleted.contains(id, matchesGlobalId: true))
    result.append(record.value(of: id.id, since: 9) as Any)
    return result
}

private func auditRead(_ tx: Transaction, _ peer: PeerId) -> [Any] {
    func mid(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func position(_ n: Int32) -> MessageIndex { MessageIndex(id: mid(n), timestamp: n * 10) }
    tx.resetIncomingReadStates([peer:[0:.idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 10, count: 0, markedUnread: false)]])
    tx.applyIncomingReadMaxId(mid(2))
    tx.applyOutgoingReadMaxId(mid(4))
    var result: [Any] = []
    if case let .idBased(i, o, _, _, _)? = tx.getPeerReadStates(peer)?.first?.1 { result.append([i,o]) }
    _ = tx.applyInteractiveReadMaxIndex(position(3))
    tx.resetIncomingReadStates([peer:[0:.indexBased(maxIncomingReadIndex: position(0), maxOutgoingReadIndex: position(0), count: 0, markedUnread: false)]])
    let outgoing = tx.applyOutgoingReadMaxIndex(position(6))
    let incoming = tx.applyInteractiveReadMaxIndex(position(5))
    if case let .indexBased(i, o, _, _)? = tx.getPeerReadStates(peer)?.first?.1 { result.append([i.id.id,o.id.id]) }
    result.append(outgoing.map { $0.id })
    result.append(incoming.map { $0.id })
    return result
}

private func auditHistory(_ tx: Transaction, _ peer: PeerId, _ kind: String) -> [Any] {
    let db = auditStore
    let history = db.messageHistoryTable
    let table = db.messageHistoryIndexTable
    func mid(_ n: Int32, _ ns: Int32 = 0) -> MessageId { MessageId(peerId: peer, namespace: ns, id: n) }
    func index(_ n: Int32) -> MessageIndex { MessageIndex(id: mid(n), timestamp: n * 10) }
    switch kind {
    case "recent": return auditRecent(mid(1))
    case "read": return auditRead(tx,peer)
    case "next": return [db.messageHistoryMetadataTable.getNextMessageIdAndIncrement(peer, namespace: 1).id]
    case "allocate":
        let metadata = db.messageHistoryMetadataTable
        return [0,1,0].map { metadata.getNextMessageIdAndIncrement(peer, namespace: Int32($0)).id }
    case "index":
        func item(_ n: Int32, _ time: Int32) -> InternalStoreMessage {
            InternalStoreMessage(id: mid(n), customStableId: nil, timestamp: time, globallyUniqueId: nil,
                groupingKey: nil, threadId: nil, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [])
        }
        var ops: [MessageHistoryIndexOperation] = []
        table.addMessages([], operations: &ops)
        var result: [Any] = [ops.count]
        table.addMessages([item(-2,10),item(1,20),item(2,30)], operations: &ops)
        result.append(table.closestIndex(peerId: peer, namespace: 0, above: Int32.max) == nil)
        result.append(table.closestIndex(peerId: peer, namespace: 0, above: 2) == nil)
        ops.removeAll()
        table.updateMessage(mid(1), message: item(2,40), operations: &ops)
        result.append(ops.map { op -> [Int32] in
            switch op {
            case let .Remove(i): return [i.id.id,i.timestamp]
            case let .Update(i,m): return [i.id.id,i.timestamp,m.id.id,m.timestamp]
            default: return []
            }
        })
        table.removeMessage(mid(-2), operations: &ops)
        _ = tx.addMessages([auditMessage(.Id(mid(2)),40)], location: .Random)
        result.append(tx.getMessage(mid(2)) == nil)
        result.append(contentsOf: auditRead(tx,peer))
        table.removeMessage(mid(2), operations: &ops)
        return result
    case "signed":
        for n: Int32 in [2,-1,3] {
            _ = tx.addMessages([auditMessage(.Id(mid(n)), n == 3 ? 30 : 20)], location: .Random)
        }
        func scan(_ start: Int32, _ end: Int32) -> [Int32] {
            history.fetch(peerId: peer, namespace: 0, tag: nil, customTag: nil, threadId: nil,
                from: index(start), includeFrom: true, to: index(end), ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: [mid(99)], limit: 10).map { $0.id.id }
        }
        return [scan(2,3),scan(3,2),tx.getMessage(mid(-1))?.timestamp as Any]
    case "counter":
        let key = MessageCounterKey(peerId: peer, threadId: nil, kind: .pollVote)
        tx.resetMessageCounter(key, holeUpperBound: 1, count: 0, confirmed: true, answerMessageIds: [])
        for time: Int32 in [100,200] {
            _ = tx.addMessages([auditMessage(.Id(mid(5,1)), time)], location: .Random)
        }
        return [tx.getMessage(mid(5,1))?.timestamp as Any, tx.getMessageCounterMembers(key, from: -1, limit: 0)]
    case "rows":
        for n: Int32 in [2,1] {
            _ = tx.addMessages([auditMessage(.Id(mid(n)), n * 10, group: 4, thread: 7)], location: .Random)
        }
        _ = tx.addMessages([auditMessage(.Id(mid(3,1)), 60, thread: 7)], location: .Random)
        let rendered = RenderedMessageHistoryEntry(message: tx.getMessage(mid(2))!)
        let original = history.getMessage(index(2))!
        let shifted = original.withUpdatedTimestamp(99)
        let empty = history.unembedMedia(index(2), id: MediaId(namespace: 1,id: 9)) == nil
        let tag = GlobalMessageTags(rawValue: 1)
        db.globalMessageHistoryTagsTable.addHole(tag,index: index(6))
        tx.removeAllMessagesWithGlobalTag(tag: tag)
        let upper = MessageIndex.upperBound(peerId: PeerId(peer.toInt64() + 1))
        let a = history.enumerateMedia(lowerBound: nil, upperBound: upper, limit: 0)
        let b = history.enumerateMediaMessages(lowerBound: nil, upperBound: upper, limit: 0)
        let namespaces: Set<Int32> = [0,1]
        let threads = db.messageHistoryThreadsTable
        let top = threads.getTop(peerId: peer, threadId: 7, namespaces: namespaces)
        threads.add(threadId: 8, index: index(4))
        let secondary = MessageIndex(id: mid(5,1), timestamp: 5)
        threads.add(threadId: 8, index: secondary)
        let other = threads.getTop(peerId: peer, threadId: 8, namespaces: namespaces)
        threads.remove(threadId: 8, index: secondary)
        threads.remove(threadId: 8, index: index(4))
        let near = [25,70].map { history.findClosestMessageIndex(peerId: peer, timestamp: $0)?.id.id as Any }
        return [rendered.index.timestamp, original.timestamp, shifted.timestamp, shifted.id.id, shifted.threadId as Any,
            original.groupInfo == history.getMessage(index(1))?.groupInfo, empty, db.globalMessageHistoryTagsTable.getAll().count,
            a.2?.id.id as Any, b.nextLowerBound?.id.id as Any, top?.id.id as Any, other?.id.id as Any, near]
    default: fatalError("unknown audit")
    }
}

func messageauditProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId(op[2] as! Int64)
    if op[1] as! String == "saved" {
        let key = PostboxViewKey.savedMessagesIndex(peerId: peer)
        let snapshots = Atomic<[Int]>(value: [])
        let handle = box.combinedView(keys: [key]).start(next: { value in
            let view = value.views[key] as! MessageHistorySavedMessagesIndexView
            _ = snapshots.modify { $0 + [view.items.count] }
        })
        defer { handle.dispose() }
        barrier()
        let id = MessageId(peerId: peer, namespace: 0, id: 8)
        let timestamp = first(box.transaction { tx -> Int32? in
            _ = tx.addMessages([auditMessage(.Id(id), 38)], location: .Random)
            return tx.getMessage(id)?.timestamp
        })
        barrier()
        let emptyReplay = first(auditStore.transaction { _ in emptySavedReplay(auditStore) })
        return [snapshots.with { $0 }, timestamp as Any, emptyReplay]
    }
    return first(auditStore.transaction { auditHistory($0, peer, op[1] as! String) })
}
