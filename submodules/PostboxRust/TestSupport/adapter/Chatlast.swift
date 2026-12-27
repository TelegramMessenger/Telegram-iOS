import Foundation
import SwiftSignalKit
@testable import Postbox

private let lastChatStore: PostboxImpl = {
    let queue = Queue(name: "lastchat.fixture")
    let path = directory + "/lastchat"
    let fixture = SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, lastChatHole(5)),
        messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
        existingMessageTags: [], messageTagsWithSummary: MessageTags(rawValue: 8), existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: { _, contact in PeerSummaryCounterTags(rawValue: contact ? 2 : 1) },
        peerSummaryIsThreadBased: seed.peerSummaryIsThreadBased, additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [0, 1], getGlobalNotificationSettings: { _ in nil },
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

private func lastChatHole(_ n: Int32) -> ChatListHole {
    ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(80), namespace: 0, id: n), timestamp: n))
}

private var lastChatWatch: Disposable?
private let lastChatEvents = Atomic<[Any]>(value: [])

private func lastChatRows(_ v: ChatListView) -> [Any] {
    v.entries.map { entry -> Any in
        switch entry {
        case let .HoleEntry(h): return ["hole", h.index.timestamp] as [Any]
        case let .MessageEntry(row):
            return [row.renderedPeer.peerId.toInt64(), row.messages.first?.id.id as Any,
                row.messages.first?.flags.contains(.Failed) as Any, (row.presence as? ProbePresence)?.value as Any,
                row.index.pinningIndex as Any, row.forumTopicData?.info.summary.totalUnreadCount as Any] as [Any]
        }
    }
}

private func lastChatNamespace(_ tx: Transaction, _ ns: Int32) -> [Any] {
    tx.getChatListNamespaceEntries(groupId: .root, namespace: ns, summaryTag: MessageTags(rawValue: 8)).map { entry -> Any in
        switch entry {
        case let .hole(i): return ["hole", i.timestamp] as [Any]
        case let .peer(i, read, _, summary, _):
            return [i.messageIndex.id.peerId.toInt64(), i.messageIndex.id.id, i.messageIndex.timestamp,
                i.pinningIndex as Any, read?.count as Any, summary?.count as Any] as [Any]
        }
    }
}

private func lastChatAction(_ tx: Transaction, _ a: [Any]) -> Any? {
    let db = lastChatStore
    func peerId() -> PeerId { PeerId(a[1] as! Int64) }
    switch a[0] as! String {
    case "init":
        let group = PeerGroupId(rawValue: a[1] as! Int32)
        return db.chatListTable.debugList(groupId: group, messageHistoryTable: db.messageHistoryTable,
            peerChatInterfaceStateTable: db.peerChatInterfaceStateTable).map { $0.index.messageIndex.timestamp }
    case "remove":
        tx.replaceChatListHole(groupId: PeerGroupId(rawValue: a[1] as! Int32), index: lastChatHole(a[2] as! Int32).index, hole: nil)
    case "hole":
        tx.addChatListHole(groupId: .root, hole: lastChatHole(a[1] as! Int32))
    case "peer":
        let id = peerId()
        tx.updatePeersInternal([FixturePeer(id: id, title: "chat", isForum: a[2] as! Bool)]) { _, incoming in incoming }
        tx.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
    case "send":
        let id = MessageId(peerId: peerId(), namespace: a[2] as! Int32, id: a[3] as! Int32)
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: a[6] as? Int64, timestamp: a[4] as! Int32, flags: (a[5] as! Bool) ? [.Failed] : [],
            tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "send", attributes: [], media: [])
        _ = tx.addMessages([message], location: .Random)
    case "delete":
        tx.deleteMessages([MessageId(peerId: peerId(), namespace: a[2] as! Int32, id: a[3] as! Int32)], forEachMedia: nil)
    case "topic":
        tx.setMessageHistoryThreadInfo(peerId: peerId(), threadId: 1, info: StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data([1])),
            summary: .init(totalUnreadCount: a[2] as! Int32, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
    case "cache":
        tx.updatePeerCachedData(peerIds: [peerId()]) { _, _ in FixtureCachedPeerData(peerIds: [PeerId(a[2] as! Int64)]) }
    case "presence":
        tx.updatePeerPresencesInternal(presences: [peerId(): ProbePresence(a[2] as! Int32)]) { _, current in current }
    case "pin":
        tx.setPinnedItemIds(groupId: .root, itemIds: (a[1] as! [Int64]).map { .peer(PeerId($0)) })
    case "read":
        var states: [Int32: PeerReadState] = [:]
        for pair in a[2] as! [[Int32]] {
            states[pair[0]] = .idBased(maxIncomingReadId: 10 - pair[1], maxOutgoingReadId: 0, maxKnownId: 10, count: pair[1], markedUnread: false)
        }
        tx.resetIncomingReadStates([peerId(): states])
    case "summary":
        tx.replaceMessageTagSummary(peerId: peerId(), threadId: nil, tagMask: MessageTags(rawValue: 8),
            namespace: a[2] as! Int32, customTag: nil, count: a[3] as! Int32, maxId: 10)
    case "namespace": return lastChatNamespace(tx, a[1] as! Int32)
    case "relative":
        return [true, false].map { filtered in
            tx.getRelativeUnreadChatListIndex(filtered: filtered, position: .later(than: nil), groupId: .root)?.messageIndex.id.peerId.toInt64()
        }
    case "refresh":
        let index = MutableChatListIndexView(postbox: db, id: peerId())
        let items = MutableAdditionalChatListItemsView(postbox: db)
        return [index.refreshDueToExternalTransaction(postbox: db), items.refreshDueToExternalTransaction(postbox: db),
            ChatListIndexView(index).chatListIndex?.messageIndex.timestamp as Any, AdditionalChatListItemsView(items).items.count] as [Any]
    default: fatalError("unknown last chat action")
    }
    return nil
}

func chatlastProbe(_ op: [Any]) -> [Any] {
    let db = lastChatStore
    switch op[1] as! String {
    case "tx":
        return first(db.transaction { tx -> [Any] in op.dropFirst(2).compactMap { lastChatAction(tx, $0 as! [Any]) } })
    case "watch":
        let pins = (op[2] as! [Int64]).map(PeerId.init)
        let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: pins,
            messageCounterKind: .mention, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
        lastChatWatch = db.aroundChatListView(groupId: .root, filterPredicate: predicate, index: .absoluteLowerBound,
            count: 16, summaryComponents: .init(), extractCachedData: nil, accountPeerId: nil).start(next: { view, _ in
                _ = lastChatEvents.modify { $0 + [lastChatRows(view)] }
            })
    case "stop":
        lastChatWatch?.dispose()
        lastChatWatch = nil
    case "drain": break
    default: fatalError("unknown last chat operation")
    }
    first(db.transaction { _ in () })
    return lastChatEvents.swap([])
}
