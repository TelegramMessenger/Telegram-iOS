import Postbox
import SwiftSignalKit

public typealias EngineHistoryAdditionalData = AdditionalMessageHistoryViewData
public typealias EngineHistoryAdditionalDataEntry = AdditionalMessageHistoryViewDataEntry
public typealias EngineHistoryOrderStatistics = MessageHistoryViewOrderStatistics
public typealias EngineMessageCounterKind = MessageCounterKind

public typealias EngineMessageCounterKey = MessageCounterKey
public typealias EngineMessageCounterStats = MessageCounterStats
public typealias EngineMessageHistoryViewExternalInput = MessageHistoryViewExternalInput

public struct EngineMessageHistory {
    public enum Anchor {
        case interest
        case index(EngineMessageHistoryAnchorIndex, anchorIndex: EngineMessageHistoryAnchorIndex? = nil)
        case id(EngineMessage.Id, includeWhileLoading: Bool = false)
        case scheduled
        case quickReply(Int32)
    }

    public let view: EngineRawMessageHistoryView
    public let updateType: EngineViewUpdateType
    public let initialData: EngineInitialMessageHistoryData?

    public var messages: [EngineMessage] { self.view.entries.map { EngineMessage($0.message) } }
    public var hasEarlier: Bool { self.view.earlierId != nil }
    public var hasLater: Bool { self.view.laterId != nil }
    public var holeEarlier: Bool { self.view.holeEarlier }
    public var holeLater: Bool { self.view.holeLater }
    public var isLoading: Bool { self.view.isLoading }
    public var isLoadingEarlier: Bool { self.view.isLoadingEarlier }
    public var isAnchorOnlyWhileLoading: Bool { self.view.isAnchorOnlyWhileLoading }
    public var anchorIndex: EngineMessageHistoryAnchorIndex { self.view.anchorIndex }
    public var maxReadIndex: EngineMessage.Index? { self.view.maxReadIndex }
    public var additionalData: [EngineHistoryAdditionalDataEntry] { self.view.additionalData }

    public var readCounters: [EnginePeer.Id: EnginePeerReadCounters] {
        guard case let .peer(states)? = self.view.transientReadStates ?? self.view.fixedReadStates else {
            return [:]
        }
        return states.mapValues { EnginePeerReadCounters(state: $0, isMuted: false) }
    }
}

extension TelegramEngine.Messages {
    public func history(peerId: EnginePeer.Id, threadId: Int64? = nil, anchor: EngineMessageHistoryAnchorIndex?, count: Int, tag: EngineHistoryViewInputTag? = nil, keepingMessageIdsUnderHoles: Set<EngineMessage.Id> = []) -> Signal<EngineMessageHistory, NoError> {
        return self.history(location: .peer(peerId: peerId, threadId: threadId), anchor: anchor.map { .index($0) } ?? .interest, count: count, tag: tag, keepingMessageIdsUnderHoles: keepingMessageIdsUnderHoles)
    }

    public func history(location: EngineChatLocationInput, anchor: EngineMessageHistory.Anchor, count: Int, tag: EngineHistoryViewInputTag? = nil, trackHoles: Bool = true, clipHoles: Bool = true, ignoreRelatedChats: Bool = false, fixedCombinedReadStates: EngineMessageHistoryViewReadState? = nil, appendMessagesFromTheSameGroup: Bool = false, orderStatistics: EngineHistoryOrderStatistics = [], additionalData: [EngineHistoryAdditionalData] = [], keepingMessageIdsUnderHoles: Set<EngineMessage.Id> = []) -> Signal<EngineMessageHistory, NoError> {
        let source: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>
        switch anchor {
        case .interest:
            source = self.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(location, count: count, trackHoles: trackHoles, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, orderStatistics: orderStatistics, additionalData: additionalData)
        case let .index(index, anchorIndex):
            source = self.account.viewTracker.aroundMessageHistoryViewForLocation(location, index: index, anchorIndex: anchorIndex ?? index, count: count, trackHoles: trackHoles, clipHoles: clipHoles, ignoreRelatedChats: ignoreRelatedChats, fixedCombinedReadStates: fixedCombinedReadStates, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, orderStatistics: orderStatistics, additionalData: additionalData, keepingMessageIdsUnderHoles: keepingMessageIdsUnderHoles)
        case let .id(id, includeWhileLoading):
            source = self.account.viewTracker.aroundIdMessageHistoryViewForLocation(location, count: count, trackHoles: trackHoles, ignoreRelatedChats: ignoreRelatedChats, messageId: id, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, orderStatistics: orderStatistics, additionalData: additionalData, includeAnchorWhileLoading: includeWhileLoading)
        case .scheduled:
            source = self.account.viewTracker.scheduledMessagesViewForLocation(location, additionalData: additionalData)
        case let .quickReply(shortcutId):
            source = self.account.viewTracker.quickReplyMessagesViewForLocation(quickReplyId: shortcutId, additionalData: additionalData)
        }
        return source |> map { view, update, initial in
            EngineMessageHistory(view: view, updateType: update, initialData: initial)
        }
    }

    public func scheduledMessages(peerId: EnginePeer.Id, threadId: Int64? = nil) -> Signal<[EngineMessage], NoError> {
        return self.account.viewTracker.scheduledMessagesViewForLocation(.peer(peerId: peerId, threadId: threadId))
        |> map { view, _, _ in view.entries.map { EngineMessage($0.message) } }
    }

    public func quickReplyMessages(shortcutId: Int32) -> Signal<([EngineMessage], isHoleFill: Bool), NoError> {
        return self.account.viewTracker.quickReplyMessagesViewForLocation(quickReplyId: shortcutId)
        |> map { view, update, _ in (view.entries.map { EngineMessage($0.message) }, update == .FillHole) }
    }

    public func trackMessage(id: EngineMessage.Id) -> Signal<EngineMessage?, NoError> {
        return self.account.postbox.messageView(id) |> map { $0.message.map(EngineMessage.init) }
    }

    public func sentMessageId(peerId: EnginePeer.Id, globallyUniqueId: Int64) -> Signal<EngineMessage.Id?, NoError> {
        return trackedSentMessageId(postbox: self.account.postbox, peerId: peerId, globallyUniqueId: globallyUniqueId)
    }

    public func unsentMessageIds(peerId: EnginePeer.Id? = nil) -> Signal<Set<EngineMessage.Id>, NoError> {
        return self.account.postbox.unsentMessageIdsView() |> map { view in
            guard let peerId = peerId else { return view.ids }
            return view.ids.filter { $0.peerId == peerId }
        }
    }

    public func messagesAtIds(_ ids: [EngineMessage.Id]) -> Signal<[EngineMessage], NoError> {
        return self.account.postbox.messagesAtIds(ids) |> map { $0.map(EngineMessage.init) }
    }

    public func existingLocalMessageIds(_ ids: Set<EngineMessage.Id>) -> Signal<Set<EngineMessage.Id>, NoError> {
        return self.account.postbox.transaction { existingMessageIds(transaction: $0, ids: ids) }
    }

    public func storedMessages(peerId: EnginePeer.Id, namespace: EngineMessage.Id.Namespace, from: EngineMessage.Index, includeFrom: Bool, to: EngineMessage.Index, limit: Int) -> Signal<[EngineMessage], NoError> {
        return self.account.postbox.transaction { transaction in
            transaction.getMessages(peerId: peerId, namespace: namespace, from: from, includeFrom: includeFrom, to: to, limit: limit).map(EngineMessage.init)
        }
    }

    public func messageCounterStats(keys: Set<EngineMessageCounterKey>) -> Signal<[EngineMessageCounterKey: EngineMessageCounterStats], NoError> {
        let key = PostboxViewKey.messageCounterStats(keys: keys)
        return self.account.postbox.combinedView(keys: [key])
        |> map { ($0.views[key] as? MessageCounterStatsView)?.stats ?? [:] }
    }

    public func canStopIncomingTypingDraft(peerId: EnginePeer.Id, threadId: Int64?) -> Signal<Bool, NoError> {
        let key = PostboxViewKey.typingDrafts(PeerAndThreadId(peerId: peerId, threadId: threadId))
        return self.account.postbox.combinedView(keys: [key])
        |> map { view in
            let draft = (view.views[key] as? TypingDraftsView)?.typingDraft
            return draft?.attributes.contains { ($0 as? TypingDraftMessageAttribute)?.canStop == true } == true
        }
    }

    public func failedAlbumMessageIds(id: EngineMessage.Id, delete: Bool) -> Signal<[EngineMessage.Id], NoError> {
        return self.account.postbox.transaction { transaction in
            guard let message = transaction.getMessage(id), message.flags.contains(.Failed) else { return [] }
            let group = message.groupingKey == nil ? [message] : transaction.getMessageGroup(id) ?? [message]
            let ids = group.filter { $0.flags.contains(.Failed) }.map(\.id)
            if delete { transaction.deleteMessages(ids, forEachMedia: { _ in }) }
            return ids
        }
    }

    public func messagesInIdRange(peerId: EnginePeer.Id, namespaces: [EngineMessage.Id.Namespace], range: Range<EngineMessage.Id.Id>) -> Signal<[EngineMessage], NoError> {
        guard let bounds = storedMessageBounds(range) else { return .single([]) }
        return self.account.postbox.transaction { transaction in
            var messages: [MessageId.Id: EngineMessage] = [:]
            for namespace in namespaces {
                for id in transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: bounds, limit: 0) where messages[id.id] == nil {
                    if let message = transaction.getMessage(id) {
                        messages[id.id] = EngineMessage(message)
                    }
                }
            }
            return messages.values.sorted { $0.id.id < $1.id.id }
        }
    }

    public func unseenMessages(peerId: EnginePeer.Id, threadId: Int64? = nil, kind: EngineMessageCounterKind, after: EngineMessage.Id.Id? = nil, count: Int) -> Signal<(messages: [EngineMessage], hasMore: Bool), NoError> {
        guard count > 0, MessageCounterKind.all.contains(kind), let start = unseenMessageStart(after: after) else { return .single(([], false)) }
        let counter = MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)
        let key = PostboxViewKey.messageCounterStats(keys: [counter])
        let postbox = self.account.postbox
        return postbox.combinedView(keys: [key]) |> mapToSignal { _ in
            postbox.transaction { transaction in
                let ids = transaction.getMessageCounterMembers(counter, from: start, limit: min(count, Int(Int32.max) - 1) + 1)
                let messages = ids.prefix(count).compactMap { id in
                    transaction.getMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)).map(EngineMessage.init)
                }
                return (messages, ids.count > count)
            }
        }
    }

    public func deleteLocalMessages(ids: [EngineMessage.Id]) -> Signal<Never, NoError> {
        return self.account.postbox.transaction { transaction in
            self.deleteMessages(transaction: transaction, ids: ids)
        } |> ignoreValues
    }

    public func clearScheduledMessages(peerId: EnginePeer.Id, threadId: Int64?) -> Signal<Void, NoError> {
        guard let threadId = threadId else {
            return self.clearHistoryInteractively(peerId: peerId, threadId: nil, type: .scheduledMessages)
        }
        return self.account.postbox.transaction { transaction -> [MessageId] in
            var ids: [MessageId] = []
            for namespace in Namespaces.Message.allScheduled {
                transaction.withAllMessages(peerId: peerId, namespace: namespace) { message in
                    if message.threadId == threadId {
                        ids.append(message.id)
                    }
                    return true
                }
            }
            return ids
        } |> mapToSignal { self.deleteMessagesInteractively(messageIds: $0, type: .forLocalPeer) }
    }
}

func existingMessageIds(transaction: Transaction, ids: Set<EngineMessage.Id>) -> Set<EngineMessage.Id> {
    return ids.filter(transaction.messageExists(id:))
}

func trackedSentMessageId(postbox: Postbox, peerId: EnginePeer.Id, globallyUniqueId: Int64) -> Signal<EngineMessage.Id?, NoError> {
    return postbox.unsentMessageIdsView()
    |> mapToSignal { _ in
        postbox.transaction { $0.messageIdForGloballyUniqueMessageId(peerId: peerId, id: globallyUniqueId) }
    }
    |> distinctUntilChanged
    |> mapToSignal { id -> Signal<EngineMessage.Id?, NoError> in
        guard let id = id else { return .single(nil) }
        return postbox.messageView(id) |> map { view -> EngineMessage.Id? in
            guard let message = view.message, message.globallyUniqueId == globallyUniqueId, message.id.namespace == Namespaces.Message.Cloud else { return nil }
            return message.id
        }
    }
    |> distinctUntilChanged
}

func storedMessageBounds(_ range: Range<Int32>) -> ClosedRange<Int32>? {
    let start = max(0, range.lowerBound)
    return start < range.upperBound ? start ... (range.upperBound - 1) : nil
}

func unseenMessageStart(after cursor: Int32?) -> Int32? {
    return cursor == .max ? nil : (cursor ?? 0) + 1
}
