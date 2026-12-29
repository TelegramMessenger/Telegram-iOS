import Postbox
import SwiftSignalKit

public typealias EngineStoredMessageHistoryThreadInfo = StoredMessageHistoryThreadInfo

extension TelegramEngine {
    public func unreadCounts(items: [EngineRawUnreadMessageCountsItem]) -> Signal<EngineRawUnreadMessageCountsView, NoError> {
        return self.account.postbox.unreadMessageCountsView(items: items)
    }

    public func withStoredData<Result>(_ body: @escaping (borrowing EngineStoredData) -> Result) -> Signal<Result, NoError> {
        let decode = self.account.postbox.seedConfiguration.decodeDisplayPeerAsRegularChat
        return self.account.postbox.transaction { transaction in
            return body(EngineStoredData(transaction: transaction, decodeDisplayPeerAsRegularChat: decode))
        }
    }
}

public struct EngineStoredData: ~Copyable {
    let transaction: Transaction
    let decodeDisplayPeerAsRegularChat: (EngineCachedPeerData) -> Bool

    public func peer(_ id: EnginePeer.Id) -> EngineRawPeer? {
        return self.transaction.getPeer(id)
    }

    public func cachedPeerData(_ id: EnginePeer.Id) -> EngineCachedPeerData? {
        return self.transaction.getPeerCachedData(peerId: id)
    }

    public func isContact(_ id: EnginePeer.Id) -> Bool {
        return self.transaction.isPeerContact(peerId: id)
    }

    public func presence(_ id: EnginePeer.Id) -> EngineRawPeerPresence? {
        return self.transaction.getPeerPresence(peerId: id)
    }

    public func displaysAsRegularChat(_ id: EnginePeer.Id) -> Bool {
        return self.transaction.getPeerCachedData(peerId: id).map(self.decodeDisplayPeerAsRegularChat) ?? false
    }

    public func preference(_ id: EngineDataBuffer) -> EnginePreferencesEntry? {
        return self.transaction.getPreferencesEntry(key: id)
    }

    public func globalNotificationSettings() -> EngineRawGlobalNotificationSettings {
        return self.transaction.getGlobalNotificationSettings()
    }

    public func notificationSettings(_ id: EnginePeer.Id) -> EngineRawPeerNotificationSettings? {
        return self.transaction.getPeerNotificationSettings(id: id)
    }

    public func chatListPeerIds(groupId: EnginePeerGroupId) -> [EnginePeer.Id] {
        return self.transaction.chatListGetAllPeerIds(groupId: groupId)
    }

    public func chatListIndex(_ id: EnginePeer.Id) -> (EnginePeerGroupId, EngineChatListIndex)? {
        return self.transaction.getPeerChatListIndex(id)
    }

    public func inclusionGroup(_ id: EnginePeer.Id) -> EnginePeerGroupId? {
        return self.transaction.getPeerChatListInclusion(id).groupId
    }

    public func pinnedItems(groupId: EnginePeerGroupId) -> [EnginePinnedItemId] {
        return self.transaction.getPinnedItemIds(groupId: groupId)
    }

    public func pinnedThreads(peerId: EnginePeer.Id) -> [Int64] {
        return self.transaction.getPeerPinnedThreads(peerId: peerId)
    }

    public func readState(_ id: EnginePeer.Id) -> EngineCombinedPeerReadState? {
        return self.transaction.getCombinedPeerReadState(id)
    }

    public func counterStats(_ key: EngineMessageCounterKey) -> EngineMessageCounterStats? {
        return self.transaction.getMessageCounterStats(key)
    }

    public func threadIndex(peerId: EnginePeer.Id, limit: Int) -> [(threadId: Int64, index: EngineMessage.Index, info: EngineStoredMessageHistoryThreadInfo)] {
        return self.transaction.getMessageHistoryThreadIndex(peerId: peerId, limit: limit)
    }

    public func threadInfo(peerId: EnginePeer.Id, threadId: Int64) -> EngineStoredMessageHistoryThreadInfo? {
        return self.transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)
    }

    public func topThreadMessage(peerId: EnginePeer.Id, threadId: Int64, namespaces: Set<EngineMessage.Id.Namespace>) -> EngineMessage.Index? {
        return self.transaction.getMessageHistoryThreadTopMessage(peerId: peerId, threadId: threadId, namespaces: namespaces)
    }

    public func message(_ id: EngineMessage.Id) -> EngineRawMessage? {
        return self.transaction.getMessage(id)
    }

    public func messages(peerId: EnginePeer.Id, namespace: EngineMessage.Id.Namespace, from: EngineMessage.Index, includeFrom: Bool, to: EngineMessage.Index, limit: Int) -> [EngineRawMessage] {
        return self.transaction.getMessages(peerId: peerId, namespace: namespace, from: from, includeFrom: includeFrom, to: to, limit: limit)
    }

    public func scanTopMessages(peerId: EnginePeer.Id, namespace: EngineMessage.Id.Namespace, limit: Int, _ visit: (EngineRawMessage) -> Bool) {
        self.transaction.scanTopMessages(peerId: peerId, namespace: namespace, limit: limit, visit)
    }

    public func scanMessages(peerId: EnginePeer.Id, namespace: EngineMessage.Id.Namespace? = nil, _ visit: (EngineRawMessage) -> Bool) {
        self.transaction.withAllMessages(peerId: peerId, namespace: namespace, visit)
    }

    public func story(_ id: EngineStoryId) -> EngineCodableEntry? {
        return self.transaction.getStory(id: id)
    }

    public func storyForwardInfo(_ info: Stories.Item.ForwardInfo) -> EngineStoryItem.ForwardInfo? {
        return EngineStoryItem.ForwardInfo(info, transaction: self.transaction)
    }

    public func collectionInfo(_ id: EngineItemCollectionId) -> EngineRawItemCollectionInfo? {
        return self.transaction.getItemCollectionInfo(collectionId: id)
    }

    public func collectionItems(_ id: EngineItemCollectionId) -> [EngineRawItemCollectionItem] {
        return self.transaction.getItemCollectionItems(collectionId: id)
    }

    public func orderedItem(collectionId: Int32, itemId: EngineMemoryBuffer) -> EngineOrderedItemListEntry? {
        return self.transaction.getOrderedItemListItem(collectionId: collectionId, itemId: itemId)
    }

    public func orderedItems(collectionId: Int32) -> [EngineOrderedItemListEntry] {
        return self.transaction.getOrderedListItems(collectionId: collectionId)
    }

    public func orderedItemIds(collectionId: Int32) -> [EngineMemoryBuffer] {
        return self.transaction.getOrderedListItemIds(collectionId: collectionId)
    }

    public func cachedItem(_ id: EngineItemCacheEntryId) -> EngineCodableEntry? {
        return self.transaction.retrieveItemCacheEntry(id: id)
    }
}
