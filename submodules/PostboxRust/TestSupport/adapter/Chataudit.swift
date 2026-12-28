import Foundation
import SwiftSignalKit
@testable import Postbox

private let chatAuditDB: PostboxImpl = {
    let queue = Queue(name: "chataudit.fixture")
    let path = directory + "/chataudit"
    let fixture = SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
        existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags(rawValue: 1) },
        peerSummaryIsThreadBased: seed.peerSummaryIsThreadBased, additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [0], defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
        mergeMessageAttributes: seed.mergeMessageAttributes, decodeMessageThreadInfo: seed.decodeMessageThreadInfo,
        decodeAutoremoveTimeout: seed.decodeAutoremoveTimeout, decodeDisplayPeerAsRegularChat: { ($0 as? FixtureCachedPeerData)?.peerIds.contains(PeerId(99)) == true },
        isPeerUpgradeMessage: seed.isPeerUpgradeMessage, automaticThreadIndexInfo: seed.automaticThreadIndexInfo,
        customTagsFromAttributes: seed.customTagsFromAttributes, displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"))
    var store: PostboxImpl!
    queue.sync {
        let db = SqliteValueBox(basePath: path, queue: queue, isTemporary: true, isReadOnly: false, useCaches: true,
            removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        store = PostboxImpl(queue: queue, basePath: path, seedConfiguration: fixture, valueBox: db,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil,
            useCaches: true, isInTransaction: Atomic(value: false))
    }
    return store
}()

private func chatAuditCompare(_ tx: Transaction) -> [Any] {
    let db = chatAuditDB
    let state = ChatListViewState(postbox: db, currentTransaction: tx, spaces: [.group(groupId: .root, pinned: .notPinned, predicate: nil)],
        anchorIndex: .absoluteUpperBound, summaryComponents: .init(), extractCachedData: nil, halfLimit: 10)
    let row = state.sample(postbox: db, currentTransaction: tx).entries[0]
    let intermediate = MutableChatListEntry.IntermediateMessageEntry(index: row.index, messageIndex: row.index.messageIndex)
    let mutable = MutableChatListView(postbox: db, currentTransaction: tx, groupId: .root, filterPredicate: nil,
        aroundIndex: .absoluteUpperBound, count: 10, summaryComponents: .init(), extractCachedData: nil, accountPeerId: nil)
    mutable.render(postbox: db)
    mutable.render(postbox: db)
    let view = ChatListView(mutable)
    guard case let .MessageEntry(a) = view.entries[0], case let .MessageEntry(extra) = view.additionalItemEntries[0].entry else { fatalError("expected chat") }
    var b = a
    b.messages[0] = a.messages[0].withUpdatedStableVersion(stableVersion: a.messages[0].stableVersion + 1)
    return [row == intermediate, MutableChatListViewReplayContext().empty(), a == b, extra.readState?.state.count as Any]
}

func chatauditProbe(_ op: [Any]) -> [Any] {
    let db = chatAuditDB
    return first(db.transaction { tx -> [Any] in
        var reads: [Any] = []
        for a in op.dropFirst().map({ $0 as! [Any] }) {
            func peer() -> PeerId { PeerId(a[1] as! Int64) }
            switch a[0] as! String {
            case "peer":
                tx.updatePeersInternal([FixturePeer(id: peer(), title: a[2] as! String,
                    associatedPeerId: (a[4] as? Int64).map(PeerId.init), associatedPeerOverridesIdentity: a[4] is Int64, isForum: a[3] as! Bool)]) { _, next in next }
            case "message", "later":
                let later = a[0] as! String == "later"
                let id = MessageId(peerId: peer(), namespace: 0, id: later ? 12 : 10)
                let m = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: later ? nil : a[2] as? Int64,
                    timestamp: later ? 600 : 500, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "message", attributes: [], media: [])
                _ = tx.addMessages([m], location: .Random)
            case "include":
                tx.updatePeerChatListInclusion(peer(), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            case "extra": tx.replaceAdditionalChatListItems([ProbeFolderItem([peer().toInt64(), true])])
            case "read":
                let count = a[2] as! Int32
                tx.resetIncomingReadStates([peer(): [0: .idBased(maxIncomingReadId: 10 - count, maxOutgoingReadId: 0, maxKnownId: 10, count: count, markedUnread: false)]])
            case "clear": tx.removeAllChatListEntries(groupId: .root, exceptPeerNamespace: ._internalFromInt32Value(1))
            case "unindexPeer":
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: peer().toInt64())
                db.peerTable.valueBox.remove(db.peerTable.table, key: key, secure: false)
                db.peerTable.clearMemoryCache()
                reads.append(tx.getPeer(peer()) == nil)
            case "query":
                let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [],
                    messageCounterKind: .mention, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
                reads.append(tx.searchPeers(query: a[1] as! String, predicate: predicate).map { $0.peerId.toInt64() })
            case "lookup":
                let list = db.chatListTable
                let messages = db.messageHistoryTable
                let state = db.peerChatInterfaceStateTable
                let grouped = list.getEntry(groupId: .root, peerId: peer(), messageHistoryTable: messages, peerChatInterfaceStateTable: state)
                let any = list.getEntry(peerId: peer(), messageHistoryTable: messages, peerChatInterfaceStateTable: state)
                reads.append([grouped?.index.messageIndex.timestamp as Any, any?.index.messageIndex.timestamp as Any])
            case "validate": reads.append(db.synchronizeGroupMessageStatsTable.get().map { [$0.groupId.rawValue, $0.namespace] }.sorted { $0.lexicographicallyPrecedes($1) })
            case "compare": reads.append(chatAuditCompare(tx))
            case "cache":
                tx.updatePeerCachedData(peerIds: [peer()]) { _, _ in FixtureCachedPeerData(peerIds: [PeerId(99)]) }
            case "topic":
                tx.setMessageHistoryThreadInfo(peerId: peer(), threadId: 1, info: StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data([1])),
                    summary: .init(totalUnreadCount: a[2] as! Int32, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            case "recount":
                let total = db.chatListIndexTable.debugReindexUnreadCounts(postbox: db, currentTransaction: tx).0[.root]
                let group = db.chatListIndexTable.reindexPeerGroupUnreadCounts(postbox: db, groupId: .root).namespaces[0]?.all
                reads.append([total?.count(for: .raw, in: .messages, with: PeerSummaryCounterTags(rawValue: 1)) ?? 0,
                    group?.messageCount ?? 0, group?.chatCount ?? 0])
            case "raw": reads.append(tx.getTotalUnreadState(groupId: .root).count(for: .raw, in: .messages, with: PeerSummaryCounterTags(rawValue: 1)))
            case "archive":
                tx.updatePeerChatListInclusion(peer(), inclusion: .ifHasMessagesOrOneOf(groupId: .group(1), pinningIndex: nil, minTimestamp: nil))
            case "capture":
                auditHeld = MutableChatListView(postbox: db, currentTransaction: tx, groupId: .root, filterPredicate: nil,
                    aroundIndex: .absoluteUpperBound, count: 16, summaryComponents: .init(), extractCachedData: nil, accountPeerId: nil)
                reads.append(auditGroupRows(ChatListView(auditHeld!)))
            case "fresh-status":
                let state = ChatListViewState(postbox: db, currentTransaction: tx, spaces: [.group(groupId: .root, pinned: .notPinned, predicate: nil)],
                    anchorIndex: .absoluteUpperBound, summaryComponents: .init(), extractCachedData: nil, halfLimit: 10)
                let sample = state.sample(postbox: db, currentTransaction: tx)
                let row = sample.entries.first { $0.index.messageIndex.id.peerId == peer() }
                guard case let .MessageEntry(data) = row else { fatalError("missing chat row") }
                reads.append([data.index.messageIndex.id.id, data.hasFailedMessages] as [Any])
            case "remove-failure":
                tx.deleteMessages([MessageId(peerId: peer(), namespace: 0, id: 11)], forEachMedia: nil)
            case "failed":
                let id = MessageId(peerId: peer(), namespace: 0, id: 11)
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                    timestamp: 550, flags: [.Failed], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "failed", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "replay": reads.append(auditReplay(tx))
            case "threadMode":
                tx.updatePeerCachedData(peerIds: [peer()]) { _, _ in FixtureCachedPeerData(peerIds: []) }
            default: fatalError("unknown chat audit action")
            }
        }
        return reads
    })
}

private var auditHeld: MutableChatListView?

private func auditGroupRows(_ view: ChatListView) -> [[Any]] {
    view.groupEntries[0].renderedPeers.sorted { $0.peer.peerId.toInt64() < $1.peer.peerId.toInt64() }
        .map { [$0.peer.peerId.toInt64(), $0.isUnread] as [Any] }
}

private func auditReplay(_ tx: Transaction) -> [Any] {
    let db = chatAuditDB
    let held = auditHeld!
    let initial = [PeerId(2): CombinedPeerReadState(states: []), PeerId(3): CombinedPeerReadState(states: [])]
    let delta = PostboxTransaction(currentUpdatedState: nil, currentPeerHoleOperations: [:],
        currentOperationsByPeerId: [:],
        chatListOperations: [:],
        currentUpdatedChatListInclusions: [:], currentUpdatedPeers: [:], currentUpdatedPeerNotificationSettings: [:],
        currentUpdatedPeerNotificationBehaviorTimestamps: [:], currentUpdatedCachedPeerData: [:],
        currentUpdatedPeerPresences: [:], currentUpdatedPeerChatListEmbeddedStates: [], currentUpdatedTotalUnreadStates: [:],
        currentUpdatedTotalUnreadSummaries: [:], alteredInitialPeerCombinedReadStates: initial,
        currentPeerMergedOperationLogOperations: [], currentTimestampBasedMessageAttributesOperations: [],
        unsentMessageOperations: [], updatedSynchronizePeerReadStateOperations: [:],
        currentUpdatedGroupSummarySynchronizeOperations: [:], currentPreferencesOperations: [],
        currentOrderedItemListOperations: [:], currentItemCollectionItemsOperations: [:],
        currentItemCollectionInfosOperations: [], currentUpdatedPeerChatStates: [], currentGlobalTagsOperations: [],
        currentLocalTagsOperations: [], updatedMedia: [:], replaceRemoteContactCount: nil, replaceContactPeerIds: nil,
        currentPendingMessageActionsOperations: [], currentUpdatedMessageActionsSummaries: [:],
        currentUpdatedMessageTagSummaries: [:], currentUpdatedMessageCounterStats: [:],
        currentInvalidateMessageTagSummaries: [], currentUpdatedPendingPeerNotificationSettings: [],
        replacedAdditionalChatListItems: nil, updatedNoticeEntryKeys: [], updatedCacheEntryKeys: [],
        currentUpdatedMasterClientId: nil, updatedFailedMessagePeerIds: [PeerId(1)], updatedFailedMessageIds: [],
        updatedGlobalNotificationSettings: true, updatedPeerTimeoutAttributes: false, updatedMessageThreadPeerIds: [],
        updatedPeerThreadCombinedStates: [], updatedPeerThreadsSummaries: [PeerId(3)], updatedPeerThreadInfos: [],
        updatedPinnedThreads: [], updatedHiddenPeerIds: false, storyGeneralStatesEvents: [], storyPeerStatesEvents: [],
        storySubscriptionsEvents: [], storyItemsEvents: [], currentStoryTopItemEvents: [], storyEvents: [], updatedTypingDrafts: [:])
    let changed = held.replay(postbox: db, currentTransaction: tx, operations: [:], updatedPeerNotificationSettings: [:],
        updatedPeers: [:], updatedPeerPresences: [:], transaction: delta, context: MutableChatListViewReplayContext())
    let index = MutableChatListIndexView(postbox: db, id: PeerId(4))
    let items = MutableAdditionalChatListItemsView(postbox: db)
    let view = ChatListView(held)
    let row = view.entries.first { $0.index.messageIndex.id.peerId == PeerId(1) }!
    guard case let .MessageEntry(data) = row else { fatalError("expected row") }
    let m = data.messages[0]
    var copy = data
    copy.messages[0] = Message(stableId: m.stableId, stableVersion: m.stableVersion, id: m.id, globallyUniqueId: m.globallyUniqueId,
        groupingKey: m.groupingKey, groupInfo: m.groupInfo, threadId: m.threadId, timestamp: m.timestamp, flags: m.flags,
        tags: m.tags, globalTags: m.globalTags, localTags: m.localTags, customTags: m.customTags, forwardInfo: m.forwardInfo,
        author: m.author, text: m.text, attributes: m.attributes, media: m.media, peers: m.peers, associatedMessages: m.associatedMessages,
        associatedMessageIds: m.associatedMessageIds, associatedMedia: m.associatedMedia, associatedThreadInfo: m.associatedThreadInfo,
        associatedStories: [StoryId(peerId: m.id.peerId, id: 1): CodableEntry(data: Data([1]))])
    return [changed, auditGroupRows(view), data.hasFailed, data == copy,
        index.replay(postbox: db, transaction: delta), items.replay(postbox: db, transaction: delta)]
}
