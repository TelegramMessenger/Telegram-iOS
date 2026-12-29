import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


private final class ManagedCloudChatRemoveMessagesOperationsHelper {
    var operationDisposables: [Int32: Disposable] = [:]
    
    func update(_ entries: [PeerMergedOperationLogEntry]) -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) {
        var disposeOperations: [Disposable] = []
        var beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)] = []
        
        var hasRunningOperationForPeerId = Set<PeerId>()
        var validMergedIndices = Set<Int32>()
        for entry in entries {
            if !hasRunningOperationForPeerId.contains(entry.peerId) {
                hasRunningOperationForPeerId.insert(entry.peerId)
                validMergedIndices.insert(entry.mergedIndex)
                
                if self.operationDisposables[entry.mergedIndex] == nil {
                    let disposable = MetaDisposable()
                    beginOperations.append((entry, disposable))
                    self.operationDisposables[entry.mergedIndex] = disposable
                }
            }
        }
        
        var removeMergedIndices: [Int32] = []
        for (mergedIndex, disposable) in self.operationDisposables {
            if !validMergedIndices.contains(mergedIndex) {
                removeMergedIndices.append(mergedIndex)
                disposeOperations.append(disposable)
            }
        }
        
        for mergedIndex in removeMergedIndices {
            self.operationDisposables.removeValue(forKey: mergedIndex)
        }
        
        return (disposeOperations, beginOperations)
    }
    
    func reset() -> [Disposable] {
        let disposables = Array(self.operationDisposables.values)
        self.operationDisposables.removeAll()
        return disposables
    }
}

private func withTakenOperation(postbox: Postbox, peerId: PeerId, tagLocalIndex: Int32, _ f: @escaping (Transaction, PeerMergedOperationLogEntry?) -> Signal<Void, NoError>) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var result: PeerMergedOperationLogEntry?
        transaction.operationLogUpdateEntry(peerId: peerId, tag: OperationLogTags.CloudChatRemoveMessages, tagLocalIndex: tagLocalIndex, { entry in
            if let entry = entry, let _ = entry.mergedIndex, (entry.contents is CloudChatRemoveMessagesOperation || entry.contents is CloudChatRemoveChatOperation || entry.contents is CloudChatClearHistoryOperation)  {
                result = entry.mergedEntry!
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            } else {
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            }
        })
        
        return f(transaction, result)
    } |> switchToLatest
}

/// On the core path (the Lean sync core on, in the main app: `mainApp`; the share extension and Siri keep this loop, A5)
/// the entries go to the outbox's machine, each of a peer in order (append, M6b); otherwise each runs here.
func managedCloudChatRemoveMessagesOperations(postbox: Postbox, network: Network, stateManager: AccountStateManager, mainApp: Bool = true) -> Signal<Void, NoError> {
    if mainApp && stateManager.usesLeanSyncCore {
        return syncCoreOutboxLoop(postbox: postbox, stateManager: stateManager, tag: .cloudRemove, runner: SyncCoreOutboxRunner(pick: .oldest, run: { transaction, entries, _, attempt in
            guard let entry = entries.first, let peer = transaction.getPeer(entry.peerId) else {
                return .complete()
            }
            if let operation = entry.contents as? CloudChatRemoveMessagesOperation {
                return removeMessages(postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation, once: attempt)
            } else if let operation = entry.contents as? CloudChatRemoveChatOperation {
                return removeChat(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation, once: attempt)
            } else if let operation = entry.contents as? CloudChatClearHistoryOperation {
                return _internal_clearHistory(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation, once: attempt)
            }
            return .complete()
        }))
    }
    return Signal { _ in
        let helper = Atomic<ManagedCloudChatRemoveMessagesOperationsHelper>(value: ManagedCloudChatRemoveMessagesOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: OperationLogTags.CloudChatRemoveMessages, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, peerId: entry.peerId, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Void, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? CloudChatRemoveMessagesOperation {
                            if let peer = transaction.getPeer(entry.peerId) {
                                return removeMessages(postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation)
                            } else {
                                return .complete()
                            }
                        } else if let operation = entry.contents as? CloudChatRemoveChatOperation {
                            if let peer = transaction.getPeer(entry.peerId) {
                                return removeChat(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation)
                            } else {
                                return .complete()
                            }
                        } else if let operation = entry.contents as? CloudChatClearHistoryOperation {
                            if let peer = transaction.getPeer(entry.peerId) {
                                return _internal_clearHistory(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation)
                            } else {
                                return .complete()
                            }
                        } else {
                            assertionFailure()
                        }
                    }
                    return .complete()
                })
                |> then(postbox.transaction { transaction -> Void in
                    let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: OperationLogTags.CloudChatRemoveMessages, tagLocalIndex: entry.tagLocalIndex)
                })
                
                disposable.set(signal.start())
            }
        })
        
        return ActionDisposable {
            let disposables = helper.with { helper -> [Disposable] in
                return helper.reset()
            }
            for disposable in disposables {
                disposable.dispose()
            }
            disposable.dispose()
        }
    }
}

private func removeMessages(postbox: Postbox, network: Network, stateManager: AccountStateManager, peer: Peer, operation: CloudChatRemoveMessagesOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    var isScheduled = false
    var isQuickReply = false
    for id in operation.messageIds {
        if id.namespace == Namespaces.Message.ScheduledCloud {
            isScheduled = true
            break
        } else if id.namespace == Namespaces.Message.QuickReplyCloud {
            isQuickReply = true
            break
        }
    }
    
    if isScheduled {
        if let inputPeer = apiInputPeer(peer) {
            var signal: Signal<Void, NoError> = .complete()
            for s in stride(from: 0, to: operation.messageIds.count, by: 100) {
                let ids = Array(operation.messageIds[s ..< min(s + 100, operation.messageIds.count)])
                let partSignal = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteScheduledMessages(peer: inputPeer, id: ids.map { $0.id })), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteScheduledMessages" })
                    |> map { result -> Api.Updates? in
                        return result
                    }
                    |> `catch` { _ in
                        return .single(nil)
                    }
                    |> mapToSignal { updates -> Signal<Void, NoError> in
                        if let updates = updates {
                            stateManager.addUpdates(updates)
                        }
                        return .complete()
                }
                
                signal = signal
                    |> then(partSignal)
            }
            return signal
        } else {
            return .complete()
        }
    } else if isQuickReply {
        if let threadId = operation.threadId {
            var signal: Signal<Void, NoError> = .complete()
            for s in stride(from: 0, to: operation.messageIds.count, by: 100) {
                let ids = Array(operation.messageIds[s ..< min(s + 100, operation.messageIds.count)])
                let partSignal = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteQuickReplyMessages(shortcutId: Int32(clamping: threadId), id: ids.map(\.id))), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteQuickReplyMessages" })
                    |> map { result -> Api.Updates? in
                        return result
                    }
                    |> `catch` { _ in
                        return .single(nil)
                    }
                    |> mapToSignal { updates -> Signal<Void, NoError> in
                        if let updates = updates {
                            stateManager.addUpdates(updates)
                        }
                        return .complete()
                }
                
                signal = signal
                    |> then(partSignal)
            }
            return signal
        } else {
            return .complete()
        }
    } else if peer.id.namespace == Namespaces.Peer.CloudChannel {
        if let inputChannel = apiInputChannel(peer) {
            var signal: Signal<Void, NoError> = .complete()
            for s in stride(from: 0, to: operation.messageIds.count, by: 100) {
                let ids = Array(operation.messageIds[s ..< min(s + 100, operation.messageIds.count)])
                let partSignal = requestRetryingTransientErrors(network.request(Api.functions.channels.deleteMessages(channel: inputChannel, id: ids.map { $0.id })), once: once, logTag: "CloudChatRemoveMessages", describe: { "channels.deleteMessages" })
                |> map { result -> Api.messages.AffectedMessages? in
                    return result
                }
                |> `catch` { _ in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Void, NoError> in
                    if let result = result {
                        switch result {
                        case let .affectedMessages(affectedMessagesData):
                            let (pts, ptsCount) = (affectedMessagesData.pts, affectedMessagesData.ptsCount)
                            stateManager.addUpdateGroups([.updateChannelPts(channelId: peer.id.id._internalGetInt64Value(), pts: pts, ptsCount: ptsCount)])
                        }
                    }
                    return .complete()
                }
                signal = signal
                |> then(partSignal)
            }
            return signal
        } else {
            return .complete()
        }
    } else {
        var flags: Int32
        switch operation.type {
            case .forEveryone:
                flags = (1 << 0)
            default:
                flags = 0
        }
        
        var signal: Signal<Void, NoError> = .complete()
        for s in stride(from: 0, to: operation.messageIds.count, by: 100) {
            let ids = Array(operation.messageIds[s ..< min(s + 100, operation.messageIds.count)])
            let partSignal = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteMessages(flags: flags, id: ids.map { $0.id })), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteMessages" })
                |> map { result -> Api.messages.AffectedMessages? in
                    return result
                }
                |> `catch` { error in
                    if operation.type == .forEveryone {
                        stateManager.messagesRemovedContext.reportRefusal(.deleteMessages(ids: ids), error: error)
                    }
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Void, NoError> in
                    if let result = result {
                        switch result {
                        case let .affectedMessages(affectedMessagesData):
                            let (pts, ptsCount) = (affectedMessagesData.pts, affectedMessagesData.ptsCount)
                            stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
                        }
                    }
                    return .complete()
            }

            signal = signal
            |> then(partSignal)
        }
        return signal
    }
}

private func removeChat(transaction: Transaction, postbox: Postbox, network: Network, stateManager: AccountStateManager, peer: Peer, operation: CloudChatRemoveChatOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    if peer.id.namespace == Namespaces.Peer.CloudChannel {
        if let inputChannel = apiInputChannel(peer) {
            let signal: Signal<Api.Updates, MTRpcError>
            if operation.deleteGloballyIfPossible {
                signal = requestRetryingTransientErrors(network.request(Api.functions.channels.deleteChannel(channel: inputChannel)), once: once, logTag: "CloudChatRemoveMessages", describe: { "channels.deleteChannel" })
                |> `catch` { _ -> Signal<Api.Updates, MTRpcError> in
                    return requestRetryingTransientErrors(network.request(Api.functions.channels.leaveChannel(channel: inputChannel)), once: once, logTag: "CloudChatRemoveMessages", describe: { "channels.leaveChannel" })
                }
            } else {
                signal = requestRetryingTransientErrors(network.request(Api.functions.channels.leaveChannel(channel: inputChannel)), once: once, logTag: "CloudChatRemoveMessages", describe: { "channels.leaveChannel" })
            }
            
            let reportSignal: Signal<Api.Bool, NoError>
            if let inputPeer = apiInputPeer(peer), operation.reportChatSpam {
                reportSignal = requestRetryingTransientErrors(network.request(Api.functions.messages.reportSpam(peer: inputPeer)), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.reportSpam" })
                |> `catch` { _ -> Signal<Api.Bool, NoError> in
                    return .single(.boolFalse)
                }
            } else {
                reportSignal = .single(.boolTrue)
            }
            
            return combineLatest(signal
            |> map { result -> Api.Updates? in
                return result
            }
            |> `catch` { _ in
                return .single(nil)
            }, reportSignal)
            |> mapToSignal { updates, _ in
                if let updates = updates {
                    stateManager.addUpdates(updates)
                }
                return .complete()
            }
        } else {
            return .complete()
        }
    } else if peer.id.namespace == Namespaces.Peer.CloudGroup {
        let topMessageId = operation.topMessageId ?? transaction.getTopPeerMessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud)
        let deleteUser: Signal<Void, NoError>
        if operation.deleteGloballyIfPossible {
            deleteUser = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteChat(chatId: peer.id.id._internalGetInt64Value())), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteChat" })
            |> beforeNext { result in
                if case .boolFalse = result {
                    stateManager.messagesRemovedContext.refusals.putNext(.deleteGroup(peerId: peer.id, topMessageId: topMessageId))
                }
            }
            |> `catch` { error in
                stateManager.messagesRemovedContext.reportRefusal(.deleteGroup(peerId: peer.id, topMessageId: topMessageId), error: error)
                return .single(.boolFalse)
            }
            |> mapToSignal { _ in
                return .complete()
            }
        } else {
            deleteUser = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteChatUser(flags: 0, chatId: peer.id.id._internalGetInt64Value(), userId: Api.InputUser.inputUserSelf)), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteChatUser" })
                |> map { result -> Api.Updates? in
                    return result
                }
                |> `catch` { error in
                    stateManager.messagesRemovedContext.reportRefusal(.leaveGroup(peerId: peer.id, topMessageId: topMessageId), error: error)
                    return .single(nil)
                }
                |> mapToSignal { updates in
                    if let updates = updates {
                        stateManager.addUpdates(updates)
                    }
                    return .complete()
                }
        }
        let reportSignal: Signal<Void, NoError>
        if let inputPeer = apiInputPeer(peer), operation.reportChatSpam {
            reportSignal = requestRetryingTransientErrors(network.request(Api.functions.messages.reportSpam(peer: inputPeer)), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.reportSpam" })
            |> mapToSignal { _ -> Signal<Void, MTRpcError> in
                return .complete()
            }
            |> `catch` { _ -> Signal<Void, NoError> in
                return .complete()
            }
        } else {
            reportSignal = .complete()
        }
        let deleteMessages: Signal<Void, NoError>
        if let inputPeer = apiInputPeer(peer), let topMessageId = topMessageId {
            deleteMessages = requestClearHistory(postbox: postbox, network: network, stateManager: stateManager, inputPeer: inputPeer, peerId: peer.id, topMessageId: topMessageId, justClear: false, minTimestamp: nil, maxTimestamp: nil, type: operation.deleteGloballyIfPossible ? .forEveryone : .forLocalPeer, once: once)
        } else {
            deleteMessages = .complete()
        }
        return deleteMessages
        |> then(deleteUser)
        |> then(reportSignal)
        |> then(postbox.transaction { transaction -> Void in
            _internal_clearHistory(transaction: transaction, mediaBox: postbox.mediaBox, peerId: peer.id, threadId: nil, namespaces: .all, claim: .none)
        })
    } else if peer.id.namespace == Namespaces.Peer.CloudUser {
        if let inputPeer = apiInputPeer(peer) {
            let reportSignal: Signal<Void, NoError>
            if let inputPeer = apiInputPeer(peer), operation.reportChatSpam {
                reportSignal = requestRetryingTransientErrors(network.request(Api.functions.messages.reportSpam(peer: inputPeer)), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.reportSpam" })
                |> mapToSignal { _ -> Signal<Void, MTRpcError> in
                    return .complete()
                }
                |> `catch` { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            } else {
                reportSignal = .complete()
            }
            return requestClearHistory(postbox: postbox, network: network, stateManager: stateManager, inputPeer: inputPeer, peerId: peer.id, topMessageId: operation.topMessageId, justClear: false, minTimestamp: nil, maxTimestamp: nil, type: operation.deleteGloballyIfPossible ? .forEveryone : .forLocalPeer, once: once)
            |> then(reportSignal)
            |> then(postbox.transaction { transaction -> Void in
                _internal_clearHistory(transaction: transaction, mediaBox: postbox.mediaBox, peerId: peer.id, threadId: nil, namespaces: .not(Namespaces.Message.allNonRegular), claim: .none)
            })
        } else {
            return .complete()
        }
    } else {
        return .complete()
    }
}

private func requestClearHistory(postbox: Postbox, network: Network, stateManager: AccountStateManager, inputPeer: Api.InputPeer, peerId: PeerId, topMessageId: MessageId?, justClear: Bool, minTimestamp: Int32?, maxTimestamp: Int32?, type: CloudChatClearHistoryType, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    var flags: Int32 = 0
    if justClear {
        flags |= 1 << 0
    }
    if case .forEveryone = type {
        flags |= 1 << 1
    }
    var updatedMaxId = topMessageId?.id ?? Int32.max - 1
    if minTimestamp != nil {
        flags |= 1 << 2
        updatedMaxId = 0
    }
    if maxTimestamp != nil {
        flags |= 1 << 3
        updatedMaxId = 0
    }
    let signal = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteHistory(flags: flags, peer: inputPeer, maxId: updatedMaxId, minDate: minTimestamp, maxDate: maxTimestamp)), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteHistory" })
    |> map { result -> Api.messages.AffectedHistory? in
        return result
    }
    |> `catch` { error -> Signal<Api.messages.AffectedHistory?, Bool> in
        stateManager.messagesRemovedContext.reportRefusal(.clearHistory(peerId: peerId, topMessageId: topMessageId, minTimestamp: minTimestamp, maxTimestamp: maxTimestamp), error: error)
        return .fail(true)
    }
    |> mapToSignal { result -> Signal<Void, Bool> in
        if let result = result {
            switch result {
                case let .affectedHistory(affectedHistoryData):
                    let (pts, ptsCount, offset) = (affectedHistoryData.pts, affectedHistoryData.ptsCount, affectedHistoryData.offset)
                    stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
                    if offset == 0 {
                        return .fail(true)
                    } else {
                        return .complete()
                    }
            }
        } else {
            return .fail(true)
        }
    }
    return (signal |> restart)
    |> `catch` { _ -> Signal<Void, NoError> in
        return .complete()
    }
}

private func _internal_clearHistory(transaction: Transaction, postbox: Postbox, network: Network, stateManager: AccountStateManager, peer: Peer, operation: CloudChatClearHistoryOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    if peer.id.namespace == Namespaces.Peer.CloudGroup || peer.id.namespace == Namespaces.Peer.CloudUser {
        if case .quickReplyMessages = operation.type {
            guard let threadId = operation.threadId else {
                return .complete()
            }
            
            let signal = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteQuickReplyShortcut(shortcutId: Int32(clamping: threadId))), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteQuickReplyShortcut" })
            |> map { result -> Api.Bool? in
                return result
            }
            |> `catch` { _ -> Signal<Api.Bool?, Bool> in
                return .single(nil)
            }
            |> mapToSignal { result -> Signal<Void, Bool> in
                return .fail(true)
            }
            return (signal |> restart)
            |> `catch` { _ -> Signal<Void, NoError> in
                return .complete()
            }
        }
        
        if let inputPeer = apiInputPeer(peer) {
            if peer.id == stateManager.accountPeerId, let threadId = operation.threadId {
                guard let inputSubPeer = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer) else {
                    return .complete()
                }
                
                var flags: Int32 = 0
                var updatedMaxId = operation.topMessageId.id
                if operation.minTimestamp != nil {
                    flags |= 1 << 2
                    updatedMaxId = 0
                }
                if operation.maxTimestamp != nil {
                    flags |= 1 << 3
                    updatedMaxId = 0
                }
                let signal = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteSavedHistory(flags: flags, parentPeer: nil, peer: inputSubPeer, maxId: updatedMaxId, minDate: operation.minTimestamp, maxDate: operation.maxTimestamp)), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteSavedHistory" })
                |> map { result -> Api.messages.AffectedHistory? in
                    return result
                }
                |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, Bool> in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Void, Bool> in
                    if let result = result {
                        switch result {
                        case let .affectedHistory(affectedHistoryData):
                            let (pts, ptsCount, offset) = (affectedHistoryData.pts, affectedHistoryData.ptsCount, affectedHistoryData.offset)
                            stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
                            if offset == 0 {
                                return .fail(true)
                            } else {
                                return .complete()
                            }
                        }
                    } else {
                        return .fail(true)
                    }
                }
                return (signal |> restart)
                |> `catch` { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            } else if let threadId = operation.threadId {
                guard let inputPeer = apiInputPeer(peer) else {
                    return .complete()
                }
                return requestRetryingTransientErrors(network.request(Api.functions.messages.deleteTopicHistory(peer: inputPeer, topMsgId: Int32(clamping: threadId))), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteTopicHistory" })
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, NoError> in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Void, NoError> in
                    if let result = result {
                        switch result {
                        case let .affectedHistory(affectedHistoryData):
                            let (pts, ptsCount) = (affectedHistoryData.pts, affectedHistoryData.ptsCount)
                            stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
                            return .complete()
                        }
                    } else {
                        return .complete()
                    }
                }
            } else {
                return requestClearHistory(postbox: postbox, network: network, stateManager: stateManager, inputPeer: inputPeer, peerId: peer.id, topMessageId: operation.topMessageId, justClear: true, minTimestamp: operation.minTimestamp, maxTimestamp: operation.maxTimestamp, type: operation.type, once: once)
            }
        } else {
            return .complete()
        }
    } else if peer.id.namespace == Namespaces.Peer.CloudChannel {
        // As for a user or group without an input peer above: a channel with no access hash cannot be asked about.
        guard let inputChannel = apiInputChannel(peer) else {
            return .complete()
        }
        if operation.minTimestamp != nil {
            return .complete()
        } else {
            if let threadId = operation.threadId {
                if peer.isMonoForum {
                    guard let inputPeer = apiInputPeer(peer) else {
                        return .complete()
                    }
                    guard let inputSubPeer = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer) else {
                        return .complete()
                    }
                    
                    var flags: Int32 = 0
                    var updatedMaxId = operation.topMessageId.id
                    if operation.minTimestamp != nil {
                        flags |= 1 << 2
                        updatedMaxId = 0
                    }
                    if operation.maxTimestamp != nil {
                        flags |= 1 << 3
                        updatedMaxId = 0
                    }
                    flags |= 1 << 0
                    let signal = requestRetryingTransientErrors(network.request(Api.functions.messages.deleteSavedHistory(flags: flags, parentPeer: inputPeer, peer: inputSubPeer, maxId: updatedMaxId, minDate: operation.minTimestamp, maxDate: operation.maxTimestamp)), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteSavedHistory" })
                    |> map { result -> Api.messages.AffectedHistory? in
                        return result
                    }
                    |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, Bool> in
                        return .single(nil)
                    }
                    |> mapToSignal { result -> Signal<Void, Bool> in
                        if let result = result {
                            switch result {
                            case let .affectedHistory(affectedHistoryData):
                                let (pts, ptsCount, offset) = (affectedHistoryData.pts, affectedHistoryData.ptsCount, affectedHistoryData.offset)
                                stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
                                if offset == 0 {
                                    return .fail(true)
                                } else {
                                    return .complete()
                                }
                            }
                        } else {
                            return .fail(true)
                        }
                    }
                    return (signal |> restart)
                    |> `catch` { _ -> Signal<Void, NoError> in
                        return .complete()
                    }
                } else {
                    guard let inputPeer = apiInputPeer(peer) else {
                        return .complete()
                    }
                    return requestRetryingTransientErrors(network.request(Api.functions.messages.deleteTopicHistory(peer: inputPeer, topMsgId: Int32(clamping: threadId))), once: once, logTag: "CloudChatRemoveMessages", describe: { "messages.deleteTopicHistory" })
                    |> map(Optional.init)
                    |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, NoError> in
                        return .single(nil)
                    }
                    |> mapToSignal { result -> Signal<Void, NoError> in
                        if let _ = result {
                        }
                        return .complete()
                    }
                }
            } else {
                var flags: Int32 = 0
                if operation.type == .forEveryone {
                    flags |= 1 << 0
                }
                return requestRetryingTransientErrors(network.request(Api.functions.channels.deleteHistory(flags: flags, channel: inputChannel, maxId: operation.topMessageId.id)), once: once, logTag: "CloudChatRemoveMessages", describe: { "channels.deleteHistory" })
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.Updates?, NoError> in
                    return .single(nil)
                }
                |> mapToSignal { updates -> Signal<Void, NoError> in
                    if let updates = updates {
                        stateManager.addUpdates(updates)
                    }
                    return .complete()
                }
            }
        }
    } else {
        assertionFailure()
        return .complete()
    }
}
