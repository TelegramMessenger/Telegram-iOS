import Foundation
@testable import Postbox

private func indexCheckReplay(
    global: [GlobalMessageHistoryTagsOperation] = [], story: [StoryTopItemsTable.Event] = []
) -> PostboxTransaction {
    PostboxTransaction(currentUpdatedState: nil, currentPeerHoleOperations: [:], currentOperationsByPeerId: [:],
        chatListOperations: [:], currentUpdatedChatListInclusions: [:], currentUpdatedPeers: [:],
        currentUpdatedPeerNotificationSettings: [:], currentUpdatedPeerNotificationBehaviorTimestamps: [:],
        currentUpdatedCachedPeerData: [:], currentUpdatedPeerPresences: [:], currentUpdatedPeerChatListEmbeddedStates: [],
        currentUpdatedTotalUnreadStates: [:], currentUpdatedTotalUnreadSummaries: [:], alteredInitialPeerCombinedReadStates: [:],
        currentPeerMergedOperationLogOperations: [], currentTimestampBasedMessageAttributesOperations: [],
        unsentMessageOperations: [], updatedSynchronizePeerReadStateOperations: [:],
        currentUpdatedGroupSummarySynchronizeOperations: [:], currentPreferencesOperations: [],
        currentOrderedItemListOperations: [:], currentItemCollectionItemsOperations: [:], currentItemCollectionInfosOperations: [],
        currentUpdatedPeerChatStates: [], currentGlobalTagsOperations: global, currentLocalTagsOperations: [], updatedMedia: [:],
        replaceRemoteContactCount: nil, replaceContactPeerIds: nil, currentPendingMessageActionsOperations: [],
        currentUpdatedMessageActionsSummaries: [:], currentUpdatedMessageTagSummaries: [:], currentUpdatedMessageCounterStats: [:],
        currentInvalidateMessageTagSummaries: [], currentUpdatedPendingPeerNotificationSettings: [], replacedAdditionalChatListItems: nil,
        updatedNoticeEntryKeys: [], updatedCacheEntryKeys: [], currentUpdatedMasterClientId: nil,
        updatedFailedMessagePeerIds: [], updatedFailedMessageIds: [], updatedGlobalNotificationSettings: false,
        updatedPeerTimeoutAttributes: false, updatedMessageThreadPeerIds: [], updatedPeerThreadCombinedStates: [],
        updatedPeerThreadsSummaries: [], updatedPeerThreadInfos: [], updatedPinnedThreads: [], updatedHiddenPeerIds: false,
        storyGeneralStatesEvents: [], storyPeerStatesEvents: [], storySubscriptionsEvents: [], storyItemsEvents: [],
        currentStoryTopItemEvents: story, storyEvents: [], updatedTypingDrafts: [:])
}

private final class IndexCheckMember: CachedPeerData {
    let member: PeerId
    var peerIds: Set<PeerId> { [member] }
    var messageIds: Set<MessageId> { [] }
    var associatedHistoryMessageId: MessageId? { nil }

    init(_ member: PeerId) { self.member = member }
    init(decoder: PostboxDecoder) { member = PeerId(decoder.decodeInt64ForKey("m", orElse: 0)) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt64(member.toInt64(), forKey: "m") }
    func isEqual(to other: CachedPeerData) -> Bool { member == (other as? IndexCheckMember)?.member }
}

private func indexCheckStory(_ db: PostboxImpl) -> [Any] {
    let owner = PeerId(18601)
    let member = PeerId(18602)
    let unrelated = PeerId(18603)
    let peerView = MutablePeerView(postbox: db, peerId: owner, components: .storyStats)
    peerView.cachedData = IndexCheckMember(member)
    let statsView = MutablePeerStoryStatsView(postbox: db, peerIds: [owner, member])
    var tableEvents: [StoryTopItemsTable.Event] = []
    db.storyTopItemsTable.set(peerId: owner, entry: .init(id: 9, isExact: false, hasLiveItems: true), events: &tableEvents)
    db.storyTopItemsTable.set(peerId: member, entry: .init(id: 11, isExact: false, hasLiveItems: false), events: &tableEvents)
    db.storyTopItemsTable.set(peerId: unrelated, entry: .init(id: 5, isExact: false, hasLiveItems: true), events: &tableEvents)

    func snapshot(_ allEvents: [StoryTopItemsTable.Event]) -> [Any] {
        let delta = indexCheckReplay(story: allEvents)
        let changedPeer = peerView.replay(postbox: db, transaction: delta)
        let changedStats = statsView.replay(postbox: db, transaction: delta)
        func fields(_ stats: PeerStoryStats?) -> Any {
            guard let stats else { return NSNull() }
            return [stats.totalCount, stats.unseenCount, stats.hasLiveItems] as [Any]
        }
        return [changedPeer, changedStats, fields(peerView.storyStats), fields(peerView.memberStoryStats[member]),
            fields(statsView.storyStats[owner]), fields(statsView.storyStats[member])]
    }

    peerView.associatedCachedData[member] = IndexCheckMember(member)
    let cleaned = peerView.replay(postbox: db, transaction: indexCheckReplay())
    let unmatched = snapshot([.replace(peerId: unrelated)])
    let replacements: [StoryTopItemsTable.Event] = [.replace(peerId: owner), .replace(peerId: member)]
    let matched = snapshot(replacements)
    let duplicate = snapshot(replacements)
    db.storyTopItemsTable.set(peerId: member, entry: nil, events: &tableEvents)
    return [tableEvents.count, [cleaned, peerView.associatedCachedData.isEmpty], unmatched, matched, duplicate,
        snapshot([.replace(peerId: member)])]
}

private func indexCheckPrimitives(_ tx: Transaction, _ db: PostboxImpl) -> [Any] {
    let peer = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(18604))
    let thread: Int64 = 12
    let tag = MemoryBuffer(data: Data([0xCA, 0xFE]))
    let mapped = db.messageCustomTagIdTable.get(tag: tag)
    let custom = UInt64(mapped) + 1
    let main = SyncIndexSpace(thread: 0, tag: 0, custom: 0)
    let threadSpace = SyncIndexSpace(thread: UInt64(thread), tag: 0, custom: 0)
    let customSpace = SyncIndexSpace(thread: UInt64(thread), tag: 0, custom: custom)
    let combinedSpace = SyncIndexSpace(thread: UInt64(thread), tag: 8, custom: custom)
    let range: ClosedRange<Int32> = 1...10
    let initial: ClosedRange<Int32> = 1...(Int32.max - 1)
    var operations: [MessageHistoryIndexHoleOperationKey: [MessageHistoryIndexHoleOperation]] = [:]
    db.messageHistoryHoleIndexTable.remove(peerId: peer, namespace: 0, space: .everywhere,
        range: initial, includeTags: false, operations: &operations)

    db.apply([.addIn(sp: main, lo: 3, hi: 6), .removeIn(sp: main, lo: 4, hi: 5),
        .removeIn(sp: main, lo: 9, hi: 8), .removeEverywhere(lo: 9, hi: 8), .removeWritten(lo: 9, hi: 8),
        .addThreadEverywhere(thread: UInt64(thread), custom: 0, lo: 9, hi: 8),
        .removeThreadEverywhere(thread: UInt64(thread), custom: 0, lo: 9, hi: 8),
        .removeIn(sp: threadSpace, lo: 9, hi: 8), .removeIn(sp: customSpace, lo: 9, hi: 8),
        .removeIn(sp: combinedSpace, lo: 9, hi: 8), .removeIn(sp: customSpace, lo: 1, hi: 10),
        .addThreadEverywhere(thread: UInt64(thread), custom: custom, lo: 2, hi: 4)],
        peerId: peer, namespace: 0)

    db.messageHistoryMetadataTable.setPeerCustomTagInitialized(peerId: peer, threadId: thread, tag: mapped + 1000)
    db.messageHistoryMetadataTable.setPeerCustomTagInitialized(peerId: peer, threadId: thread, tag: mapped + 1001, regularTag: 8)
    let snapshot = db.indexSnapshot(peerId: peer, namespace: 0)
    func clipped(_ set: IndexSet) -> [Int] { Array(set.intersection(IndexSet(integersIn: 1...10))) }
    let holes = tx.getHoles(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, in: range)
    let indices = [MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: 17), timestamp: 170)]
    let clear = db.clearView(transaction: tx, peerId: peer, namespace: 0, threadId: thread, indices: indices)
    let unassigned = StoreMessage(peerId: peer, namespace: 0, customStableId: nil, globallyUniqueId: nil,
        groupingKey: nil, threadId: thread, timestamp: 180, flags: [], tags: [], globalTags: [], localTags: [],
        forwardInfo: nil, authorId: nil, text: "unassigned", attributes: [], media: [])
    let store = db.storeView(peerId: peer, namespace: 0, messages: [unassigned], preexisting: [],
        anchor: .none, newest: nil, location: .Random)
    return [clipped(holes), clipped(snapshot.covered(.init(threadSpace))), clipped(snapshot.covered(.init(customSpace))),
        clipped(snapshot.covered(.init(combinedSpace))), snapshot.spaces.count, clear.items.count, store.items.count,
        PostboxImpl.holdsAnIdInTwoThreads([unassigned])]
}

private func indexCheckRows(_ tx: Transaction, _ db: PostboxImpl) -> [Any] {
    let peer = PeerId(18605)
    let id = MessageId(peerId: peer, namespace: 0, id: 16)
    let absent = MessageId(peerId: peer, namespace: 0, id: 17)
    let local = LocalMessageTags(rawValue: 8)
    let global = GlobalMessageTags(rawValue: 8)
    let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: local,
        forwardInfo: nil, authorId: nil, text: "indexed", attributes: [], media: [])
    _ = tx.addMessages([message], location: .Random)
    var localEvents: [IntermediateMessageHistoryLocalTagsOperation] = []
    db.localMessageHistoryTagsTable.set(id: absent, tags: local, previousTags: [], operations: &localEvents)
    let localView = MutableLocalMessageTagsView(postbox: db, tag: local)
    db.localMessageHistoryTagsTable.set(id: absent, tags: [], previousTags: local, operations: &localEvents)

    let holes = db.messageHistoryHoleIndexTable
    _ = holes.lowestHoleBound(peerId: peer, namespace: 0, space: .everywhere, above: 1)
    let rowKey = ValueBoxKey(length: 20)
    rowKey.setInt64(0, value: peer.toInt64())
    rowKey.setInt32(8, value: 0)
    rowKey.setUInt32(12, value: 0)
    rowKey.setInt32(16, value: -1)
    let encodedLower = MemoryBuffer(data: Data([0xFE, 0xFF, 0xFF, 0xFF]))
    db.valueBox.set(holes.table, key: rowKey, value: encodedLower)
    let lowest = holes.lowestHoleBound(peerId: peer, namespace: 0, space: .everywhere, above: 1)
    db.valueBox.remove(holes.table, key: rowKey, secure: false)

    let oldIndex = MessageIndex(id: id, timestamp: 100)
    let newIndex = MessageIndex(id: id, timestamp: 200)
    let globalTable = db.globalMessageHistoryTagsTable
    globalTable.ensureInitialized(global)
    globalTable.remove(global, index: MessageIndex.absoluteUpperBound())
    let indexed = globalTable.addMessage(global, index: oldIndex)
    globalTable.addHole(global, index: newIndex)
    let globalView = MutableGlobalMessageTagsView(postbox: db, globalTag: global, position: oldIndex,
        count: 8, groupingPredicate: nil)
    let changed = globalView.replay(postbox: db, transaction: indexCheckReplay(global: [.updateTimestamp(global, oldIndex, 200)]))
    let values = GlobalMessageTagsView(globalView).entries.map { $0.index.timestamp }
    globalTable.remove(global, index: newIndex)
    let duplicateView = MutableGlobalMessageTagsView(postbox: db, globalTag: global, position: oldIndex,
        count: 8, groupingPredicate: nil)
    let duplicate = db.messageHistoryTable.getMessage(oldIndex)!.withUpdatedTimestamp(50)
    let inserted = duplicateView.replay(postbox: db, transaction: indexCheckReplay(global: [.insertMessage(global, duplicate)]))
    let insertTimes = GlobalMessageTagsView(duplicateView).entries.map { $0.index.timestamp }
    let merged = duplicateView.replay(postbox: db,
        transaction: indexCheckReplay(global: [.updateTimestamp(global, duplicate.index, oldIndex.timestamp)]))
    let mergeTimes = GlobalMessageTagsView(duplicateView).entries.map { $0.index.timestamp }
    return [LocalMessageTagsView(localView).messages.keys.map { $0.id }.sorted(), localEvents.count,
        lowest as Any, indexed, changed, values, inserted, insertTimes, merged, mergeTimes]
}

func indexChecks(_ op: [Any], _ box: Postbox) -> [Any] {
    first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        switch op[1] as? String {
        case "story": return indexCheckStory(db)
        case "primitives": return indexCheckPrimitives(tx, db)
        case "rows": return indexCheckRows(tx, db)
        default: return []
        }
    })
}
