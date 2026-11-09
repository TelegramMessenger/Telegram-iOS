import Foundation
import Postbox
import SwiftSignalKit

func managedServiceViews(accountPeerId: PeerId, network: Network, postbox: Postbox, stateManager: AccountStateManager, pendingMessageManager: PendingMessageManager, pendingReferences: PendingMessageReferences) -> (resetPeerHoles: (PeerId) -> Void, disposable: Disposable) {
    let disposable = DisposableSet()
    
    let managedHoles = managedMessageHistoryHoles(accountPeerId: accountPeerId, network: network, postbox: postbox, pendingReferences: pendingReferences, stateManager: stateManager)
    
    disposable.add(managedHoles.1)
    disposable.add(managedChatListHoles(network: network, postbox: postbox, accountPeerId: accountPeerId, stateManager: stateManager).start())
    disposable.add(managedForumTopicListHoles(network: network, postbox: postbox, accountPeerId: accountPeerId, stateManager: stateManager).start())
    if !stateManager.usesLeanSyncCore {
        // On the core path the reference follow-ups' machine fetches the pending topics (M7b, A8).
        disposable.add(managedForumThreadInfoRetries(accountPeerId: accountPeerId, postbox: postbox, network: network).start())
    }
    
    disposable.add((_internal_refreshSeenStories(postbox: postbox, network: network) |> then(.complete() |> suspendAwareDelay(5 * 60 * 60, queue: .mainQueue())) |> restart).start())
    
    return (managedHoles.0, disposable)
}
