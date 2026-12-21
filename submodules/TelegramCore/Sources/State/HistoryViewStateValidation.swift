import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


private final class HistoryStateValidationBatch {
    private let disposable: Disposable
    let invalidatedState: HistoryState?
    
    var cancelledMessageIds = Set<MessageId>()
    
    init(disposable: Disposable, invalidatedState: HistoryState? = nil) {
        self.disposable = disposable
        self.invalidatedState = invalidatedState
    }
    
    deinit {
        self.disposable.dispose()
    }
}

private final class HistoryStateValidationContext {
    var batchReferences: [MessageId: HistoryStateValidationBatch] = [:]
    var batch: HistoryStateValidationBatch?
    /// A channel's posts whose batch completed: when, and how many batches in a row. A post the next emission still has
    /// to validate was not settled by it (a failed or impossible confirmation, an answer too old to store), and is asked
    /// again only after `historyValidationRetryDelay` (M5's decision 0 as approved, the final review's M-3). A post the
    /// view no longer has to validate is forgotten. (A thread's batches keep their references while the view lives, so
    /// they are never sent again.)
    var completed: [MessageId: (at: Double, batches: Int)] = [:]

    func isBackingOff(_ id: MessageId, now: Double) -> Bool {
        guard let completed = self.completed[id] else {
            return false
        }
        return now < completed.at + historyValidationRetryDelay(batches: completed.batches)
    }

    func batchCompleted(_ ids: [MessageId], now: Double) {
        for id in ids {
            self.completed[id] = (at: now, batches: (self.completed[id]?.batches ?? 0) + 1)
        }
    }
}

/// The wait before a channel post a completed batch left to validate is asked again: 1 s after the first, doubling, at
/// most 60 s.
func historyValidationRetryDelay(batches: Int) -> Double {
    return min(60.0, pow(2.0, Double(max(0, batches - 1))))
}

private enum HistoryState {
    case channel(PeerId, ChannelState)
    case scheduledMessages(PeerId)
    case quickReplyMessages(PeerId, Int32)
    
    var hasInvalidationIndex: Bool {
        switch self {
        case let .channel(_, state):
            return state.invalidatedPts != nil
        case .scheduledMessages:
            return false
        case .quickReplyMessages:
            return false
        }
    }
    
    func isMessageValid(_ message: Message) -> Bool {
        switch self {
        case let .channel(_, state):
            if let invalidatedPts = state.invalidatedPts {
                var messagePts: Int32?
                inner: for attribute in message.attributes {
                    if let attribute = attribute as? ChannelMessageStateVersionAttribute {
                        messagePts = attribute.pts
                        break inner
                    }
                }
                
                var requiresValidation = false
                if let messagePts = messagePts {
                    if messagePts < invalidatedPts {
                        requiresValidation = true
                    }
                } else {
                    requiresValidation = true
                }
            
                return !requiresValidation
            } else {
                return true
            }
        case .scheduledMessages:
            return false
        case .quickReplyMessages:
            return false
        }
    }
    
    func matchesPeerId(_ peerId: PeerId) -> Bool {
        switch self {
        case let .channel(statePeerId, _):
            return statePeerId == peerId
        case let .scheduledMessages(statePeerId):
            return statePeerId == peerId
        case let .quickReplyMessages(statePeerId, _):
            return statePeerId == peerId
        }
    }
}

/// Whether a view's stored posts below its channel's `invalidatedPts` are revalidated, by its tag: the main history (no
/// tag) and every single tag with a search filter (`messageFilterForTagMask`), so every shared-media tab; not live
/// locations (no filter: their own refetch re-asks them while shown), a union of tags or a custom tag. The model's
/// `Space.validated` (`SyncCore/Model/HistoryWorld.lean`, phase C4j). The cost, a search per tab and run on a chat's first
/// open after a gap: `TagTabRevalidationCostTests`.
func historyViewRevalidates(_ tag: HistoryViewInputTag?) -> Bool {
    guard let tag else {
        return true
    }
    guard case let .tag(value) = tag else {
        return false
    }
    return messageFilterForTagMask(value) != nil
}

private func slicedForValidationMessages(_ messages: [MessageId]) -> [[MessageId]] {
    let block = 64
    
    if messages.count <= block {
        return [messages]
    } else {
        var result: [[MessageId]] = []
        var offset = 0
        while offset < messages.count {
            result.append(Array(messages[offset ..< min(offset + block, messages.count)]))
            offset += block
        }
        return result
    }
}

final class HistoryViewStateValidationContexts {
    private let queue: Queue
    private let postbox: Postbox
    private let network: Network
    private let accountPeerId: PeerId
    /// The state manager when it is on the core path: channel views' batches go to its history machine (M5b).
    private let stateManager: AccountStateManager?
    
    private var contexts: [Int32: HistoryStateValidationContext] = [:]
    /// The batches each view last handed to the machine (core path).
    private var coreValidations: [Int32: [SyncCoreHistoryValidation]] = [:]
    
    private var previousPeerValidationTimestamps: [PeerId: Double] = [:]
    
    init(queue: Queue, postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager? = nil) {
        self.queue = queue
        self.postbox = postbox
        self.network = network
        self.accountPeerId = accountPeerId
        self.stateManager = stateManager.flatMap { $0.usesLeanSyncCore ? $0 : nil }
    }
    
    /// On the core path (M5b's decision 3), a channel view's batches go to the history machine instead
    /// (`showHistoryValidations`), which validates them as fills of the validation source; scheduled and quick-reply
    /// views stay here. Whether the view was a channel's history, then validated by the machine only.
    private func showCoreValidations(id: Int32, view: MessageHistoryView?, location: ChatLocationInput?, stateManager: AccountStateManager) -> Bool {
        var handled = false
        var batches: [SyncCoreHistoryValidation] = []
        if let view, !view.namespaces.contains(Namespaces.Message.ScheduledCloud), !view.namespaces.contains(Namespaces.Message.QuickReplyCloud) {
            handled = true
            batches = syncCoreHistoryValidationBatches(view: view, location: location, previous: self.coreValidations[id] ?? [])
        }
        if (self.coreValidations[id] ?? []) != batches {
            if batches.isEmpty {
                self.coreValidations.removeValue(forKey: id)
            } else {
                self.coreValidations[id] = batches
            }
            stateManager.showHistoryValidations(view: id, batches: batches)
        }
        return handled
    }
    
    func updateView(id: Int32, view: MessageHistoryView?, location: ChatLocationInput?) {
        assert(self.queue.isCurrent())
        
        if let stateManager = self.stateManager, self.showCoreValidations(id: id, view: view, location: location, stateManager: stateManager) {
            return
        }
        
        guard let view else {
            if self.contexts[id] != nil {
                self.contexts.removeValue(forKey: id)
            }
            return
        }
        if case .customTag = view.tag {
            if self.contexts[id] != nil {
                self.contexts.removeValue(forKey: id)
            }
            return
        }
        if view.isAnchorOnlyWhileLoading {
            // The view carries only its anchor while the hole around it is filled, and the fill re-stores
            // that message from the server; validating it now would add a second request beside the fill.
            if self.contexts[id] != nil {
                self.contexts.removeValue(forKey: id)
            }
            return
        }
        
        guard historyViewRevalidates(view.tag) else {
            if self.contexts[id] != nil {
                self.contexts.removeValue(forKey: id)
            }
            return
        }
        
        var historyState: HistoryState?
        for entry in view.additionalData {
            if case let .peerChatState(peerId, chatState) = entry {
                if let chatState = chatState as? ChannelState {
                    historyState = .channel(peerId, chatState)
                }
                break
            }
        }
        
        if let location = location, let peerId = location.peerId, let threadId = location.threadId, let historyState = historyState, historyState.hasInvalidationIndex {
            var rangesToInvalidate: [[MessageId]] = []
            let addToRange: (MessageId, inout [[MessageId]]) -> Void = { id, ranges in
                if ranges.isEmpty {
                    ranges = [[id]]
                } else {
                    ranges[ranges.count - 1].append(id)
                }
            }
            
            let addRangeBreak: (inout [[MessageId]]) -> Void = { ranges in
                if ranges.last?.count != 0 {
                    ranges.append([])
                }
            }
            
            for entry in view.entries {
                if historyState.matchesPeerId(entry.message.id.peerId) && entry.message.id.namespace == Namespaces.Message.Cloud {
                    if case let .tag(tag) = view.tag {
                        if !entry.message.tags.contains(tag) {
                            continue
                        }
                    }
                    if !historyState.isMessageValid(entry.message) {
                        addToRange(entry.message.id, &rangesToInvalidate)
                    } else {
                        addRangeBreak(&rangesToInvalidate)
                    }
                }
            }
            
            if !rangesToInvalidate.isEmpty && rangesToInvalidate[rangesToInvalidate.count - 1].isEmpty {
                rangesToInvalidate.removeLast()
            }
            
            var invalidatedMessageIds = Set<MessageId>()
            
            if !rangesToInvalidate.isEmpty {
                let context: HistoryStateValidationContext
                if let current = self.contexts[id] {
                    context = current
                } else {
                    context = HistoryStateValidationContext()
                    self.contexts[id] = context
                }
                
                var addedRanges: [[MessageId]] = []
                let now = CFAbsoluteTimeGetCurrent()
                for messages in rangesToInvalidate {
                    for id in messages {
                        invalidatedMessageIds.insert(id)
                        
                        if context.batchReferences[id] != nil || context.isBackingOff(id, now: now) {
                            addRangeBreak(&addedRanges)
                        } else {
                            addToRange(id, &addedRanges)
                        }
                    }
                    addRangeBreak(&addedRanges)
                }
                
                if !addedRanges.isEmpty && addedRanges[addedRanges.count - 1].isEmpty {
                    addedRanges.removeLast()
                }
                
                for rangeMessages in addedRanges {
                    for messages in slicedForValidationMessages(rangeMessages) {
                        let disposable = MetaDisposable()
                        let batch = HistoryStateValidationBatch(disposable: disposable, invalidatedState: historyState)
                        for messageId in messages {
                            context.batchReferences[messageId] = batch
                        }
                        
                        var tag: MessageTags?
                        if case let .tag(value) = view.tag {
                            tag = value
                        }
                        
                        disposable.set((validateReplyThreadMessagesBatch(postbox: self.postbox, network: self.network, accountPeerId: self.accountPeerId, peerId: peerId, threadMessageId: Int32(clamping: threadId), tag: tag, messageIds: messages)
                        |> deliverOn(self.queue)).start(completed: { [weak self, weak batch] in
                            if let strongSelf = self, let context = strongSelf.contexts[id], let batch = batch {
                                var completedMessageIds: [MessageId] = []
                                for (messageId, messageBatch) in context.batchReferences {
                                    if messageBatch === batch {
                                        completedMessageIds.append(messageId)
                                    }
                                }
                                /*for messageId in completedMessageIds {
                                    context.batchReferences.removeValue(forKey: messageId)
                                }*/
                            }
                        }))
                    }
                }
            }
            
            if let context = self.contexts[id] {
                var removeIds: [MessageId] = []
                
                for batchMessageId in context.batchReferences.keys {
                    if !invalidatedMessageIds.contains(batchMessageId) {
                        removeIds.append(batchMessageId)
                    }
                }
                
                for messageId in removeIds {
                    context.batchReferences.removeValue(forKey: messageId)
                }
                for messageId in Array(context.completed.keys) where !invalidatedMessageIds.contains(messageId) {
                    context.completed.removeValue(forKey: messageId)
                }
            }
        } else if let historyState = historyState, historyState.hasInvalidationIndex {
            var rangesToInvalidate: [[MessageId]] = []
            let addToRange: (MessageId, inout [[MessageId]]) -> Void = { id, ranges in
                if ranges.isEmpty {
                    ranges = [[id]]
                } else {
                    ranges[ranges.count - 1].append(id)
                }
            }
            
            let addRangeBreak: (inout [[MessageId]]) -> Void = { ranges in
                if ranges.last?.count != 0 {
                    ranges.append([])
                }
            }
            
            for entry in view.entries {
                if historyState.matchesPeerId(entry.message.id.peerId) && entry.message.id.namespace == Namespaces.Message.Cloud {
                    if case let .tag(tag) = view.tag {
                        if !entry.message.tags.contains(tag) {
                            continue
                        }
                    }
                    if !historyState.isMessageValid(entry.message) {
                        addToRange(entry.message.id, &rangesToInvalidate)
                    } else {
                        addRangeBreak(&rangesToInvalidate)
                    }
                }
            }
            
            if !rangesToInvalidate.isEmpty && rangesToInvalidate[rangesToInvalidate.count - 1].isEmpty {
                rangesToInvalidate.removeLast()
            }
            
            var invalidatedMessageIds = Set<MessageId>()
            
            if !rangesToInvalidate.isEmpty {
                let context: HistoryStateValidationContext
                if let current = self.contexts[id] {
                    context = current
                } else {
                    context = HistoryStateValidationContext()
                    self.contexts[id] = context
                }
                
                var addedRanges: [[MessageId]] = []
                let now = CFAbsoluteTimeGetCurrent()
                for messages in rangesToInvalidate {
                    for id in messages {
                        invalidatedMessageIds.insert(id)
                        
                        if context.batchReferences[id] != nil || context.isBackingOff(id, now: now) {
                            addRangeBreak(&addedRanges)
                        } else {
                            addToRange(id, &addedRanges)
                        }
                    }
                    addRangeBreak(&addedRanges)
                }
                
                if !addedRanges.isEmpty && addedRanges[addedRanges.count - 1].isEmpty {
                    addedRanges.removeLast()
                }
                
                for rangeMessages in addedRanges {
                    for messages in slicedForValidationMessages(rangeMessages) {
                        let disposable = MetaDisposable()
                        let batch = HistoryStateValidationBatch(disposable: disposable, invalidatedState: historyState)
                        for messageId in messages {
                            context.batchReferences[messageId] = batch
                        }
                        
                        var tag: MessageTags?
                        if case let .tag(value) = view.tag {
                            tag = value
                        }
                        
                        disposable.set((validateChannelMessagesBatch(postbox: self.postbox, network: self.network, accountPeerId: self.accountPeerId, tag: tag, messageIds: messages, historyState: historyState)
                        |> deliverOn(self.queue)).start(completed: { [weak self, weak batch] in
                            if let strongSelf = self, let context = strongSelf.contexts[id], let batch = batch {
                                var completedMessageIds: [MessageId] = []
                                for (messageId, messageBatch) in context.batchReferences {
                                    if messageBatch === batch {
                                        completedMessageIds.append(messageId)
                                    }
                                }
                                for messageId in completedMessageIds {
                                    context.batchReferences.removeValue(forKey: messageId)
                                }
                                context.batchCompleted(completedMessageIds, now: CFAbsoluteTimeGetCurrent())
                            }
                        }))
                    }
                }
            }
            
            if let context = self.contexts[id] {
                var removeIds: [MessageId] = []
                
                for batchMessageId in context.batchReferences.keys {
                    if !invalidatedMessageIds.contains(batchMessageId) {
                        removeIds.append(batchMessageId)
                    }
                }
                
                for messageId in removeIds {
                    context.batchReferences.removeValue(forKey: messageId)
                }
                for messageId in Array(context.completed.keys) where !invalidatedMessageIds.contains(messageId) {
                    context.completed.removeValue(forKey: messageId)
                }
            }
        } else if view.namespaces.contains(Namespaces.Message.ScheduledCloud) {
            if let _ = self.contexts[id] {
            } else if let location = location, case let .peer(peerId, _) = location {
                let timestamp = self.network.context.globalTime()
                if let previousTimestamp = self.previousPeerValidationTimestamps[peerId], timestamp < previousTimestamp + 60  {
                } else {
                    self.previousPeerValidationTimestamps[peerId] = timestamp
                    
                    let context = HistoryStateValidationContext()
                    self.contexts[id] = context
            
                    let disposable = MetaDisposable()
                    let batch = HistoryStateValidationBatch(disposable: disposable)
                    context.batch = batch
                    
                    let messages: [Message] = view.entries.map { $0.message }.filter { $0.id.namespace == Namespaces.Message.ScheduledCloud }
                
                    disposable.set((validateScheduledMessagesBatch(postbox: self.postbox, network: self.network, accountPeerId: peerId, tag: nil, messages: messages, historyState: .scheduledMessages(peerId))
                    |> deliverOn(self.queue)).start(completed: { [weak self] in
                        if let strongSelf = self, let context = strongSelf.contexts[id] {
                            context.batch = nil
                        }
                    }))
                }
            }
        } else if view.namespaces.contains(Namespaces.Message.QuickReplyCloud) {
            if let _ = self.contexts[id] {
            } else if let location = location, case let .peer(peerId, threadId) = location {
                guard let threadId else {
                    return
                }
                
                let timestamp = self.network.context.globalTime()
                if let previousTimestamp = self.previousPeerValidationTimestamps[peerId], timestamp < previousTimestamp + 60  {
                } else {
                    self.previousPeerValidationTimestamps[peerId] = timestamp
                    
                    let context = HistoryStateValidationContext()
                    self.contexts[id] = context
            
                    let disposable = MetaDisposable()
                    let batch = HistoryStateValidationBatch(disposable: disposable)
                    context.batch = batch
                    
                    let messages: [Message] = view.entries.map { $0.message }.filter { $0.id.namespace == Namespaces.Message.QuickReplyCloud }
                
                    disposable.set((validateQuickReplyMessagesBatch(postbox: self.postbox, network: self.network, accountPeerId: peerId, tag: nil, messages: messages, historyState: .quickReplyMessages(peerId, Int32(clamping: threadId)))
                    |> deliverOn(self.queue)).start(completed: { [weak self] in
                        if let strongSelf = self, let context = strongSelf.contexts[id] {
                            context.batch = nil
                        }
                    }))
                }
            }
        }
    }
}

private func hashForScheduledMessages(_ messages: [Message]) -> Int64 {
    var acc: UInt64 = 0
    
    let sorted = messages.sorted(by: { $0.timestamp > $1.timestamp })
    
    for message in sorted {
        combineInt64Hash(&acc, with: UInt64(message.id.id))

        var editTimestamp: Int32 = 0
        inner: for attribute in message.attributes {
            if let attribute = attribute as? EditedMessageAttribute {
                editTimestamp = attribute.date
                break inner
            }
        }
        combineInt64Hash(&acc, with: UInt64(editTimestamp))
        combineInt64Hash(&acc, with: UInt64(message.timestamp))
    }
    return finalizeInt64Hash(acc)
}

public func combineInt64Hash(_ acc: inout UInt64, with value: UInt64) {
    acc ^= (acc >> 21)
    acc ^= (acc << 35)
    acc ^= (acc >> 4)
    acc = acc &+ value
}

public func combineInt64Hash(_ acc: inout UInt64, with peerId: PeerId) {
    let value = UInt64(bitPattern: peerId.id._internalGetInt64Value())
    combineInt64Hash(&acc, with: value)
}

public func finalizeInt64Hash(_ acc: UInt64) -> Int64 {
    return Int64(bitPattern: acc)
}

private func hashForMessages(_ messages: [Message], withChannelIds: Bool) -> Int64 {
    var acc: UInt64 = 0
    
    let sorted = messages.sorted(by: { $0.index > $1.index })
    
    for message in sorted {
        if withChannelIds {
            combineInt64Hash(&acc, with: message.id.peerId)
        }

        combineInt64Hash(&acc, with: UInt64(message.id.id))

        var timestamp = message.timestamp
        inner: for attribute in message.attributes {
            if let attribute = attribute as? EditedMessageAttribute {
                timestamp = attribute.date
                break inner
            }
        }
        if message.tags.contains(.pinned) {
            combineInt64Hash(&acc, with: UInt64(1))
        }
        combineInt64Hash(&acc, with: UInt64(timestamp))
    }
    return finalizeInt64Hash(acc)
}

private func hashForMessages(_ messages: [StoreMessage], withChannelIds: Bool) -> Int64 {
    var acc: UInt64 = 0
    
    for message in messages {
        if case let .Id(id) = message.id {
            if withChannelIds {
                combineInt64Hash(&acc, with: id.peerId)
            }
            combineInt64Hash(&acc, with: UInt64(id.id))
            var timestamp = message.timestamp
            inner: for attribute in message.attributes {
                if let attribute = attribute as? EditedMessageAttribute {
                    timestamp = attribute.date
                    break inner
                }
            }
            combineInt64Hash(&acc, with: UInt64(timestamp))
        }
    }
    return finalizeInt64Hash(acc)
}

private enum ValidatedMessages {
    case notModified
    case messages(Peer, [Api.Message], [Api.Chat], [Api.User], Int32?)
}

/// Asked again while another process moves the channel's feed with the answer on its way (`ForeignFeedMark`).
private func validateChannelMessagesBatch(postbox: Postbox, network: Network, accountPeerId: PeerId, tag: MessageTags?, messageIds: [MessageId], historyState: HistoryState) -> Signal<Void, NoError> {
    return askingAgainWhenAnotherProcessMovesTheFeed(describe: {
        return "HistoryValidation: \(messageIds)"
    }, { moved in
        return validateChannelMessagesBatchAttempt(postbox: postbox, network: network, accountPeerId: accountPeerId, tag: tag, messageIds: messageIds, historyState: historyState, movedByAnotherProcess: moved)
    })
}

private func validateChannelMessagesBatchAttempt(postbox: Postbox, network: Network, accountPeerId: PeerId, tag: MessageTags?, messageIds: [MessageId], historyState: HistoryState, movedByAnotherProcess: @escaping () -> Void) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var previousMessages: [Message] = []
        var previous: [MessageId: Message] = [:]
        for messageId in messageIds {
            if let message = transaction.getMessage(messageId) {
                previousMessages.append(message)
                previous[message.id] = message
            }
        }
        
        var signal: Signal<ValidatedMessages, MTRpcError>
        switch historyState {
            case let .channel(peerId, _):
                let hash = hashForMessages(previousMessages, withChannelIds: false)
                Logger.shared.log("HistoryValidation", "validate batch for \(peerId): \(previousMessages.map({ $0.id }))")
                if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
                    let requestSignal: Signal<Api.messages.Messages, MTRpcError>
                    if let tag = tag {
                        if let filter = messageFilterForTagMask(tag) {
                            requestSignal = network.request(Api.functions.messages.search(flags: 0, peer: inputPeer, q: "", fromId: nil, savedPeerId: nil, savedReaction: nil, topMsgId: nil, filter: filter, minDate: 0, maxDate: 0, offsetId: messageIds[messageIds.count - 1].id + 1, addOffset: 0, limit: Int32(messageIds.count), maxId: messageIds[messageIds.count - 1].id + 1, minId: messageIds[0].id - 1, hash: hash))
                        } else {
                            assertionFailure()
                            requestSignal = .complete()
                        }
                    } else {
                        requestSignal = network.request(Api.functions.messages.getHistory(peer: inputPeer, offsetId: messageIds[messageIds.count - 1].id + 1, offsetDate: 0, addOffset: 0, limit: Int32(messageIds.count), maxId: messageIds[messageIds.count - 1].id + 1, minId: messageIds[0].id - 1, hash: hash))
                    }
                    
                    signal = requestSignal
                    |> map { result -> ValidatedMessages in
                        let messages: [Api.Message]
                        let chats: [Api.Chat]
                        let users: [Api.User]
                        var channelPts: Int32?
                        
                        switch result {
                            case let .messages(messagesData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
                                let _ = apiTopics
                                messages = apiMessages
                                chats = apiChats
                                users = apiUsers
                            case let .messagesSlice(messagesSliceData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesSliceData.messages, messagesSliceData.topics, messagesSliceData.chats, messagesSliceData.users)
                                let _ = apiTopics
                                messages = apiMessages
                                chats = apiChats
                                users = apiUsers
                            case let .channelMessages(channelMessagesData):
                                let (pts, apiMessages, apiTopics, apiChats, apiUsers) = (channelMessagesData.pts, channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
                                messages = apiMessages
                                let _ = apiTopics
                                chats = apiChats
                                users = apiUsers
                                channelPts = pts
                            case .messagesNotModified:
                                return .notModified
                        }
                        return .messages(peer, messages, chats, users, channelPts)
                    }
                } else {
                    return .complete()
                }
            default:
                signal = .complete()
        }
        
        return validateBatch(postbox: postbox, network: network, transaction: transaction, accountPeerId: accountPeerId, tag: tag, historyState: historyState, signal: signal, previous: previous, messageNamespace: Namespaces.Message.Cloud, movedByAnotherProcess: movedByAnotherProcess)
    }
    |> switchToLatest
}

/// As `validateChannelMessagesBatch`, over a thread.
private func validateReplyThreadMessagesBatch(postbox: Postbox, network: Network, accountPeerId: PeerId, peerId: PeerId, threadMessageId: Int32, tag: MessageTags?, messageIds: [MessageId]) -> Signal<Void, NoError> {
    return askingAgainWhenAnotherProcessMovesTheFeed(describe: {
        return "HistoryValidation: thread \(threadMessageId) \(messageIds)"
    }, { moved in
        return validateReplyThreadMessagesBatchAttempt(postbox: postbox, network: network, accountPeerId: accountPeerId, peerId: peerId, threadMessageId: threadMessageId, tag: tag, messageIds: messageIds, movedByAnotherProcess: moved)
    })
}

private func validateReplyThreadMessagesBatchAttempt(postbox: Postbox, network: Network, accountPeerId: PeerId, peerId: PeerId, threadMessageId: Int32, tag: MessageTags?, messageIds: [MessageId], movedByAnotherProcess: @escaping () -> Void) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var previousMessages: [Message] = []
        var previous: [MessageId: Message] = [:]
        for messageId in messageIds {
            if let message = transaction.getMessage(messageId) {
                previousMessages.append(message)
                previous[message.id] = message
            }
        }
        
        var signal: Signal<ValidatedMessages, MTRpcError>
        let hash = hashForMessages(previousMessages, withChannelIds: false)
        Logger.shared.log("HistoryValidation", "validate reply thread batch (tag: \(String(describing: tag?.rawValue)) for \(peerId): \(previousMessages.map({ $0.id }))")
        if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
            let requestSignal: Signal<Api.messages.Messages, MTRpcError>
            
            if let tag = tag {
                if let filter = messageFilterForTagMask(tag) {
                    var flags: Int32 = 0
                    flags |= (1 << 1)
                    
                    requestSignal = network.request(Api.functions.messages.search(flags: flags, peer: inputPeer, q: "", fromId: nil, savedPeerId: nil, savedReaction: nil, topMsgId: threadMessageId, filter: filter, minDate: 0, maxDate: 0, offsetId: messageIds[messageIds.count - 1].id + 1, addOffset: 0, limit: Int32(messageIds.count), maxId: messageIds[messageIds.count - 1].id + 1, minId: messageIds[0].id - 1, hash: hash))
                } else {
                    return .complete()
                }
            } else {
                requestSignal = network.request(Api.functions.messages.getReplies(peer: inputPeer, msgId: threadMessageId, offsetId: messageIds[messageIds.count - 1].id, offsetDate: 0, addOffset: -1, limit: Int32(messageIds.count), maxId: messageIds[messageIds.count - 1].id + 1, minId: messageIds[0].id - 1, hash: hash))
            }
            
            signal = requestSignal
            |> map { result -> ValidatedMessages in
                let messages: [Api.Message]
                let chats: [Api.Chat]
                let users: [Api.User]
                var channelPts: Int32?
                
                switch result {
                    case let .messages(messagesData):
                        let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
                        let _ = apiTopics
                        messages = apiMessages
                        chats = apiChats
                        users = apiUsers
                    case let .messagesSlice(messagesSliceData):
                        let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesSliceData.messages, messagesSliceData.topics, messagesSliceData.chats, messagesSliceData.users)
                        let _ = apiTopics
                        messages = apiMessages
                        chats = apiChats
                        users = apiUsers
                    case let .channelMessages(channelMessagesData):
                        let (pts, apiMessages, apiTopics, apiChats, apiUsers) = (channelMessagesData.pts, channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
                        messages = apiMessages
                        let _ = apiTopics
                        chats = apiChats
                        users = apiUsers
                        channelPts = pts
                    case .messagesNotModified:
                        return .notModified
                }
                return .messages(peer, messages, chats, users, channelPts)
            }
        } else {
            return .complete()
        }

        return validateReplyThreadBatch(postbox: postbox, network: network, transaction: transaction, accountPeerId: accountPeerId, peerId: peerId, threadId: Int64(threadMessageId), signal: signal, previous: previous, messageNamespace: Namespaces.Message.Cloud, movedByAnotherProcess: movedByAnotherProcess)
    }
    |> switchToLatest
}

private func validateScheduledMessagesBatch(postbox: Postbox, network: Network, accountPeerId: PeerId, tag: MessageTags?, messages: [Message], historyState: HistoryState) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var signal: Signal<ValidatedMessages, MTRpcError>
        switch historyState {
            case let .scheduledMessages(peerId):
                if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
                    let hash = hashForScheduledMessages(messages)
                    signal = network.request(Api.functions.messages.getScheduledHistory(peer: inputPeer, hash: hash))
                    |> map { result -> ValidatedMessages in
                        let messages: [Api.Message]
                        let chats: [Api.Chat]
                        let users: [Api.User]
                        
                        switch result {
                            case let .messages(messagesData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
                                let _ = apiTopics
                                messages = apiMessages
                                chats = apiChats
                                users = apiUsers
                            case let .messagesSlice(messagesSliceData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesSliceData.messages, messagesSliceData.topics, messagesSliceData.chats, messagesSliceData.users)
                                let _ =  apiTopics
                                messages = apiMessages
                                chats = apiChats
                                users = apiUsers
                            case let .channelMessages(channelMessagesData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
                                messages = apiMessages
                                let _ = apiTopics
                                chats = apiChats
                                users = apiUsers
                            case .messagesNotModified:
                                return .notModified
                        }
                        return .messages(peer, messages, chats, users, nil)
                    }
                } else {
                    signal = .complete()
                }
            default:
                signal = .complete()
        }
        var previous: [MessageId: Message] = [:]
        for message in messages {
            previous[message.id] = message
        }
        return validateBatch(postbox: postbox, network: network, transaction: transaction, accountPeerId: accountPeerId, tag: tag, historyState: historyState, signal: signal, previous: previous, messageNamespace: Namespaces.Message.ScheduledCloud)
    } |> switchToLatest
}

private func validateQuickReplyMessagesBatch(postbox: Postbox, network: Network, accountPeerId: PeerId, tag: MessageTags?, messages: [Message], historyState: HistoryState) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var signal: Signal<ValidatedMessages, MTRpcError>
        switch historyState {
            case let .quickReplyMessages(peerId, shortcutId):
                if let peer = transaction.getPeer(peerId) {
                    let hash = hashForScheduledMessages(messages)
                    signal = network.request(Api.functions.messages.getQuickReplyMessages(flags: 0, shortcutId: shortcutId, id: nil, hash: hash))
                    |> map { result -> ValidatedMessages in
                        let messages: [Api.Message]
                        let chats: [Api.Chat]
                        let users: [Api.User]
                        
                        switch result {
                            case let .messages(messagesData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
                                let _ = apiTopics
                                messages = apiMessages
                                chats = apiChats
                                users = apiUsers
                            case let .messagesSlice(messagesSliceData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesSliceData.messages, messagesSliceData.topics, messagesSliceData.chats, messagesSliceData.users)
                                let _ = apiTopics
                                messages = apiMessages
                                chats = apiChats
                                users = apiUsers
                            case let .channelMessages(channelMessagesData):
                                let (apiMessages, apiTopics, apiChats, apiUsers) = (channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
                                messages = apiMessages
                                let _ = apiTopics
                                chats = apiChats
                                users = apiUsers
                            case .messagesNotModified:
                                return .notModified
                        }
                        return .messages(peer, messages, chats, users, nil)
                    }
                } else {
                    signal = .complete()
                }
            default:
                signal = .complete()
        }
        var previous: [MessageId: Message] = [:]
        for message in messages {
            previous[message.id] = message
        }
        return validateBatch(postbox: postbox, network: network, transaction: transaction, accountPeerId: accountPeerId, tag: tag, historyState: historyState, signal: signal, previous: previous, messageNamespace: Namespaces.Message.QuickReplyCloud)
    }
    |> switchToLatest
}

/// One validation batch's answer, written in one transaction. Like every history fill (D2, `FetchedAnswerAge`,
/// HistoryFillReconciliation.swift), it stores no answer message deleted since its request went out and none older
/// than an edit received meanwhile, and an answer too old to store writes nothing (its posts stay below
/// `invalidatedPts`, so the next view validates them again). A post the answer leaves out is deleted only when
/// `channels.getMessages` confirms it gone: a failed or impossible confirmation deletes nothing (M5's decision 0, H-v;
/// it deleted every candidate before).
private func validateBatch(postbox: Postbox, network: Network, transaction: Transaction, accountPeerId: PeerId, tag: MessageTags?, historyState: HistoryState, signal: Signal<ValidatedMessages, MTRpcError>, previous: [MessageId: Message], messageNamespace: MessageId.Namespace, movedByAnotherProcess: @escaping () -> Void = {}) -> Signal<Void, NoError> {
    // Only a channel's posts have a feed of their own to be moved (`ForeignFeedMark`).
    let feedPeerId: PeerId?
    switch historyState {
        case let .channel(peerId, _):
            feedPeerId = peerId
        default:
            feedPeerId = nil
    }
    let feedMark = feedPeerId.map { ForeignFeedMark(transaction: transaction, peerId: $0) }
    return deferred { () -> Signal<(ValidatedMessages?, Double), NoError> in
        let sentAt = FetchedAnswerAge.now()
        return signal
        |> map { result -> (ValidatedMessages?, Double) in
            return (result, sentAt)
        }
        |> `catch` { _ -> Signal<(ValidatedMessages?, Double), NoError> in
            return .single((nil, sentAt))
        }
    }
    |> mapToSignal { result, sentAt -> Signal<Void, NoError> in
        guard let result = result else {
            return .complete()
        }
        switch result {
            case let .messages(topPeer, messages, _, _, channelPts):
                var storeMessages: [StoreMessage] = []
                
                for message in messages {
                    if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: topPeer.isForumOrMonoForum, namespace: messageNamespace) {
                        var attributes = storeMessage.attributes
                        if let channelPts = channelPts {
                            attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                        }
                        storeMessages.append(storeMessage.withUpdatedAttributes(attributes))
                    }
                }
                
                var validMessageIds = Set<MessageId>()
                for message in storeMessages {
                    if case let .Id(id) = message.id {
                        validMessageIds.insert(id)
                    }
                }
                
                var maybeRemovedMessageIds: [MessageId] = []
                for id in previous.keys {
                    if !validMessageIds.contains(id) {
                        maybeRemovedMessageIds.append(id)
                    }
                }
                
                let actuallyRemovedMessagesSignal: Signal<Set<MessageId>, NoError>
                if maybeRemovedMessageIds.isEmpty {
                    actuallyRemovedMessagesSignal = .single(Set())
                } else {
                    switch historyState {
                        case let .channel(peerId, _):
                            actuallyRemovedMessagesSignal = postbox.transaction { transaction -> Signal<Set<MessageId>, NoError> in
                                if let inputChannel = transaction.getPeer(peerId).flatMap(apiInputChannel) {
                                    return network.request(Api.functions.channels.getMessages(channel: inputChannel, id: maybeRemovedMessageIds.map({ Api.InputMessage.inputMessageID(.init(id: $0.id)) })))
                                    |> map { result -> Set<MessageId> in
                                        let apiMessages: [Api.Message]
                                        switch result {
                                            case let .channelMessages(channelMessagesData):
                                                let (messages, apiTopics) = (channelMessagesData.messages, channelMessagesData.topics)
                                                apiMessages = messages
                                                let _ = apiTopics
                                            case let .messages(messagesData):
                                                let messages = messagesData.messages
                                                apiMessages = messages
                                            case let .messagesSlice(messagesSliceData):
                                                let messages = messagesSliceData.messages
                                                apiMessages = messages
                                            case .messagesNotModified:
                                                return Set()
                                        }
                                        var ids = Set<MessageId>()
                                        for message in apiMessages {
                                            if let parsedMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: topPeer.isForumOrMonoForum, namespace: messageNamespace), case let .Id(id) = parsedMessage.id {
                                                if let tag = tag {
                                                    if parsedMessage.tags.contains(tag) {
                                                        ids.insert(id)
                                                    }
                                                } else {
                                                    ids.insert(id)
                                                }
                                            }
                                        }
                                        return Set(maybeRemovedMessageIds).subtracting(ids)
                                    }
                                    |> `catch` { _ -> Signal<Set<MessageId>, NoError> in
                                        // Unconfirmed: nothing is known to be gone.
                                        Logger.shared.log("HistoryValidation", "confirming \(maybeRemovedMessageIds.count) posts of \(peerId) failed; deleting none")
                                        return .single(Set())
                                    }
                                }
                                Logger.shared.log("HistoryValidation", "cannot confirm \(maybeRemovedMessageIds.count) posts of \(peerId) (no input channel); deleting none")
                                return .single(Set())
                            } |> switchToLatest
                        default:
                            actuallyRemovedMessagesSignal = .single(Set(maybeRemovedMessageIds))
                    }
                }
                
                return actuallyRemovedMessagesSignal
                |> mapToSignal { removedMessageIds -> Signal<Void, NoError> in
                    return postbox.transaction { transaction -> Void in
                        if FetchedAnswerAge.isTooOldToStore(answeredAt: sentAt) {
                            Logger.shared.log("HistoryValidation", "the answer is \(Int(FetchedAnswerAge.now() - sentAt)) s old, older than the record of recent deletions keeps one; writing none of it")
                            return
                        }
                        if let feedMark, feedMark.moved(transaction: transaction, peerId: feedPeerId) {
                            movedByAnotherProcess()
                            return
                        }
                        let answerNotDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: storeMessages, logTag: "HistoryValidation", logPrefix: "validation", keepingStored: true)
                        let answerToStore = fetchedMessagesWithRecentEdits(transaction: transaction, messages: answerNotDeleted, since: sentAt, logTag: "HistoryValidation", logPrefix: "validation")
                        var validMessageIds = Set<MessageId>()
                        for message in storeMessages {
                            if case let .Id(id) = message.id {
                                validMessageIds.insert(id)
                            }
                        }
                        for message in answerToStore {
                            if case let .Id(id) = message.id {
                                validMessageIds.insert(id)
                                let previousMessage = previous[id] ?? transaction.getMessage(id)
                                
                                if let previousMessage = previousMessage {
                                    var updatedTimestamp = message.timestamp
                                    inner: for attribute in message.attributes {
                                        if let attribute = attribute as? EditedMessageAttribute {
                                            updatedTimestamp = attribute.date
                                            break inner
                                        }
                                    }
                                    
                                    var timestamp = previousMessage.timestamp
                                    inner: for attribute in previousMessage.attributes {
                                        if let attribute = attribute as? EditedMessageAttribute {
                                            timestamp = attribute.date
                                            break inner
                                        }
                                    }
                                    
                                    transaction.updateMessage(id, update: { currentMessage in
                                        if updatedTimestamp != timestamp {
                                            var updatedLocalTags = message.localTags
                                            if currentMessage.localTags.contains(.OutgoingLiveLocation) {
                                                updatedLocalTags.insert(.OutgoingLiveLocation)
                                            }
                                            return .update(message.withUpdatedLocalTags(updatedLocalTags))
                                        } else {
                                            var storeForwardInfo: StoreMessageForwardInfo?
                                            if let forwardInfo = currentMessage.forwardInfo {
                                                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                                            }
                                            var attributes = currentMessage.attributes
                                            if let channelPts = channelPts {
                                                for i in (0 ..< attributes.count).reversed() {
                                                    if let _ = attributes[i] as? ChannelMessageStateVersionAttribute {
                                                        attributes.remove(at: i)
                                                    }
                                                }
                                                attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                                            }
                                            
                                            let updatedFlags = StoreMessageFlags(currentMessage.flags)
                                            
                                            return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: updatedFlags, tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                                        }
                                    })
                                    
                                    if previous[id] == nil {
                                        print("\(id) missing")
                                    }
                                } else {
                                    let _ = transaction.addMessages([message], location: .Random)
                                }
                            }
                        }
                        
                        // A tagged view's left-out posts are untagged only when the confirmation finds them gone or no
                        // longer tagged, below (M5b's decision 0, V-1: they were all untagged here, confirmed or not).
                    
                        for id in removedMessageIds {
                            if !validMessageIds.contains(id) {
                                if let tag = tag {
                                    transaction.updateMessage(id, update: { currentMessage in
                                        var updatedTags = currentMessage.tags
                                        updatedTags.remove(tag)
                                        var storeForwardInfo: StoreMessageForwardInfo?
                                        if let forwardInfo = currentMessage.forwardInfo {
                                            storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                                        }
                                        var attributes = currentMessage.attributes
                                        for i in (0 ..< attributes.count).reversed() {
                                            switch historyState {
                                                case .channel:
                                                    if let _ = attributes[i] as? ChannelMessageStateVersionAttribute {
                                                        attributes.remove(at: i)
                                                    }
                                                default:
                                                    break
                                            }
                                        }
                                        switch historyState {
                                            case let .channel(_, channelState):
                                                attributes.append(ChannelMessageStateVersionAttribute(pts: channelState.pts))
                                            default:
                                                break
                                        }
                                        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: updatedTags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                                    })
                                } else {
                                    _internal_deleteMessages(transaction: transaction, mediaBox: postbox.mediaBox, ids: [id])
                                    Logger.shared.log("HistoryValidation", "deleting message \(id) in \(id.peerId)")
                                }
                            }
                        }

                    }
                }
            case .notModified:
                return postbox.transaction { transaction -> Void in
                    for id in previous.keys {
                        transaction.updateMessage(id, update: { currentMessage in
                            var storeForwardInfo: StoreMessageForwardInfo?
                            if let forwardInfo = currentMessage.forwardInfo {
                                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                            }
                            var attributes = currentMessage.attributes
                            for i in (0 ..< attributes.count).reversed() {
                                switch historyState {
                                    case .channel:
                                        if let _ = attributes[i] as? ChannelMessageStateVersionAttribute {
                                            attributes.remove(at: i)
                                        }
                                    default:
                                        break
                                }
                            }
                            switch historyState {
                                case let .channel(_, channelState):
                                    attributes.append(ChannelMessageStateVersionAttribute(pts: channelState.pts))
                                default:
                                    break
                            }
                            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                        })
                    }
                }
        }
    }
}

/// A thread's validation batch, under `validateBatch`'s rules (D2, `FetchedAnswerAge`, deleting only what
/// `channels.getMessages` confirms gone: H-v).
private func validateReplyThreadBatch(postbox: Postbox, network: Network, transaction: Transaction, accountPeerId: PeerId, peerId: PeerId, threadId: Int64, signal: Signal<ValidatedMessages, MTRpcError>, previous: [MessageId: Message], messageNamespace: MessageId.Namespace, movedByAnotherProcess: @escaping () -> Void) -> Signal<Void, NoError> {
    let feedMark = ForeignFeedMark(transaction: transaction, peerId: peerId)
    return deferred { () -> Signal<(ValidatedMessages?, Double), NoError> in
        let sentAt = FetchedAnswerAge.now()
        return signal
        |> map { result -> (ValidatedMessages?, Double) in
            return (result, sentAt)
        }
        |> `catch` { _ -> Signal<(ValidatedMessages?, Double), NoError> in
            return .single((nil, sentAt))
        }
    }
    |> mapToSignal { result, sentAt -> Signal<Void, NoError> in
        guard let result = result else {
            return .complete()
        }
        switch result {
        case let .messages(topPeer, messages, _, _, channelPts):
            var storeMessages: [StoreMessage] = []
            
            for message in messages {
                if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: topPeer.isForumOrMonoForum, namespace: messageNamespace) {
                    var attributes = storeMessage.attributes
                    if let channelPts = channelPts {
                        attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                    }
                    storeMessages.append(storeMessage.withUpdatedAttributes(attributes))
                }
            }
            
            var validMessageIds = Set<MessageId>()
            for message in storeMessages {
                if case let .Id(id) = message.id {
                    validMessageIds.insert(id)
                }
            }
            
            var maybeRemovedMessageIds: [MessageId] = []
            for id in previous.keys {
                if !validMessageIds.contains(id) {
                    maybeRemovedMessageIds.append(id)
                }
            }
            
            let actuallyRemovedMessagesSignal: Signal<Set<MessageId>, NoError>
            if maybeRemovedMessageIds.isEmpty {
                actuallyRemovedMessagesSignal = .single(Set())
            } else {
                actuallyRemovedMessagesSignal = postbox.transaction { transaction -> Signal<Set<MessageId>, NoError> in
                    if let inputChannel = transaction.getPeer(peerId).flatMap(apiInputChannel) {
                        return network.request(Api.functions.channels.getMessages(channel: inputChannel, id: maybeRemovedMessageIds.map({ Api.InputMessage.inputMessageID(.init(id: $0.id)) })))
                        |> map { result -> Set<MessageId> in
                            let apiMessages: [Api.Message]
                            switch result {
                                case let .channelMessages(channelMessagesData):
                                    let (messages, apiTopics) = (channelMessagesData.messages, channelMessagesData.topics)
                                    apiMessages = messages
                                    let _ = apiTopics
                                case let .messages(messagesData):
                                    let messages = messagesData.messages
                                    apiMessages = messages
                                case let .messagesSlice(messagesSliceData):
                                    let messages = messagesSliceData.messages
                                    apiMessages = messages
                                case .messagesNotModified:
                                    return Set()
                            }
                            var ids = Set<MessageId>()
                            for message in apiMessages {
                                if let parsedMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: topPeer.isForumOrMonoForum, namespace: messageNamespace), case let .Id(id) = parsedMessage.id {
                                    ids.insert(id)
                                }
                            }
                            return Set(maybeRemovedMessageIds).subtracting(ids)
                        }
                        |> `catch` { _ -> Signal<Set<MessageId>, NoError> in
                            Logger.shared.log("HistoryValidation", "confirming \(maybeRemovedMessageIds.count) thread messages of \(peerId) failed; deleting none")
                            return .single(Set())
                        }
                    }
                    Logger.shared.log("HistoryValidation", "cannot confirm \(maybeRemovedMessageIds.count) thread messages of \(peerId) (no input channel); deleting none")
                    return .single(Set())
                }
                |> switchToLatest
            }
            
            return actuallyRemovedMessagesSignal
            |> mapToSignal { removedMessageIds -> Signal<Void, NoError> in
                return postbox.transaction { transaction -> Void in
                    if FetchedAnswerAge.isTooOldToStore(answeredAt: sentAt) {
                        Logger.shared.log("HistoryValidation", "the thread answer is \(Int(FetchedAnswerAge.now() - sentAt)) s old, older than the record of recent deletions keeps one; writing none of it")
                        return
                    }
                    if feedMark.moved(transaction: transaction, peerId: peerId) {
                        movedByAnotherProcess()
                        return
                    }
                    let answerNotDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: storeMessages, logTag: "HistoryValidation", logPrefix: "thread validation", keepingStored: true)
                    let answerToStore = fetchedMessagesWithRecentEdits(transaction: transaction, messages: answerNotDeleted, since: sentAt, logTag: "HistoryValidation", logPrefix: "thread validation")
                    var validMessageIds = Set<MessageId>()
                    for message in storeMessages {
                        if case let .Id(id) = message.id {
                            validMessageIds.insert(id)
                        }
                    }
                    for message in answerToStore {
                        if case let .Id(id) = message.id {
                            validMessageIds.insert(id)
                            let previousMessage = previous[id] ?? transaction.getMessage(id)
                            
                            if let previousMessage = previousMessage {
                                var updatedTimestamp = message.timestamp
                                inner: for attribute in message.attributes {
                                    if let attribute = attribute as? EditedMessageAttribute {
                                        updatedTimestamp = attribute.date
                                        break inner
                                    }
                                }
                                
                                var timestamp = previousMessage.timestamp
                                inner: for attribute in previousMessage.attributes {
                                    if let attribute = attribute as? EditedMessageAttribute {
                                        timestamp = attribute.date
                                        break inner
                                    }
                                }
                                
                                transaction.updateMessage(id, update: { currentMessage in
                                    if updatedTimestamp != timestamp {
                                        var updatedLocalTags = message.localTags
                                        if currentMessage.localTags.contains(.OutgoingLiveLocation) {
                                            updatedLocalTags.insert(.OutgoingLiveLocation)
                                        }
                                        return .update(message.withUpdatedLocalTags(updatedLocalTags))
                                    } else {
                                        var storeForwardInfo: StoreMessageForwardInfo?
                                        if let forwardInfo = currentMessage.forwardInfo {
                                            storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                                        }
                                        var attributes = currentMessage.attributes
                                        if let channelPts = channelPts {
                                            for i in (0 ..< attributes.count).reversed() {
                                                if let _ = attributes[i] as? ChannelMessageStateVersionAttribute {
                                                    attributes.remove(at: i)
                                                }
                                            }
                                            attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                                        }
                                        
                                        let updatedFlags = StoreMessageFlags(currentMessage.flags)
                                        
                                        return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: updatedFlags, tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                                    }
                                })
                                
                                if previous[id] == nil {
                                    print("\(id) missing")
                                }
                            } else {
                                let _ = transaction.addMessages([message], location: .Random)
                            }
                        }
                    }
                
                    for id in removedMessageIds {
                        if !validMessageIds.contains(id) {
                            _internal_deleteMessages(transaction: transaction, mediaBox: postbox.mediaBox, ids: [id])
                            Logger.shared.log("HistoryValidation", "deleting thread message \(id) in \(id.peerId)")
                        }
                    }
                }
            }
        case .notModified:
            return .complete()
        }
    }
}

// MARK: - The core path (M5b's decision 3)

/// A channel view's revalidation batch on the core path: its peer, the thread when the view is a thread's, the view's
/// tag, and one run of its posts below the channel's `invalidatedPts`, ascending, at most 64 (as the old path cuts them).
struct SyncCoreHistoryValidation: Hashable {
    let peerId: PeerId
    let threadId: Int64?
    let tag: MessageTags?
    let ids: [MessageId]
}

/// The batches a view hands to the machine: the old path's runs (`updateView`'s), with no backoff of its own (the
/// machine's fills back off, V-5); none for a view the old path does not validate. A `previous` batch any of whose
/// posts the view still has to validate is kept as it was, and only the posts no kept batch holds are cut into new
/// ones, as the old path never puts a post already in a batch into another (`batchReferences`). Cut afresh, a run that
/// grew while scrolling shifted every boundary, and the machine, starting its next want on the key as soon as a batch
/// committed, sent a re-cut batch asking again for the posts just validated (M5b's M-3).
private func syncCoreHistoryValidationBatches(view: MessageHistoryView, location: ChatLocationInput?, previous: [SyncCoreHistoryValidation]) -> [SyncCoreHistoryValidation] {
    if case .customTag = view.tag {
        return []
    }
    if view.isAnchorOnlyWhileLoading {
        return []
    }
    guard historyViewRevalidates(view.tag) else {
        return []
    }
    var historyState: HistoryState?
    for entry in view.additionalData {
        if case let .peerChatState(peerId, chatState) = entry {
            if let chatState = chatState as? ChannelState {
                historyState = .channel(peerId, chatState)
            }
            break
        }
    }
    guard let historyState, case let .channel(channelId, _) = historyState, historyState.hasInvalidationIndex else {
        return []
    }
    var peerId = channelId
    var threadId: Int64?
    if let location, let locationPeerId = location.peerId, let locationThreadId = location.threadId {
        peerId = locationPeerId
        threadId = locationThreadId
    }
    var tag: MessageTags?
    if case let .tag(value) = view.tag {
        tag = value
    }
    var posts: [(id: MessageId, isValid: Bool)] = []
    for entry in view.entries {
        if historyState.matchesPeerId(entry.message.id.peerId) && entry.message.id.namespace == Namespaces.Message.Cloud {
            if let tag, !entry.message.tags.contains(tag) {
                continue
            }
            posts.append((entry.message.id, historyState.isMessageValid(entry.message)))
        }
    }
    let toValidate = Set(posts.filter { !$0.isValid }.map { $0.id })
    let kept = previous.filter { batch in
        return batch.peerId == peerId && batch.threadId == threadId && batch.tag == tag && batch.ids.contains(where: { toValidate.contains($0) })
    }
    let inKept = Set(kept.flatMap { $0.ids })
    var runs: [[MessageId]] = [[]]
    for post in posts {
        if !post.isValid && !inKept.contains(post.id) {
            runs[runs.count - 1].append(post.id)
        } else if !runs[runs.count - 1].isEmpty {
            runs.append([])
        }
    }
    var result = kept
    for run in runs where !run.isEmpty {
        for ids in slicedForValidationMessages(run) {
            result.append(SyncCoreHistoryValidation(peerId: peerId, threadId: threadId, tag: tag, ids: ids))
        }
    }
    return result
}

/// The machine's entry for a batch: keyed by its peer, thread and space (the view's tag), so every view's batch shares
/// one fill at a time (V-6); asked downward from its highest post to just below its lowest, its count the batch's size;
/// `implicit`, so the page justifies the whole run and every post it leaves out is confirmed; it confirms, and validates.
func syncCoreHistoryValidationEntry(_ validation: SyncCoreHistoryValidation, space: UInt64) -> SyncCoreHistoryEntry {
    let hi = validation.ids.last?.id ?? 0
    let lo = validation.ids.first?.id ?? 0
    return SyncCoreHistoryEntry(
        key: SyncCoreHistoryKey(peer: UInt64(bitPattern: validation.peerId.toInt64()), thread: validation.threadId.map { UInt64(bitPattern: $0) }, space: space),
        direction: .range(start: UInt64(clamping: Int64(hi)), finish: UInt64(clamping: Int64(lo) - 1)),
        count: UInt64(validation.ids.count),
        shape: SyncCoreHistoryShape(aroundInfers: false, sparseAround: false, implicit: true, reconciles: true, validates: true, occupied: false)
    )
}

/// A revalidation's page as the machine's later steps take it: the batch, its stored posts when the request went out,
/// the answer's posts (nil when the server answered `notModified`: the stored ones are current), the channel's pts the
/// answer carried, when it went out, the gap epoch, Postbox's hole-addition sequence and the feed's mark then (V-7), and what the
/// confirmation found. Touched on the manager's queue only.
final class SyncCoreHistoryValidationBox {
    let validation: SyncCoreHistoryValidation
    let peer: Peer
    let previous: [MessageId: Message]
    let storeMessages: [StoreMessage]?
    let answerIds: Set<MessageId>
    let channelPts: Int32?
    let sentAt: Double
    let gapEpoch: Int
    let holeSequence: Int64
    let feedMark: ForeignFeedMark
    /// What the confirmation found: the posts the server still has (tagged, on a tagged view) with their server copies,
    /// the posts it returned without the view's tag, and the posts it did not return at all; `gone` is the last two,
    /// which leave the view.
    var found = Set<MessageId>()
    var foundMessages: [StoreMessage] = []
    var untagged = Set<MessageId>()
    var absent = Set<MessageId>()
    var gone: [MessageId] = []

    init(validation: SyncCoreHistoryValidation, peer: Peer, previous: [MessageId: Message], storeMessages: [StoreMessage]?, answerIds: Set<MessageId>, channelPts: Int32?, sentAt: Double, gapEpoch: Int, holeSequence: Int64, feedMark: ForeignFeedMark) {
        self.validation = validation
        self.peer = peer
        self.previous = previous
        self.storeMessages = storeMessages
        self.answerIds = answerIds
        self.channelPts = channelPts
        self.sentAt = sentAt
        self.gapEpoch = gapEpoch
        self.holeSequence = holeSequence
        self.feedMark = feedMark
    }
}

/// The old path's request for a batch (`validateChannelMessagesBatch`, `validateReplyThreadMessagesBatch`); nil when it
/// cannot be built (a tag with no search filter).
private func syncCoreHistoryValidationRequest(network: Network, inputPeer: Api.InputPeer, validation: SyncCoreHistoryValidation, hash: Int64) -> Signal<Api.messages.Messages, MTRpcError>? {
    let ids = validation.ids
    guard let first = ids.first, let last = ids.last else {
        return nil
    }
    let limit = Int32(ids.count)
    if let threadId = validation.threadId {
        let threadMessageId = Int32(clamping: threadId)
        if let tag = validation.tag {
            guard let filter = messageFilterForTagMask(tag) else {
                return nil
            }
            return network.request(Api.functions.messages.search(flags: 1 << 1, peer: inputPeer, q: "", fromId: nil, savedPeerId: nil, savedReaction: nil, topMsgId: threadMessageId, filter: filter, minDate: 0, maxDate: 0, offsetId: last.id + 1, addOffset: 0, limit: limit, maxId: last.id + 1, minId: first.id - 1, hash: hash))
        }
        return network.request(Api.functions.messages.getReplies(peer: inputPeer, msgId: threadMessageId, offsetId: last.id, offsetDate: 0, addOffset: -1, limit: limit, maxId: last.id + 1, minId: first.id - 1, hash: hash))
    }
    if let tag = validation.tag {
        if let filter = messageFilterForTagMask(tag) {
            return network.request(Api.functions.messages.search(flags: 0, peer: inputPeer, q: "", fromId: nil, savedPeerId: nil, savedReaction: nil, topMsgId: nil, filter: filter, minDate: 0, maxDate: 0, offsetId: last.id + 1, addOffset: 0, limit: limit, maxId: last.id + 1, minId: first.id - 1, hash: hash))
        }
        return nil
    }
    return network.request(Api.functions.messages.getHistory(peer: inputPeer, offsetId: last.id + 1, offsetDate: 0, addOffset: 0, limit: limit, maxId: last.id + 1, minId: first.id - 1, hash: hash))
}

/// The answer's posts written as `validateBatch` writes them (D2, the recent edits, an answer's pts on what it holds);
/// returns the ids it holds.
private func syncCoreHistoryValidationStoreAnswer(transaction: Transaction, storeMessages: [StoreMessage], channelPts: Int32?, previous: [MessageId: Message], sentAt: Double) -> Set<MessageId> {
    let answerNotDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: storeMessages, logTag: "HistoryValidation", logPrefix: "core validation", keepingStored: true)
    let answerToStore = fetchedMessagesWithRecentEdits(transaction: transaction, messages: answerNotDeleted, since: sentAt, logTag: "HistoryValidation", logPrefix: "core validation")
    var validMessageIds = Set<MessageId>()
    for message in storeMessages {
        if case let .Id(id) = message.id {
            validMessageIds.insert(id)
        }
    }
    for message in answerToStore {
        guard case let .Id(id) = message.id else {
            continue
        }
        guard let previousMessage = previous[id] ?? transaction.getMessage(id) else {
            let _ = transaction.addMessages([message], location: .Random)
            continue
        }
        var updatedTimestamp = message.timestamp
        inner: for attribute in message.attributes {
            if let attribute = attribute as? EditedMessageAttribute {
                updatedTimestamp = attribute.date
                break inner
            }
        }
        var timestamp = previousMessage.timestamp
        inner: for attribute in previousMessage.attributes {
            if let attribute = attribute as? EditedMessageAttribute {
                timestamp = attribute.date
                break inner
            }
        }
        transaction.updateMessage(id, update: { currentMessage in
            if updatedTimestamp != timestamp {
                var updatedLocalTags = message.localTags
                if currentMessage.localTags.contains(.OutgoingLiveLocation) {
                    updatedLocalTags.insert(.OutgoingLiveLocation)
                }
                return .update(message.withUpdatedLocalTags(updatedLocalTags))
            }
            var storeForwardInfo: StoreMessageForwardInfo?
            if let forwardInfo = currentMessage.forwardInfo {
                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
            }
            var attributes = currentMessage.attributes
            if let channelPts {
                attributes.removeAll(where: { $0 is ChannelMessageStateVersionAttribute })
                attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
            }
            return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
        })
    }
    return validMessageIds
}

/// Stamps a stored post as current (the channel's pts on it), and takes `tag` off it when given.
private func syncCoreHistoryValidationStamp(transaction: Transaction, id: MessageId, pts: Int32, removingTag tag: MessageTags?) {
    transaction.updateMessage(id, update: { currentMessage in
        var storeForwardInfo: StoreMessageForwardInfo?
        if let forwardInfo = currentMessage.forwardInfo {
            storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
        }
        var attributes = currentMessage.attributes
        attributes.removeAll(where: { $0 is ChannelMessageStateVersionAttribute })
        attributes.append(ChannelMessageStateVersionAttribute(pts: pts))
        var tags = currentMessage.tags
        if let tag {
            tags.remove(tag)
        }
        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
    })
}

/// A revalidation's write, the core path's commit after its race and age checks (`syncCoreHistoryValidationCommit`; test 6
/// draws it, C4b.2c): the answer's posts written as the old path writes them (a missing one `.Random`), the posts the
/// confirmation found still there written from its copies and stamped current (V-4), and on `notModified` every stored
/// post of the batch; a post the server no longer has deleted, and one it returned without a tagged view's tag untagged
/// (V-1). It closes no hole.
func syncCoreHistoryValidationWrite(transaction: Transaction, postbox: Postbox, box: SyncCoreHistoryValidationBox) {
    let pts = (transaction.getPeerChatState(box.validation.peerId) as? ChannelState)?.pts
    var stamped: [MessageId]
    if let storeMessages = box.storeMessages {
        let _ = syncCoreHistoryValidationStoreAnswer(transaction: transaction, storeMessages: storeMessages, channelPts: box.channelPts, previous: box.previous, sentAt: box.sentAt)
        // The found posts the page left out, from the confirmation's copies (I-2: a post edited in the gap is
        // written as the server has it before it is stamped).
        let foundOutside = box.foundMessages.filter { message in
            if case let .Id(id) = message.id {
                return !box.answerIds.contains(id)
            }
            return false
        }
        let _ = syncCoreHistoryValidationStoreAnswer(transaction: transaction, storeMessages: foundOutside, channelPts: nil, previous: box.previous, sentAt: box.sentAt)
        stamped = Array(box.found.subtracting(box.answerIds))
    } else {
        stamped = Array(box.previous.keys)
    }
    if let pts {
        for id in stamped where transaction.messageExists(id: id) {
            syncCoreHistoryValidationStamp(transaction: transaction, id: id, pts: pts, removingTag: nil)
        }
    }
    for id in box.absent where !box.answerIds.contains(id) && transaction.messageExists(id: id) {
        // The server no longer has it, whatever the view's tag (I-1: untagging it kept a ghost, stamped).
        _internal_deleteMessages(transaction: transaction, mediaBox: postbox.mediaBox, ids: [id])
        Logger.shared.log("HistoryValidation", "deleting message \(id) in \(id.peerId)")
    }
    if let tag = box.validation.tag {
        for id in box.untagged where !box.answerIds.contains(id) && transaction.messageExists(id: id) {
            syncCoreHistoryValidationStamp(transaction: transaction, id: id, pts: pts ?? 0, removingTag: tag)
        }
    }
}

extension AccountStateManager.Impl {
    /// `send` for a revalidation: the old path's request over the batch (its stored posts' hash, so an unchanged run
    /// answers `notModified`), sent once (the machine backs off, V-5); the answer boxed, its posts the page (all the stored
    /// ones on `notModified`). A batch none of whose posts is stored any more, or whose request cannot be built, answers
    /// `unavailable`.
    func syncCoreHistoryValidationSend(_ host: any SyncCoreHosting, token: SyncCoreToken, validation: SyncCoreHistoryValidation) {
        let queue = self.queue
        let postbox = self.postbox
        let network = self.network
        let accountPeerId = self.accountPeerId
        let resets = self.chatListResetEpoch
        let gaps = self.historyGapEpochs
        let ids = validation.ids
        let describe = "\(validation.peerId) thread \(validation.threadId.map { "\($0)" } ?? "-") tag \(validation.tag.map { "\($0.rawValue)" } ?? "-") \(ids.first?.id ?? 0)...\(ids.last?.id ?? 0)"
        Logger.shared.log("State", "SyncCoreHost: history validation of \(describe) (\(ids.count))")
        let signal: Signal<SyncCoreHistoryAnswer, NoError> = postbox.transaction { transaction -> (Peer?, [MessageId: Message], Int64, ForeignFeedMark) in
            var previous: [MessageId: Message] = [:]
            for id in ids {
                if let message = transaction.getMessage(id) {
                    previous[id] = message
                }
            }
            return (transaction.getPeer(validation.peerId), previous, transaction.holeAdditionSequence(), ForeignFeedMark(transaction: transaction, peerId: validation.peerId))
        }
        |> mapToSignal { peer, previous, holeSequence, feedMark -> Signal<SyncCoreHistoryAnswer, NoError> in
            guard let peer, let inputPeer = apiInputPeer(peer), !previous.isEmpty else {
                Logger.shared.log("State", "SyncCoreHost: history validation of \(describe): nothing to ask")
                return .single(.unavailable)
            }
            let hash = hashForMessages(ids.compactMap { previous[$0] }, withChannelIds: false)
            guard let request = syncCoreHistoryValidationRequest(network: network, inputPeer: inputPeer, validation: validation, hash: hash) else {
                Logger.shared.log("State", "SyncCoreHost: history validation of \(describe): the request cannot be built")
                return .single(.unavailable)
            }
            let sentAt = FetchedAnswerAge.now()
            let gapEpoch = syncCoreHistoryGapEpoch(peerId: validation.peerId, resets: resets, gaps: gaps)
            return request
            |> map { result -> SyncCoreHistoryAnswer in
                let apiMessages: [Api.Message]
                var channelPts: Int32?
                switch result {
                case let .messages(messagesData):
                    apiMessages = messagesData.messages
                case let .messagesSlice(messagesSliceData):
                    apiMessages = messagesSliceData.messages
                case let .channelMessages(channelMessagesData):
                    apiMessages = channelMessagesData.messages
                    channelPts = channelMessagesData.pts
                case .messagesNotModified:
                    let box = SyncCoreHistoryValidationBox(validation: validation, peer: peer, previous: previous, storeMessages: nil, answerIds: Set(previous.keys), channelPts: nil, sentAt: sentAt, gapEpoch: gapEpoch, holeSequence: holeSequence, feedMark: feedMark)
                    return .page(content: box, ids: previous.keys.map { UInt64(clamping: Int64($0.id)) }.sorted(), total: nil, offsetIdOffset: nil, inexact: false)
                }
                var storeMessages: [StoreMessage] = []
                for message in apiMessages {
                    if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peer.isForumOrMonoForum, namespace: Namespaces.Message.Cloud) {
                        var attributes = storeMessage.attributes
                        if let channelPts {
                            attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                        }
                        storeMessages.append(storeMessage.withUpdatedAttributes(attributes))
                    }
                }
                var answerIds = Set<MessageId>()
                for message in storeMessages {
                    if case let .Id(id) = message.id, id.peerId == validation.peerId {
                        answerIds.insert(id)
                    }
                }
                let box = SyncCoreHistoryValidationBox(validation: validation, peer: peer, previous: previous, storeMessages: storeMessages, answerIds: answerIds, channelPts: channelPts, sentAt: sentAt, gapEpoch: gapEpoch, holeSequence: holeSequence, feedMark: feedMark)
                return .page(content: box, ids: answerIds.map { UInt64(clamping: Int64($0.id)) }.sorted(), total: nil, offsetIdOffset: nil, inexact: false)
            }
            |> `catch` { error -> Signal<SyncCoreHistoryAnswer, NoError> in
                Logger.shared.log("State", "SyncCoreHost: history validation of \(describe): \(error.errorCode) \(error.errorDescription ?? "")")
                return .single(.failed(error: syncCoreHistoryFailure(error)))
            }
        }
        host.historyInFlight(token).set(signal.start(next: { [weak host] answer in
            queue.async {
                host?.feedHistory(.answered(token: token, answer: answer))
            }
        }))
    }

    /// `readCandidates` for a revalidation: the batch's stored posts the answer leaves out; those inside the machine's
    /// range cross back.
    func syncCoreHistoryValidationReadCandidates(_ host: any SyncCoreHosting, token: SyncCoreToken, closed: SyncCoreHistoryIdRange, box: SyncCoreHistoryValidationBox) {
        let leftOut = box.validation.ids.filter { box.previous[$0] != nil && !box.answerIds.contains($0) }
        let inside = leftOut.map { UInt64(clamping: Int64($0.id)) }.filter { $0 >= closed.lo && $0 <= closed.hi }
        self.queue.justDispatch { [weak host] in
            host?.feedHistory(.candidates(token: token, ids: inside))
        }
    }

    /// `confirm` for a revalidation: `channels.getMessages` over the batch, sent once; a post it finds (tagged, on a tagged
    /// view) is kept as found with its server copy, one it returns without the tag as untagged, one it does not return as
    /// absent; the last two cross back as gone. Its error is classified as a fill's.
    func syncCoreHistoryValidationConfirm(_ host: any SyncCoreHosting, token: SyncCoreToken, batch: [UInt64], box: SyncCoreHistoryValidationBox) {
        let queue = self.queue
        let accountPeerId = self.accountPeerId
        let ids = batch.map { MessageId(peerId: box.validation.peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: $0)) }
        guard let inputChannel = apiInputChannel(box.peer) else {
            self.queue.justDispatch { [weak host] in
                host?.feedHistory(.confirmFailed(token: token, error: .definite(code: 0, description: "no input channel")))
            }
            return
        }
        let tag = box.validation.tag
        let peerIsForum = box.peer.isForumOrMonoForum
        let signal = self.network.request(Api.functions.channels.getMessages(channel: inputChannel, id: ids.map({ Api.InputMessage.inputMessageID(.init(id: $0.id)) })))
        host.historyInFlight(token).set(signal.start(next: { [weak host] result in
            let apiMessages: [Api.Message]
            var answered = true
            var channelPts: Int32?
            switch result {
            case let .channelMessages(channelMessagesData):
                apiMessages = channelMessagesData.messages
                channelPts = channelMessagesData.pts
            case let .messages(messagesData):
                apiMessages = messagesData.messages
            case let .messagesSlice(messagesSliceData):
                apiMessages = messagesSliceData.messages
            case .messagesNotModified:
                apiMessages = []
                answered = false
            }
            let asked = Set(ids)
            var found = Set<MessageId>()
            var foundMessages: [StoreMessage] = []
            var untagged = Set<MessageId>()
            for message in apiMessages {
                if let parsedMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peerIsForum, namespace: Namespaces.Message.Cloud), case let .Id(id) = parsedMessage.id, asked.contains(id) {
                    if let tag, !parsedMessage.tags.contains(tag) {
                        untagged.insert(id)
                        continue
                    }
                    found.insert(id)
                    var attributes = parsedMessage.attributes
                    if let channelPts {
                        attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                    }
                    foundMessages.append(parsedMessage.withUpdatedAttributes(attributes))
                }
            }
            queue.async {
                // `notModified` tells nothing about the posts: none is found, none gone.
                if answered {
                    box.found = found
                    box.foundMessages = foundMessages
                    box.untagged = untagged
                    box.absent = asked.subtracting(found).subtracting(untagged)
                    box.gone = ids.filter { !found.contains($0) }
                }
                host?.feedHistory(.confirmed(token: token, gone: box.gone.map { UInt64(clamping: Int64($0.id)) }))
            }
        }, error: { [weak host] error in
            queue.async {
                Logger.shared.log("State", "SyncCoreHost: history validation of \(box.validation.peerId): its confirmation of \(ids.count) posts failed with \(error.errorCode) \(error.errorDescription ?? "")")
                host?.feedHistory(.confirmFailed(token: token, error: syncCoreHistoryFailure(error)))
            }
        }))
    }

    /// `commit` for a revalidation, in one transaction: after a gap written over the channel since the request went out
    /// (an account or channel reset, a hole added over the batch's run by any writer: V-7, or another process moving the
    /// channel's feed: `ForeignFeedMark`) it writes nothing (`raced`,
    /// asked again after the backoff); an answer too old to store writes nothing (`stale`). Otherwise the answer's posts
    /// are written as the old path writes them; the posts the confirmation found still there are written from its copies
    /// (the same filters) and stamped current (V-4), and on `notModified` every stored post of the batch (V-3, on threads
    /// too); a post the server no longer has is deleted, and one it returned without a tagged view's tag is untagged (V-1).
    /// It closes no hole.
    func syncCoreHistoryValidationCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, box: SyncCoreHistoryValidationBox) {
        let queue = self.queue
        let postbox = self.postbox
        let resets = self.chatListResetEpoch
        let gaps = self.historyGapEpochs
        let peerId = box.validation.peerId
        let ids = box.validation.ids
        guard let first = ids.first, let last = ids.last else {
            host.feedHistory(.committed(token: token, result: .guarded))
            return
        }
        let range = first.id ... last.id
        let signal = postbox.transaction { transaction -> SyncCoreHistoryCommitResult in
            if syncCoreHistoryGapEpoch(peerId: peerId, resets: resets, gaps: gaps) != box.gapEpoch || transaction.holeAdded(peerId: peerId, namespace: Namespaces.Message.Cloud, intersecting: range, since: box.holeSequence) || box.feedMark.moved(transaction: transaction, peerId: peerId) {
                return .raced
            }
            if FetchedAnswerAge.isTooOldToStore(answeredAt: box.sentAt) {
                return .stale
            }
            syncCoreHistoryValidationWrite(transaction: transaction, postbox: postbox, box: box)
            return .applied
        }
        host.historyInFlight(token).set(signal.start(next: { [weak host] result in
            queue.async {
                switch result {
                case .raced:
                    Logger.shared.log("State", "SyncCoreHost: history validation of \(peerId) \(range): a gap was written, or another process moved the channel's feed, since it was sent; writing nothing, asked again after the backoff")
                case .stale:
                    Logger.shared.log("State", "SyncCoreHost: history validation of \(peerId) \(range): the answer is too old to store")
                default:
                    Logger.shared.log("State", "SyncCoreHost: history validation of \(peerId) \(range): \(box.found.count) found, \(box.gone.count) gone")
                }
                host?.feedHistory(.committed(token: token, result: result))
            }
        }))
    }
}
