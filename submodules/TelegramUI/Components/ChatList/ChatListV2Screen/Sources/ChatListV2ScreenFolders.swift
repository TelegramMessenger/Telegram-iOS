import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatListUI
import ChatListFilterTabContainerNode
import HorizontalTabsComponent
import HeaderPanelContainerComponent
import PremiumUI
import ChatListV2Model
import ChatListV2ListHost
import ChatListHeaderNoticeComponent
import MediaPlaybackHeaderPanelComponent
import LiveLocationHeaderPanelComponent
import GlobalControlPanelsContext

// The root's folders (reference 6.3 and 8): the tabs in the header, their data (`ChatListControllerImpl.reloadFilters`,
// CLC:3913-4037) and switching (`selectTab`, CLC:4052-4100; `navigateToFolder`, CLC:4166-4200).
extension ChatListV2Screen {
    /// The folders' subscription: the tabs, the pages' order and definitions, the premium limit.
    func reloadFolders() -> Disposable {
        let accountPeerId = self.context.account.peerId
        var filterItems = chatListFilterItems(context: self.context)
        if ChatListV2DebugSwitches.fakeFolders {
            filterItems = filterItems
            |> map { count, items -> (Int, [(ChatListFilter, Int, Bool)]) in
                var items = items
                if !items.contains(where: { if case .allChats = $0.0 { return true } else { return false } }) {
                    items.insert((.allChats, 0, false), at: 0)
                }
                let fake: [(Int32, String, ChatListFilterPeerCategories)] = [(9001, "Channels", .channels), (9002, "Bots", .bots), (9003, "Empty", [])]
                for (id, title, categories) in fake {
                    let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: categories, excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil)
                    items.append((.filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: false), emoticon: nil, data: data), 0, false))
                }
                return (count, items)
            }
        }
        return (combineLatest(queue: .mainQueue(),
            filterItems,
            self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: accountPeerId)),
            self.context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false))
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] countAndFilterItems, accountPeer, limits in
            guard let self else {
                return
            }
            let emissionToken = self.folderEmissionTokens.take()
            let isPremium = accountPeer?.isPremium
            self.isPremium = isPremium ?? false

            var tabEntries: [ChatListFilterTabEntry] = []
            var items: [ChatListV2FolderId] = []
            var filters: [Int32: ChatListFilter] = [:]
            for (filter, unreadCount, hasUnmutedUnread) in countAndFilterItems.1 {
                switch filter {
                case .allChats:
                    if let isPremium, !isPremium && tabEntries.count > 0 {
                        tabEntries.insert(.all(unreadCount: 0), at: 0)
                    } else {
                        tabEntries.append(.all(unreadCount: 0))
                    }
                    items.append(.all)
                case let .filter(id, title, _, _):
                    tabEntries.append(.filter(id: id, text: title, unread: ChatListFilterTabEntryUnreadCount(value: unreadCount, hasUnmuted: hasUnmutedUnread)))
                    items.append(.filter(id))
                    filters[id] = filter
                }
            }
            let order = chatListV2FolderOrder(items: items, isPremium: isPremium)
            let first: ChatListV2FolderId
            switch countAndFilterItems.1.first?.0 ?? .allChats {
            case .allChats:
                first = .all
            case let .filter(id, _, _, _):
                first = .filter(id)
            }
            let previousOrder = self.shared.folders?.order ?? []
            let wasInitialized = self.shared.folders != nil
            let selected = chatListV2ResolvedFolderSelection(selected: wasInitialized ? self.shared.selectedFolder : nil, previousOrder: previousOrder, order: order, first: first)
            let selectionChanged = selected != self.shared.selectedFolder
            let filtersLimit = isPremium == false ? limits.maxFoldersCount : nil
            let folders = ChatListV2FolderState(order: order, filters: filters, tabEntries: tabEntries, limit: filtersLimit)

            if selectionChanged && wasInitialized {
                // The selected folder is gone: the tabs switch as a tap would, among the folders as they were (its page and
                // neighbours stay, and the new one comes from its side); the new folders apply once it is current
                // (`ChatListContainerNode.updateAvailableFilters`, CLCN:909-929). Only the latest emission's folders apply:
                // a later one (its own switch, or applied at once after a swipe) supersedes this one, whose completion
                // can still run after it. The token is the latest from the moment it is taken: a switch to a loaded page
                // finishes, and applies, inside this emission.
                let apply: () -> Void = { [weak self] in
                    guard let self, self.folderEmissionTokens.isLatest(emissionToken) else {
                        return
                    }
                    let current = self.shared.selectedFolder
                    self.shared.updateFolders(folders, selected: folders.order.contains(current) ? current : selected)
                    self.shared.onFoldersUpdated?(.immediate)
                }
                if let switchToFolder = self.shared.switchToFolder {
                    switchToFolder(selected, apply)
                } else {
                    apply()
                }
            } else {
                self.shared.updateFolders(folders, selected: selected)
                self.shared.onFoldersUpdated?(wasInitialized ? ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut)) : .immediate)
            }
            if !wasInitialized {
                self.foldersReady.set(self.shared.currentPageData.dataReady.get())
            }
            self.foldersVersionValue += 1
            self.foldersVersion.set(self.foldersVersionValue)
            (self.parent as? TabBarController)?.updateLayout(transition: .immediate)
        })
    }

    /// The header's panels (`ChatListControllerNode.updateNavigationBar`, CLCN:1619-1783): the folder tabs when there is
    /// more than one folder.
    func headerPanels(isTablet: Bool) -> AnyComponent<Empty>? {
        let presentationData = self.presentationData
        // The notice, the player and live locations (CLCN:1519-1617), on every list.
        var panels: [HeaderPanelContainerComponent.Panel] = []
        if let chatListNotice = self.globalControlPanelsContextState?.chatListNotice {
            panels.append(HeaderPanelContainerComponent.Panel(
                key: "chatListNotice",
                orderIndex: 0,
                component: AnyComponent(ChatListHeaderNoticeComponent(
                    context: self.context,
                    theme: presentationData.theme,
                    strings: presentationData.strings,
                    data: chatListNotice,
                    activateAction: { [weak self] notice in
                        guard let self else {
                            return
                        }
                        switch notice {
                        case .clearStorage:
                            self.shared.currentPageData.interactionHost.interaction?.openStorageManagement()
                        case .setupPassword:
                            self.shared.currentPageData.interactionHost.interaction?.openPasswordSetup()
                        case .premiumUpgrade, .premiumAnnualDiscount, .premiumRestore:
                            self.shared.currentPageData.interactionHost.interaction?.openPremiumIntro()
                        case .xmasPremiumGift:
                            self.shared.currentPageData.interactionHost.interaction?.openPremiumGift([], nil)
                        case .premiumGrace:
                            self.shared.currentPageData.interactionHost.interaction?.openPremiumManagement()
                        case .setupBirthday:
                            self.shared.currentPageData.interactionHost.interaction?.openBirthdaySetup()
                        case let .birthdayPremiumGift(peers, birthdays):
                            self.shared.currentPageData.interactionHost.interaction?.openPremiumGift(peers, birthdays)
                        case .reviewLogin:
                            break
                        case .reviewBotConnection:
                            break
                        case let .starsSubscriptionLowBalance(amount, _):
                            self.shared.currentPageData.interactionHost.interaction?.openStarsTopup(amount.value)
                        case .setupPhoto:
                            self.shared.currentPageData.interactionHost.interaction?.openPhotoSetup()
                        case .accountFreeze:
                            self.shared.currentPageData.interactionHost.interaction?.openAccountFreezeInfo()
                        case .simBinding:
                            self.push(self.context.sharedContext.makeSimVerificationScreen(context: self.context, startsMainAction: false))
                        case let .link(_, url, _, _):
                            self.shared.currentPageData.interactionHost.interaction?.openUrl(url)
                        }
                    },
                    dismissAction: { [weak self] notice in
                        guard let self else {
                            return
                        }
                        self.globalControlPanelsContext.dismissChatListNotice(parentController: self, notice: notice)
                    },
                    selectAction: { [weak self] notice, isPositive in
                        guard let self else {
                            return
                        }
                        switch notice {
                        case let .reviewLogin(newSessionReview, _):
                            self.shared.currentPageData.interactionHost.interaction?.performActiveSessionAction(newSessionReview, isPositive)
                        case let .reviewBotConnection(newBotConnectionReview, _, _):
                            self.shared.currentPageData.interactionHost.interaction?.performBotConnectionReviewAction(newBotConnectionReview, isPositive)
                        default:
                            break
                        }
                    }
                )))
            )
        }
        if let mediaPlayback = self.globalControlPanelsContextState?.mediaPlayback {
            if let playlistLocation = mediaPlayback.playlistLocation as? PeerMessagesPlaylistLocation, case let .custom(_, _, _, _, hidePanel) = playlistLocation, hidePanel {

            } else {
                panels.append(HeaderPanelContainerComponent.Panel(
                    key: "media",
                    orderIndex: 1,
                    component: AnyComponent(MediaPlaybackHeaderPanelComponent(
                        context: self.context,
                        theme: presentationData.theme,
                        strings: presentationData.strings,
                        data: mediaPlayback,
                        controller: { [weak self] in
                            return self
                        }
                    )))
                )
            }
        }
        if let liveLocation = self.globalControlPanelsContextState?.liveLocation {
            panels.append(HeaderPanelContainerComponent.Panel(
                key: "liveLocation",
                orderIndex: 2,
                component: AnyComponent(LiveLocationHeaderPanelComponent(
                    context: self.context,
                    theme: presentationData.theme,
                    strings: presentationData.strings,
                    data: liveLocation,
                    controller: { [weak self] in
                        return self
                    }
                )))
            )
        }

        guard let folders = self.shared.folders, folders.tabEntries.count > 1 else {
            if panels.isEmpty {
                return nil
            }
            return AnyComponent(HeaderPanelContainerComponent(
                theme: presentationData.theme,
                tabs: nil,
                panels: panels
            ))
        }
        let selectedTab: HorizontalTabsComponent.Tab.Id
        switch self.shared.selectedFolder {
        case .all:
            selectedTab = AnyHashable(Int32.min)
        case let .filter(id):
            selectedTab = AnyHashable(id)
        }
        let isEditing = self.isReorderingFolders || (self.shared.currentPageData.interactionHost.currentState.editing && !self.didBeginSelectingChatsWhileEditing)

        let tabs = AnyComponent(HorizontalTabsComponent(
            context: self.context,
            theme: presentationData.theme,
            tabs: folders.tabEntries.map { entry -> HorizontalTabsComponent.Tab in
                let id: HorizontalTabsComponent.Tab.Id
                let title: HorizontalTabsComponent.Tab.Title
                var badge: HorizontalTabsComponent.Tab.Badge?
                var accessibilityValue: String?
                var isMainTab = false
                switch entry {
                case .all:
                    id = Int32.min
                    title = HorizontalTabsComponent.Tab.Title(text: presentationData.strings.ChatList_Tabs_All, entities: [], enableAnimations: false)
                    isMainTab = true
                case let .filter(idValue, text, unread):
                    id = AnyHashable(idValue)
                    title = HorizontalTabsComponent.Tab.Title(text: text.text, entities: text.entities, enableAnimations: text.enableAnimations)
                    if unread.value != 0 {
                        badge = HorizontalTabsComponent.Tab.Badge(title: "\(unread.value)", isAccent: unread.hasUnmuted)
                        accessibilityValue = presentationData.strings.VoiceOver_Chat_UnreadMessages(Int32(clamping: unread.value))
                    }
                }
                let folderId = ChatListV2FolderId(entry.id)
                return HorizontalTabsComponent.Tab(
                    id: id,
                    content: .title(title),
                    badge: badge,
                    action: { [weak self] in
                        guard let self, let folders = self.shared.folders else {
                            return
                        }
                        if folders.isLocked(folderId, isPremium: self.context.isPremium) {
                            self.displayFolderLimit()
                        } else {
                            self.selectTab(id: entry.id)
                        }
                    },
                    contextAction: { [weak self] sourceView, gesture in
                        guard let self, let folders = self.shared.folders else {
                            return
                        }
                        self.tabContextGesture(id: folderId.filterId, sourceView: sourceView, gesture: gesture, keepInPlace: false, isDisabled: folders.isLocked(folderId, isPremium: self.context.isPremium))
                    },
                    deleteAction: (!isEditing || isMainTab) ? nil : { [weak self] in
                        if let filterId = folderId.filterId {
                            self?.askForFolderRemoval(id: filterId)
                        }
                    },
                    accessibilityValue: accessibilityValue,
                    deleteAccessibilityLabel: presentationData.strings.Common_Delete,
                    contextAccessibilityLabel: presentationData.strings.Common_More
                )
            },
            selectedTab: selectedTab,
            isEditing: isEditing,
            liftWhileSwitching: !isTablet
        ))
        if self.isUnreadOnly {
            panels.insert(HeaderPanelContainerComponent.Panel(
                key: "unreadOnly",
                orderIndex: -1,
                component: AnyComponent(ChatListUnreadOnlyPanelComponent(
                    theme: presentationData.theme,
                    strings: presentationData.strings,
                    action: { [weak self] in
                        self?.setIsUnreadOnly(false)
                    }
                ))
            ), at: 0)
        }
        return AnyComponent(HeaderPanelContainerComponent(
            theme: presentationData.theme,
            tabs: tabs,
            panels: panels
        ))
    }

    /// As `ChatListControllerImpl.selectTab`: the Chats tab comes forward; the selected folder scrolls to top, another
    /// is switched to.
    func selectTab(id: ChatListFilterTabEntryId, switchToChatsIfNeeded: Bool = true) {
        if self.parent == nil, switchToChatsIfNeeded {
            if let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController {
                for controller in navigationController.viewControllers {
                    if let controller = controller as? TabBarController {
                        if let index = controller.controllers.firstIndex(of: self) {
                            controller.selectedIndex = index
                            break
                        }
                    }
                }
            }
        }
        var folderId = ChatListV2FolderId(id)
        if let filterId = folderId.filterId, self.shared.folders?.filters[filterId] == nil {
            folderId = .all
        }
        self.shared.switchToFolder?(folderId, nil)
    }

    /// The premium folder limit (CLC: `displayFilterLimit`): the limit screen, then the premium intro.
    func displayFolderLimit() {
        let context = self.context
        let filtersCount = self.shared.folders?.tabEntries.count(where: { entry in
            if case .all = entry {
                return false
            } else {
                return true
            }
        }) ?? 0
        var replaceImpl: ((ViewController) -> Void)?
        let controller = PremiumLimitScreen(context: context, subject: .folders, count: Int32(filtersCount), action: {
            let controller = PremiumIntroScreen(context: context, source: .folders)
            replaceImpl?(controller)
            return true
        })
        replaceImpl = { [weak controller] c in
            controller?.replace(with: c)
        }
        self.push(controller)
    }

    /// A page's interaction host, made with its page: the row actions, and edit mode as the other pages have it. The inline
    /// forum (`isInline`) never reads "Show Unread": the old screen's inline stack is a container of its own, which
    /// `setIsUnreadOnly` does not reach (CLCN:931-941, 2539).
    func setupPageHost(_ data: ChatListV2PageData, isInline: Bool = false) {
        let host = data.interactionHost
        self.setupRowActions(host)
        host.interaction?.highlightedChatLocation = self.highlightedChatLocation
        data.onAddedChats = { [weak self] peerIds in
            self?.addedChatsToList(peerIds)
        }
        // The side list's "All Messages" row opens the parent's own chat (CLC:1227-1232).
        host.sideListAllThreadsSelected = { [weak self] in
            guard let self, let interceptPeerSelection = self.interceptPeerSelection, case let .savedMessagesChats(parentPeerId) = self.location else {
                return
            }
            let _ = interceptPeerSelection(parentPeerId, nil, nil)
        }
        if !isInline {
            data.setIsUnreadOnly(self.isUnreadOnly)
        }
        data.onUnreadOnlyBecameEmpty = { [weak self, weak data] in
            guard let self, let data, data === self.shared.currentPageData else {
                return
            }
            self.setIsUnreadOnly(false)
        }
        host.didBeginSelectingChats = { [weak self] in
            self?.didBeginSelectingChats()
        }
        // `ChatListContainerNode.updateState`: edit mode and the selection are the same on every page. Not the inline
        // forum's, a container of its own (CLCN:2539).
        let current = self.shared.currentPageData.interactionHost
        if !isInline, current !== host, current.currentState.editing {
            host.updateState { state in
                var state = state
                state.editing = current.currentState.editing
                state.selectedPeerIds = current.currentState.selectedPeerIds
                return state
            }
        }
        // An unassigned callback is a row or notice tap that does nothing (#328: the mini app's OPEN button).
        assert(chatListV2UnassignedCallbacks(of: host, exempt: ChatListV2PageInteractionHost.callbacksUnsetOnTheChatList).isEmpty, "chat list v2 leaves interaction callbacks unassigned: \(chatListV2UnassignedCallbacks(of: host, exempt: ChatListV2PageInteractionHost.callbacksUnsetOnTheChatList))")
    }

    /// A chat was selected by a long press or a swipe's Select (CLC:2293-2310): edit mode comes on, and the tabs leave
    /// their editing look.
    func didBeginSelectingChats() {
        if self.didBeginSelectingChatsWhileEditing {
            return
        }
        if !self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.editing {
            self.editPressed()
        }
        self.didBeginSelectingChatsWhileEditing = true
        self.headerContentUpdated(transition: .animated(duration: 0.2, curve: .easeInOut))
    }

    /// Reorder Tabs (reference 10.4): the tabs take their editing look and the tab bar is disabled until Done.
    func beginReorderingFolders() {
        self.isReorderingFolders = true
        self.isReorderingTabsValue.set(true)
        (self.parent as? TabBarController)?.updateIsTabBarEnabled(false, transition: .animated(duration: 0.2, curve: .easeInOut))
        self.headerContentUpdated(transition: .animated(duration: 0.2, curve: .easeInOut))
    }

    /// Done while reordering (CLC: `reorderingDonePressed`): the tabs' order is written, then the reorder ends.
    func reorderingDonePressed() -> Bool {
        guard self.isReorderingFolders || self.shared.currentPageData.interactionHost.currentState.editing else {
            return false
        }
        var reorderedFilterIds: [Int32]?
        if let reorderedItemIds = self.componentView?.headerHost?.tabsView?.reorderedItemIds {
            reorderedFilterIds = reorderedItemIds.compactMap { item -> Int32? in
                guard let value = item.base as? Int32 else {
                    return nil
                }
                if value == Int32.min {
                    return 0
                }
                return value
            }
        }
        let completion: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            self.isReorderingFolders = false
            self.isReorderingTabsValue.set(false)
            (self.parent as? TabBarController)?.updateIsTabBarEnabled(true, transition: .animated(duration: 0.2, curve: .easeInOut))
            self.headerContentUpdated(transition: .animated(duration: 0.2, curve: .easeInOut))
        }
        if let reorderedFilterIds {
            let _ = (self.context.engine.peers.updateChatListFiltersInteractively { stateFilters in
                var updatedFilters: [ChatListFilter] = []
                for id in reorderedFilterIds {
                    if let index = stateFilters.firstIndex(where: { $0.id == id }) {
                        updatedFilters.append(stateFilters[index])
                    }
                }
                updatedFilters.append(contentsOf: stateFilters.compactMap { filter -> ChatListFilter? in
                    if !updatedFilters.contains(where: { $0.id == filter.id }) {
                        return filter
                    } else {
                        return nil
                    }
                })
                return updatedFilters
            }
            |> deliverOnMainQueue).startStandalone(completed: {
                completion()
            })
        } else {
            completion()
        }
        return true
    }

    /// "Show Unread" (reference 6.3; CLC: `setIsUnreadOnly`): every page reads only its unread chats, with a panel under
    /// the tabs that ends it; turned on from a tab's menu it also switches to that tab.
    func setIsUnreadOnly(_ value: Bool, switchingTo id: ChatListFilterTabEntryId? = nil) {
        if self.isUnreadOnly == value {
            return
        }
        self.isUnreadOnly = value
        for data in self.shared.allPageData {
            data.setIsUnreadOnly(value)
        }
        if let id, ChatListV2FolderId(id) != self.shared.selectedFolder {
            self.selectTab(id: id)
        }
        self.headerContentUpdated(transition: .animated(duration: 0.4, curve: .spring))
    }

    /// "Show Unread" stays on across tabs, but ends on a folder that shows only unread chats by itself, or that has
    /// nothing unread (CLC:611-620).
    func folderBecameCurrent(_ id: ChatListV2FolderId) {
        guard self.isUnreadOnly else {
            return
        }
        var showsOnlyUnread = false
        if let filterId = id.filterId, let filter = self.shared.folders?.filters[filterId], case let .filter(_, _, _, data) = filter {
            showsOnlyUnread = data.excludeRead
        }
        if showsOnlyUnread || self.shared.currentPageData.isUnreadOnlyEmpty {
            self.setIsUnreadOnly(false)
        }
    }

    public func navigateToFolder(folderId: Int32, completion: @escaping () -> Void) {
        let _ = (self.foldersVersion.get()
        |> filter { [weak self] _ in
            return self?.shared.folders?.filters[folderId] != nil
        }
        |> take(1)
        |> map { _ -> Bool in
            return true
        }
        |> timeout(1.0, queue: .mainQueue(), alternate: .single(false))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
            guard let self else {
                return
            }
            // The inline forum closes, and the completion waits for the folder to be current (CLC:4187-4196).
            if self.inlineData != nil || self.pendingInlineData != nil {
                self.setInlineChatList(location: nil)
            }
            if self.shared.selectedFolder != .filter(folderId), let switchToFolder = self.shared.switchToFolder {
                switchToFolder(.filter(folderId), completion)
            } else {
                completion()
            }
        })
    }
}
