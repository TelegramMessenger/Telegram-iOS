import Foundation
@testable import Postbox

private let lastHistoryPeer = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(519))
private func lastHistoryId(_ value: Int32) -> MessageId { MessageId(peerId: lastHistoryPeer, namespace: 0, id: value) }
private func lastHistoryIndex(_ value: Int32) -> MessageIndex { MessageIndex(id: lastHistoryId(value), timestamp: value * 10) }

private final class LastHistoryReply: MessageAttribute {
    static let register: Void = declareEncodable(LastHistoryReply.self, f: LastHistoryReply.init(decoder:))
    var associatedMessageIds: [MessageId] { [lastHistoryId(77)] }
    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
}

private func lastHistoryTransaction(_ operations: [MessageHistoryOperation] = [],
    holes: [MessageHistoryIndexHoleOperationKey: [MessageHistoryIndexHoleOperation]] = [:], isolated: Int? = nil) -> PostboxTransaction {
    PostboxTransaction(currentUpdatedState: nil, currentPeerHoleOperations: holes,
        currentOperationsByPeerId: isolated == nil ? [lastHistoryPeer: operations] : [:],
        chatListOperations: isolated == nil ? [.root: [.InsertHole(ChatListHole(index: lastHistoryIndex(22)))]] : [:],
        currentUpdatedChatListInclusions: [:], currentUpdatedPeers: [:], currentUpdatedPeerNotificationSettings: [:],
        currentUpdatedPeerNotificationBehaviorTimestamps: [:], currentUpdatedCachedPeerData: [:],
        currentUpdatedPeerPresences: [:], currentUpdatedPeerChatListEmbeddedStates: [], currentUpdatedTotalUnreadStates: [:],
        currentUpdatedTotalUnreadSummaries: [:], alteredInitialPeerCombinedReadStates: isolated == 3 ? [lastHistoryPeer: CombinedPeerReadState(states: [])] : [:],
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
        updatedPeerThreadCombinedStates: [], updatedPeerThreadsSummaries: isolated == 1 ? [lastHistoryPeer] : [], updatedPeerThreadInfos: isolated == 2 ? [.init(peerId: lastHistoryPeer, threadId: 8)] : [],
        updatedPinnedThreads: [], updatedHiddenPeerIds: false, storyGeneralStatesEvents: [], storyPeerStatesEvents: [],
        storySubscriptionsEvents: [], storyItemsEvents: [], currentStoryTopItemEvents: isolated == 4 ? [.replace(peerId: lastHistoryPeer)] : [], storyEvents: [], updatedTypingDrafts: [:])
}

private func lastHistoryView(_ db: PostboxImpl, _ input: MessageHistoryViewInput,
    anchor: HistoryViewInputAnchor = .upperBound, tag: HistoryViewInputTag? = nil,
    extra: [AdditionalMessageHistoryViewDataEntry] = [], reads: MessageHistoryViewReadState? = nil) -> MutableMessageHistoryView {
    MutableMessageHistoryView(postbox: db, orderStatistics: [], clipHoles: true, trackHoles: true,
        peerIds: input, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], anchor: anchor,
        combinedReadStates: reads, transientReadStates: reads, tag: tag, appendMessagesFromTheSameGroup: false,
        namespaces: .all, count: 10, topTaggedMessages: [:], additionalDatas: extra)
}

private func lastHistoryReplay(_ db: PostboxImpl, _ actions: [[Any]]) -> [Any] {
    let peer = lastHistoryPeer
    let album = db.getMessageGroup(at: lastHistoryId(1))!
    let extra: [AdditionalMessageHistoryViewDataEntry] = [.message(lastHistoryId(1), album),
        .totalUnreadState(.init(absoluteCounters: [:], filteredCounters: [:])), .peerNotificationSettings(nil)]
    let history = lastHistoryView(db, .single(peerId: peer, threadId: nil), tag: .tag(MessageTags(rawValue: 4)), extra: extra)
    let group = MutableMessageGroupView(postbox: db, id: lastHistoryId(1))
    let single = MutableMessageGroupView(postbox: db, id: lastHistoryId(3))
    let saved = MutableMessageHistorySavedMessagesIndexView(postbox: db, peerId: peer)
    let batch = MutableMessagesView(postbox: db, ids: [lastHistoryId(2)])
    let current = MutableMessageView(messageId: lastHistoryId(2), message: db.getMessage(lastHistoryId(2)))
    let stats = MutableMessageHistorySavedMessagesStatsView(postbox: db, peerId: peer)
    let deleted = MutableDeletedMessagesView(peerId: peer)
    let refreshed = [stats.refreshDueToExternalTransaction(postbox: db), deleted.refreshDueToExternalTransaction(postbox: db)]
    let summary = MessageHistorySavedMessagesStatsView(stats)
    var output: [Any] = [album.map { $0.id.id }, refreshed, summary.count, summary.isLoading]
    for action in actions {
        let index = lastHistoryIndex(action[1] as! Int32)
        let op: MessageHistoryOperation
        switch action[0] as! String {
        case "put": op = .InsertMessage(db.messageHistoryTable.getMessage(index)!)
        case "drop": op = .Remove([(index, [], 8)])
        case "media": op = .UpdateEmbeddedMedia(index, db.messageHistoryTable.getMessage(index)!.embeddedMediaData)
        case "time": op = .UpdateTimestamp(index, index.timestamp + 1)
        case "group": op = .UpdateGroupInfos([index.id: MessageGroupInfo(stableId: 22)])
        case "read": op = .UpdateReadState(peer, CombinedPeerReadState(states: []))
        default: fatalError()
        }
        let transaction = lastHistoryTransaction([op])
        let views: [MutablePostboxView] = [group, single, batch, saved, history]
        var changes = views.map { $0.replay(postbox: db, transaction: transaction) }
        changes.append(current.replay(postbox: db, operations: [op], updatedMedia: [:]))
        output.append(changes)
    }
    return output
}

private func lastHistoryLoading(_ db: PostboxImpl) -> [Any] {
    let peer = lastHistoryPeer
    let tag = MessageTags(rawValue: 4)
    let custom = MemoryBuffer(data: Data([0xab]))
    let input = MessageHistoryViewInput.single(peerId: peer, threadId: nil)
    let pairs: [(HistoryViewInputTag, MessageHistoryHoleOperationSpace)] = [
        (.tag(tag), .tag(tag)), (.customTag(custom, tag), .customTag(custom, tag))]
    return pairs.map { item -> [Any] in
        let view = lastHistoryView(db, input, anchor: .message(lastHistoryId(2)), tag: item.0)
        func key(_ space: MessageHistoryHoleOperationSpace) -> MessageHistoryIndexHoleOperationKey {
            .init(peerId: peer, namespace: 0, threadId: nil, space: space)
        }
        var result: [Any] = [MessageHistoryView(view).isLoading]
        let steps: [(MessageHistoryHoleOperationSpace, MessageHistoryIndexHoleOperation)] = [
            (.everywhere, .remove(1...3)), (item.1, .insert(2...2)), (item.1, .remove(1...Int32.max - 1))]
        for step in steps {
            let tx = lastHistoryTransaction(holes: [key(step.0): [step.1]])
            let changed = view.replay(postbox: db, transaction: tx)
            result.append([changed, MessageHistoryView(view).isLoading])
        }
        return result
    }
}

private func lastHistoryReplies(_ db: PostboxImpl, _ actions: [[Any]]) -> [Any] {
    let space = PeerIdAndNamespace(peerId: lastHistoryPeer, namespace: 0)
    let state = HistoryViewLoadedState(anchor: .index(lastHistoryIndex(2)), tag: nil, appendMessagesFromTheSameGroup: false,
        namespaces: .all, statistics: [], ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], halfLimit: 8,
        locations: .single(peerId: lastHistoryPeer, threadId: 8), postbox: db, holes: .init(holesBySpace: [:]))
    var entries = state.orderedEntriesBySpace[space]!
    return actions.map { action -> Any in
        let n = action[0] as! Int32
        let entry: MutableMessageHistoryEntry
        if action[1] as! Bool {
            let message = db.getMessage(lastHistoryId(n))!
            entry = .MessageEntry(.init(message: message, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)),
                reloadAssociatedMessages: false, reloadPeers: false)
        } else {
            entry = .IntermediateMessageEntry(db.messageHistoryTable.getMessage(lastHistoryIndex(n))!, nil, nil)
        }
        if n <= 2 { entries.setLowerOrAtAnchorAtArrayIndex(Int(n - 1), to: entry) }
        else { entries.setHigherThanAnchorAtArrayIndex(Int(n - 3), to: entry) }
        return entries.indicesForAssociatedMessageId(lastHistoryId(77))?.map { $0.id.id }.sorted() as Any
    }
}

private func lastHistoryInputs(_ db: PostboxImpl) -> [Any] {
    let peer = lastHistoryPeer
    let thread = MessageHistoryViewExternalInput(content: .thread(peerId: peer, id: 8, holes: [:]),
        maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil)
    let list = MessageHistoryViewExternalInput(content: .messages(indices: [lastHistoryIndex(2)], holes: [:], userId: nil),
        maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil)
    let inputs: [MessageHistoryViewInput] = [.single(peerId: peer, threadId: nil), .associated(peer, nil), .external(thread), .external(list)]
    let state = PeerReadState.idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 3, count: 3, markedUnread: false)
    let reads = MessageHistoryViewReadState.peer([peer: .init(states: [(0, state), (1, state)])])
    return inputs.map { input -> [Any] in
        let mutable = lastHistoryView(db, input, anchor: .message(lastHistoryId(2)), reads: reads)
        let changed = mutable.replay(postbox: db, transaction: lastHistoryTransaction())
        let view = MessageHistoryView(mutable)
        return [changed, view.isAddedToChatList, view.entries.map { $0.index.id.id },
            view.maxReadIndex?.id.id as Any, view.maxReadIndex?.timestamp as Any]
    }
}

func historylastProbe(_ op: [Any]) -> [Any] {
    let mode = op[1] as! String
    let peer = lastHistoryPeer
    if mode == "isolated" {
        let kept = seed.messageCounterKeptKinds(peer, nil, 8)
        let reply = LastHistoryReply()
        let (attributes, media) = seed.messageCounterKeptOutVersion(kept, [reply], [])
        let summary = first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            let view = MutableMessageHistoryTagSummaryView(postbox: db, tag: .init(rawValue: 2), peerId: peer, threadId: nil, namespace: 0, customTag: nil)
            let changed = view.refreshDueToExternalTransaction(postbox: db)
            return [changed, (view.immutableView() as! MessageHistoryTagSummaryView).count == nil]
        })
        return [summary, (0...4).map { lastHistoryTransaction(isolated: $0).isEmpty }, kept.rawValue,
            attributes.count, (attributes.first as? LastHistoryReply) === reply, media.count]
    }
    _ = LastHistoryReply.register
    first(box.transaction { tx -> Void in
        let messages = (1...3).map { i -> StoreMessage in
            let n = Int32(i)
            return StoreMessage(id: lastHistoryId(n), customStableId: nil, globallyUniqueId: nil,
                groupingKey: n < 3 ? 99 : nil, threadId: 8, timestamp: n * 10, flags: [.Incoming], tags: [],
                globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "m\(n)",
                attributes: mode == "replies" ? [LastHistoryReply()] : [], media: [])
        }
        _ = tx.addMessages(messages, location: .Random)
        tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: 1...Int32.max - 1)
        if mode == "loading" {
            let tag = MessageTags(rawValue: 4)
            tx.addHole(peerId: peer, threadId: nil, namespace: 0, space: .tag(tag), range: 1...3)
            tx.addHole(peerId: peer, threadId: nil, namespace: 0, space: .customTag(MemoryBuffer(data: Data([0xab])), tag), range: 1...3)
        }
        if mode == "replay" {
            let info = StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: .init(
                totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
            tx.setMessageHistoryThreadInfo(peerId: peer, threadId: 8, info: info)
            tx.setPeerThreadCombinedState(peerId: peer, state: .init(data: CodableEntry(data: Data()),
                validIndexBoundary: .init(timestamp: 0, threadId: 8, messageId: 1)))
        }
    })
    return first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        switch mode {
        case "replay": return lastHistoryReplay(db, op[2] as! [[Any]])
        case "loading": return lastHistoryLoading(db)
        case "replies": return lastHistoryReplies(db, op[2] as! [[Any]])
        case "inputs": return lastHistoryInputs(db)
        default: fatalError()
        }
    })
}

func emptySavedReplay(_ db: PostboxImpl) -> Bool {
    let view = MutableMessageHistorySavedMessagesIndexView(postbox: db, peerId: lastHistoryPeer)
    return view.replay(postbox: db, transaction: lastHistoryTransaction([.Remove([(lastHistoryIndex(1), [], nil)])]))
}
