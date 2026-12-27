import Foundation
import SwiftSignalKit
@testable import Postbox

private let reindexStore: PostboxImpl = {
    let queue = Queue(name: "reindex.fixture")
    let path = directory + "/reindex"
    let fixture = SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
        existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: { _, contact in PeerSummaryCounterTags(rawValue: contact ? 2 : 1) },
        peerSummaryIsThreadBased: seed.peerSummaryIsThreadBased, additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { $0.id != PeerId(2) }),
        mergeMessageAttributes: seed.mergeMessageAttributes, decodeMessageThreadInfo: seed.decodeMessageThreadInfo,
        decodeAutoremoveTimeout: seed.decodeAutoremoveTimeout, decodeDisplayPeerAsRegularChat: seed.decodeDisplayPeerAsRegularChat,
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

private func reindexStats(_ tx: Transaction, _ group: PeerGroupId) -> [[Int32]] {
    let state = tx.getTotalUnreadState(groupId: group)
    let summary = reindexStore.groupMessageStatsTable.get(groupId: group)
    var result = [Int32(1), 2, 3].map { value -> [Int32] in
        let tags = PeerSummaryCounterTags(rawValue: value)
        return [state.count(for: .raw, in: .messages, with: tags), state.count(for: .raw, in: .chats, with: tags),
                state.count(for: .filtered, in: .messages, with: tags), state.count(for: .filtered, in: .chats, with: tags)]
    }
    for ns in [Int32(0), 1] {
        let counters = summary.namespaces[ns]?.all
        result.append([counters?.messageCount ?? 0, counters?.chatCount ?? 0])
    }
    return result
}

private func reindexTable(_ tx: Transaction, _ a: [Any]) -> Any {
    let table = reindexStore.chatListTable
    let group = PeerGroupId(rawValue: a[1] as! Int32)
    let messages = reindexStore.messageHistoryTable
    let states = reindexStore.peerChatInterfaceStateTable
    func index(_ raw: Any) -> ChatListIndex? {
        (raw as? Int64).flatMap { tx.getPeerChatListIndex(PeerId($0))?.1 }
    }
    func row(_ e: ChatListIntermediateEntry) -> Int64 { e.index.messageIndex.id.peerId.toInt64() }
    switch a[0] as! String {
    case "inventory":
        return [tx.chatListGetAllPeerIds().map { $0.toInt64() }.sorted(), tx.chatListGetAllPeerIds(groupId: group).map { $0.toInt64() },
            table.debugList(groupId: group, messageHistoryTable: messages, peerChatInterfaceStateTable: states).map(row),
            tx.doesChatListGroupContainHoles(groupId: group)] as [Any]
    case "top":
        let count = a[2] as! Int
        return table.topPeerIds(groupId: group, count: count).map { $0.toInt64() }
    case "indices":
        return table.topMessageIndices(groupId: group, count: a[2] as! Int).map { $0.messageIndex.id.peerId.toInt64() }
    case "range":
        return table.entriesInRange(groupId: group, upperBound: index(a[2]) ?? .absoluteUpperBound,
            lowerBound: index(a[3]) ?? .absoluteLowerBound).map { entry -> [Any] in
                switch entry {
                case let .message(i, m): return [i.messageIndex.id.peerId.toInt64(), m?.timestamp as Any]
                case let .hole(h): return ["hole", h.index.timestamp]
                }
            }
    case "around", "side":
        let count = a[3] as! Int
        let filter: ((ChatListIntermediateEntry) -> Bool)?
        if let excluded = a[4] as? [Int64] {
            filter = { !excluded.contains(row($0)) }
        } else { filter = nil }
        let anchor = index(a[2])
        if a[0] as! String == "around" {
            let page = table.entriesAround(groupId: group, index: anchor!, messageHistoryTable: messages,
                peerChatInterfaceStateTable: states, count: count, predicate: filter)
            return [page.lower.map(row) as Any, page.entries.map(row), page.upper.map(row) as Any]
        }
        let bound = anchor.map { ($0, true) }
        let earlier = table.earlierEntries(groupId: group, index: bound, messageHistoryTable: messages,
            peerChatInterfaceStateTable: states, count: count, predicate: filter)
        let later = table.laterEntries(groupId: group, index: bound, messageHistoryTable: messages,
            peerChatInterfaceStateTable: states, count: count, predicate: filter)
        return [earlier.map(row), later.map(row)]
    case "matching":
        let predicate = ChatListFilterPredicate(includePeerIds: Set((a[2] as! [Int64]).map(PeerId.init)),
            excludePeerIds: Set((a[3] as! [Int64]).map(PeerId.init)), pinnedPeerIds: [], messageCounterKind: nil,
            includeAdditionalPeerGroupIds: group == .root ? [] : [group], include: { _, _, unread, contact, _ in unread || contact })
        return tx.getChatCountMatchingPredicate(predicate)
    default: fatalError("unknown reindex table action")
    }
}

private func reindexEquality(_ modes: [String]) -> [Any] {
    func tail() -> ChatListView {
        first(reindexStore.tailChatListView(groupId: .root, filterPredicate: nil, count: 32,
            summaryComponents: .init(), extractCachedData: nil, accountPeerId: nil)).0
    }
    let left = tail()
    let right = tail()
    let original = left.entries[0]
    guard case let .MessageEntry(source) = right.entries[0] else { fatalError("missing row") }
    let hole = ChatListEntry.HoleEntry(ChatListHole(index: source.index.messageIndex))
    let group = left.groupEntries[0]
    let other = right.groupEntries[0]
    return modes.map { mode -> Any in
        var copy = source
        switch mode {
        case "equal": return left.entries == right.entries
        case "less": return left.entries[0] < right.entries[1]
        case "different": return left.entries[0] == right.entries[1]
        case "hole": return [hole == hole, hole == original, original == hole, hole.index == original.index]
        case "group": return [group == other, group == right.groupEntries[1], group.renderedPeers[0] == other.renderedPeers[0]]
        case "groupRead":
            let peer = group.renderedPeers[0]
            let flipped = ChatListGroupReferencePeer(peer: peer.peer, isUnread: !peer.isUnread)
            return group == ChatListGroupReferenceEntry(groupId: group.groupId, message: group.message, renderedPeers: [flipped], unreadState: group.unreadState)
        case "messages": copy.messages = []
        case "mute": copy.isRemovedFromTotalUnreadCount.toggle()
        case "peer": copy.renderedPeer = RenderedPeer(peer: FixturePeer(id: PeerId(80), title: "other"))
        case "state": copy.embeddedInterfaceState = StoredPeerChatInterfaceState(overrideChatTimestamp: 15, historyScrollMessageIndex: nil, associatedMessageIds: [], data: Data([1]))
        case "count": copy.messageCounters[.mention] = MessageCounterStats(count: 2, knownMembers: 1, lowest: 1, confirmed: false)
        case "failed": copy.hasFailed.toggle()
        case "contact": copy.isContact.toggle()
        case "timer": copy.autoremoveTimeout = 500
        case "story": copy.storyStats = PeerStoryStats(totalCount: 2, unseenCount: 1, hasUnseenCloseFriends: true, hasLiveItems: false)
        case "cache": copy.extractedCachedData = 25
        default: fatalError("unknown comparison")
        }
        return original == .MessageEntry(copy)
    }
}

func reindexProbe(_ op: [Any]) -> [Any] {
    if op[1] as? String == "compare" { return reindexEquality(op[2] as! [String]) }
    return first(reindexStore.transaction { tx -> [Any] in
        var reads: [Any] = []
        for a in op.dropFirst().map({ $0 as! [Any] }) {
            func peer() -> PeerId { PeerId(a[1] as! Int64) }
            func group() -> PeerGroupId { PeerGroupId(rawValue: a[1] as! Int32) }
            switch a[0] as! String {
            case "seed":
                let p = peer()
                let g = PeerGroupId(rawValue: a[2] as! Int32)
                tx.updatePeersInternal([FixturePeer(id: p, title: "item")]) { _, new in new }
                tx.updatePeerChatListInclusion(p, inclusion: .ifHasMessagesOrOneOf(groupId: g, pinningIndex: nil, minTimestamp: nil))
                let message = StoreMessage(id: MessageId(peerId: p, namespace: 0, id: 1), customStableId: nil, globallyUniqueId: nil,
                    groupingKey: nil, threadId: nil, timestamp: a[3] as! Int32, flags: [], tags: [], globalTags: [], localTags: [],
                    forwardInfo: nil, authorId: nil, text: "row", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "move":
                let rule = (a[2] as? Int32).map { PeerChatListInclusion.ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: $0), pinningIndex: nil, minTimestamp: nil) }
                tx.updatePeerChatListInclusion(peer(), inclusion: rule ?? .notIncluded)
            case "contacts": tx.replaceContactPeerIds(Set((a[1] as! [Int64]).map(PeerId.init)))
            case "pin": tx.setPinnedItemIds(groupId: group(), itemIds: (a[2] as! [Int64]).map { .peer(PeerId($0)) })
            case "read":
                let count = a[3] as! Int32
                tx.resetIncomingReadStates([peer(): [a[2] as! Int32: .idBased(maxIncomingReadId: 30 - count, maxOutgoingReadId: 0,
                    maxKnownId: 30, count: count, markedUnread: a[4] as! Bool)]])
            case "hole":
                let index = MessageIndex(id: MessageId(peerId: PeerId(a[2] as! Int64), namespace: 0, id: 1), timestamp: a[3] as! Int32)
                tx.addChatListHole(groupId: group(), hole: ChatListHole(index: index))
            case "reset":
                let counts = PeerGroupUnreadCounters(messageCount: a[3] as! Int32, chatCount: a[4] as! Int32)
                tx.resetPeerGroupSummary(groupId: group(), namespace: a[2] as! Int32, summary: PeerGroupUnreadCountersSummary(all: counts))
            case "rebuild": tx.reindexUnreadCounters()
            case "recalculate": tx.recalculateChatListGroupStats(groupId: group())
            case "stats": reads.append(reindexStats(tx, group()))
            default: reads.append(reindexTable(tx, a))
            }
        }
        return reads
    })
}
