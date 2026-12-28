#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func statsGroup(_ value: Any) -> PeerGroupId {
    PeerGroupId(rawValue: synchInt(value))
}

private func statsFlags(_ environment: LinkedSynchEnvironment) throws -> [[Int32]] {
    let views = try environment.host.first(environment.postbox.combinedView(keys: [.synchronizeGroupMessageStats]))
    let view = views.views[.synchronizeGroupMessageStats] as! SynchronizeGroupMessageStatsView
    return view.groupsAndNamespaces.map { [$0.groupId.rawValue, $0.namespace] }.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
}

private func statsSummary(_ environment: LinkedSynchEnvironment, _ groupId: PeerGroupId) throws -> Any {
    let (view, _) = try environment.host.first(environment.postbox.tailChatListView(groupId: .root, count: 10, summaryComponents: ChatListEntrySummaryComponents()))
    guard let entry = view.groupEntries.first(where: { $0.groupId == groupId }) else {
        return "noGroup"
    }
    guard let counters = entry.unreadState.namespaces[Namespaces.Message.Cloud] else {
        return [0, 0] as [Any]
    }
    return [counters.all.messageCount, counters.all.chatCount] as [Any]
}

private func statsOutcome(_ outcome: RefreshOutcome) -> String {
    switch outcome {
    case .answered:
        return "answered"
    case .failed:
        return "failed"
    case .refused:
        return "refused"
    }
}

func observeLinkedSynchStats(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try LinkedSynchEnvironment.observe(input, host: host, configure: { environment in
        environment.loops["stats"] = { [unowned environment] core in
            managedSynchronizeGroupMessageStats(network: environment.network, postbox: environment.postbox, stateManager: try environment.manager(core: core))
        }
    }, perform: { name, action, environment in
        switch name {
        case "message":
            let id = MessageId(peerId: synchPeerId(action[1]), namespace: Namespaces.Message.Cloud, id: 1)
            let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "m", attributes: [], media: [])
            try environment.transaction { transaction in
                _ = transaction.addMessages([message], location: .Random)
            }
        case "fill":
            let groupId = statsGroup(action[1])
            try environment.transaction { transaction in
                for hole in transaction.allChatListHoles(groupId: groupId) {
                    transaction.replaceChatListHole(groupId: groupId, index: hole.index, hole: nil)
                }
            }
        case "hole":
            let groupId = statsGroup(action[1])
            try environment.transaction { $0.addChatListHole(groupId: groupId, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(1), namespace: Namespaces.Message.Cloud, id: 1), timestamp: 10))) }
        case "setSummary":
            let groupId = statsGroup(action[1])
            let messages = synchInt(action[2])
            let chats = synchInt(action[3])
            try environment.transaction { $0.resetPeerGroupSummary(groupId: groupId, namespace: Namespaces.Message.Cloud, summary: PeerGroupUnreadCountersSummary(all: PeerGroupUnreadCounters(messageCount: messages, chatCount: chats))) }
        case "flag":
            let groupId = statsGroup(action[1])
            let namespace = synchInt(action[2])
            try environment.transaction { $0.setNeedsPeerGroupMessageStatsSynchronization(groupId: groupId, namespace: namespace) }
        case "confirm":
            let groupId = statsGroup(action[1])
            let namespace = synchInt(action[2])
            try environment.transaction { $0.confirmSynchronizedPeerGroupMessageStats(groupId: groupId, namespace: namespace) }
        case "flags":
            environment.trace.append(try statsFlags(environment))
        case "waitFlags":
            let count = Int(synchInt(action[1]))
            environment.trace.append(["flags", try environment.wait { try statsFlags(environment).count == count }] as [Any])
        case "summary":
            environment.trace.append(try statsSummary(environment, statsGroup(action[1])))
        case "waitSummary":
            let groupId = statsGroup(action[1])
            let count = synchInt(action[2])
            environment.wait {
                ((try? statsSummary(environment, groupId)) as? [Any]).map { synchInt($0[0]) == count } ?? false
            }
            environment.trace.append(try statsSummary(environment, groupId))
        case "once":
            let outcome = try environment.host.first(synchronizeArchiveStatsOnce(postbox: environment.postbox, network: environment.network))
            environment.trace.append(statsOutcome(outcome))
        case "refreshEnvironment":
            try environment.manager(core: true).setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: [.archiveStats]))
        default:
            throw CocoaError(.featureUnsupported)
        }
    })
}
#endif
