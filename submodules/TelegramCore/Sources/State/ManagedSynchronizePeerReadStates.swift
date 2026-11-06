import Foundation
import Postbox
import SwiftSignalKit

private final class SynchronizePeerReadStatesContextImpl {
    private final class Operation {
        let operation: PeerReadStateSynchronizationOperation
        let disposable: Disposable
        
        init(
            operation: PeerReadStateSynchronizationOperation,
            disposable: Disposable
        ) {
            self.operation = operation
            self.disposable = disposable
        }
        
        deinit {
            self.disposable.dispose()
        }
    }
    
    private let queue: Queue
    private let network: Network
    private let postbox: Postbox
    private let stateManager: AccountStateManager
    
    private var disposable: Disposable?
    
    private var currentState: [PeerId : PeerReadStateSynchronizationOperation] = [:]
    private var activeOperations: [PeerId: Operation] = [:]
    private var pendingOperations: [PeerId: PeerReadStateSynchronizationOperation] = [:]
    /// Each chat's failures in a row, for the backoff before its operation runs again (R-4).
    private var failures: [PeerId: Int] = [:]
    
    init(queue: Queue, network: Network, postbox: Postbox, stateManager: AccountStateManager) {
        self.queue = queue
        self.network = network
        self.postbox = postbox
        self.stateManager = stateManager
        
        self.disposable = (postbox.synchronizePeerReadStatesView()
        |> deliverOn(self.queue)).start(next: { [weak self] view in
            guard let strongSelf = self else {
                return
            }
            strongSelf.currentState = view.operations
            strongSelf.update()
        })
    }
    
    deinit {
        self.disposable?.dispose()
    }
    
    func dispose() {
    }
    
    private func update() {
        let peerIds = Set(self.currentState.keys).union(Set(self.pendingOperations.keys))
        
        for peerId in peerIds {
            var maybeOperation: PeerReadStateSynchronizationOperation?
            if let operation = self.currentState[peerId] {
                maybeOperation = operation
                Logger.shared.log("SynchronizePeerReadStates", "\(peerId): take new operation \(operation)")
            } else if let operation = self.pendingOperations[peerId] {
                maybeOperation = operation
                self.pendingOperations.removeValue(forKey: peerId)
                Logger.shared.log("SynchronizePeerReadStates", "\(peerId): retrieve pending operation \(operation)")
            }
            
            if let operation = maybeOperation {
                if let current = self.activeOperations[peerId] {
                    if current.operation != operation {
                        Logger.shared.log("SynchronizePeerReadStates", "\(peerId): store pending operation \(operation) (active is \(current.operation))")
                        self.pendingOperations[peerId] = operation
                    } else {
                        Logger.shared.log("SynchronizePeerReadStates", "\(peerId): do nothing, no change in \(operation)")
                    }
                } else {
                    Logger.shared.log("SynchronizePeerReadStates", "\(peerId): begin operation \(operation)")
                    let operationDisposable = MetaDisposable()
                    let activeOperation = Operation(
                        operation: operation,
                        disposable: operationDisposable
                    )
                    self.activeOperations[peerId] = activeOperation
                    let signal: Signal<Never, PeerReadStateValidationError>
                    switch operation {
                    case .Validate:
                        signal = synchronizePeerReadState(network: self.network, postbox: self.postbox, stateManager: self.stateManager, peerId: peerId, push: false, validate: true)
                        |> ignoreValues
                    case let .Push(_, thenSync):
                        signal = synchronizePeerReadState(network: self.network, postbox: self.postbox, stateManager: stateManager, peerId: peerId, push: true, validate: thenSync)
                        |> ignoreValues
                    }
                    let queue = self.queue
                    operationDisposable.set((signal
                    |> deliverOn(self.queue)).start(error: { [weak self, weak activeOperation, weak operationDisposable] _ in
                        guard let strongSelf = self else {
                            return
                        }
                        if let activeOperation = activeOperation {
                            if let current = strongSelf.activeOperations[peerId], current === activeOperation {
                                // Run again after the account's backoff, not at once (R-4): the chat stays busy
                                // meanwhile, and a newer operation waits as pending.
                                let failures = (strongSelf.failures[peerId] ?? 0) + 1
                                strongSelf.failures[peerId] = failures
                                let retryDelay = readStateRetryDelay(failures: failures)
                                Logger.shared.log("SynchronizePeerReadStates", "\(peerId): operation retry \(operation) in \(retryDelay) s (failure \(failures))")
                                operationDisposable?.set((Signal<Void, NoError>.single(Void())
                                |> delay(retryDelay, queue: queue)).start(completed: { [weak self, weak activeOperation] in
                                    guard let strongSelf = self, let activeOperation = activeOperation else {
                                        return
                                    }
                                    if let current = strongSelf.activeOperations[peerId], current === activeOperation {
                                        strongSelf.activeOperations.removeValue(forKey: peerId)
                                        strongSelf.update()
                                    }
                                }))
                            }
                        }
                    }, completed: { [weak self, weak activeOperation] in
                        guard let strongSelf = self else {
                            return
                        }
                        if let activeOperation = activeOperation {
                            if let current = strongSelf.activeOperations[peerId], current === activeOperation {
                                Logger.shared.log("SynchronizePeerReadStates", "\(peerId): operation completed \(operation)")
                                strongSelf.failures.removeValue(forKey: peerId)
                                strongSelf.activeOperations.removeValue(forKey: peerId)
                                strongSelf.update()
                            }
                        }
                    }))
                }
            }
        }
    }
}

private final class SynchronizePeerReadStatesStatesContext {
    private let queue: Queue
    private let impl: QueueLocalObject<SynchronizePeerReadStatesContextImpl>
    
    init(network: Network, postbox: Postbox, stateManager: AccountStateManager) {
        self.queue = Queue()
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return SynchronizePeerReadStatesContextImpl(queue: queue, network: network, postbox: postbox, stateManager: stateManager)
        })
    }
    
    func dispose() {
        self.impl.with { impl in
            impl.dispose()
        }
    }
}

/// On the core path (the Lean sync core on) the stored operations go to the read state's machine, which runs them (M6a,
/// `syncCoreReadStateOperations`); otherwise each runs here.
func managedSynchronizePeerReadStates(network: Network, postbox: Postbox, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    if stateManager.usesLeanSyncCore {
        return syncCoreReadStateOperations(postbox: postbox, stateManager: stateManager)
    }
    return Signal { _ in
        let context = SynchronizePeerReadStatesStatesContext(network: network, postbox: postbox, stateManager: stateManager)
        
        return ActionDisposable {
            context.dispose()
        }
    }
}

/// The core path's feed: each state of the synchronize-read-state table, every operation with the chat's local mark,
/// handed to the read state's machine (`AccountStateManager.showReadStates`).
private func syncCoreReadStateOperations(postbox: Postbox, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    return Signal { _ in
        let disposable = (postbox.synchronizePeerReadStatesView()
        |> mapToSignal { view -> Signal<[SyncCoreReadStateSlot: SyncCoreReadStateStored], NoError> in
            let operations = view.operations
            return postbox.transaction { transaction -> [SyncCoreReadStateSlot: SyncCoreReadStateStored] in
                var stored: [SyncCoreReadStateSlot: SyncCoreReadStateStored] = [:]
                for (peerId, operation) in operations {
                    stored[SyncCoreReadStateSlot(peerId: peerId, threadId: nil)] = syncCoreStoredReadState(transaction: transaction, peerId: peerId, operation: operation)
                }
                return stored
            }
        }).start(next: { stored in
            stateManager.showReadStates(stored, threads: false)
        })
        return ActionDisposable {
            disposable.dispose()
        }
    }
}
