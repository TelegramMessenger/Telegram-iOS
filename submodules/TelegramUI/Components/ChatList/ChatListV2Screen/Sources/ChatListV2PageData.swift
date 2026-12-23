import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ChatListUI
import CoreList
import CoreListComponentHost
import ListViewItemCoreListHost
import ChatListV2Model
import TelegramNotices

/// One page's rows, in display order (top first).
struct ChatListV2PageUpdate {
    let items: [CoreListItem]
    /// Each row's entry, in display order.
    let entries: [ChatListNodeEntry]
    /// The root's history preload: the top 30 chats when the window is at the top (`ChatListNode.fillPreloadItems`).
    let preloadItems: [ChatHistoryPreloadItem]
    /// Each row's chat list index, for moving the window; nil for rows that are not chats.
    let chatIndices: [EngineChatList.Item.Index?]
    /// More rows above the array (newer) / below it (older).
    let hasLater: Bool
    let hasEarlier: Bool
    /// The chats the window read, shown or not (a support account can hide some: `chatListV2HiddenRowsWindowRequest`).
    let readCount: Int
    /// Empty, loading or not (`ChatListNode.isEmptyUpdated`).
    let emptyState: ChatListNodeEmptyState
    /// The rows move into place with ListView's insertion animation (`chatListV2AnimatesUpdate`).
    let isAnimated: Bool
    /// The colour above the first row (`chatListV2ShowsPinnedTopFill`); nil: none.
    let topFillColor: UIColor?
}

/// The top rows as the pinned colour above the first row reads them (CLN:3620-3650).
private func chatListV2TopRows(_ displayEntries: [ChatListNodeEntry]) -> [ChatListV2TopRow] {
    var rows: [ChatListV2TopRow] = []
    for entry in displayEntries.prefix(3) {
        switch entry {
        case let .PeerEntry(peerEntry):
            if peerEntry.isSideListAllThreadsItem {
                rows.append(.sideListAllMessages)
            } else {
                var isPinned = false
                switch peerEntry.index {
                case let .chatList(chatListIndex):
                    isPinned = chatListIndex.pinningIndex != nil
                case let .forum(pinnedIndex, _, _, _, _):
                    if case .index = pinnedIndex {
                        isPinned = true
                    }
                }
                rows.append(.chat(isPinned: isPinned))
            }
        case let .GroupReferenceEntry(data):
            var isPinned = false
            if case let .chatList(chatListIndex) = data.index {
                isPinned = chatListIndex.pinningIndex != nil
            }
            rows.append(.archive(isPinned: isPinned, hiddenByDefault: data.hiddenByDefault))
        default:
            rows.append(.other)
        }
    }
    return rows
}

/// What the animation policy compares between a page's updates, read on the page's queue only.
private final class ChatListV2AnimationHistory {
    var facts: ChatListV2AnimationFacts<ChatListNodeState.ItemId>?
    var list: EngineChatList?
    var filter: ChatListFilter?
}

/// A folder's definition change as the transition reads it (Trans:186-199): only its pinned chats, or more.
private func chatListV2FolderChange(from previous: ChatListFilter?, to current: ChatListFilter?) -> ChatListV2FolderChange {
    if previous == current {
        return .same
    }
    if let previous, let current, case var .filter(_, _, _, fromData) = previous, case let .filter(_, _, _, toData) = current, fromData.includePeers.pinnedPeers != toData.includePeers.pinnedPeers {
        fromData.includePeers = toData.includePeers
        if fromData == toData {
            return .pinnedChatsOnly
        }
    }
    return .other
}

/// The policy's facts of a page's entries (CLN:2697-2805).
private func chatListV2AnimationFacts(entries: [ChatListNodeEntry], isLoading: Bool, state: ChatListNodeState, location: ChatListControllerLocation, hidesArchiveByDefault: Bool) -> ChatListV2AnimationFacts<ChatListNodeState.ItemId> {
    var rows = Set<ChatListNodeState.ItemId>()
    var pinned: [ChatListNodeState.ItemId] = []
    var includesArchive = false
    var archiveHiddenByDefault = false
    var includesHiddenThread = false
    for entry in entries {
        switch entry {
        case let .PeerEntry(peerEntry):
            if let threadInfo = peerEntry.threadInfo, threadInfo.isHidden {
                includesHiddenThread = true
            }
            switch peerEntry.index {
            case let .chatList(chatListIndex):
                let itemId = ChatListNodeState.ItemId(peerId: chatListIndex.messageIndex.id.peerId, threadId: nil)
                rows.insert(itemId)
                if chatListIndex.pinningIndex != nil {
                    pinned.append(itemId)
                }
            case let .forum(pinnedIndex, _, threadId, _, _):
                if case let .forum(peerId) = location {
                    let itemId = ChatListNodeState.ItemId(peerId: peerId, threadId: threadId)
                    rows.insert(itemId)
                    if case .index = pinnedIndex {
                        pinned.append(itemId)
                    }
                }
            }
        case let .GroupReferenceEntry(groupReferenceEntry):
            includesArchive = true
            archiveHiddenByDefault = groupReferenceEntry.hiddenByDefault
        default:
            break
        }
    }
    var isEmptyOrPlaceholder = entries.isEmpty
    var isSingleHeader = false
    if entries.count == 1 {
        switch entries[0] {
        case .HoleEntry:
            isEmptyOrPlaceholder = true
        case .HeaderEntry:
            isEmptyOrPlaceholder = true
            isSingleHeader = true
        default:
            break
        }
    }
    return ChatListV2AnimationFacts(
        rows: rows,
        pinned: pinned,
        selection: Set(state.selectedPeerIds.map { ChatListNodeState.ItemId(peerId: $0, threadId: nil) }),
        editing: state.editing,
        isEmptyOrPlaceholder: isEmptyOrPlaceholder,
        isSingleHeader: isSingleHeader,
        isLoading: isLoading,
        includesArchive: includesArchive,
        archiveHiddenByDefault: archiveHiddenByDefault,
        includesHiddenThread: includesHiddenThread,
        hiddenItemRevealed: state.hiddenItemShouldBeTemporaryRevealed,
        hidesArchiveByDefault: hidesArchiveByDefault
    )
}

/// One page's data pipeline (design section 7), on a serial queue: the Postbox window for the requested location, the
/// entries `ChatListNode` builds from it with the page's state (reused from ChatListUI), and one hosted `ChatListItem`
/// per entry, built by ChatListUI's own mapper (`chatListNodeItems`), so the rows are the old screen's. Delivered on the
/// main queue in order.
final class ChatListV2PageData {
    private let context: AccountContext
    private let location: ChatListControllerLocation
    /// The page's folder (nil: All Chats); its definition can change (`updateFilter`).
    private(set) var filter: ChatListFilter?
    private let queue = Queue()
    /// The window to read, and whether only unread chats are read ("Show Unread", `ChatListNode.setIsUnreadOnly`).
    private struct Request: Equatable {
        var location: ChatListNodeLocation
        var unreadOnly: Bool
    }
    private let locationRequest: ValuePromise<Request>
    private var disposable: Disposable?
    /// The page's interaction and state (`ChatListNodeInteraction`, `ChatListNodeState`).
    let interactionHost: ChatListV2PageInteractionHost

    /// The rows' side insets, each side its own (iPhone Duo's side strip is on one side only; ListView passes its insets'
    /// left and right to the rows): the list takes none (rows run under them, design section 8).
    private let sideInsets = ValuePromise<ChatListV2RowSideInsets>(ChatListV2RowSideInsets(left: 0.0, right: 0.0), ignoreRepeated: true)

    var onUpdate: ((ChatListV2PageUpdate) -> Void)?
    /// Chats that came into the list since the previous update (none for the first).
    var onAddedChats: ((Set<EnginePeer.Id>) -> Void)?
    private(set) var current: ChatListV2PageUpdate?
    /// The first rows arrived, laid out or not: the old list's `ready` (`ChatListNode`, `autoSetReady`). The app shows
    /// the root only once it is ready, and nothing lays a screen out before that.
    let dataReady = ValuePromise<Bool>(false, ignoreRepeated: true)
    /// The window requests: one on its way blocks the next until its view arrives (`ChatListV2RequestTracker`).
    private var requests: ChatListV2RequestTracker<Request>
    var isRequestPending: Bool {
        return self.requests.isPending
    }

    init(context: AccountContext, location: ChatListControllerLocation, filter: ChatListFilter?, presentationData: ChatListPresentationData, isSideList: Bool) {
        self.context = context
        self.location = location
        self.filter = filter
        let initialRequest = Request(location: .initial(count: ChatListV2Window.initialCount, filter: filter), unreadOnly: false)
        self.locationRequest = ValuePromise(initialRequest, ignoreRepeated: true)
        self.requests = ChatListV2RequestTracker(initial: initialRequest)
        self.locationRequestValue = .initial(count: ChatListV2Window.initialCount, filter: filter)
        let interactionHost = ChatListV2PageInteractionHost(context: context, location: location, chatListFilter: filter, presentationData: presentationData, isSideList: isSideList)
        self.interactionHost = interactionHost

        let accountPeerId = context.account.peerId
        let account = context.account
        // Each view with the request it answers (and so the folder definition it was read with).
        let views = self.locationRequest.get()
        |> mapToSignal { request -> Signal<(ChatListNodeViewUpdate, Request), NoError> in
            var navigationCount = ChatListV2Window.navigationCount
            #if DEBUG
            // `TG_CHATLIST_WINDOW_COUNT`: smaller moved windows, so one flight crosses several of their ends (scroll trace probe).
            if let count = ProcessInfo.processInfo.environment["TG_CHATLIST_WINDOW_COUNT"].flatMap(Int.init) {
                navigationCount = count
            }
            #endif
            let view = chatListViewForLocation(chatListLocation: location, location: request.location, account: account, shouldLoadCanMessagePeer: false, unreadOnly: request.unreadOnly, navigationCount: navigationCount)
            |> map { update -> (ChatListNodeViewUpdate, Request) in
                return (update, request)
            }
            #if DEBUG
            // `TG_CHATLIST_WINDOW_DELAY_MS`: a moved window arrives that much later, as a slow device's would (scroll
            // trace probe).
            if let delayMs = ProcessInfo.processInfo.environment["TG_CHATLIST_WINDOW_DELAY_MS"].flatMap(Double.init), case .navigation = request.location {
                return view |> delay(delayMs / 1000.0, queue: Queue.mainQueue())
            }
            #endif
            return view
        }
        let hideArchivedFolderByDefault = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
        |> map { view -> Bool in
            let settings: ChatArchiveSettings = view?.get(ChatArchiveSettings.self) ?? .default
            return settings.isHiddenByDefault
        }
        |> distinctUntilChanged
        // As `ChatListNode` reads them: the folder tags rows show, and whether the account is premium.
        let chatListFilters: Signal<[ChatListFilter]?, NoError> = combineLatest(
            context.engine.peers.updatedChatListFilters(),
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags())
        )
        |> map { filters, displayTags -> [ChatListFilter]? in
            if !displayTags {
                return nil
            }
            return filters.filter { $0.id != filter?.id }
        }
        |> distinctUntilChanged
        let accountIsPremium = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: accountPeerId))
        |> map { peer -> Bool in
            return peer?.isPremium ?? false
        }
        |> distinctUntilChanged
        // The chat side list's "All Messages" row stands for the parent: Saved Messages or a channel's direct messages
        // (CLN:2351-2394). Rendered, so a channel's direct messages carry the channel for the row's avatar.
        let sideListParentPeer: Signal<EngineRenderedPeer?, NoError>
        if isSideList, case let .savedMessagesChats(parentPeerId) = location {
            sideListParentPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.RenderedPeer(id: parentPeerId))
        } else {
            sideListParentPeer = .single(nil)
        }

        let isMainTab: Bool
        if case .chatList(groupId: .root) = location, filter == nil {
            isMainTab = true
        } else {
            isMainTab = false
        }
        let mode: ChatListNodeMode = interactionHost.mode
        if isMainTab && !isSideList {
            // `ChatListNode.updateIsMainTabDisposable` (CLN:2170-2175).
            let _ = context.engine.privacy.cleanupSessionReviews().startStandalone()
        }

        // The archive's intro row, once (CLN:2142-2168; its hide promise is never set there).
        let displayArchiveIntro: Signal<Bool, NoError>
        if case .chatList(.archive) = location {
            displayArchiveIntro = context.sharedContext.accountManager.noticeEntry(key: ApplicationSpecificNotice.archiveIntroDismissedKey())
            |> map { entry -> Bool in
                if let value = entry.value?.get(ApplicationSpecificVariantNotice.self) {
                    return !value.value
                } else {
                    return true
                }
            }
            |> take(1)
            |> afterNext { value in
                Queue.mainQueue().async {
                    if value {
                        let _ = (context.sharedContext.accountManager.transaction { transaction -> Void in
                            ApplicationSpecificNotice.setArchiveIntroDismissed(transaction: transaction, value: true)
                        }).startStandalone()
                    }
                }
            }
        } else {
            displayArchiveIntro = .single(false)
        }

        // A short root list (under five chats) lists the contacts below its chats, by last seen (CLN:2265-2322).
        let contacts: Signal<[ChatListContactPeer], NoError>
        if case .chatList(groupId: .root) = location, filter == nil, case .chatList = mode, !isSideList {
            contacts = ApplicationSpecificNotice.displayChatListContacts(accountManager: context.sharedContext.accountManager)
            |> distinctUntilChanged
            |> mapToSignal { value -> Signal<[ChatListContactPeer], NoError> in
                if value {
                    return .single([])
                }
                return context.engine.messages.chatList(group: .root, count: 10)
                |> map { chatList -> Bool in
                    return chatList.items.count >= 5
                }
                |> distinctUntilChanged
                |> mapToSignal { hasChats -> Signal<[ChatListContactPeer], NoError> in
                    if hasChats {
                        return .single([])
                    }
                    return context.engine.data.subscribe(
                        TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)
                    )
                    |> mapToThrottled { next -> Signal<EngineContactList, NoError> in
                        return .single(next)
                        |> then(
                            .complete()
                            |> delay(5.0, queue: Queue.concurrentDefaultQueue())
                        )
                    }
                    |> map { contactList -> [ChatListContactPeer] in
                        var result: [ChatListContactPeer] = []
                        for peer in contactList.peers {
                            if peer.id == accountPeerId {
                                continue
                            }
                            result.append(ChatListContactPeer(
                                peer: peer,
                                presence: contactList.presences[peer.id] ?? EnginePeer.Presence(status: .longTimeAgo, lastActivity: 0)
                            ))
                        }
                        result.sort(by: { lhs, rhs in
                            if lhs.presence.status != rhs.presence.status {
                                return lhs.presence.status < rhs.presence.status
                            } else {
                                return lhs.peer.id < rhs.peer.id
                            }
                        })
                        return result
                    }
                }
            }
        } else {
            contacts = .single([])
        }
        let extras = combineLatest(sideListParentPeer, displayArchiveIntro, contacts)

        let animationHistory = ChatListV2AnimationHistory()
        let rowRefresh = ChatListV2RowRefresh<ChatListV2RowRefreshInputs>()
        let removingItemId = interactionHost.removingItemId
        self.disposable = (combineLatest(queue: self.queue, views, hideArchivedFolderByDefault, interactionHost.statePromise.get(), self.sideInsets.get(), chatListFilters, accountIsPremium, extras)
        |> map { [weak interactionHost] viewAndRequest, hideArchivedFolderByDefault, state, sideInsets, chatListFilters, isPremium, extras -> (ChatListV2PageUpdate, Request)? in
            let (sideListParentPeer, displayArchiveIntro, contacts) = extras
            guard let interaction = interactionHost?.interaction else {
                return nil
            }
            let (update, request) = viewAndRequest
            let viewFilter = request.location.filter
            let filterData = viewFilter.flatMap { filter -> ChatListItemFilterData? in
                if case let .filter(_, _, _, data) = filter {
                    return ChatListItemFilterData(excludesArchived: data.excludeArchived)
                } else {
                    return nil
                }
            }
            var (entries, isLoading) = chatListNodeEntriesForView(view: update.list, state: state, savedMessagesPeer: nil, foundPeers: state.foundPeers, hideArchivedFolderByDefault: hideArchivedFolderByDefault, displayArchiveIntro: displayArchiveIntro, mode: mode, chatListLocation: location, contacts: contacts, accountPeerId: accountPeerId, isMainTab: isMainTab, isFolder: viewFilter != nil)
            if isSideList, case .savedMessagesChats = location, let sideListParentPeer, let allThreadsEntry = chatListSideListAllThreadsEntry(entries: entries, parentPeer: sideListParentPeer) {
                entries.append(allThreadsEntry)
                entries.sort()
            }
            // The entries run bottom to top (ListView's index order); the list's array is top to bottom.
            let displayEntries = Array(entries.reversed())
            // The folders (their tags) and Premium changing lays every row out again (CLN's `forceAllUpdated`).
            let refreshRevision = rowRefresh.revision(for: ChatListV2RowRefreshInputs(chatListFilters: chatListFilters, isPremium: isPremium))
            let listItems = chatListNodeItems(context: context, nodeInteraction: interaction, location: location, isPremium: isPremium, filterData: filterData, chatListFilters: chatListFilters, mode: mode, entries: displayEntries, presentationData: state.presentationData)
            var items: [CoreListItem] = []
            items.reserveCapacity(displayEntries.count)
            var chatIndices: [EngineChatList.Item.Index?] = []
            chatIndices.reserveCapacity(displayEntries.count)
            for index in 0 ..< displayEntries.count {
                let neighbors = ListViewItemNeighbors(
                    previous: index > 0 ? listItems[index - 1].neighborDescriptor : nil,
                    next: index + 1 < listItems.count ? listItems[index + 1].neighborDescriptor : nil
                )
                let entry = displayEntries[index]
                items.append(ListViewItemCoreListItem(identity: AnyHashable(entry.stableId), content: AnyEquatable(ChatListV2RowContent(entry: entry, refreshRevision: refreshRevision)), listItem: listItems[index], neighbors: neighbors, leftInset: sideInsets.left, rightInset: sideInsets.right))
                switch entry {
                case let .PeerEntry(data):
                    chatIndices.append(data.index)
                case let .GroupReferenceEntry(data):
                    chatIndices.append(data.index)
                default:
                    chatIndices.append(nil)
                }
            }
            var preloadItems: [ChatHistoryPreloadItem] = []
            if isMainTab && !update.list.hasLater {
                for entry in displayEntries {
                    if case let .PeerEntry(peerEntry) = entry, peerEntry.promoInfo == nil, case let .chatList(index) = peerEntry.index {
                        var hasUnread = false
                        if let combinedReadState = peerEntry.readState {
                            hasUnread = combinedReadState.count > 0
                        }
                        preloadItems.append(ChatHistoryPreloadItem(index: index, threadId: nil, isMuted: peerEntry.isRemovedFromTotalUnreadCount, hasUnread: hasUnread))
                        if preloadItems.count >= 30 {
                            break
                        }
                    }
                }
            }
            let emptyState = chatListNodeEmptyState(entries: entries, isLoading: isLoading, location: location)

            // Whether the rows animate (CLN:2694-2836): a change of the same list (the UI state) or a `.Generic` one is
            // interactive; a new view, `.UpdateVisible` and `.FillHole` are not.
            let facts = chatListV2AnimationFacts(entries: entries, isLoading: isLoading, state: state, location: location, hidesArchiveByDefault: hideArchivedFolderByDefault)
            let isInteractive = animationHistory.list === update.list || update.type == .Generic
            let isAnimated = chatListV2AnimatesUpdate(previous: animationHistory.facts, current: facts, removing: removingItemId.with { $0 }, isInteractive: isInteractive, folderChange: animationHistory.facts == nil ? .same : chatListV2FolderChange(from: animationHistory.filter, to: viewFilter))
            animationHistory.facts = facts
            animationHistory.list = update.list
            animationHistory.filter = viewFilter

            // The pinned colour above the first row (CLN:3618-3657).
            var topFillColor: UIColor?
            if case .chatList = mode, chatListV2ShowsPinnedTopFill(topRows: chatListV2TopRows(displayEntries), isSideList: isSideList) {
                topFillColor = state.presentationData.theme.chatList.pinnedItemBackgroundColor
            }

            return (ChatListV2PageUpdate(items: items, entries: displayEntries, preloadItems: preloadItems, chatIndices: chatIndices, hasLater: update.list.hasLater, hasEarlier: update.list.hasEarlier, readCount: update.list.items.count, emptyState: emptyState, isAnimated: isAnimated, topFillColor: topFillColor), request)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] updateAndRequest in
            guard let self, let (update, request) = updateAndRequest else {
                return
            }
            self.requests.received(request)
            let previous = self.current
            self.current = update
            if let previous, let onAddedChats = self.onAddedChats {
                // `ChatListNode.addedVisibleChatsWithPeerIds`: chats that came into the list (not the first rows).
                let previousIds = Set(previous.entries.compactMap { entry -> EnginePeer.Id? in
                    if case let .PeerEntry(peerEntry) = entry {
                        return peerEntry.peer.peerId
                    }
                    return nil
                })
                var added = Set<EnginePeer.Id>()
                for entry in update.entries {
                    if case let .PeerEntry(peerEntry) = entry, !previousIds.contains(peerEntry.peer.peerId) {
                        added.insert(peerEntry.peer.peerId)
                    }
                }
                if !added.isEmpty {
                    onAddedChats(added)
                }
            }
            if self.isUnreadOnly {
                let hasChats = update.entries.contains(where: { entry in
                    if case .PeerEntry = entry {
                        return true
                    } else {
                        return false
                    }
                })
                self.isUnreadOnlyEmpty = !hasChats
                if !hasChats {
                    // Delivered after this update is applied.
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isUnreadOnly, self.isUnreadOnlyEmpty else {
                            return
                        }
                        self.onUnreadOnlyBecameEmpty?()
                    }
                }
            }
            self.dataReady.set(true)
            self.onUpdate?(update)
        })
    }

    deinit {
        self.disposable?.dispose()
    }

    func updatePresentationData(_ presentationData: ChatListPresentationData) {
        self.interactionHost.updateState { state in
            var state = state
            state.presentationData = presentationData
            return state
        }
    }

    /// The inline forum over this list (`ChatListNode.updateLayout`'s `inlineNavigationLocation`), which the rows read
    /// from the interaction while they lay out. True when it changed: the page then lays its loaded rows out again
    /// (`ChatListV2PageView.setInlineNavigationLocation`).
    func setInlineNavigationLocation(_ location: ChatListHighlightedLocation?) -> Bool {
        guard let interaction = self.interactionHost.interaction, interaction.inlineNavigationLocation != location else {
            return false
        }
        interaction.inlineNavigationLocation = location
        // A support account's list drops the archive row while a forum is open over it (CLN:4042-4049); the rows
        // follow on the page's next update.
        let supportHidesArchive = self.context.supportContext != nil && location != nil
        if self.interactionHost.currentState.supportHidesArchive != supportHidesArchive {
            self.interactionHost.updateState { state in
                var state = state
                state.supportHidesArchive = supportHidesArchive
                return state
            }
        }
        return true
    }

    func updateSideInsets(left: CGFloat, right: CGFloat) {
        self.sideInsets.set(ChatListV2RowSideInsets(left: left, right: right))
    }

    /// The folder's definition changed (chats added, a chat pinned in it, renamed): the same window is read again with
    /// it, in place. (`ChatListNode.updateFilter` keeps a page's first definition until the page is made again.)
    func updateFilter(_ filter: ChatListFilter?) {
        guard filter != self.filter else {
            return
        }
        self.filter = filter
        self.interactionHost.chatListFilter = filter
        let request: ChatListNodeLocation
        switch self.locationRequestValue {
        case let .initial(count, _):
            request = .initial(count: count, filter: filter)
        case let .navigation(index, _):
            request = .navigation(index: index, filter: filter)
        case let .scroll(index, _, _, _, _):
            request = .navigation(index: index, filter: filter)
        }
        self.setLocationRequest(request)
    }

    private var locationRequestValue: ChatListNodeLocation
    /// "Show Unread" is on for this page.
    private(set) var isUnreadOnly = false
    /// The last rows read with "Show Unread" on had no chat (`ChatListContainerItemNode.isUnreadOnlyEmpty`).
    private(set) var isUnreadOnlyEmpty = false
    /// "Show Unread" found nothing unread (the screen ends it, as `unreadOnlyBecameEmpty` does).
    var onUnreadOnlyBecameEmpty: (() -> Void)?

    /// Sends the request, unless it is the one already sent (the promise would drop it); true when sent, and the page
    /// then waits for its view.
    @discardableResult
    private func setLocationRequest(_ request: ChatListNodeLocation) -> Bool {
        self.locationRequestValue = request
        let value = Request(location: request, unreadOnly: self.isUnreadOnly)
        guard self.requests.make(value) else {
            return false
        }
        self.locationRequest.set(value)
        return true
    }

    /// "Show Unread" on or off: the list is read again from its top (`ChatListNode.setIsUnreadOnly`).
    func setIsUnreadOnly(_ value: Bool) {
        if self.isUnreadOnly == value {
            return
        }
        self.isUnreadOnly = value
        self.isUnreadOnlyEmpty = false
        self.setLocationRequest(.initial(count: ChatListV2Window.initialCount, filter: self.filter))
    }

    /// A dragged row's move from one display index to another (`ChatListNode.reorderItem`, CLN:3126-3270): pinned chats
    /// (or a forum's pinned topics) take the new order, written at once; true when the order was written.
    func reorderItem(fromIndex: Int, toIndex: Int) -> Signal<Bool, NoError> {
        guard let displayEntries = self.current?.entries else {
            return .single(false)
        }
        guard fromIndex >= 0 && fromIndex < displayEntries.count && toIndex >= 0 && toIndex < displayEntries.count else {
            return .single(false)
        }

        switch self.location {
        case let .chatList(groupId):
            let fromEntry = displayEntries[fromIndex]
            let toEntry = displayEntries[toIndex]

            var referenceId: EngineChatList.PinnedItem.Id?
            var beforeAll = false
            switch toEntry {
            case let .PeerEntry(peerEntry):
                let index = peerEntry.index
                let promoInfo = peerEntry.promoInfo

                if promoInfo != nil {
                    beforeAll = true
                } else {
                    if case let .chatList(chatListIndex) = index {
                        referenceId = .peer(chatListIndex.messageIndex.id.peerId)
                    }
                }
            default:
                break
            }

            if case let .index(index) = fromEntry.sortIndex, case let .chatList(chatListIndex) = index, let _ = chatListIndex.pinningIndex {
                let location: TogglePeerChatPinnedLocation
                if let chatListFilter = self.filter {
                    location = .filter(chatListFilter.id)
                } else {
                    location = .group(groupId._asGroup())
                }

                let engine = self.context.engine
                return engine.peers.getPinnedItemIds(location: location)
                |> mapToSignal { itemIds -> Signal<Bool, NoError> in
                    var itemIds = itemIds

                    var itemId: EngineChatList.PinnedItem.Id?
                    switch fromEntry {
                    case let .PeerEntry(peerEntry):
                        if case let .chatList(index) = peerEntry.index {
                            itemId = .peer(index.messageIndex.id.peerId)
                        }
                    default:
                        break
                    }

                    if let itemId = itemId {
                        itemIds = itemIds.filter({ $0 != itemId })
                        if let referenceId = referenceId {
                            var inserted = false
                            for i in 0 ..< itemIds.count {
                                if itemIds[i] == referenceId {
                                    if fromIndex < toIndex {
                                        itemIds.insert(itemId, at: i + 1)
                                    } else {
                                        itemIds.insert(itemId, at: i)
                                    }
                                    inserted = true
                                    break
                                }
                            }
                            if !inserted {
                                itemIds.append(itemId)
                            }
                        } else if beforeAll {
                            itemIds.insert(itemId, at: 0)
                        } else {
                            itemIds.append(itemId)
                        }
                        return engine.peers.reorderPinnedItemIds(location: location, itemIds: itemIds)
                    } else {
                        return .single(false)
                    }
                }
            } else {
                return .single(false)
            }
        case let .forum(peerId):
            let fromEntry = displayEntries[fromIndex]
            let toEntry = displayEntries[toIndex]

            var referenceId: Int64?
            var beforeAll = false
            switch toEntry {
            case let .PeerEntry(peerEntry):
                if peerEntry.promoInfo != nil {
                    beforeAll = true
                } else {
                    if case let .forum(_, _, threadId, _, _) = peerEntry.index {
                        referenceId = threadId
                    }
                }
            default:
                break
            }

            if case let .index(index) = fromEntry.sortIndex, case let .forum(pinningIndex, _, _, _, _) = index, case .index = pinningIndex {
                let engine = self.context.engine
                return engine.peers.getForumChannelPinnedTopics(id: peerId)
                |> mapToSignal { itemIds -> Signal<Bool, NoError> in
                    var itemIds = itemIds

                    var itemId: Int64?
                    switch fromEntry {
                    case let .PeerEntry(peerEntry):
                        if case let .forum(_, _, threadId, _, _) = peerEntry.index {
                            itemId = threadId
                        }
                    default:
                        break
                    }

                    if let itemId = itemId {
                        itemIds = itemIds.filter({ $0 != itemId })
                        if let referenceId = referenceId {
                            var inserted = false
                            for i in 0 ..< itemIds.count {
                                if itemIds[i] == referenceId {
                                    if fromIndex < toIndex {
                                        itemIds.insert(itemId, at: i + 1)
                                    } else {
                                        itemIds.insert(itemId, at: i)
                                    }
                                    inserted = true
                                    break
                                }
                            }
                            if !inserted {
                                itemIds.append(itemId)
                            }
                        } else if beforeAll {
                            itemIds.insert(itemId, at: 0)
                        } else {
                            itemIds.append(itemId)
                        }
                        return engine.peers.setForumChannelPinnedTopics(id: peerId, threadIds: itemIds)
                        |> map { _ -> Bool in
                        }
                        |> `catch` { _ -> Signal<Bool, NoError> in
                            return .single(false)
                        }
                        |> then(Signal<Bool, NoError>.single(true))
                    } else {
                        return .single(false)
                    }
                }
            } else {
                return .single(false)
            }
        case .savedMessagesChats:
            return .single(false)
        }
    }

    /// A window around the chat nearest to the display index.
    func request(_ request: ChatListV2WindowRequest) {
        guard let current = self.current else {
            return
        }
        switch request {
        case let .around(displayIndex):
            guard let index = chatListV2NearestChatIndex(current.chatIndices, around: displayIndex) else {
                return
            }
            Logger.shared.log("ChatListV2", "window around=\(displayIndex) count=\(current.items.count)")
            self.setLocationRequest(.navigation(index: index, filter: self.filter))
        case let .top(count):
            Logger.shared.log("ChatListV2", "window top=\(count) count=\(current.items.count)")
            self.setLocationRequest(.initial(count: count, filter: self.filter))
        }
    }

    /// The rows the requested window reads when it is the top one; nil for a window around a chat.
    var topWindowCount: Int? {
        if case let .initial(count, _) = self.locationRequestValue {
            return count
        }
        return nil
    }

    /// A window around the chat at `index` (a keyboard step to a chat outside this one); false when that window is
    /// the one already requested.
    @discardableResult
    func requestWindow(around index: EngineChatList.Item.Index) -> Bool {
        return self.setLocationRequest(.navigation(index: index, filter: self.filter))
    }

    /// The window at the top of the list; false when it is the one already requested.
    @discardableResult
    func requestTop() -> Bool {
        return self.setLocationRequest(.initial(count: ChatListV2Window.initialCount, filter: self.filter))
    }
}

private func chatListV2NearestChatIndex(_ indices: [EngineChatList.Item.Index?], around displayIndex: Int) -> EngineChatList.Item.Index? {
    if indices.isEmpty {
        return nil
    }
    let start = max(0, min(indices.count - 1, displayIndex))
    for distance in 0 ..< indices.count {
        if start + distance < indices.count, let index = indices[start + distance] {
            return index
        }
        if start - distance >= 0, let index = indices[start - distance] {
            return index
        }
    }
    return nil
}

/// A row's content: its entry, and the revision that lays every row out again when the folders or Premium change
/// (`ChatListV2RowRefresh`). State the rows read that neither carries is laid out by the page at once
/// (`ChatListV2PageView.setInlineNavigationLocation`).
private struct ChatListV2RowContent: Equatable {
    let entry: ChatListNodeEntry
    let refreshRevision: Int
}

/// What the rows are built from besides their entries, whose change lays every row out again (CLN:2862-2869).
private struct ChatListV2RowRefreshInputs: Equatable {
    let chatListFilters: [ChatListFilter]?
    let isPremium: Bool
}

/// The rows' left and right insets.
private struct ChatListV2RowSideInsets: Equatable {
    let left: CGFloat
    let right: CGFloat
}
