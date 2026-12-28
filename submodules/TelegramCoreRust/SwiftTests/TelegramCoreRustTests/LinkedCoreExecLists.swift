#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func chatHoleEntry(_ fields: [Int64]) -> ChatListHolesEntry {
    let peerId = PeerId(namespace: ._internalFromInt32Value(Int32(fields[3])), id: ._internalFromInt64Value(fields[4]))
    let index = MessageIndex(id: MessageId(peerId: peerId, namespace: Int32(fields[5]), id: Int32(fields[2])), timestamp: Int32(fields[1]))
    return ChatListHolesEntry(groupId: PeerGroupId(rawValue: Int32(fields[0])), hole: ChatListHole(index: index))
}

private func topicHoleEntry(_ value: [Any]) -> ForumTopicListHolesEntry {
    let boundary = (value[1] as? [Int64]).map { StoredPeerThreadCombinedState.Index(timestamp: Int32($0[0]), threadId: $0[1], messageId: Int32($0[2])) }
    return ForumTopicListHolesEntry(peerId: coreExecPeerId(value[0]), index: boundary)
}

private func chatList(_ driver: CoreExecDriver, _ groupId: PeerGroupId) throws -> [Any] {
    let view = try driver.host.first(driver.account.postbox.tailChatListView(groupId: groupId, count: 20, summaryComponents: ChatListEntrySummaryComponents())).0
    return view.entries.map { entry -> Any in
        switch entry {
        case let .MessageEntry(data):
            return coreExecPeerValue(data.renderedPeer.peerId) + [Int64(data.messages.first?.id.id ?? 0), Int64(data.index.pinningIndex.map { Int($0) } ?? -1)]
        case let .HoleEntry(hole):
            return ["hole", Int(hole.index.timestamp), Int(hole.index.id.id)] as [Any]
        }
    }
}

private final class ListLoops {
    var chats: Disposable?
    var topics: Disposable?
}

private func listOps() -> (CoreExecDriver, [Any]) throws -> Bool {
    let loops = ListLoops()
    return { driver, action in
        let postbox = driver.account.postbox
        switch action[0] as! String {
        case "showChats":
            let groupId = PeerGroupId(rawValue: Int32(action[1] as! Int))
            driver.subscriptions.append(postbox.tailChatListView(groupId: groupId, count: 20, summaryComponents: ChatListEntrySummaryComponents()).start())
            if loops.chats == nil {
                let disposable = managedChatListHoles(network: driver.network, postbox: postbox, accountPeerId: driver.account.peerId, stateManager: driver.manager).start()
                loops.chats = disposable
                driver.subscriptions.append(disposable)
            }
        case "hideChats":
            loops.chats?.dispose()
            loops.chats = nil
        case "chatHoleEntries":
            driver.manager!.showChatListHoles((action[1] as! [[Int64]]).map(chatHoleEntry))
        case "chatList":
            driver.observations.append(try chatList(driver, PeerGroupId(rawValue: Int32(action[1] as! Int))))
        case "waitChatHoles":
            let groupId = PeerGroupId(rawValue: Int32(action[1] as! Int))
            let count = action[2] as! Int
            try driver.wait("chat holes \(count)") {
                (try? driver.transaction { $0.allChatListHoles(groupId: groupId).count }) == count
            }
        case "chatHoles":
            let groupId = PeerGroupId(rawValue: Int32(action[1] as! Int))
            driver.observations.append(try driver.transaction { transaction in
                transaction.allChatListHoles(groupId: groupId).map { hole -> [Int64] in
                    [Int64(hole.index.timestamp), Int64(hole.index.id.id)] + coreExecPeerValue(hole.index.id.peerId)
                }
            })
        case "showTopics":
            let peerId = coreExecPeerId(action[1])
            driver.subscriptions.append(postbox.combinedView(keys: [.messageHistoryThreadIndex(id: peerId, summaryComponents: ChatListEntrySummaryComponents())]).start())
            if loops.topics == nil {
                let disposable = managedForumTopicListHoles(network: driver.network, postbox: postbox, accountPeerId: driver.account.peerId, stateManager: driver.manager).start()
                loops.topics = disposable
                driver.subscriptions.append(disposable)
            }
        case "topicHoleEntries":
            driver.manager!.showTopicListHoles((action[1] as! [[Any]]).map(topicHoleEntry))
        case "seedTopic":
            let peerId = coreExecPeerId(action[1])
            let threadId = Int64(action[2] as! Int)
            let top = Int32(action[3] as! Int)
            try driver.transaction { transaction in
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: peerId, info: EngineMessageHistoryThread.Info(title: "old", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: top, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: peerId, threadId: threadId, info: StoredMessageHistoryThreadInfo(data))
            }
        case "topics":
            let peerId = coreExecPeerId(action[1])
            driver.observations.append(try driver.transaction { transaction -> [Any] in
                let items = transaction.getMessageHistoryThreadIndex(peerId: peerId, limit: 100).map { item -> [Int64] in
                    [item.threadId, Int64(item.index.timestamp), Int64(item.index.id.id)]
                }
                let boundary = transaction.getPeerThreadCombinedState(peerId: peerId)?.validIndexBoundary
                return [items, boundary.map { [Int64($0.timestamp), $0.threadId, Int64($0.messageId)] as Any } ?? NSNull()]
            })
        case "waitBoundary":
            let peerId = coreExecPeerId(action[1])
            let messageId = Int32(action[2] as! Int)
            try driver.wait("topic boundary \(messageId)") {
                (try? driver.transaction { $0.getPeerThreadCombinedState(peerId: peerId)?.validIndexBoundary?.messageId }) == messageId
            }
        case "waitChannelPts":
            let peerId = coreExecPeerId(action[1])
            let pts = action[2] as! Int
            try driver.wait("channel pts \(pts)") {
                (try? driver.transaction { ($0.getPeerChatState(peerId) as? ChannelState)?.pts }) == Int32(pts)
            }
        case "quiet":
            Thread.sleep(forTimeInterval: 0.3)
            try driver.settle()
        default:
            return false
        }
        return true
    }
}

func observeLinkedCoreExecLists(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try runLinkedCoreExec(input, host: host, extra: listOps())
}
#endif
