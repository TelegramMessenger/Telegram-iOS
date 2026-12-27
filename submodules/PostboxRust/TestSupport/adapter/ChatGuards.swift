import Foundation
import SwiftSignalKit
@testable import Postbox

func chatGuard(_ name: String, _ box: Postbox) {
    first(box.transaction { tx in
        let db = tx.postboxImpl!
        let table = db.chatListTable
        let peer = PeerId(42)
        let index = MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: 3), timestamp: 17)
        switch name {
        case "chat_invalid_inclusion":
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: peer.toInt64())
            let indices = db.chatListIndexTable
            indices.valueBox.set(indices.table, key: key, value: MemoryBuffer(data: Data([0, 2])))
            _ = indices.get(peerId: peer)
        case "chat_invalid_entry", "chat_invalid_all", "chat_invalid_range", "chat_duplicate_groups":
            let key = ValueBoxKey(length: 24)
            key.setInt32(0, value: PeerGroupId.root.rawValue)
            key.setUInt16(4, value: 0)
            key.setInt32(6, value: index.timestamp)
            key.setInt8(10, value: 0)
            key.setInt32(11, value: index.id.id)
            key.setInt64(15, value: peer.toInt64())
            if name == "chat_duplicate_groups" {
                key.setInt8(23, value: 1)
                let groups: [PeerGroupId] = [.root, .group(1)]
                for group in groups {
                    key.setInt32(0, value: group.rawValue)
                    table.valueBox.set(table.table, key: key, value: MemoryBuffer())
                }
                let state = ChatListViewState(postbox: db, currentTransaction: tx,
                    spaces: groups.map { .group(groupId: $0, pinned: .notPinned, predicate: nil) },
                    anchorIndex: .absoluteUpperBound, summaryComponents: .init(), extractCachedData: nil, halfLimit: 4)
                _ = state.sample(postbox: db, currentTransaction: tx)
                return
            }
            key.setInt8(23, value: 3)
            table.valueBox.set(table.table, key: key, value: MemoryBuffer())
            if name == "chat_invalid_all" {
                _ = table.allEntries(groupId: .root)
            } else if name == "chat_invalid_range" {
                _ = table.entriesInRange(groupId: .root, upperBound: .absoluteUpperBound, lowerBound: .absoluteLowerBound)
            } else {
                _ = table.earlierEntries(groupId: .root, index: nil, messageHistoryTable: db.messageHistoryTable,
                    peerChatInterfaceStateTable: db.peerChatInterfaceStateTable, count: 4, predicate: nil)
            }
        case "chat_duplicate_lower", "chat_duplicate_higher":
            var operations: [PeerGroupId: [ChatListOperation]] = [:]
            table.addHole(groupId: .root, hole: ChatListHole(index: index), operations: &operations)
            let state = ChatListViewState(postbox: db, currentTransaction: tx,
                spaces: [.group(groupId: .root, pinned: .notPinned, predicate: nil)],
                anchorIndex: name == "chat_duplicate_lower" ? .absoluteUpperBound : .absoluteLowerBound,
                summaryComponents: .init(), extractCachedData: nil, halfLimit: 4)
            _ = state.replay(postbox: db, currentTransaction: tx, transaction: guardReplay(operations))
        case "chat_unrendered_additional":
            tx.replaceAdditionalChatListItems([ProbeFolderItem([peer.toInt64(), true])])
            let view = MutableChatListView(postbox: db, currentTransaction: tx, groupId: .root, filterPredicate: nil,
                aroundIndex: .absoluteUpperBound, count: 4, summaryComponents: .init(), extractCachedData: nil, accountPeerId: nil)
            _ = ChatListView(view)
        case "chat_dirty_group_cache":
            let stats = db.groupMessageStatsTable
            stats.set(groupId: .root, summary: .init(namespaces: [0: .init(all: .init(messageCount: 1, chatCount: 1))]))
            stats.clearMemoryCache()
        default: preconditionFailure(name)
        }
    })
}

func guardReplay(_ operations: [PeerGroupId: [ChatListOperation]], local: [IntermediateMessageHistoryLocalTagsOperation] = [],
                 timestamps: [PeerId: PeerNotificationSettingsBehaviorTimestamp] = [:],
                 unsent: [IntermediateMessageHistoryUnsentOperation] = [],
                 summaries: [PendingMessageActionsSummaryKey: Int32] = [:],
                 failed: Set<PeerId> = [], subscriptions: [StorySubscriptionsTable.Event] = []) -> PostboxTransaction {
    PostboxTransaction(currentUpdatedState: nil, currentPeerHoleOperations: [:], currentOperationsByPeerId: [:],
        chatListOperations: operations, currentUpdatedChatListInclusions: [:], currentUpdatedPeers: [:],
        currentUpdatedPeerNotificationSettings: [:], currentUpdatedPeerNotificationBehaviorTimestamps: timestamps,
        currentUpdatedCachedPeerData: [:], currentUpdatedPeerPresences: [:], currentUpdatedPeerChatListEmbeddedStates: [],
        currentUpdatedTotalUnreadStates: [:], currentUpdatedTotalUnreadSummaries: [:], alteredInitialPeerCombinedReadStates: [:],
        currentPeerMergedOperationLogOperations: [], currentTimestampBasedMessageAttributesOperations: [],
        unsentMessageOperations: unsent, updatedSynchronizePeerReadStateOperations: [:],
        currentUpdatedGroupSummarySynchronizeOperations: [:], currentPreferencesOperations: [],
        currentOrderedItemListOperations: [:], currentItemCollectionItemsOperations: [:], currentItemCollectionInfosOperations: [],
        currentUpdatedPeerChatStates: [], currentGlobalTagsOperations: [], currentLocalTagsOperations: local, updatedMedia: [:],
        replaceRemoteContactCount: nil, replaceContactPeerIds: nil, currentPendingMessageActionsOperations: [],
        currentUpdatedMessageActionsSummaries: summaries, currentUpdatedMessageTagSummaries: [:], currentUpdatedMessageCounterStats: [:],
        currentInvalidateMessageTagSummaries: [], currentUpdatedPendingPeerNotificationSettings: [], replacedAdditionalChatListItems: nil,
        updatedNoticeEntryKeys: [], updatedCacheEntryKeys: [], currentUpdatedMasterClientId: nil,
        updatedFailedMessagePeerIds: failed, updatedFailedMessageIds: [], updatedGlobalNotificationSettings: false,
        updatedPeerTimeoutAttributes: false, updatedMessageThreadPeerIds: [], updatedPeerThreadCombinedStates: [],
        updatedPeerThreadsSummaries: [], updatedPeerThreadInfos: [], updatedPinnedThreads: [], updatedHiddenPeerIds: false,
        storyGeneralStatesEvents: [], storyPeerStatesEvents: [], storySubscriptionsEvents: subscriptions, storyItemsEvents: [],
        currentStoryTopItemEvents: [], storyEvents: [], updatedTypingDrafts: [:])
}
