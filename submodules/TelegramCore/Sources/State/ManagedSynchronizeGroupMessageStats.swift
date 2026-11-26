import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi


private final class ManagedSynchronizeGroupMessageStatsState {
    private var synchronizeDisposables: [PeerGroupAndNamespace: Disposable] = [:]
    
    func clearDisposables() -> [Disposable] {
        let disposables = Array(self.synchronizeDisposables.values)
        self.synchronizeDisposables.removeAll()
        return disposables
    }
    
    func update(operations: Set<PeerGroupAndNamespace>) -> (removed: [Disposable], added: [(PeerGroupAndNamespace, MetaDisposable)]) {
        var removed: [Disposable] = []
        var added: [(PeerGroupAndNamespace, MetaDisposable)] = []
        
        for (groupAndNamespace, disposable) in self.synchronizeDisposables {
            if !operations.contains(groupAndNamespace) {
                removed.append(disposable)
                self.synchronizeDisposables.removeValue(forKey: groupAndNamespace)
            }
        }
        
        for groupAndNamespace in operations {
            if self.synchronizeDisposables[groupAndNamespace] == nil {
                let disposable = MetaDisposable()
                self.synchronizeDisposables[groupAndNamespace] = disposable
                added.append((groupAndNamespace, disposable))
            }
        }
        
        return (removed, added)
    }
}

/// The flagged chat-list groups' stats, each synchronized as it is flagged. Where the refresh machine runs the pull syncs
/// (`refreshesOnCore`) a newly flagged group is settled at once if it needs no request, and otherwise makes the machine's
/// archive stats due (`synchronizeArchiveStatsOnce` runs every flagged group), held while a catch-up runs.
func managedSynchronizeGroupMessageStats(network: Network, postbox: Postbox, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    return stateManager.refreshesOnCore
    |> take(1)
    |> mapToSignal { refreshesOnCore -> Signal<Void, NoError> in
        if refreshesOnCore {
            return groupMessageStatsRefreshFeed(postbox: postbox, stateManager: stateManager)
        } else {
            return groupMessageStatsLoop(network: network, postbox: postbox)
        }
    }
}

private func groupMessageStatsRefreshFeed(postbox: Postbox, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    return Signal { _ in
        let known = Atomic<Set<PeerGroupAndNamespace>>(value: Set())
        let settles = DisposableSet()
        let disposable = postbox.combinedView(keys: [.synchronizeGroupMessageStats]).start(next: { views in
            let view = views.views[.synchronizeGroupMessageStats] as? SynchronizeGroupMessageStatsView
            let groups = view?.groupsAndNamespaces ?? Set()
            let added = known.with { known -> Set<PeerGroupAndNamespace> in
                return groups.subtracting(known)
            }
            let _ = known.swap(groups)
            if added.isEmpty {
                return
            }
            settles.add((postbox.transaction { transaction -> Bool in
                var needsRequest = false
                for group in added {
                    if synchronizeGroupMessageStatsLocally(transaction: transaction, groupId: group.groupId, namespace: group.namespace) {
                        needsRequest = true
                    }
                }
                return needsRequest
            }).start(next: { needsRequest in
                if needsRequest {
                    stateManager.refreshDue(.archiveStats)
                }
            }))
        })
        return ActionDisposable {
            disposable.dispose()
            settles.dispose()
        }
    }
}

private func groupMessageStatsLoop(network: Network, postbox: Postbox) -> Signal<Void, NoError> {
    return Signal { _ in
        let state = Atomic(value: ManagedSynchronizeGroupMessageStatsState())
        
        let disposable = postbox.combinedView(keys: [.synchronizeGroupMessageStats]).start(next: { views in
            let (removed, added) = state.with { state -> (removed: [Disposable], added: [(PeerGroupAndNamespace, MetaDisposable)]) in
                let view = views.views[.synchronizeGroupMessageStats] as? SynchronizeGroupMessageStatsView
                return state.update(operations: view?.groupsAndNamespaces ?? Set())
            }
            
            for disposable in removed {
                disposable.dispose()
            }
            
            for (groupAndNamespace, disposable) in added {
                let synchronizeOperation = synchronizeGroupMessageStats(postbox: postbox, network: network, groupId: groupAndNamespace.groupId, namespace: groupAndNamespace.namespace, confirmsAfterAnError: true)
                disposable.set(synchronizeOperation.start())
            }
        })
        
        return ActionDisposable {
            disposable.dispose()
            for disposable in state.with({ state -> [Disposable] in
                state.clearDisposables()
            }) {
                disposable.dispose()
            }
        }
    }
}

/// A group's stats: a group outside the cloud namespace or the root is confirmed, one without holes recalculated locally,
/// any other asked for (`messages.getPeerDialogs` of its folder) and its summary reset from the answer. The old path
/// confirms the group after an error too (`confirmsAfterAnError`); the refresh machine keeps a transient failure's flag
/// for its retry. Reports the request's outcome (answered where nothing was asked).
private func synchronizeGroupMessageStats(postbox: Postbox, network: Network, groupId: PeerGroupId, namespace: MessageId.Namespace, confirmsAfterAnError: Bool) -> Signal<RefreshOutcome, NoError> {
    return postbox.transaction { transaction -> Signal<RefreshOutcome, NoError> in
        if !synchronizeGroupMessageStatsLocally(transaction: transaction, groupId: groupId, namespace: namespace) {
            return .single(.answered(nextMillis: nil))
        }
    
        return refreshAnswer(network.request(Api.functions.messages.getPeerDialogs(peers: [.inputDialogPeerFolder(.init(folderId: groupId.rawValue))])))
        |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
            return postbox.transaction { transaction -> RefreshOutcome in
                let outcome: RefreshOutcome
                switch answer {
                case let .error(error):
                    outcome = refreshOutcome(failure: error)
                case let .value(result):
                    outcome = .answered(nextMillis: nil)
                    switch result {
                    case let .peerDialogs(peerDialogsData):
                        let dialogs = peerDialogsData.dialogs
                        for dialog in dialogs {
                            switch dialog {
                                case let .dialogFolder(dialogFolderData):
                                    let (unreadMutedPeersCount, unreadMutedMessagesCount) = (dialogFolderData.unreadMutedPeersCount, dialogFolderData.unreadMutedMessagesCount)
                                    transaction.resetPeerGroupSummary(groupId: groupId, namespace: namespace, summary: PeerGroupUnreadCountersSummary(all: PeerGroupUnreadCounters(messageCount: unreadMutedMessagesCount, chatCount: unreadMutedPeersCount)))
                                case .dialogCommunity:
                                    break
                                case .dialog:
                                    assertionFailure()
                                    break
                            }
                        }
                    }
                }
                if outcome != .failed || confirmsAfterAnError {
                    transaction.confirmSynchronizedPeerGroupMessageStats(groupId: groupId, namespace: namespace)
                }
                return outcome
            }
        }
    }
    |> switchToLatest
}

/// The part of a group's stats that needs no request: a group outside the cloud namespace or the root is confirmed, one
/// without holes recalculated locally (its flag kept, as the old path keeps it). True when the server must be asked.
private func synchronizeGroupMessageStatsLocally(transaction: Transaction, groupId: PeerGroupId, namespace: MessageId.Namespace) -> Bool {
    if namespace != Namespaces.Message.Cloud || groupId == .root {
        transaction.confirmSynchronizedPeerGroupMessageStats(groupId: groupId, namespace: namespace)
        return false
    }
    if !transaction.doesChatListGroupContainHoles(groupId: groupId) {
        transaction.recalculateChatListGroupStats(groupId: groupId)
        return false
    }
    return true
}

/// One refresh of the flagged chat-list groups' stats (launch sync time, Part 4b): every group flagged now, as the old
/// path's view runs each, then one outcome: a failure if any group's request failed (its flag kept), else a refusal if
/// any was refused, else answered (nothing flagged: answered with no request).
func synchronizeArchiveStatsOnce(postbox: Postbox, network: Network) -> Signal<RefreshOutcome, NoError> {
    return postbox.combinedView(keys: [.synchronizeGroupMessageStats])
    |> take(1)
    |> map { views -> [PeerGroupAndNamespace] in
        let view = views.views[.synchronizeGroupMessageStats] as? SynchronizeGroupMessageStatsView
        return Array(view?.groupsAndNamespaces ?? Set())
    }
    |> mapToSignal { groups -> Signal<RefreshOutcome, NoError> in
        if groups.isEmpty {
            return .single(.answered(nextMillis: nil))
        }
        return combineLatest(groups.map { group in
            return synchronizeGroupMessageStats(postbox: postbox, network: network, groupId: group.groupId, namespace: group.namespace, confirmsAfterAnError: false)
            |> take(1)
        })
        |> map { outcomes -> RefreshOutcome in
            if outcomes.contains(.failed) {
                return .failed
            } else if outcomes.contains(.refused) {
                return .refused
            } else {
                return .answered(nextMillis: nil)
            }
        }
    }
}
