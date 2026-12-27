import Foundation
import SwiftSignalKit
@testable import Postbox

func historyGuard(_ name: String, _ box: Postbox) {
    first(box.transaction { tx in
        let db = tx.postboxImpl!
        let history = db.messageHistoryTable
        let peer = PeerId(42)
        let index = MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: 3), timestamp: 17)
        let global = GlobalMessageTags(rawValue: 1)
        let regular = MessageTags(rawValue: 1)
        let custom = MemoryBuffer(data: Data([7]))
        var summaries: [MessageHistoryTagsSummaryKey: MessageHistoryTagNamespaceSummary] = [:]
        var invalidations: [InvalidatedMessageHistoryTagsSummaryEntryOperation] = []
        func fetch(_ tag: MessageTags?, _ extra: MemoryBuffer?, _ thread: Int64?) {
            _ = history.fetch(peerId: peer, namespace: 0, tag: tag, customTag: extra, threadId: thread,
                from: .lowerBound(peerId: peer, namespace: 0), includeFrom: false, to: .upperBound(peerId: peer, namespace: 0),
                ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], limit: 4)
        }
        switch name {
        case "history_scan_tag":
            db.messageHistoryTagsTable.add(tags: regular, index: index, isNewlyAdded: true, updatedSummaries: &summaries, invalidateSummaries: &invalidations)
            tx.scanMessages(peerId: peer, namespace: 0, tag: regular) { _ in true }
        case "history_scan_thread":
            db.messageHistoryThreadTagsTable.add(tags: regular, threadId: 9, index: index, isNewlyAdded: true, updatedSummaries: &summaries, invalidateSummaries: &invalidations)
            tx.scanMessages(peerId: peer, threadId: 9, namespace: 0, tag: regular) { _ in true }
        case "history_invalid_search", "history_search_missing_namespace", "history_search_missing_id", "history_search_peer_overflow", "history_search_namespace_overflow", "history_search_id_overflow":
            let items = [
                "history_invalid_search": "broken",
                "history_search_missing_namespace": "p42b3",
                "history_search_missing_id": "p42a0",
                "history_search_peer_overflow": "p18446744073709551616a0b3",
                "history_search_namespace_overflow": "p42a4294967296b3",
                "history_search_id_overflow": "p42a0b4294967296"
            ]
            db.valueBox.fullTextSet(MessageHistoryTextIndexTable.tableSpec(41), collectionId: "42", itemId: items[name]!, contents: "rain", tags: "")
            _ = tx.searchMessages(peerId: nil, query: "rain", tags: nil)
        case "history_orphan_search":
            db.textIndexTable.add(messageId: index.id, text: "rain", tags: [])
            _ = tx.searchMessages(peerId: nil, query: "rain", tags: nil)
        case "history_local_insert", "history_local_update", "history_stored_counter":
            let local = LocalMessageTags(rawValue: 1)
            let view = MutableLocalMessageTagsView(postbox: db, tag: local)
            if name != "history_local_insert" {
                let message = StoreMessage(id: index.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                    threadId: nil, timestamp: index.timestamp, flags: [], tags: [], globalTags: [], localTags: local,
                    forwardInfo: nil, authorId: nil, text: "stored", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
                if name == "history_stored_counter" {
                    tx.setUnstoredMessageCounterMembership(MessageCounterKey(peerId: peer, threadId: nil, kind: .mention), id: index.id.id, isMember: true)
                    return
                }
                precondition(view.replay(postbox: db, transaction: guardReplay([:], local: [.Insert(local, index.id)])))
                tx.deleteMessages([index.id], forEachMedia: nil)
                _ = view.replay(postbox: db, transaction: guardReplay([:], local: [.Update(local, index.id)]))
            } else {
                _ = view.replay(postbox: db, transaction: guardReplay([:], local: [.Insert(local, index.id)]))
            }
        case "history_invalid_kind":
            let key = ValueBoxKey(length: 20)
            key.setInt64(0, value: peer.toInt64())
            key.setInt32(8, value: 0)
            key.setInt32(12, value: index.timestamp)
            key.setInt32(16, value: index.id.id)
            history.valueBox.set(history.table, key: key, value: MemoryBuffer(data: Data([1])))
            _ = history.getMessage(index)
        case "history_debug_list":
            _ = history.debugList(tag: nil, peerId: peer, namespace: 0, peerTable: db.peerTable)
        case "history_global_window", "history_global_earlier", "history_global_later":
            db.globalMessageHistoryTagsTable.ensureInitialized(global)
            db.globalMessageHistoryTagsTable.remove(global, index: .absoluteUpperBound())
            precondition(db.globalMessageHistoryTagsTable.addMessage(global, index: index))
            if name == "history_global_window" {
                _ = history.entriesAround(globalTagMask: global, index: index, count: 4)
            } else if name == "history_global_earlier" {
                _ = history.earlierEntries(globalTagMask: global, index: nil, count: 4)
            } else {
                _ = history.laterEntries(globalTagMask: global, index: nil, count: 4)
            }
        case "history_thread":
            db.messageHistoryThreadsTable.add(threadId: 9, index: index)
            fetch(nil, nil, 9)
        case "history_tag":
            db.messageHistoryTagsTable.add(tags: regular, index: index, isNewlyAdded: true, updatedSummaries: &summaries, invalidateSummaries: &invalidations)
            fetch(regular, nil, nil)
        case "history_thread_tag":
            db.messageHistoryThreadTagsTable.add(tags: regular, threadId: 9, index: index, isNewlyAdded: true, updatedSummaries: &summaries, invalidateSummaries: &invalidations)
            fetch(regular, nil, 9)
        case "history_custom":
            db.messageCustomTagTable.add(threadId: nil, tag: custom, index: index)
            fetch(nil, custom, nil)
        case "history_custom_tag":
            db.messageCustomTagWithTagTable.add(threadId: nil, tag: custom, regularTag: regular.rawValue, index: index, isNewlyAdded: true, updatedSummaries: &summaries, invalidateSummaries: &invalidations)
            fetch(regular, custom, nil)
        default: preconditionFailure(name)
        }
    })
}
