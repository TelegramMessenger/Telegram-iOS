#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func storiesReplace(_ transaction: Transaction, _ tag: PeerOperationLogTag, _ peerId: PeerId, _ add: () -> Void) {
    var indices: [Int32] = []
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        indices.append(entry.tagLocalIndex)
        return true
    })
    for index in indices {
        _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: index)
    }
    add()
}

func observeLinkedSynchStories(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try LinkedSynchEnvironment.observe(input, host: host, configure: { environment in
        environment.tags = ["view": OperationLogTags.SynchronizeViewStories, "peer": OperationLogTags.SynchronizePeerStories]
        environment.describe = { contents in
            if let operation = contents as? SynchronizeViewStoriesOperation {
                return ["view", operation.storyId] as [Any]
            }
            if contents is SynchronizePeerStoriesOperation {
                return "poll"
            }
            return "other"
        }
        for (name, core, mainApp) in [("view", false, true), ("viewShare", true, false)] {
            environment.loops[name] = { [unowned environment] requested in
                managedSynchronizeViewStoriesOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core || requested), mainApp: mainApp)
            }
        }
        for (name, core, mainApp) in [("peer", false, true), ("peerShare", true, false)] {
            environment.loops[name] = { [unowned environment] requested in
                managedSynchronizePeerStoriesOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core || requested), mainApp: mainApp)
            }
        }
    }, perform: { name, action, environment in
        let peerId = synchPeerId(action[1])
        switch name {
        case "view", "replaceView":
            let storyId = synchInt(action[2])
            try environment.transaction { transaction in
                let add = { _internal_addSynchronizeViewStoriesOperation(peerId: peerId, storyId: storyId, transaction: transaction) }
                if name == "view" {
                    add()
                } else {
                    storiesReplace(transaction, OperationLogTags.SynchronizeViewStories, peerId, add)
                }
            }
        case "poll", "replacePoll":
            try environment.transaction { transaction in
                let add = { _internal_addSynchronizePeerStoriesOperation(peerId: peerId, transaction: transaction) }
                if name == "poll" {
                    add()
                } else {
                    storiesReplace(transaction, OperationLogTags.SynchronizePeerStories, peerId, add)
                }
            }
        default:
            throw CocoaError(.featureUnsupported)
        }
    })
}
#endif
