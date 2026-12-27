import Foundation
import SwiftSignalKit
@testable import Postbox

private struct UnregisteredCollectionValue: ItemCollectionItem, UnorderedItemListTagMetaInfo, PendingMessageActionData {
    let index = ItemCollectionItemIndex(index: 1, id: 1)
    let indexKeys: [MemoryBuffer] = []

    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(1, forKey: "v") }
    func isEqual(to other: UnorderedItemListTagMetaInfo) -> Bool { other is UnregisteredCollectionValue }
    func isEqual(to other: PendingMessageActionData) -> Bool { other is UnregisteredCollectionValue }
}

func collectionGuard(_ name: String, _ box: Postbox, _ directory: String) {
    first(box.transaction { tx in
        let store = tx.postboxImpl!
        let value = UnregisteredCollectionValue()
        let peer = PeerId(42)
        switch name {
        case "collection_ordered_missing":
            let entry = OrderedItemListEntry(id: MemoryBuffer(data: Data([1])), contents: CodableEntry(data: Data([2])))
            var operations: [Int32: [OrderedItemListOperation]] = [:]
            store.orderedItemListTable.replaceItems(collectionId: 1, items: [entry], operations: &operations)
            store.orderedItemListIndexTable.remove(collectionId: 1, id: entry.id)
            _ = store.orderedItemListTable.getItems(collectionId: 1)
        case "collection_unordered_read", "collection_unordered_scan":
            let table = store.unorderedItemListTable
            let tag = UnorderedItemListEntryTag(value: ValueBoxKey("tag"))
            let entry = UnorderedItemListEntry(id: ValueBoxKey("item"), info: .init(hashValue: 1), contents: value)
            _ = table.applyDifference(tag: tag, previousInfo: nil, updatedInfo: value, setItems: [entry], removeItemIds: [])
            if name == "collection_unordered_scan" {
                table.scan(tag: tag) { _ in }
            } else {
                _ = table.difference(tag: tag, updatedEntryInfos: [:])
            }
        case "collection_lower", "collection_higher", "collection_namespace", "collection_items", "collection_replace", "collection_search":
            let table = store.itemCollectionItemTable
            let id = ItemCollectionId(namespace: 1, id: 1)
            if name == "collection_search" {
                let token = ValueBoxKey("token")
                let reverse = store.itemCollectionReverseIndexTable
                reverse.add(namespace: ReverseIndexNamespace(id.namespace),
                    reference: ItemCollectionItemReverseIndexReference(collectionId: id, itemIndex: value.index), tokens: [token])
                reverse.beforeCommit()
                _ = table.searchIndexedItems(namespace: id.namespace, query: .exact(token))
                return
            }
            table.replaceItems(collectionId: id, items: [value])
            switch name {
            case "collection_lower": _ = table.lowerItems(collectionId: id, itemIndex: .upperBound, count: 1)
            case "collection_higher": _ = table.higherItems(collectionId: id, itemIndex: .lowerBound, count: 1)
            case "collection_namespace": _ = table.getItems(namespace: id.namespace)
            case "collection_items": _ = table.collectionItems(collectionId: id)
            default: table.replaceItems(collectionId: id, items: [])
            }
        case "collection_pending_read", "collection_pending_missing":
            let table = store.pendingMessageActionsTable
            let type = PendingMessageActionType(rawValue: 1)
            let id = MessageId(peerId: peer, namespace: 0, id: 1)
            if name == "collection_pending_missing" {
                let key = ValueBoxKey(length: 21)
                key.setUInt8(0, value: 1)
                key.setUInt32(1, value: type.rawValue)
                key.setInt64(5, value: peer.toInt64())
                key.setInt32(13, value: id.namespace)
                key.setInt32(17, value: id.id)
                table.valueBox.set(table.table, key: key, value: MemoryBuffer())
                _ = table.getActions(type: type)
            } else {
                var operations: [PendingMessageActionsOperation] = []
                var summaries: [PendingMessageActionsSummaryKey: Int32] = [:]
                table.setAction(id: id, type: type, action: value, operations: &operations, updatedSummaries: &summaries)
                _ = table.getAction(id: id, type: type)
            }
        default:
            let log = store.peerOperationLogTable
            let tag = PeerOperationLogTag(value: 7)
            var operations: [PeerMergedOperationLogOperation] = []
            if name == "collection_missing_tail" {
                let view = MutablePeerMergedOperationLogView(postbox: store, tag: tag, filterByPeerId: nil, limit: 2)
                view.entries = [PeerMergedOperationLogEntry(peerId: peer, tag: tag, tagLocalIndex: 1, mergedIndex: 1, contents: value)]
                let next = PeerMergedOperationLogEntry(peerId: peer, tag: tag, tagLocalIndex: 2, mergedIndex: 2, contents: value)
                _ = view.replay(postbox: store, operations: [.append(next)])
                return
            }
            if name == "collection_log_missing" || name == "collection_peer_missing" {
                _ = store.peerMergedOperationLogIndexTable.add(peerId: peer, tag: tag, tagLocalIndex: 1)
            } else {
                log.addEntry(peerId: peer, tag: tag, tagLocalIndex: .manual(1), tagMergedIndex: .automatic,
                    contents: value, operations: &operations)
            }
            switch name {
            case "collection_log_read", "collection_log_missing":
                _ = log.getMergedEntries(tag: tag, fromIndex: 0, limit: 1)
            case "collection_peer_read", "collection_peer_missing":
                _ = log.getMergedEntries(tag: tag, peerId: peer, fromIndex: 0, limit: 1)
            case "collection_log_enumerate":
                log.enumerateEntries(peerId: peer, tag: tag) { _ in true }
            case "collection_log_update":
                log.updateEntry(peerId: peer, tag: tag, tagLocalIndex: 1, f: { _ in
                    PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
                }, operations: &operations)
            default: preconditionFailure(name)
            }
        }
    })
}
