import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

private final class ManagedSynchronizePinnedChatsOperationsHelper {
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

private func withTakenOperation(postbox: Postbox, tag: PeerOperationLogTag, peerId: PeerId, tagLocalIndex: Int32, _ f: @escaping (Transaction, PeerMergedOperationLogEntry?) -> Signal<Void, NoError>) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var result: PeerMergedOperationLogEntry?
        transaction.operationLogUpdateEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, { entry in
            if let entry = entry, let _ = entry.mergedIndex, entry.contents is SynchronizePinnedChatsOperation  {
                result = entry.mergedEntry!
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            } else {
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            }
        })
        
        return f(transaction, result)
        } |> switchToLatest
}

/// On the core path (the Lean sync core on) the entries go to the outbox's machine, a folder's (or the saved chats') one
/// slot after the tag's 2 s delay, merged against the oldest queued base (M6b); otherwise each runs here, 2 s late.
func managedSynchronizePinnedChatsOperations(postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager, tag: PeerOperationLogTag) -> Signal<Void, NoError> {
    if stateManager.usesLeanSyncCore {
        let outboxTag: SyncCoreOutboxTag = tag == OperationLogTags.SynchronizePinnedSavedChats ? .pinnedSavedChats : .pinnedChats
        return syncCoreOutboxLoop(postbox: postbox, stateManager: stateManager, tag: outboxTag, runner: SyncCoreOutboxRunner(pick: .oldest, run: { transaction, entries, _, attempt in
            guard let entry = entries.first, let operation = entry.contents as? SynchronizePinnedChatsOperation else {
                return .complete()
            }
            switch outboxTag {
            case .pinnedSavedChats:
                return synchronizePinnedSavedChats(transaction: transaction, postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: stateManager, operation: operation, once: attempt)
            default:
                return synchronizePinnedChats(transaction: transaction, postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: stateManager, groupId: PeerGroupId(rawValue: Int32(entry.peerId.id._internalGetInt64Value())), operation: operation, once: attempt)
            }
        }))
    }
    return Signal { _ in
        let helper = Atomic<ManagedSynchronizePinnedChatsOperationsHelper>(value: ManagedSynchronizePinnedChatsOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: tag, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, tag: tag, peerId: entry.peerId, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Void, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? SynchronizePinnedChatsOperation {
                            if tag == OperationLogTags.SynchronizePinnedChats {
                                return synchronizePinnedChats(transaction: transaction, postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: stateManager, groupId: PeerGroupId(rawValue: Int32(entry.peerId.id._internalGetInt64Value())), operation: operation)
                            } else if tag == OperationLogTags.SynchronizePinnedSavedChats {
                                return synchronizePinnedSavedChats(transaction: transaction, postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: stateManager, operation: operation)
                            }
                        } else {
                            assertionFailure()
                        }
                    }
                    return .complete()
                })
                |> then(postbox.transaction { transaction -> Void in
                    let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex)
                })
                
                disposable.set((signal |> delay(2.0, queue: Queue.concurrentDefaultQueue())).start())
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

private func synchronizePinnedChats(transaction: Transaction, postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager, groupId: PeerGroupId, operation: SynchronizePinnedChatsOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    let initialRemoteItemIds = operation.previousItemIds
    let initialRemoteItemIdsWithoutSecretChats = initialRemoteItemIds.filter { item in
        switch item {
            case let .peer(peerId):
                return peerId.namespace != Namespaces.Peer.SecretChat
        }
    }
    let localItemIds = transaction.getPinnedItemIds(groupId: groupId)
    let localItemIdsWithoutSecretChats = localItemIds.filter { item in
        switch item {
            case let .peer(peerId):
                return peerId.namespace != Namespaces.Peer.SecretChat
        }
    }
    
    // A transient error is asked again with the backoff; a definite answer (FROZEN_METHOD_INVALID among them) ends the
    // operation, logged (M6's O-6: `retryRequestIfNotFrozen` asked every other definite answer again for ever).
    return requestRetryingTransientErrorsEndingOnDefiniteAnswer(network.request(Api.functions.messages.getPinnedDialogs(folderId: groupId.rawValue)), once: once, logTag: "SynchronizePinnedChats", describe: {
        return "messages.getPinnedDialogs \(groupId.rawValue)"
    })
    |> mapToSignal { dialogs -> Signal<Void, NoError> in
        guard let dialogs else {
            return .complete()
        }
        return postbox.transaction { transaction -> Signal<Void, NoError> in
            var storeMessages: [StoreMessage] = []
            var readStates: [PeerId: [MessageId.Namespace: PeerReadState]] = [:]
            var channelStates: [PeerId: Int32] = [:]
            var channelTopMessages: [PeerId: Int32] = [:]
            var dialogTopMessages: [PeerId: Int32] = [:]
            var notificationSettings: [PeerId: PeerNotificationSettings] = [:]
            var ttlPeriods: [PeerId: CachedPeerAutoremoveTimeout] = [:]
            
            var remoteItemIds: [PinnedItemId] = []
            
            let parsedPeers: AccumulatedPeers
            
            switch dialogs {
            case let .peerDialogs(peerDialogsData):
                let (dialogs, messages, chats, users) = (peerDialogsData.dialogs, peerDialogsData.messages, peerDialogsData.chats, peerDialogsData.users)
                parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
                
            loop: for dialog in dialogs {
                let apiPeer: Api.Peer
                let apiReadInboxMaxId: Int32
                let apiReadOutboxMaxId: Int32
                let apiTopMessage: Int32
                let apiUnreadCount: Int32
                let apiMarkedUnread: Bool
                var apiChannelPts: Int32?
                let apiTtlPeriod: Int32?
                let apiNotificationSettings: Api.PeerNotifySettings
                switch dialog {
                case let .dialog(dialogData):
                    let (flags, peer, topMessage, readInboxMaxId, readOutboxMaxId, unreadCount, peerNotificationSettings, pts, ttlPeriod) = (dialogData.flags, dialogData.peer, dialogData.topMessage, dialogData.readInboxMaxId, dialogData.readOutboxMaxId, dialogData.unreadCount, dialogData.notifySettings, dialogData.pts, dialogData.ttlPeriod)
                    apiPeer = peer
                    apiTopMessage = topMessage
                    apiReadInboxMaxId = readInboxMaxId
                    apiReadOutboxMaxId = readOutboxMaxId
                    apiUnreadCount = unreadCount
                    apiMarkedUnread = (flags & (1 << 3)) != 0
                    apiNotificationSettings = peerNotificationSettings
                    apiChannelPts = pts
                    apiTtlPeriod = ttlPeriod
                case let .dialogCommunity(dialogCommunityData):
                    let peerId = peerIdFromApiCommunityId(dialogCommunityData.communityId)
                    remoteItemIds.append(.peer(peerId))
                    notificationSettings[peerId] = TelegramPeerNotificationSettings(apiSettings: dialogCommunityData.notifySettings)
                    continue loop
                case .dialogFolder:
                    //assertionFailure()
                    continue loop
                }
                
                let peerId: PeerId = apiPeer.peerId
                
                remoteItemIds.append(.peer(peerId))
                
                if readStates[peerId] == nil {
                    readStates[peerId] = [:]
                }
                readStates[peerId]![Namespaces.Message.Cloud] = .idBased(maxIncomingReadId: apiReadInboxMaxId, maxOutgoingReadId: apiReadOutboxMaxId, maxKnownId: apiTopMessage, count: apiUnreadCount, markedUnread: apiMarkedUnread)
                
                if let apiChannelPts = apiChannelPts {
                    channelStates[peerId] = apiChannelPts
                    if apiTopMessage != 0 {
                        channelTopMessages[peerId] = apiTopMessage
                    }
                }
                if apiTopMessage != 0 {
                    dialogTopMessages[peerId] = apiTopMessage
                }
                
                notificationSettings[peerId] = TelegramPeerNotificationSettings(apiSettings: apiNotificationSettings)
                
                ttlPeriods[peerId] = .known(apiTtlPeriod.flatMap(CachedPeerAutoremoveTimeout.Value.init(peerValue:)))
            }
                
                for message in messages {
                    var peerIsForum = false
                    if let peerId = message.peerId, let peer = parsedPeers.get(peerId), peer.isForumOrMonoForum {
                        peerIsForum = true
                    }
                    if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peerIsForum) {
                        storeMessages.append(storeMessage)
                    }
                }
            }
            
            var resultingItemIds: [PinnedItemId]
            if initialRemoteItemIds == localItemIds {
                resultingItemIds = remoteItemIds
            } else {
                let locallyRemovedFromRemoteItemIds = Set(initialRemoteItemIdsWithoutSecretChats).subtracting(Set(localItemIdsWithoutSecretChats))
                let remotelyRemovedItemIds = Set(initialRemoteItemIdsWithoutSecretChats).subtracting(Set(remoteItemIds))
                
                resultingItemIds = localItemIds.filter { !remotelyRemovedItemIds.contains($0) }
                resultingItemIds.append(contentsOf: remoteItemIds.filter { !locallyRemovedFromRemoteItemIds.contains($0) && !resultingItemIds.contains($0) })
            }
            
            // What the top messages reference: resolved before the write on the old path, as its other pages do (asking a
            // transient error again until the server answers; owner, 2026-11-03: "Fix old path too (Recommended)"); on the
            // core path the write goes first and they are follow-ups registered in its transaction (M7b).
            return withResolvedAssociatedMessagesOrStoringFirst(storesFirst: stateManager.usesLeanSyncCore, register: { transaction, messages in
                stateManager.registerStoredReferences(transaction: transaction, messages: messages)
            }, postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: parsedPeers, storeMessages: storeMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Signal<Void, NoError> in
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers.union(with: additionalPeers))
                
                transaction.setPinnedItemIds(groupId: groupId, itemIds: resultingItemIds)
                
                transaction.updateCurrentPeerNotificationSettings(notificationSettings)
                
                for (peerId, autoremoveValue) in ttlPeriods {
                    transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
                        if peerId.namespace == Namespaces.Peer.CloudUser {
                            let current = (current as? CachedUserData) ?? CachedUserData()
                            return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                        } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                            let current = (current as? CachedChannelData) ?? CachedChannelData()
                            return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                        } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                            let current = (current as? CachedGroupData) ?? CachedGroupData()
                            return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                        } else {
                            return current
                        }
                    })
                }
                
                var allPeersWithMessages = Set<PeerId>()
                for message in storeMessages {
                    if !allPeersWithMessages.contains(message.id.peerId) {
                        allPeersWithMessages.insert(message.id.peerId)
                    }
                }
                // Under the proved writes each chat's dialog top is `writeDialogTop`'s, its view read before the tops are
                // stored, as the chat-list page's (`provedDialogTopsRead`).
                // On the core path a channel's state is the channel machine's, as a chat-list page's (M4; phase C4h): a
                // pinned channel without one is handed to it after the write, which writes none.
                let writesChannelStates = !stateManager.usesLeanSyncCore
                var provedTops: [ProvedDialogTop]?
                if ProvedHistoryWrites.current == .lean {
                    var newStates = Set<PeerId>()
                    for (peerId, _) in channelStates where writesChannelStates && channelTopMessages[peerId] != nil && !(transaction.getPeerChatState(peerId) is ChannelState) {
                        newStates.insert(peerId)
                    }
                    provedTops = provedDialogTopsRead(transaction: transaction, tops: dialogTopMessages, newStates: newStates)
                }
                let _ = transaction.addMessages(storeMessages, location: .UpperHistoryBlock)
                let _ = transaction.addMessages(additionalMessages, location: .Random)
                if let provedTops {
                    provedDialogTopsApply(transaction: transaction, tops: provedTops)
                }
                
                // A local read the server has not got yet is kept, and pushed (R-3).
                resetIncomingReadStatesKeepingLocalMarks(transaction: transaction, readStates, context: "pinned chats sync")
                
                var listedWithoutState: [(peerId: PeerId, pts: Int32, reachable: Bool)] = []
                for (peerId, pts) in channelStates {
                    if let _ = transaction.getPeerChatState(peerId) as? ChannelState {
                        // skip changing state
                    } else if !writesChannelStates {
                        listedWithoutState.append((peerId, pts, transaction.getPeer(peerId).flatMap { apiInputChannel($0) } != nil))
                    } else {
                        // The dialog's top is the channel's anchor (F-1), its history below unknown (R1).
                        if let top = channelTopMessages[peerId] {
                            if provedTops != nil {
                                // The proved write moved the anchor already; the state mirrors it.
                                setNewChannelStateMirroringAnchor(transaction: transaction, peerId: peerId, pts: pts)
                            } else {
                                setNewChannelStateFromDialogTop(transaction: transaction, peerId: peerId, pts: pts, topMessageId: top)
                            }
                        } else {
                            transaction.setPeerChatState(peerId, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                        }
                    }
                }
                // A private chat or basic group without an anchor takes its dialog's top (R1); the proved write's did above.
                if provedTops == nil {
                    setFirstHistoryAnchorsFromDialogTops(transaction: transaction, tops: dialogTopMessages)
                }
                
                let channelsHandedOver = Signal<Void, NoError> { subscriber in
                    stateManager.channelsListedWithoutState(listedWithoutState)
                    subscriber.putCompletion()
                    return EmptyDisposable
                }
                if remoteItemIds == resultingItemIds {
                    return channelsHandedOver
                } else {
                    var inputDialogPeers: [Api.InputDialogPeer] = []
                    for itemId in resultingItemIds {
                        switch itemId {
                            case let .peer(peerId):
                                if let peer = transaction.getPeer(peerId), let inputDialogPeer = apiInputDialogPeer(peer) {
                                    inputDialogPeers.append(inputDialogPeer)
                                }
                        }
                    }
                    
                    return channelsHandedOver |> then(requestRetryingTransientErrors(network.request(Api.functions.messages.reorderPinnedDialogs(flags: 1 << 0, folderId: groupId.rawValue, order: inputDialogPeers)), once: once, logTag: "SynchronizePinnedChats", describe: { "messages.reorderPinnedDialogs" })
                    |> `catch` { _ -> Signal<Api.Bool, NoError> in
                        return .single(Api.Bool.boolFalse)
                    }
                    |> mapToSignal { result -> Signal<Void, NoError> in
                        return postbox.transaction { transaction -> Void in
                            // The server holds this list now: a read of its pinned chats sent before is older (owner,
                            // 2026-11-05: "Epoch guard, both (Recommended)"; `setServerPinnedItemIds(since:)`).
                            if case .boolTrue = result {
                                transaction.notePinnedItemsServerWrite(groupId: groupId, itemIds: resultingItemIds)
                            }
                        }
                    })
                }
            })
            |> switchToLatest
        }
        |> switchToLatest
    }
}

private func synchronizePinnedSavedChats(transaction: Transaction, postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager, operation: SynchronizePinnedChatsOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    // The entry's base: the saved chats' pinned order when it was queued (`addSynchronizePinnedSavedChatsOperation`).
    let initialRemoteItemIds = operation.previousItemIds
    // A transient error is asked again with the backoff; a definite answer ends the operation, logged (M6's O-2: any
    // error hung the loop for good, `.never()`).
    return requestRetryingTransientErrorsEndingOnDefiniteAnswer(network.request(Api.functions.messages.getPinnedSavedDialogs()), once: once, logTag: "SynchronizePinnedChats", describe: {
        return "messages.getPinnedSavedDialogs"
    })
    |> mapToSignal { dialogs -> Signal<Void, NoError> in
        guard let dialogs = dialogs else {
            return .complete()
        }
        // The server's order is applied, merged three-way against the entry's base as the root list's sync merges it
        // (M6b): a local change since the base is kept and sent, the rest is the server's (the truth-server plan's
        // decision 7; owner, 2026-11-03: "Fix the loop, both paths (Recommended)"). The answer was thrown away
        // (`let _ = dialogs`): an order pinned elsewhere whose push was lost never reached the app. The dialogs' top
        // messages are not stored, as before (the saved chats' own pages store them).
        return postbox.transaction { transaction -> Signal<Void, NoError> in
            let remoteItemIds: [PinnedItemId]
            let parsedPeers: AccumulatedPeers
            switch dialogs {
            case let .savedDialogs(data):
                parsedPeers = AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users)
                remoteItemIds = data.dialogs.compactMap(pinnedSavedDialogItemId)
            case let .savedDialogsSlice(data):
                parsedPeers = AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users)
                remoteItemIds = data.dialogs.compactMap(pinnedSavedDialogItemId)
            case .savedDialogsNotModified:
                return .complete()
            }
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
            let localItemIds = transaction.getPeerPinnedThreads(peerId: accountPeerId).map { PinnedItemId.peer(PeerId($0)) }
            let resultingItemIds = mergedPinnedItemIds(base: initialRemoteItemIds, local: localItemIds, server: remoteItemIds)
            if resultingItemIds != localItemIds {
                transaction.setPeerPinnedThreads(peerId: accountPeerId, threadIds: resultingItemIds.compactMap { item -> Int64? in
                    if case let .peer(peerId) = item {
                        return peerId.toInt64()
                    }
                    return nil
                })
            }
            if resultingItemIds == remoteItemIds {
                return .complete()
            }
            var inputDialogPeers: [Api.InputDialogPeer] = []
            for itemId in resultingItemIds {
                if case let .peer(peerId) = itemId, let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
                    inputDialogPeers.append(.inputDialogPeer(.init(peer: inputPeer)))
                }
            }
            return requestRetryingTransientErrors(network.request(Api.functions.messages.reorderPinnedSavedDialogs(flags: 1 << 0, order: inputDialogPeers)), once: once, logTag: "SynchronizePinnedChats", describe: { "messages.reorderPinnedSavedDialogs" })
            |> `catch` { _ -> Signal<Api.Bool, NoError> in
                return .single(Api.Bool.boolFalse)
            }
            |> mapToSignal { _ -> Signal<Void, NoError> in
                return .complete()
            }
        }
        |> switchToLatest
    }
}

/// A pinned saved dialog's chat in `messages.getPinnedSavedDialogs`' answer (every dialog it lists is pinned).
private func pinnedSavedDialogItemId(_ dialog: Api.SavedDialog) -> PinnedItemId? {
    switch dialog {
    case let .savedDialog(data):
        return .peer(data.peer.peerId)
    default:
        return nil
    }
}
