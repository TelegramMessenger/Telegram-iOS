import Foundation

extension Transaction {
    /// Whether `peerId`'s message history has been set up. Unlike `getHoles`, this does not set it up: the first
    /// touch of an untouched history adds a hole over all of it.
    public func isMessageHistoryInitialized(peerId: PeerId) -> Bool {
        assert(!self.disposed)
        return self.postbox?.messageHistoryMetadataTable.isInitialized(peerId) ?? false
    }

    public func setHoldsChatListOrder(_ value: Bool) {
        assert(!self.disposed)
        self.postbox?.chatListTable.holdsRowOrder = value
    }

    public func resortHeldChatListRows(groupIds: [PeerGroupId]) -> Int {
        assert(!self.disposed)
        return self.postbox?.resortHeldChatListRows(groupIds: groupIds) ?? 0
    }

    public func resortChatListRow(peerId: PeerId) {
        assert(!self.disposed)
        self.postbox?.resortChatListRows(peerIds: Set([peerId]))
    }

    public func removeHistoryAsUnseenPeer(_ peerId: PeerId, namespace: MessageId.Namespace) {
        assert(!self.disposed)
        self.postbox?.removeHistoryAsUnseenPeer(peerId, namespace: namespace)
    }

    public func hasOpenMessageHistoryView(peerId: PeerId) -> Bool {
        assert(!self.disposed)
        return self.postbox?.hasOpenMessageHistoryView(peerId: peerId) ?? false
    }

    public func enumerateChatListIndices(groupId: PeerGroupId, after index: ChatListIndex, downward: Bool, _ f: (ChatListIndex) -> Bool) {
        assert(!self.disposed)
        self.postbox?.chatListTable.enumerateChatIndices(groupId: groupId, after: index, downward: downward, f)
    }

    public func chatListFilterMatcher(groupId: PeerGroupId, predicate: ChatListFilterPredicate) -> (ChatListIndex) -> Bool {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return { _ in false }
        }
        let matcher = mappedChatListFilterPredicate(postbox: postbox, currentTransaction: self, groupId: groupId, predicate: predicate)
        return { index in
            return matcher(.message(index, nil))
        }
    }

    public func chatListStoredEntries(groupId: PeerGroupId, earlierThan index: (index: ChatListIndex, isChat: Bool)?, count: Int) -> [ChatListStoredEntry] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.chatListTable.earlierEntryInfos(groupId: groupId, index: index.flatMap { ($0.index, $0.isChat) }, messageHistoryTable: postbox.messageHistoryTable, peerChatInterfaceStateTable: postbox.peerChatInterfaceStateTable, count: count).map { entry -> ChatListStoredEntry in
            switch entry {
            case let .message(index, _):
                return .chat(index)
            case let .hole(hole):
                return .hole(hole)
            }
        }
    }
}

private extension PostboxImpl {
    func resortHeldChatListRows(groupIds: [PeerGroupId]) -> Int {
        var peerIds = Set<PeerId>()
        for groupId in groupIds {
            peerIds.formUnion(self.chatListTable.heldRowPeerIds(groupId: groupId, peerChatInterfaceStateTable: self.peerChatInterfaceStateTable))
        }
        if !peerIds.isEmpty {
            self.resortChatListRows(peerIds: peerIds)
        }
        return peerIds.count
    }

    func resortChatListRows(peerIds: Set<PeerId>) {
        let holdsRowOrder = self.chatListTable.holdsRowOrder
        self.chatListTable.holdsRowOrder = false
        self.chatListTable.replay(postbox: self, historyOperationsByPeerId: [:], updatedPeerChatListEmbeddedStates: peerIds, updatedPeerCachedData: [:], updatedChatListInclusions: [:], messageHistoryTable: self.messageHistoryTable, peerChatInterfaceStateTable: self.peerChatInterfaceStateTable, operations: &self.currentChatListOperations)
        self.chatListTable.holdsRowOrder = holdsRowOrder
    }

    func hasOpenMessageHistoryView(peerId: PeerId) -> Bool {
        return self.viewTracker.hasMessageHistoryView(peerId: peerId)
    }

    func removeHistoryAsUnseenPeer(_ peerId: PeerId, namespace: MessageId.Namespace) {
        self.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([namespace])), forEachMedia: nil)
        self.messageHistoryMetadataTable.removeInitialized(peerId)
        self.cachedPeerDataTable.remove(id: peerId)
    }
}
