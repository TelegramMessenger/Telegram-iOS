import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import NetworkPrimitives

private final class ManagedSynchronizeMarkAllUnseenPersonalMessagesOperationsHelper {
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

private func withTakenOperation<T>(postbox: Postbox, peerId: PeerId, operationType: T.Type, tag: PeerOperationLogTag, tagLocalIndex: Int32, _ f: @escaping (Transaction, PeerMergedOperationLogEntry?) -> Signal<Void, NoError>) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var result: PeerMergedOperationLogEntry?
        transaction.operationLogUpdateEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, { entry in
            if let entry = entry, let _ = entry.mergedIndex, entry.contents is T  {
                result = entry.mergedEntry!
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            } else {
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            }
        })
        
        return f(transaction, result)
    }
    |> switchToLatest
}

/// On the core path (the Lean sync core on) the stored read-alls go to the counters machine, which sends each and
/// acknowledges it in its commit (`syncCoreStoredReadAlls`, unread counters plan 3); otherwise each runs here. The same
/// for the reactions' and poll votes' loops below.
func managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: Postbox, network: Network, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    if stateManager.usesLeanSyncCore {
        return syncCoreStoredReadAlls(postbox: postbox, stateManager: stateManager, kind: .mention)
    }
    return Signal { _ in
        let tag: PeerOperationLogTag = OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
        
        let helper = Atomic<ManagedSynchronizeMarkAllUnseenPersonalMessagesOperationsHelper>(value: ManagedSynchronizeMarkAllUnseenPersonalMessagesOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: tag, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, peerId: entry.peerId, operationType: SynchronizeMarkAllUnseenPersonalMessagesOperation.self, tag: tag, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Void, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation {
                            return synchronizeMarkAllUnseen(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, peerId: entry.peerId, operation: operation)
                        } else {
                            assertionFailure()
                        }
                    }
                    return .complete()
                })
                    |> then(postbox.transaction { transaction -> Void in
                        let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex)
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

/// The core path's feed (unread counters plan 3, Task 10): the read-alls of `kind` the log holds, each with the version
/// its read left on the key, handed to the counters machine (`AccountStateManager.showStoredReadAlls`), which sends each
/// once the key's running one ended and acknowledges it in its commit (`MessageCounterExecutors.swift`, "Read-alls").
private func syncCoreStoredReadAlls(postbox: Postbox, stateManager: AccountStateManager, kind: MessageCounterKind) -> Signal<Void, NoError> {
    return Signal { _ in
        let disposable = postbox.mergedOperationLogView(tag: messageCounterReadAllTag(kind), limit: syncCoreOutboxViewLimit).start(next: { view in
            var stored: [MessageCounterKey: MessageCounterStoredReadAll] = [:]
            for entry in view.entries {
                guard let found = messageCounterStoredReadAll(peerId: entry.peerId, tagLocalIndex: entry.tagLocalIndex, contents: entry.contents, kind: kind) else {
                    continue
                }
                if let current = stored[found.key], current.tagLocalIndex > found.readAll.tagLocalIndex {
                    continue
                }
                stored[found.key] = found.readAll
            }
            stateManager.showStoredReadAlls(kind: kind, stored: stored)
        })
        return ActionDisposable {
            disposable.dispose()
        }
    }
}

/// A mentions "mark all read": `messages.readMentions` of the chat or, with a thread, its topic (a monoforum thread keeps
/// no mentions, and the request has no saved peer), repeated while the server reports more (`applyMarkAllUnseenAnswer`).
private func synchronizeMarkAllUnseen(transaction: Transaction, postbox: Postbox, network: Network, stateManager: AccountStateManager, peerId: PeerId, operation: SynchronizeMarkAllUnseenPersonalMessagesOperation) -> Signal<Void, NoError> {
    let key = MessageCounterKey(peerId: peerId, threadId: operation.threadId, kind: .mention)
    guard let request = messageCounterReadAllRequest(transaction: transaction, network: network, key: key) else {
        return .complete()
    }

    let signal = requestRetryingTransientErrors(request, logTag: "SynchronizeMarkAllUnseen", describe: { "messages.readMentions" })
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, Bool> in
        return .fail(true)
    }
    |> mapToSignal { result -> Signal<Void, Bool> in
        return applyMarkAllUnseenAnswer(result, postbox: postbox, stateManager: stateManager, peerId: peerId, key: key, counterVersion: operation.counterVersion)
    }
    return (signal |> restart)
    |> `catch` { _ -> Signal<Void, NoError> in
        return .complete()
    }
}

/// A "mark all read" answer: its pts (a channel's is the channel's), then the next round while the server reports more
/// (`offset`), or the end (`.fail(true)`), which first confirms the counter key the read zeroed if nothing moved it
/// since. A failed request ends the read without confirming.
private func applyMarkAllUnseenAnswer(_ result: Api.messages.AffectedHistory?, postbox: Postbox, stateManager: AccountStateManager, peerId: PeerId, key: MessageCounterKey, counterVersion: Int32?) -> Signal<Void, Bool> {
    guard let result else {
        return .fail(true)
    }
    switch result {
    case let .affectedHistory(affectedHistoryData):
        let (pts, ptsCount, offset) = (affectedHistoryData.pts, affectedHistoryData.ptsCount, affectedHistoryData.offset)
        stateManager.addUpdateGroups([messageCounterReadAllPtsGroup(peerId: peerId, pts: pts, ptsCount: ptsCount)])
        if offset == 0 {
            return postbox.transaction { transaction -> Void in
                confirmMessageCounterReadAll(transaction: transaction, key: key, version: counterVersion)
            }
            |> castError(Bool.self)
            |> mapToSignal { _ -> Signal<Void, Bool> in
                return .fail(true)
            }
        } else {
            return .complete()
        }
    }
}

func managedSynchronizeMarkAllUnseenReactionsOperations(postbox: Postbox, network: Network, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    if stateManager.usesLeanSyncCore {
        return syncCoreStoredReadAlls(postbox: postbox, stateManager: stateManager, kind: .reaction)
    }
    return Signal { _ in
        let tag: PeerOperationLogTag = OperationLogTags.SynchronizeMarkAllUnseenReactions
        
        let helper = Atomic<ManagedSynchronizeMarkAllUnseenPersonalMessagesOperationsHelper>(value: ManagedSynchronizeMarkAllUnseenPersonalMessagesOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: tag, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, peerId: entry.peerId, operationType: SynchronizeMarkAllUnseenReactionsOperation.self, tag: tag, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Void, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? SynchronizeMarkAllUnseenReactionsOperation {
                            return synchronizeMarkAllUnseenReactions(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, peerId: entry.peerId, operation: operation)
                        } else {
                            assertionFailure()
                        }
                    }
                    return .complete()
                })
                    |> then(postbox.transaction { transaction -> Void in
                        let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex)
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

private func synchronizeMarkAllUnseenReactions(transaction: Transaction, postbox: Postbox, network: Network, stateManager: AccountStateManager, peerId: PeerId, operation: SynchronizeMarkAllUnseenReactionsOperation) -> Signal<Void, NoError> {
    guard let request = messageCounterReadAllRequest(transaction: transaction, network: network, key: MessageCounterKey(peerId: peerId, threadId: operation.threadId, kind: .reaction)) else {
        return .complete()
    }

    let signal = requestRetryingTransientErrors(request, logTag: "SynchronizeMarkAllUnseen", describe: { "messages.readReactions" })
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, Bool> in
        return .fail(true)
    }
    |> mapToSignal { result -> Signal<Void, Bool> in
        return applyMarkAllUnseenAnswer(result, postbox: postbox, stateManager: stateManager, peerId: peerId, key: MessageCounterKey(peerId: peerId, threadId: operation.threadId, kind: .reaction), counterVersion: operation.counterVersion)
    }
    return (signal |> restart)
    |> `catch` { _ -> Signal<Void, NoError> in
        return .complete()
    }
}

func managedSynchronizeMarkAllUnseenPollVotesOperations(postbox: Postbox, network: Network, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    if stateManager.usesLeanSyncCore {
        return syncCoreStoredReadAlls(postbox: postbox, stateManager: stateManager, kind: .pollVote)
    }
    return Signal { _ in
        let tag: PeerOperationLogTag = OperationLogTags.SynchronizeMarkAllUnseenPollVotes
        
        let helper = Atomic<ManagedSynchronizeMarkAllUnseenPersonalMessagesOperationsHelper>(value: ManagedSynchronizeMarkAllUnseenPersonalMessagesOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: tag, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, peerId: entry.peerId, operationType: SynchronizeMarkAllUnseenReactionsOperation.self, tag: tag, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Void, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? SynchronizeMarkAllUnseenReactionsOperation {
                            return synchronizeMarkAllUnseenPollVotes(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, peerId: entry.peerId, operation: operation)
                        } else {
                            assertionFailure()
                        }
                    }
                    return .complete()
                })
                    |> then(postbox.transaction { transaction -> Void in
                        let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex)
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

private func synchronizeMarkAllUnseenPollVotes(transaction: Transaction, postbox: Postbox, network: Network, stateManager: AccountStateManager, peerId: PeerId, operation: SynchronizeMarkAllUnseenReactionsOperation) -> Signal<Void, NoError> {
    guard let request = messageCounterReadAllRequest(transaction: transaction, network: network, key: MessageCounterKey(peerId: peerId, threadId: operation.threadId, kind: .pollVote)) else {
        return .complete()
    }

    let signal = requestRetryingTransientErrors(request, logTag: "SynchronizeMarkAllUnseen", describe: { "messages.readPollVotes" })
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, Bool> in
        return .fail(true)
    }
    |> mapToSignal { result -> Signal<Void, Bool> in
        return applyMarkAllUnseenAnswer(result, postbox: postbox, stateManager: stateManager, peerId: peerId, key: MessageCounterKey(peerId: peerId, threadId: operation.threadId, kind: .pollVote), counterVersion: operation.counterVersion)
    }
    return (signal |> restart)
    |> `catch` { _ -> Signal<Void, NoError> in
        return .complete()
    }
}

func markUnseenReactionOrPollVotesMessage(transaction: Transaction, id: MessageId, addSynchronizeAction: Bool) {
    if let message = transaction.getMessage(id) {
        var consume = false
        inner: for attribute in message.attributes {
            if let attribute = attribute as? ReactionsMessageAttribute, attribute.hasUnseen {
                consume = true
                break inner
            }
        }
        inner: for media in message.media {
            if let poll = media as? TelegramMediaPoll, poll.results.hasUnseenVotes == true {
                consume = true
                break inner
            }
        }
        
        if consume {
            transaction.updateMessage(id, update: { currentMessage in
                var attributes = currentMessage.attributes
                loop: for j in 0 ..< attributes.count {
                    if let attribute = attributes[j] as? ReactionsMessageAttribute {
                        attributes[j] = attribute.withAllSeen()
                        break loop
                    }
                }
                var media = currentMessage.media
                loop: for j in 0 ..< media.count {
                    if let poll = media[j] as? TelegramMediaPoll {
                        media[j] = poll.withoutUnreadResults()
                        break loop
                    }
                }
                let tags = currentMessage.tags
                return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: media))
            })
            
            if addSynchronizeAction {
                transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: id, action: ReadReactionAction())
            }
        }
    }
}
