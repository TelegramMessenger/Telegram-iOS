import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

private final class ManagedSynchronizeViewStoriesOperationsHelper {
    /// The running entry of each peer, by its merged index, and its run.
    var operationDisposables: [PeerId: (Int32, Disposable)] = [:]
    
    func update(_ entries: [PeerMergedOperationLogEntry]) -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) {
        var disposeOperations: [Disposable] = []
        var beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)] = []
        
        var validPeerIds: [PeerId] = []
        for entry in entries {
            guard let _ = entry.contents as? SynchronizeViewStoriesOperation else {
                continue
            }
            validPeerIds.append(entry.peerId)
            // An entry already running is not started again (M6's O-3: every view emission started every entry again
            // and overwrote the old run without disposing it, so each emission sent the request again). A newer entry
            // of the peer (a higher story) replaces the running one.
            var replace = false
            if let current = self.operationDisposables[entry.peerId] {
                if current.0 != entry.mergedIndex {
                    disposeOperations.append(current.1)
                    replace = true
                }
            } else {
                replace = true
            }
            if replace {
                let disposable = MetaDisposable()
                self.operationDisposables[entry.peerId] = (entry.mergedIndex, disposable)
                beginOperations.append((entry, disposable))
            }
        }
        
        var removedPeerIds: [PeerId] = []
        for (peerId, info) in self.operationDisposables {
            if !validPeerIds.contains(peerId) {
                removedPeerIds.append(peerId)
                disposeOperations.append(info.1)
            }
        }
        for peerId in removedPeerIds {
            self.operationDisposables.removeValue(forKey: peerId)
        }
        
        return (disposeOperations, beginOperations)
    }
    
    func reset() -> [Disposable] {
        let disposables = Array(self.operationDisposables.values.map(\.1))
        self.operationDisposables.removeAll()
        return disposables
    }
}

private func withTakenOperation(postbox: Postbox, peerId: PeerId, tagLocalIndex: Int32, _ f: @escaping (Transaction, PeerMergedOperationLogEntry?) -> Signal<Void, NoError>) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var result: PeerMergedOperationLogEntry?
        transaction.operationLogUpdateEntry(peerId: peerId, tag: OperationLogTags.SynchronizeViewStories, tagLocalIndex: tagLocalIndex, { entry in
            if let entry = entry, let _ = entry.mergedIndex, entry.contents is SynchronizeViewStoriesOperation  {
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
/// the entries go to the outbox's machine, the highest story of a peer sent (M6b); otherwise each runs here.
func managedSynchronizeViewStoriesOperations(postbox: Postbox, network: Network, stateManager: AccountStateManager, mainApp: Bool = true) -> Signal<Void, NoError> {
    if mainApp && stateManager.usesLeanSyncCore {
        return syncCoreOutboxLoop(postbox: postbox, stateManager: stateManager, tag: .viewedStories, runner: SyncCoreOutboxRunner(pick: .newest, run: { transaction, entries, _, attempt in
            guard let entry = entries.last, let operation = entry.contents as? SynchronizeViewStoriesOperation, let peer = transaction.getPeer(entry.peerId) else {
                return .complete()
            }
            return pushStoriesAreSeen(postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation, once: attempt)
        }))
    }
    return Signal { _ in
        let helper = Atomic<ManagedSynchronizeViewStoriesOperationsHelper>(value: ManagedSynchronizeViewStoriesOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeViewStories, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, peerId: entry.peerId, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Void, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? SynchronizeViewStoriesOperation {
                            if let peer = transaction.getPeer(entry.peerId) {
                                return pushStoriesAreSeen(postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation)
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
                    let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: OperationLogTags.SynchronizeViewStories, tagLocalIndex: entry.tagLocalIndex)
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

private func pushStoriesAreSeen(postbox: Postbox, network: Network, stateManager: AccountStateManager, peer: Peer, operation: SynchronizeViewStoriesOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    return ayuGramPrivacyGated(pushStoriesAreSeenAyuGramSource(postbox: postbox, network: network, stateManager: stateManager, peer: peer, operation: operation, once: once), feature: .stealthStories)
}

private func pushStoriesAreSeenAyuGramSource(postbox: Postbox, network: Network, stateManager: AccountStateManager, peer: Peer, operation: SynchronizeViewStoriesOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    guard let inputPeer = apiInputPeer(peer) else {
        return .complete()
    }
    return requestRetryingTransientErrors(network.request(Api.functions.stories.readStories(peer: inputPeer, maxId: operation.storyId)), once: once, logTag: "SynchronizeViewStories", describe: { "stories.readStories" })
    |> `catch` { _ -> Signal<[Int32], NoError> in
        return .single([])
    }
    |> map { _ -> Void in
        return Void()
    }
}
