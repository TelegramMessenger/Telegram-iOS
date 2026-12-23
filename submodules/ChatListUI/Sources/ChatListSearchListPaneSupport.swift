import Foundation
import UIKit
import AccountContext
import AsyncDisplayKit
import ContextUI
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences

extension ChatListRecentEntryStableId {
    var supportPeerId: EnginePeer.Id? {
        switch self {
        case let .peerId(peerId, _), let .activePeer(peerId, _):
            return peerId
        case .topPeers, .footer:
            return nil
        }
    }
}

struct SupportRecentNarrowState: Equatable {
    var peerId: EnginePeer.Id?
    var tappedRowId: ChatListRecentEntryStableId?

    var isNarrow: Bool {
        return self.peerId != nil
    }

    func shownEntries(_ entries: [ChatListRecentEntry]) -> [ChatListRecentEntry] {
        guard self.isNarrow else {
            return entries
        }
        return entries.filter { entry in
            if case .topPeers = entry {
                return false
            }
            return true
        }
    }

    func markedRowId(in entries: [ChatListRecentEntry]) -> ChatListRecentEntryStableId? {
        guard let peerId = self.peerId else {
            return nil
        }
        if let tappedRowId = self.tappedRowId, tappedRowId.supportPeerId == peerId, entries.contains(where: { $0.stableId == tappedRowId }) {
            return tappedRowId
        }
        return entries.first(where: { $0.stableId.supportPeerId == peerId })?.stableId
    }
}

struct SupportRecentNarrowRows {
    let interaction: ChatListNodeInteraction
    let markedRowId: ChatListRecentEntryStableId?
}

struct SupportSearchNarrowState: Equatable {
    var peerId: EnginePeer.Id?
    var highlight: ChatListSupportSearchHighlight?
}

struct SupportSearchRow: Equatable {
    var peerId: EnginePeer.Id
    var messageId: EngineMessage.Id?
}

func supportRecentHashtagsSignal(engine: TelegramEngine, query: String?) -> Signal<[String], NoError> {
    guard let query else {
        return .single([])
    }
    return hashtagSearchRecentQueries(engine: engine)
    |> map { hashtags -> [String] in
        return supportRecentHashtags(hashtags, matching: query)
    }
    |> distinctUntilChanged
}

func supportSearchRowReadCounters(context: AccountContext, messages: [EngineMessage], requestedPeerIds: Atomic<Set<EnginePeer.Id>>) -> Signal<[EnginePeer.Id: EnginePeerReadCounters]?, NoError> {
    var rowPeers: [EnginePeer.Id: EnginePeer] = [:]
    for message in messages {
        if let peer = supportSearchRowPeer(message: message) {
            rowPeers[peer.id] = peer
        }
    }
    if rowPeers.isEmpty {
        return .single(nil)
    }
    let peerIds = Array(rowPeers.keys)
    let unrequestedPeerIds = requestedPeerIds.with { Set(peerIds).subtracting($0) }
    if !unrequestedPeerIds.isEmpty {
        let _ = requestedPeerIds.modify { $0.union(unrequestedPeerIds) }
        let _ = context.engine.messages.supportFetchSearchReadStates(peers: unrequestedPeerIds.compactMap { rowPeers[$0] }).startStandalone()
    }
    return context.engine.data.subscribe(
        EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: $0) }),
        EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.NotificationSettings(id: $0) }),
        TelegramEngine.EngineData.Item.NotificationSettings.Global()
    )
    |> map { readCounters, notificationSettings, globalNotificationSettings -> [EnginePeer.Id: EnginePeerReadCounters]? in
        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        var rowCounters: [EnginePeer.Id: EnginePeerReadCounters] = [:]
        for (peerId, peer) in rowPeers {
            var counters = readCounters[peerId] ?? EnginePeerReadCounters(state: nil, isMuted: false)
            counters.isMuted = supportSearchRowIsMuted(peer: peer, muteState: notificationSettings[peerId]?.muteState, privateChatsEnabled: globalNotificationSettings.privateChats.enabled, groupChatsEnabled: globalNotificationSettings.groupChats.enabled, channelsEnabled: globalNotificationSettings.channels.enabled, timestamp: timestamp)
            rowCounters[peerId] = counters
        }
        return rowCounters
    }
}

extension ChatListSearchListPaneNode {
    func supportPresentationUpdated(oldValue: ChatListSearchSupportPresentation) {
        guard self.supportPresentation != oldValue, let interaction = self.supportChatListInteraction else {
            return
        }
        interaction.inlineNavigationLocation = self.supportPresentation.narrowPeerId.flatMap { ChatListHighlightedLocation(location: .peer(id: $0), progress: 1.0) }
        interaction.highlightedChatLocation = self.supportPresentation.selectedPeerId.flatMap { ChatListHighlightedLocation(location: .peer(id: $0), progress: 1.0) }
        let followedPeerId = self.supportPresentation.narrowPeerId ?? self.supportPresentation.selectedPeerId
        if followedPeerId == nil {
            self.supportSelectedRow = nil
        } else if self.supportSelectedRow?.peerId != followedPeerId {
            self.supportSelectedRow = self.supportSearchRows().first(where: { $0.row.peerId == followedPeerId })?.row
        }
        self.supportApplySelection(forceHighlightUpdate: self.supportPresentation.selectedPeerId != oldValue.selectedPeerId)
    }

    func supportApplySelection(forceHighlightUpdate: Bool = false) {
        guard let interaction = self.supportChatListInteraction else {
            return
        }
        let previousHighlight = interaction.supportSearchHighlight
        if let row = self.supportSelectedRow, !self.supportShowsOneRowPerChat {
            interaction.supportSearchHighlight = row.messageId.flatMap { .message($0) } ?? ChatListSupportSearchHighlight.none
        } else {
            interaction.supportSearchHighlight = nil
        }
        if forceHighlightUpdate || previousHighlight != interaction.supportSearchHighlight {
            self.listNode?.forEachItemNode { itemNode in
                (itemNode as? ChatListItemNode)?.updateIsHighlighted(transition: .immediate)
            }
        }
        let presentation = self.supportPresentation
        let narrowHighlight = presentation.narrowPeerId != nil ? interaction.supportSearchHighlight : nil
        var recentNarrow = self.supportRecentNarrow
        if recentNarrow.isNarrow && presentation.narrowPeerId == nil {
            recentNarrow.tappedRowId = nil
            self.supportRecentFollowedRowId = nil
        }
        recentNarrow.peerId = presentation.narrowPeerId
        self.supportRecentNarrow = recentNarrow
        self.updateState { state in
            var state = state
            state.supportHidesGlobalPeers = presentation.hidesGlobalPeers
            state.supportNarrow = SupportSearchNarrowState(peerId: presentation.narrowPeerId, highlight: narrowHighlight)
            return state
        }
    }

    private func supportSearchRows() -> [(row: SupportSearchRow, index: Int)] {
        guard let entries = self.currentEntries else {
            return []
        }
        var result: [(row: SupportSearchRow, index: Int)] = []
        var shownPeerIds = Set<EnginePeer.Id>()
        for (index, entry) in entries.enumerated() {
            guard let (row, peer) = supportSearchEntryRow(entry), !(peer?._asPeer().isForumOrMonoForum ?? false) else {
                continue
            }
            if self.supportShowsOneRowPerChat, !shownPeerIds.insert(row.peerId).inserted {
                continue
            }
            result.append((row, index))
        }
        return result
    }

    func supportWalkResults(downward: Bool) -> Bool {
        guard self.supportSearchApplies, let entries = self.currentEntries else {
            return false
        }
        let rows = self.supportSearchRows()
        var position: Int?
        if let selectedRow = self.supportSelectedRow {
            position = rows.firstIndex(where: { $0.row == selectedRow }) ?? rows.firstIndex(where: { $0.row.peerId == selectedRow.peerId })
        }
        let target: Int
        if let position {
            target = downward ? position + 1 : position - 1
        } else {
            target = downward ? 0 : rows.count - 1
        }
        guard target >= 0, target < rows.count else {
            return true
        }
        let (row, index) = rows[target]
        self.supportSelectedRow = row
        self.supportApplySelection()
        self.supportScrollToEntry(index: index)
        switch entries[index] {
        case let .localPeer(peer, associatedPeer, _, _, _, _, _, _, _, _, _, _, _):
            self.interaction.openPeer(peer, associatedPeer ?? peer, nil, false)
        case let .message(message, peer, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
            if self.supportShowsOneRowPerChat {
                if let peer = peer.peer {
                    self.interaction.openPeer(peer, nil, nil, false)
                }
            } else if let messagePeer = message.peers[message.id.peerId] {
                self.interaction.openMessage(EnginePeer(messagePeer), nil, message.id, self.key == .chats)
            }
        default:
            break
        }
        return true
    }

    func supportScrollToChat(peerId: EnginePeer.Id) {
        let rows = self.supportSearchRows()
        if let selectedRow = self.supportSelectedRow, selectedRow.peerId == peerId, let row = rows.first(where: { $0.row == selectedRow }) {
            self.supportScrollToEntry(index: row.index)
        } else if let row = rows.first(where: { $0.row.peerId == peerId }) {
            self.supportScrollToEntry(index: row.index)
        }
    }

    private func supportScrollToEntry(index: Int) {
        guard let listNode = self.listNode else {
            return
        }
        var rowNode: ListViewItemNode?
        listNode.forEachItemNode { itemNode in
            if let itemNode = itemNode as? ListViewItemNode, itemNode.index == index {
                rowNode = itemNode
            }
        }
        if let rowNode {
            listNode.ensureItemNodeVisible(rowNode, animated: true, overflow: 16.0)
            return
        }
        listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: ListViewScrollToItem(index: index, position: .visible, animated: true, curve: .Default(duration: nil), directionHint: .Up), updateSizeAndInsets: nil, stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
    }

    func supportKeepingTappedRecentRow(_ transition: ChatListSearchContainerRecentTransition) -> ListViewScrollToItem? {
        guard let rowIds = transition.supportNarrowRowIds, !transition.deletions.isEmpty || !transition.insertions.isEmpty, let rowId = self.supportRecentFollowedRowId, rowId.supportPeerId == self.supportRecentNarrow.peerId, let index = rowIds.firstIndex(of: rowId) else {
            return nil
        }
        var offset: CGFloat?
        self.recentListNode.forEachItemNode { itemNode in
            if let itemNode = itemNode as? ChatListItemNode, let item = itemNode.item as? SupportNarrowSearchRecentPeerItem, item.rowId == AnyHashable(rowId) {
                offset = itemNode.apparentFrame.minY - self.recentListNode.insets.top - itemNode.scrollPositioningInsets.top
            }
        }
        guard let offset else {
            return nil
        }
        return ListViewScrollToItem(index: index, position: .top(offset), animated: false, curve: .Default(duration: nil), directionHint: .Up)
    }
}

private func supportSearchEntryRow(_ entry: ChatListSearchEntry) -> (SupportSearchRow, EnginePeer?)? {
    switch entry {
    case let .localPeer(peer, _, _, _, _, _, _, _, _, _, _, _, _):
        return (SupportSearchRow(peerId: peer.id, messageId: nil), peer)
    case let .message(message, peer, _, _, _, _, _, _, _, _, section, _, _, _, _, _):
        if case .generic = section {
            return (SupportSearchRow(peerId: peer.peerId, messageId: message.id), peer.peer)
        }
        return nil
    default:
        return nil
    }
}

// Rows the narrow column draws differently must all be rebuilt, also those whose entry did not change.
func supportRebuildingAllRows(_ transition: ChatListSearchContainerTransition, rebuilt: ChatListSearchContainerTransition, previousEntries: [ChatListSearchEntry], newEntries: [ChatListSearchEntry]) -> ChatListSearchContainerTransition {
    var previousIndices: [ChatListSearchEntryStableId: Int] = [:]
    for (index, entry) in previousEntries.enumerated() {
        previousIndices[entry.stableId] = index
    }
    let handledIndices = Set(transition.insertions.map(\.index) + transition.updates.map(\.index))
    var updates = transition.updates
    for insertion in rebuilt.insertions where !handledIndices.contains(insertion.index) && insertion.index < newEntries.count {
        if let previousIndex = previousIndices[newEntries[insertion.index].stableId] {
            updates.append(ListViewUpdateItem(index: insertion.index, previousIndex: previousIndex, item: insertion.item, directionHint: nil))
        }
    }
    updates.sort(by: { $0.index < $1.index })
    return ChatListSearchContainerTransition(deletions: transition.deletions, insertions: transition.insertions, updates: updates, displayingResults: transition.displayingResults, isEmpty: transition.isEmpty, isLoading: transition.isLoading, query: transition.query, approvedGlobalPostQueryState: transition.approvedGlobalPostQueryState, globalSearchStateValue: transition.globalSearchStateValue, animated: transition.animated)
}

func supportReplacingPeerRows(_ transition: ChatListSearchContainerTransition, newEntries: [ChatListSearchEntry]) -> ChatListSearchContainerTransition {
    var deletions = transition.deletions
    var insertions = transition.insertions
    var updates: [ListViewUpdateItem] = []
    for update in transition.updates {
        var changesRowKind = false
        if update.index < newEntries.count {
            switch newEntries[update.index] {
            case .localPeer, .recentlySearchedPeer:
                changesRowKind = true
            default:
                break
            }
        }
        if changesRowKind {
            deletions.append(ListViewDeleteItem(index: update.previousIndex, directionHint: nil))
            insertions.append(ListViewInsertItem(index: update.index, previousIndex: nil, item: update.item, directionHint: nil))
        } else {
            updates.append(update)
        }
    }
    insertions.sort(by: { $0.index < $1.index })
    return ChatListSearchContainerTransition(deletions: deletions, insertions: insertions, updates: updates, displayingResults: transition.displayingResults, isEmpty: transition.isEmpty, isLoading: transition.isLoading, query: transition.query, approvedGlobalPostQueryState: transition.approvedGlobalPostQueryState, globalSearchStateValue: transition.globalSearchStateValue, animated: transition.animated)
}

func supportSearchWalkPeerIds(_ entries: [ChatListSearchEntry]) -> [EnginePeer.Id] {
    var rowPeerIds: [EnginePeer.Id] = []
    for entry in entries {
        switch entry {
        case let .localPeer(peer, _, _, _, _, _, _, _, _, _, _, _, _):
            rowPeerIds.append(peer.id)
        case let .globalPeer(foundPeer, _, _, _, _, _, _, _, _, _, _):
            rowPeerIds.append(foundPeer.peer.id)
        case let .message(_, peer, _, _, _, _, _, _, _, _, section, _, _, _, _, _):
            if case .generic = section {
                rowPeerIds.append(peer.peerId)
            }
        default:
            break
        }
    }
    var shownPeerIds = Set<EnginePeer.Id>()
    return supportOneRowPerChat(rowPeerIds, peerId: { $0 }, isRemoved: { _ in false }, shownPeerIds: &shownPeerIds)
}

public func makeSupportSearchResultsMenu(engine: TelegramEngine, presentationData: PresentationData, allSearchResults: Bool, sourceNode: ASDisplayNode, gesture: ContextGesture?) -> ViewController {
    let items: [ContextMenuItem] = [
        .action(ContextMenuActionItem(text: allSearchResults ? presentationData.strings.Support_Search_OnePerChat : presentationData.strings.Support_Search_AllMessages, icon: { _ in
            return nil
        }, action: { _, f in
            f(.default)
            let _ = updateSupportSettingsInteractively(engine: engine, { settings in
                var settings = settings
                settings.allSearchResults = !allSearchResults
                return settings
            }).startStandalone()
        }))
    ]
    return makeContextController(presentationData: presentationData, source: .reference(ChatListSearchReferenceContentSource(sourceNode: sourceNode)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
}
