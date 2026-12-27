import Foundation
import SwiftSignalKit
@testable import Postbox

private struct QueueGapValue: PendingMessageActionData {
    static let register: Void = declareEncodable(QueueGapValue.self, f: QueueGapValue.init(decoder:))
    let value: String
    init(_ value: String) { self.value = value }
    init(decoder: PostboxDecoder) { value = decoder.decodeStringForKey("v", orElse: "") }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeString(value, forKey: "v") }
    func isEqual(to other: PendingMessageActionData) -> Bool { (other as? QueueGapValue)?.value == value }
}

private let queueGapStore: PostboxImpl = {
    let queue = Queue(name: "queuegaps.fixture")
    let path = directory + "/queuegaps"
    var result: PostboxImpl!
    queue.sync {
        let db = SqliteValueBox(basePath: path, queue: queue, isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        result = PostboxImpl(queue: queue, basePath: path, seedConfiguration: seed, valueBox: db,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil,
            useCaches: false, isInTransaction: Atomic(value: false))
    }
    return result
}()

private func queueGapTimestamps(_ actions: [[Any]]) -> [Any] {
    let db = queueGapStore.valueBox
    let idx = TimestampBasedMessageAttributesIndexTable(valueBox: db, table: TimestampBasedMessageAttributesIndexTable.tableSpec(980), useCaches: false)
    let table = TimestampBasedMessageAttributesTable(valueBox: db, table: TimestampBasedMessageAttributesTable.tableSpec(981), useCaches: false, indexTable: idx)
    var output: [Any] = []
    for a in actions {
        let tag = a[0] as! UInt16
        let id = MessageId(peerId: PeerId(a[1] as! Int64), namespace: 0, id: a[2] as! Int32)
        var operations: [TimestampBasedMessageAttributesOperation] = []
        if let timestamp = a[3] as? Int32 {
            table.set(tag: tag, id: id, timestamp: timestamp, operations: &operations)
        } else {
            table.remove(tag: tag, id: id, operations: &operations)
        }
        let changes = operations.map { op -> [Any] in
            switch op {
            case let .add(e): return ["add",e.timestamp]
            case let .remove(e): return ["remove",e.timestamp]
            }
        }
        let head = table.head(tag: tag).map { [$0.messageId.peerId.toInt64(),Int64($0.messageId.id),Int64($0.timestamp)] }
        output.append([changes,idx.get(tag: tag, id: id) as Any,head as Any])
    }
    return output
}

private func queueGapMerged(_ entry: PeerMergedOperationLogEntry) -> [Any] {
    [entry.peerId.toInt64(),entry.tag.rawValue,entry.tagLocalIndex,entry.mergedIndex,(entry.contents as! QueueGapValue).value]
}

private func queueGapLogs(_ tx: Transaction, _ actions: [[Any]]) -> [Any] {
    var output: [Any] = []
    for a in actions {
        let peer = PeerId(a[1] as! Int64)
        let tag = PeerOperationLogTag(value: a[2] as! Int)
        switch a[0] as! String {
        case "add":
            tx.operationLogAddEntry(peerId: peer, tag: tag, tagLocalIndex: .automatic,
                tagMergedIndex: a[3] as! Bool ? .automatic : .none, contents: QueueGapValue(a[4] as! String))
        case "project":
            var entries: [[Any]] = []
            tx.operationLogEnumerateEntries(peerId: peer, tag: tag) { original in
                let updated = original.withUpdatedContents(QueueGapValue(a[3] as! String))
                entries.append([original.tagLocalIndex, (original.contents as! QueueGapValue).value,
                    (updated.contents as! QueueGapValue).value,original.mergedEntry.map(queueGapMerged) as Any,
                    updated.mergedEntry.map(queueGapMerged) as Any])
                return true
            }
            output.append(entries)
        case "page":
            let values = queueGapStore.peerOperationLogTable.getMergedEntries(tag: tag, peerId: peer,
                fromIndex: a[3] as! Int32, limit: a[4] as! Int)
            output.append(values.map(queueGapMerged))
        default: fatalError("unknown operation log action")
        }
    }
    return output
}

private func queueGapActions(_ tx: Transaction, _ actions: [[Any]]) -> [Any] {
    let store = queueGapStore
    let failed = store.messageHistoryFailedTable
    let type = PendingMessageActionType(rawValue: 11)
    var retained: (MutablePendingMessageActionsView, MutablePendingMessageActionsSummaryView)?
    func views(_ peer: PeerId) -> (MutablePendingMessageActionsView, MutablePendingMessageActionsSummaryView) {
        (MutablePendingMessageActionsView(postbox: store, type: type),
         MutablePendingMessageActionsSummaryView(postbox: store, type: type, peerId: peer, namespace: 0))
    }
    var output: [Any] = []
    for a in actions {
        let peer = PeerId(a[1] as! Int64)
        let id = MessageId(peerId: peer, namespace: 0, id: a[2] as! Int32)
        switch a[0] as! String {
        case "seed":
            let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                threadId: nil, timestamp: 100 + id.id, flags: [], tags: [], globalTags: [], localTags: [],
                forwardInfo: nil, authorId: nil, text: "queue", attributes: [], media: [])
            _ = tx.addMessages([message], location: .Random)
        case "retain": retained = views(peer)
        case "pending":
            tx.setPendingMessageAction(type: type, id: id, action: (a[3] as? String).map(QueueGapValue.init))
        case "snapshot", "refresh":
            let (list,count) = (a[0] as! String) == "refresh" ? retained! : views(peer)
            let updates = [list.refreshDueToExternalTransaction(postbox: store),count.refreshDueToExternalTransaction(postbox: store)]
            let values = list.entries.map { [$0.id.peerId.toInt64(),$0.id.id,($0.action as! QueueGapValue).value] as [Any] }
            output.append([updates,count.count,values] as [Any])
        case "fail": failed.add(id)
        case "clear": failed.remove(id)
        case "failed": output.append(failed.contains(peerId: peer))
        default: fatalError("unknown queue action")
        }
    }
    return output
}

func queuegapsProbe(_ op: [Any]) -> [Any] {
    _ = QueueGapValue.register
    let actions = Array(op.dropFirst(2)) as! [[Any]]
    return first(queueGapStore.transaction { tx -> [Any] in
        switch op[1] as! String {
        case "log": return queueGapLogs(tx,actions)
        case "timed": return queueGapTimestamps(actions)
        case "actions": return queueGapActions(tx,actions)
        default: fatalError("unknown queue probe")
        }
    })
}
