import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import AppBundle
import PresentationDataUtils
import ViewControllerComponent
import ChatListUI
import ChatListV2Model
import ChatListHeaderComponent
import StoryPeerListComponent
import ComponentFlow
import NavigationBarComponent
import ContextUI
import TelegramUIPreferences
import SearchUI
import TooltipUI
import GlobalControlPanelsContext
import ArchiveInfoScreen

/// The chat list on ComponentFlow and CoreList (docs/superpowers/specs/2026-11-18-chat-list-v2-design.md). The factory
/// (`SharedAccountContextImpl.makeChatListController`) returns it instead of `ChatListControllerImpl` when
/// `ChatListV2Switch` decides so. Its behaviour is split by subject into `ChatListV2Screen*.swift` (see this module's
/// CLAUDE.md).
public final class ChatListV2Screen: ViewControllerComponentContainer, ChatListSupportHost, ChatListMenuHost, KeyShortcutResponder, UnclaimedKeyPressResponder {
    public let context: AccountContext
    public let location: ChatListControllerLocation
    public let previewing: Bool
    public let isSideList: Bool
    private let controlsHistoryPreload: Bool

    public var interceptPeerSelection: ((EnginePeer.Id, Int64?, EngineMessage.Id?) -> Bool)?
    public var sideListMoreAction: ((UIView, ContextGesture?) -> Void)?
    public var subChatRemovalConfirmed: ((EnginePeer.Id, Int64) -> Void)?
    public var subChatRemovalUndone: ((EnginePeer.Id, Int64) -> Void)?
    public var supportShowsListOnly: Bool = false {
        didSet {
            if self.supportShowsListOnly != oldValue {
                self.shared.onFoldersUpdated?(.immediate)
                self.supportUpdateSearchPresentation()
            }
        }
    }
    public var supportNarrowListPeerId: EnginePeer.Id? {
        didSet {
            self.supportNarrowListPeerIdUpdated(oldValue: oldValue)
        }
    }
    private(set) var supportNarrowListIsRevealed: Bool = false
    var supportFollowedChatLocation: ChatLocation?
    var supportPendingSearchText: String?
    var supportPreviewIsMoving: Bool = false

    let shared: ChatListV2ScreenShared
    private let readyValue = Promise<Bool>()
    override public var ready: Promise<Bool> {
        return self.readyValue
    }
    /// The screen draws its own header (no Display bar) and takes part in navigation bar transitions with it, a search
    /// included (CLC:117-124).
    override public var navigationBarTransitionSource: NavigationBarTransitionSource? {
        guard self.isNodeLoaded else {
            return nil
        }
        return self.componentView?.headerHost?.headerView
    }

    let storiesReady = ValuePromise<Bool>(false, ignoreRepeated: true)
    private(set) var didAppearOnce = false
    var hasAppeared: Bool {
        return self.didAppearOnce
    }
    private var displayNodeShim: ChatListV2DisplayNodeShim?
    private(set) var headerModel: ChatListV2HeaderModel?
    let sharedOpenStoryProgressDisposable = MetaDisposable()
    /// The action flows' running operations (`ChatListControllerImpl.actionDisposables`).
    let actionDisposables = DisposableSet()
    let joinForumDisposable = MetaDisposable()

    // Folders (`ChatListV2ScreenFolders.swift`).
    var isPremium = false
    /// Folder reorder (reference 10.4).
    var isReorderingFolders = false
    /// Chats were selected in edit mode: the tabs leave their editing look (CLC: `didBeginSelectingChatsWhileEditing`).
    var didBeginSelectingChatsWhileEditing = false
    /// "Show Unread" (reference 6.3).
    var isUnreadOnly = false
    /// The first folders update was applied and the selected page has rows (CLC: `mainReady`).
    let foldersReady = Promise<Bool>()
    let isReorderingTabsValue = ValuePromise<Bool>(false, ignoreRepeated: true)
    var foldersVersionValue = 0
    /// Each folder emission's token: a removed selected folder's deferred folder state applies only while it is the latest.
    var folderEmissionTokens = ChatListV2LatestToken()
    let foldersVersion = ValuePromise<Int>(0, ignoreRepeated: true)
    private var foldersDisposable: Disposable?

    /// The header's panels' sources: the chat list notice, the player, live locations (`GlobalControlPanelsContext`).
    let globalControlPanelsContext: GlobalControlPanelsContext
    private(set) var globalControlPanelsContextState: GlobalControlPanelsContext.State?
    private var globalControlPanelsContextStateDisposable: Disposable?

    // Stories (`ChatListV2ScreenStories.swift`).
    var storyPostingAvailability: StoriesConfiguration.PostingAvailability = .disabled
    /// The story camera following the pager's drag (`storyCameraPanGestureChanged`).
    var storyCameraTransitionInCoordinator: StoryCameraTransitionInCoordinator?
    var storyCameraTooltip: TooltipScreen?
    var currentTooltipUpdateTimer: Foundation.Timer?
    var displayedStoriesTooltip = false
    weak var emojiStatusSelectionController: ViewController?
    var previousEmojiSetupTimestamp: Double?
    weak var storyTooltip: TooltipScreen?
    private var storyPostingAvailabilityDisposable: Disposable?
    private var badgeDisposable: Disposable?

    /// A forum's side list: its most used topic icons (layer 234's `top_icons`), shown as tags under the header's
    /// search; empty while unknown or when the forum has none (CLC:164-169).
    var sideListTopicIconFileIds: [Int64] = []
    /// The selected tag, while the search is open: the search shows the topics with that icon.
    var sideListSelectedTopicIconFileId: Int64?
    let sideListTopicIconsDisposable = MetaDisposable()

    /// The profile the side list's header is about to push, and the one it expanded into (CLC:180-181).
    weak var sideListExpansionProfileToPush: ViewController?
    private weak var sideListExpandedProfile: ViewController?

    private var presentationDataDisposable: Disposable?
    private var appliedPresentationData: PresentationData?

    /// The appearance prompts' once-only state (`ChatListV2ScreenLifecycle.swift`).
    let lifecycle = ChatListV2LifecycleState()

    /// The chat open beside the list on a split screen (`updateNavigationCustomData`), highlighted on every page.
    private(set) var highlightedChatLocation: ChatListHighlightedLocation?

    // The inline forum (`ChatListV2ScreenInlineForum.swift`).
    var inlineData: ChatListV2PageData?
    var inlineHeaderModel: ChatListV2HeaderModel?
    /// The header on screen (`effectiveContext`): the inline forum's while it is open.
    var effectiveHeaderModel: ChatListV2HeaderModel? {
        return self.inlineHeaderModel ?? self.headerModel
    }
    var pendingInlineData: ChatListV2PageData?
    let pendingInlineDisposable = MetaDisposable()

    // Search (`ChatListV2ScreenSearch.swift`).
    var v2SearchDisplayController: SearchDisplayController?
    var disappearingSearchController: SearchDisplayController?
    var previousSearchToggleTimestamp: Double?
    public internal(set) var isSearchActive: Bool = false
    let openMessageFromSearchDisposable = MetaDisposable()
    private(set) var currentContainerLayout: ContainerViewLayout?

    /// A tap on the disabled tab bar (folder reorder, edit mode) ends it, as Done does.
    override public func tabBarDisabledAction() {
        self.donePressed()
    }

    override public func tabBarActivateSearch() {
        if self.context.supportContext != nil {
            self.activateSearch(filter: .chats, query: nil, searchContentNode: nil, isFromTabBar: true)
        }
    }

    override public func tabBarDeactivateSearch() {
        if self.context.supportContext != nil {
            self.deactivateSearch(animated: true)
        }
    }

    /// The tab bar's swipe between tabs takes the horizontal swipes the folder pager leaves on the root list in its
    /// plain state, as on the old screen (`ChatListControllerImpl.tabBarSwipeAllowedDirections`): both ways without
    /// folders, to the previous tab at the first folder and to the next one at the last.
    override public func tabBarSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        // Not while the folders are reordered (Reorder Tabs), as the old screen's `isReorderingFilters`.
        guard self.isNodeLoaded, case .chatList(.root) = self.location, !self.previewing, !self.isSideList, !self.isSearchActive, !self.isReorderingFolders, let componentView = self.componentView else {
            return []
        }
        return componentView.tabBarSwipeAllowedDirections(at: self.view.convert(point, to: componentView))
    }

    /// The Chats tab icon's long-press menu, ChatListUI's, as on the old screen: Edit Folders, All Chats while a folder is
    /// open, and the folders with their unread counts.
    override public func tabBarItemContextAction(sourceView: ContextExtractedContentContainingView, gesture: ContextGesture) {
        presentChatListTabBarMenu(context: self.context, sourceView: sourceView, gesture: gesture, state: { [weak self] in
            guard let self else {
                return nil
            }
            return (self.presentationData, self.chatListDisplayNode.effectiveContainerNode.currentItemNode.chatListFilter != nil)
        }, foldersCount: { [weak self] in
            return self?.foldersCount ?? 0
        }, openFilterSettings: { [weak self] in
            self?.openFilterSettings()
        }, selectTab: { [weak self] id in
            self?.selectTab(id: id)
        })
    }

    override public func toolbarActionSelected(action: ToolbarActionOption) {
        self.v2ToolbarActionSelected(action: action)
    }
    var storySubscriptionsDisposable: Disposable?
    var storyArchiveSubscriptionsDisposable: Disposable?
    var storyProgressDisposable: Disposable?
    var preloadStorySubscriptionsDisposable: Disposable?
    var preloadStoryResourceDisposables: [EngineMedia.Id: Disposable] = [:]
    let hasPendingStoriesPromise = ValuePromise<Bool>(false, ignoreRepeated: true)

    public init(context: AccountContext, location: ChatListControllerLocation, controlsHistoryPreload: Bool, hideNetworkActivityStatus: Bool, previewing: Bool, enableDebugActions: Bool, isSideList: Bool) {
        self.controlsHistoryPreload = controlsHistoryPreload
        self.context = context
        self.location = location
        self.previewing = previewing
        self.isSideList = isSideList

        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let shared = ChatListV2ScreenShared(
            context: context,
            location: location,
            presentationData: ChatListPresentationData(theme: presentationData.theme, fontSize: presentationData.listsFontSize, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameSortOrder: presentationData.nameSortOrder, nameDisplayOrder: presentationData.nameDisplayOrder, disableAnimations: true),
            isSideList: isSideList
        )
        self.shared = shared
        // CLC:344-363.
        var groupCallPanelSource: EnginePeer.Id?
        var chatListNotices = false
        switch location {
        case let .chatList(groupId):
            if case .root = groupId {
                chatListNotices = true
            }
        case let .forum(peerId):
            groupCallPanelSource = peerId
        case .savedMessagesChats:
            break
        }
        self.globalControlPanelsContext = GlobalControlPanelsContext(
            context: context,
            mediaPlayback: true,
            liveLocationMode: .all,
            groupCalls: groupCallPanelSource,
            chatListNotices: chatListNotices
        )
        super.init(context: context, component: ChatListV2ScreenComponent(context: context, location: location, shared: shared), navigationBarAppearance: .none)

        // The Chats tab icon's long-press menu (CLC:370, `tabBarItemContextAction`).
        self.tabBarItemContextActionType = .always

        self.globalControlPanelsContextStateDisposable = (self.globalControlPanelsContext.state
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self else {
                return
            }
            self.globalControlPanelsContextState = state
            self.headerContentUpdated(transition: .animated(duration: 0.4, curve: .spring))
        })

        // Reference 2.1: the root waits for its list's first rows (arrived, not laid out: nothing lays the screen out
        // before it is ready) and the first story subscriptions (`setupStories`, CLC:1979-2167).
        // A theme, strings or list text change reaches every page's rows (CLC:535-548; the old screen reacts to the
        // theme and the strings, which a font size or date format change also replaces here).
        self.appliedPresentationData = presentationData
        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData in
            guard let self else {
                return
            }
            if let previous = self.appliedPresentationData, previous.theme === presentationData.theme, previous.strings === presentationData.strings, previous.listsFontSize == presentationData.listsFontSize, previous.dateTimeFormat == presentationData.dateTimeFormat, previous.nameSortOrder == presentationData.nameSortOrder, previous.nameDisplayOrder == presentationData.nameDisplayOrder {
                return
            }
            self.appliedPresentationData = presentationData
            let listPresentationData = ChatListPresentationData(theme: presentationData.theme, fontSize: presentationData.listsFontSize, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameSortOrder: presentationData.nameSortOrder, nameDisplayOrder: presentationData.nameDisplayOrder, disableAnimations: true)
            self.shared.updatePresentationData(listPresentationData)
            self.inlineData?.updatePresentationData(listPresentationData)
            if let pendingInlineData = self.pendingInlineData, pendingInlineData !== self.inlineData {
                pendingInlineData.updatePresentationData(listPresentationData)
            }
            self.componentView?.updatePresentationData(presentationData)
            // The tab's title and its animation (CLC:790-801).
            if !self.previewing, case .chatList(groupId: .root) = self.location {
                self.tabBarItem.title = presentationData.strings.DialogList_Title
                self.tabBarItem.animationName = presentationData.reduceMotion ? nil : "TabChats"
            }
        })
        self.setupStories()
        self.setupDownloads()
        self.setupPageHost(shared.rootPageData)
        shared.onPageDataCreated = { [weak self] data in
            self?.setupPageHost(data)
        }
        let headerModel = ChatListV2HeaderModel(context: context, location: location, screen: self, hideNetworkActivityStatus: hideNetworkActivityStatus, currentHost: shared.currentHost.get(), isReorderingTabs: self.isReorderingTabsValue.get())
        self.headerModel = headerModel
        shared.headerModel = headerModel

        self.scrollToTop = { [weak self] in
            self?.scrollContentToTop()
        }
        // The tab's re-tap (`ChatListControllerImpl.scrollToTopWithTabBar`, CLC:480-520): it closes the search, then (near
        // the top) the inline forum; near the top of a folder other than the first it goes to the first folder; otherwise
        // the list scrolls to top.
        self.scrollToTopWithTabBar = { [weak self] in
            guard let self, let componentView = self.componentView else {
                return
            }
            if self.v2SearchDisplayController != nil {
                self.deactivateSearch(animated: true)
                return
            }
            if case let .known(offset)? = componentView.currentOffset, offset <= ChatListV2HeaderMetrics.searchFold + 1.0, self.inlineData != nil {
                self.setInlineChatList(location: nil, animated: true)
                return
            }
            if case let .known(offset)? = componentView.currentOffset, offset <= ChatListV2HeaderMetrics.searchFold + 1.0, let first = self.shared.folders?.order.first, first != self.shared.selectedFolder {
                self.selectTab(id: first.tabEntryId)
                return
            }
            componentView.scrollToTop()
        }
        // CLC:628-644.
        self.storyPostingAvailabilityDisposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration))
        |> map { view -> AppConfiguration in
            let appConfiguration: AppConfiguration = view?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
            return appConfiguration
        }
        |> distinctUntilChanged
        |> map { [isSupportAccount = context.supportContext != nil] appConfiguration -> StoriesConfiguration.PostingAvailability in
            if isSupportAccount {
                return .disabled
            }
            return StoriesConfiguration.with(appConfiguration: appConfiguration).posting
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] postingAvailability in
            self?.storyPostingAvailability = postingAvailability
        })
        if context.supportContext != nil {
            self.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: false), transition: .immediate)
        }
        if !previewing, case .chatList(groupId: .root) = location {
            self.foldersDisposable = self.reloadFolders()
        } else {
            self.foldersReady.set(.single(true))
        }
        self.readyValue.set(combineLatest(shared.rootPageData.dataReady.get(), self.storiesReady.get(), self.foldersReady.get())
        |> map { listReady, storiesReady, foldersReady -> Bool in
            return listReady && storiesReady && foldersReady
        }
        |> filter { $0 }
        |> take(1))

        // The Chats tab's badge: the total unread count (CLC:522-533).
        self.badgeDisposable = (combineLatest(renderedTotalUnreadCount(accountManager: context.sharedContext.accountManager, engine: context.engine), context.sharedContext.presentationData) |> deliverOnMainQueue).startStrict(next: { [weak self] count, presentationData in
            guard let self else {
                return
            }
            if count.0 == 0 {
                self.tabBarItem.badgeValue = ""
                self.tabBarItem.accessibilityValue = nil
            } else {
                self.tabBarItem.badgeValue = compactNumericCountString(Int(count.0), decimalSeparator: presentationData.dateTimeFormat.decimalSeparator)
                self.tabBarItem.accessibilityValue = presentationData.strings.VoiceOver_Chat_UnreadMessages(count.0)
            }
        })

        if !previewing, case .chatList(groupId: .root) = location {
            // As `ChatListControllerImpl.init` sets it.
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            self.tabBarItem.title = presentationData.strings.DialogList_Title
            let icon: UIImage?
            if useSpecialTabBarIcons() {
                icon = UIImage(bundleImageName: "Chat List/Tabs/Holiday/IconChats")
            } else {
                icon = UIImage(bundleImageName: "Chat List/Tabs/IconChats")
            }
            self.tabBarItem.image = icon
            self.tabBarItem.selectedImage = icon
            if !presentationData.reduceMotion {
                self.tabBarItem.animationName = "TabChats"
                self.tabBarItem.animationOffset = CGPoint(x: 0.0, y: UIScreenPixel)
            }
        }
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        self.sideListTopicIconsDisposable.dispose()
        self.storySubscriptionsDisposable?.dispose()
        self.storyArchiveSubscriptionsDisposable?.dispose()
        self.storyProgressDisposable?.dispose()
        self.preloadStorySubscriptionsDisposable?.dispose()
        for (_, disposable) in self.preloadStoryResourceDisposables {
            disposable.dispose()
        }
        self.sharedOpenStoryProgressDisposable.dispose()
        self.actionDisposables.dispose()
        self.joinForumDisposable.dispose()
        self.foldersDisposable?.dispose()
        self.openMessageFromSearchDisposable.dispose()
        self.storyPostingAvailabilityDisposable?.dispose()
        self.globalControlPanelsContextStateDisposable?.dispose()
        self.badgeDisposable?.dispose()
        self.pendingInlineDisposable.dispose()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        let wasInVoiceOver = self.currentContainerLayout?.inVoiceOver ?? false
        self.currentContainerLayout = layout
        super.containerLayoutUpdated(layout, transition: transition)
        // VoiceOver turned on or off: the list goes to its top (CLC:3048-3050).
        if layout.inVoiceOver != wasInVoiceOver {
            self.scrollContentToTop()
        }
        // Under the header as it is laid out now (CLCN:2181-2188).
        let headerHeight = chatListSearchNavigationBarHeight(context: self.context, layout: layout, cleanNavigationBarHeight: self.componentView?.headerHost?.height ?? 0.0)
        self.supportUpdateSearchPresentation()
        self.v2SearchDisplayController?.containerLayoutUpdated(layout, navigationBarHeight: headerHeight, transition: transition)
        self.disappearingSearchController?.containerLayoutUpdated(layout, navigationBarHeight: headerHeight, transition: transition)
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The server's top icons follow the forum's topics (cached there for up to five minutes): fetched again on
        // every open of the side list (CLC:2246-2248).
        self.updateSideListTopicIcons()
        self.didAppearOnce = true
        self.componentView?.setIsShown(true)
        self.setupHistoryPreloadIfNeeded()
        self.runAppearancePrompts()
    }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // A pending delete is sent the moment the user opens a chat, switches tab or pops the screen (CLC:2728-2736).
        self.dismissAllUndoControllers()
        self.lifecycle.featuredFiltersDisposable.set(nil)
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.componentView?.setIsShown(false)
    }

    private var didSetupHistoryPreload = false

    /// As `ChatListControllerNode` (CLCN:405-432): the root tab feeds the account's history preload with its top chats,
    /// while preloads and background downloads are allowed.
    private func setupHistoryPreloadIfNeeded() {
        guard !self.didSetupHistoryPreload, self.controlsHistoryPreload, case .chatList(groupId: .root) = self.location, let preloadItems = self.componentView?.historyPreloadItems else {
            return
        }
        self.didSetupHistoryPreload = true
        let enablePreload = self.context.sharedContext.accountManager.sharedData(keys: Set([ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]))
        |> map { sharedData -> Bool in
            var automaticMediaDownloadSettings: MediaAutoDownloadSettings
            if let value = sharedData.entries[ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]?.get(MediaAutoDownloadSettings.self) {
                automaticMediaDownloadSettings = value
            } else {
                automaticMediaDownloadSettings = MediaAutoDownloadSettings.defaultSettings
            }
            return automaticMediaDownloadSettings.energyUsageSettings.autodownloadInBackground
        }
        |> distinctUntilChanged
        self.context.account.viewTracker.chatListPreloadItems.set(combineLatest(queue: .mainQueue(),
            self.context.sharedContext.enablePreloads.get(),
            preloadItems,
            enablePreload
        )
        |> map { enablePreloads, preloadItems, enablePreload -> Set<ChatHistoryPreloadItem> in
            if !enablePreloads || !enablePreload {
                return Set()
            } else {
                return Set(preloadItems)
            }
        })
    }

    /// The old screen's node names, for the copied action flows (`ChatListV2DisplayNodeShim`).
    var chatListDisplayNode: ChatListV2DisplayNodeShim {
        if let current = self.displayNodeShim {
            return current
        }
        let shared = self.shared
        let shim = ChatListV2DisplayNodeShim(currentHost: {
            return shared.currentPageData.interactionHost
        }, allHosts: {
            return shared.allPageData.map(\.interactionHost)
        }, inlineHost: { [weak self] in
            return self?.inlineData?.interactionHost
        }, playArchiveAnimation: { [weak self] in
            self?.componentView?.playArchiveAnimation()
        })
        // A topic's Select (`selectPeerThread`) starts edit mode as a chat's does (CLC:2517-2534, CLCN:2590).
        shim.mainContainerNode.didBeginSelectingChats = { [weak self] in
            self?.didBeginSelectingChats()
        }
        shim.inlineContainerNode.didBeginSelectingChats = { [weak self] in
            self?.didBeginSelectingChats()
        }
        self.displayNodeShim = shim
        return shim
    }

    func chatListHeaderView() -> ChatListHeaderComponent.View? {
        return self.componentView?.headerHost?.headerView?.headerContent.view as? ChatListHeaderComponent.View
    }

    var presentationData: PresentationData {
        return self.context.sharedContext.currentPresentationData.with { $0 }
    }

    /// As `ChatListControllerImpl.interceptsSelection`: the chat side list routes its selections to its chat.
    func interceptsSelection(peer: EnginePeer, threadId: Int64?, messageId: EngineMessage.Id?, isListRow: Bool) -> Bool {
        guard let interceptPeerSelection = self.interceptPeerSelection else {
            return false
        }
        let resolved = chatSideListResolvedSelection(location: self.location, peerId: peer.id, threadId: threadId, isListRow: isListRow)
        return interceptPeerSelection(resolved.peerId, resolved.threadId, messageId)
    }

    // MARK: Edit mode (CLC: editPressed, donePressed)

    func editPressed() {
        // With the inline forum open its own header shows Done (its model follows the forum's edit state; CLC:3458).
        if self.inlineData != nil {
        } else if case .chatList(.root) = self.location {
            self.headerModel?.leftButton = NavigationBarComponent.Button(id: "done", content: .text(title: self.presentationData.strings.Common_Done, isBold: true), action: { [weak self] _ in
                self?.donePressed()
            })
            (self.navigationController as? NavigationController)?.updateMasterDetailsBlackout(.details, transition: .animated(duration: 0.5, curve: .spring))
        } else {
            self.headerModel?.rightButton = NavigationBarComponent.Button(id: "done", content: .text(title: self.presentationData.strings.Common_Done, isBold: true), action: { [weak self] _ in
                self?.donePressed()
            })
            (self.navigationController as? NavigationController)?.updateMasterDetailsBlackout(.master, transition: .animated(duration: 0.5, curve: .spring))
        }
        self.didBeginSelectingChatsWhileEditing = false
        self.chatListDisplayNode.effectiveContainerNode.updateState { state in
            var state = state
            state.editing = true
            state.peerIdWithRevealedOptions = nil
            return state
        }
        self.headerContentUpdated(transition: .animated(duration: 0.2, curve: .easeInOut))
    }

    func donePressed() {
        let _ = self.reorderingDonePressed()
        self.didBeginSelectingChatsWhileEditing = false
        (self.navigationController as? NavigationController)?.updateMasterDetailsBlackout(nil, transition: .animated(duration: 0.4, curve: .spring))
        self.chatListDisplayNode.effectiveContainerNode.updateState { state in
            var state = state
            state.editing = false
            state.peerIdWithRevealedOptions = nil
            state.selectedPeerIds.removeAll()
            state.selectedThreadIds.removeAll()
            return state
        }
        self.headerContentUpdated(transition: .animated(duration: 0.2, curve: .easeInOut))
    }

    /// The header's content changed (the model's title or buttons): the root view lays the header out again.
    func headerContentUpdated(transition: ContainedViewLayoutTransition) {
        self.shared.onStoriesUpdated?(ComponentTransition(transition))
    }



    // The archive's "…" button: its menu (CLC:3833-3891); a tap opens it too (`ChatListLocationContext.performMoreAction`).
    func openArchiveMoreMenu(sourceView: UIView, gesture: ContextGesture?) {
        let _ = self.context.engine.privacy.updateGlobalPrivacySettings().startStandalone()
        
        let _ = (
            self.context.engine.messages.chatList(group: .archive, count: 10) |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] archiveChatList in
            guard let self else {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            var items: [ContextMenuItem] = []
            
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.ChatList_Archive_ContextSettings, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Customize"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, a in
                a(.default)
                
                guard let self else {
                    return
                }
                self.push(self.context.sharedContext.makeArchiveSettingsController(context: self.context))
            })))
            
            if !archiveChatList.items.isEmpty {
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.ChatList_Archive_ContextInfo, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Message/Question"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] _, a in
                    a(.default)
                    
                    guard let self else {
                        return
                    }
                    let _ = (self.context.engine.data.get(
                        TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy()
                    )
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] settings in
                        guard let self else {
                            return
                        }
                        self.push(ArchiveInfoScreen(context: self.context, settings: settings))
                    })
                })))
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.ChatList_ContextSelectChats, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Select"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] _, a in
                    a(.default)
                    
                    guard let self else {
                        return
                    }
                    self.editPressed()
                })))
            }

            let contextController = makeContextController(presentationData: presentationData, source: .reference(ChatListV2HeaderContextReferenceContentSource(controller: self, sourceView: self.headerMenuSourceView(sourceView))), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            self.presentInGlobalOverlay(contextController)
        })
    }

    func performArchiveMoreAction(sourceView: UIView) {
        if case .chatList(.archive) = self.location {
            self.openArchiveMoreMenu(sourceView: sourceView, gesture: nil)
        }
    }

    func headerMenuSourceView(_ sourceView: UIView) -> UIView {
        return self.chatListHeaderView()?.navigationButtonContextContainer(sourceView: sourceView) ?? sourceView
    }

    /// `ChatListControllerImpl.updateNavigationCustomData` (CLC:323-327): the split screen's open chat, highlighted on
    /// every page's rows (`ChatListNode.updateSelectedChatLocation`); pages made later take it in `setupPageHost`.
    override public func updateNavigationCustomData(_ data: Any?, progress: CGFloat, transition: ContainedViewLayoutTransition) {
        let location = (data as? ChatLocation).map { ChatListHighlightedLocation(location: $0, progress: progress) }
        self.highlightedChatLocation = location
        self.applyHighlightedChatLocation(transition: transition)
        self.supportFollowedChatLocationUpdated(data as? ChatLocation)
    }

    /// The support master pane was pulled open or let go (CLC:346-354).
    override public func narrowMasterRevealUpdated(_ isRevealed: Bool) {
        guard self.supportNarrowListIsRevealed != isRevealed else {
            return
        }
        self.supportNarrowListIsRevealed = isRevealed
        self.supportNarrowListIsRevealedUpdated()
    }

    func applyHighlightedChatLocation(transition: ContainedViewLayoutTransition) {
        let location = self.supportRowHighlight
        var datas = self.shared.allPageData
        if let inlineData = self.inlineData {
            datas.append(inlineData)
        }
        for data in datas {
            data.interactionHost.interaction?.highlightedChatLocation = location
        }
        self.componentView?.forEachPage { page in
            page.updateHighlightedRows(transition: transition)
        }
    }

    /// The side list's title pill grows into the profile its header opens, and the profile shrinks back into it
    /// (CLC:183-206).
    override public func navigationExpansionSource(above controller: ViewController, operation: NavigationExpansionOperation) -> NavigationExpansionSource? {
        guard self.isSideList, self.isNodeLoaded else {
            return nil
        }
        switch operation {
        case .push:
            guard let profile = self.sideListExpansionProfileToPush, profile === controller else {
                return nil
            }
            self.sideListExpansionProfileToPush = nil
        case .pop, .interactivePop:
            guard let profile = self.sideListExpandedProfile, profile === controller else {
                return nil
            }
        }
        guard let barView = self.componentView?.headerHost?.headerView, let titleView = chatListSideListTitleView(in: barView), titleView.glassPillFrame != nil else {
            return nil
        }
        if case .push = operation {
            self.sideListExpandedProfile = controller
        }
        let avatar = self.headerModel?.sideListAvatarButtonNodes
        return ChatListSideListExpansionSource(titleView: titleView, barView: barView, avatarButtonNode: avatar?.button, avatarView: avatar?.avatar, isDark: self.presentationData.theme.overallDarkAppearance)
    }

    /// iPhone Duo: the side column's overflow menu, the header buttons that did not fit (CLC:3895-3910).
    func openSideColumnOverflowMenu(sourceView: UIView, items: [NavigationBarComponent.OverflowItem]) {
        let presentationData = self.presentationData
        let menuItems: [ContextMenuItem] = items.map { item in
            return .action(ContextMenuActionItem(text: item.title, icon: { theme in
                guard let iconName = item.iconName else {
                    return nil
                }
                return generateScaledImage(image: generateTintedImage(image: UIImage(bundleImageName: iconName), color: theme.contextMenu.primaryColor), size: CGSize(width: 24.0, height: 24.0), opaque: false)
            }, action: { _, f in
                f(.default)
                item.action(sourceView)
            }))
        }
        let contextController = makeContextController(presentationData: presentationData, source: .reference(ChatListV2HeaderContextReferenceContentSource(controller: self, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(menuItems))), gesture: nil)
        self.presentInGlobalOverlay(contextController)
    }

    /// `ChatListControllerImpl.keyShortcuts` (CLC:4784-4866).
    public var keyShortcuts: [KeyShortcut] {
        return self.v2KeyShortcuts()
    }

    override public func setToolbar(_ toolbar: Toolbar?, transition: ContainedViewLayoutTransition) {
        // As the old screen: the root's selection toolbar replaces the tab bar; a pushed list draws its own.
        if case .chatList(.root) = self.location {
            super.setToolbar(toolbar, transition: transition)
        } else {
            self.componentView?.toolbarData = toolbar
            self.headerContentUpdated(transition: transition)
        }
    }

    /// The status bar's tap and a VoiceOver change (`ChatListControllerNode.scrollToTop`, CLCN:2656-2664): the search's
    /// results while it is open, otherwise the list on screen.
    private func scrollContentToTop() {
        if let v2SearchDisplayController = self.v2SearchDisplayController {
            v2SearchDisplayController.contentNode.scrollToTop()
        } else {
            self.componentView?.scrollToTop()
        }
    }

    func clearRowHighlight() {
        self.componentView?.clearRowHighlight()
    }

    var componentView: ChatListV2ScreenComponent.View? {
        guard self.isNodeLoaded else {
            return nil
        }
        return self.node.hostView.componentView as? ChatListV2ScreenComponent.View
    }

    /// As `ChatListControllerImpl.composePressed`.
    func composePressed() {
        guard self.context.supportContext == nil else {
            return
        }
        guard !self.context.isFrozen else {
            let controller = self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context)
            self.push(controller)
            return
        }
        guard let navigationController = self.navigationController as? NavigationController else {
            return
        }
        var hasComposeController = false
        navigationController.viewControllers.forEach { controller in
            if controller is ComposeController {
                hasComposeController = true
            }
        }
        if !hasComposeController {
            let controller = self.context.sharedContext.makeComposeController(context: self.context)
            navigationController.pushViewController(controller)
        }
    }

    public var effectiveLocation: ChatListControllerLocation {
        return self.inlineChatListLocation ?? self.location
    }

    public var inlineChatListLocation: ChatListControllerLocation? {
        return self.inlineData?.interactionHost.location
    }

    public var lockViewFrame: CGRect? {
        if let headerView = self.componentView?.headerHost?.headerView, let componentView = headerView.headerContent.view as? ChatListHeaderComponent.View, let storyPeerListView = componentView.storyPeerListView(), let lockViewFrame = storyPeerListView.lockViewFrame() {
            return storyPeerListView.convert(lockViewFrame, to: self.view)
        } else {
            return nil
        }
    }

    public func activateCompose() {
        self.composePressed()
    }


    // No caller anywhere (the reference, section 18.1).
    public func playSignUpCompletedAnimation() {
    }

    public func resetForumStackIfOpen() {
        if self.inlineData != nil {
            self.setInlineChatList(location: nil, animated: false)
        }
    }

    public func activateEdit() {
        self.editPressed()
    }


    public var hasPendingStories: Signal<Bool, NoError> {
        return self.hasPendingStoriesPromise.get()
    }


    public var listContentsReady: Signal<Bool, NoError> {
        return self.shared.listContentsReady.get()
    }
}

/// A header button's menu anchor (CLC: `HeaderContextReferenceContentSource`).
final class ChatListV2HeaderContextReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView

    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
