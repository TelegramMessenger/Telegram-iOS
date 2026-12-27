import Foundation
@testable import Postbox

func historyChecks(_ op: [Any], _ box: Postbox) -> [Any] {
    first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        let peer = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(9617))
        if op[1] as! String == "metadata" {
            let metadata = db.messageHistoryMetadataTable
            let keys = [21, 25].map { length -> ValueBoxKey in
                let key = ValueBoxKey(length: length)
                key.setInt64(0, value: peer.toInt64())
                key.setInt8(8, value: 16)
                key.setInt64(9, value: 8)
                key.setInt32(17, value: 3)
                if length == 25 {
                    key.setUInt32(21, value: 4)
                }
                metadata.valueBox.set(metadata.table, key: key, value: MemoryBuffer())
                return key
            }
            func present() -> [Bool] {
                keys.map { metadata.valueBox.exists(metadata.table, key: $0) }
            }
            let before = present()
            metadata.removePeerCustomTagInitializedList()
            return [before, present()]
        }
        let history = MessageHistoryTable(
            valueBox: db.valueBox,
            table: db.messageHistoryTable.table,
            useCaches: false,
            seedConfiguration: db.seedConfiguration,
            messageHistoryIndexTable: db.messageHistoryIndexTable,
            messageHistoryHoleIndexTable: db.messageHistoryHoleIndexTable,
            messageMediaTable: db.mediaTable,
            historyMetadataTable: db.messageHistoryMetadataTable,
            globallyUniqueMessageIdsTable: db.globallyUniqueMessageIdsTable,
            unsentTable: db.messageHistoryUnsentTable,
            failedTable: db.messageHistoryFailedTable,
            tagsTable: db.messageHistoryTagsTable,
            threadsTable: db.messageHistoryThreadsTable,
            threadTagsTable: db.messageHistoryThreadTagsTable,
            customTagTable: db.messageCustomTagTable,
            customTagWithTagTable: db.messageCustomTagWithTagTable,
            globalTagsTable: db.globalMessageHistoryTagsTable,
            localTagsTable: db.localMessageHistoryTagsTable,
            timeBasedAttributesTable: db.timestampBasedMessageAttributesTable,
            readStateTable: db.readStateTable,
            synchronizeReadStateTable: db.synchronizeReadStateTable,
            textIndexTable: db.textIndexTable,
            summaryTable: db.messageHistoryTagsSummaryTable,
            pendingActionsTable: db.pendingMessageActionsTable)
        let id = MessageId(peerId: peer, namespace: 0, id: 41)
        let before = history.wasDeletedRecently(id)
        var operationsByPeerId: [PeerId: [MessageHistoryOperation]] = [:]
        var updatedMedia: [MediaId: Media?] = [:]
        var unsentMessageOperations: [IntermediateMessageHistoryUnsentOperation] = []
        var updatedPeerReadStateOperations: [PeerId: PeerReadStateSynchronizationOperation?] = [:]
        var globalTagsOperations: [GlobalMessageHistoryTagsOperation] = []
        var pendingActionsOperations: [PendingMessageActionsOperation] = []
        var updatedMessageActionsSummaries: [PendingMessageActionsSummaryKey: Int32] = [:]
        var updatedMessageTagSummaries: [MessageHistoryTagsSummaryKey: MessageHistoryTagNamespaceSummary] = [:]
        var invalidateMessageTagSummaries: [InvalidatedMessageHistoryTagsSummaryEntryOperation] = []
        var localTagsOperations: [IntermediateMessageHistoryLocalTagsOperation] = []
        var timestampBasedMessageAttributesOperations: [TimestampBasedMessageAttributesOperation] = []
        history.removeMessages([id],
            operationsByPeerId: &operationsByPeerId,
            updatedMedia: &updatedMedia,
            unsentMessageOperations: &unsentMessageOperations,
            updatedPeerReadStateOperations: &updatedPeerReadStateOperations,
            globalTagsOperations: &globalTagsOperations,
            pendingActionsOperations: &pendingActionsOperations,
            updatedMessageActionsSummaries: &updatedMessageActionsSummaries,
            updatedMessageTagSummaries: &updatedMessageTagSummaries,
            invalidateMessageTagSummaries: &invalidateMessageTagSummaries,
            localTagsOperations: &localTagsOperations,
            timestampBasedMessageAttributesOperations: &timestampBasedMessageAttributesOperations,
            forEachMedia: nil)
        return [before, history.wasDeletedRecently(id), operationsByPeerId[peer]?.count ?? 0]
    })
}
