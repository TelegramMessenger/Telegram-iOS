import Foundation
import SwiftSignalKit
@testable import Postbox

private final class NoWriteValueBox: ValueBox {
    func begin() {}
    func commit() {}
    func checkpoint() {}
    func beginStats() {}
    func endStats() {}
    func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> Bool, limit: Int) {}
    func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> ValueBoxFilterResult, limit: Int) {}
    func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> ValueBoxFilterResult, limit: Int) {}
    func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> Bool, limit: Int) {}
    func scan(_ table: ValueBoxTable, values: (ValueBoxKey, ReadBuffer) -> Bool) {}
    func scan(_ table: ValueBoxTable, keys: (ValueBoxKey) -> Bool) {}
    func scanInt64(_ table: ValueBoxTable, values: (Int64, ReadBuffer) -> Bool) {}
    func scanInt64(_ table: ValueBoxTable, keys: (Int64) -> Bool) {}
    func get(_ table: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer? { nil }
    func read(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void) -> Void) {}
    func readWrite(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void, (UnsafeRawPointer, Int, Int) -> Void) -> Void) {}
    func exists(_ table: ValueBoxTable, key: ValueBoxKey) -> Bool { false }
    func set(_ table: ValueBoxTable, key: ValueBoxKey, value: MemoryBuffer) {}
    func remove(_ table: ValueBoxTable, key: ValueBoxKey, secure: Bool) {}
    func copy(fromTable: ValueBoxTable, fromKey: ValueBoxKey, toTable: ValueBoxTable, toKey: ValueBoxKey) {}
    func removeRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) {}
    func fullTextSet(_ table: ValueBoxFullTextTable, collectionId: String, itemId: String, contents: String, tags: String) {}
    func fullTextMatch(_ table: ValueBoxFullTextTable, collectionId: String?, query: String, tags: String?, values: (String, String) -> Bool) {}
    func fullTextRemove(_ table: ValueBoxFullTextTable, itemId: String, secure: Bool) {}
    func removeAllFromTable(_ table: ValueBoxTable) {}
    func removeTable(_ table: ValueBoxTable) {}
    func renameTable(_ table: ValueBoxTable, to toTable: ValueBoxTable) {}
    func drop() {}
    func count(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) -> Int { 0 }
    func count(_ table: ValueBoxTable) -> Int { 0 }
    func exportEncrypted(to exportBasePath: String, encryptionParameters: ValueBoxEncryptionParameters) {}
}

private func p1ChatListKey(groupId: PeerGroupId, pinningIndex: UInt16?, messageIndex: MessageIndex, type: Int8) -> ValueBoxKey {
    let key = ValueBoxKey(length: 24)
    key.setInt32(0, value: groupId.rawValue)
    key.setUInt16(4, value: keyValueForChatListPinningIndex(pinningIndex))
    key.setInt32(6, value: messageIndex.timestamp)
    key.setInt8(10, value: Int8(messageIndex.id.namespace))
    key.setInt32(11, value: messageIndex.id.id)
    key.setInt64(15, value: messageIndex.id.peerId.toInt64())
    key.setInt8(23, value: type)
    return key
}

private func p1MessageHistoryKey(_ index: MessageIndex, extraByte: Int8? = nil) -> ValueBoxKey {
    let key = ValueBoxKey(length: extraByte == nil ? 20 : 21)
    key.setInt64(0, value: index.id.peerId.toInt64())
    key.setInt32(8, value: index.id.namespace)
    key.setInt32(12, value: index.timestamp)
    key.setInt32(16, value: index.id.id)
    if let extraByte {
        key.setInt8(20, value: extraByte)
    }
    return key
}

private func p1HistoryIndexKey(_ id: MessageId) -> ValueBoxKey {
    let key = ValueBoxKey(length: 16)
    key.setInt64(0, value: id.peerId.toInt64())
    key.setInt32(8, value: id.namespace)
    key.setInt32(12, value: id.id)
    return key
}

private func p1HistoryIndexValue(timestamp: Int32) -> MemoryBuffer {
    let buffer = WriteBuffer()
    var flags: Int8 = 0
    var ts = timestamp
    buffer.write(&flags, offset: 0, length: 1)
    buffer.write(&ts, offset: 0, length: 4)
    return buffer
}

private func p1ChatTxDelta(
    operations: [PeerGroupId: [ChatListOperation]] = [:],
    cachedPeerData: [PeerId: (CachedPeerData?, CachedPeerData)] = [:]
) -> PostboxTransaction {
    PostboxTransaction(
        currentUpdatedState: nil, currentPeerHoleOperations: [:], currentOperationsByPeerId: [:],
        chatListOperations: operations, currentUpdatedChatListInclusions: [:], currentUpdatedPeers: [:],
        currentUpdatedPeerNotificationSettings: [:], currentUpdatedPeerNotificationBehaviorTimestamps: [:],
        currentUpdatedCachedPeerData: cachedPeerData, currentUpdatedPeerPresences: [:],
        currentUpdatedPeerChatListEmbeddedStates: [], currentUpdatedTotalUnreadStates: [:],
        currentUpdatedTotalUnreadSummaries: [:], alteredInitialPeerCombinedReadStates: [:],
        currentPeerMergedOperationLogOperations: [], currentTimestampBasedMessageAttributesOperations: [],
        unsentMessageOperations: [], updatedSynchronizePeerReadStateOperations: [:],
        currentUpdatedGroupSummarySynchronizeOperations: [:], currentPreferencesOperations: [],
        currentOrderedItemListOperations: [:], currentItemCollectionItemsOperations: [:],
        currentItemCollectionInfosOperations: [], currentUpdatedPeerChatStates: [],
        currentGlobalTagsOperations: [], currentLocalTagsOperations: [], updatedMedia: [:],
        replaceRemoteContactCount: nil, replaceContactPeerIds: nil, currentPendingMessageActionsOperations: [],
        currentUpdatedMessageActionsSummaries: [:], currentUpdatedMessageTagSummaries: [:],
        currentUpdatedMessageCounterStats: [:], currentInvalidateMessageTagSummaries: [],
        currentUpdatedPendingPeerNotificationSettings: [], replacedAdditionalChatListItems: nil,
        updatedNoticeEntryKeys: [], updatedCacheEntryKeys: [], currentUpdatedMasterClientId: nil,
        updatedFailedMessagePeerIds: [], updatedFailedMessageIds: [], updatedGlobalNotificationSettings: false,
        updatedPeerTimeoutAttributes: false, updatedMessageThreadPeerIds: [],
        updatedPeerThreadCombinedStates: [], updatedPeerThreadsSummaries: [], updatedPeerThreadInfos: [],
        updatedPinnedThreads: [], updatedHiddenPeerIds: false, storyGeneralStatesEvents: [],
        storyPeerStatesEvents: [], storySubscriptionsEvents: [], storyItemsEvents: [],
        currentStoryTopItemEvents: [], storyEvents: [], updatedTypingDrafts: [:]
    )
}

private func p1OpenAndDropPostbox(basePath: String, useCopy: Bool, seedFailedUnsent: Bool) {
    let opened = first(openPostbox(
        basePath: basePath,
        seedConfiguration: seed,
        encryptionParameters: encryption,
        timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: true,
        isTemporary: false,
        isReadOnly: false,
        useCopy: useCopy,
        useCaches: true,
        removeDatabaseOnError: !useCopy
    ) |> mapToSignal { state -> Signal<Postbox, NoError> in
        switch state {
        case .error: fatalError("p1OpenAndDropPostbox failed")
        case .upgrading: return .complete()
        case let .postbox(db): return .single(db)
        }
    })
    first(opened.transaction { tx in
        if seedFailedUnsent {
            let msgId = MessageId(peerId: PeerId(6060), namespace: 0, id: 1)
            let message = StoreMessage(
                id: msgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                timestamp: 10, flags: [.Failed], tags: [], globalTags: [], localTags: [],
                forwardInfo: nil, authorId: nil, text: "failed-unsent", attributes: [], media: []
            )
            _ = tx.addMessages([message], location: .Random)
            var ops: [IntermediateMessageHistoryUnsentOperation] = []
            tx.postboxImpl!.messageHistoryUnsentTable.add(msgId, operations: &ops)
        }
    })
}

func phase1ChatTxProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "fill-dedup":
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            let table = db.chatListTable

            let groupA = PeerGroupId(rawValue: 501)
            let pA1 = PeerId(6001)
            let pA2 = PeerId(6002)
            let idxA1 = MessageIndex(id: MessageId(peerId: pA1, namespace: 0, id: 1), timestamp: 100)
            let idxA2 = MessageIndex(id: MessageId(peerId: pA2, namespace: 0, id: 2), timestamp: 200)
            let keysA = [
                p1ChatListKey(groupId: groupA, pinningIndex: 0, messageIndex: idxA1, type: 1),
                p1ChatListKey(groupId: groupA, pinningIndex: 1, messageIndex: idxA1, type: 1),
                p1ChatListKey(groupId: groupA, pinningIndex: 2, messageIndex: idxA2, type: 1)
            ]
            for k in keysA {
                table.valueBox.set(table.table, key: k, value: MemoryBuffer())
            }
            let anchorA = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: pA1, namespace: 0, id: 1), timestamp: 150))
            let stateA = ChatListViewState(
                postbox: db, currentTransaction: tx,
                spaces: [.group(groupId: groupA, pinned: .includePinnedAsUnpinned, predicate: nil)],
                anchorIndex: anchorA, summaryComponents: .init(), extractCachedData: nil, halfLimit: 4
            )
            let sampleA = stateA.sample(postbox: db, currentTransaction: tx)
            let peersA = sampleA.entries.map { $0.index.messageIndex.id.peerId.toInt64() }

            let groupB = PeerGroupId(rawValue: 502)
            let pB1 = PeerId(6010)
            let pB2 = PeerId(6011)
            let keysB = [
                p1ChatListKey(groupId: groupB, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: pB1, namespace: 0, id: 1), timestamp: 100), type: 1),
                p1ChatListKey(groupId: groupB, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: pB1, namespace: 0, id: 2), timestamp: 120), type: 1),
                p1ChatListKey(groupId: groupB, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: pB2, namespace: 0, id: 3), timestamp: 180), type: 1),
                p1ChatListKey(groupId: groupB, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: pB1, namespace: 0, id: 4), timestamp: 200), type: 1)
            ]
            for k in keysB {
                table.valueBox.set(table.table, key: k, value: MemoryBuffer())
            }
            let anchorB = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: pB1, namespace: 0, id: 1), timestamp: 150))
            let stateB = ChatListViewState(
                postbox: db, currentTransaction: tx,
                spaces: [.group(groupId: groupB, pinned: .notPinned, predicate: nil)],
                anchorIndex: anchorB, summaryComponents: .init(), extractCachedData: nil, halfLimit: 4
            )
            let sampleB = stateB.sample(postbox: db, currentTransaction: tx)
            let peersB = sampleB.entries.map { $0.index.messageIndex.id.peerId.toInt64() }

            for k in keysA + keysB {
                table.valueBox.remove(table.table, key: k, secure: false)
            }
            return [peersA, peersB]
        })

    case "missing-peer-replay":
        let peerA = PeerId(6020)
        let peerB = PeerId(6021)
        first(box.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: peerA, title: "A"), FixturePeer(id: peerB, title: "B")]) { _, updated in updated }
            let message = StoreMessage(
                id: MessageId(peerId: peerA, namespace: 0, id: 1),
                customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [],
                forwardInfo: nil, authorId: peerA, text: "m", attributes: [], media: []
            )
            _ = tx.addMessages([message], location: .Random)
            tx.updatePeerChatListInclusion(peerA, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        })
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            let filter = ChatListFilterPredicate(
                includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [],
                messageCounterKind: .mention, includeAdditionalPeerGroupIds: [],
                include: { _, _, _, _, _ in true }
            )
            let state = ChatListViewState(
                postbox: db, currentTransaction: tx,
                spaces: [.group(groupId: .root, pinned: .notPinned, predicate: filter)],
                anchorIndex: .absoluteUpperBound, summaryComponents: .init(), extractCachedData: nil, halfLimit: 4
            )
            let peerKey = ValueBoxKey(length: 8)
            peerKey.setInt64(0, value: peerA.toInt64())
            db.peerTable.valueBox.remove(db.peerTable.table, key: peerKey, secure: false)
            db.peerTable.clearMemoryCache()

            let delta = p1ChatTxDelta(cachedPeerData: [peerB: (nil, FixtureCachedPeerData(peerIds: []))])
            let beforeSample = state.replay(postbox: db, currentTransaction: tx, transaction: delta)
            let sampled = state.sample(postbox: db, currentTransaction: tx)
            let afterSample = state.replay(postbox: db, currentTransaction: tx, transaction: delta)
            return [beforeSample, sampled.entries.count, afterSample]
        })

    case "reverse-indices":
        let peerP = PeerId(6030)
        first(box.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: peerP, title: "P")]) { _, updated in updated }
            let message = StoreMessage(
                id: MessageId(peerId: peerP, namespace: 0, id: 1),
                customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [],
                forwardInfo: nil, authorId: peerP, text: "p", attributes: [], media: []
            )
            _ = tx.addMessages([message], location: .Random)
            tx.updatePeerChatListInclusion(peerP, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        })
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            let anchorPeers = ChatListIndex(pinningIndex: 2, messageIndex: MessageIndex(id: MessageId(peerId: peerP, namespace: 0, id: 1), timestamp: 100))
            let statePeers = ChatListViewState(
                postbox: db, currentTransaction: tx,
                spaces: [.peers(peerIds: [peerP, peerP, peerP, peerP], asPinned: true)],
                anchorIndex: anchorPeers, summaryComponents: .init(), extractCachedData: nil, halfLimit: 4
            )
            let samplePeers = statePeers.sample(postbox: db, currentTransaction: tx)

            let groupC = PeerGroupId(rawValue: 503)
            let table = db.chatListTable
            let p1 = PeerId(6031)
            let p2 = PeerId(6032)
            let p3 = PeerId(6033)
            let p4 = PeerId(6034)
            let keysC = [
                p1ChatListKey(groupId: groupC, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: p1, namespace: 0, id: 1), timestamp: 100), type: 1),
                p1ChatListKey(groupId: groupC, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: p2, namespace: 0, id: 2), timestamp: 150), type: 1),
                p1ChatListKey(groupId: groupC, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: p3, namespace: 0, id: 3), timestamp: 250), type: 1),
                p1ChatListKey(groupId: groupC, pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: p4, namespace: 0, id: 4), timestamp: 350), type: 1)
            ]
            for k in keysC {
                table.valueBox.set(table.table, key: k, value: MemoryBuffer())
            }
            let anchorC = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: p2, namespace: 0, id: 2), timestamp: 200))
            let stateC = ChatListViewState(
                postbox: db, currentTransaction: tx,
                spaces: [.group(groupId: groupC, pinned: .notPinned, predicate: nil)],
                anchorIndex: anchorC, summaryComponents: .init(), extractCachedData: nil, halfLimit: 4
            )
            let ops: [PeerGroupId: [ChatListOperation]] = [
                groupC: [
                    .InsertEntry(ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: p2, namespace: 0, id: 10), timestamp: 175)), nil),
                    .InsertEntry(ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: p3, namespace: 0, id: 11), timestamp: 300)), nil)
                ]
            ]
            let replayed = stateC.replay(postbox: db, currentTransaction: tx, transaction: p1ChatTxDelta(operations: ops))
            let sampleC = stateC.sample(postbox: db, currentTransaction: tx)
            for k in keysC {
                table.valueBox.remove(table.table, key: k, secure: false)
            }
            return [samplePeers.entries.count, replayed, sampleC.entries.count]
        })

    case "pinned-hole":
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            let peer = PeerId(6040)
            tx.updatePeersInternal([FixturePeer(id: peer, title: "Pinned")]) { _, updated in updated }
            let message = StoreMessage(
                id: MessageId(peerId: peer, namespace: 0, id: 1),
                customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [],
                forwardInfo: nil, authorId: peer, text: "pin", attributes: [], media: []
            )
            _ = tx.addMessages([message], location: .Random)
            tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: 0, minTimestamp: nil))
            let holeKey = p1ChatListKey(
                groupId: .root,
                pinningIndex: 1,
                messageIndex: MessageIndex(id: MessageId(peerId: PeerId(6041), namespace: 0, id: 1), timestamp: 50),
                type: 2
            )
            db.chatListTable.valueBox.set(db.chatListTable.table, key: holeKey, value: MemoryBuffer())
            let pinned = tx.getPinnedItemIds(groupId: .root).map { item -> Int64 in
                switch item {
                case let .peer(id): return id.toInt64()
                }
            }
            db.chatListTable.valueBox.remove(db.chatListTable.table, key: holeKey, secure: false)
            return [pinned]
        })

    case "debug-and-key":
        let fm = FileManager.default
        let missingPath = directory + "/p1_missing_state"
        debugSaveState(basePath: missingPath, name: ".bak")

        let roDir = directory + "/p1_ro"
        let baseFile = roDir + "/base"
        let bakFile = baseFile + ".bak"
        try! fm.createDirectory(atPath: roDir, withIntermediateDirectories: true)
        fm.createFile(atPath: baseFile, contents: Data([1]))
        fm.createFile(atPath: bakFile, contents: Data([2]))
        chmod(roDir, 0o555)
        debugRestoreState(basePath: baseFile, name: ".bak")
        chmod(roDir, 0o755)
        try? fm.removeItem(atPath: roDir)

        let queue = Queue(name: "PostboxConformance.P1MediaKey")
        var keyResultIsNil = false
        queue.sync {
            let dbPath = directory + "/p1_key_db"
            let sqliteBox = SqliteValueBox(
                basePath: dbPath, queue: queue, isTemporary: true, isReadOnly: false,
                useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil,
                upgradeProgress: { _ in }
            )!
            defer {
                sqliteBox.internalClose()
                try? fm.removeItem(atPath: dbPath)
            }
            let metadata = MetadataTable(valueBox: NoWriteValueBox(), table: MetadataTable.tableSpec(0), useCaches: false)
            let previousEncrypts = MediaBox.encryptsNewMediaByDefault
            MediaBox.encryptsNewMediaByDefault = true
            defer { MediaBox.encryptsNewMediaByDefault = previousEncrypts }
            keyResultIsNil = postboxMediaEncryptionKey(metadataTable: metadata, valueBox: sqliteBox, canCreate: true) == nil
        }
        return [keyResultIsNil]

    case "copy-deinit":
        TempBox.initializeShared(basePath: directory + "/p1_tempbox", processType: "probe", launchSpecificId: 1)
        let sub = directory + "/p1_copy_deinit"
        p1OpenAndDropPostbox(basePath: sub, useCopy: false, seedFailedUnsent: true)
        p1OpenAndDropPostbox(basePath: sub, useCopy: true, seedFailedUnsent: false)
        let done = DispatchSemaphore(value: 0)
        Postbox.sharedQueue.after(2.3, {
            done.signal()
        })
        let waited = done.wait(timeout: .now() + 10) == .success
        try? FileManager.default.removeItem(atPath: sub)
        return [waited]

    case "dangling-index":
        let danglingPeer = PeerId(6070)
        let danglingId = MessageId(peerId: danglingPeer, namespace: 0, id: 10)
        let groupIsNil: Bool = first(box.transaction { tx -> Bool in
            let db = tx.postboxImpl!
            let idxKey = p1HistoryIndexKey(danglingId)
            db.messageHistoryIndexTable.valueBox.set(
                db.messageHistoryIndexTable.table,
                key: idxKey,
                value: p1HistoryIndexValue(timestamp: 100)
            )
            return tx.getMessageGroup(danglingId) == nil
        })
        let messageAtIdIsNil = first(box.messageAtId(danglingId)) == nil
        let remaining: [Int] = first(box.transaction { tx -> [Int] in
            let db = tx.postboxImpl!
            db.messageHistoryIndexTable.valueBox.remove(
                db.messageHistoryIndexTable.table,
                key: p1HistoryIndexKey(danglingId),
                secure: false
            )
            let holePeer = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(6071))
            let phantomIndex = MessageIndex(id: MessageId(peerId: holePeer, namespace: 0, id: 7), timestamp: 500)
            let rawKey = p1MessageHistoryKey(phantomIndex, extraByte: 1)
            db.messageHistoryTable.valueBox.set(db.messageHistoryTable.table, key: rawKey, value: MemoryBuffer())
            tx.clearHistory(holePeer, threadId: nil, minTimestamp: 400, maxTimestamp: 600, namespaces: .all, forEachMedia: nil)
            func size() -> Int { db.messageHistoryTable.valueBox.get(db.messageHistoryTable.table, key: rawKey)?.length ?? -1 }
            let afterClear = size()
            db.messageHistoryTable.valueBox.remove(db.messageHistoryTable.table, key: rawKey, secure: false)
            return [afterClear, size()]
        })
        return [groupIsNil, messageAtIdIsNil, remaining]

    default:
        fatalError("unknown phase1ChatTxProbe: \(op)")
    }
}

func phase1ChatTxGuard(_ name: String, _ box: Postbox, _ directory: String) {
    switch name {
    case "p1chattx_with_all_messages_missing":
        let peer = PeerId(6080)
        let m1 = MessageId(peerId: peer, namespace: 0, id: 1)
        let m2 = MessageId(peerId: peer, namespace: 0, id: 2)
        first(box.transaction { tx in
            _ = tx.addMessages([
                StoreMessage(id: m1, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 10, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "a", attributes: [], media: []),
                StoreMessage(id: m2, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 20, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "b", attributes: [], media: [])
            ], location: .Random)
            tx.withAllMessages(peerId: peer, namespace: 0) { message in
                if message.id == m1 {
                    tx.deleteMessages([m2], forEachMedia: nil)
                }
                return true
            }
        })

    case "p1chattx_top_tagged_missing":
        let peer = PeerId(6081)
        let m1 = MessageId(peerId: peer, namespace: 0, id: 1)
        let idx1 = MessageIndex(id: m1, timestamp: 10)
        first(box.transaction { tx in
            _ = tx.addMessages([
                StoreMessage(id: m1, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 10, flags: [.TopIndexable], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "top", attributes: [], media: [])
            ], location: .Random)
        })
        first(box.transaction { tx in
            let db = tx.postboxImpl!
            db.messageHistoryTable.valueBox.remove(db.messageHistoryTable.table, key: p1MessageHistoryKey(idx1), secure: false)
        })
        _ = first(box.aroundMessageHistoryViewForLocation(
            .peer(peerId: peer, threadId: nil),
            anchor: .upperBound,
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [],
            count: 4,
            trackHoles: false,
            clipHoles: true,
            ignoreRelatedChats: false,
            fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: [0],
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            namespaces: .all,
            orderStatistics: [],
            additionalData: []
        ))

    default:
        preconditionFailure("unknown phase1ChatTxGuard: \(name)")
    }
}
