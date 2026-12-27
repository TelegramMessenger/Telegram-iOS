import Foundation
import SwiftSignalKit
@testable import Postbox

private let chatGapDB: PostboxImpl = {
    let queue = Queue(name: "chatgaps.fixture")
    let path = directory + "/chatgaps"
    let fixture = SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
        existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags(rawValue: 1) },
        peerSummaryIsThreadBased: seed.peerSummaryIsThreadBased, additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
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

private final class GapAttachment: Media {
    static let register: Void = declareEncodable(GapAttachment.self, f: { GapAttachment(decoder: $0) })
    let id: MediaId?
    let peerIds: [PeerId] = []
    init(_ n: Int64) { id = MediaId(namespace: 22, id: n) }
    convenience init(decoder: PostboxDecoder) { self.init(decoder.decodeInt64ForKey("i", orElse: 0)) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt64(id!.id, forKey: "i") }
    func isEqual(to other: Media) -> Bool { id == other.id }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

private final class GapPeer: Peer {
    static let register: Void = declareEncodable(GapPeer.self, f: { GapPeer(decoder: $0) })
    let id: PeerId
    init(_ n: Int64) { id = PeerId(n) }
    convenience init(decoder: PostboxDecoder) { self.init(decoder.decodeInt64ForKey("i", orElse: 0)) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt64(id.toInt64(), forKey: "i") }
    var indexName: PeerIndexNameRepresentation { .title(title: "peer", addressNames: []) }
    var associatedPeerId: PeerId? { PeerId(90) }
    var notificationSettingsPeerId: PeerId? { associatedPeerId }
    var associatedMediaIds: [MediaId]? { [id.toInt64(), 10, 11].map { MediaId(namespace: 22, id: $0) } }
    var timeoutAttribute: UInt32? { nil }
    func isEqual(_ other: Peer) -> Bool { other.id == id && other is GapPeer }
}

private func gapTopic(_ count: Int32) -> StoredMessageHistoryThreadInfo {
    StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data([1])),
        summary: .init(totalUnreadCount: count, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
}

private func gapEquality(_ view: ChatListView) -> [Any] {
    let db = chatGapDB
    guard case let .MessageEntry(row) = view.entries[0] else { fatalError("missing message") }
    let i = row.index
    let hole = MutableChatListEntry(.hole(ChatListHole(index: i.messageIndex)), cachedDataTable: db.cachedPeerDataTable,
        readStateTable: db.readStateTable, messageHistoryTable: db.messageHistoryTable)
    let entry = MutableChatListEntry.IntermediateMessageEntry(index: i, messageIndex: i.messageIndex)
    func item(_ e: MutableChatListEntry, _ include: Bool) -> MutableChatListAdditionalItemEntry {
        MutableChatListAdditionalItemEntry(entry: e, info: ProbeFolderItem([i.messageIndex.id.peerId.toInt64(), include]))
    }
    let original = item(entry, true)
    let flags = [original == item(entry, true), original == item(entry, false), original == item(hole, true),
        hole == entry, hole == hole, entry == MutableChatListEntry.IntermediateMessageEntry(index: .absoluteUpperBound, messageIndex: nil)]
    let peer = row.renderedPeer.peer!
    let topic = ChatListForumTopicData(id: 1, info: gapTopic(1), threadPeer: peer)
    let topics = [topic == ChatListForumTopicData(id: 2, info: gapTopic(1), threadPeer: peer),
        topic == ChatListForumTopicData(id: 1, info: gapTopic(1), threadPeer: nil)]
    var values: [Bool] = []
    var a = row
    var b = row
    a.readState = nil
    values.append(a == b)
    a = row
    a.presence = ProbePresence(1)
    values.append(a == b)
    b.presence = ProbePresence(2)
    values.append(a == b)
    b = a
    a.embeddedInterfaceState = StoredPeerChatInterfaceState(overrideChatTimestamp: 1, historyScrollMessageIndex: nil, associatedMessageIds: [], data: Data([1]))
    b.embeddedInterfaceState = StoredPeerChatInterfaceState(overrideChatTimestamp: 2, historyScrollMessageIndex: nil, associatedMessageIds: [], data: Data([2]))
    values.append(a == b)
    b = a
    a.forumTopicData = topic
    values.append(a == b)
    b = a
    a.topForumTopics = [topic]
    values.append(a == b)
    let group = view.groupEntries[0]
    let otherPeer = ChatListGroupReferencePeer(peer: row.renderedPeer, isUnread: false)
    var state = group.unreadState
    state.namespaces[3] = .init(all: .init(messageCount: 5, chatCount: 1))
    let groups = [group.renderedPeers[0] == otherPeer,
        group == ChatListGroupReferenceEntry(groupId: group.groupId, message: nil, renderedPeers: group.renderedPeers, unreadState: group.unreadState),
        group == ChatListGroupReferenceEntry(groupId: group.groupId, message: group.message, renderedPeers: group.renderedPeers, unreadState: state)]
    return [flags, topics, values, groups]
}

private var gapHeld: MutableChatListView?

func chatgapsProbe(_ op: [Any]) -> [Any] {
    _ = GapPeer.register
    _ = GapAttachment.register
    let db = chatGapDB
    return first(db.transaction { tx -> [Any] in
        func capture(_ filter: Bool) -> MutableChatListView {
            let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [],
                messageCounterKind: .mention, includeAdditionalPeerGroupIds: [], include: { _, _, unread, _, _ in unread })
            return MutableChatListView(postbox: db, currentTransaction: tx, groupId: .root, filterPredicate: filter ? predicate : nil,
                aroundIndex: .absoluteUpperBound, count: 20, summaryComponents: .init(), extractCachedData: nil, accountPeerId: PeerId(90))
        }
        var reads: [Any] = []
        for a in op.dropFirst().map({ $0 as! [Any] }) {
            func id() -> PeerId { PeerId(a[1] as! Int64) }
            switch a[0] as! String {
            case "seed":
                let p = id()
                let forum = a[3] as! Bool
                let peer = FixturePeer(id: p, title: "peer", associatedPeerId: a.count > 4 ? PeerId(90) : nil, isForum: forum)
                tx.updatePeersInternal([peer]) { _, v in v }
                tx.updatePeerChatListInclusion(p, inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: a[2] as! Int32), pinningIndex: nil, minTimestamp: nil))
                _ = tx.addMessages([StoreMessage(id: MessageId(peerId: p, namespace: 0, id: 10), customStableId: nil,
                    globallyUniqueId: nil, groupingKey: nil, threadId: forum ? 1 : nil, timestamp: a[1] as! Int32,
                    flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "row", attributes: [], media: [])], location: .Random)
            case "account":
                tx.updatePeersInternal([FixturePeer(id: PeerId(90), title: a[1] as! String)]) { _, v in v }
                tx.setPreferencesEntry(key: ValueBoxKey("topics"), value: PreferencesEntry(data: bytes(a[2] as! String)))
            case "read":
                let n = a[2] as! Int32
                tx.resetIncomingReadStates([id(): [0: .idBased(maxIncomingReadId: 10 - n, maxOutgoingReadId: 1, maxKnownId: 10, count: n, markedUnread: false)]])
            case "topic": tx.setMessageHistoryThreadInfo(peerId: id(), threadId: 1, info: gapTopic(a[2] as! Int32))
            case "regular":
                tx.updatePeerCachedData(peerIds: [id()]) { _, _ in FixtureCachedPeerData(peerIds: a[2] as! Bool ? [PeerId(99)] : []) }
            case "reindex": tx.reindexUnreadCounters()
            case "filtered":
                let view = ChatListView(capture(true))
                let count = tx.getTotalUnreadState(groupId: .root).count(for: .raw, in: .messages, with: PeerSummaryCounterTags(rawValue: 1))
                let rows = view.entries.compactMap { e -> [Int64]? in
                    guard case let .MessageEntry(row) = e else { return nil }
                    return [row.renderedPeer.peerId.toInt64(), Int64(row.readState?.state.count ?? -1)]
                }
                reads.append([count, rows] as [Any])
            case "hold": gapHeld = capture(false)
            case "refresh": reads.append(gapHeld!.refreshDueToExternalTransaction(postbox: db, currentTransaction: tx))
            case "snapshot":
                let v = ChatListView(gapHeld!)
                let groups = v.groupEntries.map { g in g.renderedPeers.map { [$0.peer.peerId.toInt64(), $0.isUnread] as [Any] } }
                reads.append([(v.accountPeer as? FixturePeer)?.title as Any, observed(v.displaySavedMessagesAsTopicList), groups] as [Any])
            case "compare": reads.append(gapEquality(ChatListView(capture(false))))
            case "store":
                for n in a[1] as! [Int64] { tx.storeMediaIfNotPresent(media: GapAttachment(n)) }
            case "media":
                let peers: [Peer] = (a[1] as! [Int64]).map { GapPeer($0) }
                let dict = Dictionary(uniqueKeysWithValues: peers.map { ($0.id, $0) })
                let batches = [renderAssociatedMediaForPeers(postbox: db, peers: peers),
                    renderAssociatedMediaForPeers(postbox: db, peers: dict),
                    renderAssociatedMediaForPeers(postbox: db, peers: SimpleDictionary(dict))]
                reads.append(batches.map { $0.values.compactMap { $0.id?.id }.sorted() })
            case "move":
                let absent = PeerChatListInclusion.notIncluded
                let group = PeerGroupId(rawValue: a[1] as! Int32)
                let pin = absent.withPinningIndex(groupId: group, pinningIndex: a[2] as! UInt16)
                let base = PeerChatListInclusion.ifHasMessagesOrOneOf(groupId: .root, pinningIndex: a[2] as! UInt16, minTimestamp: a[3] as! Int32)
                for v in [absent.withoutPinningIndex(), absent.withGroupId(groupId: group), pin, base.withGroupId(groupId: group), base.withoutPinningIndex()] {
                    switch v {
                    case .notIncluded: reads.append(NSNull())
                    case let .ifHasMessagesOrOneOf(g, p, t): reads.append([g.rawValue, p as Any, t as Any] as [Any])
                    }
                }
            default: fatalError("unknown chat gap action")
            }
        }
        return reads
    })
}
