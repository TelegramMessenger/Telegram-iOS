import Foundation
import SwiftSignalKit
@testable import Postbox

private func auditPeer(_ n: Int64) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(n))
}

private func auditIndex(_ n: Int32) -> MessageIndex {
    MessageIndex(id: MessageId(peerId: auditPeer(n == 1 ? 811 : 812), namespace: 0, id: n), timestamp: n * 10)
}

private final class AuditHistoryRef: MessageAttribute, CachedPeerData {
    let peerIds: Set<PeerId> = []
    var messageIds: Set<MessageId> { Set(associatedMessageIds) }
    var associatedHistoryMessageId: MessageId? { nil }
    func isEqual(to other: CachedPeerData) -> Bool { messageIds == other.messageIds }
    static let register: Void = declareEncodable(AuditHistoryRef.self, f: AuditHistoryRef.init(decoder:))
    let target: Int32
    var associatedMessageIds: [MessageId] { [auditIndex(target).id] }
    init(_ target: Int32) { self.target = target }
    init(decoder: PostboxDecoder) { target = decoder.decodeInt32ForKey("t", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(target, forKey: "t") }
}

func historyauditProbe(_ op: [Any]) -> [Any] {
    _ = AuditHistoryRef.register
    let mode = op[1] as! String
    let peer = auditPeer(812)
    if mode == "threadLoading" { return auditThreadLoading(peer) }
    let old = auditPeer(811)
    let tag = MessageTags(rawValue: 1)
    let associated = MessageHistoryViewInput.associated(peer, auditIndex(1).id)
    first(box.transaction { tx -> Void in
        tx.updatePeersInternal([FixturePeer(id: old, title: "Old"), FixturePeer(id: peer, title: "Main")]) { _, value in value }
        let messages = [Int32(1), 2, 3].map { n -> StoreMessage in
            let index = auditIndex(n)
            return StoreMessage(id: index.id, customStableId: nil, globallyUniqueId: nil, groupingKey: n == 1 ? nil : 71,
                threadId: nil, timestamp: index.timestamp, flags: [], tags: tag, globalTags: [], localTags: [],
                forwardInfo: nil, authorId: index.id.peerId, text: "text", attributes: n == 1 ? [] : [AuditHistoryRef(n - 1)], media: [])
        }
        _ = tx.addMessages(messages, location: .Random)
        for owner in [peer, old] {
            tx.closeHistoryRange(peerId: owner, threadId: nil, namespace: 0, space: .everywhere, range: 1...Int32.max - 1)
        }
        if mode == "unread" {
            tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            tx.resetIncomingReadStates([peer: [0: .idBased(maxIncomingReadId: 2, maxOutgoingReadId: 2, maxKnownId: 3, count: 1, markedUnread: false)]])
            tx.addHole(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: 2...2)
        }
    })
    return first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        let space = PeerIdAndNamespace(peerId: peer, namespace: 0)
        let second = auditIndex(2)
        func state(_ anchor: HistoryViewAnchor, _ input: MessageHistoryViewInput, _ filter: HistoryViewInputTag? = nil) -> HistoryViewLoadedState {
            HistoryViewLoadedState(anchor: anchor, tag: filter, appendMessagesFromTheSameGroup: true, namespaces: .all,
                statistics: [], ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], halfLimit: 8, locations: input,
                postbox: db, holes: .init(holesBySpace: [:]))
        }
        func view(_ input: MessageHistoryViewInput, _ anchor: HistoryViewInputAnchor) -> MessageHistoryView {
            MessageHistoryView(MutableMessageHistoryView(postbox: db, orderStatistics: [], clipHoles: true,
                trackHoles: true, peerIds: input, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [],
                anchor: anchor, combinedReadStates: nil, transientReadStates: .peer([:]), tag: nil,
                appendMessagesFromTheSameGroup: false, namespaces: .all, count: 10, topTaggedMessages: [:], additionalDatas: []))
        }
        switch mode {
        case "replay": return auditAlbumReplay(tx, db)
        case "media":
            let loaded = state(.upperBound, .single(peerId: PeerId(8787), threadId: nil))
            let media = [HistoryAuditMedia(1, 10), HistoryAuditMedia(2, 20)]
            let message = db.getMessage(second.id)!.withUpdatedMedia(media)
            let item = MessageHistoryMessageEntry(message: message, location: nil, monthLocation: nil,
                attributes: .init(authorIsContact: false))
            _ = loaded.add(entry: .MessageEntry(item, reloadAssociatedMessages: false, reloadPeers: false))
            let changed = loaded.updateMedia(updatedMedia: [media[1].id!: HistoryAuditMedia(2, 21)])
            let sample = loaded.completeAndSample(postbox: db, clipHoles: false, keptMessageIds: [])
            return [changed, sample.entries[0].message.media.map { ($0 as! HistoryAuditMedia).revision }]
        case "unread":
            let sample = view(associated, .unread)
            return [sample.isLoading, sample.holeEarlier, sample.holeLater, sample.entries.map { $0.index.id.id }]
        case "externalReplay":
            let list = MessageHistoryViewExternalInput(content: .messages(indices: [auditIndex(1), second, auditIndex(3)],
                holes: [:], userId: nil), maxReadIncomingMessageId: second.id, maxReadOutgoingMessageId: nil)
            let mutable = MutableMessageHistoryView(postbox: db, orderStatistics: [], clipHoles: true,
                trackHoles: true, peerIds: .external(list), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [],
                anchor: .upperBound, combinedReadStates: nil, transientReadStates: .peer([:]), tag: nil,
                appendMessagesFromTheSameGroup: false, namespaces: .all, count: 10, topTaggedMessages: [:], additionalDatas: [])
            let key = PostboxViewKey.historyView(.init(peerId: peer, threadId: nil, clipHoles: true,
                trackHoles: true, ignoreMessageIds: [], anchor: .upperBound, appendMessagesFromTheSameGroup: false,
                namespaces: .all, count: 10))
            let held = CombinedMutableView(views: [key: mutable])
            let replay = held.replay(postbox: db, transaction: auditHistoryTransaction(peer, [.Remove([(second, tag, nil)])]))
            return [replay.updated, replay.updateTrackedHoles, MessageHistoryView(mutable).entries.map { $0.index.id.id }]
        case "external":
            let list = MessageHistoryViewExternalInput(content: .messages(indices: [auditIndex(1), second, auditIndex(3)],
                holes: [:], userId: nil), maxReadIncomingMessageId: second.id, maxReadOutgoingMessageId: nil)
            let sample = view(.external(list), .upperBound)
            let read = CombinedPeerReadState(states: [(0, .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0,
                maxKnownId: 3, count: 3, markedUnread: false))])
            let fixed = MessageHistoryView(base: sample, fixed: .peer([peer: read]), transient: nil)
            let other = MessageHistoryViewExternalInput(content: list.content, maxReadIncomingMessageId: auditIndex(0).id,
                maxReadOutgoingMessageId: nil)
            return [sample.entries.map { $0.index.id.id }, sample.entries.map { $0.isRead }, sample.maxReadIndex?.id.id as Any,
                fixed.maxReadIndex?.id.id as Any, view(.external(other), .upperBound).maxReadIndex?.id.id as Any]
        case "distance":
            let loaded = state(.lowerBound, associated)
            loaded.holes = .init(holesBySpace: [space: IndexSet(integer: 8), PeerIdAndNamespace(peerId: old, namespace: 0): IndexSet(integer: 7)])
            return [8, 2, 8].map { n -> Any in
                loaded.holes.holesBySpace[space] = IndexSet(integer: n)
                let sample = loaded.completeAndSample(postbox: db, clipHoles: false, keptMessageIds: [])
                return sample.hole?.startId as Any
            }
        case "ranges":
            let upper = HistoryViewAnchor.upperBound
            var empty = HistoryViewHoles(holesBySpace: [:])
            let loaded = state(.lowerBound, associated)
            loaded.holes = .init(holesBySpace: [space: IndexSet(integer: 8), PeerIdAndNamespace(peerId: old, namespace: 0): IndexSet(integer: 7)])
            let sample = loaded.completeAndSample(postbox: db, clipHoles: false, keptMessageIds: [])
            let custom = state(.upperBound, associated, .customTag(MemoryBuffer(data: Data([3])), nil))
            let filtered = custom.completeAndSample(postbox: db, clipHoles: false, keptMessageIds: [])
            return [upper.isLower(than: second, peerId: peer, namespace: 0), upper.internal_isLower(than: second),
                empty.removeHole(space: space, range: 1...5), sample.entries.map { $0.message.id.id },
                sample.hole?.startId as Any, sample.hole?.endId as Any, filtered.entries.count]
        case "refill":
            let loaded = state(.upperBound, .single(peerId: peer, threadId: nil), .tag(tag))
            let removed = loaded.remove(index: second)
            let sample = loaded.completeAndSample(postbox: db, clipHoles: false, keptMessageIds: [])
            return [removed, sample.entries.map { $0.message.id.id }]
        case "references":
            let loaded = state(.index(second), .single(peerId: PeerId(8787), threadId: nil))
            func add(_ n: Int32) -> Bool {
                let message = db.getMessage(auditIndex(n).id)!
                let item = MessageHistoryMessageEntry(message: message, location: nil, monthLocation: nil,
                    attributes: .init(authorIsContact: false))
                return loaded.add(entry: .MessageEntry(item, reloadAssociatedMessages: false, reloadPeers: false))
            }
            let missing = loaded.remove(index: second)
            let inserted = [add(2), add(3)]
            loaded.spacesWithRemovals.insert(space)
            _ = loaded.completeAndSample(postbox: db, clipHoles: false, keptMessageIds: [])
            let changed = loaded.updatePeers(postbox: db, updatedPeers: [peer: FixturePeer(id: peer, title: "Revised")])
            let sample = loaded.completeAndSample(postbox: db, clipHoles: false, keptMessageIds: [])
            let titles = sample.entries.map { ($0.message.peers[peer] as? FixturePeer)?.title as Any }
            let associatedTitle = sample.entries.last?.message.associatedMessages[second.id]?.peers[peer] as? FixturePeer
            let removed = loaded.remove(index: second)
            let again = loaded.remove(index: second)
            let refs = loaded.orderedEntriesBySpace[space]?.indicesForAssociatedMessageId(auditIndex(1).id)
            return [missing, inserted, changed, titles, associatedTitle?.title as Any, removed, again, refs?.count as Any]
        default: fatalError()
        }
    })
}

private func auditHistoryTransaction(_ owner: PeerId, _ operations: [MessageHistoryOperation], updatedPeer: Peer? = nil) -> PostboxTransaction {
    PostboxTransaction(currentUpdatedState: nil, currentPeerHoleOperations: [:],
        currentOperationsByPeerId: [owner: operations],
        chatListOperations: [:],
        currentUpdatedChatListInclusions: [:], currentUpdatedPeers: updatedPeer.map { [$0.id: $0] } ?? [:], currentUpdatedPeerNotificationSettings: [:],
        currentUpdatedPeerNotificationBehaviorTimestamps: [:], currentUpdatedCachedPeerData: [:],
        currentUpdatedPeerPresences: [:], currentUpdatedPeerChatListEmbeddedStates: [], currentUpdatedTotalUnreadStates: [:],
        currentUpdatedTotalUnreadSummaries: [:], alteredInitialPeerCombinedReadStates: [:],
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
        currentUpdatedMasterClientId: nil, updatedFailedMessagePeerIds: [], updatedFailedMessageIds: [],
        updatedGlobalNotificationSettings: false, updatedPeerTimeoutAttributes: false, updatedMessageThreadPeerIds: [],
        updatedPeerThreadCombinedStates: [], updatedPeerThreadsSummaries: [], updatedPeerThreadInfos: [.init(peerId: owner, threadId: 8)],
        updatedPinnedThreads: [], updatedHiddenPeerIds: false, storyGeneralStatesEvents: [], storyPeerStatesEvents: [],
        storySubscriptionsEvents: [], storyItemsEvents: [], currentStoryTopItemEvents: [], storyEvents: [], updatedTypingDrafts: [:])
}

private final class HistoryAuditMedia: Media {
    static let register: Void = declareEncodable(HistoryAuditMedia.self, f: { HistoryAuditMedia(decoder: $0) })
    let id: MediaId?
    let revision: Int32
    let peerIds: [PeerId] = []
    init(_ id: Int64, _ revision: Int32) {
        self.id = MediaId(namespace: 6, id: id)
        self.revision = revision
    }
    convenience init(decoder: PostboxDecoder) {
        self.init(decoder.decodeInt64ForKey("i", orElse: 0), decoder.decodeInt32ForKey("r", orElse: 0))
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(id!.id, forKey: "i")
        encoder.encodeInt32(revision, forKey: "r")
    }
    func isEqual(to other: Media) -> Bool { isSemanticallyEqual(to: other) && revision == (other as? HistoryAuditMedia)?.revision }
    func isSemanticallyEqual(to other: Media) -> Bool { id == other.id }
}

private let historyAuditDB: PostboxImpl = {
    let queue = Queue(name: "audit.history.fixture")
    let path = directory + "/audit-history"
    let fixture = SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: seed.messageHoles, upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
        existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags(rawValue: 1) },
        peerSummaryIsThreadBased: { peer, associated in
            ((peer as? FixturePeer)?.isForum == true || (associated as? FixturePeer)?.isForum == true, true)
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

private func auditThreadLoading(_ peer: PeerId) -> [Any] {
    let id = auditIndex(2).id
    first(historyAuditDB.transaction { tx -> Void in
        tx.updatePeersInternal([FixturePeer(id: peer, title: "Topics", isForum: true)]) { _, new in new }
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: 8, timestamp: 20, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
            authorId: peer, text: "topic", attributes: [], media: [])
        _ = tx.addMessages([message], location: .Random)
        tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: 1...Int32.max - 1)
        tx.setMessageHistoryThreadInfo(peerId: peer, threadId: 8, info: .init(data: CodableEntry(data: Data()),
            summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 2)))
    })
    return first(historyAuditDB.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        let view = MutableMessageHistoryView(postbox: db, orderStatistics: [], clipHoles: true, trackHoles: true,
            peerIds: .single(peerId: peer, threadId: nil), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [],
            anchor: .message(id), combinedReadStates: nil, transientReadStates: nil, tag: nil,
            appendMessagesFromTheSameGroup: false, namespaces: .all, count: 10, topTaggedMessages: [:],
            additionalDatas: [], includeAnchorWhileLoading: true)
        let initial = MessageHistoryView(view)
        tx.addHole(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: 2...2)
        _ = view.refreshDueToExternalTransaction(postbox: db)
        let refresh = auditHistoryTransaction(PeerId(999), [])
        let clear = view.replay(postbox: db, transaction: refresh)
        let repeated = view.replay(postbox: db, transaction: refresh)
        let peerUpdate = auditHistoryTransaction(PeerId(999), [], updatedPeer: FixturePeer(id: peer, title: "New"))
        let changed = view.replay(postbox: db, transaction: peerUpdate)
        let snapshot = MessageHistoryView(view)
        return [initial.entries.map { $0.isRead }, clear, repeated, changed, snapshot.isAnchorOnlyWhileLoading,
            snapshot.entries.map { $0.index.id.id }, snapshot.entries.map { $0.isRead }]
    })
}

private func auditAlbumReplay(_ tx: Transaction, _ db: PostboxImpl) -> [Any] {
    let owner = PeerId(9034)
    let tag = FixtureTag("ab")
    let extra: [AdditionalMessageHistoryViewDataEntry] = [.cachedPeerData(owner, AuditHistoryRef(1)), .cachedPeerDataMessages(owner, [:])]
    let view = MutableMessageHistoryView(postbox: db, orderStatistics: [], clipHoles: true, trackHoles: true,
        peerIds: .single(peerId: owner, threadId: nil), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [],
        anchor: .upperBound, combinedReadStates: nil, transientReadStates: nil, tag: .customTag(tag.tag, nil),
        appendMessagesFromTheSameGroup: true, namespaces: .all, count: 10, topTaggedMessages: [:], additionalDatas: extra)
    func index(_ n: Int32) -> MessageIndex {
        MessageIndex(id: MessageId(peerId: owner, namespace: 0, id: n), timestamp: n * 10)
    }
    let messages = [Int32(1), 2, 3].map { n -> StoreMessage in
        StoreMessage(id: index(n).id, customStableId: nil, globallyUniqueId: nil, groupingKey: n < 3 ? 99 : nil,
            threadId: nil, timestamp: index(n).timestamp, flags: [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: nil, text: "item", attributes: n == 1 ? [tag] : [], media: [])
    }
    _ = tx.addMessages(messages, location: .Random)
    var output: [Any] = []
    for n in [Int32(1), 2, 3] {
        let entry = db.messageHistoryTable.getMessage(index(n))!
        let changed = view.replay(postbox: db, transaction: auditHistoryTransaction(owner, [.InsertMessage(entry)]))
        output.append([changed, MessageHistoryView(view).entries.map { $0.index.id.id }] as [Any])
    }
    let operations: [MessageHistoryOperation] = [.Remove([(index(3), [], nil)]), .UpdateGroupInfos([:])]
    output.append(view.replay(postbox: db, transaction: auditHistoryTransaction(owner, operations)))
    return output
}
