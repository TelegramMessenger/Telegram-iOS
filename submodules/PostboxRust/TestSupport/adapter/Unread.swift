import Foundation
import SwiftSignalKit
@testable import Postbox

private let unreadDB: PostboxImpl = {
    let queue = Queue(name: "unread.fixture")
    let path = directory + "/unread"
    let fixture = SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
        existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags(rawValue: 1) },
        peerSummaryIsThreadBased: { peer, associated in
            ((peer as? FixturePeer)?.isForum == true || (associated as? FixturePeer)?.isForum == true, false)
        }, additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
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

private let unreadPreference = ValueBoxKey("unread-preference")
private let unreadSamples = Atomic<[[Any]]>(value: [])
private var unreadWatch: Disposable?
private var unreadHeld: MutableUnreadMessageCountsView?

private func unreadItems(_ peer: PeerId, _ threads: Bool) -> [UnreadMessageCountsItem] {
    [.totalInGroup(.group(1)), .total(unreadPreference), .peer(id: peer, handleThreads: threads)]
}

private func unreadFields(_ view: UnreadMessageCountsView, _ item: UnreadMessageCountsItem) -> [Any] {
    func totals(_ s: ChatListTotalUnreadState) -> [Int32] {
        let tag = PeerSummaryCounterTags(rawValue: 1)
        return [s.count(for: .raw, in: .messages, with: tag), s.count(for: .filtered, in: .chats, with: tag)]
    }
    let (entry, root) = view.total()!
    guard case let .totalInGroup(_, group) = view.entries[0] else { fatalError("missing group") }
    return [view.count(for: item) as Any, view.countOrUnread(for: item)?.1 as Any, observed(entry), totals(root), totals(group)]
}

private func unreadObserve(_ peer: PeerId, _ threads: Bool) {
    unreadWatch?.dispose()
    let items = unreadItems(peer, threads)
    let counts = PostboxViewKey.unreadCounts(items: items)
    let state = PostboxViewKey.combinedReadState(peerId: peer, handleThreads: threads)
    unreadWatch = unreadDB.combinedView(keys: [counts, state]).start(next: { combined in
        let view = combined.views[counts] as! UnreadMessageCountsView
        let s = (combined.views[state] as! CombinedReadStateView).state
        var sample = unreadFields(view, items[2])
        sample.append(s?.count as Any)
        _ = unreadSamples.modify { $0 + [sample] }
    })
}

private func unreadState(_ tx: Transaction, _ peer: PeerId) -> [Any] {
    let states = (tx.getPeerReadStates(peer) ?? []).sorted { $0.0 < $1.0 }.map { ns, state -> [Any] in
        switch state {
        case let .idBased(i, o, k, count, mark): return [ns, i, o, k, count, mark]
        case let .indexBased(i, o, count, mark): return [ns, i.id.id, i.timestamp, o.id.id, o.timestamp, count, mark]
        }
    }
    switch tx.getIncomingReadStateSynchronizationOperation(peer) {
    case .none: return [states, NSNull()]
    case .Validate: return [states, "validate"]
    case let .Push(_, thenSync): return [states, thenSync ? "push-sync" : "push"]
    }
}

private func unreadStep(_ tx: Transaction, _ a: [Any]) -> Any? {
    let action = a[0] as! String
    func n(_ i: Int) -> Int32 { (a[i] as! NSNumber).int32Value }
    func peerId(_ i: Int) -> PeerId { PeerId((a[i] as! NSNumber).int64Value) }
    let peer = peerId(1)
    func id(_ value: Int32, _ ns: Int32 = 0) -> MessageId { MessageId(peerId: peer, namespace: ns, id: value) }
    func idx(_ value: Int32, _ t: Int32, _ ns: Int32 = 0) -> MessageIndex { MessageIndex(id: id(value, ns), timestamp: t) }
    switch action {
    case "peer":
        let value = FixturePeer(id: peer, title: "chat", associatedPeerId: a.count > 3 ? peerId(3) : nil, isForum: a[2] as! Bool)
        tx.updatePeersInternal([value], update: { _, new in new })
    case "include":
        tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: n(2)), pinningIndex: nil, minTimestamp: nil))
    case "messages":
        let messages = (a[2] as! [[NSNumber]]).map { row -> StoreMessage in
            let tid = row.count > 3 ? row[3].int64Value : nil
            return StoreMessage(id: id(row[0].int32Value), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: tid,
                timestamp: row[1].int32Value, flags: row[2].boolValue ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
                forwardInfo: nil, authorId: nil, text:"chat", attributes: [], media: [])
        }
        _ = tx.addMessages(messages, location: .Random)
    case "topic":
        let summary = StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: n(3), isMarkedUnread: false,
            mutedUntil:(a[4] as! Bool) ? Int32.max : nil, maxOutgoingReadId:0)
        tx.setMessageHistoryThreadInfo(peerId: peer, threadId: Int64(n(2)), info: .init(data: CodableEntry(data: Data()), summary: summary))
    case "ids":
        tx.resetIncomingReadStates([peer: [n(2): .idBased(maxIncomingReadId: n(3), maxOutgoingReadId:0, maxKnownId: n(4), count: n(5), markedUnread: a[6] as! Bool)]])
    case "indices":
        tx.resetIncomingReadStates([peer: [0: .indexBased(maxIncomingReadIndex: idx(n(2), n(3)), maxOutgoingReadIndex: idx(0, 0), count: n(4), markedUnread: a[5] as! Bool)]])
    case "read": return tx.applyInteractiveReadMaxIndex(idx(n(3), n(4), n(2))).map { $0.id }
    case "out": return tx.applyOutgoingReadMaxIndex(idx(n(2), n(3))).map { $0.id }
    case "outId": tx.applyOutgoingReadMaxId(id(n(2)))
    case "ack": tx.confirmSynchronizedIncomingReadState(peer)
    case "mark": tx.applyMarkUnread(peerId: peer, namespace:0, value: a[2] as! Bool, interactive: true)
    case "state": return unreadState(tx, peer)
    case "delta": return unreadDB.readStateTable.transactionUnreadCountDeltas()[peer] as Any
    case "preference": tx.setPreferencesEntry(key: unreadPreference, value: PreferencesEntry(data: bytes(a[2] as! String)))
    case "hold": unreadHeld = MutableUnreadMessageCountsView(postbox: unreadDB, items: unreadItems(peer, true))
    case "refresh":
        let changed = unreadHeld!.refreshDueToExternalTransaction(postbox: unreadDB)
        let view = unreadHeld!.immutableView() as! UnreadMessageCountsView
        return [changed, unreadFields(view, .peer(id: peer, handleThreads: true))] as [Any]
    case "absent":
        let view = MutableUnreadMessageCountsView(postbox: unreadDB, items: [.totalInGroup(.root), .peer(id: peer, handleThreads: true)]).immutableView() as! UnreadMessageCountsView
        let item = UnreadMessageCountsItem.peer(id: peerId(2), handleThreads: true)
        return [view.total() == nil, view.count(for: item) as Any, view.countOrUnread(for: item) == nil] as [Any]
    default: fatalError("unknown unread operation")
    }
    return nil
}

func unreadProbe(_ op: [Any]) -> [Any] {
    if let mode = op[1] as? String {
        if mode == "watch" {
            unreadObserve(PeerId((op[2] as! NSNumber).int64Value), op[3] as! Bool)
        } else if mode == "stop" {
            unreadWatch?.dispose()
            unreadWatch = nil
        }
        first(unreadDB.transaction { _ in () })
        return unreadSamples.swap([])
    }
    return first(unreadDB.transaction { tx in op.dropFirst().compactMap { unreadStep(tx, $0 as! [Any]) } })
}
