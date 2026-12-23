import Foundation
import UIKit
import Postbox
import SwiftSignalKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramBaseController
import OverlayStatusController
import AccountContext
import AlertUI
import PresentationDataUtils
import UndoUI
import TelegramNotices
import SearchUI
import DeleteChatPeerActionSheetItem
import LanguageSuggestionUI
import ContextUI
import AppBundle
import LocalizedPeerData
import TelegramIntents
import TooltipUI
import TelegramCallsUI
import StickerResources
import PasswordSetupUI
import FetchManagerImpl
import ComponentFlow
import LottieAnimationComponent
import ProgressIndicatorComponent
import PremiumUI
import ConfettiEffect
import AnimationCache
import MultiAnimationRenderer
import EmojiStatusSelectionComponent
import EntityKeyboard
import TelegramStringFormatting
import ForumCreateTopicScreen
import AnimationUI
import ChatTitleView
import PeerInfoUI
import ComponentDisplayAdapters
import ChatListHeaderComponent
import NavigationBarComponent
import ChatListTitleView
import InviteLinksUI
import ChatFolderLinkPreviewScreen
import StoryContainerScreen
import PeerInfoStoryGridScreen
import ArchiveInfoScreen
import BirthdayPickerScreen
import OldChannelsController
import TextFormat
import AvatarUploadToastScreen
import AvatarNode
import AdsInfoScreen
import AdsReportScreen
import SearchBarNode
import ChatListFilterTabContainerNode
import HeaderPanelContainerComponent
import HorizontalTabsComponent
import GlobalControlPanelsContext
import AlertComponent
import AlertHeaderComponent
import AvatarComponent

private final class ContextControllerContentSourceImpl: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceNode: ASDisplayNode?
    
    let navigationController: NavigationController?
    
    let passthroughTouches: Bool = true
    
    init(controller: ViewController, sourceNode: ASDisplayNode?, navigationController: NavigationController?) {
        self.controller = controller
        self.sourceNode = sourceNode
        self.navigationController = navigationController
    }
    
    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceNode = self.sourceNode
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceNode] in
            if let sourceNode = sourceNode {
                return (sourceNode.view, sourceNode.bounds)
            } else {
                return nil
            }
        })
    }
    
    func animatedIn() {
    }
}

public class ChatListControllerImpl: TelegramBaseController, ChatListController, ChatListMenuHost, UnclaimedKeyPressResponder {
    /// iPhone Duo: this screen lays out its own side column, back button included.
    override public var placesNavigationButtonInSideColumn: Bool {
        return false
    }
    
    private var validLayout: ContainerViewLayout?
    
    public let context: AccountContext
    private let controlsHistoryPreload: Bool
    private let hideNetworkActivityStatus: Bool
    
    private let animationCache: AnimationCache
    private let animationRenderer: MultiAnimationRenderer
    
    public let location: ChatListControllerLocation
    public let previewing: Bool
    
    let openMessageFromSearchDisposable: MetaDisposable = MetaDisposable()
    
    /// The chat list draws its own header (no Display bar); it takes part in navigation transitions itself. During a search too:
    /// `displayNavigationBar` doubles as the search flag here, so it is not consulted.
    override public var navigationBarTransitionSource: NavigationBarTransitionSource? {
        guard self.isNodeLoaded else {
            return nil
        }
        return self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View
    }

    private var chatListDisplayNode: ChatListControllerNode {
        return super.displayNode as! ChatListControllerNode
    }
    
    fileprivate private(set) var primaryContext: ChatListLocationContext?
    private let primaryInfoReady = Promise<Bool>()
    private let mainReady = Promise<Bool>()
    private let storiesReady = Promise<Bool>()
    
    private var pendingSecondaryContext: ChatListLocationContext?
    fileprivate private(set) var secondaryContext: ChatListLocationContext?
    
    fileprivate var effectiveContext: ChatListLocationContext? {
        return self.secondaryContext ?? self.primaryContext
    }
    
    public var effectiveLocation: ChatListControllerLocation {
        return self.secondaryContext?.location ?? self.location
    }

    public var inlineChatListLocation: ChatListControllerLocation? {
        return self.chatListDisplayNode.inlineStackContainerNode?.location
    }

    private var badgeDisposable: Disposable?
    private var badgeIconDisposable: Disposable?
    
    private var didAppear = false
    private var dismissSearchOnDisappear = false
    public var onDidAppear: (() -> Void)?
    public var interceptPeerSelection: ((EnginePeer.Id, Int64?, EngineMessage.Id?) -> Bool)?
    /// The user confirmed removing a sub-chat from this list (its parent, its thread); the removal itself waits for
    /// its Undo toast.
    public var subChatRemovalConfirmed: ((EnginePeer.Id, Int64) -> Void)?
    /// The user undid a confirmed removal of a sub-chat (its parent, its thread).
    public var subChatRemovalUndone: ((EnginePeer.Id, Int64) -> Void)?
    /// Hosted by the chat side list: compact inline rows, an "All Messages" row, a rounded highlight.
    public let isSideList: Bool
    /// A forum's side list: its most used topic icons (layer 234's `top_icons`), shown as tags under the header's
    /// search; empty while unknown or when the forum has none.
    private(set) var sideListTopicIconFileIds: [Int64] = []
    /// The selected tag, while the search is open: the search shows the topics with that icon.
    private(set) var sideListSelectedTopicIconFileId: Int64?
    private var sideListTopicIconsDisposable: Disposable?

    /// True once the list's rows are laid out: the chat side list slides in only then. Loads the controller's node.
    public var listContentsReady: Signal<Bool, NoError> {
        return self.chatListDisplayNode.mainContainerNode.currentItemNode.contentsReady
    }
    /// Set by the chat side list: its header's More button opens the menu of the chat it lists (`sourceView` is where
    /// the menu grows from).
    public var sideListMoreAction: ((UIView, ContextGesture?) -> Void)?
    
    /// The profile the side list's header is about to push, and the one it expanded into.
    fileprivate weak var sideListExpansionProfileToPush: ViewController?
    private weak var sideListExpandedProfile: ViewController?
    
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
        guard let barView = self.chatListDisplayNode.navigationBarView.view, let titleView = chatListSideListTitleView(in: barView), titleView.glassPillFrame != nil else {
            return nil
        }
        if case .push = operation {
            self.sideListExpandedProfile = controller
        }
        let avatar = self.primaryContext?.sideListAvatarButtonNodes
        return ChatListSideListExpansionSource(titleView: titleView, barView: barView as? ChatListNavigationBar.View, avatarButtonNode: avatar?.button, avatarView: avatar?.avatar, isDark: self.presentationData.theme.overallDarkAppearance)
    }
    
    /// Offers a tap to `interceptPeerSelection`, resolved to the parent's thread (`chatSideListResolvedSelection`).
    private func interceptsSelection(peer: EnginePeer, threadId: Int64?, messageId: EngineMessage.Id?, isListRow: Bool) -> Bool {
        guard let interceptPeerSelection = self.interceptPeerSelection else {
            return false
        }
        let resolved = chatSideListResolvedSelection(location: self.location, peerId: peer.id, threadId: threadId, isListRow: isListRow)
        return interceptPeerSelection(resolved.peerId, resolved.threadId, messageId)
    }
        
    private var passcodeLockTooltipDisposable = MetaDisposable()
    private var didShowPasscodeLockTooltipController = false
    
    private var suggestLocalizationDisposable = MetaDisposable()
    private var didSuggestLocalization = false
    
    private let suggestAutoarchiveDisposable = MetaDisposable()
    private let dismissAutoarchiveDisposable = MetaDisposable()
    private var didSuggestAutoarchive = false
    private var didSuggestLoginEmailSetup = false
    private var didSuggestLoginPasskeySetup = false
    
    private(set) var presentationData: PresentationData
    private let presentationDataValue = Promise<PresentationData>()
    private var presentationDataDisposable: Disposable?
    
    private let stateDisposable = MetaDisposable()
    private let filterDisposable = MetaDisposable()
    private let featuredFiltersDisposable = MetaDisposable()
    private var processedFeaturedFilters = false
    
    private let isReorderingTabsValue = ValuePromise<Bool>(false)
    
    private(set) var tabContainerData: ([ChatListFilterTabEntry], Bool, Int32?)?
    private var lastCurrentItemFilter: ChatListFilterTabEntryId?
    // list_view (reads.md N29): only the current tab of the main list reports, while on screen in the foreground.
    private var isOnScreenForListViews = false
    private var isInForeground = true
    private var inForegroundDisposable: Disposable?
    private weak var listViewsNode: ChatListNode?
    public var supportShowsListOnly: Bool = false {
        didSet {
            if self.supportShowsListOnly != oldValue, self.isNodeLoaded {
                self.chatListDisplayNode.effectiveContainerNode.supportKeepRowsOnNextInsetChange()
                self.chatListDisplayNode.supportUpdateSearchContent()
            }
        }
    }
    public var supportNarrowListPeerId: EnginePeer.Id? {
        didSet {
            guard self.supportNarrowListPeerId != oldValue, self.isNodeLoaded else {
                return
            }
            if let peerId = self.supportNarrowListPeerId, let location = self.chatListDisplayNode.inlineStackContainerNode?.location, location != .forum(peerId: peerId) {
                DispatchQueue.main.async { [weak self] in
                    self?.setInlineChatList(location: nil, animated: false)
                }
            }
            if oldValue != nil, self.supportNarrowListPeerId != nil {
                self.chatListDisplayNode.supportNarrowListPeerUpdated()
            } else {
                self.chatListDisplayNode.effectiveContainerNode.updateSelectedChatLocation(data: self.supportNarrowListPeerId != nil ? nil : self.supportFollowedChatLocation, progress: 1.0, transition: .immediate)
            }
        }
    }
    private(set) var supportNarrowListIsRevealed: Bool = false
    private(set) var supportFollowedChatLocation: ChatLocation?
    private var supportPreviewIsMoving: Bool = false

    var hasTabs: Bool {
        if self.supportShowsListOnly {
            return false
        }
        if let tabContainerData = self.tabContainerData {
            let isEmpty = tabContainerData.0.count <= 1 || tabContainerData.1
            return !isEmpty
        } else {
            return false
        }
    }

    private var foldersCount: Int32 {
        guard let tabContainerData = self.tabContainerData else {
            return 0
        }
        return Int32(tabContainerData.0.count(where: { entry in
            if case .filter = entry {
                return true
            } else {
                return false
            }
        }))
    }
    
    private var hasDownloads: Bool = false
    private var activeDownloadsDisposable: Disposable?
    private var clearUnseenDownloadsTimer: SwiftSignalKit.Timer?
    
    private(set) var isPremium: Bool = false
    private(set) var storyPostingAvailability: StoriesConfiguration.PostingAvailability = .disabled
    private var storiesPostingAvailabilityDisposable: Disposable?
    private let storyPostingAvailabilityValue = ValuePromise<StoriesConfiguration.PostingAvailability>(.disabled)
    
    private var didSetupTabs = false
    
    private weak var emojiStatusSelectionController: ViewController?
    
    private var forumChannelTracker: ForumChannelTopics?
    
    private let selectAddMemberDisposable = MetaDisposable()
    private let addMemberDisposable = MetaDisposable()
    private let joinForumDisposable = MetaDisposable()
    private let actionDisposables = DisposableSet()
    
    private var plainTitle: String = ""
    
    private var powerSavingMonitoringDisposable: Disposable?
    
    private var rawStoryArchiveSubscriptions: EngineStorySubscriptions?
    private var storyArchiveSubscriptionsDisposable: Disposable?
    
    private var rawStorySubscriptions: EngineStorySubscriptions?
    private var shouldFixStorySubscriptionOrder: Bool = false
    private var fixedStorySubscriptionOrder: [EnginePeer.Id] = []
    private(set) var orderedStorySubscriptions: EngineStorySubscriptions?
    private var displayedStoriesTooltip: Bool = false
    
    public var hasStorySubscriptions: Bool {
        if let rawStorySubscriptions = self.rawStorySubscriptions, !rawStorySubscriptions.items.isEmpty {
            return true
        } else {
            return false
        }
    }
    
    private let hasPendingStoriesPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public var hasPendingStories: Signal<Bool, NoError> {
        return self.hasPendingStoriesPromise.get()
    }
    
    private var storyProgressDisposable: Disposable?
    private var storySubscriptionsDisposable: Disposable?
    private var preloadStorySubscriptionsDisposable: Disposable?
    private var preloadStoryResourceDisposables: [MediaId: Disposable] = [:]
    
    private var sharedOpenStoryProgressDisposable = MetaDisposable()
    
    var currentTooltipUpdateTimer: Foundation.Timer?
    
    let globalControlPanelsContext: GlobalControlPanelsContext
    private(set) var globalControlPanelsContextState: GlobalControlPanelsContext.State?
    private var globalControlPanelsContextStateDisposable: Disposable?
    
    public override func narrowMasterRevealUpdated(_ isRevealed: Bool) {
        guard self.supportNarrowListIsRevealed != isRevealed else {
            return
        }
        self.supportNarrowListIsRevealed = isRevealed
        if self.isNodeLoaded, self.supportNarrowListPeerId != nil {
            self.chatListDisplayNode.supportNarrowListPeerUpdated()
        }
    }
    
    public override func updateNavigationCustomData(_ data: Any?, progress: CGFloat, transition: ContainedViewLayoutTransition) {
        if self.isNodeLoaded {
            let location = data as? ChatLocation
            self.chatListDisplayNode.effectiveContainerNode.updateSelectedChatLocation(data: self.supportNarrowListPeerId != nil ? nil : location, progress: progress, transition: transition)
            let previousLocation = self.supportFollowedChatLocation
            self.supportFollowedChatLocation = location
            self.chatListDisplayNode.supportUpdateSearchContent()
            if self.supportShowsListOnly, case let .peer(peerId)? = location, location != previousLocation {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToChatIfOutsideSafeZone(peerId: peerId)
                self.chatListDisplayNode.supportScrollSearchToChat(peerId: peerId)
            }
        }
    }
    
    public init(context: AccountContext, location: ChatListControllerLocation, controlsHistoryPreload: Bool, hideNetworkActivityStatus: Bool = false, previewing: Bool = false, enableDebugActions: Bool, isSideList: Bool = false) {
        self.context = context
        self.isSideList = isSideList
        self.controlsHistoryPreload = controlsHistoryPreload
        self.hideNetworkActivityStatus = hideNetworkActivityStatus
        
        self.location = location
        self.previewing = previewing
        
        self.presentationData = (context.sharedContext.currentPresentationData.with { $0 })
        self.presentationDataValue.set(.single(self.presentationData))
        
        self.animationCache = context.animationCache
        self.animationRenderer = context.animationRenderer
        
        var groupCallPanelSource: EnginePeer.Id?
        var chatListNotices = false
        switch self.location {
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
                
        super.init(context: context, navigationBarPresentationData: nil)
        
        self.accessoryPanelContainer = ASDisplayNode()
        self.updateSideListTopicIcons()
        
        self.tabBarItemContextActionType = .always
        self.automaticallyControlPresentationContextLayout = false
        
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        
        let title: String
        switch self.location {
        case let .chatList(groupId):
            if groupId == .root {
                title = self.presentationData.strings.DialogList_Title
            } else {
                title = self.presentationData.strings.ChatList_ArchivedChatsTitle
            }
            self.plainTitle = title
        case let .forum(peerId):
            title = ""
            self.forumChannelTracker = ForumChannelTopics(account: self.context.account, peerId: peerId)
        case .savedMessagesChats:
            title = ""
        }
        
        let primaryContext = ChatListLocationContext(
            context: context,
            location: self.location,
            parentController: self,
            hideNetworkActivityStatus: self.hideNetworkActivityStatus,
            containerNode: self.chatListDisplayNode.mainContainerNode,
            isReorderingTabs: self.isReorderingTabsValue.get(),
            storyPostingAvailable: self.storyPostingAvailabilityValue.get() |> map { availability -> Bool in
                switch availability {
                case .enabled, .premium:
                    return true
                default:
                    return false
                }
            }
        )
        self.primaryContext = primaryContext
        self.primaryInfoReady.set(primaryContext.ready.get())
        
        if !previewing {
            switch self.location {
            case let .chatList(groupId):
                if groupId == .root {
                    self.tabBarItem.title = self.presentationData.strings.DialogList_Title
                    
                    let icon: UIImage?
                    if useSpecialTabBarIcons() {
                        icon = UIImage(bundleImageName: "Chat List/Tabs/Holiday/IconChats")
                    } else {
                        icon = UIImage(bundleImageName: "Chat List/Tabs/IconChats")
                    }
                    
                    self.tabBarItem.image = icon
                    self.tabBarItem.selectedImage = icon
                    if !self.presentationData.reduceMotion {
                        self.tabBarItem.animationName = "TabChats"
                        self.tabBarItem.animationOffset = CGPoint(x: 0.0, y: UIScreenPixel)
                    }
                    
                    self.primaryContext?.leftButton = NavigationBarComponent.Button(id: "edit",
                        content: .text(title: self.presentationData.strings.Common_Edit, isBold: false),
                        action: { [weak self] _ in
                            self?.editPressed()
                        }
                    )
                    
                    if self.context.supportContext == nil {
                        self.primaryContext?.rightButton = NavigationBarComponent.Button(id: "compose",
                            content: .icon(imageName: "Chat List/ComposeIcon"),
                            tint: .accent,
                            action: { [weak self] _ in
                                self?.composePressed()
                            }
                        )
                    }
                    
                    //let backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.DialogList_Title, style: .plain, target: nil, action: nil)
                    //backBarButtonItem.accessibilityLabel = self.presentationData.strings.Common_Back
                    //self.navigationItem.backBarButtonItem = backBarButtonItem
                } else {
                    switch self.location {
                    case .chatList:
                        self.primaryContext?.rightButton = NavigationBarComponent.Button(id: "edit",
                            content: .text(title: self.presentationData.strings.Common_Edit, isBold: false),
                            action: { [weak self] _ in
                                self?.editPressed()
                            }
                        )
                    case .forum:
                        break
                    case .savedMessagesChats:
                        break
                    }
                    
                    let backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
                    backBarButtonItem.accessibilityLabel = self.presentationData.strings.Common_Back
                    self.navigationItem.backBarButtonItem = backBarButtonItem
                }
            case .forum:
                break
            case .savedMessagesChats:
                break
            }
        }
        
        self.scrollToTop = { [weak self] in
            if let strongSelf = self {
                strongSelf.chatListDisplayNode.willScrollToTop()
                strongSelf.chatListDisplayNode.scrollToTop()
            }
        }
        self.scrollToTopWithTabBar = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            
            if strongSelf.chatListDisplayNode.searchDisplayController != nil {
                strongSelf.deactivateSearch(animated: true)
            } else {
                switch strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.visibleContentOffset() {
                case .none, .unknown:
                    strongSelf.chatListDisplayNode.willScrollToTop()
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToPosition(.top(adjustForTempInset: false))
                case let .known(offset):
                    let isFirstFilter = strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.chatListFilter == strongSelf.chatListDisplayNode.mainContainerNode.availableFilters.first?.filter
                    
                    if offset <= ChatListNavigationBar.searchScrollHeight + 1.0 && strongSelf.chatListDisplayNode.inlineStackContainerNode != nil {
                        strongSelf.setInlineChatList(location: nil)
                    } else if offset <= ChatListNavigationBar.searchScrollHeight + 1.0 && !isFirstFilter {
                        let firstFilter = strongSelf.chatListDisplayNode.effectiveContainerNode.availableFilters.first ?? .all
                        let targetTab: ChatListFilterTabEntryId
                        switch firstFilter {
                            case .all:
                                targetTab = .all
                            case let .filter(filter):
                                targetTab = .filter(filter.id)
                        }
                        strongSelf.selectTab(id: targetTab)
                    } else {
                        if let componentView = strongSelf.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView() {
                            storyPeerListView.scrollToTop()
                        }
                        
                        strongSelf.chatListDisplayNode.willScrollToTop()
                        if let inlineStackContainerNode = strongSelf.chatListDisplayNode.inlineStackContainerNode {
                            inlineStackContainerNode.currentItemNode.scrollToPosition(.top(adjustForTempInset: false))
                        } else {
                            strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToPosition(.top(adjustForTempInset: false))
                        }
                    }
                }
            }
        }
        
        self.badgeDisposable = (combineLatest(renderedTotalUnreadCount(accountManager: context.sharedContext.accountManager, engine: context.engine), self.presentationDataValue.get()) |> deliverOnMainQueue).startStrict(next: { [weak self] count, presentationData in
            if let strongSelf = self {
                if count.0 == 0 {
                    strongSelf.tabBarItem.badgeValue = ""
                    strongSelf.tabBarItem.accessibilityValue = nil
                } else {
                    strongSelf.tabBarItem.badgeValue = compactNumericCountString(Int(count.0), decimalSeparator: presentationData.dateTimeFormat.decimalSeparator)
                    strongSelf.tabBarItem.accessibilityValue = presentationData.strings.VoiceOver_Chat_UnreadMessages(count.0)
                }
            }
        }).strict()
        
        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData in
            if let strongSelf = self {
                let previousTheme = strongSelf.presentationData.theme
                let previousStrings = strongSelf.presentationData.strings
                
                strongSelf.presentationData = presentationData
                strongSelf.presentationDataValue.set(.single(presentationData))
                
                if previousTheme !== presentationData.theme || previousStrings !== presentationData.strings {
                    strongSelf.updateThemeAndStrings()
                }
            }
        }).strict()
        
        if !previewing {
            self.activeDownloadsDisposable = chatListDownloadsState(context: context).startStrict(next: { [weak self] state in
                guard let strongSelf = self else {
                    return
                }
                switch state {
                case .downloading:
                    strongSelf.hasDownloads = true
                    
                    strongSelf.clearUnseenDownloadsTimer?.invalidate()
                    strongSelf.clearUnseenDownloadsTimer = nil
                case .hasUnseen:
                    strongSelf.hasDownloads = true
                    
                    if strongSelf.clearUnseenDownloadsTimer == nil {
                        let timeout: Double
                        #if DEBUG
                        timeout = 10.0
                        #else
                        timeout = 1.0 * 60.0
                        #endif
                        strongSelf.clearUnseenDownloadsTimer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: {
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.clearUnseenDownloadsTimer = nil
                            let _ = chatListMarkAllRecentDownloadsAsSeen(context: strongSelf.context).startStandalone()
                        }, queue: .mainQueue())
                        strongSelf.clearUnseenDownloadsTimer?.start()
                    }
                case let .empty(hasDownloadsValue):
                    strongSelf.hasDownloads = hasDownloadsValue
                    
                    strongSelf.clearUnseenDownloadsTimer?.invalidate()
                    strongSelf.clearUnseenDownloadsTimer = nil
                }
                
                if let navigationBarView = strongSelf.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
                    navigationBarView.searchContentNode?.placeholderNode.setAccessoryComponent(component: chatListDownloadsSearchAccessory(state: state, theme: strongSelf.presentationData.theme, action: {
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.activateSearch(filter: .downloads, query: nil)
                    }))
                }
            })
        }
        
        if enableDebugActions {
            self.tabBarItemDebugTapAction = {
                preconditionFailure("debug tap")
            }
        }
        
        if case .chatList(.root) = self.location {
            self.chatListDisplayNode.mainContainerNode.unreadOnlyBecameEmpty = { [weak self] in
                self?.setIsUnreadOnly(false)
            }
            self.chatListDisplayNode.mainContainerNode.currentItemFilterUpdated = { [weak self] filter, fraction, transition, force in
                guard let strongSelf = self else {
                    return
                }
                
                // "Show Unread" stays on across tabs, but ends on entering a folder that shows only unread chats by
                // itself (the mode would have nothing to add) or that has nothing unread.
                let previousCurrentItemFilter = strongSelf.lastCurrentItemFilter
                strongSelf.lastCurrentItemFilter = filter
                strongSelf.updateListViewsNode()
                let containerNode = strongSelf.chatListDisplayNode.mainContainerNode
                if previousCurrentItemFilter != filter, containerNode.isUnreadOnly, containerNode.tabShowsOnlyUnread(filter) || containerNode.currentItemIsUnreadOnlyEmpty {
                    strongSelf.setIsUnreadOnly(false)
                }
                
                if let navigationBarView = strongSelf.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View, let headerPanelsView = navigationBarView.headerPanels as? HeaderPanelContainerComponent.View, let tabsView = headerPanelsView.tabs as? HorizontalTabsComponent.View {
                    tabsView.updateTabSwitchFraction(fraction: fraction, isDragging: strongSelf.chatListDisplayNode.mainContainerNode.isSwitchingCurrentItemFilterByDragging, transition: ComponentTransition(transition))
                }
            }
            self.reloadFilters()
        }
        
        self.storiesPostingAvailabilityDisposable = (self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration))
        |> map { view -> AppConfiguration in
            let appConfiguration: AppConfiguration = view?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
            return appConfiguration
        }
        |> distinctUntilChanged
        |> map { [isSupportAccount = self.context.supportContext != nil] appConfiguration -> StoriesConfiguration.PostingAvailability in
            if isSupportAccount {
                return .disabled
            }
            let storiesConfiguration = StoriesConfiguration.with(appConfiguration: appConfiguration)
            return storiesConfiguration.posting
        }
        |> deliverOnMainQueue
        ).startStrict(next: { [weak self] postingAvailability in
            if let self {
                self.storyPostingAvailability = postingAvailability
                self.storyPostingAvailabilityValue.set(postingAvailability)
            }
        })
        
        self.updateNavigationMetadata()
        
        if self.context.supportContext != nil {
            self.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: false), transition: .immediate)
        }
        
        self.globalControlPanelsContextStateDisposable = (self.globalControlPanelsContext.state
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self else {
                return
            }
            self.globalControlPanelsContextState = state
            self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
        })
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.openMessageFromSearchDisposable.dispose()
        self.sideListTopicIconsDisposable?.dispose()
        self.badgeDisposable?.dispose()
        self.badgeIconDisposable?.dispose()
        self.passcodeLockTooltipDisposable.dispose()
        self.inForegroundDisposable?.dispose()
        self.suggestLocalizationDisposable.dispose()
        self.suggestAutoarchiveDisposable.dispose()
        self.dismissAutoarchiveDisposable.dispose()
        self.presentationDataDisposable?.dispose()
        self.stateDisposable.dispose()
        self.filterDisposable.dispose()
        self.featuredFiltersDisposable.dispose()
        self.activeDownloadsDisposable?.dispose()
        self.selectAddMemberDisposable.dispose()
        self.addMemberDisposable.dispose()
        self.joinForumDisposable.dispose()
        self.actionDisposables.dispose()
        self.powerSavingMonitoringDisposable?.dispose()
        self.storySubscriptionsDisposable?.dispose()
        self.storyArchiveSubscriptionsDisposable?.dispose()
        self.preloadStorySubscriptionsDisposable?.dispose()
        self.storyProgressDisposable?.dispose()
        self.storiesPostingAvailabilityDisposable?.dispose()
        self.sharedOpenStoryProgressDisposable.dispose()
        for (_, disposable) in self.preloadStoryResourceDisposables {
            disposable.dispose()
        }
        self.globalControlPanelsContextStateDisposable?.dispose()
    }
    
    private func updateNavigationMetadata() {
        guard let currentContext = self.secondaryContext ?? self.primaryContext else {
            return
        }
        
        switch currentContext.location {
        case .chatList:
            self.navigationBar?.userInfo = nil
        case let .forum(peerId):
            self.navigationBar?.userInfo = PeerInfoNavigationSourceTag(peerId: peerId, threadId: nil)
        case .savedMessagesChats:
            self.navigationBar?.userInfo = nil
        }
    }
    
    func findTitleView() -> ChatListTitleView? {
        guard let componentView = self.chatListHeaderView() else {
            return nil
        }
        return componentView.findTitleView()
    }
    
    private var previousEmojiSetupTimestamp: Double?
    func openStatusSetup(sourceView: UIView) {
        let currentTimestamp = CACurrentMediaTime()
        if let previousTimestamp = self.previousEmojiSetupTimestamp, currentTimestamp < previousTimestamp + 1.0 {
            return
        }
        self.previousEmojiSetupTimestamp = currentTimestamp
        
        self.emojiStatusSelectionController?.dismiss()
        var selectedItems = Set<MediaId>()
        var topStatusTitle = self.presentationData.strings.PeerStatusSetup_NoTimerTitle
        var currentSelection: Int64?
        if let emojiStatus = self.chatListHeaderView()?.emojiStatus() {
            selectedItems.insert(MediaId(namespace: Namespaces.Media.CloudFile, id: emojiStatus.fileId))
            currentSelection = emojiStatus.fileId
            
            if let timestamp = emojiStatus.expirationDate {
                topStatusTitle = peerStatusExpirationString(statusTimestamp: timestamp, relativeTo: Int32(Date().timeIntervalSince1970), strings: self.presentationData.strings, dateTimeFormat: self.presentationData.dateTimeFormat)
            }
        }
        let controller = EmojiStatusSelectionController(
            context: self.context,
            mode: .statusSelection,
            sourceView: sourceView,
            emojiContent: EmojiPagerContentComponent.emojiInputData(
                context: self.context,
                animationCache: self.animationCache,
                animationRenderer: self.animationRenderer,
                isStandalone: false,
                subject: .status,
                hasTrending: false,
                topReactionItems: [],
                areUnicodeEmojiEnabled: false,
                areCustomEmojiEnabled: true,
                chatPeerId: self.context.account.peerId,
                selectedItems: selectedItems,
                topStatusTitle: topStatusTitle
            ),
            currentSelection: currentSelection,
            destinationItemView: { [weak sourceView] in
                return sourceView
            }
        )
        controller.pushController = { [weak self] c in
            self?.push(c)
        }
        self.emojiStatusSelectionController = controller
        self.present(controller, in: .window(.root))
    }
    
    func allowAutomaticOrder() {
        if !self.shouldFixStorySubscriptionOrder {
            return
        }
            
        self.shouldFixStorySubscriptionOrder = false
        self.fixedStorySubscriptionOrder = self.rawStorySubscriptions?.items.map(\.peer.id) ?? []
        if self.orderedStorySubscriptions != self.rawStorySubscriptions {
            self.orderedStorySubscriptions = self.rawStorySubscriptions
            
            // important not to cause a loop
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                
                self.chatListDisplayNode.requestNavigationBarLayout(transition: ComponentTransition.immediate.withUserData(ChatListNavigationBar.AnimationHint(
                    disableStoriesAnimations: false,
                    crossfadeStoryPeers: true
                )))
            }
        }
    }
    
    private func updateThemeAndStrings() {
        if case .chatList(.root) = self.location {
            self.tabBarItem.title = self.presentationData.strings.DialogList_Title
            let backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.DialogList_Title, style: .plain, target: nil, action: nil)
            backBarButtonItem.accessibilityLabel = self.presentationData.strings.Common_Back
            self.navigationItem.backBarButtonItem = backBarButtonItem
            
            if !self.presentationData.reduceMotion {
                self.tabBarItem.animationName = "TabChats"
            } else {
                self.tabBarItem.animationName = nil
            }
        } else {
            let backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
            backBarButtonItem.accessibilityLabel = self.presentationData.strings.Common_Back
            self.navigationItem.backBarButtonItem = backBarButtonItem
        }
        
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: self.presentationData), transition: .immediate)
        
        if self.isNodeLoaded {
            self.chatListDisplayNode.updatePresentationData(self.presentationData)
        }
        
        self.requestLayout(transition: .immediate)
    }
    
    func tabContextGesture(id: Int32?, sourceNode: ContextExtractedContentContainingNode?, sourceView: ContextExtractedContentContainingView?, gesture: ContextGesture?, keepInPlace: Bool, isDisabled: Bool) {
        let context = self.context
        let filterPeersAreMuted: Signal<(areMuted: Bool, peerIds: [EnginePeer.Id])?, NoError> = chatListFolderPeersMuteState(context: context, filterId: id)
        
        let _ = combineLatest(
            queue: Queue.mainQueue(),
            self.context.engine.peers.currentChatListFilters(),
            self.context.engine.data.get(
                TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
            ),
            filterPeersAreMuted
        ).startStandalone(next: { [weak self] filters, premiumLimits, filterPeersAreMuted in
            guard let self else {
                return
            }
            var items: [ContextMenuItem] = []
            if let id = id {
                items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_EditFolder, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, f in
                    c?.dismiss(completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        if isDisabled {
                            let context = self.context
                            var replaceImpl: ((ViewController) -> Void)?
                            let controller = PremiumLimitScreen(context: context, subject: .folders, count: self.foldersCount, action: {
                                let controller = PremiumIntroScreen(context: context, source: .folders)
                                replaceImpl?(controller)
                                return true
                            })
                            replaceImpl = { [weak controller] c in
                                controller?.replace(with: c)
                            }
                            self.push(controller)
                        } else {
                            let _ = (self.context.engine.peers.currentChatListFilters()
                            |> deliverOnMainQueue).startStandalone(next: { [weak self] presetList in
                                guard let self else {
                                    return
                                }
                                var found = false
                                for filter in presetList {
                                    if filter.id == id {
                                        self.push(chatListFilterPresetController(context: self.context, currentPreset: filter, updated: { _ in }))
                                        f(.dismissWithoutContent)
                                        found = true
                                        break
                                    }
                                }
                                if !found {
                                    f(.default)
                                }
                            })
                        }
                    })
                })))
                
                if let _ = filters.first(where: { $0.id == id }) {
                    items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_AddChatsToFolder, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, f in
                        c?.dismiss(completion: {
                            guard let self else {
                                return
                            }
                            
                            if isDisabled {
                                let context = self.context
                                var replaceImpl: ((ViewController) -> Void)?
                                let controller = PremiumLimitScreen(context: context, subject: .folders, count: self.foldersCount, action: {
                                    let controller = PremiumIntroScreen(context: context, source: .folders)
                                    replaceImpl?(controller)
                                    return true
                                })
                                replaceImpl = { [weak controller] c in
                                    controller?.replace(with: c)
                                }
                                self.push(controller)
                            } else {
                                let _ = combineLatest(
                                    queue: Queue.mainQueue(),
                                    self.context.engine.data.get(
                                        TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId),
                                        TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false),
                                        TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
                                    ),
                                    self.context.engine.peers.currentChatListFilters()
                                ).startStandalone(next: { [weak self] result, presetList in
                                    guard let self else {
                                        return
                                    }
                                    var found = false
                                    for filter in presetList {
                                        if filter.id == id, case let .filter(_, _, _, data) = filter {
                                            let (accountPeer, limits, premiumLimits) = result
                                            let isPremium = accountPeer?.isPremium ?? false
                                            
                                            let limit = limits.maxFolderChatsCount
                                            let premiumLimit = premiumLimits.maxFolderChatsCount
                                            
                                            if data.includePeers.peers.count >= premiumLimit {
                                                let controller = PremiumLimitScreen(context: self.context, subject: .chatsPerFolder, count: Int32(data.includePeers.peers.count), action: {
                                                    return true
                                                })
                                                self.push(controller)
                                                f(.dismissWithoutContent)
                                                return
                                            } else if data.includePeers.peers.count >= limit && !isPremium {
                                                var replaceImpl: ((ViewController) -> Void)?
                                                let controller = PremiumLimitScreen(context: self.context, subject: .chatsPerFolder, count: Int32(data.includePeers.peers.count), action: {
                                                    let controller = PremiumIntroScreen(context: self.context, source: .chatsPerFolder)
                                                    replaceImpl?(controller)
                                                    return true
                                                })
                                                replaceImpl = { [weak controller] c in
                                                    controller?.replace(with: c)
                                                }
                                                self.push(controller)
                                                f(.dismissWithoutContent)
                                                return
                                            }
                                            
                                            let _ = (self.context.engine.peers.currentChatListFilters()
                                            |> deliverOnMainQueue).startStandalone(next: { [weak self] filters in
                                                guard let self else {
                                                    return
                                                }
                                                self.push(chatListFilterAddChatsController(context: self.context, filter: filter, allFilters: filters, limit: limits.maxFolderChatsCount, premiumLimit: premiumLimits.maxFolderChatsCount, isPremium: isPremium, presentUndo: { [weak self] content in
                                                    guard let self else {
                                                        return
                                                    }
                                                    self.present(UndoOverlayController(presentationData: self.presentationData, content: content, elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                                                }))
                                                f(.dismissWithoutContent)
                                            })
                                            found = true
                                            break
                                        }
                                    }
                                    if !found {
                                        f(.default)
                                    }
                                })
                            }
                        })
                    })))
                    
                    if let filterEntries = self.tabContainerData?.0 {
                        for filterEntry in filterEntries {
                            if case let .filter(filterId, _, unread) = filterEntry, filterId == id {
                                if unread.value > 0 {
                                    items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ReadAll, textColor: .primary, icon: { theme in
                                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadAll"), color: theme.contextMenu.primaryColor)
                                    }, action: { [weak self] c, f in
                                        c?.dismiss(completion: {
                                            guard let self else {
                                                return
                                            }
                                            self.readAllInFilter(id: id)
                                        })
                                    })))
                                }
                                
                                for filter in filters {
                                    if filter.id == filterId, case let .filter(_, title, _, data) = filter {
                                        if let filterPeersAreMuted, filterPeersAreMuted.peerIds.count <= 200 {
                                            items.append(.action(ContextMenuActionItem(text: filterPeersAreMuted.areMuted ? self.presentationData.strings.ChatList_ContextUnmuteAll : self.presentationData.strings.ChatList_ContextMuteAll, textColor: .primary, badge: nil, icon: { theme in
                                                return generateTintedImage(image: UIImage(bundleImageName: filterPeersAreMuted.areMuted ? "Chat/Context Menu/Unmute" : "Chat/Context Menu/Muted"), color: theme.contextMenu.primaryColor)
                                            }, action: { [weak self] c, f in
                                                c?.dismiss(completion: {
                                                })
                                                
                                                guard let self else {
                                                    return
                                                }
                                                
                                                let _ = (self.context.engine.peers.updateMultiplePeerMuteSettings(peerIds: filterPeersAreMuted.peerIds, muted: !filterPeersAreMuted.areMuted)
                                                |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                                                    guard let self else {
                                                        return
                                                    }
                                                    
                                                    let iconColor: UIColor = .white
                                                    let overlayController: UndoOverlayController
                                                    if !filterPeersAreMuted.areMuted {
                                                        let text = NSMutableAttributedString(string: self.presentationData.strings.ChatList_ToastFolderMutedV2)
                                                        let folderNameRange = (text.string as NSString).range(of: "{folder}")
                                                        if folderNameRange.location != NSNotFound {
                                                            text.replaceCharacters(in: folderNameRange, with: "")
                                                            text.insert(title.attributedString(attributes: [
                                                                ChatTextInputAttributes.bold: true
                                                            ]), at: folderNameRange.location)
                                                        }
                                                        
                                                        overlayController = UndoOverlayController(presentationData: self.presentationData, content: .universalWithEntities(context: self.context, animation: "anim_profilemute", scale: 0.075, colors: [
                                                            "Middle.Group 1.Fill 1": iconColor,
                                                            "Top.Group 1.Fill 1": iconColor,
                                                            "Bottom.Group 1.Fill 1": iconColor,
                                                            "EXAMPLE.Group 1.Fill 1": iconColor,
                                                            "Line.Group 1.Stroke 1": iconColor
                                                        ], title: nil, text: text, animateEntities: title.enableAnimations, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false })
                                                    } else {
                                                        let text = NSMutableAttributedString(string: self.presentationData.strings.ChatList_ToastFolderUnmutedV2)
                                                        let folderNameRange = (text.string as NSString).range(of: "{folder}")
                                                        if folderNameRange.location != NSNotFound {
                                                            text.replaceCharacters(in: folderNameRange, with: "")
                                                            text.insert(title.attributedString(attributes: [
                                                                ChatTextInputAttributes.bold: true
                                                            ]), at: folderNameRange.location)
                                                        }
                                                        
                                                        overlayController = UndoOverlayController(presentationData: self.presentationData, content: .universalWithEntities(context: self.context, animation: "anim_profileunmute", scale: 0.075, colors: [
                                                            "Middle.Group 1.Fill 1": iconColor,
                                                            "Top.Group 1.Fill 1": iconColor,
                                                            "Bottom.Group 1.Fill 1": iconColor,
                                                            "EXAMPLE.Group 1.Fill 1": iconColor,
                                                            "Line.Group 1.Stroke 1": iconColor
                                                        ], title: nil, text: text, animateEntities: title.enableAnimations, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false })
                                                    }
                                                    self.present(overlayController, in: .current)
                                                })
                                            })))
                                        }
                                        
                                        if !isDisabled && unread.value > 0 && !data.excludeRead && !self.chatListDisplayNode.mainContainerNode.isUnreadOnly {
                                            items.append(self.showUnreadContextMenuItem(id: filterEntry.id))
                                        }
                                        
                                        if !data.includePeers.peers.isEmpty && data.categories.isEmpty && !data.excludeRead && !data.excludeMuted && !data.excludeArchived && data.excludePeers.isEmpty {
                                            items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ContextMenuShare, textColor: .primary, badge: nil, icon: { theme in
                                                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Link"), color: theme.contextMenu.primaryColor)
                                            }, action: { [weak self] c, f in
                                                c?.dismiss(completion: {
                                                    guard let self else {
                                                        return
                                                    }
                                                    self.shareFolder(filterId: filterId, data: data, title: title)
                                                })
                                            })))
                                        }
                                        
                                        break
                                    }
                                }
                                
                                break
                            }
                        }
                    }
                    
                    items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_RemoveFolder, textColor: .destructive, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
                    }, action: { [weak self] c, f in
                        c?.dismiss(completion: {
                            guard let self else {
                                return
                            }
                            self.askForFilterRemoval(id: id)
                        })
                    })))
                }
            } else {
                items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_EditFolders, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/EditFolder"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, f in
                    c?.dismiss(completion: {
                        guard let self else {
                            return
                        }
                        self.openFilterSettings()
                    })
                })))
                
                if !self.chatListDisplayNode.mainContainerNode.isUnreadOnly {
                    items.append(self.showUnreadContextMenuItem(id: .all))
                }
            }
            
            if filters.count > 1 {
                if id != nil {
                    items.append(.separator)
                }
                items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ReorderTabs, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReorderItems"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, f in
                    c?.dismiss(completion: {
                        guard let self else {
                            return
                        }
                        
                        self.chatListDisplayNode.isReorderingFilters = true
                        self.isReorderingTabsValue.set(true)
                        
                        (self.parent as? TabBarController)?.updateIsTabBarEnabled(false, transition: .animated(duration: 0.2, curve: .easeInOut))
                        if let layout = self.validLayout {
                            self.updateLayout(layout: layout, transition: .animated(duration: 0.2, curve: .easeInOut))
                        }
                    })
                })))
            }
            if id == nil {
                items.append(.separator)
                
                items.append(.custom(ChatListFoldersTipContextItem(text: self.presentationData.strings.ChatList_FoldersTip), false))
            }
            
            if let sourceNode {
                let controller = makeContextController(presentationData: self.presentationData, source: .extracted(ChatListHeaderBarContextExtractedContentSource(controller: self, sourceNode: sourceNode, sourceView: sourceView, keepInPlace: keepInPlace)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
                self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
            } else if let sourceView {
                let controller = makeContextController(presentationData: self.presentationData, source: .reference(ChatListHeaderBarContextReferenceContentSource(controller: self, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
                self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
            }
        })
    }
    
    private func showUnreadContextMenuItem(id: ChatListFilterTabEntryId) -> ContextMenuItem {
        return .action(ContextMenuActionItem(text: self.presentationData.strings.ChatList_ContextShowUnread, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ShowUnread"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] c, _ in
            c?.dismiss(completion: {
                self?.setIsUnreadOnly(true, switchingTo: id)
            })
        }))
    }
    
    override public func loadDisplayNode() {
        self.displayNode = ChatListControllerNode(context: self.context, location: self.location, previewing: self.previewing, controlsHistoryPreload: self.controlsHistoryPreload, presentationData: self.presentationData, animationCache: self.animationCache, animationRenderer: self.animationRenderer, controller: self)
        
        self.chatListDisplayNode.navigationBar = self.navigationBar
        
        self.chatListDisplayNode.requestDeactivateSearch = { [weak self] in
            self?.deactivateSearch(animated: true)
        }
        
        self.chatListDisplayNode.mainContainerNode.activateSearch = { [weak self] in
            self?.activateSearch()
        }
        
        self.chatListDisplayNode.mainContainerNode.presentAlert = { [weak self] text in
            if let strongSelf = self {
                self?.present(textAlertController(context: strongSelf.context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: strongSelf.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            }
        }
        
        self.chatListDisplayNode.mainContainerNode.present = { [weak self] c in
            if let strongSelf = self {
                if c is UndoOverlayController {
                    strongSelf.dismissAllUndoControllers()
                    strongSelf.present(c, in: .current)
                } else {
                    strongSelf.present(c, in: .window(.root))
                }
            }
        }
        
        self.chatListDisplayNode.mainContainerNode.push = { [weak self] c in
            if let strongSelf = self {
                strongSelf.push(c)
            }
        }
        
        self.chatListDisplayNode.mainContainerNode.toggleArchivedFolderHiddenByDefault = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.toggleArchivedFolderHiddenByDefault()
        }
        
        self.chatListDisplayNode.mainContainerNode.hidePsa = { [weak self] peerId in
            guard let strongSelf = self else {
                return
            }
            strongSelf.hidePsa(peerId)
        }
        
        self.chatListDisplayNode.mainContainerNode.deletePeerChat = { [weak self] peerId, joined in
            guard let strongSelf = self else {
                return
            }
            strongSelf.deletePeerChat(peerId: peerId, joined: joined)
        }
        self.chatListDisplayNode.mainContainerNode.deletePeerThread = { [weak self] peerId, threadId in
            guard let strongSelf = self else {
                return
            }
            strongSelf.deletePeerThread(peerId: peerId, threadId: threadId)
        }
        self.chatListDisplayNode.mainContainerNode.setPeerThreadStopped = { [weak self] peerId, threadId, isStopped in
            guard let strongSelf = self else {
                return
            }
            strongSelf.setPeerThreadStopped(peerId: peerId, threadId: threadId, isStopped: isStopped)
        }
        self.chatListDisplayNode.mainContainerNode.setPeerThreadPinned = { [weak self] peerId, threadId, isPinned in
            guard let strongSelf = self else {
                return
            }
            strongSelf.setPeerThreadPinned(peerId: peerId, threadId: threadId, isPinned: isPinned)
        }
        self.chatListDisplayNode.mainContainerNode.setPeerThreadHidden = { [weak self] peerId, threadId, isHidden in
            guard let strongSelf = self else {
                return
            }
            strongSelf.setPeerThreadHidden(peerId: peerId, threadId: threadId, isHidden: isHidden)
        }
        
        self.chatListDisplayNode.mainContainerNode.sideListAllThreadsSelected = { [weak self] in
            guard let self, let interceptPeerSelection = self.interceptPeerSelection, case let .savedMessagesChats(parentPeerId) = self.location else {
                return
            }
            let _ = interceptPeerSelection(parentPeerId, nil, nil)
        }
        self.chatListDisplayNode.mainContainerNode.peerSelected = { [weak self] peer, threadId, animated, activateInput, promoInfo in
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                if self.interceptsSelection(peer: peer, threadId: threadId, messageId: nil, isListRow: true) {
                    self.chatListDisplayNode.mainContainerNode.currentItemNode.clearHighlightAnimated(true)
                    return
                }
                
                let subject: ChatControllerSubject? = nil
                
                var forumSourcePeer: Signal<EnginePeer?, NoError> = .single(nil)
                if case let .savedMessagesChats(peerId) = self.location, peerId != self.context.account.peerId {
                    forumSourcePeer = self.context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                    )
                }
                
                let _ = (combineLatest(queue: .mainQueue(),
                    self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peer.id)),
                    forumSourcePeer
                )
                |> deliverOnMainQueue).start(next: { [weak self] cachedPeerData, forumSourcePeer in
                    guard let self else {
                        return
                    }
                    guard let navigationController = self.navigationController as? NavigationController else {
                        return
                    }
                    
                    var peer = peer
                    var threadId = threadId
                    if let forumSourcePeer {
                        threadId = peer.id.toInt64()
                        peer = forumSourcePeer
                    }
                    
                    if case .community = peer {
                        self.openCommunityView(communityId: peer.id)
                        self.chatListDisplayNode.mainContainerNode.currentItemNode.clearHighlightAnimated(true)
                        return
                    }
                    
                    var scrollToEndIfExists = false
                    if let layout = self.validLayout, case .regular = layout.metrics.widthClass {
                        scrollToEndIfExists = true
                    }
                    
                    var openAsInlineForum = true
                    
                    if case let .channel(channel) = peer, channel.flags.contains(.isMonoforum) {
                        openAsInlineForum = false
                    } else if case let .channel(channel) = peer, channel.flags.contains(.displayForumAsTabs) {
                        openAsInlineForum = false
                    } else {
                        if let cachedData = cachedPeerData as? CachedChannelData, case let .known(viewForumAsMessages) = cachedData.viewForumAsMessages, viewForumAsMessages {
                            openAsInlineForum = false
                        }
                    }
                    
                    if openAsInlineForum, case let .channel(channel) = peer, channel.isForum, threadId == nil {
                        self.chatListDisplayNode.clearHighlightAnimated(true)
                        if self.supportNarrowListPeerId != nil {
                            navigationController.popToRoot(animated: true)
                            if self.chatListDisplayNode.inlineStackContainerNode?.location != .forum(peerId: channel.id) {
                                self.setInlineChatList(location: .forum(peerId: channel.id))
                            }
                            return
                        }
                        if self.chatListDisplayNode.inlineStackContainerNode?.location == .forum(peerId: channel.id) {
                            self.setInlineChatList(location: nil)
                        } else {
                            self.setInlineChatList(location: .forum(peerId: channel.id))
                        }
                        return
                    }
                    
                    if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId {
                        self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                            navigationController: navigationController,
                            context: self.context,
                            chatLocation: .replyThread(ChatReplyThreadMessage(
                                peerId: peer.id,
                                threadId: threadId,
                                channelMessageId: nil,
                                isChannelPost: false,
                                isForumPost: true,
                                isMonoforumPost: channel.isMonoForum,
                                maxMessage: nil,
                                maxReadIncomingMessageId: nil,
                                maxReadOutgoingMessageId: nil,
                                unreadCount: 0,
                                initialFilledHoles: IndexSet(),
                                initialAnchor: .automatic,
                                isNotAvailable: false
                            )),
                            subject: subject,
                            keepStack: .always
                        ))
                        
                        self.chatListDisplayNode.clearHighlightAnimated(true)
                    } else {
                        var navigationAnimationOptions: NavigationAnimationOptions = []
                        var groupId: EngineChatList.Group = .root
                        if case let .chatList(groupIdValue) = self.location {
                            groupId = groupIdValue
                            if case .root = groupIdValue {
                                navigationAnimationOptions = .removeOnMasterDetails
                            }
                        }
                        
                        let chatLocation: NavigateToChatControllerParams.Location
                        chatLocation = .peer(peer)
                        
                        self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                            navigationController: navigationController,
                            context: self.context,
                            chatLocation: chatLocation,
                            subject: subject,
                            activateInput: (activateInput && !peer.isDeleted) ? .text : nil,
                            scrollToEndIfExists: scrollToEndIfExists,
                            animated: !scrollToEndIfExists,
                            options: navigationAnimationOptions,
                            parentGroupId: groupId._asGroup(),
                            chatListFilter: self.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id, completion: { [weak self] controller in
                                guard let self else {
                                    return
                                }
                                self.chatListDisplayNode.mainContainerNode.currentItemNode.clearHighlightAnimated(true)
                                
                                if let promoInfo = promoInfo {
                                    switch promoInfo {
                                    case .proxy:
                                        let _ = (ApplicationSpecificNotice.getProxyAdsAcknowledgment(accountManager: self.context.sharedContext.accountManager)
                                                 |> deliverOnMainQueue).startStandalone(next: { [weak self] value in
                                            guard let self else {
                                                return
                                            }
                                            if !value {
                                                controller.displayPromoAnnouncement(text: self.presentationData.strings.DialogList_AdNoticeAlert)
                                                let _ = ApplicationSpecificNotice.setProxyAdsAcknowledgment(accountManager: self.context.sharedContext.accountManager).startStandalone()
                                            }
                                        })
                                    case let .psa(type, _):
                                        let _ = (ApplicationSpecificNotice.getPsaAcknowledgment(accountManager: self.context.sharedContext.accountManager, peerId: peer.id)
                                                 |> deliverOnMainQueue).startStandalone(next: { [weak self] value in
                                            guard let self else {
                                                return
                                            }
                                            if !value {
                                                var text = self.presentationData.strings.ChatList_GenericPsaAlert
                                                let key = "ChatList.PsaAlert.\(type)"
                                                if let string = self.presentationData.strings.primaryComponent.dict[key] {
                                                    text = string
                                                } else if let string = self.presentationData.strings.secondaryComponent?.dict[key] {
                                                    text = string
                                                }
                                                
                                                controller.displayPromoAnnouncement(text: text)
                                                let _ = ApplicationSpecificNotice.setPsaAcknowledgment(accountManager: self.context.sharedContext.accountManager, peerId: peer.id).startStandalone()
                                            }
                                        })
                                    }
                                }
                            }))
                    }
                })
            }
        }

        self.chatListDisplayNode.mainContainerNode.openCommunity = { [weak self] communityId in
            guard let self else {
                return
            }
            self.push(self.context.sharedContext.makeCommunityViewScreen(context: self.context, communityId: communityId, mode: .sheet))
        }

        self.chatListDisplayNode.mainContainerNode.ungroupCommunity = { [weak self] communityId in
            guard let self else {
                return
            }
            self.ungroupCommunity(communityId: communityId)
        }

        self.chatListDisplayNode.mainContainerNode.groupSelected = { [weak self] groupId in
            guard let self else {
                return
            }
            
            let _ = self.context.engine.privacy.updateGlobalPrivacySettings().startStandalone()
            let _ = (combineLatest(
                ApplicationSpecificNotice.displayChatListArchiveTooltip(accountManager: self.context.sharedContext.accountManager),
                self.context.engine.data.get(
                    TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy()
                ),
                self.context.engine.messages.chatList(group: .archive, count: 20) |> take(1)
            )
            |> deliverOnMainQueue).startStandalone(next: { [weak self] didDisplayTip, settings, chatListHead in
                guard let self else {
                    return
                }
                
                self.chatListDisplayNode.mainContainerNode.currentItemNode.clearHighlightAnimated(true)
                
                if let navigationController = self.navigationController as? NavigationController {
                    let chatListController = self.context.sharedContext.makeChatListController(context: self.context, location: .chatList(groupId: groupId), controlsHistoryPreload: false, hideNetworkActivityStatus: false, previewing: false, enableDebugActions: false, isSideList: false)
                    chatListController.navigationPresentation = .master
                    navigationController.pushViewController(chatListController)
                }
                
                if !didDisplayTip, chatListHead.items.count < 10 {
                    #if DEBUG
                    #else
                    let _ = ApplicationSpecificNotice.setDisplayChatListArchiveTooltip(accountManager: self.context.sharedContext.accountManager).startStandalone()
                    #endif
                    
                    self.push(ArchiveInfoScreen(context: self.context, settings: settings))
                }
            })
        }
        
        self.chatListDisplayNode.mainContainerNode.updatePeerGrouping = { [weak self] peerId, group in
            guard let strongSelf = self else {
                return
            }
            if group {
                strongSelf.archiveChats(peerIds: [peerId])
            } else {
                strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                let _ = strongSelf.context.engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: group ? .archive : .root).startStandalone(completed: {
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                })
            }
        }
        
        self.chatListDisplayNode.mainContainerNode.openBirthdaySetup = { [weak self] in
            guard let self else {
                return
            }
            self.openBirthdaySetup()
        }
        
        self.chatListDisplayNode.mainContainerNode.openStarsTopup = { [weak self] amount in
            guard let self else {
                return
            }
            self.openStarsTopup(amount: amount)
        }
        
        self.chatListDisplayNode.mainContainerNode.openWebApp = { [weak self] user in
            guard let self else {
                return
            }
            self.context.sharedContext.openWebApp(
                context: self.context,
                parentController: self,
                updatedPresentationData: self.updatedPresentationData,
                botPeer: .user(user),
                chatPeer: nil,
                threadId: nil,
                buttonText: "",
                url: "",
                simple: true,
                source: .generic,
                skipTermsOfService: true,
                payload: nil,
                verifyAgeCompletion: nil
            )
        }
        
        self.chatListDisplayNode.mainContainerNode.openAccountFreezeInfo = { [weak self] in
            guard let self else {
                return
            }
            let controller = self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context)
            self.push(controller)
        }
        
        self.chatListDisplayNode.mainContainerNode.openPhotoSetup = { [weak self] in
            guard let self else {
                return
            }
            if let rootController = self.navigationController as? TelegramRootControllerInterface {
                rootController.openPhotoSetup(completedWithUploadingImage: { [weak self] image, uploadStatus in
                    guard let self else {
                        return nil
                    }
                    
                    let toastScreen = AvatarUploadToastScreen(
                        context: self.context,
                        image: image,
                        uploadStatus: uploadStatus,
                        arrowTarget: { [weak self] in
                            guard let self else {
                                return nil
                            }
                            guard let tabController = self.parent as? TabBarController else {
                                return nil
                            }
                            guard let settingsController = tabController.controllers.first(where: { $0 is PeerInfoScreen }) as? PeerInfoScreen else {
                                return nil
                            }
                            guard let tabFrame = tabController.frameForControllerTab(controller: settingsController) else {
                                return nil
                            }
                            return (tabController.view, tabFrame)
                        },
                        viewUploadedAvatar: { [weak self] in
                            guard let self else {
                                return
                            }
                            if let rootController = self.navigationController as? TelegramRootControllerInterface {
                                rootController.openAvatars()
                            }
                        }
                    )
                    
                    if let navigationController = self.navigationController as? NavigationController {
                        var viewControllers = navigationController.viewControllers
                        if let index = viewControllers.firstIndex(where: { $0 is TabBarController }) {
                            viewControllers.insert(toastScreen, at: index + 1)
                        } else {
                            viewControllers.append(toastScreen)
                        }
                        navigationController.setViewControllers(viewControllers, animated: true)
                    } else {
                        self.push(toastScreen)
                    }
                    
                    return toastScreen.targetAvatarView
                })
            }
        }
        
        
        self.chatListDisplayNode.mainContainerNode.openPremiumManagement = { [weak self] in
            guard let self else {
                return
            }
            let context = self.context
            let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
            let url = premiumConfiguration.subscriptionManagementUrl
            guard !url.isEmpty else {
                return
            }
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: !url.hasPrefix("tg://") && !url.contains("?start="), presentationData: context.sharedContext.currentPresentationData.with({$0}), navigationController: self.navigationController as? NavigationController, dismissInput: {})
        }
        
        self.chatListDisplayNode.requestOpenMessageFromSearch = { [weak self] peer, threadId, messageId, deactivateOnAction in
            if let strongSelf = self {
                if strongSelf.interceptsSelection(peer: peer, threadId: threadId, messageId: messageId, isListRow: false) {
                    if deactivateOnAction {
                        strongSelf.deactivateSearch(animated: false)
                    }
                    return
                }
                strongSelf.openMessageFromSearchDisposable.set((strongSelf.context.engine.peers.ensurePeerIsLocallyAvailable(peer: peer)
                |> deliverOnMainQueue).startStrict(next: { [weak strongSelf] actualPeer in
                    if let strongSelf = strongSelf {
                        if let navigationController = strongSelf.navigationController as? NavigationController {
                            var scrollToEndIfExists = false
                            if let layout = strongSelf.validLayout, case .regular = layout.metrics.widthClass {
                                scrollToEndIfExists = true
                            }
                            var navigationAnimationOptions: NavigationAnimationOptions = []
                            if case .chatList(.root) = strongSelf.location {
                                navigationAnimationOptions = .removeOnMasterDetails
                            }
                            if case let .channel(channel) = actualPeer, channel.isForumOrMonoForum, let threadId {
                                let _ = strongSelf.context.sharedContext.navigateToForumThread(context: strongSelf.context, peerId: peer.id, threadId: threadId, messageId: messageId, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .never, animated: true).startStandalone()
                            } else {
                                strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(actualPeer), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), purposefulAction: {
                                    if deactivateOnAction, self?.context.supportContext == nil {
                                        self?.deactivateSearch(animated: false)
                                    }
                                }, scrollToEndIfExists: scrollToEndIfExists, options: navigationAnimationOptions))
                            }
                            strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.clearHighlightAnimated(true)
                        }
                    }
                }))
            }
        }
        
        self.chatListDisplayNode.requestOpenPeerFromSearch = { [weak self] peer, threadId, dismissSearch in
            if let strongSelf = self {
                if strongSelf.interceptsSelection(peer: peer, threadId: threadId, messageId: nil, isListRow: false) {
                    if dismissSearch {
                        strongSelf.deactivateSearch(animated: false)
                    }
                    return
                }
                let storedPeer = strongSelf.context.engine.peers.ensurePeerIsLocallyAvailable(peer: peer) |> map { _ -> Void in return Void() }
                strongSelf.openMessageFromSearchDisposable.set((storedPeer |> deliverOnMainQueue).startStrict(completed: { [weak strongSelf] in
                    if let strongSelf = strongSelf {
                        if dismissSearch {
                            strongSelf.deactivateSearch(animated: true)
                        }
                        if case .community = peer {
                            strongSelf.openCommunityView(communityId: peer.id)
                            strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.clearHighlightAnimated(true)
                            return
                        }
                        var scrollToEndIfExists = false
                        if let layout = strongSelf.validLayout, case .regular = layout.metrics.widthClass {
                            scrollToEndIfExists = true
                        }
                        if let navigationController = strongSelf.navigationController as? NavigationController {
                            var navigationAnimationOptions: NavigationAnimationOptions = []
                            if case .chatList(.root) = strongSelf.location {
                                navigationAnimationOptions = .removeOnMasterDetails
                            }
                            if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId {
                                let _ = strongSelf.context.sharedContext.navigateToForumThread(context: strongSelf.context, peerId: peer.id, threadId: threadId, messageId: nil, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .never, animated: true).startStandalone()
                            } else {
                                strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer), purposefulAction: { [weak self] in
                                    if self?.context.supportContext == nil {
                                        self?.deactivateSearch(animated: false)
                                    }
                                }, scrollToEndIfExists: scrollToEndIfExists, options: navigationAnimationOptions))
                            }
                            strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.clearHighlightAnimated(true)
                        }
                    }
                }))
            }
        }
        
        self.chatListDisplayNode.dismissSearch = { [weak self] in
            if let self {
                self.deactivateSearch(animated: true)
            }
        }
        
        self.chatListDisplayNode.requestAddContact = { [weak self] phoneNumber in
            if let strongSelf = self {
                strongSelf.view.endEditing(true)
                strongSelf.context.sharedContext.openAddContact(context: strongSelf.context, peer: nil, firstName: "", lastName: "", phoneNumber: phoneNumber, label: defaultContactLabel, present: { [weak self] controller, arguments in
                    self?.present(controller, in: .window(.root), with: arguments)
                }, pushController: { [weak self] controller in
                    (self?.navigationController as? NavigationController)?.pushViewController(controller)
                }, completed: {
                    self?.deactivateSearch(animated: false)
                })
            }
        }
        
        self.chatListDisplayNode.dismissSelfIfCompletedPresentation = { [weak self] in
            guard let strongSelf = self, let navigationController = strongSelf.navigationController as? NavigationController else {
                return
            }
            if !strongSelf.didAppear {
                return
            }
            navigationController.filterController(strongSelf, animated: true)
        }
        
        self.chatListDisplayNode.emptyListAction = { [weak self] _ in
            guard let strongSelf = self, let navigationController = strongSelf.navigationController as? NavigationController else {
                return
            }
            if let filter = strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.chatListFilter {
                strongSelf.push(chatListFilterPresetController(context: strongSelf.context, currentPreset: filter, updated: { _ in }))
            } else {
                if case let .forum(peerId) = strongSelf.chatListDisplayNode.effectiveContainerNode.location {
                    let context = strongSelf.context
                    let controller = ForumCreateTopicScreen(context: context, peerId: peerId, mode: .create)
                    controller.navigationPresentation = .modal
                    
                    controller.completion = { [weak controller] title, fileId, iconColor, _ in
                        controller?.isInProgress = true
                        
                        let _ = (context.engine.peers.createForumChannelTopic(id: peerId, title: title, iconColor: iconColor, iconFileId: fileId)
                        |> deliverOnMainQueue).startStandalone(next: { topicId in
                            let _ = context.sharedContext.navigateToForumThread(context: context, peerId: peerId, threadId: topicId, messageId: nil, navigationController: navigationController, activateInput: .text, scrollToEndIfExists: false, keepStack: .never, animated: true).startStandalone()
                        }, error: { _ in
                            controller?.isInProgress = false
                        })
                    }
                    strongSelf.push(controller)
                } else {
                    strongSelf.composePressed()
                }
            }
        }
        
        self.chatListDisplayNode.cancelEditing = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            let _ = strongSelf.reorderingDonePressed()
        }
        
        self.chatListDisplayNode.toolbarActionSelected = { [weak self] action in
            self?.toolbarActionSelected(action: action)
        }
        
        self.chatListDisplayNode.mainContainerNode.activateChatPreview = { [weak self] item, threadId, node, gesture, location in
            guard let strongSelf = self else {
                gesture?.cancel()
                return
            }
            
            var joined = false
            if case let .peer(peerData) = item.content, let message = peerData.messages.first {
                for media in message.media {
                    if let action = media as? TelegramMediaAction, action.action == .peerJoined {
                        joined = true
                    }
                }
            }
            
            switch item.content {
            case .loading:
                break
            case let .groupReference(groupReference):
                let chatListController = strongSelf.context.sharedContext.makeChatListController(context: strongSelf.context, location: .chatList(groupId: groupReference.groupId), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
                chatListController.navigationPresentation = .master
                let contextController = makeContextController(presentationData: strongSelf.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: archiveContextMenuItems(context: strongSelf.context, group: groupReference.groupId, chatListController: strongSelf) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                strongSelf.presentInGlobalOverlay(contextController)
            case let .peer(peerData):
                let peer = peerData.peer
                let threadInfo = peerData.threadInfo
                let promoInfo = peerData.promoInfo
                
                switch item.index {
                case let .chatList(index):
                    let deletion = chatListRowDeletion(location: item.chatListLocation, accountPeerId: strongSelf.context.account.peerId)
                    if case let .savedMessagesChats(parentPeerId) = item.chatListLocation, let subChatActions = chatListSubChatActions(deletion: deletion, isAllThreadsRow: peerData.isSideListAllThreadsItem, isPinned: index.pinningIndex != nil, isUnread: peerData.combinedReadState?.isUnread ?? false) {
                        // A row here is the parent's sub-chat with the peer: its preview and its menu, not the peer's own chat's.
                        if subChatActions.menu.isEmpty {
                            gesture?.cancel()
                        } else {
                            strongSelf.openSubChatContextMenu(parentPeerId: parentPeerId, peerId: peer.peerId, messageId: nil, actions: .single(subChatActions.menu), node: node, gesture: gesture, location: location)
                        }
                        return
                    }
                    if case let .channel(channel) = peer.peer, (channel.isForum || (channel.isMonoForum && threadId != nil)) {
                        if let threadId = threadId {
                            let source: ContextContentSource
                            let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .replyThread(message: ChatReplyThreadMessage(
                                peerId: peer.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: channel.isForumOrMonoForum, isMonoforumPost: channel.isMonoForum, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                            )), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
                            chatController.canReadHistory.set(false)
                            source = .controller(ContextControllerContentSourceImpl(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                            
                            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatForumTopicMenuItems(context: strongSelf.context, peerId: peer.peerId, threadId: threadId, isPinned: nil, isClosed: nil, chatListController: strongSelf, joined: joined, canSelect: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                            strongSelf.presentInGlobalOverlay(contextController)
                        } else {
                            let chatListController = strongSelf.context.sharedContext.makeChatListController(context: strongSelf.context, location: .forum(peerId: channel.id), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
                            chatListController.navigationPresentation = .master
                            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: chatContextMenuItems(context: strongSelf.context, peerId: peer.peerId, promoInfo: promoInfo, source: .chatList(filter: strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: strongSelf, joined: joined) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                            strongSelf.presentInGlobalOverlay(contextController)
                        }
                    } else if let peer = peer.peer, peer.id == strongSelf.context.account.peerId, peerData.displayAsTopicList {
                        // The menu, with the gesture that opened it: at the touch, or over the profile as the preview.
                        let isJoined = joined
                        func presentContextMenu(controller: ChatListControllerImpl, source: ContextContentSource) {
                            let contextController = makeContextController(context: controller.context, presentationData: controller.presentationData, source: source, items: chatContextMenuItems(context: controller.context, peerId: peer.id, promoInfo: promoInfo, source: .chatList(filter: controller.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: controller, joined: isJoined) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                            controller.presentInGlobalOverlay(contextController)
                        }
                        if let location = location {
                            presentContextMenu(controller: strongSelf, source: .location(ChatListContextLocationContentSource(controller: strongSelf, location: location)))
                        } else {
                            // The profile is built only for the preview that shows it; the menu opens once it is built.
                            let context = strongSelf.context
                            Task { @MainActor [weak strongSelf] in
                                let peerInfoController = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil)
                                guard let strongSelf, let peerInfoController else {
                                    return
                                }
                                presentContextMenu(controller: strongSelf, source: .controller(ContextControllerContentSourceImpl(controller: peerInfoController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)))
                            }
                        }
                    } else {
                        var dismissPreviewingImpl: ((Bool) -> (() -> Void))?
                        let source: ContextContentSource
                        if case .community = peer.peer {
                            let communityController = strongSelf.makeCommunityViewController(communityId: peer.peerId, mode: .preview)
                            source = .controller(ContextControllerContentSourceImpl(controller: communityController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                        } else if let location = location {
                            source = .location(ChatListContextLocationContentSource(controller: strongSelf, location: location))
                        } else {
                            let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .peer(id: peer.peerId), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
                            chatController.customNavigationController = strongSelf.navigationController as? NavigationController
                            chatController.canReadHistory.set(false)
                            chatController.dismissPreviewing = { animateIn in
                                return dismissPreviewingImpl?(animateIn) ?? {}
                            }
                            source = .controller(ContextControllerContentSourceImpl(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                        }
                        
                        let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatContextMenuItems(context: strongSelf.context, peerId: peer.peerId, promoInfo: promoInfo, source: .chatList(filter: strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: strongSelf, joined: joined) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                        strongSelf.presentInGlobalOverlay(contextController)
                        if location == nil {
                            strongSelf.supportAddPreviewShortcuts(contextController: contextController, peerId: peer.peerId, peer: peer.peer)
                        }
                        
                        dismissPreviewingImpl = { [weak self, weak contextController] animateIn in
                            if let self, let contextController {
                                if animateIn {
                                    contextController.statusBar.statusBarStyle = .Ignore
                                    contextController.animateDismissalIfNeeded()
                                    self.present(contextController, in: .window(.root))
                                    return {
                                        contextController.dismissNow()
                                    }
                                } else {
                                    contextController.dismiss()
                                }
                            }
                            return {}
                        }
                    }
                case let .forum(pinnedIndex, _, threadId, _, _):
                    let isPinned: Bool
                    switch pinnedIndex {
                    case .index:
                        isPinned = true
                    case .none:
                        isPinned = false
                    }
                    let source: ContextContentSource
                    let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .replyThread(message: ChatReplyThreadMessage(
                        peerId: peer.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                    )), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
                    chatController.canReadHistory.set(false)
                    source = .controller(ContextControllerContentSourceImpl(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                    
                    let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatForumTopicMenuItems(context: strongSelf.context, peerId: peer.peerId, threadId: threadId, isPinned: isPinned, isClosed: threadInfo?.isClosed, chatListController: strongSelf, joined: joined, canSelect: true) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                    strongSelf.presentInGlobalOverlay(contextController)
                }
            }
        }
        
        self.chatListDisplayNode.mainContainerNode.openStories = { [weak self] subject, itemNode in
            guard let self else {
                return
            }
            guard let itemNode = itemNode as? ChatListItemNode else {
                return
            }
            
            if let storyPeerListView = self.chatListHeaderView()?.storyPeerListView() {
                storyPeerListView.cancelLoadingItem()
            }
            
            switch subject {
            case .archive:
                StoryContainerScreen.openArchivedStories(context: self.context, parentController: self, avatarNode: itemNode.avatarNode, sharedProgressDisposable: self.sharedOpenStoryProgressDisposable)
            case let .peer(peerId):
                StoryContainerScreen.openPeerStories(context: self.context, peerId: peerId, parentController: self, avatarNode: itemNode.avatarNode, sharedProgressDisposable: self.sharedOpenStoryProgressDisposable)
            }
        }
        
        self.chatListDisplayNode.peerContextAction = { [weak self] peer, source, node, gesture, location in
            guard let strongSelf = self else {
                gesture?.cancel()
                return
            }
            
            if case let .savedMessagesChats(parentPeerId) = strongSelf.location, case let .search(messageId) = source {
                // A search hit in a sub-chat list is the parent's sub-chat with the peer, as its rows are. A hit whose
                // peer is the parent names no sub-chat: a message hit's sub-chat is not always resolved to its peer, so
                // even in Saved Messages it need not be "My Notes"; and the parent's own menu is not the list's.
                if peer.id == parentPeerId {
                    gesture?.cancel()
                    return
                }
                let context = strongSelf.context
                let threadId = peer.id.toInt64()
                let deletion = chatListRowDeletion(location: strongSelf.location, accountPeerId: context.account.peerId)
                let actions = combineLatest(
                    context.engine.data.get(TelegramEngine.EngineData.Item.Peer.ThreadData(id: parentPeerId, threadId: threadId)),
                    context.engine.peers.getForumChannelPinnedTopics(id: parentPeerId)
                )
                |> map { threadData, pinnedThreadIds -> [ChatListSubChatAction] in
                    let isUnread = threadData.flatMap { $0.incomingUnreadCount != 0 || $0.isMarkedUnread } ?? false
                    return chatListSubChatActions(deletion: deletion, isAllThreadsRow: false, isPinned: pinnedThreadIds.contains(threadId), isUnread: isUnread)?.menu ?? []
                }
                strongSelf.openSubChatContextMenu(parentPeerId: parentPeerId, peerId: peer.id, messageId: messageId, actions: actions, node: node, gesture: gesture, location: location)
                return
            }
            
            if case let .channel(channel) = peer, channel.isForumOrMonoForum {
                let chatListController = strongSelf.context.sharedContext.makeChatListController(context: strongSelf.context, location: .forum(peerId: channel.id), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
                chatListController.navigationPresentation = .master
                let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: chatContextMenuItems(context: strongSelf.context, peerId: peer.id, promoInfo: nil, source: .search(source), chatListController: strongSelf, joined: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                strongSelf.presentInGlobalOverlay(contextController)
            } else if case .community = peer {
                let communityController = strongSelf.makeCommunityViewController(communityId: peer.id, mode: .preview)
                let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: communityController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: chatContextMenuItems(context: strongSelf.context, peerId: peer.id, promoInfo: nil, source: .search(source), chatListController: strongSelf, joined: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                strongSelf.presentInGlobalOverlay(contextController)
            } else {
                var dismissPreviewingImpl: ((Bool) -> (() -> Void))?
                var subject: ChatControllerSubject?
                if case let .search(messageId) = source, let id = messageId {
                    subject = .message(id: .id(id), highlight: nil, timecode: nil, setupReply: false)
                }
                let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .peer(id: peer.id), subject: subject, botStart: nil, mode: .standard(.previewing), params: nil)
                chatController.customNavigationController = strongSelf.navigationController as? NavigationController
                chatController.canReadHistory.set(false)
                chatController.dismissPreviewing = { animateIn in
                    return dismissPreviewingImpl?(animateIn) ?? {}
                }
                let contextContentSource: ContextContentSource = .controller(ContextControllerContentSourceImpl(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                
                let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: contextContentSource, items: chatContextMenuItems(context: strongSelf.context, peerId: peer.id, promoInfo: nil, source: .search(source), chatListController: strongSelf, joined: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                strongSelf.presentInGlobalOverlay(contextController)
                
                dismissPreviewingImpl = { [weak self, weak contextController] animateIn in
                    if let self, let contextController {
                        if animateIn {
                            contextController.statusBar.statusBarStyle = .Ignore
                            contextController.animateDismissalIfNeeded()
                            self.present(contextController, in: .window(.root))
                            return {
                                contextController.dismissNow()
                            }
                        } else {
                            contextController.dismiss()
                        }
                    }
                    return {}
                }
            }
        }
        
        if case .chatList(.root) = self.location {
            self.ready.set(combineLatest([self.mainReady.get(), self.storiesReady.get()])
            |> map { values -> Bool in
                return !values.contains(where: { !$0 })
            }
            |> filter { $0 }
            |> take(1))
        } else {
            let signals: [Signal<Bool, NoError>] = [
                self.primaryInfoReady.get(),
                self.storiesReady.get()
            ]
            
            if case .chatList(.archive) = self.location {
                //signals.append(self.mainReady.get())
            } else {
                self.storiesReady.set(.single(true))
            }
            
            self.ready.set(combineLatest(signals)
            |> map { values -> Bool in
                return !values.contains(where: { !$0 })
            }
            |> filter { $0 })
        }
        
        self.displayNodeDidLoad()
        
        if case .chatList = self.location {
            let automaticDownloadNetworkType = context.account.networkType
            |> map { type -> MediaAutoDownloadNetworkType in
                switch type {
                    case .none, .wifi:
                        return .wifi
                    case .cellular:
                        return .cellular
                }
            }
            |> distinctUntilChanged
            
            let preferHighQualityStories: Signal<Bool, NoError> = combineLatest(
                context.sharedContext.automaticMediaDownloadSettings
                |> map { settings in
                    return settings.highQualityStories
                }
                |> distinctUntilChanged,
                context.engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)
                )
            )
            |> map { setting, peer -> Bool in
                let isPremium = peer?.isPremium ?? false
                return setting && isPremium
            }
            |> distinctUntilChanged
            
            let preloadStorySubscriptions: Signal<[EngineMedia.Id: StoryPreloadInfo], NoError>
            if context.supportContext != nil {
                preloadStorySubscriptions = .single([:])
            } else {
                preloadStorySubscriptions = self.context.engine.messages.preloadStorySubscriptions(isHidden: self.location == .chatList(groupId: .archive), preferHighQuality: preferHighQualityStories)
            }
            self.preloadStorySubscriptionsDisposable = (combineLatest(queue: .mainQueue(),
                preloadStorySubscriptions,
                self.context.accountAutomaticMediaDownloadSettings,
                automaticDownloadNetworkType
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] resources, automaticMediaDownloadSettings, automaticDownloadNetworkType in
                guard let self else {
                    return
                }
                
                var autodownloadEnabled = true
                if !shouldDownloadMediaAutomatically(settings: automaticMediaDownloadSettings, peerType: .contact, networkType: automaticDownloadNetworkType, authorPeerId: nil, contactsPeerIds: [], media: nil, isStory: true) {
                    autodownloadEnabled = false
                }
                
                var resources = resources
                if !autodownloadEnabled {
                    resources.removeAll()
                }
                
                var validIds: [MediaId] = []
                for (_, info) in resources.sorted(by: { $0.value.priority < $1.value.priority }) {
                    if let mediaId = info.media.id {
                        validIds.append(mediaId)
                        if self.preloadStoryResourceDisposables[mediaId] == nil {
                            self.preloadStoryResourceDisposables[mediaId] = preloadStoryMedia(context: self.context, info: info).startStrict()
                        }
                    }
                }
                
                var removeIds: [MediaId] = []
                for (id, disposable) in self.preloadStoryResourceDisposables {
                    if !validIds.contains(id) {
                        removeIds.append(id)
                        disposable.dispose()
                    }
                }
                for id in removeIds {
                    self.preloadStoryResourceDisposables.removeValue(forKey: id)
                }
            })
            
            if self.previewing || self.context.supportContext != nil {
                self.storiesReady.set(.single(true))
            } else {
                self.storySubscriptionsDisposable = (self.context.engine.messages.storySubscriptions(isHidden: self.location == .chatList(groupId: .archive))
                |> deliverOnMainQueue).startStrict(next: { [weak self] rawStorySubscriptions in
                    guard let self else {
                        return
                    }
                    
                    self.rawStorySubscriptions = rawStorySubscriptions
                    var items: [EngineStorySubscriptions.Item] = []
                    if self.shouldFixStorySubscriptionOrder {
                        for peerId in self.fixedStorySubscriptionOrder {
                            if let item = rawStorySubscriptions.items.first(where: { $0.peer.id == peerId }) {
                                items.append(item)
                            }
                        }
                    }
                    for item in rawStorySubscriptions.items {
                        if !items.contains(where: { $0.peer.id == item.peer.id }) {
                            items.append(item)
                        }
                    }
                    self.orderedStorySubscriptions = EngineStorySubscriptions(
                        accountItem: rawStorySubscriptions.accountItem,
                        items: items,
                        hasMoreToken: rawStorySubscriptions.hasMoreToken
                    )
                    self.fixedStorySubscriptionOrder = items.map(\.peer.id)
                    
                    let transition: ContainedViewLayoutTransition
                    if self.didAppear {
                        transition = .animated(duration: 0.4, curve: .spring)
                    } else {
                        transition = .immediate
                    }
                    
                    self.chatListDisplayNode.temporaryContentOffsetChangeTransition = transition
                    self.requestLayout(transition: transition)
                    self.chatListDisplayNode.temporaryContentOffsetChangeTransition = nil
                    
                    if !shouldDisplayStoriesInChatListHeader(storySubscriptions: rawStorySubscriptions, isHidden: self.location == .chatList(groupId: .archive)) {
                        self.chatListDisplayNode.scrollToTopIfStoriesAreExpanded()
                    }
                    
                    self.storiesReady.set(.single(true))
                    
                    Queue.mainQueue().after(1.0, { [weak self] in
                        guard let self else {
                            return
                        }
                        self.maybeDisplayStoryTooltip()
                    })
                })
                self.storyProgressDisposable = (self.context.engine.messages.allStoriesUploadProgress()
                |> deliverOnMainQueue).startStrict(next: { [weak self] progress in
                    guard let self else {
                        return
                    }
                    self.updateStoryUploadProgress(progress)
                })
                
                if case .chatList(.root) = self.location {
                    self.storyArchiveSubscriptionsDisposable = (self.context.engine.messages.storySubscriptions(isHidden: true)
                    |> deliverOnMainQueue).startStrict(next: { [weak self] rawStoryArchiveSubscriptions in
                        guard let self else {
                            return
                        }
                        
                        self.rawStoryArchiveSubscriptions = rawStoryArchiveSubscriptions
                        
                        let archiveStoryState: ChatListNodeState.StoryState?
                        if rawStoryArchiveSubscriptions.items.isEmpty {
                            archiveStoryState = nil
                        } else {
                            var unseenCount = 0
                            for item in rawStoryArchiveSubscriptions.items {
                                if item.hasUnseen {
                                    unseenCount += 1
                                }
                            }
                            let hasUnseenCloseFriends = rawStoryArchiveSubscriptions.items.contains(where: { $0.hasUnseenCloseFriends })
                            archiveStoryState = ChatListNodeState.StoryState(
                                stats: EngineChatList.StoryStats(
                                    totalCount: rawStoryArchiveSubscriptions.items.count,
                                    unseenCount: unseenCount,
                                    hasUnseenCloseFriends: hasUnseenCloseFriends,
                                    hasLiveItems: false
                                ),
                                hasUnseenCloseFriends: hasUnseenCloseFriends
                            )
                        }
                        
                        self.chatListDisplayNode.mainContainerNode.currentItemNode.updateState { chatListState in
                            var chatListState = chatListState
                            
                            chatListState.archiveStoryState = archiveStoryState
                            
                            return chatListState
                        }
                        
                        self.storiesReady.set(.single(true))
                        
                        Queue.mainQueue().after(1.0, { [weak self] in
                            guard let self else {
                                return
                            }
                            self.maybeDisplayStoryTooltip()
                        })
                        
                        self.hasPendingStoriesPromise.set(rawStoryArchiveSubscriptions.accountItem?.hasPending ?? false)
                    })
                }
            }
        }
    }
    
    private weak var storyTooltip: TooltipScreen?
    fileprivate func maybeDisplayStoryTooltip() {
        let content = self.updateHeaderContent()
        if content.secondaryContent != nil {
            return
        }
        guard let chatListTitle = content.primaryContent?.chatListTitle else {
            return
        }
        if chatListTitle.activity {
            return
        }
        if self.displayedStoriesTooltip {
            return
        }
        
        if case .chatList(groupId: .root) = self.location, let orderedStorySubscriptions = self.orderedStorySubscriptions, !orderedStorySubscriptions.items.isEmpty {
            let _ = (ApplicationSpecificNotice.displayChatListStoriesTooltip(accountManager: self.context.sharedContext.accountManager)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] didDisplay in
                guard let self else {
                    return
                }
                if didDisplay {
                    return
                }
                
                if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View, !navigationBarView.storiesUnlocked, !self.displayedStoriesTooltip {
                    if let storyPeerListView = self.chatListHeaderView()?.storyPeerListView(), let (anchorView, anchorRect) = storyPeerListView.anchorForTooltip() {
                        self.displayedStoriesTooltip = true
                        
                        let absoluteFrame = anchorView.convert(anchorRect, to: self.view)
                        
                        let itemList = orderedStorySubscriptions.items.prefix(3).map(\.peer.compactDisplayTitle)
                        var itemListString: String = itemList.joined(separator: ", ")
                        if #available(iOS 13.0, *) {
                            let listFormatter = ListFormatter()
                            listFormatter.locale = localeWithStrings(self.presentationData.strings)
                            if let value = listFormatter.string(from: itemList) {
                                itemListString = value
                            }
                        }
                        
                        let text: String = self.presentationData.strings.ChatList_StoryFeedTooltipUsers(itemListString).string
                        
                        let tooltipScreen = TooltipScreen(
                            account: self.context.account,
                            sharedContext: self.context.sharedContext,
                            text: .markdown(text: text),
                            balancedTextLayout: true,
                            style: .default,
                            location: TooltipScreen.Location.point(self.displayNode.view.convert(absoluteFrame.insetBy(dx: 0.0, dy: 0.0).offsetBy(dx: 0.0, dy: 4.0), to: nil).offsetBy(dx: 1.0, dy: 2.0), .top), displayDuration: .infinite, shouldDismissOnTouch: { _, _ in
                                return .dismiss(consume: false)
                            }
                        )
                        self.present(tooltipScreen, in: .current)
                        self.storyTooltip = tooltipScreen
                        
                        #if !DEBUG
                        let _ = ApplicationSpecificNotice.setDisplayChatListStoriesTooltip(accountManager: self.context.sharedContext.accountManager).startStandalone()
                        #endif
                    }
                }
            })
        }
    }
    
    public override func displayNodeDidLoad() {
        super.displayNodeDidLoad()
        
        Queue.mainQueue().after(1.0) {
            self.context.prefetchManager?.prepareNextGreetingSticker()
        }
    }
    
    public static var sharedPreviousPowerSavingEnabled: Bool?
    
    private func updateListViewsNode() {
        let node: ChatListNode? = self.isOnScreenForListViews && self.isInForeground ? self.chatListDisplayNode.mainContainerNode.currentItemNode : nil
        if self.listViewsNode !== node {
            self.listViewsNode?.reportsListViews = false
            self.listViewsNode = node
        }
        node?.reportsListViews = true
    }
    
    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if case .chatList(.root) = self.location, !self.previewing, !self.isSideList {
            self.isOnScreenForListViews = true
            if self.inForegroundDisposable == nil {
                self.inForegroundDisposable = (self.context.sharedContext.applicationBindings.applicationInForeground
                |> deliverOnMainQueue).startStrict(next: { [weak self] value in
                    guard let self else {
                        return
                    }
                    self.isInForeground = value
                    self.updateListViewsNode()
                })
            }
            self.updateListViewsNode()
        }
        // The server's top icons follow the forum's topics (cached there for up to five minutes): fetched again on
        // every open of the side list.
        self.updateSideListTopicIcons()
                
        if self.powerSavingMonitoringDisposable == nil {
            self.powerSavingMonitoringDisposable = (self.context.sharedContext.automaticMediaDownloadSettings
            |> mapToSignal { settings -> Signal<Bool, NoError> in
                return automaticEnergyUsageShouldBeOn(settings: settings)
            }
            |> distinctUntilChanged).startStrict(next: { [weak self] isPowerSavingEnabled in
                guard let self else {
                    return
                }
                var previousValueValue: Bool?
                
                previousValueValue = ChatListControllerImpl.sharedPreviousPowerSavingEnabled
                ChatListControllerImpl.sharedPreviousPowerSavingEnabled = isPowerSavingEnabled
                
                /*#if DEBUG
                previousValueValue = false
                #endif*/
                
                if isPowerSavingEnabled != previousValueValue && previousValueValue != nil && isPowerSavingEnabled {
                    let batteryLevel = UIDevice.current.batteryLevel
                    if batteryLevel > 0.0 && self.view.window != nil, let percentage = batteryPercentage(level: batteryLevel) {
                        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                        
                        self.dismissAllUndoControllers()
                        self.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "lowbattery_30", scale: 1.0, colors: [:], title: presentationData.strings.PowerSaving_AlertEnabledTitle, text: presentationData.strings.PowerSaving_AlertEnabledText("\(percentage)").string, customUndoText: presentationData.strings.PowerSaving_AlertEnabledAction, timeout: 5.0), elevatedLayout: false, action: { [weak self] action in
                            if case .undo = action, let self {
                                let _ = updateMediaDownloadSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { settings in
                                    var settings = settings
                                    settings.energyUsageSettings.activationThreshold = 4
                                    return settings
                                }).startStandalone()
                            }
                            return false
                        }), in: .current)
                    }
                }
            })
        }
        
        self.didAppear = true
        
        self.chatListDisplayNode.mainContainerNode.updateEnableAdjacentFilterLoading(true)
        
        self.chatListDisplayNode.mainContainerNode.didBeginSelectingChats = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            if !strongSelf.chatListDisplayNode.didBeginSelectingChatsWhileEditing {
                var isEditing = false
                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState { state in
                    isEditing = state.editing
                    return state
                }
                if !isEditing {
                    strongSelf.editPressed()
                }
                strongSelf.chatListDisplayNode.didBeginSelectingChatsWhileEditing = true
                if let layout = strongSelf.validLayout {
                    strongSelf.updateLayout(layout: layout, transition: .animated(duration: 0.2, curve: .easeInOut))
                }
            }
        }
        
        self.chatListDisplayNode.mainContainerNode.displayFilterLimit = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            let context = strongSelf.context
            var replaceImpl: ((ViewController) -> Void)?
            let controller = PremiumLimitScreen(context: context, subject: .folders, count: strongSelf.foldersCount, action: {
                let controller = PremiumIntroScreen(context: context, source: .folders)
                replaceImpl?(controller)
                return true
            })
            replaceImpl = { [weak controller] c in
                controller?.replace(with: c)
            }
            strongSelf.push(controller)
        }
        
        guard case .chatList(.root) = self.location else {
            if !self.didSuggestLocalization {
                self.didSuggestLocalization = true
                
                let _ = (self.chatListDisplayNode.mainContainerNode.ready
                |> filter { $0 }
                |> take(1)
                |> timeout(0.5, queue: .mainQueue(), alternate: .single(true))).startStandalone(next: { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.onDidAppear?()
                })
            }
            
            return
        }
        
        #if true && DEBUG
        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 1.0, execute: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            let count = ChatControllerCount.with({ $0 })
            if count > 1 {
                strongSelf.present(textAlertController(context: strongSelf.context, title: "", text: "ChatControllerCount \(count)", actions: [TextAlertAction(type: .defaultAction, title: "OK", action: {})]), in: .window(.root))
            }
        })
        #endif

        if let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView(), let _ = storyPeerListView.lockViewFrame(), !self.didShowPasscodeLockTooltipController, !"".isEmpty {
            self.passcodeLockTooltipDisposable.set(combineLatest(queue: .mainQueue(), ApplicationSpecificNotice.getPasscodeLockTips(accountManager: self.context.sharedContext.accountManager), self.context.sharedContext.accountManager.accessChallengeData() |> take(1)).startStrict(next: { [weak self] tooltipValue, passcodeView in
                    if let strongSelf = self {
                        if !tooltipValue {
                            let hasPasscode = passcodeView.data.isLockable
                            if hasPasscode {
                                let _ = ApplicationSpecificNotice.setPasscodeLockTips(accountManager: strongSelf.context.sharedContext.accountManager).startStandalone()
                                
                                let tooltipController = TooltipController(content: .text(strongSelf.presentationData.strings.DialogList_PasscodeLockHelp), baseFontSize: strongSelf.presentationData.listsFontSize.baseDisplaySize, dismissByTapOutside: true)
                                strongSelf.present(tooltipController, in: .window(.root), with: TooltipControllerPresentationArguments(sourceViewAndRect: { [weak self] in
                                    if let self, let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView(), let lockViewFrame = storyPeerListView.lockViewFrame() {
                                        return (storyPeerListView, lockViewFrame.offsetBy(dx: 4.0, dy: 14.0))
                                    }
                                    return nil
                                }))
                                strongSelf.didShowPasscodeLockTooltipController = true
                            }
                        } else {
                            strongSelf.didShowPasscodeLockTooltipController = true
                        }
                    }
                }))
        }
        
        if !self.didSuggestLocalization {
            self.didSuggestLocalization = true
            
            let context = self.context
            
            let suggestedLocalization = self.context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.SuggestedLocalization())
            
            let signal = combineLatest(
                self.context.sharedContext.accountManager.transaction { transaction -> String in
                    let languageCode: String
                    if let current = transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self) {
                        let code = current.primaryComponent.languageCode
                        let rawSuffix = "-raw"
                        if code.hasSuffix(rawSuffix) {
                            languageCode = String(code.dropLast(rawSuffix.count))
                        } else {
                            languageCode = code
                        }
                    } else {
                        languageCode = "en"
                    }
                    return languageCode
                },
                suggestedLocalization
            )
            |> mapToSignal({ value -> Signal<(String, SuggestedLocalizationInfo)?, NoError> in
                guard let suggestedLocalization = value.1, !suggestedLocalization.isSeen && suggestedLocalization.languageCode != "en" && suggestedLocalization.languageCode != value.0 else {
                    return .single(nil)
                }
                return context.engine.localization.suggestedLocalizationInfo(languageCode: suggestedLocalization.languageCode, extractKeys: LanguageSuggestionControllerStrings.keys)
                |> map({ suggestedLocalization -> (String, SuggestedLocalizationInfo)? in
                    return (value.0, suggestedLocalization)
                })
            })
        
            self.suggestLocalizationDisposable.set((signal |> deliverOnMainQueue).startStrict(next: { [weak self] suggestedLocalization in
                guard let strongSelf = self, let (currentLanguageCode, suggestedLocalization) = suggestedLocalization else {
                    return
                }
                if let controller = languageSuggestionController(context: strongSelf.context, suggestedLocalization: suggestedLocalization, currentLanguageCode: currentLanguageCode, openSelection: { [weak self] in
                    if let strongSelf = self {
                        let controller = strongSelf.context.sharedContext.makeLocalizationListController(context: strongSelf.context)
                        (strongSelf.navigationController as? NavigationController)?.pushViewController(controller)
                    }
                }) {
                    strongSelf.present(controller, in: .window(.root))
                    _ = strongSelf.context.engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: suggestedLocalization.languageCode).startStandalone()
                }
            }))
            
            self.suggestAutoarchiveDisposable.set((self.context.engine.notices.getServerProvidedSuggestions()
            |> deliverOnMainQueue).startStrict(next: { [weak self] values in
                guard let strongSelf = self else {
                    return
                }
                
                let context = strongSelf.context
                if values.contains(.setupLoginEmail) || values.contains(.setupLoginEmailBlocking) {
                    if strongSelf.didSuggestLoginEmailSetup {
                        return
                    }
                    
                    strongSelf.didSuggestLoginEmailSetup = true
                                        
                    let _ = (context.engine.notices.getServerProvidedSuggestions(reload: true)
                    |> deliverOnMainQueue).start(next: { [weak self] currentValues in
                        guard let strongSelf = self, currentValues.contains(.setupLoginEmail) || currentValues.contains(.setupLoginEmailBlocking) else {
                            return
                        }
                        if let navigationController = strongSelf.navigationController as? NavigationController {
                            let blocking = currentValues.contains(.setupLoginEmailBlocking)
                            let controller = strongSelf.context.sharedContext.makeLoginEmailSetupController(context: strongSelf.context, blocking: blocking, emailPattern: nil, canAutoDismissIfNeeded: true, navigationController: navigationController, completion: {
                                let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: blocking ? ServerProvidedSuggestion.setupLoginEmailBlocking.id : ServerProvidedSuggestion.setupLoginEmail.id).startStandalone()
                            }, dismiss: {
                                if !blocking {
                                    let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupLoginEmail.id).startStandalone()
                                }
                            })
                            if let layout = strongSelf.validLayout, layout.metrics.isTablet {
                                controller.navigationPresentation = .standaloneFlatModal
                            } else {
                                controller.navigationPresentation = .flatModal
                            }
                            navigationController.pushViewController(controller)
                        }
                    })
                    return
                }
                
                if values.contains(.setupPasskey) {
                    if strongSelf.didSuggestLoginPasskeySetup {
                        return
                    }
                    strongSelf.didSuggestLoginPasskeySetup = true
                    
                    let _ = (context.engine.notices.getServerProvidedSuggestions(reload: true)
                    |> deliverOnMainQueue).start(next: { [weak strongSelf] currentValues in
                        guard let strongSelf, currentValues.contains(.setupPasskey) else {
                            return
                        }
                        
                        Task { @MainActor [weak strongSelf] in
                            guard let strongSelf else {
                                return
                            }
                            
                            let passkeysData = await strongSelf.context.engine.auth.passkeysData().get()
                            if !passkeysData.isEmpty {
                                return
                            }
                            
                            if let navigationController = strongSelf.navigationController as? NavigationController {
                                let controller = strongSelf.context.sharedContext.makePasskeySetupController(context: strongSelf.context, displaySkip: true, navigationController: navigationController, completion: {
                                    let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupPasskey.id).startStandalone()
                                }, dismiss: {
                                    let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupPasskey.id).startStandalone()
                                })
                                navigationController.pushViewController(controller)
                            }
                        }
                    })
                    
                    return
                }
                
                if strongSelf.didSuggestAutoarchive {
                    return
                }
                if !values.contains(.autoarchivePopular) {
                    return
                }
                strongSelf.didSuggestAutoarchive = true
                strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_AutoarchiveSuggestion_Title, text: strongSelf.presentationData.strings.ChatList_AutoarchiveSuggestion_Text, actions: [
                    TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.dismissAutoarchiveDisposable.set(strongSelf.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.autoarchivePopular.id).startStrict())
                    }),
                    TextAlertAction(type: .defaultAction, title: strongSelf.presentationData.strings.ChatList_AutoarchiveSuggestion_OpenSettings, action: {
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.dismissAutoarchiveDisposable.set(strongSelf.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.autoarchivePopular.id).startStrict())
                        strongSelf.push(strongSelf.context.sharedContext.makePrivacyAndSecurityController(context: strongSelf.context))
                    })
                ], actionLayout: .vertical, parseMarkdown: true), in: .window(.root))
            }))
            
            Queue.mainQueue().after(1.0, { [weak self] in
                guard let self else {
                    return
                }

                let _ = (
                    self.context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId),
                        TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.forcedPasswordSetupKey())
                    )
                    |> map { peer, entry -> (phoneNumber: String?, nortice: Int32?) in
                        var phoneNumber: String?
                        if case let .user(user) = peer {
                            phoneNumber = user.phone
                        }
                        return (phoneNumber, entry?.get(ApplicationSpecificCounterNotice.self)?.value)
                    }
                    |> deliverOnMainQueue
                ).startStandalone(next: { [weak self] phoneNumber, value in
                    guard let strongSelf = self else {
                        return
                    }
                    
                    guard let value = value else {
                        return
                    }
                    
                    let controller = TwoFactorAuthSplashScreen(sharedContext: context.sharedContext, engine: .authorized(strongSelf.context.engine), mode: .intro(.init(
                        title: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_Title,
                        text: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_Text,
                        actionText: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_Action,
                        doneText: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_DoneAction,
                        phoneNumber: phoneNumber
                    )))
                    controller.dismissConfirmation = { [weak controller] f in
                        guard let strongSelf = self, let controller = controller else {
                            return true
                        }
                        
                        controller.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_DismissTitle, text: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_DismissText(value), actions: [
                            TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_DismissActionCancel, action: {
                            }),
                            TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ForcedPasswordSetup_Intro_DismissActionOK, action: { [weak controller] in
                                if let strongSelf = self {
                                    let _ = ApplicationSpecificNotice.setForcedPasswordSetup(engine: strongSelf.context.engine, reloginDaysTimeout: nil).startStandalone()
                                }
                                controller?.dismiss()
                            })
                        ], parseMarkdown: true), in: .window(.root))
                        
                        return false
                    }
                    strongSelf.push(controller)
                    
                    let _ = value
                })
            })
            
            Queue.mainQueue().after(2.0, { [weak self] in
                guard let self else {
                    return
                }
                //TODO:generalize
                var hasEmptyMark = false
                self.chatListDisplayNode.mainContainerNode.currentItemNode.forEachItemNode { itemNode in
                    if itemNode is ChatListSectionHeaderNode {
                        hasEmptyMark = true
                    }
                }
                if hasEmptyMark {
                    if let componentView = self.chatListHeaderView() {
                        if let rightButtonView = componentView.rightButtonViews["compose"] {
                            let absoluteFrame = rightButtonView.convert(rightButtonView.bounds, to: self.view)
                            let text: String = self.presentationData.strings.ChatList_EmptyListTooltip
                            
                            let tooltipController = TooltipController(content: .text(text), baseFontSize: self.presentationData.listsFontSize.baseDisplaySize, timeout: 30.0, dismissByTapOutside: true, dismissImmediatelyOnLayoutUpdate: true, padding: 6.0, innerPadding: UIEdgeInsets(top: 2.0, left: 3.0, bottom: 2.0, right: 3.0))
                            self.present(tooltipController, in: .current, with: TooltipControllerPresentationArguments(sourceNodeAndRect: { [weak self] in
                                guard let self else {
                                    return nil
                                }
                                return (self.displayNode, absoluteFrame.insetBy(dx: 4.0, dy: 8.0).offsetBy(dx: 4.0, dy: -1.0))
                            }))
                        }
                    }
                }
            })
            
            self.onDidAppear?()
        }
        
        self.chatListDisplayNode.mainContainerNode.addedVisibleChatsWithPeerIds = { [weak self] peerIds in
            guard let strongSelf = self else {
                return
            }
            
            strongSelf.forEachController({ controller in
                if let controller = controller as? UndoOverlayController {
                    switch controller.content {
                        case let .archivedChat(peerId, _, _, _):
                            if peerIds.contains(PeerId(peerId)) {
                                controller.dismiss()
                            }
                        default:
                            break
                    }
                }
                return true
            })
        }
                
        if !self.processedFeaturedFilters {
            let initializedFeatured = self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.chatListFiltersFeaturedState))
            |> mapToSignal { view -> Signal<Bool, NoError> in
                if let entry = view?.get(ChatListFiltersFeaturedState.self) {
                    return .single(!entry.filters.isEmpty && !entry.isSeen)
                } else {
                    return .complete()
                }
            }
            |> take(1)
            
            let initializedFilters = self.context.engine.peers.updatedChatListFiltersInfo()
            |> mapToSignal { (filters, isInitialized) -> Signal<Bool, NoError> in
                if isInitialized {
                    return .single(!filters.isEmpty)
                } else {
                    return .complete()
                }
            }
            |> take(1)
            
            self.featuredFiltersDisposable.set((
                combineLatest(initializedFeatured, initializedFilters)
                |> take(1)
                |> delay(1.0, queue: .mainQueue())
                |> deliverOnMainQueue
            ).startStrict(next: { [weak self] hasFeatured, hasFilters in
                guard let strongSelf = self else {
                    return
                }
                
                strongSelf.processedFeaturedFilters = true
                if hasFeatured {
                    if let _ = strongSelf.validLayout, let _ = strongSelf.parent as? TabBarController {
                        let _ = (ApplicationSpecificNotice.incrementChatFolderTips(accountManager: strongSelf.context.sharedContext.accountManager)
                        |> deliverOnMainQueue).startStandalone(next: { count in
                            guard let strongSelf = self, let _ = strongSelf.validLayout, let parentController = strongSelf.parent as? TabBarController, let sourceFrame = parentController.frameForControllerTab(controller: strongSelf) else {
                                return
                            }
                            if count >= 2 {
                                return
                            }
                            
                            let absoluteFrame = sourceFrame
                            let text: String
                            if hasFilters {
                                text = strongSelf.presentationData.strings.ChatList_TabIconFoldersTooltipNonEmptyFolders
                                let _ = strongSelf.context.engine.peers.markChatListFeaturedFiltersAsSeen().startStandalone()
                                return
                            } else {
                                text = strongSelf.presentationData.strings.ChatList_TabIconFoldersTooltipEmptyFolders
                            }
                            
                            let location = CGRect(origin: CGPoint(x: absoluteFrame.midX, y: absoluteFrame.minY - 8.0), size: CGSize())
                            
                            parentController.present(TooltipScreen(account: strongSelf.context.account, sharedContext: strongSelf.context.sharedContext, text: .plain(text: text), icon: .animation(name: "ChatListFoldersTooltip", delay: 0.6, tintColor: nil), location: .point(location, .bottom), shouldDismissOnTouch: { point, _ in
                                guard let strongSelf = self, let parentController = strongSelf.parent as? TabBarController else {
                                    return .dismiss(consume: false)
                                }
                                if parentController.isPointInsideContentArea(point: point) {
                                    return .ignore
                                }
                                return .dismiss(consume: false)
                            }), in: .current)
                        })
                    }
                }
            }))
        }
    }
    
    func dismissAllUndoControllers() {
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitAction()
            }
            return true
        })
        
        if let emojiStatusSelectionController = self.emojiStatusSelectionController {
            self.emojiStatusSelectionController = nil
            emojiStatusSelectionController.dismiss()
        }
    }
    
    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.isOnScreenForListViews = false
        self.updateListViewsNode()
        
        self.chatListDisplayNode.mainContainerNode.updateEnableAdjacentFilterLoading(false)
        
        self.dismissAllUndoControllers()
        
        self.featuredFiltersDisposable.set(nil)
    }
    
    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        
        if self.dismissSearchOnDisappear {
            self.dismissSearchOnDisappear = false
            self.deactivateSearch(animated: false)
        }
        
        self.chatListDisplayNode.clearHighlightAnimated(true)
        
        self.sharedOpenStoryProgressDisposable.set(nil)
        
        if let storyPeerListView = self.chatListHeaderView()?.storyPeerListView() {
            storyPeerListView.cancelLoadingItem()
        }
    }
    
    func updateHeaderContent() -> (primaryContent: ChatListHeaderComponent.Content?, secondaryContent: ChatListHeaderComponent.Content?) {
        var primaryContent: ChatListHeaderComponent.Content?
        if let primaryContext = self.primaryContext {
            var displayBackButton: Bool = false
            if self.previousItem != nil {
                displayBackButton = true
            }
            primaryContent = ChatListHeaderComponent.Content(
                title: self.plainTitle,
                titleComponent: primaryContext.chatTitleComponent.flatMap { AnyComponent<Empty>($0) },
                chatListTitle: primaryContext.chatListTitle,
                leftButton: primaryContext.leftButton,
                rightButtons: primaryContext.rightButtons,
                backPressed: displayBackButton ? { [weak self] in
                    guard let self else {
                        return
                    }
                    self.navigationBackPressed()
                } : nil,
                overflowInfo: chatListHeaderOverflowInfo(strings: self.presentationData.strings)
            )
        }
        var secondaryContent: ChatListHeaderComponent.Content?
        if let secondaryContext = self.secondaryContext {
            secondaryContent = ChatListHeaderComponent.Content(
                title: self.plainTitle,
                titleComponent: secondaryContext.chatTitleComponent.flatMap { AnyComponent<Empty>($0) },
                chatListTitle: secondaryContext.chatListTitle,
                leftButton: secondaryContext.leftButton,
                rightButtons: secondaryContext.rightButtons,
                backPressed: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.setInlineChatList(location: nil)
                },
                overflowInfo: chatListHeaderOverflowInfo(strings: self.presentationData.strings)
            )
        }
        
        return (primaryContent, secondaryContent)
    }
    
    override public func updateNavigationBarLayout(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.updateNavigationBarLayout(layout, transition: transition)
    }
    
    func chatListHeaderView() -> ChatListHeaderComponent.View? {
        if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
            if let componentView = navigationBarView.headerContent.view as? ChatListHeaderComponent.View {
                return componentView
            }
        }
        return nil
    }
    
    /// The source for a menu a header button opens: the glass pill the button is in, which morphs into the menu.
    func headerMenuSourceView(_ sourceView: UIView) -> UIView {
        return self.chatListHeaderView()?.navigationButtonContextContainer(sourceView: sourceView) ?? sourceView
    }
    
    private func makeCommunityViewController(communityId: EnginePeer.Id, mode: CommunityViewScreenMode = .fullscreen) -> ViewController {
        let controller = self.context.sharedContext.makeCommunityViewScreen(
            context: self.context,
            communityId: communityId,
            mode: mode
        )
        controller.navigationPresentation = .master
        return controller
    }

    private func openCommunityView(communityId: EnginePeer.Id) {
        let controller = self.makeCommunityViewController(communityId: communityId)
        self.push(controller)
    }

    public func ungroupCommunity(communityId: EnginePeer.Id) {
        self.present(textAlertController(context: self.context, title: self.presentationData.strings.ChatList_UngroupCommunity_Title, text: self.presentationData.strings.ChatList_UngroupCommunity_Text, actions: [
            TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .destructiveAction, title: self.presentationData.strings.ChatList_UngroupCommunity_Action, action: { [weak self] in
                guard let self else {
                    return
                }
                let _ = (self.context.engine.peers.toggleCommunityCollapsedInDialogs(communityId: communityId, collapsed: false)
                |> deliverOnMainQueue).startStandalone()
            })
        ]), in: .window(.root))
    }
    
    private weak var storyCameraTooltip: TooltipScreen?
    
    private var supportListIsOnScreen: Bool {
        guard let tabController = self.parent as? TabBarController else {
            return false
        }
        if let layout = self.validLayout, case .regular = layout.metrics.widthClass {
            return true
        }
        return (self.navigationController as? NavigationController)?.topViewController === tabController
    }

    private var supportHasOpenChat: Bool {
        return (self.navigationController as? NavigationController)?.viewControllers.contains(where: { $0 is ChatController }) ?? false
    }

    private var supportPendingSearchText: String?

    public func handleUnclaimedKeyPress(_ key: UIKey) -> Bool {
        guard self.context.supportContext != nil, let tabController = self.parent as? TabBarController, let navigationController = self.navigationController as? NavigationController else {
            return false
        }
        guard let text = supportTypedText(key, appending: self.isSearchActive || self.supportPendingSearchText != nil) else {
            return false
        }
        guard self.supportListIsOnScreen, !self.supportHasOpenChat, navigationController.viewControllers.last === tabController, !navigationController.displayNode.accessibilityElementsHidden, !tabController.displayNode.accessibilityElementsHidden, !navigationController.globalOverlayControllers.contains(where: { $0 is ContextController }) else {
            return false
        }
        if self.isSearchActive {
            guard let searchBarNode = self.currentTabBarSearchNode?() as? SearchBarNode else {
                return false
            }
            searchBarNode.text += text
            searchBarNode.activate()
        } else if let pendingText = self.supportPendingSearchText {
            self.supportPendingSearchText = pendingText + text
        } else if self.chatListDisplayNode.searchDisplayController == nil {
            self.supportPendingSearchText = text
            self.tabBarActivateSearch()
        } else {
            return false
        }
        return true
    }

    private func supportOpenChatHistory(steps: Int) {
        guard let supportContext = self.context.supportContext, self.supportListIsOnScreen, !self.supportHasOpenChat, supportContext.allowsHardwarePress(of: .chatHistory), let peerId = supportContext.chatHistoryTarget(steps: steps) else {
            return
        }
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer, !self.supportHasOpenChat, supportContext.chatHistoryTarget(steps: steps) == peerId else {
                return
            }
            supportContext.moveChatHistory(steps: steps)
            self.chatListDisplayNode.requestOpenPeerFromSearch?(peer, nil, false)
        })
    }

    fileprivate func openSupportAbuseBot() {
        let controller = OverlayStatusController(theme: self.presentationData.theme, type: .loading(cancelled: nil))
        self.present(controller, in: .window(.root))
        
        let context = self.context
        let navigationController = self.navigationController as? NavigationController
        let _ = (context.engine.peers.resolvePeerByName(name: "AbuseBot", referrer: nil)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            guard case let .result(peer) = result else {
                return .complete()
            }
            return .single(peer)
        }
        |> deliverOnMainQueue).startStandalone(next: { [weak controller] peer in
            controller?.dismiss()
            if let peer, let navigationController {
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
            }
        })
    }
    
    fileprivate func openStoryCamera(fromList: Bool, gesturePullOffset: CGFloat? = nil, sourceView: UIView? = nil) {
        guard !self.context.isFrozen else {
            let controller = self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context)
            self.push(controller)
            return
        }
                
        var reachedCountLimit = false
        var premiumNeeded = false
        var hasActiveCall = false
        var hasActiveGroupCall = false
        var hasLiveStream = false
        
        if let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView(), storyPeerListView.isLiveStreaming {
            hasLiveStream = true
        }
        
        let storiesCountLimit = self.context.userLimits.maxExpiringStoriesCount
        var storiesCount = 0
        if let rawStorySubscriptions = self.rawStorySubscriptions, let accountItem = rawStorySubscriptions.accountItem {
            storiesCount = accountItem.storyCount
            if accountItem.storyCount >= self.context.userLimits.maxExpiringStoriesCount {
                reachedCountLimit = true
            }
        }
        
        switch self.storyPostingAvailability {
        case .premium:
            if !self.isPremium {
                premiumNeeded = true
            }
        case .disabled:
            return
        default:
            break
        }
        
        if let callManager = self.context.sharedContext.callManager {
            if callManager.hasActiveGroupCall {
                hasActiveGroupCall = true
            } else if callManager.hasActiveCall {
                hasActiveCall = true
            }
        }
        
        if !hasLiveStream && reachedCountLimit {
            let context = self.context
            var replaceImpl: ((ViewController) -> Void)?
            let controller = PremiumLimitScreen(context: context, subject: .expiringStories, count: Int32(storiesCount), action: {
                let controller = PremiumIntroScreen(context: context, source: .stories)
                replaceImpl?(controller)
                return true
            })
            replaceImpl = { [weak controller] c in
                controller?.replace(with: c)
            }
            if let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController {
                navigationController.pushViewController(controller)
            }
            return
        }
        
        if !hasLiveStream && (premiumNeeded || hasActiveCall || hasActiveGroupCall) {
            if let storyCameraTooltip = self.storyCameraTooltip {
                self.storyCameraTooltip = nil
                storyCameraTooltip.dismiss()
            }
            if let componentView = self.chatListHeaderView() {
                var sourceFrame: CGRect?
                if fromList {
                    if let (transitionView, _) = componentView.storyPeerListView()?.transitionViewForItem(peerId: self.context.account.peerId) {
                        if storiesCount == 0 {
                            sourceFrame = transitionView.convert(transitionView.bounds, to: nil).offsetBy(dx: 18.0 - UIScreenPixel, dy: 1.0)
                        } else {
                            sourceFrame = transitionView.convert(transitionView.bounds, to: nil).offsetBy(dx: 0.0, dy: 5.0)
                        }
                    }
                } else {
                    if let rightButtonView = componentView.rightButtonViews["story"] ?? sourceView {
                        sourceFrame = rightButtonView.convert(rightButtonView.bounds, to: nil).offsetBy(dx: 5.0, dy: -8.0)
                    }
                }
                if let sourceFrame {
                    let context = self.context
                    let location = CGRect(origin: CGPoint(x: sourceFrame.midX, y: sourceFrame.maxY), size: CGSize())
                    
                    let text: String
                    if premiumNeeded {
                        text = self.presentationData.strings.StoryFeed_TooltipPremiumPostingLimited
                    } else if reachedCountLimit {
                        let valueText = self.presentationData.strings.StoryFeed_TooltipStoryLimitValue(Int32(storiesCountLimit))
                        text = self.presentationData.strings.StoryFeed_TooltipStoryLimit(valueText).string
                    } else if hasActiveCall {
                        text = self.presentationData.strings.StoryFeed_TooltipPostingDuringCall
                    } else if hasActiveGroupCall {
                        text = self.presentationData.strings.StoryFeed_TooltipPostingDuringGroupCall
                    } else {
                        text = ""
                    }
                    
                    let tooltipController = TooltipScreen(
                        context: context,
                        account: context.account,
                        sharedContext: context.sharedContext,
                        text: .markdown(text: text),
                        style: .customBlur(UIColor(rgb: 0x2a2a2a), 2.0),
                        icon: .none,
                        location: .point(location, .top),
                        shouldDismissOnTouch: { [weak self] point, containerFrame in
                            if containerFrame.contains(point), premiumNeeded {
                                let controller = context.sharedContext.makePremiumIntroController(context: context, source: .stories, forceDark: false, dismissed: nil)
                                self?.push(controller)
                                return .dismiss(consume: true)
                            } else {
                                return .dismiss(consume: false)
                            }
                        }
                    )
                    self.storyCameraTooltip = tooltipController
                    self.present(tooltipController, in: .window(.root))
                }
            }
            return
        }
   
        var cameraTransitionIn: StoryCameraTransitionIn?
        if let componentView = self.chatListHeaderView() {
            if fromList {
                if let (transitionView, _) = componentView.storyPeerListView()?.transitionViewForItem(peerId: self.context.account.peerId) {
                    cameraTransitionIn = StoryCameraTransitionIn(
                        sourceView: transitionView,
                        sourceRect: gesturePullOffset.flatMap({ transitionView.bounds.offsetBy(dx: -$0, dy: 0) }) ?? transitionView.bounds,
                        sourceCornerRadius: transitionView.bounds.height * 0.5,
                        useFillAnimation: gesturePullOffset != nil
                    )
                }
            } else {
                if let rightButtonView = componentView.rightButtonViews["story"] {
                    cameraTransitionIn = StoryCameraTransitionIn(
                        sourceView: rightButtonView,
                        sourceRect: rightButtonView.bounds,
                        sourceCornerRadius: rightButtonView.bounds.height * 0.5,
                        useFillAnimation: false
                    )
                }
            }
        }
        
        if let rootController = self.context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface {
            let coordinator = rootController.openStoryCamera(mode: .photo, customTarget: nil, resumeLiveStream: hasLiveStream, transitionIn: cameraTransitionIn, transitionedIn: {}, transitionOut: self.storyCameraTransitionOut())
            coordinator?.animateIn()
        }
    }
    
    func displayContinueLiveStream() {
        self.present(textAlertController(context: self.context, title: self.presentationData.strings.ChatList_AlertResumeLiveStreamTitle, text: self.presentationData.strings.ChatList_AlertResumeLiveStreamText, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
            }),
            TextAlertAction(type: .defaultAction, title: presentationData.strings.ChatList_AlertResumeLiveStreamAction, action: { [weak self] in
                guard let self else {
                    return
                }
                self.openStoryCamera(fromList: false)
            })
        ]), in: .window(.root))
    }
    
    public func storyCameraTransitionOut() -> (Stories.PendingTarget?, Bool) -> StoryCameraTransitionOut? {
        return { [weak self] target, isArchived in
            guard let self, let target else {
                return nil
            }
            if let componentView = self.chatListHeaderView() {
                let peerId: EnginePeer.Id?
                switch target {
                case .myStories:
                    peerId = self.context.account.peerId
                case let .peer(id):
                    peerId = id
                case .botPreview:
                    peerId = nil
                }
                
                if let peerId, let (transitionView, _) = componentView.storyPeerListView()?.transitionViewForItem(peerId: peerId) {
                    return StoryCameraTransitionOut(
                        destinationView: transitionView,
                        destinationRect: transitionView.bounds,
                        destinationCornerRadius: transitionView.bounds.height * 0.5
                    )
                }
            }
            return nil
        }
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        
        let wasInVoiceOver = self.validLayout?.inVoiceOver ?? false
        
        self.validLayout = layout
        
        self.updateLayout(layout: layout, transition: transition)
        
        if layout.inVoiceOver != wasInVoiceOver {
            self.chatListDisplayNode.scrollToTop()
        }
        
        if case .chatList = self.location, let componentView = self.chatListHeaderView() {
            componentView.storyComposeAction = { [weak self] offset in
                guard let self else {
                    return
                }
                self.openStoryCamera(fromList: true, gesturePullOffset: offset)
            }
            
            componentView.storyPeerAction = { [weak self] peer in
                guard let self else {
                    return
                }
                
                guard let peer else {
                    self.chatListDisplayNode.scrollToStories(animated: true)
                    return
                }
                
                if peer.id == self.context.account.peerId {
                    if let rawStorySubscriptions = self.rawStorySubscriptions {
                        var openCamera = false
                        if let accountItem = rawStorySubscriptions.accountItem {
                            openCamera = accountItem.storyCount == 0 && !accountItem.hasPending
                        } else {
                            openCamera = true
                        }
                        
                        if openCamera {
                            self.openStoryCamera(fromList: true)
                            return
                        }
                    }
                }
                
                self.openStories(peerId: peer.id)
            }
            
            componentView.storyContextPeerAction = { [weak self] sourceNode, gesture, peer in
                guard let self else {
                    return
                }
                
                let _ = (self.context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.NotificationSettings(id: peer.id),
                    TelegramEngine.EngineData.Item.NotificationSettings.Global(),
                    TelegramEngine.EngineData.Item.Contacts.Top()
                )
                |> deliverOnMainQueue).startStandalone(next: { [weak self] notificationSettings, globalSettings, topSearchPeers in
                    guard let self else {
                        return
                    }
                    
                    if peer.isService {
                        return
                    }
                    
                    var items: [ContextMenuItem] = []
                                    
                    if peer.id == self.context.account.peerId {
                        if self.context.supportContext == nil {
                            items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.StoryFeed_ContextAddStory, icon: { theme in
                                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
                            }, action: { [weak self] c, _ in
                                c?.dismiss(completion: {
                                    guard let self else {
                                        return
                                    }
                                
                                    self.openStoryCamera(fromList: true)
                                })
                            })))
                        }
                        
                        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.StoryFeed_ContextSavedStories, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Stories"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: {
                                guard let self else {
                                    return
                                }
                                
                                self.push(PeerInfoStoryGridScreen(context: self.context, peerId: self.context.account.peerId, scope: .saved))
                            })
                        })))
                        
                        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.StoryFeed_ContextArchivedStories, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Archive"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: {
                                guard let self else {
                                    return
                                }
                                
                                self.push(PeerInfoStoryGridScreen(context: self.context, peerId: self.context.account.peerId, scope: .archive))
                            })
                        })))
                    } else if case let .channel(channel) = peer {
                        if channel.hasPermission(.postStories) && self.context.supportContext == nil {
                            items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.StoryFeed_ContextAddStory, icon: { theme in
                                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
                            }, action: { [weak self] c, _ in
                                c?.dismiss(completion: {
                                    guard let self else {
                                        return
                                    }
                                    
                                    self.openStoryCamera(fromList: true)
                                })
                            })))
                        }
                        
                        let openTitle: String
                        let openIcon: String
                        switch channel.info {
                        case .broadcast:
                            openTitle = self.presentationData.strings.ChatList_ContextOpenChannel
                            openIcon = "Chat/Context Menu/Channels"
                        case .group:
                            openTitle = self.presentationData.strings.ChatList_ContextOpenGroup
                            openIcon = "Chat/Context Menu/Groups"
                        }
                        items.append(.action(ContextMenuActionItem(text: openTitle, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: openIcon), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: {
                                guard let self else {
                                    return
                                }
                                
                                let _ = (self.context.engine.data.get(
                                    TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)
                                )
                                |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                                    guard let self, let peer else {
                                        return
                                    }
                                    guard let navigationController = self.navigationController as? NavigationController else {
                                        return
                                    }
                                    
                                    self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer)))
                                })
                            })
                        })))
                        
                        let hideText: String
                        if self.location == .chatList(groupId: .archive) {
                            hideText = self.presentationData.strings.StoryFeed_ContextUnarchive
                        } else {
                            hideText = self.presentationData.strings.StoryFeed_ContextArchive
                        }
                        let iconName = self.location == .chatList(groupId: .archive) ? "Chat/Context Menu/Unarchive" : "Chat/Context Menu/Archive"
                        items.append(.action(ContextMenuActionItem(text: hideText, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: iconName), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] _, f in
                            f(.dismissWithoutContent)
                            
                            guard let self else {
                                return
                            }
                            let undoValue: Bool
                            if self.location == .chatList(groupId: .archive) {
                                self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: false)
                                undoValue = true
                            } else {
                                self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: true)
                                undoValue = false
                            }
                            
                            if self.location == .chatList(groupId: .archive) {
                                self.present(UndoOverlayController(presentationData: self.presentationData, content: .archivedChat(peerId: peer.id.toInt64(), title: "", text: self.presentationData.strings.StoryFeed_TooltipUnarchive(peer.compactDisplayTitle).string, undo: true), elevatedLayout: false, position: .bottom, animateInAsReplacement: false, action: { [weak self] action in
                                    if case .undo = action {
                                        if let self {
                                            self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: undoValue)
                                        }
                                    }
                                    return false
                                }), in: .current)
                            } else {
                                self.present(UndoOverlayController(presentationData: self.presentationData, content: .archivedChat(peerId: peer.id.toInt64(), title: "", text: self.presentationData.strings.StoryFeed_TooltipArchive(peer.compactDisplayTitle).string, undo: true), elevatedLayout: false, position: .bottom, animateInAsReplacement: false, action: { [weak self] action in
                                    if case .undo = action {
                                        if let self {
                                            self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: undoValue)
                                        }
                                    }
                                    return false
                                }), in: .current)
                            }
                        })))
                    } else {
                        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.StoryFeed_ContextOpenChat, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/MessageBubble"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: {
                                guard let self, let navigationController = self.navigationController as? NavigationController else {
                                    return
                                }
                                
                                self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer)))
                            })
                        })))
                        
                        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.StoryFeed_ContextOpenProfile, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/User"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: {
                                guard let self else {
                                    return
                                }
                                
                                let _ = (self.context.engine.data.get(
                                    TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)
                                )
                                |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                                    guard let self else {
                                        return
                                    }
                                    guard let peer = peer else {
                                        return
                                    }
                                    self.context.sharedContext.pushPeerInfoController(context: self.context, peer: peer, source: self, push: { [weak self] controller in
                                        (self?.navigationController as? NavigationController)?.pushViewController(controller)
                                    })
                                })
                            })
                        })))
                        
                        let isMuted = resolvedAreStoriesMuted(globalSettings: globalSettings._asGlobalNotificationSettings(), peer: peer, peerSettings: notificationSettings._asNotificationSettings(), topSearchPeers: topSearchPeers)
                        items.append(.action(ContextMenuActionItem(text: isMuted ? self.presentationData.strings.StoryFeed_ContextNotifyOn : self.presentationData.strings.StoryFeed_ContextNotifyOff, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: isMuted ? "Chat/Context Menu/Unmute" : "Chat/Context Menu/Muted"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] _, f in
                            f(.default)
                            
                            guard let self else {
                                return
                            }
                            let _ = self.context.engine.peers.togglePeerStoriesMuted(peerId: peer.id).startStandalone()
                            
                            let iconColor = UIColor.white
                            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                            if isMuted {
                                self.present(UndoOverlayController(
                                    presentationData: presentationData,
                                    content: .universal(animation: "anim_profileunmute", scale: 0.075, colors: [
                                        "Middle.Group 1.Fill 1": iconColor,
                                        "Top.Group 1.Fill 1": iconColor,
                                        "Bottom.Group 1.Fill 1": iconColor,
                                        "EXAMPLE.Group 1.Fill 1": iconColor,
                                        "Line.Group 1.Stroke 1": iconColor
                                    ], title: nil, text: presentationData.strings.StoryFeed_TooltipNotifyOn(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string, customUndoText: nil, timeout: nil),
                                    elevatedLayout: false,
                                    animateInAsReplacement: false,
                                    action: { _ in return false }
                                ), in: .current)
                            } else {
                                self.present(UndoOverlayController(
                                    presentationData: presentationData,
                                    content: .universal(animation: "anim_profilemute", scale: 0.075, colors: [
                                        "Middle.Group 1.Fill 1": iconColor,
                                        "Top.Group 1.Fill 1": iconColor,
                                        "Bottom.Group 1.Fill 1": iconColor,
                                        "EXAMPLE.Group 1.Fill 1": iconColor,
                                        "Line.Group 1.Stroke 1": iconColor
                                    ], title: nil, text: presentationData.strings.StoryFeed_TooltipNotifyOff(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string, customUndoText: nil, timeout: nil),
                                    elevatedLayout: false,
                                    animateInAsReplacement: false,
                                    action: { _ in return false }
                                ), in: .current)
                            }
                        })))
                        
                        items.append(.action(ContextMenuActionItem(text: presentationData.strings.StoryFeed_ViewAnonymously, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: self.context.isPremium ? "Chat/Context Menu/Eye" : "Chat/Context Menu/EyeLocked"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] _, a in
                            a(.default)
                            
                            guard let self else {
                                return
                            }
                            if self.context.isPremium {
                                self.requestStealthMode(openStory: { [weak self] presentTooltip in
                                    guard let self else {
                                        return
                                    }
                                    self.openStories(peerId: peer.id, completion: { storyController in
                                        presentTooltip(storyController)
                                    })
                                })
                            } else {
                                self.presentStealthModeUpgrade(action: { [weak self] in
                                    self?.presentUpgradeStoriesScreen()
                                })
                            }
                        })))
                        
                        let hideText: String
                        if self.location == .chatList(groupId: .archive) {
                            hideText = self.presentationData.strings.StoryFeed_ContextUnarchive
                        } else {
                            hideText = self.presentationData.strings.StoryFeed_ContextArchive
                        }
                        let iconName = self.location == .chatList(groupId: .archive) ? "Chat/Context Menu/Unarchive" : "Chat/Context Menu/Archive"
                        items.append(.action(ContextMenuActionItem(text: hideText, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: iconName), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] _, f in
                            f(.dismissWithoutContent)
                            
                            guard let self else {
                                return
                            }
                            let undoValue: Bool
                            if self.location == .chatList(groupId: .archive) {
                                self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: false)
                                undoValue = true
                            } else {
                                self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: true)
                                undoValue = false
                            }
                            
                            if self.location == .chatList(groupId: .archive) {
                                self.present(UndoOverlayController(presentationData: self.presentationData, content: .archivedChat(peerId: peer.id.toInt64(), title: "", text: self.presentationData.strings.StoryFeed_TooltipUnarchive(peer.compactDisplayTitle).string, undo: true), elevatedLayout: false, position: .bottom, animateInAsReplacement: false, action: { [weak self] action in
                                    if case .undo = action {
                                        if let self {
                                            self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: undoValue)
                                        }
                                    }
                                    return false
                                }), in: .current)
                            } else {
                                self.present(UndoOverlayController(presentationData: self.presentationData, content: .archivedChat(peerId: peer.id.toInt64(), title: "", text: self.presentationData.strings.StoryFeed_TooltipArchive(peer.compactDisplayTitle).string, undo: true), elevatedLayout: false, position: .bottom, animateInAsReplacement: false, action: { [weak self] action in
                                    if case .undo = action {
                                        if let self {
                                            self.context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: undoValue)
                                        }
                                    }
                                    return false
                                }), in: .current)
                            }
                        })))
                    }
                    
                    let controller = makeContextController(presentationData: self.presentationData, source: .extracted(ChatListHeaderBarContextExtractedContentSource(controller: self, sourceNode: sourceNode, sourceView: nil, keepInPlace: false)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
                    self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
                })
            }
        }
    }
    
    public func transitionViewForOwnStoryItem() -> UIView? {
        if let componentView = self.chatListHeaderView() {
            if let (transitionView, _) = componentView.storyPeerListView()?.transitionViewForItem(peerId: self.context.account.peerId) {
                return transitionView
            }
        }
        return nil
    }
    
    private(set) var storyUploadProgress: [PeerId: Float] = [:]
    private func updateStoryUploadProgress(_ progress: [PeerId: Float]) {
        self.storyUploadProgress = progress.mapValues {
            max(0.027, min(0.99, $0))
        }
        
        if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
            navigationBarView.updateStoryUploadProgress(storyUploadProgress: self.storyUploadProgress)
        }
    }
    
    public func scrollToStories(peerId: EnginePeer.Id? = nil) {
        self.chatListDisplayNode.scrollToStories(animated: false)
        
        if let peerId, let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView() {
            storyPeerListView.ensureItemVisible(peerId: peerId)
        }
    }
    
    public func scrollToStoriesAnimated() {
        self.chatListDisplayNode.scrollToStories(animated: true)
    }
    
    private func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        var tabContainerOffset: CGFloat = 0.0
        if !self.displayNavigationBar {
            tabContainerOffset += layout.navigationBarStatusBarHeight ?? 0.0
            tabContainerOffset += 44.0 + 20.0
        }

        let navigationBarHeight: CGFloat = 0.0
        
        self.chatListDisplayNode.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, visualNavigationHeight: navigationBarHeight, cleanNavigationBarHeight: navigationBarHeight, storiesInset: 0.0, transition: transition)
    }
    
    override public func navigationStackConfigurationUpdated(next: [ViewController]) {
        super.navigationStackConfigurationUpdated(next: next)
    }
    
    public func activateEdit() {
        self.editPressed()
    }
    
    public func openEmojiStatusSetup() {
        if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
            navigationBarView.openEmojiStatusSetup()
        }
    }
    
    @objc func editPressed() {
        if self.secondaryContext == nil {
            if case .chatList(.root) = self.chatListDisplayNode.effectiveContainerNode.location {
                self.effectiveContext?.leftButton = NavigationBarComponent.Button(id: "done",
                    content: .text(title: self.presentationData.strings.Common_Done, isBold: true),
                    action: { [weak self] _ in
                        self?.donePressed()
                    }
                )
                (self.navigationController as? NavigationController)?.updateMasterDetailsBlackout(.details, transition: .animated(duration: 0.5, curve: .spring))
            } else {
                self.effectiveContext?.rightButton = NavigationBarComponent.Button(id: "done",
                    content: .text(title: self.presentationData.strings.Common_Done, isBold: true),
                    action: { [weak self] _ in
                        self?.donePressed()
                    }
                )
                (self.navigationController as? NavigationController)?.updateMasterDetailsBlackout(.master, transition: .animated(duration: 0.5, curve: .spring))
            }
        }
        
        //TODO:update search enabled
        //self.searchContentNode?.setIsEnabled(false, animated: true)
        
        self.chatListDisplayNode.didBeginSelectingChatsWhileEditing = false
        self.chatListDisplayNode.effectiveContainerNode.updateState { state in
            var state = state
            state.editing = true
            state.peerIdWithRevealedOptions = nil
            return state
        }
        self.chatListDisplayNode.isEditing = true
        if let layout = self.validLayout {
            self.updateLayout(layout: layout, transition: .animated(duration: 0.2, curve: .easeInOut))
        }
    }
    
    @objc fileprivate func donePressed() {
        let skipLayoutUpdate = self.reorderingDonePressed()
        
        (self.navigationController as? NavigationController)?.updateMasterDetailsBlackout(nil, transition: .animated(duration: 0.4, curve: .spring))
        
        //TODO:update search enabled
        //self.searchContentNode?.setIsEnabled(true, animated: true)
        
        self.chatListDisplayNode.didBeginSelectingChatsWhileEditing = false
        self.chatListDisplayNode.effectiveContainerNode.updateState { state in
            var state = state
            state.editing = false
            state.peerIdWithRevealedOptions = nil
            state.selectedPeerIds.removeAll()
            state.selectedThreadIds.removeAll()
            return state
        }
        self.chatListDisplayNode.isEditing = false
        
        if !skipLayoutUpdate {
            if let layout = self.validLayout {
                self.updateLayout(layout: layout, transition: .animated(duration: 0.2, curve: .easeInOut))
            }
        }
    }
    
    private var skipTabContainerUpdate = false
    fileprivate func reorderingDonePressed() -> Bool {
        guard let defaultFilters = self.tabContainerData else {
            return false
        }
        self.skipTabContainerUpdate = true
        let defaultFilterIds = defaultFilters.0.compactMap { entry -> Int32? in
            switch entry {
            case .all:
                return 0
            case let .filter(id, _, _):
                return id
            }
        }
        let _ = defaultFilterIds
        
        var reorderedFilterIdsValue: [Int32]?
        if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View, let headerPanelsView = navigationBarView.headerPanels as? HeaderPanelContainerComponent.View, let tabsView = headerPanelsView.tabs as? HorizontalTabsComponent.View, let reorderedItemIds = tabsView.reorderedItemIds {
            reorderedFilterIdsValue = reorderedItemIds.compactMap { item -> Int32? in
                guard let value = item.base as? Int32 else {
                    return nil
                }
                if value == Int32.min {
                    return 0
                }
                return value
            }
        }
        
        if let reorderedFilterIdsValue, let tabContainerData = self.tabContainerData {
            var entries: [ChatListFilterTabEntry] = []
            for id in reorderedFilterIdsValue {
                let mappedId: ChatListFilterTabEntryId
                if id == 0 {
                    mappedId = .all
                } else {
                    mappedId = .filter(id)
                }
                if let entry = tabContainerData.0.first(where: { $0.id == mappedId }) {
                    entries.append(entry)
                }
            }
            self.tabContainerData?.0 = entries
        }
        
        let completion = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.skipTabContainerUpdate = false
            strongSelf.chatListDisplayNode.isReorderingFilters = false
            strongSelf.isReorderingTabsValue.set(false)
            (strongSelf.parent as? TabBarController)?.updateIsTabBarEnabled(true, transition: .animated(duration: 0.2, curve: .easeInOut))
            
            //TODO:update search enabled
            //strongSelf.searchContentNode?.setIsEnabled(true, animated: true)
            
            if let layout = strongSelf.validLayout {
                strongSelf.updateLayout(layout: layout, transition: .animated(duration: 0.2, curve: .easeInOut))
            }
        }
        if let reorderedFilterIds = reorderedFilterIdsValue {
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
            |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.reloadFilters(firstUpdate: {
                   completion()
                })
            })
        } else {
            completion()
        }
        return true
    }
    
    private func supportAddPreviewShortcuts(contextController: ContextController, peerId: EnginePeer.Id, peer: EnginePeer?) {
        guard self.context.supportContext != nil, !self.previewing else {
            return
        }
        self.view.window?.endEditing(true)
        contextController.returnKeyAction = { [weak self, weak contextController] in
            guard let self, let contextController, let peer, self.context.supportContext?.allowsHardwarePress(of: .composerReturn) == true else {
                return
            }
            contextController.additionalKeyShortcuts = []
            contextController.returnKeyAction = nil
            contextController.dismissWithoutContent()
            self.chatListDisplayNode.mainContainerNode.peerSelected?(peer, nil, true, true, nil)
        }
        guard let supportContext = self.context.supportContext else {
            return
        }
        contextController.additionalKeyShortcuts = supportKeyShortcuts(combos: supportContext.shortcutCombos(.previousChat), title: nil, wantsPriorityOverText: true, perform: { [weak self, weak contextController] in
            if let self, let contextController {
                self.supportMovePreview(contextController: contextController, peerId: peerId, downward: false)
            }
        }) + supportKeyShortcuts(combos: supportContext.shortcutCombos(.nextChat), title: nil, wantsPriorityOverText: true, perform: { [weak self, weak contextController] in
            if let self, let contextController {
                self.supportMovePreview(contextController: contextController, peerId: peerId, downward: true)
            }
        })
    }
    
    public func supportSelectSearchResult(downward: Bool) -> Bool {
        guard self.context.supportContext != nil else {
            return false
        }
        return self.chatListDisplayNode.supportWalkSearchResults(downward: downward)
    }

    public func supportRevealChat(peerId: EnginePeer.Id) {
        guard self.context.supportContext != nil, self.isNodeLoaded, !self.isSearchActive else {
            return
        }
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToChatIfOutsideSafeZone(peerId: peerId)
    }

    private func supportMovePreview(contextController: ContextController, peerId: EnginePeer.Id, downward: Bool) {
        if self.supportPreviewIsMoving {
            return
        }
        self.supportPreviewIsMoving = true
        let accountPeerId = self.context.account.peerId
        let listNode = self.chatListDisplayNode.mainContainerNode.currentItemNode
        let _ = (self.context.engine.messages.supportChatListNeighbour(peerId: peerId, chatListFilterId: listNode.chatListFilter?.id, downward: downward, getFilterPredicate: { data in
            return chatListFilterPredicate(filter: data, accountPeerId: accountPeerId)
        })
        |> deliverOnMainQueue).startStandalone(next: { [weak self, weak contextController, weak listNode] peer in
            guard let self else {
                return
            }
            self.supportPreviewIsMoving = false
            guard let contextController, let listNode, let peer else {
                return
            }
            listNode.scrollToChatIfOutsideSafeZone(peerId: peer.id)
            var rowNode: ChatListItemNode?
            listNode.forEachItemNode { itemNode in
                if let itemNode = itemNode as? ChatListItemNode, case .peer(id: peer.id) = itemNode.item?.content.chatLocation {
                    rowNode = itemNode
                }
            }
            guard let rowNode else {
                return
            }
            contextController.additionalKeyShortcuts = []
            contextController.returnKeyAction = nil
            contextController.dismissWithoutContent()
            rowNode.supportActivatePreview()
        })
    }
    
    public func resetForumStackIfOpen() {
        if self.secondaryContext != nil {
            self.setInlineChatList(location: nil, animated: false)
        }
    }
    
    public func setInlineChatList(location: ChatListControllerLocation?, animated: Bool = true) {
        if let location {
            let inlineNode = self.chatListDisplayNode.makeInlineChatList(location: location)
            let pendingSecondaryContext = ChatListLocationContext(
                context: self.context,
                location: location,
                parentController: self,
                hideNetworkActivityStatus: false,
                containerNode: inlineNode,
                isReorderingTabs: .single(false),
                storyPostingAvailable: .single(false)
            )
            
            self.pendingSecondaryContext = pendingSecondaryContext
            let _ = (pendingSecondaryContext.ready.get()
            |> filter { $0 }
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self, weak pendingSecondaryContext] _ in
                guard let self, let pendingSecondaryContext = pendingSecondaryContext, self.pendingSecondaryContext === pendingSecondaryContext else {
                    return
                }
                
                if self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.editing {
                    self.donePressed()
                }
                
                self.secondaryContext = pendingSecondaryContext
                self.setToolbar(pendingSecondaryContext.toolbar, transition: animated ? .animated(duration: 0.5, curve: .spring) : .immediate)
                self.chatListDisplayNode.setInlineChatList(inlineStackContainerNode: inlineNode)
                self.updateNavigationMetadata()
            })
        } else {
            if self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.editing {
                self.donePressed()
            }
            
            self.secondaryContext = nil
            self.setToolbar(self.primaryContext?.toolbar, transition: animated ? .animated(duration: 0.5, curve: .spring) : .immediate)
            self.chatListDisplayNode.setInlineChatList(inlineStackContainerNode: nil)
            self.updateNavigationMetadata()
        }
    }
    
    private func navigationBackPressed() {
        self.dismiss()
    }
    
    public static func openMoreMenu(context: AccountContext, peerId: EnginePeer.Id, sourceController: ViewController, isViewingAsTopics: Bool, sourceView: UIView, gesture: ContextGesture?) {
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [sourceController] peer in
            guard case let .channel(channel) = peer else {
                return
            }
            
            let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
            
            var items: [ContextMenuItem] = []
            
            items.append(.action(ContextMenuActionItem(text: strings.Chat_ContextViewAsTopics, icon: { theme in
                if !isViewingAsTopics {
                    return UIImage()
                }
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
            }, action: { [weak sourceController] _, a in
                a(.default)
                
                guard let sourceController = sourceController, let navigationController = sourceController.navigationController as? NavigationController else {
                    return
                }
                
                if let targetController = navigationController.viewControllers.first(where: { controller in
                    var checkController = controller
                    if let tabBarController = checkController as? TabBarController {
                        if let currentController = tabBarController.currentController {
                            checkController = currentController
                        } else {
                            return false
                        }
                    }
                    if let controller = checkController as? ChatListController {
                        if controller.inlineChatListLocation == .forum(peerId: peerId) {
                            return true
                        }
                    }
                    return false
                }) {
                    let _ = navigationController.popToViewController(targetController, animated: true)
                } else {
                    let chatController = context.sharedContext.makeChatListController(context: context, location: .forum(peerId: peerId), controlsHistoryPreload: false, hideNetworkActivityStatus: false, previewing: false, enableDebugActions: false, isSideList: false)
                    navigationController.replaceController(sourceController, with: chatController, animated: false)
                }
                
                let _ = context.engine.peers.updateForumViewAsMessages(peerId: peerId, value: false).startStandalone()
            })))
            items.append(.action(ContextMenuActionItem(text: strings.Chat_ContextViewAsMessages, icon: { theme in
                if isViewingAsTopics {
                    return UIImage()
                }
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
            }, action: { [weak sourceController] _, a in
                a(.default)

                guard let sourceController = sourceController, let navigationController = sourceController.navigationController as? NavigationController else {
                    return
                }
                
                let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                
                if let sourceController = sourceController as? ChatListController, case .forum(peerId) = sourceController.location {
                    navigationController.replaceController(sourceController, with: chatController, animated: false)
                } else {
                    let _ = (chatController.ready.get()
                    |> filter { $0 }
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { [weak sourceController] _ in
                        guard let sourceController = sourceController as? ChatListController else {
                            return
                        }
                        if sourceController.inlineChatListLocation == .forum(peerId: peerId) {
                            sourceController.setInlineChatList(location: nil, animated: false)
                        }
                    })
                    navigationController.pushViewController(chatController, animated: false)
                }
                
                let _ = context.engine.peers.updateForumViewAsMessages(peerId: peerId, value: true).startStandalone()
            })))
            items.append(.separator)
            
            items.append(.action(ContextMenuActionItem(text: strings.GroupInfo_Title, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Groups"), color: theme.contextMenu.primaryColor)
            }, action: { [weak sourceController] _, f in
                f(.default)
                
                let _ = (context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                )
                |> deliverOnMainQueue).startStandalone(next: { peer in
                    guard let sourceController = sourceController, let peer = peer else {
                        return
                    }
                    Task { @MainActor [weak sourceController] in
                        context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: sourceController, push: { controller in
                            (sourceController?.navigationController as? NavigationController)?.pushViewController(controller)
                        })
                    }
                })
            })))
            
            if channel.hasPermission(.inviteMembers) {
                items.append(.action(ContextMenuActionItem(text: strings.GroupInfo_AddParticipant, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/AddUser"), color: theme.contextMenu.primaryColor)
                }, action: { [weak sourceController] _, f in
                    f(.default)
                    
                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        guard let sourceController = sourceController, let peer = peer else {
                            return
                        }
                        let selectAddMemberDisposable = MetaDisposable()
                        let addMemberDisposable = MetaDisposable()
                        context.sharedContext.openAddPeerMembers(context: context, updatedPresentationData: nil, parentController: sourceController, groupPeer: peer, selectAddMemberDisposable: selectAddMemberDisposable, addMemberDisposable: addMemberDisposable)
                    })
                })))
            }
            
            var needsSeparatorForCreateTopic = true
            if let sourceController = sourceController as? ChatController {
                items.append(.separator)
                items.append(.action(ContextMenuActionItem(text: strings.Conversation_Search, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Search"), color: theme.contextMenu.primaryColor)
                }, action: { [weak sourceController] action in
                    action.dismissWithResult(.default)
                    
                    sourceController?.beginMessageSearch("")
                })))
                needsSeparatorForCreateTopic = false
            }
            if channel.hasPermission(.createTopics) {
                if needsSeparatorForCreateTopic {
                    items.append(.separator)
                }
                
                items.append(.action(ContextMenuActionItem(text: strings.Chat_CreateTopic, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
                }, action: { action in
                    action.dismissWithResult(.default)
                    
                    let controller = ForumCreateTopicScreen(context: context, peerId: peerId, mode: .create)
                    controller.navigationPresentation = .modal
                    
                    controller.completion = { [weak controller] title, fileId, iconColor, _ in
                        controller?.isInProgress = true
                        controller?.view.endEditing(true)
                        
                        let _ = (context.engine.peers.createForumChannelTopic(id: peerId, title: title, iconColor: iconColor, iconFileId: fileId)
                        |> deliverOnMainQueue).startStandalone(next: { topicId in
                            if let navigationController = (sourceController.navigationController as? NavigationController) {
                                let _ = context.sharedContext.navigateToForumThread(context: context, peerId: peerId, threadId: topicId, messageId: nil, navigationController: navigationController, activateInput: .text, scrollToEndIfExists: false, keepStack: .never, animated: true).startStandalone()
                            }
                        }, error: { _ in
                            controller?.isInProgress = false
                        })
                    }
                    sourceController.push(controller)
                })))
            }

            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let contextController = makeContextController(presentationData: presentationData, source: .reference(HeaderContextReferenceContentSource(controller: sourceController, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            sourceController.presentInGlobalOverlay(contextController)
        })
    }
    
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

            let contextController = makeContextController(presentationData: presentationData, source: .reference(HeaderContextReferenceContentSource(controller: self, sourceView: self.headerMenuSourceView(sourceView))), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            self.presentInGlobalOverlay(contextController)
        })
    }
    
    /// iPhone Duo: the side column's "…" menu, the buttons that did not fit; each runs its own action
    /// from the "…" button.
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
        let contextController = makeContextController(presentationData: presentationData, source: .reference(HeaderContextReferenceContentSource(controller: self, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(menuItems))), gesture: nil)
        self.presentInGlobalOverlay(contextController)
    }
    
    private var initializedFilters = false
    private func reloadFilters(firstUpdate: (() -> Void)? = nil) {
        let filterItems = chatListFilterItems(context: self.context)
        var notifiedFirstUpdate = false
        self.filterDisposable.set((combineLatest(queue: .mainQueue(),
            filterItems,
            self.context.account.postbox.peerView(id: self.context.account.peerId),
            self.context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false))
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] countAndFilterItems, peerView, limits in
            guard let strongSelf = self else {
                return
            }
            
            let isPremium = peerView.peers[peerView.peerId]?.isPremium
            strongSelf.isPremium = isPremium ?? false
            
            let (_, items) = countAndFilterItems
            var filterItems: [ChatListFilterTabEntry] = []
            
            for (filter, unreadCount, hasUnmutedUnread) in items {
                switch filter {
                    case .allChats:
                        if let isPremium = isPremium, !isPremium && filterItems.count > 0 {
                            filterItems.insert(.all(unreadCount: 0), at: 0)
                        } else {
                            filterItems.append(.all(unreadCount: 0))
                        }
                    case let .filter(id, title, _, _):
                        filterItems.append(.filter(id: id, text: title, unread: ChatListFilterTabEntryUnreadCount(value: unreadCount, hasUnmuted: hasUnmutedUnread)))
                }
            }
            
            var resolvedItems = filterItems
            if case .chatList(.root) = strongSelf.location {
            } else {
                resolvedItems = []
            }
            
            let firstItem = countAndFilterItems.1.first?.0 ?? .allChats
            let firstItemEntryId: ChatListFilterTabEntryId
            switch firstItem {
                case .allChats:
                    firstItemEntryId = .all
                case let .filter(id, _, _, _):
                    firstItemEntryId = .filter(id)
            }
            
            var selectedEntryId = !strongSelf.initializedFilters ? firstItemEntryId : strongSelf.chatListDisplayNode.mainContainerNode.currentItemFilter
            var resetCurrentEntry = false
            if !resolvedItems.contains(where: { $0.id == selectedEntryId }) {
                resetCurrentEntry = true
                if let tabContainerData = strongSelf.tabContainerData {
                    var found = false
                    if let index = tabContainerData.0.firstIndex(where: { $0.id == selectedEntryId }) {
                        for i in (0 ..< index - 1).reversed() {
                            if resolvedItems.contains(where: { $0.id == tabContainerData.0[i].id }) {
                                selectedEntryId = tabContainerData.0[i].id
                                found = true
                                break
                            }
                        }
                    }
                    if !found {
                        selectedEntryId = .all
                    }
                } else {
                    selectedEntryId = .all
                }
            }
            let filtersLimit = isPremium == false ? limits.maxFoldersCount : nil
            strongSelf.tabContainerData = (resolvedItems, false, filtersLimit)
            var availableFilters: [ChatListContainerNodeFilter] = []
            var hasAllChats = false
            for item in items {
                switch item.0 {
                    case .allChats:
                        hasAllChats = true
                        if let isPremium = isPremium, !isPremium && availableFilters.count > 0 {
                            availableFilters.insert(.all, at: 0)
                        } else {
                            availableFilters.append(.all)
                        }
                    case .filter:
                        availableFilters.append(.filter(item.0))
                }
            }
            if !hasAllChats {
                availableFilters.insert(.all, at: 0)
            }
            strongSelf.chatListDisplayNode.mainContainerNode.updateAvailableFilters(availableFilters, limit: filtersLimit)
            
            if isPremium == nil && items.isEmpty {
                strongSelf.mainReady.set(strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.ready)
            } else if !strongSelf.initializedFilters {
                if selectedEntryId != strongSelf.chatListDisplayNode.mainContainerNode.currentItemFilter {
                    strongSelf.chatListDisplayNode.mainContainerNode.switchToFilter(id: selectedEntryId, animated: false, completion: { [weak self] in
                        if let strongSelf = self {
                            strongSelf.mainReady.set(strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.ready)
                        }
                    })
                } else {
                    strongSelf.mainReady.set(strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.ready)
                }
                strongSelf.initializedFilters = true
            }
            
            let animated = strongSelf.didSetupTabs
            strongSelf.didSetupTabs = true
            
            if let layout = strongSelf.validLayout {
                let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate
                strongSelf.containerLayoutUpdated(layout, transition: transition)
                (strongSelf.parent as? TabBarController)?.updateLayout(transition: transition)
            }
            
            if !notifiedFirstUpdate {
                notifiedFirstUpdate = true
                firstUpdate?()
            }
            
            if resetCurrentEntry {
                strongSelf.selectTab(id: selectedEntryId, switchToChatsIfNeeded: false)
            }
        }))
    }
    
    /// Turns the temporary "Show Unread" mode on or off; turning it on from a tab's menu also switches to that tab.
    func setIsUnreadOnly(_ value: Bool, switchingTo id: ChatListFilterTabEntryId? = nil) {
        let containerNode = self.chatListDisplayNode.mainContainerNode
        if containerNode.isUnreadOnly == value {
            return
        }
        containerNode.setIsUnreadOnly(value)
        if let id, id != containerNode.currentItemFilter {
            self.selectTab(id: id)
        }
        self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
    }
    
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
        
        let _ = (self.context.engine.peers.currentChatListFilters()
        |> deliverOnMainQueue).startStandalone(next: { [weak self] filters in
            guard let strongSelf = self else {
                return
            }
            let updatedFilter: ChatListFilter?
            switch id {
            case .all:
                updatedFilter = nil
            case let .filter(id):
                var found = false
                var foundValue: ChatListFilter?
                for filter in filters {
                    if filter.id == id {
                        foundValue = filter
                        found = true
                        break
                    }
                }
                if found {
                    updatedFilter = foundValue
                } else {
                    updatedFilter = nil
                }
            }
            if strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id == updatedFilter?.id {
                strongSelf.scrollToTop?()
            } else {
                if strongSelf.chatListDisplayNode.inlineStackContainerNode != nil {
                    strongSelf.setInlineChatList(location: nil)
                }
                strongSelf.chatListDisplayNode.mainContainerNode.switchToFilter(id: updatedFilter.flatMap { .filter($0.id) } ?? .all)
            }
        })
    }
    
    private func readAllInFilter(id: Int32) {
        for filter in self.chatListDisplayNode.mainContainerNode.availableFilters {
            if case let .filter(filter) = filter, case let .filter(filterId, _, _, _) = filter, filterId == id {
                let _ = chatListMarkAllChatsRead(context: self.context, groupId: .root, filter: filter).startStandalone()
                break
            }
        }
    }
    
    private func shareFolder(filterId: Int32, data: ChatListFilterData, title: ChatFolderTitle) {
        let presentationData = self.presentationData
        let progressSignal = Signal<Never, NoError> { [weak self] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
            self?.present(controller, in: .window(.root))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.8, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()
        
        let signal: Signal<[ExportedChatFolderLink]?, NoError> = self.context.engine.peers.getExportedChatFolderLinks(id: filterId)
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        let _ = (signal
        |> deliverOnMainQueue).start(next: { [weak self] links in
            guard let self else {
                return
            }
            
            if links == nil || links?.count == 0 {
                openCreateChatListFolderLink(context: self.context, folderId: filterId, checkIfExists: false, title: title, peerIds: data.includePeers.peers, pushController: { [weak self] c in
                    self?.push(c)
                }, presentController: { [weak self] c in
                    self?.present(c, in: .window(.root))
                }, pushPremiumController: { [weak self] c in
                    self?.push(c)
                }, completed: {
                }, linkUpdated: { _ in
                })
            } else {
                let previewScreen = ChatFolderLinkPreviewScreen(
                    context: self.context,
                    subject: .linkList(folderId: filterId, initialLinks: links ?? []),
                    contents: ChatFolderLinkContents(
                        localFilterId: filterId,
                        title: title,
                        peers: [],
                        alreadyMemberPeerIds: Set(),
                        memberCounts: [:]
                    ),
                    completion: nil
                )
                self.push(previewScreen)
            }
        })
    }
    
    public func navigateToFolder(folderId: Int32, completion: @escaping () -> Void) {
        let _ = (self.chatListDisplayNode.mainContainerNode.availableFiltersSignal
        |> filter { filters in
            return filters.contains(where: { item in
                if case let .filter(filter) = item, filter.id == folderId {
                    return true
                } else {
                    return false
                }
            })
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
            
            if self.chatListDisplayNode.inlineStackContainerNode != nil {
                self.setInlineChatList(location: nil)
            }
            if self.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id != folderId {
                self.chatListDisplayNode.mainContainerNode.switchToFilter(id: .filter(folderId), completion: {
                    completion()
                })
            } else {
                completion()
            }
        })
    }
    
    public func openStoriesFromNotification(peerId: EnginePeer.Id, storyId: Int32) {
        let presentationData = self.presentationData
        let progressSignal = Signal<Never, NoError> { [weak self] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
            self?.present(controller, in: .window(.root))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.8, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()
        
        let signal: Signal<Never, NoError> = self.context.engine.messages.peerStoriesAreReady(
            id: peerId,
            minId: storyId
        )
        |> filter { $0 }
        |> deliverOnMainQueue
        |> timeout(5.0, queue: .mainQueue(), alternate: .single(false))
        |> take(1)
        |> ignoreValues
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        
        self.sharedOpenStoryProgressDisposable.set((signal |> deliverOnMainQueue).startStrict(completed: { [weak self] in
            guard let self else {
                return
            }
            StoryContainerScreen.openPeerStoriesCustom(
                context: self.context,
                peerId: peerId,
                focusOnId: storyId,
                isHidden: false,
                singlePeer: true,
                parentController: self,
                transitionIn: {
                    return nil
                },
                transitionOut: { _ in
                    return nil
                },
                setFocusedItem: { _ in
                },
                setProgress: { [weak self] signal in
                    guard let self else {
                        return
                    }
                    self.sharedOpenStoryProgressDisposable.set(signal.startStrict())
                }
            )
        }))
    }
    
    public func openStories(peerId: EnginePeer.Id) {
        self.openStories(peerId: peerId, completion: { _ in })
    }
    
    public func openStories(peerId: EnginePeer.Id, completion: @escaping (StoryContainerScreen) -> Void = { _ in }) {
        if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
            if navigationBarView.storiesUnlocked {
                self.shouldFixStorySubscriptionOrder = true
            }
        }
        
        if peerId != self.context.account.peerId {
            if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
                if navigationBarView.storiesUnlocked {
                    if let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView() {
                        let _ = storyPeerListView
                        
                        var initialOrder: [EnginePeer.Id] = []
                        if let orderedStorySubscriptions = self.orderedStorySubscriptions {
                            if let accountItem = orderedStorySubscriptions.accountItem {
                                if accountItem.hasPending || accountItem.storyCount != 0 {
                                    initialOrder.append(self.context.account.peerId)
                                }
                            }
                            for item in orderedStorySubscriptions.items {
                                initialOrder.append(item.peer.id)
                            }
                        }
                        
                        StoryContainerScreen.openPeerStoriesCustom(
                            context: self.context,
                            peerId: peerId,
                            isHidden: self.location == .chatList(groupId: .archive),
                            initialOrder: initialOrder,
                            singlePeer: false,
                            parentController: self,
                            transitionIn: { [weak self] in
                                guard let self else {
                                    return nil
                                }
                                var transitionIn: StoryContainerScreen.TransitionIn?
                                if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
                                    if navigationBarView.storiesUnlocked {
                                        if let componentView = self.chatListHeaderView() {
                                            if let (transitionView, _) = componentView.storyPeerListView()?.transitionViewForItem(peerId: peerId) {
                                                transitionIn = StoryContainerScreen.TransitionIn(
                                                    sourceView: transitionView,
                                                    sourceRect: transitionView.bounds,
                                                    sourceCornerRadius: transitionView.bounds.height * 0.5,
                                                    sourceIsAvatar: true
                                                )
                                                
                                                Queue.mainQueue().after(0.3, { [weak self] in
                                                    guard let self else {
                                                        return
                                                    }
                                                    
                                                    self.chatListDisplayNode.mainContainerNode.currentItemNode.scroller.panGestureRecognizer.state = .cancelled
                                                })
                                            }
                                        }
                                    }
                                }
                                return transitionIn
                            },
                            transitionOut: { [weak self] peerId in
                                guard let self else {
                                    return nil
                                }
                                
                                if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
                                    if navigationBarView.storiesUnlocked {
                                        self.scrollToStories()
                                        
                                        if let componentView = self.chatListHeaderView() {
                                            if let (transitionView, transitionContentView) = componentView.storyPeerListView()?.transitionViewForItem(peerId: peerId) {
                                                return StoryContainerScreen.TransitionOut(
                                                    destinationView: transitionView,
                                                    transitionView: transitionContentView,
                                                    destinationRect: transitionView.bounds,
                                                    destinationCornerRadius: transitionView.bounds.height * 0.5,
                                                    destinationIsAvatar: true,
                                                    completed: {}
                                                )
                                            }
                                        }
                                    }
                                }
                                
                                return nil
                            },
                            setFocusedItem: { [weak self] focusedItem in
                                guard let self else {
                                    return
                                }
                                if let componentView = self.chatListHeaderView() {
                                    componentView.storyPeerListView()?.setPreviewedItem(signal: focusedItem)
                                }
                            },
                            setProgress: { [weak self] signal in
                                guard let self else {
                                    return
                                }
                                if let componentView = self.chatListHeaderView() {
                                    self.sharedOpenStoryProgressDisposable.set(nil)
                                    componentView.storyPeerListView()?.setLoadingItem(peerId: peerId, signal: signal)
                                }
                            },
                            completion: completion
                        )
                        
                        return
                    }
                }
            }
        }
        
        let storyContent = StoryContentContextImpl(context: self.context, isHidden: self.location == .chatList(groupId: .archive), focusedPeerId: peerId, singlePeer: false, fixedOrder: self.fixedStorySubscriptionOrder)
        let _ = (storyContent.state
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] storyContentState in
            guard let self else {
                return
            }
            
            if peerId == self.context.account.peerId, storyContentState.slice == nil {
                self.openStoryCamera(fromList: true)
                return
            }
            
            var transitionIn: StoryContainerScreen.TransitionIn?
            if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
                if navigationBarView.storiesUnlocked {
                    if let componentView = self.chatListHeaderView() {
                        if let (transitionView, _) = componentView.storyPeerListView()?.transitionViewForItem(peerId: peerId) {
                            transitionIn = StoryContainerScreen.TransitionIn(
                                sourceView: transitionView,
                                sourceRect: transitionView.bounds,
                                sourceCornerRadius: transitionView.bounds.height * 0.5,
                                sourceIsAvatar: true
                            )
                        }
                    }
                }
            }
            
            let storyContainerScreen = StoryContainerScreen(
                context: self.context,
                content: storyContent,
                transitionIn: transitionIn,
                transitionOut: { [weak self] peerId, _ in
                    guard let self else {
                        return nil
                    }
                    
                    if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
                        if navigationBarView.storiesUnlocked {
                            if let componentView = self.chatListHeaderView() {
                                if let (transitionView, transitionContentView) = componentView.storyPeerListView()?.transitionViewForItem(peerId: peerId) {
                                    return StoryContainerScreen.TransitionOut(
                                        destinationView: transitionView,
                                        transitionView: transitionContentView,
                                        destinationRect: transitionView.bounds,
                                        destinationCornerRadius: transitionView.bounds.height * 0.5,
                                        destinationIsAvatar: true,
                                        completed: {}
                                    )
                                }
                            }
                        }
                    }
                    
                    return nil
                }
            )
            if let componentView = self.chatListHeaderView() {
                componentView.storyPeerListView()?.setPreviewedItem(signal: storyContainerScreen.focusedItem)
            }
            self.push(storyContainerScreen)
        })
    }
    
    func askForFilterRemoval(id: Int32) {
        let apply: () -> Void = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            
            let commit: () -> Void = {
                guard let strongSelf = self else {
                    return
                }
                
                if strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id == id {
                    if strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.currentState.editing {
                        strongSelf.donePressed()
                    }
                }
                
                let _ = (strongSelf.context.engine.peers.updateChatListFiltersInteractively { filters in
                    return filters.filter({ $0.id != id })
                }).startStandalone()
            }
            
            if strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id == id {
                strongSelf.chatListDisplayNode.mainContainerNode.switchToFilter(id: .all, completion: {
                    commit()
                })
            } else {
                commit()
            }
        }
        
        let _ = (self.context.engine.peers.currentChatListFilters()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] filters in
            guard let self else {
                return
            }
            guard let filter = filters.first(where: { $0.id == id }), case let .filter(_, title, _, data) = filter else {
                return
            }
            
            if data.isShared {
                let _ = (combineLatest(
                    self.context.engine.data.get(
                        EngineDataList(data.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))),
                        EngineDataMap(data.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init(id:)))
                    ),
                    self.context.engine.peers.getExportedChatFolderLinks(id: id),
                    self.context.engine.peers.requestLeaveChatFolderSuggestions(folderId: id)
                )
                |> deliverOnMainQueue).startStandalone(next: { [weak self] peerData, links, defaultSelectedPeerIds in
                    guard let self else {
                        return
                    }
                    
                    let presentationData = self.presentationData
                    
                    let peers = peerData.0
                    
                    var memberCounts: [EnginePeer.Id: Int] = [:]
                    for (id, count) in peerData.1 {
                        if let count {
                            memberCounts[id] = count
                        }
                    }
                    
                    var hasLinks = false
                    if let links, !links.isEmpty {
                        hasLinks = true
                    }
                    
                    let confirmDeleteFolder: () -> Void = { [weak self] in
                        guard let self else {
                            return
                        }
                        
                        let filteredPeers = peers.compactMap { $0 }.filter { peer in
                            if case .channel = peer {
                                return true
                            } else {
                                return false
                            }
                        }
                        if filteredPeers.isEmpty {
                            apply()
                        } else {
                            let previewScreen = ChatFolderLinkPreviewScreen(
                                context: self.context,
                                subject: .remove(folderId: id, defaultSelectedPeerIds: defaultSelectedPeerIds),
                                contents: ChatFolderLinkContents(
                                    localFilterId: id,
                                    title: title,
                                    peers: filteredPeers,
                                    alreadyMemberPeerIds: Set(),
                                    memberCounts: memberCounts
                                ),
                                completion: { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    if self.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id == id {
                                        self.chatListDisplayNode.mainContainerNode.switchToFilter(id: .all, completion: {
                                        })
                                    }
                                }
                            )
                            self.push(previewScreen)
                        }
                    }
                    
                    if hasLinks {
                        self.present(textAlertController(context: self.context, title: presentationData.strings.ChatList_AlertDeleteFolderTitle, text: presentationData.strings.ChatList_AlertDeleteFolderText, actions: [
                            TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: {
                                confirmDeleteFolder()
                            }),
                            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                            })
                        ]), in: .window(.root))
                    } else {
                        confirmDeleteFolder()
                    }
                })
            } else {
                let alertController = textAlertController(context: context, title: self.presentationData.strings.ChatList_RemoveFolderConfirmationTitle(title.text).string, text: self.presentationData.strings.ChatList_RemoveFolderConfirmation, actions: [
                    TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {
                    }),
                    TextAlertAction(type: .destructiveAction, title: self.presentationData.strings.ChatList_RemoveFolderAction, action: {
                        apply()
                    })
                ])
                self.present(alertController, in: .window(.root))
            }
        })
    }
    
    public private(set) var isSearchActive: Bool = false

    private func updateSideListTopicIcons() {
        guard self.isSideList, case let .forum(peerId) = self.location else {
            return
        }
        self.sideListTopicIconsDisposable?.dispose()
        // The first page without a query, filter or offset is the one that carries the forum's top icons.
        self.sideListTopicIconsDisposable = (self.context.engine.messages.requestForumTopics(peerId: peerId, limit: 20)
        |> map { page -> [Int64] in
            return page.topIconEmojiIds ?? []
        }
        |> `catch` { _ -> Signal<[Int64], NoError> in
            return .single([])
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] fileIds in
            guard let self, self.sideListTopicIconFileIds != fileIds else {
                return
            }
            self.sideListTopicIconFileIds = fileIds
            self.requestLayout(transition: .animated(duration: 0.3, curve: .spring))
        })
    }

    /// A tag under the side list's search field. Closed, the search opens filtered by its icon, without the keyboard; open,
    /// the tap selects the icon, or shows all topics again if it was selected.
    func sideListTopicIconTagTapped(_ fileId: Int64) {
        if let searchContentNode = self.chatListDisplayNode.searchDisplayController?.contentNode as? ChatListSearchContainerNode {
            self.sideListSelectedTopicIconFileId = self.sideListSelectedTopicIconFileId == fileId ? nil : fileId
            searchContentNode.setTopicIconFileId(self.sideListSelectedTopicIconFileId)
            self.requestLayout(transition: .immediate)
            return
        }
        if self.isSearchActive {
            return
        }
        self.sideListSelectedTopicIconFileId = fileId
        self.activateSearch(filter: .topics, query: nil)
    }
    
    public func activateSearch(filter: ChatListSearchFilter, query: String? = nil) {
        var searchContentNode: NavigationBarSearchContentNode?
        if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
            searchContentNode = navigationBarView.searchContentNode
        }
        
        self.activateSearch(filter: filter, query: query, skipScrolling: false, searchContentNode: searchContentNode)
    }
    
    public func activateSearch(query: String? = nil) {
        var isForum = false
        if case .forum = self.location {
            isForum = true
        }
        
        let filter: ChatListSearchFilter = isForum ? .topics : .chats
        self.activateSearch(filter: filter, query: query)
    }
        
    private var previousSearchToggleTimestamp: Double?
    func activateSearch(filter: ChatListSearchFilter = .chats, query: String? = nil, skipScrolling: Bool = false, searchContentNode: NavigationBarSearchContentNode?, isFromTabBar: Bool = false) {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }

            let currentTimestamp = CACurrentMediaTime()
            if let previousSearchActivationTimestamp = self.previousSearchToggleTimestamp, currentTimestamp < previousSearchActivationTimestamp + 0.6 {
                self.supportPendingSearchText = nil
                return
            }
            self.previousSearchToggleTimestamp = currentTimestamp
            
            if let storyTooltip = self.storyTooltip {
                storyTooltip.dismiss()
            }
            
            var filter = filter
            if case .forum = self.chatListDisplayNode.effectiveContainerNode.location {
                filter = .topics
            }
            
            if self.chatListDisplayNode.searchDisplayController == nil {            
                let (_, _) = await combineLatest(self.chatListDisplayNode.mainContainerNode.currentItemNode.contentsReady |> take(1), self.context.account.postbox.tailChatListView(groupId: .root, count: 16, summaryComponents: ChatListEntrySummaryComponents()) |> take(1)).get()

                do {
                    // The chat side list searches one chat: no global tabs.
                    let displaySearchFilters = !self.isSideList
                    // A forum's search shows the forum as a token in its field: known now, it is there as the field
                    // appears, rather than popping in once the search has looked it up.
                    var forumPeer: EnginePeer?
                    if case let .forum(peerId) = self.location {
                        forumPeer = await self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)).get()
                    }
                    // Opened from a topic icon tag, the search shows its topics rather than ask for a query (the
                    // search's node takes the pending tag as it is made).
                    let focusesInput = filter != .downloads && self.sideListSelectedTopicIconFileId == nil
                    
                    if let filterContainerNodeAndActivate = await self.chatListDisplayNode.activateSearch(placeholderNode: searchContentNode?.placeholderNode, displaySearchFilters: displaySearchFilters, forumPeer: forumPeer, hasDownloads: self.hasDownloads, initialFilter: filter, navigationController: self.navigationController as? NavigationController, searchBarIsExternal: isFromTabBar) {
                        let activate = filterContainerNodeAndActivate
                        
                        activate(focusesInput)
                        
                        if let searchContentNode = self.chatListDisplayNode.searchDisplayController?.contentNode as? ChatListSearchContainerNode {
                            searchContentNode.search(filter: filter, query: query)
                        }
                    }
                    
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.4, curve: .spring)
                    self.setDisplayNavigationBar(false, transition: transition)
                    if isFromTabBar {
                        self.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: true), transition: transition)
                        if let searchBarNode = self.currentTabBarSearchNode?() as? SearchBarNode {
                            self.chatListDisplayNode.searchDisplayController?.setSearchBar(searchBarNode)
                            searchBarNode.activate()
                            if let pendingText = self.supportPendingSearchText {
                                searchBarNode.text = pendingText
                            }
                        }
                    } else {
                        (self.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: transition)
                    }
                    self.supportPendingSearchText = nil

                    self.isSearchActive = true
                    if let navigationController = self.navigationController as? NavigationController {
                        for controller in navigationController.globalOverlayControllers {
                            if let controller = controller as? VoiceChatOverlayController {
                                controller.updateVisibility()
                                break
                            }
                        }
                    }
                }
            } else if self.isSearchActive {
                if let searchContentNode = self.chatListDisplayNode.searchDisplayController?.contentNode as? ChatListSearchContainerNode {
                    searchContentNode.search(filter: filter, query: query)
                }
            }
        }
    }
    
    public func deactivateSearch(animated: Bool) {
        guard !self.displayNavigationBar else {
            return
        }
        let currentTimestamp = CACurrentMediaTime()
        if let previousSearchActivationTimestamp = self.previousSearchToggleTimestamp, currentTimestamp < previousSearchActivationTimestamp + 0.6 {
            return
        }
        self.previousSearchToggleTimestamp = currentTimestamp
        // The tags show no selection out of the search.
        self.sideListSelectedTopicIconFileId = nil
        
        var completion: (() -> Void)?
        
        var searchContentNode: NavigationBarSearchContentNode?
        if let navigationBarView = self.chatListDisplayNode.navigationBarView.view as? ChatListNavigationBar.View {
            searchContentNode = navigationBarView.searchContentNode
        }
        
        if let searchContentNode {
            let previousFrame = searchContentNode.placeholderNode.frame
            if case .chatList(.root) = self.location {
                searchContentNode.placeholderNode.frame = previousFrame.offsetBy(dx: 0.0, dy: 79.0)
            }
            completion = self.chatListDisplayNode.deactivateSearch(placeholderNode: searchContentNode.placeholderNode, animated: animated)
            searchContentNode.placeholderNode.frame = previousFrame
        } else {
            completion = self.chatListDisplayNode.deactivateSearch(placeholderNode: nil, animated: animated)
        }
        
        self.chatListDisplayNode.tempAllowAvatarExpansion = true
        self.requestLayout(transition: .animated(duration: 0.5, curve: .spring))
        self.chatListDisplayNode.tempAllowAvatarExpansion = false
        
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.4, curve: .spring) : .immediate
        self.setDisplayNavigationBar(true, transition: transition)
        
        completion?()
        
        if self.context.supportContext != nil {
            self.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: false), transition: transition)
        }
        (self.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: transition)
        
        self.isSearchActive = false
        if let navigationController = self.navigationController as? NavigationController {
            for controller in navigationController.globalOverlayControllers {
                if let controller = controller as? VoiceChatOverlayController {
                    controller.updateVisibility()
                    break
                }
            }
        }
    }
    
    public func activateCompose() {
        self.composePressed()
    }
    
    @objc fileprivate func composePressed() {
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
    
    public override var keyShortcuts: [KeyShortcut] {
        let strings = self.presentationData.strings
        
        let toggleSearch: () -> Void = { [weak self] in
            if let strongSelf = self {
                if strongSelf.context.supportContext != nil, strongSelf.parent is TabBarController {
                    if strongSelf.supportListIsOnScreen {
                        if strongSelf.displayNavigationBar {
                            strongSelf.tabBarActivateSearch()
                        } else {
                            strongSelf.tabBarDeactivateSearch()
                        }
                    }
                } else {
                    strongSelf.toggleSearch()
                }
            }
        }
        
        let inputShortcuts: [KeyShortcut] = [
            KeyShortcut(title: strings.KeyCommand_JumpToPreviousChat, input: UIKeyCommand.inputUpArrow, modifiers: [.alternate], action: { [weak self] in
                if let strongSelf = self, !strongSelf.supportSelectSearchResult(downward: false) {
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.previous(unread: false))
                }
            }),
            KeyShortcut(title: strings.KeyCommand_JumpToNextChat, input: UIKeyCommand.inputDownArrow, modifiers: [.alternate], action: { [weak self] in
                if let strongSelf = self, !strongSelf.supportSelectSearchResult(downward: true) {
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.next(unread: false))
                }
            }),
            KeyShortcut(title: strings.KeyCommand_JumpToPreviousUnreadChat, input: UIKeyCommand.inputUpArrow, modifiers: [.alternate, .shift], action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.previous(unread: true))
                }
            }),
            KeyShortcut(title: strings.KeyCommand_JumpToNextUnreadChat, input: UIKeyCommand.inputDownArrow, modifiers: [.alternate, .shift], action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.next(unread: true))
                }
            }),
            KeyShortcut(title: strings.KeyCommand_NewMessage, input: "N", modifiers: [.command], action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.composePressed()
                }
            }),
            KeyShortcut(title: strings.KeyCommand_LockWithPasscode, input: "L", modifiers: [.command], action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.context.sharedContext.appLockContext.lock()
                }
            }),
            KeyShortcut(title: strings.KeyCommand_Find, input: "\t", modifiers: [], action: toggleSearch),
            KeyShortcut(input: UIKeyCommand.inputEscape, modifiers: [], action: { [weak self] in
                self?.escapePressed()
            })
        ]
        
        let openTab: (Int) -> Void = { [weak self] index in
            if let strongSelf = self {
                let filters = strongSelf.chatListDisplayNode.mainContainerNode.availableFilters
                if index > filters.count - 1 {
                    return
                }
                switch filters[index] {
                    case .all:
                        strongSelf.selectTab(id: .all)
                    case let .filter(filter):
                        strongSelf.selectTab(id: .filter(filter.id))
                }
            }
        }
        
        let openChat: (Int) -> Void = { [weak self] index in
            if let strongSelf = self {
                if index == 0 {
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.peerId(strongSelf.context.account.peerId))
                } else {
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.index(index - 1))
                }
            }
        }
        
        let folderShortcuts: [KeyShortcut] = (0 ... 9).map { index in
            return KeyShortcut(input: "\(index)", modifiers: [.command], action: {
                if index == 0 {
                    openChat(0)
                } else {
                    openTab(index - 1)
                }
            })
        }
        
        let chatShortcuts: [KeyShortcut] = (0 ... 9).map { index in
            return KeyShortcut(input: "\(index)", modifiers: [.command, .alternate], action: {
                openChat(index)
            })
        }
        
        var supportShortcuts: [KeyShortcut] = []
        if let supportContext = self.context.supportContext {
            supportShortcuts.append(contentsOf: supportTemplatesReloadKeyShortcuts(context: self.context, strings: strings, present: { [weak self] controller in
                self?.present(controller, in: .window(.root))
            }))
            supportShortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.previousChat), title: nil, perform: { [weak self] in
                if let self, !self.supportSelectSearchResult(downward: false) {
                    self.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.previous(unread: false))
                }
            }))
            supportShortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.nextChat), title: nil, perform: { [weak self] in
                if let self, !self.supportSelectSearchResult(downward: true) {
                    self.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(.next(unread: false))
                }
            }))
            supportShortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.showCurrentChat), title: supportShortcutTitle(.showCurrentChat, strings: strings), perform: { [weak self] in
                self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToHighlightedChat()
            }))
            supportShortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(.openAbuseBot), title: supportShortcutTitle(.openAbuseBot, strings: strings), perform: { [weak self] in
                guard let self, self.supportListIsOnScreen, self.context.supportContext?.allowsHardwarePress(of: .openAbuseBot) == true else {
                    return
                }
                self.openSupportAbuseBot()
            }))
            if !self.supportHasOpenChat {
                for (action, steps) in [(SupportShortcutAction.previousOpenedChat, 0), (SupportShortcutAction.nextOpenedChat, 1)] {
                    supportShortcuts.append(contentsOf: supportKeyShortcuts(combos: supportContext.shortcutCombos(action), title: supportShortcutTitle(action, strings: strings), perform: { [weak self] in
                        self?.supportOpenChatHistory(steps: steps)
                    }))
                }
            }
        }

        return inputShortcuts + folderShortcuts + chatShortcuts + supportShortcuts
    }
    
    /// Escape on a hardware keyboard, when no screen in front registered its own: the screen on top closes
    /// (`chatListEscapeResolution`, shared with chat list v2). A list missing from the navigation stack only toggles its
    /// search, as before.
    private func escapePressed() {
        guard let resolution = chatListEscapeResolution(list: self, isSearchActive: !self.displayNavigationBar, hasInlineList: self.chatListDisplayNode.inlineStackContainerNode != nil) else {
            self.toggleSearch()
            return
        }
        switch resolution.action {
        case .closeScreen:
            if let controller = resolution.target {
                chatListCloseFromEscape(controller, navigationController: resolution.navigationController)
            }
        case .deactivateSearch:
            self.deactivateSearch(animated: true)
        case .leave:
            if self.chatListDisplayNode.inlineStackContainerNode != nil {
                // A forum opened in place in the list, closed as its Back does.
                self.setInlineChatList(location: nil)
            } else {
                self.navigationBackPressed()
            }
        case .activateSearch:
            self.activateSearch()
        case .none:
            break
        }
    }
    
    private func toggleSearch() {
        if self.displayNavigationBar {
            self.activateSearch()
        } else {
            self.deactivateSearch(animated: true)
        }
    }
    
    override public func toolbarActionSelected(action: ToolbarActionOption) {
        let peerIds = self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.selectedPeerIds
        let threadIds = self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.selectedThreadIds
        if case .left = action {
            let signal: Signal<Never, NoError>
            var completion: (() -> Void)?
            if !threadIds.isEmpty, case let .forum(peerId) = self.chatListDisplayNode.effectiveContainerNode.location {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first!))
                completion = { [weak self] in
                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                }
                signal = self.context.engine.messages.markForumThreadsAsRead(peerId: peerId, threadIds: Array(threadIds))
            } else if !peerIds.isEmpty {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                completion = { [weak self] in
                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                }
                signal = self.context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: Array(peerIds), setToValue: false)
            } else if case let .chatList(groupId) = self.chatListDisplayNode.effectiveContainerNode.location {
                signal = chatListMarkAllChatsRead(context: self.context, groupId: groupId, filter: self.chatListDisplayNode.effectiveContainerNode.currentItemNode.chatListFilter)
            } else {
                signal = .complete()
            }
            let _ = (signal
            |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                self?.donePressed()
                completion?()
            })
        } else if case .right = action {
            if !threadIds.isEmpty, case let .forum(peerId) = self.chatListDisplayNode.effectiveContainerNode.location {
                let alertScreen = AlertScreen(
                    context: self.context,
                    title: self.presentationData.strings.ChatList_DeleteTopicsAlert_Title(Int32(threadIds.count)),
                    text: self.presentationData.strings.ChatList_DeleteTopicsAlert_Text(Int32(threadIds.count)),
                    actions: [
                        AlertScreen.Action(title: self.presentationData.strings.Common_Cancel),
                        AlertScreen.Action(title: self.presentationData.strings.Common_Delete, type: .defaultDestructive, action: { [weak self] in
                            guard let strongSelf = self else {
                                return
                            }
                    
                            strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first))
                            strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                var state = state
                                for threadId in threadIds {
                                    state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                                }
                                return state
                            })
                    
                            let text = strongSelf.presentationData.strings.ChatList_DeletedThreads(Int32(threadIds.count))
                    
                            strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: text), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                                guard let strongSelf = self else {
                                    return false
                                }
                                if value == .commit {
                                    let presentationData = strongSelf.presentationData
                                    let progressSignal = Signal<Never, NoError> { subscriber in
                                        let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                                        self?.present(controller, in: .window(.root))
                                        return ActionDisposable { [weak controller] in
                                            Queue.mainQueue().async() {
                                                controller?.dismiss()
                                            }
                                        }
                                    }
                                    |> runOn(Queue.mainQueue())
                                    |> delay(0.8, queue: Queue.mainQueue())
                                    let progressDisposable = progressSignal.start()
                            
                                    let signal: Signal<Never, NoError> = strongSelf.context.engine.peers.removeForumChannelThreads(id: peerId, threadIds: Array(threadIds))
                                    |> afterDisposed {
                                        Queue.mainQueue().async {
                                            progressDisposable.dispose()
                                        }
                                    }
                                    let _ = (signal
                                    |> deliverOnMainQueue).start()
                            
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for threadId in threadIds {
                                            state.selectedThreadIds.remove(threadId)
                                        }
                                        return state
                                    })
                            
                                    return true
                                } else if value == .undo {
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first))
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for threadId in threadIds {
                                            state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                                        }
                                        return state
                                    })
                                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first))
                                    return true
                                }
                                return false
                            }), in: .current)
                    
                            strongSelf.donePressed()
                        })
                    ]
                )
                self.present(alertScreen, in: .window(.root))
            } else if !peerIds.isEmpty {
                let _ = (self.context.engine.data.get(
                    EngineDataList(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))
                )
                |> deliverOnMainQueue).start(next: { [weak self] peers in
                    guard let self else {
                        return
                    }
                    
                    var havePrivateChats = false
                    var haveNonPrivateChats = false
                    for peer in peers {
                        if let peer {
                            switch peer {
                            case .user, .secretChat:
                                havePrivateChats = true
                            default:
                                haveNonPrivateChats = true
                            }
                        }
                    }
                    
                    var actions: [AlertScreen.Action] = []
                    if !havePrivateChats {
                        actions.append(AlertScreen.Action(title: self.presentationData.strings.Common_Cancel))
                    }
                    if havePrivateChats {
                        actions.append(AlertScreen.Action(title: haveNonPrivateChats ? self.presentationData.strings.ChatList_DeleteForAllWhenPossible : self.presentationData.strings.ChatList_DeleteForAll, type: .destructive, action: { [weak self] in
                            guard let strongSelf = self else {
                                return
                            }
                            
                            strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                var state = state
                                for peerId in peerIds {
                                    state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                                }
                                return state
                            })
                            
                            let text = strongSelf.presentationData.strings.ChatList_DeletedChats(Int32(peerIds.count))
                            
                            strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: text), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                                guard let strongSelf = self else {
                                    return false
                                }
                                if value == .commit {
                                    let presentationData = strongSelf.presentationData
                                    let progressSignal = Signal<Never, NoError> { subscriber in
                                        let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                                        self?.present(controller, in: .window(.root))
                                        return ActionDisposable { [weak controller] in
                                            Queue.mainQueue().async() {
                                                controller?.dismiss()
                                            }
                                        }
                                    }
                                    |> runOn(Queue.mainQueue())
                                    |> delay(0.8, queue: Queue.mainQueue())
                                    let progressDisposable = progressSignal.start()
                                    
                                    let signal: Signal<Never, NoError> = strongSelf.context.engine.peers.removePeerChats(peerIds: Array(peerIds), deleteGloballyIfPossible: true)
                                    |> afterDisposed {
                                        Queue.mainQueue().async {
                                            progressDisposable.dispose()
                                        }
                                    }
                                    let _ = (signal
                                             |> deliverOnMainQueue).start()
                                    
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for peerId in peerIds {
                                            state.selectedPeerIds.remove(peerId)
                                        }
                                        return state
                                    })
                                    
                                    return true
                                } else if value == .undo {
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for peerId in peerIds {
                                            state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                                        }
                                        return state
                                    })
                                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                    return true
                                }
                                return false
                            }), in: .current)
                            
                            strongSelf.donePressed()
                        }))
                    }
                    actions.append(AlertScreen.Action(title: havePrivateChats ? self.presentationData.strings.ChatList_DeleteForMe : self.presentationData.strings.Common_Delete, type: havePrivateChats ? .destructive : .defaultDestructive, action: { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        
                        strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                            var state = state
                            for peerId in peerIds {
                                state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                            }
                            return state
                        })
                        
                        let text = strongSelf.presentationData.strings.ChatList_DeletedChats(Int32(peerIds.count))
                        
                        strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: text), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                            guard let strongSelf = self else {
                                return false
                            }
                            if value == .commit {
                                let presentationData = strongSelf.presentationData
                                let progressSignal = Signal<Never, NoError> { subscriber in
                                    let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                                    self?.present(controller, in: .window(.root))
                                    return ActionDisposable { [weak controller] in
                                        Queue.mainQueue().async() {
                                            controller?.dismiss()
                                        }
                                    }
                                }
                                |> runOn(Queue.mainQueue())
                                |> delay(0.8, queue: Queue.mainQueue())
                                let progressDisposable = progressSignal.start()
                                
                                let signal: Signal<Never, NoError> = strongSelf.context.engine.peers.removePeerChats(peerIds: Array(peerIds))
                                |> afterDisposed {
                                    Queue.mainQueue().async {
                                        progressDisposable.dispose()
                                    }
                                }
                                let _ = (signal
                                |> deliverOnMainQueue).start()
                                
                                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                    var state = state
                                    for peerId in peerIds {
                                        state.selectedPeerIds.remove(peerId)
                                    }
                                    return state
                                })
                                
                                return true
                            } else if value == .undo {
                                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                    var state = state
                                    for peerId in peerIds {
                                        state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                                    }
                                    return state
                                })
                                self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                return true
                            }
                            return false
                        }), in: .current)
                        
                        strongSelf.donePressed()
                    }))
                    if havePrivateChats {
                        actions.append(AlertScreen.Action(title: self.presentationData.strings.Common_Cancel))
                    }
                    
                    let alertScreen = AlertScreen(
                        context: self.context,
                        configuration: AlertScreen.Configuration(actionAlignment: havePrivateChats ? .vertical : .default),
                        title: self.presentationData.strings.ChatList_DeleteChatsAlert_Title(Int32(peerIds.count)),
                        text: self.presentationData.strings.ChatList_DeleteChatsAlert_Text(Int32(peerIds.count)),
                        actions: actions
                    )
                    self.present(alertScreen, in: .window(.root))
                })
            }
        } else if case .middle = action {
            switch self.chatListDisplayNode.effectiveContainerNode.location {
            case let .chatList(groupId):
                if !peerIds.isEmpty {
                    if groupId == .root {
                        self.donePressed()
                        self.archiveChats(peerIds: Array(peerIds))
                    } else {
                        if !peerIds.isEmpty {
                            self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                            let _ = (self.context.engine.peers.updatePeersGroupIdInteractively(peerIds: Array(peerIds), groupId: .root)
                            |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                                guard let strongSelf = self else {
                                    return
                                }
                                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                                strongSelf.donePressed()
                            })
                        }
                    }
                }
            case let .forum(peerId):
                let presentationData = self.presentationData
                let progressSignal = Signal<Never, NoError> { [weak self] subscriber in
                    let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                    self?.present(controller, in: .window(.root))
                    return ActionDisposable { [weak controller] in
                        Queue.mainQueue().async() {
                            controller?.dismiss()
                        }
                    }
                }
                |> runOn(Queue.mainQueue())
                |> delay(0.8, queue: Queue.mainQueue())
                let progressDisposable = progressSignal.start()
                
                let signal: Signal<JoinChannelResult, JoinChannelError> = self.context.peerChannelMemberCategoriesContextsManager.join(engine: self.context.engine, peerId: peerId, hash: nil)
                |> afterDisposed {
                    Queue.mainQueue().async {
                        progressDisposable.dispose()
                    }
                }
                
                var didJoin = false
                self.joinForumDisposable.set((signal
                |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                    guard let self else {
                        return
                    }
                    switch result {
                    case .joined:
                        didJoin = true
                    case let .webView(webView):
                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                            guard let self, let peer else {
                                return
                            }
                            self.context.sharedContext.openJoinChatWebView(context: self.context, parentController: self, updatedPresentationData: nil, webView: webView, chatTitle: peer.compactDisplayTitle)
                        })
                    }
                }, error: { [weak self] error in
                    guard let strongSelf = self else {
                        return
                    }
                    let _ = (strongSelf.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        guard let strongSelf = self, let peer = peer else {
                            return
                        }
                        
                        let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                        
                        let text: String
                        switch error {
                        case .inviteRequestSent:
                            strongSelf.present(UndoOverlayController(presentationData: presentationData, content: .inviteRequestSent(title: presentationData.strings.Group_RequestToJoinSent, text: presentationData.strings.Group_RequestToJoinSentDescriptionGroup ), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                            return
                        case .tooMuchJoined:
                            (strongSelf.navigationController as? NavigationController)?.pushViewController(oldChannelsController(context: strongSelf.context, intent: .join, completed: { value in
                                if value {
                                    self?.toolbarActionSelected(action: .middle)
                                }
                            }))
                            return
                        case .tooMuchUsers:
                            text = presentationData.strings.Conversation_UsersTooMuchError
                        case .generic:
                            if case let .channel(channel) = peer, case .broadcast = channel.info {
                                text = presentationData.strings.Channel_ErrorAccessDenied
                            } else {
                                text = presentationData.strings.Group_ErrorAccessDenied
                            }
                        }
                        strongSelf.present(textAlertController(context: strongSelf.context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                    })
                }, completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    if !didJoin {
                        return
                    }
                    Queue.mainQueue().after(0.5) { [weak self] in
                        guard let self else {
                            return
                        }

                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                            guard let self, let peer = peer?._asPeer() else {
                                return
                            }
                            var canEditRank = false
                            if let channel = peer as? TelegramChannel, case .group = channel.info, channel.hasPermission(.editRank) {
                                canEditRank = true
                            } else if let group = peer as? TelegramGroup, !group.hasBannedPermission(.banEditRank) {
                                canEditRank = true
                            }
                            if canEditRank {
                                let context = self.context
                                let controller = UndoOverlayController(presentationData: self.presentationData, content: .actionSucceeded(title: nil, text: self.presentationData.strings.Chat_JoinedGroup_Text, cancel: self.presentationData.strings.Chat_JoinedGroup_AddTag, destructive: false), elevatedLayout: true, action: { [weak self] action in
                                    if let self, case .undo = action {
                                        let tagController = context.sharedContext.makeChatCustomRankSetupScreen(context: context, peerId: peerId, participantId: context.account.peerId, rank: nil, role: .member)
                                        self.push(tagController)
                                    }
                                    return true
                                })
                                self.present(controller, in: .current)
                            }
                        })
                    }
                }))
            case .savedMessagesChats:
                break
            }
        }
    }
    
    public func toggleArchivedFolderHiddenByDefault() {
        var updatedValue = false
        let _ = (updateChatArchiveSettings(engine: self.context.engine, { settings in
            var settings = settings
            settings.isHiddenByDefault = !settings.isHiddenByDefault
            updatedValue = settings.isHiddenByDefault
            return settings
        })
        |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.chatListDisplayNode.mainContainerNode.updateState { state in
                var state = state
                if updatedValue {
                    state.hiddenItemShouldBeTemporaryRevealed = false
                }
                state.peerIdWithRevealedOptions = nil
                return state
            }
            strongSelf.forEachController({ controller in
                if let controller = controller as? UndoOverlayController {
                    controller.dismissWithCommitActionAndReplacementAnimation()
                }
                return true
            })
            
            if updatedValue {
                strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .hidArchive(title: strongSelf.presentationData.strings.ChatList_UndoArchiveHiddenTitle, text: strongSelf.presentationData.strings.ChatList_UndoArchiveHiddenText, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
                    guard let strongSelf = self else {
                        return false
                    }
                    if value == .undo {
                        let _ = updateChatArchiveSettings(engine: strongSelf.context.engine, { settings in
                            var settings = settings
                            settings.isHiddenByDefault = false
                            return settings
                        }).startStandalone()
                        
                        return true
                    }
                    return false
                }), in: .current)
            } else {
                strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .revealedArchive(title: strongSelf.presentationData.strings.ChatList_UndoArchiveRevealedTitle, text: strongSelf.presentationData.strings.ChatList_UndoArchiveRevealedText, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false
                }), in: .current)
            }
        })
    }
    
    func hidePsa(_ id: PeerId) {
        self.chatListDisplayNode.mainContainerNode.updateState { state in
            var state = state
            state.hiddenPsaPeerId = id
            state.peerIdWithRevealedOptions = nil
            return state
        }
        
        let _ = hideAccountPromoInfoChat(account: self.context.account, peerId: id).startStandalone()
    }
    
    public func deletePeerChat(peerId: PeerId, joined: Bool) {
        switch chatListRowDeletion(location: self.location, accountPeerId: self.context.account.peerId) {
        case .peerChat:
            break
        case .savedMessagesSubChat:
            self.deleteSubChat(parentPeerId: self.context.account.peerId, peerId: peerId, isSavedMessages: true)
            return
        case let .monoforumSubChat(monoforumPeerId):
            self.deleteSubChat(parentPeerId: monoforumPeerId, peerId: peerId, isSavedMessages: false)
            return
        }

        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.RenderedPeer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self, let peer = peer, let chatPeer = peer.peers[peer.peerId], let mainPeer = peer.chatOrMonoforumMainPeer else {
                return
            }
            strongSelf.view.window?.endEditing(true)
            
            var canRemoveGlobally = false
            let limitsConfiguration = strongSelf.context.currentLimitsConfiguration.with { $0 }
            if peer.peerId.namespace == Namespaces.Peer.CloudUser && peer.peerId != strongSelf.context.account.peerId {
                if limitsConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
                    canRemoveGlobally = true
                }
            } else if peer.peerId.namespace == Namespaces.Peer.SecretChat {
                canRemoveGlobally = true
            }
            
            if case let .user(user) = chatPeer, user.botInfo == nil, canRemoveGlobally {
                strongSelf.maybeAskForPeerChatRemoval(peer: peer, joined: joined, completion: { _ in }, removed: {})
            } else {
                var actions: [AlertScreen.Action] = []
                var canClear = true
                var canStop = false
                var canRemoveGlobally = false
                
                var deleteTitle = strongSelf.presentationData.strings.Common_Delete
                var alertTitle = strongSelf.presentationData.strings.ChatList_DeleteChat
                if case let .channel(channel) = chatPeer {
                    if channel.isMonoForum {
                        canClear = false
                        canRemoveGlobally = false
                    } else {
                        if case .broadcast = channel.info {
                            canClear = false
                            deleteTitle = strongSelf.presentationData.strings.Channel_LeaveChannel
                            alertTitle = strongSelf.presentationData.strings.Channel_LeaveChannel
                        } else {
                            deleteTitle = strongSelf.presentationData.strings.Group_DeleteGroup
                            alertTitle = strongSelf.presentationData.strings.Group_DeleteGroup
                        }
                        if strongSelf.canDeletePeerGloballyAsCreator(mainPeer) {
                            canRemoveGlobally = true
                        }
                        if let addressName = channel.addressName, !addressName.isEmpty {
                            canClear = false
                        }
                    }
                } else if case .legacyGroup = chatPeer {
                    alertTitle = strongSelf.presentationData.strings.Group_DeleteGroup
                    if strongSelf.canDeletePeerGloballyAsCreator(mainPeer) {
                        canRemoveGlobally = true
                    }
                } else if case let .user(user) = chatPeer, user.botInfo != nil {
                    canStop = !user.flags.contains(.isSupport)
                    deleteTitle = strongSelf.presentationData.strings.ChatList_DeleteChat
                } else if case .secretChat = chatPeer {
                    canClear = true
                    deleteTitle = strongSelf.presentationData.strings.ChatList_DeleteChat
                }
                
                let limitsConfiguration = strongSelf.context.currentLimitsConfiguration.with { $0 }
                if case .user = chatPeer, chatPeer.id != strongSelf.context.account.peerId {
                    if limitsConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
                        canRemoveGlobally = true
                    }
                } else if case .secretChat = chatPeer {
                    canRemoveGlobally = true
                }
                
                var isGroupOrChannel = false
                switch mainPeer {
                case .legacyGroup, .channel:
                    isGroupOrChannel = true
                default:
                    break
                }
                
                let alertAction: DeleteChatPeerAction
                if canRemoveGlobally && isGroupOrChannel {
                    alertAction = .deleteAndLeave
                    
                    actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: {
                        let proceed = {
                            self?.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: false, completion: {
                            })
                        }
                        
                        let shouldCheckFutureCreator: Bool
                        if case let .channel(channel) = peer.peer, channel.flags.contains(.isCreator) {
                            shouldCheckFutureCreator = true
                        } else if case let .legacyGroup(group) = peer.peer, case .creator = group.role {
                            shouldCheckFutureCreator = true
                        } else {
                            shouldCheckFutureCreator = false
                        }
                                    
                        if let self, shouldCheckFutureCreator {
                            let _ = (self.context.engine.peers.getFutureCreatorAfterLeave(peerId: peer.peerId)
                            |> deliverOnMainQueue).start(next: { [weak self] nextCreator in
                                guard let self else {
                                    return
                                }
                                if let nextCreator, let peer = peer.peer {
                                    self.presentLeaveChatConfirmation(peer: peer, nextCreator: nextCreator, completion: { commit in
                                        if commit {
                                            proceed()
                                        }
                                    })
                                } else {
                                    proceed()
                                }
                            })
                        } else {
                            proceed()
                        }
                    }))
                    
                    let deleteForAllText: String
                    if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                        deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllSubscribers
                    } else {
                        deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllMembers
                    }
                    
                    actions.append(AlertScreen.Action(title: deleteForAllText, type: .destructive, action: {
                        guard let strongSelf = self else {
                            return
                        }
                        
                        let deleteForAllConfirmation: String
                        if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                            deleteForAllConfirmation = strongSelf.presentationData.strings.ChannelInfo_DeleteChannelConfirmation
                        } else {
                            deleteForAllConfirmation = strongSelf.presentationData.strings.ChannelInfo_DeleteGroupConfirmation
                        }
                        
                        strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationTitle, text: deleteForAllConfirmation, actions: [
                            TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                            }),
                            TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationAction, action: {
                                self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                                })
                            })
                        ], parseMarkdown: true), in: .window(.root))
                    }))
                } else {
                    alertAction = .delete
                    
                    if canStop {
                        actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.DialogList_DeleteBotConversationConfirmation, type: .destructive, action: {
                            if let strongSelf = self {
                                strongSelf.maybeAskForPeerChatRemoval(peer: peer, completion: { _ in
                                }, removed: {
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    let _ = strongSelf.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.peerId, isBlocked: true).startStandalone()
                                })
                            }
                        }))
                    }
                    
                    if canClear {
                        let beginClear: (InteractiveHistoryClearingType) -> Void = { type in
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                                var state = state
                                state.pendingClearHistoryPeerIds.insert(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                                return state
                            })
                            strongSelf.forEachController({ controller in
                                if let controller = controller as? UndoOverlayController {
                                    controller.dismissWithCommitActionAndReplacementAnimation()
                                }
                                return true
                            })
                            
                            strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: strongSelf.presentationData.strings.Undo_ChatCleared), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                                guard let strongSelf = self else {
                                    return false
                                }
                                if value == .commit {
                                    let _ = strongSelf.context.engine.messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: type).startStandalone(completed: {
                                        guard let strongSelf = self else {
                                            return
                                        }
                                        strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                                            var state = state
                                            state.pendingClearHistoryPeerIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                                            return state
                                        })
                                    })
                                    return true
                                } else if value == .undo {
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                                        var state = state
                                        state.pendingClearHistoryPeerIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                                        return state
                                    })
                                    return true
                                }
                                return false
                            }), in: .current)
                        }
                        
                        actions.append(AlertScreen.Action(title: canStop ? strongSelf.presentationData.strings.DialogList_DeleteBotClearHistory : strongSelf.presentationData.strings.DialogList_ClearHistoryConfirmation, action: {
                            guard let strongSelf = self else {
                                return
                            }
                            
                            if case .secretChat = chatPeer {
                                beginClear(.forEveryone)
                            } else {
                                if canRemoveGlobally {
                                    var clearActions: [AlertScreen.Action] = []
                                    if joined || mainPeer.isDeleted {
                                        clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Delete, type: .destructive, action: {
                                            beginClear(.forEveryone)
                                        }))
                                    } else {
                                        clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: {
                                            beginClear(.forLocalPeer)
                                        }))
                                        clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForEveryone(mainPeer.compactDisplayTitle).string, type: .destructive, action: {
                                            beginClear(.forEveryone)
                                        }))
                                    }
                                    clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Cancel))
                                    
                                    strongSelf.present(deleteChatPeerAlertScreen(context: strongSelf.context, peer: mainPeer, chatPeer: chatPeer, action: .clearHistory(canClearCache: false), actions: clearActions), in: .window(.root))
                                } else {
                                    strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationTitle, text: strongSelf.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationText, actions: [
                                        TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                                        }),
                                        TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationAction, action: {
                                            beginClear(.forLocalPeer)
                                        })
                                    ], parseMarkdown: true), in: .window(.root))
                                }
                            }
                        }))
                    }
                    
                    if case .secretChat = chatPeer {
                        actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForEveryone(mainPeer.compactDisplayTitle).string, type: .destructive, action: {
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                            })
                        }))
                    } else if !canStop {
                        actions.append(AlertScreen.Action(title: deleteTitle, type: .destructive, action: {
                            guard let strongSelf = self else {
                                return
                            }
                            
                            var isGroupOrChannel = false
                            switch mainPeer {
                            case .legacyGroup, .channel:
                                isGroupOrChannel = true
                            default:
                                break
                            }
                            
                            if canRemoveGlobally && isGroupOrChannel {
                                var leaveActions: [AlertScreen.Action] = []
                                
                                leaveActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: {
                                    self?.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: false, completion: {
                                    })
                                }))
                                
                                let deleteForAllText: String
                                if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                                    deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllSubscribers
                                } else {
                                    deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllMembers
                                }
                                
                                leaveActions.append(AlertScreen.Action(title: deleteForAllText, type: .destructive, action: {
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    
                                    let deleteForAllConfirmation: String
                                    if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                                        deleteForAllConfirmation = strongSelf.presentationData.strings.ChatList_DeleteForAllSubscribersConfirmationText
                                    } else {
                                        deleteForAllConfirmation = strongSelf.presentationData.strings.ChatList_DeleteForAllMembersConfirmationText
                                    }
                                    
                                    strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationTitle, text: deleteForAllConfirmation, actions: [
                                        TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                                        }),
                                        TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationAction, action: {
                                            self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                                            })
                                        })
                                    ], parseMarkdown: true), in: .window(.root))
                                }))
                                
                                leaveActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Cancel))
                                
                                strongSelf.present(deleteChatPeerAlertScreen(context: strongSelf.context, peer: mainPeer, chatPeer: chatPeer, action: .deleteAndLeave, title: alertTitle, actions: leaveActions), in: .window(.root))
                            } else {
                                strongSelf.maybeAskForPeerChatRemoval(peer: peer, completion: { _ in }, removed: {})
                            }
                        }))
                    }
                }
                
                actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Cancel))
                
                strongSelf.present(deleteChatPeerAlertScreen(context: strongSelf.context, peer: mainPeer, chatPeer: chatPeer, action: alertAction, title: alertTitle, actions: actions), in: .window(.root))
            }
        })
    }
    
    public func deletePeerThread(peerId: EnginePeer.Id, threadId: Int64) {
        let alertScreen = AlertScreen(
            context: self.context,
            text: self.presentationData.strings.ChatList_DeleteTopicConfirmationText,
            actions: [
                AlertScreen.Action(title: self.presentationData.strings.Common_Cancel),
                AlertScreen.Action(title: self.presentationData.strings.ChatList_DeleteTopicConfirmationAction, type: .defaultDestructive, action: { [weak self] in
                    self?.commitDeletePeerThread(peerId: peerId, threadId: threadId, completion: {})
                })
            ]
        )
        self.present(alertScreen, in: .window(.root))
    }
    
    /// The long-press menu of a row or a search hit of a sub-chat list, over a preview of the sub-chat
    /// (`parentPeerId`'s thread with `peerId`, at `messageId` for a message hit), which does not read it.
    private func openSubChatContextMenu(parentPeerId: EnginePeer.Id, peerId: EnginePeer.Id, messageId: EngineMessage.Id?, actions: Signal<[ChatListSubChatAction], NoError>, node: ASDisplayNode, gesture: ContextGesture?, location: CGPoint?) {
        let isMonoforum = parentPeerId != self.context.account.peerId
        let threadId = peerId.toInt64()
        
        let source: ContextContentSource
        if let location {
            source = .location(ChatListContextLocationContentSource(controller: self, location: location))
        } else {
            let subject: ChatControllerSubject? = messageId.flatMap { .message(id: .id($0), highlight: nil, timecode: nil, setupReply: false) }
            let chatController = self.context.sharedContext.makeChatController(context: self.context, chatLocation: .replyThread(message: ChatReplyThreadMessage(
                peerId: parentPeerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: isMonoforum, isMonoforumPost: isMonoforum, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
            )), subject: subject, botStart: nil, mode: .standard(.previewing), params: nil)
            chatController.canReadHistory.set(false)
            source = .controller(ContextControllerContentSourceImpl(controller: chatController, sourceNode: node, navigationController: self.navigationController as? NavigationController))
        }
        
        let context = self.context
        let items = actions
        |> deliverOnMainQueue
        |> map { [weak self] actions -> ContextController.Items in
            guard let self else {
                return ContextController.Items(content: .list([]))
            }
            return ContextController.Items(content: .list(chatListSubChatMenuItems(context: context, parentPeerId: parentPeerId, peerId: peerId, actions: actions, chatListController: self)))
        }
        let contextController = makeContextController(context: self.context, presentationData: self.presentationData, source: source, items: items, gesture: gesture)
        self.presentInGlobalOverlay(contextController)
    }
    
    /// Deletes a row of a sub-chat list: `peerId` is the sub-chat's peer, a sub-chat of `parentPeerId`.
    private func deleteSubChat(parentPeerId: EnginePeer.Id, peerId: EnginePeer.Id, isSavedMessages: Bool) {
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.view.window?.endEditing(true)

            let actions: [AlertScreen.Action] = [
                AlertScreen.Action(title: self.presentationData.strings.Common_Delete, type: .destructive, action: { [weak self] in
                    self?.scheduleSubChatRemoval(parentPeerId: parentPeerId, peerId: peerId, isSavedMessages: isSavedMessages)
                }),
                AlertScreen.Action(title: self.presentationData.strings.Common_Cancel)
            ]
            // A channel's direct messages lose all their messages; `.delete` would word it by the peer's own chat
            // ("leave X?" for a user writing as their channel).
            self.present(deleteChatPeerAlertScreen(context: self.context, peer: peer, chatPeer: peer, action: isSavedMessages ? .deleteSavedPeer : .clearHistory(canClearCache: false), title: self.presentationData.strings.ChatList_DeleteChat, actions: actions), in: .window(.root))
        })
    }

    private func scheduleSubChatRemoval(parentPeerId: EnginePeer.Id, peerId: EnginePeer.Id, isSavedMessages: Bool) {
        // Now, not when the toast commits: closing the side list commits it, from inside a tap that switches threads.
        self.subChatRemovalConfirmed?(parentPeerId, peerId.toInt64())
        
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitActionAndReplacementAnimation()
            }
            return true
        })

        let itemId = ChatListNodeState.ItemId(peerId: peerId, threadId: nil)
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(itemId)
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.pendingRemovalItemIds.insert(itemId)
            return state
        })
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)

        let statusText = isSavedMessages ? self.presentationData.strings.SavedMessages_SubChatDeleted : self.presentationData.strings.Undo_ChatDeleted

        self.present(UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: self.context, title: NSAttributedString(string: statusText), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
            guard let self else {
                return false
            }
            if value == .commit {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(itemId)

                let removal: Signal<Never, NoError>
                if isSavedMessages {
                    // As the Saved Messages pane of the profile deletes a sub-chat (`PeerInfoChatListPaneNode`).
                    removal = self.context.engine.messages.clearHistoryInteractively(peerId: parentPeerId, threadId: peerId.toInt64(), type: .forLocalPeer)
                    |> ignoreValues
                } else {
                    // As the chat deletes a channel's direct messages with a user (`openDeleteMonoforumPeer`).
                    removal = self.context.engine.peers.removeForumChannelThread(id: parentPeerId, threadId: peerId.toInt64())
                }
                let _ = removal.startStandalone(completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                        var state = state
                        state.pendingRemovalItemIds.remove(itemId)
                        return state
                    })
                    self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                })

                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.selectedPeerIds.remove(peerId)
                    return state
                })
                return true
            } else if value == .undo {
                self.subChatRemovalUndone?(parentPeerId, peerId.toInt64())
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(itemId)
                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.pendingRemovalItemIds.remove(itemId)
                    return state
                })
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                return true
            }
            return false
        }), in: .current)
    }

    public func selectPeerThread(peerId: EnginePeer.Id, threadId: Int64) {
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.selectedThreadIds.insert(threadId)
            return state
        })
        self.chatListDisplayNode.effectiveContainerNode.didBeginSelectingChats?()
    }
    
    private func commitDeletePeerThread(peerId: EnginePeer.Id, threadId: Int64, completion: @escaping () -> Void) {
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitActionAndReplacementAnimation()
            }
            return true
        })
        
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
            return state
        })
        
        let statusText = self.presentationData.strings.Undo_DeletedTopic
        
        self.present(UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: self.context, title: NSAttributedString(string: statusText), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
            guard let self else {
                return false
            }
            if value == .commit {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                
                let _ = self.context.engine.peers.removeForumChannelThread(id: peerId, threadId: threadId).startStandalone(completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                        var state = state
                        state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                        return state
                    })
                    self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                })
                
                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.selectedThreadIds.remove(threadId)
                    return state
                })
                
                completion()
                return true
            } else if value == .undo {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                    return state
                })
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                return true
            }
            return false
        }), in: .current)
    }
    
    private func setPeerThreadStopped(peerId: EnginePeer.Id, threadId: Int64, isStopped: Bool) {
        self.actionDisposables.add(self.context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: isStopped).startStrict())
    }
    
    private func setPeerThreadPinned(peerId: EnginePeer.Id, threadId: Int64, isPinned: Bool) {
        self.actionDisposables.add(self.context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId).startStrict())
    }
    
    private func setPeerThreadHidden(peerId: EnginePeer.Id, threadId: Int64, isHidden: Bool) {
        self.actionDisposables.add((self.context.engine.peers.setForumChannelTopicHidden(id: peerId, threadId: threadId, isHidden: isHidden)
        |> deliverOnMainQueue).startStrict(completed: { [weak self] in
            if let strongSelf = self {
                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState { state in
                    var state = state
                    state.hiddenItemShouldBeTemporaryRevealed = false
                    return state
                }
                
                if isHidden {
                    strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .hidArchive(title: strongSelf.presentationData.strings.ChatList_GeneralHidden, text: strongSelf.presentationData.strings.ChatList_GeneralHiddenInfo, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
                        guard let strongSelf = self else {
                            return false
                        }
                        if value == .undo {
                            strongSelf.setPeerThreadHidden(peerId: peerId, threadId: threadId, isHidden: false)
                            return true
                        }
                        return false
                    }), in: .current)
                } else {
                    strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .revealedArchive(title: strongSelf.presentationData.strings.ChatList_GeneralUnhidden, text: strongSelf.presentationData.strings.ChatList_GeneralUnhiddenInfo, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false
                    }), in: .current)
                }
            }
        }))
    }
    
    public func maybeAskForPeerChatRemoval(peer: EngineRenderedPeer, joined: Bool = false, deleteGloballyIfPossible: Bool = false, completion: @escaping (Bool) -> Void, removed: @escaping () -> Void) {
        guard let chatPeer = peer.peers[peer.peerId], let mainPeer = peer.chatMainPeer else {
            completion(false)
            return
        }
        var canRemoveGlobally = false
        let limitsConfiguration = self.context.currentLimitsConfiguration.with { $0 }
        if peer.peerId.namespace == Namespaces.Peer.CloudUser && peer.peerId != self.context.account.peerId {
            if limitsConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
                canRemoveGlobally = true
            }
        }
        if case let .user(user) = chatPeer, user.botInfo != nil {
            canRemoveGlobally = false
        }
        if case .secretChat = chatPeer {
            canRemoveGlobally = true
        }
        
        if deleteGloballyIfPossible && self.canDeletePeerGloballyAsCreator(mainPeer) {
            self.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                removed()
            })
            completion(true)
            return
        }
        
        if canRemoveGlobally {
            var actions: [AlertScreen.Action] = []
            if joined || mainPeer.isDeleted {
                actions.append(.init(title: self.presentationData.strings.Common_Delete, type: .defaultDestructive, action: { [weak self] in
                    self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                        removed()
                    })
                    completion(true)
                }))
            } else {
                actions.append(.init(title: self.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: { [weak self] in
                    self?.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                        removed()
                    })
                    completion(true)
                }))
                
                actions.append(.init(title: self.presentationData.strings.ChatList_DeleteForEveryone(mainPeer.compactDisplayTitle).string, type: .destructive, action: { [weak self] in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationTitle, text: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationText, actions: [
                        TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                            completion(false)
                        }),
                        TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationAction, action: {
                            self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                                removed()
                            })
                            completion(true)
                        })
                    ], parseMarkdown: true), in: .window(.root))
                }))
            }
            actions.append(.init(title: self.presentationData.strings.Common_Cancel))
            
            let title: String = self.presentationData.strings.ChatList_DeleteChat
            var text: String
            if mainPeer.id == self.context.account.peerId {
                text = self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmation
            } else if case let .legacyGroup(chatPeer) = mainPeer {
                text = self.presentationData.strings.ChatList_LeaveGroupConfirmation("**\(chatPeer.title)**").string
            } else if case let .channel(chatPeer) = mainPeer {
                text = self.presentationData.strings.ChatList_LeaveGroupConfirmation("**\(chatPeer.title)**").string
            } else if case .secretChat = chatPeer {
                text = self.presentationData.strings.ChatList_DeleteSecretChatConfirmation("**\(chatPeer.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder))**").string
            } else {
                text = self.presentationData.strings.ChatList_DeleteChatConfirmation("**\(chatPeer.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder))**").string
            }
            
            let alertScreen = AlertScreen(
                context: self.context,
                configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                content: [
                    AnyComponentWithIdentity(
                        id: "header",
                        component: AnyComponent(
                            AlertHeaderComponent(
                                component: AnyComponentWithIdentity(id: "user", component: AnyComponent(
                                    AvatarComponent(
                                        context: self.context,
                                        theme: self.presentationData.theme,
                                        peer: mainPeer
                                    )
                                ))
                            )
                        )
                    ),
                    AnyComponentWithIdentity(
                        id: "title",
                        component: AnyComponent(
                            AlertTitleComponent(title: title)
                        )
                    ),
                    AnyComponentWithIdentity(
                        id: "text",
                        component: AnyComponent(
                            AlertTextComponent(content: .plain(text))
                        )
                    )
                ],
                actions: actions
            )
            self.present(alertScreen, in: .window(.root))
        } else if peer.peerId == self.context.account.peerId {
            self.present(textAlertController(context: self.context, title: self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationTitle, text: self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationText, actions: [
                TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {
                    completion(false)
                }),
                TextAlertAction(type: .destructiveAction, title: self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationAction, action: { [weak self] in
                    self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                        removed()
                    })
                    completion(true)
                })
            ], parseMarkdown: true), in: .window(.root))
        } else {
            let proceed = {
                completion(true)
                self.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                    removed()
                })
            }
            
            let shouldCheckFutureCreator: Bool
            if case let .channel(channel) = peer.peer, channel.flags.contains(.isCreator) {
                shouldCheckFutureCreator = true
            } else if case let .legacyGroup(group) = peer.peer, case .creator = group.role {
                shouldCheckFutureCreator = true
            } else {
                shouldCheckFutureCreator = false
            }
            
            if shouldCheckFutureCreator {
                let _ = (self.context.engine.peers.getFutureCreatorAfterLeave(peerId: peer.peerId)
                |> deliverOnMainQueue).start(next: { [weak self] nextCreator in
                    guard let self else {
                        return
                    }
                    if let nextCreator, let peer = peer.peer {
                        self.presentLeaveChatConfirmation(peer: peer, nextCreator: nextCreator, completion: { commit in
                            if commit {
                                proceed()
                            } else {
                                completion(false)
                            }
                        })
                    } else {
                        proceed()
                    }
                })
            } else {
                proceed()
            }
        }
    }
    
    private func canDeletePeerGloballyAsCreator(_ peer: EnginePeer) -> Bool {
        if case let .channel(channel) = peer {
            return !channel.isMonoForum && channel.flags.contains(.isCreator) && channel.addressName == nil
        } else if case let .legacyGroup(group) = peer, case .creator = group.role {
            return true
        } else {
            return false
        }
    }
    
    public func archiveChats(peerIds: [PeerId]) {
        guard !peerIds.isEmpty else {
            return
        }
        let engine = self.context.engine
        
        let hasArchived = engine.messages.chatList(group: .archive, count: 10)
        |> take(1)
        |> map { list -> Bool in
            return !list.items.isEmpty
        }
        
        self.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds[0], threadId: nil))
        let _ = (combineLatest(
            ApplicationSpecificNotice.incrementArchiveChatTips(accountManager: self.context.sharedContext.accountManager, count: 1),
            hasArchived
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self] previousHintCount, hasArchived in
            let _ = (engine.peers.updatePeersGroupIdInteractively(peerIds: peerIds, groupId: .archive)
            |> deliverOnMainQueue).startStandalone(completed: {
                guard let strongSelf = self else {
                    return
                }
                strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
        
                for peerId in peerIds {
                    deleteSendMessageIntents(peerId: peerId)
                }
                
                let action: (UndoOverlayAction) -> Bool = { value in
                    guard let strongSelf = self else {
                        return false
                    }
                    if value == .undo {
                        strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds[0], threadId: nil))
                        let _ = (engine.peers.updatePeersGroupIdInteractively(peerIds: peerIds, groupId: .root)
                        |> deliverOnMainQueue).startStandalone(completed: {
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                        })
                        return true
                    } else {
                        return false
                    }
                }
        
                strongSelf.forEachController({ controller in
                    if let controller = controller as? UndoOverlayController {
                        controller.dismissWithCommitActionAndReplacementAnimation()
                    }
                    return true
                })
        
                var title = peerIds.count == 1 ? strongSelf.presentationData.strings.ChatList_UndoArchiveTitle : strongSelf.presentationData.strings.ChatList_UndoArchiveMultipleTitle
                let text: String
                let undo: Bool
                if hasArchived || previousHintCount != 0 {
                    text = title
                    title = ""
                    undo = true
                } else {
                    text = strongSelf.presentationData.strings.ChatList_UndoArchiveText1
                    undo = false
                }
                let controller = UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .archivedChat(peerId: peerIds[0].toInt64(), title: title, text: text, undo: undo), elevatedLayout: false, animateInAsReplacement: true, action: action)
                strongSelf.present(controller, in: .current)
                
                strongSelf.chatListDisplayNode.playArchiveAnimation()
            })
        })
    }
    
    private func schedulePeerChatRemoval(peer: EngineRenderedPeer, type: InteractiveMessagesDeletionType, deleteGloballyIfPossible: Bool, completion: @escaping () -> Void) {
        guard let chatPeer = peer.peers[peer.peerId] else {
            return
        }
        
        var deleteGloballyIfPossible = deleteGloballyIfPossible
        if case .forEveryone = type {
            deleteGloballyIfPossible = true
        }
        
        let peerId = peer.peerId
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
            return state
        })
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
        let statusText: String
        if case let .channel(channel) = chatPeer {
            if channel.isMonoForum {
                statusText = self.presentationData.strings.Undo_DeletedMonoforum
            } else if deleteGloballyIfPossible {
                if case .broadcast = channel.info {
                    statusText = self.presentationData.strings.Undo_DeletedChannel
                } else {
                    statusText = self.presentationData.strings.Undo_DeletedGroup
                }
            } else {
                if case .broadcast = channel.info {
                    statusText = self.presentationData.strings.Undo_LeftChannel
                } else {
                    statusText = self.presentationData.strings.Undo_LeftGroup
                }
            }
        } else if case .legacyGroup = chatPeer {
            if deleteGloballyIfPossible {
                statusText = self.presentationData.strings.Undo_DeletedGroup
            } else {
                statusText = self.presentationData.strings.Undo_LeftGroup
            }
        } else if case .secretChat = chatPeer {
            statusText = self.presentationData.strings.Undo_SecretChatDeleted
        } else {
            if case .forEveryone = type {
                statusText = self.presentationData.strings.Undo_ChatDeletedForBothSides
            } else {
                statusText = self.presentationData.strings.Undo_ChatDeleted
            }
        }
        
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitActionAndReplacementAnimation()
            }
            return true
        })
        
        self.present(UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: self.context, title: NSAttributedString(string: statusText), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
            guard let strongSelf = self else {
                return false
            }
            if value == .commit {
                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                if case let .channel(channel) = chatPeer {
                    strongSelf.context.peerChannelMemberCategoriesContextsManager.externallyRemoved(peerId: channel.id, memberId: strongSelf.context.account.peerId)
                }
                let _ = strongSelf.context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: false, deleteGloballyIfPossible: deleteGloballyIfPossible).startStandalone(completed: {
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                        var state = state
                        state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                        return state
                    })
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                    
                    deleteSendMessageIntents(peerId: peerId)
                })
                
                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.selectedPeerIds.remove(peerId)
                    return state
                })
                
                completion()
                return true
            } else if value == .undo {
                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                    return state
                })
                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                return true
            }
            return false
        }), in: .current)
    }
    
    override public func setToolbar(_ toolbar: Toolbar?, transition: ContainedViewLayoutTransition) {
        if case .chatList(.root) = self.chatListDisplayNode.mainContainerNode.location {
            super.setToolbar(toolbar, transition: transition)
        } else {
            self.chatListDisplayNode.toolbarData = toolbar
            self.requestLayout(transition: transition)
        }
    }
    
    public var lockViewFrame: CGRect? {
        if let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView(), let lockViewFrame = storyPeerListView.lockViewFrame() {
            return storyPeerListView.convert(lockViewFrame, to: self.view)
        } else {
            return nil
        }
    }
    
    private func openFilterSettings() {
        self.chatListDisplayNode.mainContainerNode.updateEnableAdjacentFilterLoading(false)
        if let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController {
            let controller = self.context.sharedContext.makeFilterSettingsController(context: self.context, modal: true, scrollToTags: false, dismissed: { [weak self] in
                self?.chatListDisplayNode.mainContainerNode.updateEnableAdjacentFilterLoading(true)
            })
            navigationController.pushViewController(controller)
        }
    }
    
    override public func tabBarDisabledAction() {
        self.donePressed()
    }
    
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

    override public func tabBarActivateSearch() {
        if self.context.supportContext != nil {
            self.activateSearch(filter: .chats, query: nil, searchContentNode: nil, isFromTabBar: true)
        } else {
            self.activateSearch(filter: .chats, query: nil)
        }
    }

    override public func tabBarDeactivateSearch() {
        self.deactivateSearch(animated: true)
    }

    /// The tab bar's swipe between tabs takes the horizontal swipes the folder pager leaves on the root list in its
    /// plain state: both ways without folders, to the previous tab at the first folder and to the next one at the last
    /// (`ChatListControllerNode.tabBarSwipeAllowedDirections`).
    override public func tabBarSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        guard self.isNodeLoaded, case .chatList(.root) = self.location, !self.previewing, !self.isSideList, !self.isSearchActive else {
            return []
        }
        return self.chatListDisplayNode.tabBarSwipeAllowedDirections(at: point)
    }
    
    private var playedSignUpCompletedAnimation = false
    public func playSignUpCompletedAnimation() {
        guard !self.playedSignUpCompletedAnimation else {
            return
        }
        self.playedSignUpCompletedAnimation = true
        Queue.mainQueue().after(0.3) {
            self.view.addSubview(ConfettiView(frame: self.view.bounds))
        }
    }
    
    func openBirthdaySetup() {
        let context = self.context
        let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupBirthday.id).startStandalone()
                
        let settingsPromise: Promise<AccountPrivacySettings?>
        if let rootController = self.context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface, let current = rootController.getPrivacySettings() {
            settingsPromise = current
        } else {
            settingsPromise = Promise()
            settingsPromise.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        }
        
        let controller = context.sharedContext.makeBirthdayPickerScreen(
            context: context,
            settings: settingsPromise,
            openSettings: { [weak self] in
                guard let self else {
                    return
                }
                self.context.sharedContext.makeBirthdayPrivacyController(context: self.context, settings: settingsPromise, openedFromBirthdayScreen: true, present: { [weak self] c in
                    self?.push(c)
                })
            },
            completion: { [weak self] value in
                guard let self else {
                    return
                }
                
                let _ = context.engine.accountData.updateBirthday(birthday: value).startStandalone()
                
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                self.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: self.presentationData.strings.Birthday_Added, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in
                    return true
                }), in: .current)
            }
        )
        self.push(controller)
    }
    
    func openStarsTopup(amount: Int64?) {
        guard let starsContext = self.context.starsContext else {
            return
        }
        let controller = self.context.sharedContext.makeStarsPurchaseScreen(context: self.context, starsContext: starsContext, options: [], purpose: amount.flatMap({ .topUp(requiredStars: $0, purpose: "subs") }) ?? .generic, targetPeerId: nil, customTheme: nil, completion: { _ in })
        self.push(controller)
    }
    
    func openAdInfo(node: ASDisplayNode, adPeer: AdPeer) {
        let controller = self
        let referenceView = node.view

        let context = self.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        
        var actions: [ContextMenuItem] = []
        if adPeer.sponsorInfo != nil || adPeer.additionalInfo != nil {
            actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_AdSponsorInfo, textColor: .primary, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Channels"), color: theme.actionSheet.primaryTextColor)
            }, iconSource: nil, action: { [weak self] c, _ in
                let _ = self
                var subItems: [ContextMenuItem] = []
                
                subItems.append(.action(ContextMenuActionItem(text: presentationData.strings.Common_Back, textColor: .primary, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.actionSheet.primaryTextColor)
                }, iconSource: nil, iconPosition: .left, action: { c, _ in
                    c?.popItems()
                })))
                
                subItems.append(.separator)
                
                if let sponsorInfo = adPeer.sponsorInfo {
                    subItems.append(.action(ContextMenuActionItem(text: sponsorInfo, textColor: .primary, textLayout: .multiline, textFont: .custom(font: Font.regular(floor(presentationData.listsFontSize.baseDisplaySize * 0.8)), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
                        return nil
                    }, iconSource: nil, action: { [weak self] c, _ in
                        c?.dismiss(completion: {
                            UIPasteboard.general.string = sponsorInfo
                            
                            if let self {
                                self.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Chat_ContextMenu_AdSponsorInfoCopied), elevatedLayout: false, action: { _ in
                                    return true
                                }), in: .current)
                            }
                        })
                    })))
                }
                if let additionalInfo = adPeer.additionalInfo {
                    subItems.append(.action(ContextMenuActionItem(text: additionalInfo, textColor: .primary, textLayout: .multiline, textFont: .custom(font: Font.regular(floor(presentationData.listsFontSize.baseDisplaySize * 0.8)), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
                        return nil
                    }, iconSource: nil, action: { [weak self] c, _ in
                        c?.dismiss(completion: {
                            UIPasteboard.general.string = additionalInfo
                            
                            if let self {
                                self.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Chat_ContextMenu_AdSponsorInfoCopied), elevatedLayout: false, action: { _ in
                                    return true
                                }), in: .current)
                            }
                        })
                    })))
                }
                
                c?.pushItems(items: .single(ContextController.Items(content: .list(subItems))))
            })))
        }
        
        actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_AboutAd, textColor: .primary, textLayout: .twoLinesMax, textFont: .custom(font: Font.regular(presentationData.listsFontSize.baseDisplaySize - 1.0), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Info"), color: theme.actionSheet.primaryTextColor)
        }, iconSource: nil, action: { [weak self] _, f in
            f(.default)
            if let self {
                self.push(AdsInfoScreen(context: self.context, mode: .search))
            }
        })))
        
        actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_ReportAd, textColor: .primary, textLayout: .twoLinesMax, textFont: .custom(font: Font.regular(presentationData.listsFontSize.baseDisplaySize - 1.0), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Restrict"), color: theme.actionSheet.primaryTextColor)
        }, iconSource: nil, action: { [weak self] _, f in
            f(.default)
            
            guard let navigationController = self?.navigationController as? NavigationController else {
                return
            }
            
            let _ = (context.engine.messages.reportAdMessage(opaqueId: adPeer.opaqueId, option: nil)
                     |> deliverOnMainQueue).start(next: { [weak navigationController] result in
                if case let .options(title, options) = result {
                    Queue.mainQueue().after(0.2) {
                        navigationController?.pushViewController(
                            AdsReportScreen(
                                context: context,
                                opaqueId: adPeer.opaqueId,
                                title: title,
                                options: options,
                                completed: {
                                }
                            )
                        )
                    }
                }
            })
        })))
        
        actions.append(.separator)
        
        actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_RemoveAd, textColor: .primary, textLayout: .twoLinesMax, textFont: .custom(font: Font.regular(presentationData.listsFontSize.baseDisplaySize - 1.0), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Clear"), color: theme.actionSheet.primaryTextColor)
        }, iconSource: nil, action: { [weak self] c, _ in
            guard let navigationController = self?.navigationController as? NavigationController else {
                return
            }
            c?.dismiss(completion: { [weak self] in
                guard let self else {
                    return
                }
                if context.isPremium {
                    self.present(UndoOverlayController(presentationData: self.presentationData, content: .actionSucceeded(title: nil, text: self.presentationData.strings.ReportAd_Hidden, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in
                        return true
                    }), in: .current)
                    
                    let _ = self.context.engine.accountData.updateAdMessagesEnabled(enabled: false).start()
                    
                    if let searchContentNode = self.chatListDisplayNode.searchDisplayController?.contentNode as? ChatListSearchContainerNode {
                        searchContentNode.removeAds()
                    }
                } else {
                    var replaceImpl: ((ViewController) -> Void)?
                    let demoController = context.sharedContext.makePremiumDemoController(context: context, subject: .noAds, forceDark: false, action: {
                        let controller = context.sharedContext.makePremiumIntroController(context: context, source: .ads, forceDark: false, dismissed: nil)
                        replaceImpl?(controller)
                    }, dismissed: nil)
                    replaceImpl = { [weak demoController] c in
                        demoController?.replace(with: c)
                    }
                    navigationController.pushViewController(demoController)
                }
            })
        })))
        
        let contextController = makeContextController(presentationData: presentationData, source: .reference(AdsInfoContextReferenceContentSource(controller: controller, sourceView: referenceView, insets: .zero, contentInsets: .zero)), items: .single(ContextController.Items(content: .list(actions))), gesture: nil)
        controller.presentInGlobalOverlay(contextController)
    }
    
    private var storyCameraTransitionInCoordinator: StoryCameraTransitionInCoordinator?
    var hasStoryCameraTransition: Bool {
        return self.storyCameraTransitionInCoordinator != nil
    }
    func storyCameraPanGestureChanged(transitionFraction: CGFloat) {
        guard let rootController = self.context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface else {
            return
        }
            
        let coordinator: StoryCameraTransitionInCoordinator?
        if let current = self.storyCameraTransitionInCoordinator {
            coordinator = current
        } else {
            coordinator = rootController.openStoryCamera(mode: .photo, customTarget: nil, resumeLiveStream: false, transitionIn: nil, transitionedIn: {}, transitionOut: { [weak self] target, _ in
                guard let self, let target else {
                    return nil
                }
                if let componentView = self.chatListHeaderView() {
                    let peerId: EnginePeer.Id?
                    switch target {
                    case .myStories:
                        peerId = self.context.account.peerId
                    case let .peer(id):
                        peerId = id
                    case .botPreview:
                        peerId = nil
                    }
                    
                    if let peerId, let (transitionView, _) = componentView.storyPeerListView()?.transitionViewForItem(peerId: peerId) {
                        return StoryCameraTransitionOut(
                            destinationView: transitionView,
                            destinationRect: transitionView.bounds,
                            destinationCornerRadius: transitionView.bounds.height * 0.5
                        )
                    }
                }
                return nil
            })
            self.storyCameraTransitionInCoordinator = coordinator
        }
        coordinator?.updateTransitionProgress(transitionFraction)
    }
    
    func storyCameraPanGestureEnded(transitionFraction: CGFloat, velocity: CGFloat) {
        if let coordinator = self.storyCameraTransitionInCoordinator {
            coordinator.completeWithTransitionProgressAndVelocity(transitionFraction, velocity)
            self.storyCameraTransitionInCoordinator = nil
        }
    }
    
    var isStoryPostingAvailable: Bool {
        guard !self.context.isFrozen else {
            return false
        }
        switch self.storyPostingAvailability {
        case .enabled:
            return true
        case .premium:
            return self.isPremium
        case .disabled:
            return false
        }
    }
}

/// The Chats tab icon's long-press menu, shared by both chat list screens (`tabBarItemContextAction`): Edit Folders (Add
/// Folder without folders), All Chats while a folder is open, and every folder with its unread count, locked past the
/// free folder limit (its tap opens the Premium limit screen). The screen's state is read when the data arrives; a screen
/// gone by then (`state` returns nil) shows no menu.
public func presentChatListTabBarMenu(
    context: AccountContext,
    sourceView: ContextExtractedContentContainingView,
    gesture: ContextGesture,
    state: @escaping () -> (presentationData: PresentationData, isFolderOpen: Bool)?,
    foldersCount: @escaping () -> Int32,
    openFilterSettings: @escaping () -> Void,
    selectTab: @escaping (ChatListFilterTabEntryId) -> Void
) {
    let _ = (combineLatest(queue: .mainQueue(),
        context.engine.peers.currentChatListFilters(),
        chatListFilterItems(context: context)
        |> take(1),
        context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
        )
    )
    |> deliverOnMainQueue).startStandalone(next: { presetList, filterItemsAndTotalCount, result in
        guard let (presentationData, isFolderOpen) = state() else {
            return
        }
        
        let (accountPeer, limits, _) = result
        let isPremium = accountPeer?.isPremium ?? false
        
        let _ = context.engine.peers.markChatListFeaturedFiltersAsSeen().startStandalone()
        let (_, filterItems) = filterItemsAndTotalCount
        
        // The list keeps an .allChats entry (the server's dialogFilterDefault) without any folders
        let hasFolders = presetList.contains(where: { filter in
            if case .filter = filter {
                return true
            }
            return false
        })
        
        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: hasFolders ? presentationData.strings.ChatList_EditFolders : presentationData.strings.ChatList_AddFolder, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: hasFolders ? "Chat/Context Menu/EditFolder" : "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
        }, action: { c, f in
            c?.dismiss(completion: {
                openFilterSettings()
            })
        })))
        
        if isFolderOpen {
            items.append(.separator)
            
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.ChatList_FolderAllChats, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Chats"), color: theme.contextMenu.primaryColor)
            }, action: { c, f in
                f(.dismissWithoutContent)
                selectTab(.all)
            })))
        }
        
        if hasFolders {
            if !isFolderOpen {
                items.append(.separator)
            }
            
            var filterCount = 0
            for case let .filter(id, title, _, data) in presetList {
                let filterType = chatListFilterType(data)
                var badge: ContextMenuActionBadge?
                var isDisabled = false
                if !isPremium && filterCount >= limits.maxFoldersCount {
                    isDisabled = true
                }
                
                for item in filterItems {
                    if item.0.id == id && item.1 != 0 {
                        badge = ContextMenuActionBadge(value: "\(item.1)", color: item.2 ? .accent : .inactive)
                    }
                }
                items.append(.action(ContextMenuActionItem(text: title.text, entities: title.entities, enableEntityAnimations: title.enableAnimations, badge: badge, icon: { theme in
                    let imageName: String
                    if isDisabled {
                        imageName = "Chat/Context Menu/Lock"
                    } else {
                        switch filterType {
                        case .generic:
                            imageName = "Chat/Context Menu/List"
                        case .unmuted:
                            imageName = "Chat/Context Menu/Unmute"
                        case .unread:
                            imageName = "Chat/Context Menu/MarkAsUnread"
                        case .channels:
                            imageName = "Chat/Context Menu/Channels"
                        case .groups:
                            imageName = "Chat/Context Menu/Groups"
                        case .bots:
                            imageName = "Chat/Context Menu/Bots"
                        case .contacts:
                            imageName = "Chat/Context Menu/User"
                        case .nonContacts:
                            imageName = "Chat/Context Menu/UnknownUser"
                        }
                    }
                    return generateTintedImage(image: UIImage(bundleImageName: imageName), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.dismissWithoutContent)
                    // Nothing once the screen is gone, as before the menu was shared.
                    guard state() != nil else {
                        return
                    }
                    if isDisabled {
                        var replaceImpl: ((ViewController) -> Void)?
                        let controller = PremiumLimitScreen(context: context, subject: .folders, count: foldersCount(), action: {
                            let controller = PremiumIntroScreen(context: context, source: .folders)
                            replaceImpl?(controller)
                            return true
                        })
                        replaceImpl = { [weak controller] c in
                            controller?.replace(with: c)
                        }
                        if let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController {
                            navigationController.pushViewController(controller)
                        }
                    } else {
                        selectTab(.filter(id))
                    }
                })))
                
                filterCount += 1
            }
        }
        
        let controller = makeContextController(context: context, presentationData: presentationData, source: .reference(ChatListTabBarContextReferenceContentSource(sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
        context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
    })
}

private final class ChatListTabBarContextReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .center
    
    private let sourceView: ContextExtractedContentContainingView
    
    init(sourceView: ContextExtractedContentContainingView) {
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView.contentView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .top
        )
    }
}

private final class ChatListHeaderBarContextReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .center
    
    private let controller: ChatListController
    private let sourceView: ContextExtractedContentContainingView
    
    init(controller: ChatListController, sourceView: ContextExtractedContentContainingView) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView.contentView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .bottom
        )
    }
}

private final class ChatListHeaderBarContextExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true
    
    private let controller: ChatListController
    private let sourceNode: ContextExtractedContentContainingNode?
    private let sourceView: ContextExtractedContentContainingView?
    
    init(controller: ChatListController, sourceNode: ContextExtractedContentContainingNode?, sourceView: ContextExtractedContentContainingView?, keepInPlace: Bool) {
        self.controller = controller
        self.sourceNode = sourceNode
        self.sourceView = sourceView
        self.keepInPlace = keepInPlace
    }
    
    func takeView() -> ContextControllerTakeViewInfo? {
        if let sourceNode = self.sourceNode {
            return ContextControllerTakeViewInfo(containingItem: .node(sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
        } else {
            return ContextControllerTakeViewInfo(containingItem: .view(self.sourceView!), contentAreaInScreenSpace: mainWindowScreenBounds)
        }
    }
    
    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

private final class ChatListContextLocationContentSource: ContextLocationContentSource {    
    private let controller: ViewController
    private let location: CGPoint
    
    init(controller: ViewController, location: CGPoint) {
        self.controller = controller
        self.location = location
    }
    
    func transitionInfo() -> ContextControllerLocationViewInfo? {
        return ContextControllerLocationViewInfo(location: self.location, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

private final class HeaderContextReferenceContentSource: ContextReferenceContentSource {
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

/// iPhone Duo: titles, menu icons and overflow priorities of the chat list's header buttons in the
/// side column (spec 2026-10-06): compose stays longest, then proxy (it shows status), then story.
/// What the search field's downloads accessory shows (`ChatListControllerImpl`'s active downloads): nothing (with or
/// without past downloads), downloads in progress, or finished downloads not yet seen.
public enum ChatListDownloadsState: Equatable {
    case empty(hasDownloads: Bool)
    case downloading(progress: Double)
    case hasUnseen
}

/// The downloads accessory's state: the fetch manager's entries with their progress while the root has ten chats or more,
/// else whether recent downloads exist and are unseen. Delivered on the main queue.
public func chatListDownloadsState(context: AccountContext) -> Signal<ChatListDownloadsState, NoError> {
    let entriesWithFetchStatuses = Signal<[(entry: FetchManagerEntrySummary, progress: Double)], NoError> { subscriber in
        let queue = Queue()
        final class StateHolder {
            final class EntryContext {
                var entry: FetchManagerEntrySummary
                var isRemoved: Bool = false
                var statusDisposable: Disposable?
                var status: EngineMediaResource.FetchStatus?
                
                init(entry: FetchManagerEntrySummary) {
                    self.entry = entry
                }
                
                deinit {
                    self.statusDisposable?.dispose()
                }
            }
            
            let queue: Queue
            
            var entryContexts: [FetchManagerLocationEntryId: EntryContext] = [:]
            
            let state = Promise<[(entry: FetchManagerEntrySummary, progress: Double)]>()
            
            init(queue: Queue) {
                self.queue = queue
            }
            
            func update(engine: TelegramEngine, entries: [FetchManagerEntrySummary]) {
                if entries.isEmpty {
                    self.entryContexts.removeAll()
                } else {
                    for entry in entries {
                        let context: EntryContext
                        if let current = self.entryContexts[entry.id] {
                            context = current
                        } else {
                            context = EntryContext(entry: entry)
                            self.entryContexts[entry.id] = context
                        }
                        
                        context.entry = entry
                        
                        if context.isRemoved {
                            context.isRemoved = false
                            context.status = nil
                            context.statusDisposable?.dispose()
                            context.statusDisposable = nil
                        }
                    }
                    
                    for (_, context) in self.entryContexts {
                        if !entries.contains(where: { $0.id == context.entry.id }) {
                            context.isRemoved = true
                        }
                        
                        if context.statusDisposable == nil {
                            context.statusDisposable = (engine.resources.status(resource: EngineMediaResource(context.entry.resourceReference.resource))
                            |> deliverOn(self.queue)).startStrict(next: { [weak self, weak context] status in
                                guard let strongSelf = self, let context = context else {
                                    return
                                }
                                if context.status != status {
                                    context.status = status
                                    strongSelf.notifyUpdatedIfReady()
                                }
                            })
                        }
                    }
                }
                
                self.notifyUpdatedIfReady()
            }
            
            func notifyUpdatedIfReady() {
                var result: [(entry: FetchManagerEntrySummary, progress: Double)] = []
                loop: for (_, context) in self.entryContexts {
                    guard let status = context.status else {
                        return
                    }
                    let progress: Double
                    switch status {
                    case .Local:
                        progress = 1.0
                    case .Remote:
                        if context.isRemoved {
                            continue loop
                        }
                        progress = 0.0
                    case let .Paused(value):
                        progress = Double(value)
                    case let .Fetching(_, value):
                        progress = Double(value)
                    }
                    result.append((context.entry, progress))
                }
                self.state.set(.single(result))
            }
        }
        let holder = QueueLocalObject<StateHolder>(queue: queue, generate: {
            return StateHolder(queue: queue)
        })
        let entriesDisposable = ((context.fetchManager as! FetchManagerImpl).entriesSummary).start(next: { entries in
            holder.with { holder in
                holder.update(engine: context.engine, entries: entries)
            }
        })
        let holderStateDisposable = MetaDisposable()
        holder.with { holder in
            holderStateDisposable.set(holder.state.get().start(next: { state in
                subscriber.putNext(state)
            }))
        }
        
        return ActionDisposable {
            entriesDisposable.dispose()
            holderStateDisposable.dispose()
        }
    }
    
    let displayRecentDownloads = context.account.postbox.tailChatListView(groupId: .root, filterPredicate: nil, count: 11, summaryComponents: ChatListEntrySummaryComponents())
    |> map { view -> Bool in
        return view.0.entries.count >= 10
    }
    |> distinctUntilChanged
    
    return (combineLatest(queue: .mainQueue(), entriesWithFetchStatuses, recentDownloadItems(postbox: context.account.postbox), displayRecentDownloads)
    |> map { entries, recentDownloadItems, displayRecentDownloads -> ChatListDownloadsState in
        if !entries.isEmpty && displayRecentDownloads {
            var totalBytes = 0.0
            var totalProgressInBytes = 0.0
            for (entry, progress) in entries {
                var size: Int64 = 1024 * 1024 * 1024
                if let sizeValue = entry.resourceReference.resource.size {
                    size = sizeValue
                }
                totalBytes += Double(size)
                totalProgressInBytes += Double(size) * progress
            }
            let totalProgress: Double
            if totalBytes.isZero {
                totalProgress = 0.0
            } else {
                totalProgress = totalProgressInBytes / totalBytes
            }
            return .downloading(progress: totalProgress)
        } else {
            for item in recentDownloadItems {
                if !item.isSeen {
                    return .hasUnseen
                }
            }
            return .empty(hasDownloads: !recentDownloadItems.isEmpty)
        }
    }
    |> mapToSignal { value -> Signal<ChatListDownloadsState, NoError> in
        return .single(value) |> delay(0.1, queue: .mainQueue())
    }
    |> distinctUntilChanged
    |> deliverOnMainQueue)
}

/// The recent downloads are seen (the accessory's "downloaded" state ends).
public func chatListMarkAllRecentDownloadsAsSeen(context: AccountContext) -> Signal<Never, NoError> {
    return markAllRecentDownloadItemsAsSeen(postbox: context.account.postbox)
}

/// The search field's downloads accessory for a state (nil when there is nothing to show); `action` opens the search on
/// its Downloads tab.
public func chatListDownloadsSearchAccessory(state: ChatListDownloadsState, theme: PresentationTheme, action: @escaping () -> Void) -> AnyComponent<Empty>? {
    let animation: LottieAnimationComponent.AnimationItem?
    let colors: [String: UIColor]
    let progressValue: Double?
    switch state {
    case let .downloading(progress):
        animation = LottieAnimationComponent.AnimationItem(
            name: "anim_search_downloading",
            mode: .animating(loop: true)
        )
        colors = [
            "Oval.Ellipse 1.Stroke 1": theme.list.itemAccentColor,
            "Arrow1.Union.Fill 1": theme.list.itemAccentColor,
            "Arrow2.Union.Fill 1": theme.list.itemAccentColor,
        ]
        progressValue = progress
    case .hasUnseen:
        animation = LottieAnimationComponent.AnimationItem(
            name: "anim_search_downloaded",
            mode: .animating(loop: false)
        )
        colors = [
            "Fill 2.Ellipse 1.Fill 1": theme.list.itemAccentColor,
            "Mask1.Ellipse 1.Fill 1": theme.list.itemAccentColor,
            "Mask2.Ellipse 1.Fill 1": theme.list.itemAccentColor,
            "Arrow3.Union.Fill 1": theme.list.itemAccentColor,
            "Fill.Ellipse 1.Fill 1": theme.list.itemAccentColor,
            "Oval.Ellipse 1.Stroke 1": theme.list.itemAccentColor,
            "Arrow1.Union.Fill 1": theme.list.itemAccentColor,
            "Arrow2.Union.Fill 1": theme.rootController.navigationSearchBar.inputFillColor.blitOver(theme.rootController.navigationBar.opaqueBackgroundColor, alpha: 1.0),
        ]
        progressValue = 1.0
    case .empty:
        animation = nil
        colors = [:]
        progressValue = nil
    }
    guard let animation, let progressValue else {
        return nil
    }
    let contentComponent = AnyComponent(ZStack<Empty>([
        AnyComponentWithIdentity(id: 0, component: AnyComponent(LottieAnimationComponent(
            animation: animation,
            colors: colors,
            size: CGSize(width: 24.0, height: 24.0)
        ))),
        AnyComponentWithIdentity(id: 1, component: AnyComponent(ProgressIndicatorComponent(
            diameter: 16.0,
            backgroundColor: .clear,
            foregroundColor: theme.list.itemAccentColor,
            value: progressValue
        )))
    ]))
    return AnyComponent(Button(
        content: contentComponent,
        action: action
    ))
}

public func chatListHeaderOverflowInfo(strings: PresentationStrings) -> [AnyHashable: NavigationBarComponent.OverflowInfo] {
    return [
        "compose": NavigationBarComponent.OverflowInfo(title: strings.Compose_NewMessage, iconName: "Chat List/ComposeIcon", priority: 3),
        "proxy": NavigationBarComponent.OverflowInfo(title: strings.SocksProxySetup_Title, iconName: "Chat List/ProxyShieldIcon", priority: 2),
        "story": NavigationBarComponent.OverflowInfo(title: strings.StoryFeed_AddStory, iconName: "Chat List/AddStoryIcon", priority: 1),
        "abuseBot": NavigationBarComponent.OverflowInfo(title: strings.Support_AbuseBot_Title, iconName: "Chat/Input/Accessory Panels/MessageSelectionReport", priority: 1),
        "more": NavigationBarComponent.OverflowInfo(title: strings.Common_More, iconName: nil, priority: nil)
    ]
}

private final class ChatListLocationContext {
    let context: AccountContext
    let location: ChatListControllerLocation
    weak var parentController: ChatListControllerImpl?
    
    private var proxyUnavailableTooltipController: TooltipController?
    private var didShowProxyUnavailableTooltipController = false
    
    private var networkStatusAnnouncementTimer: Foundation.Timer?
    private var pendingNetworkStatusAnnouncement: String?
    private var announcedNetworkStatus: String?
    
    private var titleDisposable: Disposable?
    
    private(set) var title: String = ""
    private(set) var chatTitleComponent: ChatTitleComponent?
    private(set) var chatListTitle: NetworkStatusTitle?
    
    var leftButton: NavigationBarComponent.Button?
    var rightButton: NavigationBarComponent.Button?
    var proxyButton: NavigationBarComponent.Button?
    var storyButton: NavigationBarComponent.Button?
    
    var rightButtons: [NavigationBarComponent.Button] {
        var result: [NavigationBarComponent.Button] = []
        if let rightButton = self.rightButton {
            result.append(rightButton)
        }
        #if !targetEnvironment(macCatalyst)
        if let storyButton = self.storyButton {
            result.append(storyButton)
        }
        #endif
        if let proxyButton = self.proxyButton {
            result.append(proxyButton)
        }
        return result
    }
    
    private(set) var toolbar: Toolbar?
    
    private let previousEditingAndNetworkStateValue = Atomic<(Bool, AccountNetworkState)?>(value: nil)
    
    private var didSetReady: Bool = false
    let ready = Promise<Bool>()
    
    /// Whether the screen is in a window (a screen being pushed is not, until the push starts).
    private var parentIsShown: Bool {
        guard let parentController = self.parentController, parentController.isViewLoaded else {
            return false
        }
        return parentController.view.window != nil
    }
    
    private var stateDisposable: Disposable?
    
    init(
        context: AccountContext,
        location: ChatListControllerLocation,
        parentController: ChatListControllerImpl,
        hideNetworkActivityStatus: Bool,
        containerNode: ChatListContainerNode,
        isReorderingTabs: Signal<Bool, NoError>,
        storyPostingAvailable: Signal<Bool, NoError>
    ) {
        self.context = context
        self.location = location
        self.parentController = parentController
        
        let hasProxy = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
        |> map { sharedData -> (Bool, Bool) in
            if let settings = sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) {
                return (!settings.servers.isEmpty, settings.enabled)
            } else {
                return (false, false)
            }
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs == rhs
        })
        
        let passcode = context.sharedContext.accountManager.accessChallengeData()
        |> map { view -> (Bool, Bool) in
            let data = view.data
            return (data.isLockable, false)
        }
        
        let peerStatus: Signal<NetworkStatusTitle.Status?, NoError>
        switch self.location {
        case .chatList(.root):
            peerStatus = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> map { peer -> NetworkStatusTitle.Status? in
                guard case let .user(user) = peer else {
                    return nil
                }
                if let emojiStatus = user.emojiStatus {
                    return .emoji(emojiStatus)
                } else if user.showsPremiumStar {
                    return .premium
                } else {
                    return nil
                }
            }
            |> distinctUntilChanged
        default:
            peerStatus = .single(nil)
        }
        
        let networkState: Signal<AccountNetworkState, NoError>
        #if DEBUG && false
        networkState = .single(AccountNetworkState.connecting(proxy: nil)) |> then(.single(AccountNetworkState.updating(proxy: nil)) |> delay(2.0, queue: .mainQueue())) |> then(.single(AccountNetworkState.online(proxy: nil)) |> delay(2.0, queue: .mainQueue())) |> then(.complete() |> delay(2.0, queue: .mainQueue())) |> restart
        #elseif DEBUG && false
        networkState = .single(AccountNetworkState.connecting(proxy: nil))
        #else
        let realNetworkState = context.account.networkState
        networkState = Signal { subscriber in
            let currentValue = Atomic<AccountNetworkState?>(value: nil)
            let disposable = (realNetworkState
            |> mapToSignal { value -> Signal<AccountNetworkState, NoError> in
                let previousValue = currentValue.swap(value)
                if let previousValue {
                    switch value {
                    case .waitingForNetwork, .connecting, .updating:
                        if case .online = previousValue {
                            return .single(value) |> delay(0.3, queue: .mainQueue())
                        } else {
                            return .single(value)
                        }
                    default:
                        return .single(value)
                    }
                } else {
                    return .single(value)
                }
            }
            |> deliverOnMainQueue).start(next: { value in
                subscriber.putNext(value)
            })
            
            return ActionDisposable {
                disposable.dispose()
            }
        }
        #endif
        
        switch location {
        case .chatList:
            if !hideNetworkActivityStatus {
                self.titleDisposable = combineLatest(queue: .mainQueue(),
                    networkState,
                    hasProxy,
                    passcode,
                    containerNode.currentItemState,
                    isReorderingTabs,
                    peerStatus,
                    parentController.updatedPresentationData.1,
                    storyPostingAvailable
                ).startStrict(next: { [weak self] networkState, proxy, passcode, stateAndFilterId, isReorderingTabs, peerStatus, presentationData, storyPostingAvailable in
                    guard let self else {
                        return
                    }
                    
                    self.updateChatList(
                        networkState: networkState,
                        proxy: proxy,
                        passcode: passcode,
                        stateAndFilterId: stateAndFilterId,
                        isReorderingTabs: isReorderingTabs,
                        peerStatus: peerStatus,
                        presentationData: presentationData,
                        storyPostingAvailable: storyPostingAvailable
                    )
                })
            } else {
                self.didSetReady = true
                self.ready.set(.single(true))
            }
        case let .forum(peerId):     
            let peerView = Promise<PeerView>()
            peerView.set(context.account.viewTracker.peerView(peerId))
            
            var onlineMemberCount: Signal<(total: Int32?, recent: Int32?), NoError> = .single((nil, nil))
            
            let recentOnlineSignal: Signal<(total: Int32?, recent: Int32?), NoError> = peerView.get()
            |> map { view -> Bool? in
                if let cachedData = view.cachedData as? CachedChannelData, let peer = peerViewMainPeer(view) as? TelegramChannel {
                    if case .broadcast = peer.info {
                        return nil
                    } else if let memberCount = cachedData.participantsSummary.memberCount, memberCount > 50 {
                        return true
                    } else {
                        return false
                    }
                } else {
                    return false
                }
            }
            |> distinctUntilChanged
            |> mapToSignal { isLarge -> Signal<(total: Int32?, recent: Int32?), NoError> in
                if let isLarge = isLarge {
                    if isLarge {
                        return context.peerChannelMemberCategoriesContextsManager.recentOnline(account: context.account, accountPeerId: context.account.peerId, peerId: peerId)
                        |> map { value -> (total: Int32?, recent: Int32?) in
                            return (nil, value)
                        }
                    } else {
                        return context.peerChannelMemberCategoriesContextsManager.recentOnlineSmall(engine: context.engine, accountPeerId: context.account.peerId, peerId: peerId)
                        |> map { value -> (total: Int32?, recent: Int32?) in
                            return (value.total, value.recent)
                        }
                    }
                } else {
                    return .single((nil, nil))
                }
            }
            onlineMemberCount = recentOnlineSignal
            
            self.titleDisposable = (combineLatest(queue: Queue.mainQueue(),
                peerView.get(),
                onlineMemberCount,
                containerNode.currentItemState,
                parentController.updatedPresentationData.1
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] peerView, onlineMemberCount, stateAndFilterId, presentationData in
                guard let self else {
                    return
                }
                self.updateForum(
                    peerId: peerId,
                    peerView: peerView,
                    onlineMemberCount: onlineMemberCount,
                    stateAndFilterId: stateAndFilterId,
                    presentationData: presentationData
                )
            })
        case let .savedMessagesChats(peerId):
            // Pushed screens show this list inside the profile; the chat side list hosts it bare, so it titles itself.
            self.titleDisposable = (combineLatest(queue: Queue.mainQueue(),
                context.account.viewTracker.peerView(peerId),
                parentController.updatedPresentationData.1
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] peerView, presentationData in
                guard let self else {
                    return
                }
                let isSavedMessages = peerId == self.context.account.peerId
                // A channel's direct messages show as the channel: its avatar and its title.
                var mainPeer = peerView.peers[peerId].flatMap(EnginePeer.init)
                if let channel = peerView.peers[peerId] as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId, let linkedPeer = peerView.peers[linkedMonoforumId] {
                    mainPeer = EnginePeer(linkedPeer)
                }
                if let mainPeer {
                    self.updateSideListAvatarButton(peer: mainPeer, isSavedMessages: isSavedMessages, theme: presentationData.theme)
                }
                if !isSavedMessages {
                    self.leftButton = self.sideListMoreButton()
                }
                let customTitle: String? = isSavedMessages ? presentationData.strings.Conversation_SavedMessages : (mainPeer?.id != peerId ? mainPeer?.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) : nil)
                self.chatTitleComponent = ChatTitleComponent(
                    context: self.context,
                    theme: presentationData.theme,
                    preferClearGlass: false,
                    strings: presentationData.strings,
                    dateTimeFormat: presentationData.dateTimeFormat,
                    nameDisplayOrder: presentationData.nameDisplayOrder,
                    displayBackground: self.parentController?.isSideList ?? false,
                    content: .peer(peerView: ChatTitleContent.PeerData(peerView: peerView), customTitle: customTitle, customSubtitle: isSavedMessages ? nil : presentationData.strings.Chat_SideList_DirectMessages, onlineMemberCount: (nil, nil), isScheduledMessages: false, isMuted: nil, customMessageCount: nil, hidePeerStatus: isSavedMessages, isEnabled: true),
                    activities: nil,
                    networkState: nil,
                    tapped: { [weak self] in
                        self?.openSideListProfile()
                    },
                    longTapped: { [weak self] in
                        self?.parentController?.activateSearch()
                    }
                )
                self.parentController?.requestLayout(transition: .immediate)
            })
            self.didSetReady = true
            self.ready.set(.single(true))
        }
        
        let context = self.context
        let location = self.location
        let peerIdsAndOptions: Signal<(ChatListSelectionOptions, Set<PeerId>, Set<Int64>)?, NoError> = containerNode.currentItemState
        |> map { state, filterId -> (Set<PeerId>, Set<Int64>, Int32?)? in
            if !state.editing {
                return nil
            }
            return (state.selectedPeerIds, state.selectedThreadIds, filterId)
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            if lhs?.0 != rhs?.0 {
                return false
            }
            if lhs?.1 != rhs?.1 {
                return false
            }
            if lhs?.2 != rhs?.2 {
                return false
            }
            return true
        })
        |> mapToSignal { selectedPeerIdsAndFilterId -> Signal<(ChatListSelectionOptions, Set<PeerId>, Set<Int64>)?, NoError> in
            if let (selectedPeerIds, selectedThreadIds, filterId) = selectedPeerIdsAndFilterId {
                switch location {
                case .chatList:
                    return chatListSelectionOptions(context: context, peerIds: selectedPeerIds, filterId: filterId)
                    |> map { options -> (ChatListSelectionOptions, Set<PeerId>, Set<Int64>)? in
                        return (options, selectedPeerIds, selectedThreadIds)
                    }
                case let .forum(peerId):
                    return forumSelectionOptions(context: context, peerId: peerId, threadIds: selectedThreadIds)
                    |> map { options -> (ChatListSelectionOptions, Set<PeerId>, Set<Int64>)? in
                        return (options, selectedPeerIds, selectedThreadIds)
                    }
                case .savedMessagesChats:
                    return .single(nil)
                }
                
            } else {
                return .single(nil)
            }
        }
        
        let peerView: Signal<PeerView?, NoError>
        if case let .forum(peerId) = location {
            peerView = context.account.viewTracker.peerView(peerId)
            |> map(Optional.init)
        } else {
            peerView = .single(nil)
        }
        
        let previousToolbarValue = Atomic<Toolbar?>(value: nil)
        self.stateDisposable = combineLatest(queue: .mainQueue(),
            parentController.updatedPresentationData.1,
            peerIdsAndOptions,
            peerView
        ).startStrict(next: { [weak self, weak containerNode] presentationData, peerIdsAndOptions, peerView in
            guard let strongSelf = self, let containerNode = containerNode, let parentController = strongSelf.parentController else {
                return
            }
            var toolbar: Toolbar?
            if let (options, peerIds, _) = peerIdsAndOptions {
                if case .chatList(.root) = location {
                    let leftAction: ToolbarAction
                    switch options.read {
                    case let .all(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_ReadAll, isEnabled: enabled)
                    case let .selective(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: enabled)
                    }
                    var archiveEnabled = options.delete
                    var displayArchive = true
                    if let filter = containerNode.currentItemNode.chatListFilter, case let .filter(_, _, _, data) = filter {
                        if !data.excludeArchived {
                            displayArchive = false
                        }
                    }
                    if archiveEnabled {
                        for peerId in peerIds {
                            if peerId == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000)) {
                                archiveEnabled = false
                                break
                            } else if peerId == strongSelf.context.account.peerId {
                                archiveEnabled = false
                                break
                            }
                        }
                    }
                    toolbar = Toolbar(leftAction: leftAction, rightAction: ToolbarAction(title: presentationData.strings.Common_Delete, isEnabled: options.delete, color: .custom(presentationData.theme.actionSheet.destructiveActionTextColor)), middleAction: displayArchive ? ToolbarAction(title: presentationData.strings.ChatList_ArchiveAction, isEnabled: archiveEnabled) : nil)
                } else if case .forum = strongSelf.location {
                    let leftAction: ToolbarAction
                    switch options.read {
                    case .all:
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: false)
                    case let .selective(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: enabled)
                    }
                    toolbar = Toolbar(leftAction: leftAction, rightAction: ToolbarAction(title: presentationData.strings.Common_Delete, isEnabled: options.delete, color: .custom(presentationData.theme.actionSheet.destructiveActionTextColor)), middleAction: nil)
                } else {
                    let middleAction = ToolbarAction(title: presentationData.strings.ChatList_UnarchiveAction, isEnabled: !peerIds.isEmpty)
                    let leftAction: ToolbarAction
                    switch options.read {
                    case .all:
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: false)
                    case let .selective(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: enabled)
                    }
                    toolbar = Toolbar(leftAction: leftAction, rightAction: ToolbarAction(title: presentationData.strings.Common_Delete, isEnabled: options.delete, color: .custom(presentationData.theme.actionSheet.destructiveActionTextColor)), middleAction: middleAction)
                }
            } else if let peerView = peerView, let channel = peerView.peers[peerView.peerId] as? TelegramChannel {
                switch channel.participationStatus {
                case .member:
                    toolbar = nil
                default:
                    let actionTitle: String
                    if channel.flags.contains(.requestToJoin) {
                        actionTitle = presentationData.strings.Group_ApplyToJoin
                    } else {
                        switch channel.info {
                        case .broadcast:
                            actionTitle = presentationData.strings.Channel_JoinChannel
                        case .group:
                            actionTitle = presentationData.strings.Group_JoinGroup
                        }
                        
                    }
                    toolbar = Toolbar(leftAction: nil, rightAction: nil, middleAction: ToolbarAction(title: actionTitle, isEnabled: true))
                }
            }
            var transition: ContainedViewLayoutTransition = .immediate
            let previousToolbar = previousToolbarValue.swap(toolbar)
            if (previousToolbar == nil) != (toolbar == nil) {
                transition = .animated(duration: 0.4, curve: .spring)
            }
            if strongSelf.toolbar != toolbar {
                strongSelf.toolbar = toolbar
                transition = .animated(duration: 0.4, curve: .spring)
                if parentController.effectiveContext === strongSelf {
                    parentController.setToolbar(toolbar, transition: transition)
                }
            }
        })
    }
                                
    deinit {
        self.titleDisposable?.dispose()
        self.stateDisposable?.dispose()
        self.networkStatusAnnouncementTimer?.invalidate()
    }
    
    private func updateChatList(
        networkState: AccountNetworkState,
        proxy: (Bool, Bool),
        passcode: (Bool, Bool),
        stateAndFilterId: (state: ChatListNodeState, filterId: Int32?),
        isReorderingTabs: Bool,
        peerStatus: NetworkStatusTitle.Status?,
        presentationData: PresentationData,
        storyPostingAvailable: Bool
    ) {
        let defaultTitle: String
        switch location {
        case let .chatList(groupId):
            if groupId == .root {
                defaultTitle = presentationData.strings.DialogList_Title
            } else {
                defaultTitle = presentationData.strings.ChatList_ArchivedChatsTitle
            }
        case .forum:
            defaultTitle = ""
        case .savedMessagesChats:
            defaultTitle = ""
        }
        let previousEditingAndNetworkState = self.previousEditingAndNetworkStateValue.swap((stateAndFilterId.state.editing, networkState))
        
        var titleContent: NetworkStatusTitle
        
        if stateAndFilterId.state.editing {
            if case .chatList(.root) = self.location {
                self.rightButton = nil
                self.storyButton = nil
                self.proxyButton = nil
            }
            let title = !stateAndFilterId.state.selectedPeerIds.isEmpty ? presentationData.strings.ChatList_SelectedChats(Int32(stateAndFilterId.state.selectedPeerIds.count)) : defaultTitle
            
            var animated = false
            if let (previousEditing, previousNetworkState) = previousEditingAndNetworkState {
                if previousEditing != stateAndFilterId.state.editing, previousNetworkState == networkState, case .online = networkState {
                    animated = true
                }
            }
            titleContent = NetworkStatusTitle(text: title, activity: false, hasProxy: false, connectsViaProxy: false, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            let _ = animated
        } else if isReorderingTabs {
            if case .chatList(.root) = self.location {
                self.rightButton = nil
                self.storyButton = nil
                self.proxyButton = nil
            }
            self.leftButton = NavigationBarComponent.Button(id: "done",
                content: .text(title: presentationData.strings.Common_Done, isBold: true),
                action: { [weak self] _ in
                    let _ = self?.parentController?.reorderingDonePressed()
                }
            )
            
            let (_, connectsViaProxy) = proxy
            
            switch networkState {
            case .waitingForNetwork:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_WaitingForNetwork, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            case let .connecting(proxy):
                let text = presentationData.strings.State_Connecting
                let _ = proxy
                /*if let layout = strongSelf.validLayout, proxy != nil && layout.metrics.widthClass != .regular && layout.size.width > 320.0 {
                    text = self.presentationData.strings.State_ConnectingToProxy
                }*/
                titleContent = NetworkStatusTitle(text: text, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            case .updating:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_Updating, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            case .online:
                titleContent = NetworkStatusTitle(text: defaultTitle, activity: false, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            }
        } else {
            var isRoot = false
            if case .chatList(.root) = self.location {
                isRoot = true
                
                if isReorderingTabs {
                    self.rightButton = NavigationBarComponent.Button(id: "done",
                        content: .text(title: presentationData.strings.Common_Done, isBold: true),
                        action: { [weak self] _ in
                            self?.parentController?.editPressed()
                        }
                    )
                } else if self.context.supportContext != nil {
                    self.rightButton = nil
                } else {
                    self.rightButton = NavigationBarComponent.Button(id: "compose",
                        content: .icon(imageName: "Chat List/ComposeIcon"),
                        tint: .accent,
                        action: { [weak self] _ in
                            self?.parentController?.composePressed()
                        }
                    )
                }
                
                if isReorderingTabs {
                    self.leftButton = NavigationBarComponent.Button(id: "done",
                        content: .text(title: presentationData.strings.Common_Done, isBold: true),
                        action: { [weak self] _ in
                            let _ = self?.parentController?.reorderingDonePressed()
                        }
                    )
                } else {
                    if stateAndFilterId.state.editing {
                        self.leftButton = NavigationBarComponent.Button(id: "done",
                            content: .text(title: presentationData.strings.Common_Done, isBold: true),
                            action: { [weak self] _ in
                                self?.parentController?.donePressed()
                            }
                        )
                    } else {
                        self.leftButton = NavigationBarComponent.Button(id: "edit",
                            content: .text(title: presentationData.strings.Common_Edit, isBold: false),
                            action: { [weak self] _ in
                                self?.parentController?.editPressed()
                            }
                        )
                    }
                }
                
                if self.context.supportContext != nil {
                    self.storyButton = NavigationBarComponent.Button(id: "abuseBot",
                        content: .icon(imageName: "Chat/Input/Accessory Panels/MessageSelectionReport"),
                        action: { [weak self] _ in
                            self?.parentController?.openSupportAbuseBot()
                        }
                    )
                } else if storyPostingAvailable {
                    self.storyButton = NavigationBarComponent.Button(id: "story",
                        content: .icon(imageName: "Chat List/AddStoryIcon"),
                        action: { [weak self] sourceView in
                            guard let self, let parentController = self.parentController else {
                                return
                            }
                            
                            if let componentView = parentController.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView(), storyPeerListView.isLiveStreaming {
                                parentController.displayContinueLiveStream()
                            } else {
                                parentController.openStoryCamera(fromList: false, sourceView: sourceView)
                            }
                        }
                    )
                } else {
                    self.storyButton = nil
                }
            } else {
                let parentController = self.parentController
                self.rightButton = NavigationBarComponent.Button(id: "more",
                    content: .more,
                    action: { [weak parentController] sourceView in
                        if let primaryContext = parentController?.primaryContext {
                            primaryContext.performMoreAction(sourceView: sourceView)
                        }
                    },
                    contextAction: { [weak self] sourceView, gesture in
                        guard let self, let parentController = self.parentController else {
                            return
                        }
                        parentController.openArchiveMoreMenu(sourceView: sourceView, gesture: gesture)
                    }
                )
            }
            
            let (hasProxy, connectsViaProxy) = proxy
            let (isPasscodeSet, isManuallyLocked) = passcode
            var checkProxy = false
            switch networkState {
            case .waitingForNetwork:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_WaitingForNetwork, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            case let .connecting(proxy):
                let text = presentationData.strings.State_Connecting
                if let proxy = proxy, proxy.hasConnectionIssues {
                    checkProxy = true
                }
                titleContent = NetworkStatusTitle(text: text, activity: true, hasProxy: isRoot && hasProxy, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            case .updating:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_Updating, activity: true, hasProxy: isRoot && hasProxy, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            case .online:
                titleContent = NetworkStatusTitle(text: defaultTitle, activity: false, hasProxy: isRoot && hasProxy, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            }
            
            if titleContent.hasProxy {
                let proxyStatus: ChatTitleProxyStatus
                if titleContent.connectsViaProxy {
                    proxyStatus = titleContent.activity ? .connecting : .connected
                } else {
                    proxyStatus = .available
                }
                
                // The shield's state for VoiceOver, in the proxy list's own status words.
                let proxyAccessibilityValue: String
                switch proxyStatus {
                case .connecting:
                    proxyAccessibilityValue = presentationData.strings.SocksProxySetup_ProxyStatusConnecting
                case .connected:
                    proxyAccessibilityValue = presentationData.strings.SocksProxySetup_ProxyStatusConnected
                case .available:
                    proxyAccessibilityValue = presentationData.strings.SocksProxySetup_TypeNone
                }
                self.proxyButton = NavigationBarComponent.Button(id: "proxy",
                    content: .custom(AnyComponent(ChatListProxyButtonComponent(theme: presentationData.theme, status: proxyStatus))),
                    action: { [weak self] _ in
                        guard let self, let parentController = self.parentController else {
                            return
                        }
                        (parentController.navigationController as? NavigationController)?.pushViewController(self.context.sharedContext.makeProxySettingsController(context: self.context))
                    },
                    accessibilityValue: proxyAccessibilityValue
                )
                
                titleContent.hasProxy = false
                titleContent.connectsViaProxy = false
            } else {
                self.proxyButton = nil
            }
            
            self.chatListTitle = titleContent
            if isRoot {
                self.updateNetworkStatusAnnouncement(status: titleContent.activity ? titleContent.text : nil)
            }
            
            if case .chatList(.root) = self.location, checkProxy {
                if self.proxyUnavailableTooltipController == nil, !self.didShowProxyUnavailableTooltipController, let parentController = self.parentController, parentController.isNodeLoaded, parentController.displayNode.view.window != nil, parentController.navigationController?.topViewController == nil {
                    self.didShowProxyUnavailableTooltipController = true
                    let tooltipController = TooltipController(content: .text(presentationData.strings.Proxy_TooltipUnavailable), baseFontSize: presentationData.listsFontSize.baseDisplaySize, timeout: 60.0, dismissByTapOutside: true)
                    self.proxyUnavailableTooltipController = tooltipController
                    tooltipController.dismissed = { [weak self, weak tooltipController] _ in
                        if let strongSelf = self, let tooltipController = tooltipController, strongSelf.proxyUnavailableTooltipController === tooltipController {
                            strongSelf.proxyUnavailableTooltipController = nil
                        }
                    }
                    self.parentController?.present(tooltipController, in: .window(.root), with: TooltipControllerPresentationArguments(sourceViewAndRect: { [weak self] in
                        if let strongSelf = self, let titleView = strongSelf.parentController?.self.findTitleView(), let rect = titleView.proxyButtonFrame {
                            return (titleView, rect.insetBy(dx: 0.0, dy: -4.0))
                        }
                        return nil
                    }))
                }
            } else {
                self.didShowProxyUnavailableTooltipController = false
                if let proxyUnavailableTooltipController = self.proxyUnavailableTooltipController {
                    self.proxyUnavailableTooltipController = nil
                    proxyUnavailableTooltipController.dismiss()
                }
            }
        }
        
        // The header takes this content before ready lets a push start: a push lifts the header as it is then and holds
        // it until the push ends. Content for a screen not shown yet is laid out at once.
        let isFirstUpdate = !self.didSetReady
        self.parentController?.requestLayout(transition: self.parentIsShown ? .animated(duration: 0.45, curve: .spring) : .immediate)
        
        if isFirstUpdate {
            self.didSetReady = true
            self.ready.set(.single(true))
        }
        
        Queue.mainQueue().after(1.0, { [weak self] in
            guard let self else {
                return
            }
            self.parentController?.maybeDisplayStoryTooltip()
        })
    }
    
    /// VoiceOver: the connection status the title shows ("Connecting...", "Updating...", "Waiting for network...") is
    /// announced once it has lasted two seconds, so the short "Updating..." after every return to the app stays quiet;
    /// the same status is not announced twice in a row until the app is back online. The title reads it too.
    private func updateNetworkStatusAnnouncement(status: String?) {
        if status == self.pendingNetworkStatusAnnouncement {
            return
        }
        self.pendingNetworkStatusAnnouncement = status
        self.networkStatusAnnouncementTimer?.invalidate()
        self.networkStatusAnnouncementTimer = nil
        guard let status else {
            self.announcedNetworkStatus = nil
            return
        }
        guard UIAccessibility.isVoiceOverRunning else {
            return
        }
        self.networkStatusAnnouncementTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false, block: { [weak self] _ in
            guard let self else {
                return
            }
            self.networkStatusAnnouncementTimer = nil
            guard UIAccessibility.isVoiceOverRunning, self.announcedNetworkStatus != status, let parentController = self.parentController, parentController.isNodeLoaded, parentController.displayNode.view.window != nil else {
                return
            }
            self.announcedNetworkStatus = status
            UIAccessibility.post(notification: .announcement, argument: status)
        })
    }
    
    private func updateForum(
        peerId: EnginePeer.Id,
        peerView: PeerView,
        onlineMemberCount: (total: Int32?, recent: Int32?),
        stateAndFilterId: (state: ChatListNodeState, filterId: Int32?),
        presentationData: PresentationData
    ) {
        if stateAndFilterId.state.editing && stateAndFilterId.state.selectedThreadIds.count > 0 {
            self.chatTitleComponent = ChatTitleComponent(
                context: self.context,
                theme: presentationData.theme,
                preferClearGlass: false,
                strings: presentationData.strings,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                displayBackground: false,
                content: .custom(title: [ChatTitleContent.TitleTextItem(id: AnyHashable(0), content: .text(presentationData.strings.ChatList_SelectedTopics(Int32(stateAndFilterId.state.selectedThreadIds.count))))], subtitle: nil, isEnabled: false),
                activities: nil,
                networkState: nil,
                tapped: {
                },
                longTapped: {
                }
            )
        } else {
            self.chatTitleComponent = ChatTitleComponent(
                context: self.context,
                theme: presentationData.theme,
                preferClearGlass: false,
                strings: presentationData.strings,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                displayBackground: self.parentController?.isSideList ?? false,
                content: .peer(peerView: ChatTitleContent.PeerData(peerView: peerView), customTitle: nil, customSubtitle: nil, onlineMemberCount: onlineMemberCount, isScheduledMessages: false, isMuted: nil, customMessageCount: nil, hidePeerStatus: false, isEnabled: true),
                activities: nil,
                networkState: nil,
                tapped: { [weak self] in
                    guard let self else {
                        return
                    }
                    if self.parentController?.isSideList == true {
                        self.openSideListProfile()
                        return
                    }
                    let _ = (self.context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                    )
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                        guard let self, let peer = peer else {
                            return
                        }
                        let context = self.context
                        let parentController = self.parentController
                        Task { @MainActor [weak parentController] in
                            context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: parentController, push: { controller in
                                (parentController?.navigationController as? NavigationController)?.pushViewController(controller)
                            })
                        }
                    })
                },
                longTapped: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.parentController?.activateSearch()
                }
            )
        }
        
        if stateAndFilterId.state.editing {
            self.rightButton = NavigationBarComponent.Button(id: "done",
                content: .text(title: presentationData.strings.Common_Done, isBold: true),
                action: { [weak self] _ in
                    self?.parentController?.donePressed()
                }
            )
        } else {
            let parentController = self.parentController
            self.rightButton = NavigationBarComponent.Button(id: "more",
                content: .more,
                action: { [weak parentController] sourceView in
                    if let secondaryContext = parentController?.secondaryContext {
                        secondaryContext.performMoreAction(sourceView: sourceView)
                    } else if let primaryContext = parentController?.primaryContext {
                        primaryContext.performMoreAction(sourceView: sourceView)
                    }
                },
                contextAction: { [weak self] sourceView, gesture in
                    guard let self, let parentController = self.parentController else {
                        return
                    }
                    ChatListControllerImpl.openMoreMenu(context: self.context, peerId: peerId, sourceController: parentController, isViewingAsTopics: true, sourceView: parentController.headerMenuSourceView(sourceView), gesture: gesture)
                }
            )
        }
        
        if self.parentController?.isSideList == true, !stateAndFilterId.state.editing {
            // The side list's header: the menu on the left, the parent's avatar on the right.
            self.leftButton = self.sideListMoreButton() ?? self.rightButton
            self.rightButton = nil
            if let peer = peerView.peers[peerId].flatMap(EnginePeer.init) {
                self.updateSideListAvatarButton(peer: peer, isSavedMessages: false, theme: presentationData.theme)
            }
        }
        
        let isFirstUpdate = !self.didSetReady
        if let channel = peerView.peers[peerView.peerId] as? TelegramChannel, !channel.isForumOrMonoForum {
            if isFirstUpdate {
                self.didSetReady = true
                self.ready.set(.single(true))
            }
            if let parentController = self.parentController, let navigationController = parentController.navigationController as? NavigationController {
                let chatController = self.context.sharedContext.makeChatController(context: self.context, chatLocation: .peer(id: peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                navigationController.replaceController(parentController, with: chatController, animated: true)
            }
        } else {
            // As in `updateChatList`: the header takes the forum's title and buttons before ready lets a push lift it.
            self.parentController?.requestLayout(transition: self.parentIsShown ? .animated(duration: 0.45, curve: .spring) : .immediate)
            if isFirstUpdate {
                self.didSetReady = true
                self.ready.set(.single(true))
            }
        }
    }
    
    private var sideListAvatarNode: ChatListSideListAvatarButtonNode?
    
    /// The side list header's More button, when its host chat offers a menu.
    private func sideListMoreButton() -> NavigationBarComponent.Button? {
        guard let parentController = self.parentController, parentController.isSideList, parentController.sideListMoreAction != nil else {
            return nil
        }
        return NavigationBarComponent.Button(id: "more",
            content: .more,
            action: { [weak parentController] sourceView in
                guard let parentController else {
                    return
                }
                parentController.sideListMoreAction?(parentController.headerMenuSourceView(sourceView), nil)
            },
            contextAction: { [weak parentController] sourceView, gesture in
                guard let parentController else {
                    return
                }
                parentController.sideListMoreAction?(parentController.headerMenuSourceView(sourceView), gesture)
            }
        )
    }
    
    /// The side list header's right button: the parent's avatar, opening its profile.
    private func updateSideListAvatarButton(peer: EnginePeer, isSavedMessages: Bool, theme: PresentationTheme) {
        let avatarNode: ChatListSideListAvatarButtonNode
        if let current = self.sideListAvatarNode {
            avatarNode = current
        } else {
            avatarNode = ChatListSideListAvatarButtonNode()
            self.sideListAvatarNode = avatarNode
        }
        // A forum's avatar is a rounded square, as everywhere forums show.
        var clipStyle: AvatarNodeClipStyle = .round
        if case let .channel(channel) = peer, channel.isForum {
            clipStyle = .roundedRect
        }
        avatarNode.avatarNode.setPeer(context: self.context, theme: theme, peer: peer, overrideImage: isSavedMessages ? .savedMessagesIcon : nil, emptyColor: theme.list.mediaPlaceholderColor, clipStyle: clipStyle)
        self.rightButton = NavigationBarComponent.Button(id: "sideListAvatar",
            content: .node(avatarNode),
            // A forum's square avatar sits on square glass, its corners concentric with the avatar's.
            glassCornerRadius: clipStyle == .roundedRect ? ChatListSideListAvatarButtonNode.roundedRectGlassCornerRadius : nil,
            action: { [weak self] _ in
                self?.openSideListProfile()
            }
        )
        self.sideListProfilePeer = peer
    }
    
    private var sideListProfilePeer: EnginePeer?
    
    /// The side list header's avatar or title was tapped: the profile opens out of them, as out of the chat's header.
    private func openSideListProfile() {
        guard let peer = self.sideListProfilePeer, let parentController = self.parentController, parentController.navigationController is NavigationController else {
            return
        }
        let context = self.context
        Task { @MainActor [weak parentController] in
            // The expansion target is set with the push, in one turn.
            context.sharedContext.pushPeerInfoController(context: context, peer: peer, mode: .chatSideList, fromChat: true, source: parentController, push: { controller in
                guard let parentController, let navigationController = parentController.navigationController as? NavigationController else {
                    return
                }
                // Saved Messages' profile has no avatar to fly to, and slides, as from its chat.
                if peer.id != context.account.peerId {
                    parentController.sideListExpansionProfileToPush = controller
                }
                navigationController.pushViewController(controller)
            })
        }
    }
    
    fileprivate var sideListAvatarButtonNodes: (button: ASDisplayNode, avatar: UIView)? {
        guard let node = self.sideListAvatarNode, node.isNodeLoaded else {
            return nil
        }
        return (node, node.avatarNode.view)
    }
    
    private func performMoreAction(sourceView: UIView) {
        guard let parentController = self.parentController else {
            return
        }
        switch self.location {
        case let .chatList(mode):
            if case .archive = mode {
                parentController.openArchiveMoreMenu(sourceView: sourceView, gesture: nil)
            }
        case let .forum(peerId):
            ChatListControllerImpl.openMoreMenu(context: self.context, peerId: peerId, sourceController: parentController, isViewingAsTopics: true, sourceView: parentController.headerMenuSourceView(sourceView), gesture: nil)
        case .savedMessagesChats:
            break
        }
    }
}

private final class AdsInfoContextReferenceContentSource: ContextReferenceContentSource {
    let controller: ViewController
    let sourceView: UIView
    let insets: UIEdgeInsets
    let contentInsets: UIEdgeInsets
    
    init(controller: ViewController, sourceView: UIView, insets: UIEdgeInsets, contentInsets: UIEdgeInsets = UIEdgeInsets()) {
        self.controller = controller
        self.sourceView = sourceView
        self.insets = insets
        self.contentInsets = contentInsets
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds.inset(by: self.insets), insets: self.contentInsets)
    }
}

public struct ChatListNavigationTarget {
    public let chatListController: ChatListController
    public let popToController: ViewController?
}

public func resolveChatListNavigationTarget(navigationController: NavigationController, excluding excludedController: ViewController? = nil) -> ChatListNavigationTarget? {
    for case let controller as ViewController in navigationController.viewControllers.reversed() {
        if let excludedController, controller === excludedController {
            continue
        }
        if let chatListController = controller as? ChatListController, !chatListController.previewing {
            return ChatListNavigationTarget(chatListController: chatListController, popToController: controller)
        }
    }
    
    if let controller = navigationController.viewControllers.first as? TabBarController, let chatListController = controller.currentController as? ChatListController {
        return ChatListNavigationTarget(chatListController: chatListController, popToController: nil)
    }
    
    return nil
}

/// The chat side list header's avatar button.
public final class ChatListSideListAvatarButtonNode: ASDisplayNode {
    public let avatarNode: AvatarNode

    override public init() {
        self.avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 16.0))
        super.init()
        self.addSubnode(self.avatarNode)
    }

    override public func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return CGSize(width: 44.0, height: 44.0)
    }

    private static let avatarInset: CGFloat = 3.0
    /// The avatar's own rounded-rect radius (a quarter of its 38 pt side, as `AvatarNode` draws it) plus the inset.
    public static let roundedRectGlassCornerRadius: CGFloat = floor((44.0 - avatarInset * 2.0) * 0.25) + avatarInset

    override public func layout() {
        super.layout()
        // Inside the button's glass, as the chat header's avatar sits.
        self.avatarNode.frame = self.bounds.insetBy(dx: ChatListSideListAvatarButtonNode.avatarInset, dy: ChatListSideListAvatarButtonNode.avatarInset)
    }
}

public func chatListSideListTitleView(in view: UIView) -> ChatTitleComponent.View? {
    if let view = view as? ChatTitleComponent.View {
        return view
    }
    for subview in view.subviews {
        if let result = chatListSideListTitleView(in: subview) {
            return result
        }
    }
    return nil
}
