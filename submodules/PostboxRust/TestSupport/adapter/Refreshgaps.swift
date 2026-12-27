import Foundation
@testable import Postbox

func refreshgapsProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId(903)
    let id = MessageId(peerId: peer, namespace: 0, id: 9)
    let tag = MessageTags(rawValue: 1)
    let keys: [String: PostboxViewKey] = [
        "global": .globalMessageTags(globalTag: GlobalMessageTags(rawValue: 1), position: MessageIndex(id: id, timestamp: 10), count: 4, groupingPredicate: nil),
        "top": .topChatMessage(peerIds: [peer]),
        "group": .messageGroup(id: id),
        "info": .historyTagInfo(peerId: peer, tag: tag),
        "custom": .historyCustomTagSummariesView(peerId: peer, threadId: nil, namespace: 0),
        "invalid": .invalidatedMessageHistoryTagSummaries(peerId: peer, threadId: nil, tagMask: tag, namespace: 0),
        "local": .localMessageTag(LocalMessageTags(rawValue: 1)),
        "peerState": .peerChatState(peerId: peer),
        "basic": .basicPeer(peer),
        "settings": .peerNotificationSettingsBehaviorTimestampView,
        "sync": .synchronizeGroupMessageStats,
        "associated": .associatedPeerIds(peerIds: [peer]),
        "chats": .allChatListHoles(.root),
        "thread": .messageHistoryThreadHoles(peerId: peer, threadId: 8, namespace: 0),
        "drafts": .allTypingDrafts,
        "messages": .messages([id]),
        "contacts": .contacts(accountPeerId: nil, includePresences: true),
        "interface": .chatInterfaceState(peerId: peer),
        "read": .combinedReadState(peerId: peer, handleThreads: false),
        "story": .peerStoryStats(peerIds: [peer])
    ]
    let selected = op[1] as! [String]
    let views = first(box.transaction { tx in selected.map { postboxViewForKey(postbox: tx.postboxImpl!, key: keys[$0]!) } })
    return op.dropFirst(2).map { action -> [Any] in
        if let entries = action as? [[Any]] {
            _ = storiesProbe(["stories","tx",["replaceItems",903,entries]])
        }
        return first(box.transaction { tx -> [Any] in
            var flags: [String:Bool] = [:]
            var counts: Any = NSNull()
            for (name,view) in zip(selected,views) {
                flags[name] = view.refreshDueToExternalTransaction(postbox: tx.postboxImpl!)
                if let stats = (view.immutableView() as? PeerStoryStatsView)?.storyStats[peer] {
                    counts = [stats.totalCount, stats.unseenCount, stats.hasUnseenCloseFriends, stats.hasLiveItems] as [Any]
                }
            }
            return [flags,counts]
        })
    }
}
