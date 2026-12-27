import Foundation
import SwiftSignalKit
@testable import Postbox

private var replayChatWatch: Disposable?
private let replayChatEvents = Atomic<[Any]>(value: [])
private var replayChatExtras: [ChatListAdditionalItemEntry]?

private func replayChatCache(_ cached: CachedPeerData) -> AnyHashable? {
    (cached as? FixtureCachedPeerData)?.peerIds.map { $0.toInt64() }.sorted()
}

private func replayChatSnapshot(_ view: ChatListView, _ field: String) -> Any {
    if field == "account" {
        return [(view.accountPeer as? FixturePeer)?.title as Any, observed(view.displaySavedMessagesAsTopicList)]
    }
    if field == "archive" {
        return view.groupEntries.map { g -> [Any] in
            let count = g.unreadState.namespaces[0]?.all
            return [g.groupId.rawValue, count?.messageCount ?? 0, count?.chatCount ?? 0,
                g.renderedPeers.map { [$0.peer.peerId.toInt64(), $0.isUnread] as [Any] }]
        }
    }
    let entries = field == "extra" ? view.additionalItemEntries.map { $0.entry } : view.entries
    return entries.map { entry -> Any in
        guard case let .MessageEntry(row) = entry else { return ["hole", entry.index.messageIndex.timestamp] as [Any] }
        let id = row.index.messageIndex.id.peerId.toInt64()
        let peer = row.renderedPeer.peer as? FixturePeer
        let cached = row.extractedCachedData?.base as? [Int64]
        switch field {
        case "titles":
            let associated = peer?.associatedPeerId.flatMap { row.renderedPeer.peers[$0] as? FixturePeer }
            let author = row.messages.first.flatMap { msg in msg.author.flatMap { msg.peers[$0.id] as? FixturePeer } }
            return [id, peer?.title as Any, associated?.title as Any, author?.title as Any, (row.presence as? ProbePresence)?.value as Any] as [Any]
        case "extra":
            return [id, peer?.title as Any, row.isContact, (row.presence as? ProbePresence)?.value as Any,
                cached as Any, row.readState?.state.count as Any, row.forumTopicData.map { hex($0.info.data.data) } as Any] as [Any]
        case "badges":
            let stats = row.storyStats.map { [$0.totalCount, $0.unseenCount, $0.hasUnseenCloseFriends, $0.hasLiveItems] as [Any] }
            return [id, cached as Any, stats as Any] as [Any]
        case "mute": return [id, row.isRemovedFromTotalUnreadCount] as [Any]
        default: return [id, row.index.pinningIndex as Any, row.messages.first?.id.id as Any] as [Any]
        }
    }
}

private func replayChatObserve(_ op: [Any]) -> Disposable {
    let field = op[2] as! String
    var predicate: ChatListFilterPredicate?
    if op.count > 3 {
        let pins = (op[3] as! [Int64]).map(PeerId.init)
        let excluded = Set((op[4] as! [Int64]).map(PeerId.init))
        predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: excluded, pinnedPeerIds: pins,
            messageCounterKind: .mention, includeAdditionalPeerGroupIds: [.group(1)],
            include: { _, muted, _, _, _ in !muted })
    }
    let signal = box.tailChatListView(groupId: .root, filterPredicate: predicate, count: 24,
        summaryComponents: .init(), extractCachedData: replayChatCache, accountPeerId: PeerId(90))
    return signal.start(next: { view, _ in
        let snapshot = replayChatSnapshot(view, field)
        _ = replayChatEvents.modify { $0 + [snapshot] }
    })
}

private func replayChatMessage(_ id: PeerId, _ n: Int32, _ time: Int32, _ text: String, author: PeerId?, thread: Int64?) -> StoreMessage {
    StoreMessage(id: MessageId(peerId: id, namespace: 0, id: n), customStableId: nil,
        globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: time,
        flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author,
        text: text, attributes: [], media: [])
}

private func replayMigration(_ op: [Any]) -> [Any] {
    let queue = Queue(name: "chat-migration")
    let path = directory + "/migration-" + UUID().uuidString
    let config = SeedConfiguration(globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
        existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: seed.peerSummaryCounterTags,
        peerSummaryIsThreadBased: seed.peerSummaryIsThreadBased, additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: seed.defaultGlobalNotificationSettings, mergeMessageAttributes: seed.mergeMessageAttributes,
        decodeMessageThreadInfo: seed.decodeMessageThreadInfo, decodeAutoremoveTimeout: { data in
            (data as? FixtureCachedPeerData)?.peerIds.first.map { Int32($0.toInt64()) }
        }, decodeDisplayPeerAsRegularChat: seed.decodeDisplayPeerAsRegularChat, isPeerUpgradeMessage: { $0.text == "upgrade" },
        automaticThreadIndexInfo: seed.automaticThreadIndexInfo, customTagsFromAttributes: seed.customTagsFromAttributes,
        displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"))
    var db: PostboxImpl!
    queue.sync {
        let storage = SqliteValueBox(basePath: path, queue: queue, isTemporary: true, isReadOnly: false, useCaches: true,
            removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        db = PostboxImpl(queue: queue, basePath: path, seedConfiguration: config, valueBox: storage,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil,
            useCaches: true, isInTransaction: Atomic(value: false))
    }
    let legacy = PeerId(20)
    let forum = PeerId(21)
    var external: MutableChatListView?
    let events = Atomic<[Any]>(value: [])
    var watch: Disposable?
    func record(_ view: ChatListView) {
        let rows = view.entries.compactMap { entry -> [Any]? in
            guard case let .MessageEntry(row) = entry else { return nil }
            return [row.renderedPeer.peerId.toInt64(), row.messages.first?.id.peerId.toInt64() as Any,
                row.messages.first?.text as Any, row.forumTopicData.map { hex($0.info.data.data) } as Any, row.autoremoveTimeout as Any]
        }
        _ = events.modify { $0 + [rows] }
    }
    for a in op.dropFirst(2).map({ $0 as! [Any] }) {
        if a[0] as! String == "watch" {
            watch = db.tailChatListView(groupId: .root, filterPredicate: nil, count: 12, summaryComponents: .init(),
                extractCachedData: nil, accountPeerId: nil).start(next: { view, _ in record(view) })
            continue
        }
        first(db.transaction { tx -> Void in
            switch a[0] as! String {
            case "start":
                tx.updatePeersInternal([FixturePeer(id: legacy, title: "Legacy"), FixturePeer(id: forum, title: "Forum", isForum: true)]) { _, p in p }
                tx.updatePeerChatListInclusion(forum, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                _ = tx.addMessages([replayChatMessage(legacy, 5, 500, a[1] as! String, author: nil, thread: nil),
                    replayChatMessage(legacy, 6, 600, "upgrade", author: nil, thread: nil),
                    replayChatMessage(forum, 1, 700, "upgrade", author: nil, thread: 1)], location: .Random)
            case "topic":
                tx.setMessageHistoryThreadInfo(peerId: forum, threadId: 1, info: StoredMessageHistoryThreadInfo(data: CodableEntry(data: bytes(a[1] as! String)),
                    summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            case "cache":
                tx.updatePeerCachedData(peerIds: [forum]) { _, _ in
                    FixtureCachedPeerData(peerIds: [PeerId(a[1] as! Int64)], associatedHistoryMessageId: MessageId(peerId: legacy, namespace: 0, id: 6))
                }
            case "capture":
                external = MutableChatListView(postbox: db, currentTransaction: tx, groupId: .root, filterPredicate: nil,
                    aroundIndex: .absoluteUpperBound, count: 12, summaryComponents: .init(), extractCachedData: nil, accountPeerId: nil)
            case "refresh":
                _ = external!.refreshDueToExternalTransaction(postbox: db, currentTransaction: tx)
                record(ChatListView(external!))
            default: fatalError("unknown migration operation")
            }
        })
    }
    watch?.dispose()
    watch = nil
    first(db.transaction { _ in () })
    queue.sync { external = nil; db = nil }
    return events.swap([])
}

func replaychatsProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "migration": return replayMigration(op)
    case "watch":
        replayChatWatch?.dispose()
        barrier()
        _ = replayChatEvents.swap([])
        replayChatWatch = replayChatObserve(op)
    case "stop":
        replayChatWatch?.dispose()
        replayChatWatch = nil
    case "drain": break
    case "holes":
        let holes = first(box.chatListHolesView()).entries
        return holes.map { [$0.groupId.rawValue, $0.hole.index.timestamp] }.sorted { $0.lexicographicallyPrecedes($1) }
    case "compare":
        let next = first(box.tailChatListView(groupId: .root, count: 24, summaryComponents: .init())).0.additionalItemEntries
        defer { replayChatExtras = next }
        return [replayChatExtras.map { $0 == next } as Any]
    case "tx":
        first(box.transaction { tx -> Void in
            for a in op.dropFirst(2).map({ $0 as! [Any] }) {
                switch a[0] as! String {
                case "message":
                    let message = replayChatMessage(PeerId(a[1] as! Int64), a[2] as! Int32, a[3] as! Int32, a[4] as! String,
                        author: (a[5] as? Int64).map(PeerId.init), thread: nil)
                    _ = tx.addMessages([message], location: .Random)
                case "topics":
                    tx.setPreferencesEntry(key: seed.displaySavedMessagesAsTopicListPreferencesKey,
                        value: (a[1] as? String).map { PreferencesEntry(data: bytes($0)) })
                case "global": tx.globalNotificationSettingsUpdated()
                case "summary":
                    tx.resetPeerGroupSummary(groupId: PeerGroupId(rawValue: a[1] as! Int32), namespace: 0,
                        summary: .init(all: .init(messageCount: a[2] as! Int32, chatCount: a[3] as! Int32)))
                default: fatalError("unknown replay action")
                }
            }
        })
        return []
    default: fatalError("unknown replay operation")
    }
    barrier()
    return replayChatEvents.swap([])
}
