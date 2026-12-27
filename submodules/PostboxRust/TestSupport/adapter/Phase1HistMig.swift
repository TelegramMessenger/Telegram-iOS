import Foundation
@testable import Postbox
import SwiftSignalKit

func phase1HistMigProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "clear-thread-missing-message":
        let peerValue = (op[2] as! NSNumber).int64Value
        let threadId = (op[3] as! NSNumber).int64Value
        let peer = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(peerValue))
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            let history = db.messageHistoryTable
            let m1Id = MessageId(peerId: peer, namespace: 0, id: 10)
            let m2Id = MessageId(peerId: peer, namespace: 0, id: 11)
            let m1 = StoreMessage(
                id: m1Id,
                customStableId: nil,
                globallyUniqueId: nil,
                groupingKey: nil,
                threadId: threadId,
                timestamp: 100,
                flags: [],
                tags: [],
                globalTags: [],
                localTags: [],
                forwardInfo: nil,
                authorId: nil,
                text: "thread-target",
                attributes: [],
                media: []
            )
            let m2 = StoreMessage(
                id: m2Id,
                customStableId: nil,
                globallyUniqueId: nil,
                groupingKey: nil,
                threadId: threadId + 1,
                timestamp: 101,
                flags: [],
                tags: [],
                globalTags: [],
                localTags: [],
                forwardInfo: nil,
                authorId: nil,
                text: "other-thread",
                attributes: [],
                media: []
            )
            _ = tx.addMessages([m1, m2], location: .Random)
            let rogueKey = ValueBoxKey(length: 21)
            rogueKey.setInt64(0, value: peer.toInt64())
            rogueKey.setInt32(8, value: 0)
            rogueKey.setInt32(12, value: 102)
            rogueKey.setInt32(16, value: 12)
            rogueKey.setUInt8(20, value: 1)
            history.valueBox.set(history.table, key: rogueKey, value: MemoryBuffer())
            tx.clearHistory(peer, threadId: threadId, minTimestamp: 50, maxTimestamp: 150, namespaces: .all, forEachMedia: nil)
            let afterRangeM1 = tx.getMessage(m1Id) != nil
            let afterRangeM2 = tx.getMessage(m2Id) != nil
            _ = tx.addMessages([m1], location: .Random)
            tx.clearHistory(peer, threadId: threadId, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
            let afterClearM1 = tx.getMessage(m1Id) != nil
            let afterClearM2 = tx.getMessage(m2Id) != nil
            history.valueBox.remove(history.table, key: rogueKey, secure: false)
            return [afterRangeM1, afterRangeM2, afterClearM1, afterClearM2]
        })
    case "view-state-intermediate-associated":
        let peerValue = (op[2] as! NSNumber).int64Value
        let peer = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(peerValue))
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            let space = PeerIdAndNamespace(peerId: peer, namespace: 0)
            let targetId = MessageId(peerId: peer, namespace: 0, id: 1)
            let targetIndex = MessageIndex(id: targetId, timestamp: 10)
            let assocId = MessageId(peerId: peer, namespace: 0, id: 2)
            let assocIndex = MessageIndex(id: assocId, timestamp: 11)
            let state = HistoryViewLoadedState(
                anchor: .index(targetIndex),
                tag: nil,
                appendMessagesFromTheSameGroup: false,
                namespaces: .all,
                statistics: [],
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: [],
                halfLimit: 4,
                locations: .single(peerId: peer, threadId: nil),
                postbox: db,
                holes: .init(holesBySpace: [:])
            )
            func intermediate(_ id: MessageId, _ timestamp: Int32) -> MutableMessageHistoryEntry {
                let raw = IntermediateMessage(
                    stableId: UInt32(id.id),
                    stableVersion: 0,
                    id: id,
                    globallyUniqueId: nil,
                    groupingKey: nil,
                    groupInfo: nil,
                    threadId: nil,
                    timestamp: timestamp,
                    flags: [],
                    tags: [],
                    globalTags: [],
                    localTags: [],
                    customTags: [],
                    forwardInfo: nil,
                    authorId: nil,
                    text: "",
                    attributesData: ReadBuffer(data: Data()),
                    embeddedMediaData: ReadBuffer(data: Data()),
                    referencedMedia: []
                )
                return .IntermediateMessageEntry(raw, nil, nil)
            }
            let rendered = Message(
                stableId: 1,
                stableVersion: 0,
                id: targetId,
                globallyUniqueId: nil,
                groupingKey: nil,
                groupInfo: nil,
                threadId: nil,
                timestamp: 10,
                flags: [],
                tags: [],
                globalTags: [],
                localTags: [],
                customTags: [],
                forwardInfo: nil,
                author: nil,
                text: "",
                attributes: [],
                media: [],
                peers: SimpleDictionary(),
                associatedMessages: SimpleDictionary(),
                associatedMessageIds: [assocId],
                associatedMedia: [:],
                associatedThreadInfo: nil,
                associatedStories: [:]
            )
            let renderedEntry = MutableMessageHistoryEntry.MessageEntry(
                MessageHistoryMessageEntry(
                    message: rendered,
                    location: nil,
                    monthLocation: nil,
                    attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)
                ),
                reloadAssociatedMessages: false,
                reloadPeers: false
            )
            _ = state.add(entry: intermediate(targetId, 10))
            state.orderedEntriesBySpace[space]!.insertHigherThanAnchorAtArrayIndex(0, value: renderedEntry)
            let assocEntry = intermediate(assocId, 11)
            let addResult = state.add(entry: assocEntry)
            let addAssocResult = state.addAssociated(entry: assocEntry)
            let removeResult = state.remove(index: assocIndex)
            return [addResult, addAssocResult, removeResult]
        })
    default:
        fatalError("unknown phase1HistMigProbe: \(op)")
    }
}

func phase1HistMigGuard(_ name: String, _ box: Postbox, _ directory: String) {
    switch name {
    case "p1histmig_upgrade_18to19":
        let path = directory + "/p1histmig-18to19"
        let queue = Queue(name: "PostboxConformance.Phase1HistMigGuard")
        queue.sync {
            let store = SqliteValueBox(
                basePath: path + "/db",
                queue: queue,
                isTemporary: false,
                isReadOnly: false,
                useCaches: false,
                removeDatabaseOnError: false,
                encryptionParameters: encryption.withForceEncryptionIfNoSet(false),
                upgradeProgress: { _ in }
            )!
            defer { store.internalClose() }
            let metadata = MetadataTable(valueBox: store, table: MetadataTable.tableSpec(0), useCaches: false)
            let historyIndexTable = ValueBoxTable(id: 4, keyType: .binary, compactValuesOnCreation: true)
            store.begin()
            metadata.setUserVersion(18)
            store.set(historyIndexTable, key: key("00000001000000010000000000000001"), value: MemoryBuffer(data: Data([0])))
            store.set(historyIndexTable, key: key("00000001000000010000000000000002"), value: MemoryBuffer(data: Data([1])))
            store.commit()
            if case let .inplace(upgrade)? = registeredUpgrades()[18] {
                store.begin()
                upgrade(metadata, store, { _ in })
                store.commit()
            }
        }
    case "p1histmig_fetch_missing_message":
        first(box.transaction { tx in
            let db = tx.postboxImpl!
            let history = db.messageHistoryTable
            let peer = PeerId(42)
            let rogueKey = ValueBoxKey(length: 21)
            rogueKey.setInt64(0, value: peer.toInt64())
            rogueKey.setInt32(8, value: 0)
            rogueKey.setInt32(12, value: 10)
            rogueKey.setInt32(16, value: 5)
            rogueKey.setUInt8(20, value: 1)
            history.valueBox.set(history.table, key: rogueKey, value: MemoryBuffer())
            _ = history.fetch(
                peerId: peer,
                namespace: 0,
                tag: nil,
                customTag: nil,
                threadId: nil,
                from: .lowerBound(peerId: peer, namespace: 0),
                includeFrom: false,
                to: .upperBound(peerId: peer, namespace: 0),
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: [MessageId(peerId: peer, namespace: 0, id: 999)],
                limit: 1
            )
        })
    case "p1histmig_thread_index_missing_row":
        first(box.transaction { tx in
            let db = tx.postboxImpl!
            let peer = PeerId(42)
            let threadId: Int64 = 7
            db.messageHistoryThreadReverseIndexTable.set(peerId: peer, threadId: threadId, timestamp: 10, namespace: 0, id: 3, hasValue: true)
            _ = db.messageHistoryThreadIndexTable.replay(
                threadsTable: db.messageHistoryThreadsTable,
                namespaces: Set([0]),
                updatedIds: Set([MessageHistoryThreadsTable.ItemId(peerId: peer, threadId: threadId)])
            )
        })
    case "p1histmig_reverse_index_clear_cache":
        first(box.transaction { tx in
            let db = tx.postboxImpl!
            db.peerNameTokenIndexTable.add(
                namespace: ReverseIndexNamespace(nil),
                reference: PeerIdReverseIndexReference(value: PeerId(42).toInt64()),
                tokens: [ValueBoxKey("tok")]
            )
            db.peerNameTokenIndexTable.clearMemoryCache()
        })
    default:
        fatalError("unknown phase1HistMigGuard: \(name)")
    }
}
