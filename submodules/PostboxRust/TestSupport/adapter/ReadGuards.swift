import Foundation
import SwiftSignalKit
@testable import Postbox

func readGuard(_ name: String, _ box: Postbox) {
    first(box.transaction { tx in
        let db = tx.postboxImpl!
        let states = db.readStateTable
        let peer = PeerId(42)
        let id = MessageId(peerId: peer, namespace: 0, id: 3)
        let index = MessageIndex(id: id, timestamp: 17)
        let byId = PeerReadState.idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 3, count: 1, markedUnread: false)
        let byIndex = PeerReadState.indexBased(maxIncomingReadIndex: index, maxOutgoingReadIndex: index, count: 0, markedUnread: false)
        switch name {
        case "readstate_incoming_id":
            _ = states.resetStates(peer, namespaces: [0: byIndex])
            _ = states.applyIncomingMaxReadId(id, incomingStatsInRange: { _, _, _ in (0, false) }, topMessageId: nil)
        case "readstate_incoming_index":
            _ = states.resetStates(peer, namespaces: [0: byId])
            _ = states.applyIncomingMaxReadIndex(index, topMessageIndex: nil) { _, _ in (0, false, []) }
        case "readstate_outgoing_id":
            _ = states.resetStates(peer, namespaces: [0: byIndex])
            _ = states.applyOutgoingMaxReadId(id)
        case "readstate_outgoing_index":
            _ = states.resetStates(peer, namespaces: [0: byId])
            _ = states.applyOutgoingMaxReadIndex(index) { _, _ in [] }
        case "readstate_evicted_delta":
            _ = states.resetStates(peer, namespaces: [0: byId])
            states.ageMemoryCache()
            states.ageMemoryCache()
            _ = states.transactionUnreadCountDeltas()
        case "readstate_pending_summary":
            let key = MessageHistoryTagsSummaryKey(tag: MessageTags(rawValue: 1), peerId: peer, threadId: nil, namespace: 0, customTag: nil)
            var updates: [MessageHistoryTagsSummaryKey: MessageHistoryTagNamespaceSummary] = [:]
            db.messageHistoryTagsSummaryTable.replace(key: key, count: 1, maxId: id.id, updatedSummaries: &updates)
            db.messageHistoryTagsSummaryTable.clearMemoryCache()
        case "readstate_inverted_range":
            var operations: [MessageHistoryIndexOperation] = []
            db.messageHistoryIndexTable.removeMessagesInRange(peerId: peer, namespace: 0, minId: 3, maxId: 2, operations: &operations)
        case "readstate_global_kind":
            let table = db.globalMessageHistoryTagsTable
            let tag = GlobalMessageTags(rawValue: 1)
            let key = ValueBoxKey(length: 24)
            key.setUInt32(0, value: tag.rawValue)
            key.setInt32(4, value: index.timestamp)
            key.setInt32(8, value: id.namespace)
            key.setInt32(12, value: id.id)
            key.setInt64(16, value: peer.toInt64())
            table.valueBox.set(table.table, key: key, value: MemoryBuffer(data: Data([2])))
            _ = table.get(tag, index: index)
        default: preconditionFailure(name)
        }
    })
}
