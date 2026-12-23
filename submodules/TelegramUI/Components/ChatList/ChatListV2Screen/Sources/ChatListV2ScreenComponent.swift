import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import SideColumnLayout
import TelegramCore
import AccountContext
import TelegramPresentationData
import ViewControllerComponent
import ChatListUI
import CoreList
import CoreListComponentHost
import ChatListV2Model
import ChatListV2ListHost
import MotionBake
import EdgeEffect
import ChatListHeaderComponent
import ListViewItemCoreListHost
import GlassControls
#if DEBUG
import notify
#endif

/// What the screen and its root view share: the pages' data (the root page's started with the screen, so it is ready
/// before the first layout), the folders and the selected one, readiness, and the header's inputs.
final class ChatListV2ScreenShared {
    let context: AccountContext
    let location: ChatListControllerLocation
    /// The rows' presentation: pages made later start with it (`updatePresentationData`).
    private(set) var presentationData: ChatListPresentationData
    /// All Chats: kept for the screen's lifetime.
    let rootPageData: ChatListV2PageData
    /// The current page applied its first rows (`ChatListController.listContentsReady`).
    let listContentsReady = ValuePromise<Bool>(false, ignoreRepeated: true)
    /// The header's story subscriptions (the screen's subscription); `onStoriesUpdated` re-renders the header.
    var storySubscriptions: EngineStorySubscriptions?
    /// The strip has something to show (`shouldDisplayStoriesInChatListHeader`): the stories pull needs it.
    var storiesShown = false
    /// The account's story subscriptions as they came (`ChatListControllerImpl.rawStorySubscriptions`).
    var rawStorySubscriptions: EngineStorySubscriptions?
    /// While stories opened from the expanded strip are viewed, the strip keeps its order (`fixedStoryOrder`) until the
    /// header allows the automatic one again (`ChatListControllerImpl.shouldFixStorySubscriptionOrder`).
    var shouldFixStoryOrder = false
    var fixedStoryOrder: [EnginePeer.Id] = []
    /// Stories being uploaded, by peer (`ChatListControllerImpl.storyUploadProgress`).
    var storyUploadProgress: [EnginePeer.Id: Float] = [:]
    var onStoriesUpdated: ((ComponentTransition) -> Void)?
    /// The header's per-location state (title, buttons, toolbar).
    var headerModel: ChatListV2HeaderModel?

    /// The root's folders (`ChatListControllerImpl.tabContainerData`); nil until the first update, and elsewhere.
    private(set) var folders: ChatListV2FolderState?
    private(set) var selectedFolder: ChatListV2FolderId = .all
    private var folderPageData: [ChatListV2FolderId: ChatListV2PageData] = [:]
    /// The current page's interaction host (the header model's state and toolbar follow it).
    let currentHost: Promise<ChatListV2PageInteractionHost>
    /// A folder's page data was made (the screen wires its row actions).
    var onPageDataCreated: ((ChatListV2PageData) -> Void)?
    /// The folders or the selection changed: the root view lays the pages and the tabs out again.
    var onFoldersUpdated: ((ComponentTransition) -> Void)?
    /// The root view's switch to a folder (a tab's tap): animated, after its page's first rows.
    /// Switches as a tab's tap does; the completion runs once the folder is current (or the switch did not happen).
    var switchToFolder: ((ChatListV2FolderId, (() -> Void)?) -> Void)?

    /// Hosted by the chat side list (`ChatListV2Screen.isSideList`).
    let isSideList: Bool

    init(context: AccountContext, location: ChatListControllerLocation, presentationData: ChatListPresentationData, isSideList: Bool) {
        self.context = context
        self.location = location
        self.presentationData = presentationData
        self.isSideList = isSideList
        self.rootPageData = ChatListV2PageData(context: context, location: location, filter: nil, presentationData: presentationData, isSideList: isSideList)
        self.currentHost = Promise(self.rootPageData.interactionHost)
    }

    /// The selected folder's page data: a lookup only. `setSelectedFolder` makes it (`pageData(for:)`, which starts its
    /// subscription and wires its host), so reading this never creates a page's data as a side effect.
    var currentPageData: ChatListV2PageData {
        if case .filter = self.selectedFolder, let data = self.folderPageData[self.selectedFolder] {
            return data
        }
        return self.rootPageData
    }

    /// Every page's data that exists now.
    var allPageData: [ChatListV2PageData] {
        return [self.rootPageData] + self.folderPageData.values
    }

    /// The folder's page data, made on first use; a changed definition updates it in place.
    func pageData(for id: ChatListV2FolderId) -> ChatListV2PageData? {
        guard case let .filter(filterId) = id else {
            return self.rootPageData
        }
        guard let filter = self.folders?.filters[filterId] else {
            return nil
        }
        if let current = self.folderPageData[id] {
            current.updateFilter(filter)
            return current
        }
        let data = ChatListV2PageData(context: self.context, location: self.location, filter: filter, presentationData: self.presentationData, isSideList: self.isSideList)
        self.folderPageData[id] = data
        self.onPageDataCreated?(data)
        return data
    }

    /// A theme, strings or list font change: every page's rows (`ChatListControllerImpl.updateThemeAndStrings`).
    func updatePresentationData(_ presentationData: ChatListPresentationData) {
        self.presentationData = presentationData
        for data in self.allPageData {
            data.updatePresentationData(presentationData)
        }
    }

    /// Drops the data of folders whose pages are gone (All Chats stays).
    func retainPageData(_ ids: Set<ChatListV2FolderId>) {
        for id in Array(self.folderPageData.keys) where !ids.contains(id) {
            self.folderPageData.removeValue(forKey: id)
        }
    }

    func updateFolders(_ folders: ChatListV2FolderState, selected: ChatListV2FolderId) {
        self.folders = folders
        self.setSelectedFolder(selected)
    }

    func setSelectedFolder(_ id: ChatListV2FolderId) {
        self.selectedFolder = id
        // Made here on first selection, and a changed definition applied (`updateFolders` reaches here too).
        let data = self.pageData(for: id) ?? self.rootPageData
        self.currentHost.set(.single(data.interactionHost))
    }
}

/// The chat list v2 screen's root component (docs/superpowers/specs/2026-11-18-chat-list-v2-design.md, section 6).
final class ChatListV2ScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    /// Room above and below a fling toward the top for the first row to load, so the top edge is declared (and the
    /// header recorded) before the content reaches the header's range (design section 9).
    static let rootPreloadMargin: CGFloat = 600.0

    let context: AccountContext
    let location: ChatListControllerLocation
    let shared: ChatListV2ScreenShared

    init(context: AccountContext, location: ChatListControllerLocation, shared: ChatListV2ScreenShared) {
        self.context = context
        self.location = location
        self.shared = shared
    }

    static func ==(lhs: ChatListV2ScreenComponent, rhs: ChatListV2ScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.location != rhs.location {
            return false
        }
        if lhs.shared !== rhs.shared {
            return false
        }
        return true
    }

    final class View: UIView, UIGestureRecognizerDelegate {
        private var component: ChatListV2ScreenComponent?
        private weak var state: EmptyComponentState?
        /// Inside `update`, where an update asked for waits for the next main-queue turn (`requestUpdate`).
        private var isInUpdate = false
        private var deferredUpdate = ChatListV2DeferredUpdate<ComponentTransition>()
        #if DEBUG
        private var debugReentersOnce = false
        #endif
        private var environment: ViewControllerComponentContainer.Environment?
        /// The folders' pages: the selected one and, once the screen has appeared, its neighbours (CLCN:1170-1183).
        private var pages: [ChatListV2FolderId: ChatListV2PageView] = [:]
        /// The page whose list drives the header (only the current page has callbacks set).
        private weak var wiredPage: ChatListV2PageView?
        private(set) var headerHost: ChatListV2HeaderHost?
        private var contentsReadyDisposable: Disposable?
        /// The running flight in reference offsets, while the header follows its ticks (`TG_CHATLIST_NO_BAKE`).
        private var flightTimeline: MotionTimeline?
        private var didRunBakeProbe = false
        /// The stories pull (reference 7): the strip's 96 pt made scrollable by a drag from the top.
        private var storiesPull = ChatListV2StoriesPull()
        /// Once per drag, an overscroll reveals hidden rows (reference 7, `allowOverscrollItemExpansion`).
        private var allowOverscrollItemExpansion = false
        /// A drag on the folders' list may open the strip's focused story, once (`allowOverscrollStoryExpansion`).
        private var allowOverscrollStoryExpansion = false
        private var isShown = false
        /// Neighbour pages load once the screen has appeared, and stay while it is covered.
        private var hasAppeared = false
        private var layoutState: (size: CGSize, insets: UIEdgeInsets)?
        /// The pages, under the header: the pager's swipe is theirs alone, so the tabs and the stories strip keep their
        /// own horizontal scrolling (`ChatListContainerNode` holds the recognizer the same way).
        private let pagesContainer = UIView()

        /// The pager (reference 8): the pages' offset in widths (positive: towards the previous folder).
        private var pagerFraction: CGFloat = 0.0
        /// A swipe that caught a settling switch starts from where the pages were.
        private var pagerFractionOffset: CGFloat = 0.0
        private var isPagerDragging = false
        private var pagerRecognizer: InteractiveTransitionGestureRecognizer?
        /// A tab's switch waiting for its page's first rows (`ChatListContainerNode.pendingItemNode`).
        private var pendingSwitchId: ChatListV2FolderId?
        /// The pending switch's completion; a switch that replaces it runs it after its own.
        private var pendingSwitchCompletion: (() -> Void)?
        /// The inline forum (`ChatListV2ScreenInlineForum.swift`): its page over the list beside the avatars column,
        /// how far it has slid in (1: in place), and its swipe right that closes it.
        private var inlinePage: ChatListV2PageView?
        /// The forum that is sliding out (`setInlinePage(nil)`), until it is gone.
        private weak var departingInlinePage: ChatListV2PageView?
        /// The search covers the lists: VoiceOver skips them, a forum opened meanwhile too.
        private var pagesAccessibilityHidden = false
        private(set) var inlineFraction: CGFloat = 0.0
        private var inlinePanRecognizer: InteractiveTransitionGestureRecognizer?
        private let inlineSeparator = CALayer()
        /// A support account's list narrowed to its avatars beside a chat: its fade under the status bar.
        private var supportNarrowTopEdge: EdgeEffectView?
        private var supportListIsNarrow = false
        /// A selection change is in progress: a layout it causes leaves the pages to the caller's.
        private var suppressesPageLayout = false
        /// Search is on (the header shows its search state; `ChatListV2ScreenSearch.swift`).
        var activeSearch: ChatListNavigationBar.ActiveSearch?
        /// A pushed list's selection toolbar (the root's goes to the tab bar): drawn over the list
        /// (`ChatListControllerNode.containerLayoutUpdated`, CLCN:2026-2125).
        var toolbarData: Toolbar?
        private var toolbar: ComponentView<Empty>?
        private let pendingSwitchDisposable = MetaDisposable()

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.addSubview(self.pagesContainer)
            #if DEBUG
            // The scroll trace probe (`ChatListV2ScrollTraceProbe`): `org.telegram.chatlist.stories` opens the stories strip as a pull from the top does.
            if ChatListV2DebugSwitches.scrollTrace {
                var token: Int32 = 0
                notify_register_dispatch("org.telegram.chatlist.stories", &token, DispatchQueue.main, { [weak self] _ in
                    self?.scrollToStories(animated: false)
                })
                // `org.telegram.chatlist.reenter`: an update during which the header asks for one (the crash's re-entry, made
                // on purpose): deferred, never nested.
                var reenterToken: Int32 = 0
                notify_register_dispatch("org.telegram.chatlist.reenter", &reenterToken, DispatchQueue.main, { [weak self] _ in
                    self?.debugReentersOnce = true
                    self?.requestUpdate(transition: .immediate)
                })
            }
            #endif

            let pagerRecognizer = InteractiveTransitionGestureRecognizer(target: self, action: #selector(self.pagerGesture(_:)), allowedDirections: { [weak self] _ in
                return self?.pagerDirections() ?? []
            }, edgeWidth: .widthMultiplier(factor: 1.0 / 6.0, min: 22.0, max: 80.0))
            pagerRecognizer.delegate = self
            pagerRecognizer.delaysTouchesBegan = false
            pagerRecognizer.cancelsTouchesInView = true
            self.pagerRecognizer = pagerRecognizer
            self.pagesContainer.addGestureRecognizer(pagerRecognizer)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        deinit {
            self.contentsReadyDisposable?.dispose()
            self.pendingSwitchDisposable.dispose()
        }

        private func updateToolbar(environment: ViewControllerComponentContainer.Environment, size: CGSize, transition: ComponentTransition) {
            if let toolbarData = self.toolbarData {
                // CLCN:2026-2045: above the keyboard on a regular-width screen, and across iPhone Duo's side strip clear of a
                // bottom corner block (equal side insets keep the 20 pt margins).
                let sideInset: CGFloat = 20.0
                var panelsBottomInset: CGFloat = max(environment.safeInsets.bottom, 8.0)
                var toolbarLeftInset = sideInset
                var toolbarRightInset = sideInset
                if let layout = (environment.controller() as? ChatListV2Screen)?.currentContainerLayout {
                    panelsBottomInset = layout.insets(options: []).bottom
                    if layout.metrics.widthClass == .regular, let inputHeight = layout.inputHeight, inputHeight != 0.0 {
                        panelsBottomInset = inputHeight + 8.0
                    }
                    panelsBottomInset = max(panelsBottomInset, 8.0)
                    if layout.safeInsets.left != layout.safeInsets.right {
                        let toolbarBottomInsets = layout.bottomEdgeSideInsets()
                        toolbarLeftInset = max(sideInset, toolbarBottomInsets.left)
                        toolbarRightInset = max(sideInset, toolbarBottomInsets.right)
                    }
                }
                let toolbarHeight: CGFloat = 44.0
                let toolbarFrame = CGRect(origin: CGPoint(x: toolbarLeftInset, y: size.height - panelsBottomInset - toolbarHeight), size: CGSize(width: size.width - toolbarLeftInset - toolbarRightInset, height: toolbarHeight))
                let toolbar: ComponentView<Empty>
                var toolbarTransition = transition
                if let current = self.toolbar {
                    toolbar = current
                } else {
                    toolbar = ComponentView()
                    self.toolbar = toolbar
                    toolbarTransition = .immediate
                }
                let action: (ToolbarActionOption) -> Void = { [weak self] option in
                    (self?.environment?.controller() as? ChatListV2Screen)?.toolbarActionSelected(action: option)
                }
                let theme = environment.theme
                func item(_ value: ToolbarAction?, id: String, option: ToolbarActionOption) -> GlassControlPanelComponent.Item? {
                    return value.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: id + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? {
                                    action(option)
                                } : nil
                            )],
                            background: .panel
                        )
                    }
                }
                let _ = toolbar.update(
                    transition: toolbarTransition,
                    component: AnyComponent(GlassControlPanelComponent(
                        theme: theme,
                        leftItem: item(toolbarData.leftAction, id: "left_", option: .left),
                        centralItem: item(toolbarData.middleAction, id: "right_", option: .middle),
                        rightItem: item(toolbarData.rightAction, id: "right_", option: .right),
                        centerAlignmentIfPossible: true
                    )),
                    environment: {},
                    containerSize: toolbarFrame.size
                )
                if let toolbarView = toolbar.view {
                    if toolbarView.superview == nil {
                        self.addSubview(toolbarView)
                        toolbarView.alpha = 0.0
                    }
                    toolbarTransition.setFrame(view: toolbarView, frame: toolbarFrame)
                    transition.setAlpha(view: toolbarView, alpha: 1.0)
                }
            } else if let toolbar = self.toolbar {
                self.toolbar = nil
                if let toolbarView = toolbar.view {
                    transition.setAlpha(view: toolbarView, alpha: 0.0, completion: { [weak toolbarView] _ in
                        toolbarView?.removeFromSuperview()
                    })
                }
            }
        }

        /// The strip opened by the app (`ChatListControllerNode.scrollToStories`): as a pull from the top, the list at
        /// the strip's full height.
        func scrollToStories(animated: Bool) {
            guard let component = self.component, component.shared.storiesShown, let page = self.page else {
                return
            }
            self.storiesPull.expand(storiesShown: true)
            self.applyStoriesPull(listView: page.listView)
            page.scroll(toOffsetNearTop: -ChatListV2HeaderMetrics.storiesHeight, transition: animated ? CoreListTransition(animation: .curve(duration: 0.3, curve: .custom(0.33, 0.52, 0.25, 0.99))) : .immediate)
        }

        /// Stories vanished (CLC:2092-2094, CLCN:2666-2671): with the strip open, its inset goes and the list scrolls to
        /// its top. The inset first, so that the scroll's target is taken against the edge it ends at.
        func storiesVanished() {
            guard let page = self.page else {
                return
            }
            if self.storiesPull.storiesVanished(offset: page.listView.offset) {
                self.applyStoriesPull(listView: page.listView)
                page.scrollToTop()
            }
        }

        /// The current list's drag ends (a story opening over it).
        func cancelListPan() {
            if let pan = self.page?.listView.coreList.physicsScrollEngine?.panGestureRecognizer, pan.isEnabled {
                pan.isEnabled = false
                pan.isEnabled = true
            }
        }

        /// The search's content, above the pages and under the header (CLCN:2290-2296).
        /// Search's results go over the lists, the inline forum's included (CLCN: the search display is above both
        /// containers), and under the header.
        func insertSearchContent(_ view: UIView) {
            // Above the lists, a forum still sliding out included (its 0.4 s), and below the header.
            var topmost: UIView = self.pagesContainer
            let candidates: [UIView?] = [self.supportNarrowTopEdge, self.inlinePage, self.departingInlinePage]
            for candidate in candidates {
                if let candidate, let candidateIndex = self.subviews.firstIndex(of: candidate), let topmostIndex = self.subviews.firstIndex(of: topmost), candidateIndex > topmostIndex {
                    topmost = candidate
                }
            }
            self.insertSubview(view, aboveSubview: topmost)
        }

        /// The lists leave VoiceOver while search is on.
        func setPagesAccessibilityHidden(_ hidden: Bool) {
            self.pagesAccessibilityHidden = hidden
            self.pagesContainer.accessibilityElementsHidden = hidden
            // The inline forum's page too (CLCN:2274-2275).
            self.inlinePage?.accessibilityElementsHidden = hidden
        }

        /// The current page.
        var page: ChatListV2PageView? {
            guard let component = self.component else {
                return nil
            }
            return self.pages[component.shared.selectedFolder]
        }

        /// The screen lays itself out again: at once, or, asked for from inside `update`, on the next main-queue turn. Its
        /// host traps on an update asked for meanwhile, and a page's pass reaches here synchronously: a list's offset report
        /// changes its page's state (the hidden row's reveal, the visible rows), which the header model follows
        /// (`headerContentUpdated`). The crash of 2026-11 (a pull revealing the hidden archive in the frame a row left the
        /// screen). Kept, not dropped: this update laid the header out with the model's previous content.
        private func requestUpdate(transition: ComponentTransition) {
            guard self.isInUpdate else {
                self.state?.updated(transition: transition)
                return
            }
            #if DEBUG
            if ChatListV2DebugSwitches.scrollTrace {
                NSLog("CL-DEFER an update asked for inside the screen's update (animated=%d)", transition.animation.isImmediate ? 0 : 1)
            }
            #endif
            if self.deferredUpdate.keep(transition, isImmediate: { $0.animation.isImmediate }) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let transition = self.deferredUpdate.take() else {
                        return
                    }
                    self.requestUpdate(transition: transition)
                }
            }
        }

        func update(component: ChatListV2ScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            self.isInUpdate = true
            defer {
                self.isInUpdate = false
            }
            #if DEBUG
            if self.debugReentersOnce {
                self.debugReentersOnce = false
                NSLog("CL-REENTER asking for an update from inside the screen's update")
                component.shared.onStoriesUpdated?(.immediate)
            }
            #endif
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            let isFirstUpdate = self.component == nil
            self.component = component
            self.state = state
            self.environment = environment

            self.backgroundColor = environment.theme.chatList.backgroundColor

            if isFirstUpdate {
                component.shared.onStoriesUpdated = { [weak self] transition in
                    self?.requestUpdate(transition: transition)
                }
                component.shared.onFoldersUpdated = { [weak self] transition in
                    self?.requestUpdate(transition: transition)
                }
                component.shared.switchToFolder = { [weak self] id, completion in
                    if let self {
                        self.switchToFolder(id, completion: completion)
                    } else {
                        completion?()
                    }
                }
            }

            let headerHost: ChatListV2HeaderHost
            if let current = self.headerHost {
                headerHost = current
            } else {
                headerHost = ChatListV2HeaderHost(context: component.context, model: component.shared.headerModel, previousItemPresent: { [weak self] in
                    return (self?.environment?.controller() as? ChatListV2Screen)?.previousItem != nil
                }, backPressed: { [weak self] in
                    let _ = (self?.environment?.controller()?.navigationController as? NavigationController)?.popViewController(animated: true)
                })
                headerHost.onSecondaryBack = { [weak self] in
                    (self?.environment?.controller() as? ChatListV2Screen)?.setInlineChatList(location: nil, animated: true)
                }
                headerHost.onOpenStatusSetup = { [weak self] sourceView in
                    (self?.environment?.controller() as? ChatListV2Screen)?.openStatusSetup(sourceView: sourceView)
                }
                headerHost.onActivateSearch = { [weak self] searchContentNode in
                    guard let self, let screen = self.environment?.controller() as? ChatListV2Screen else {
                        return
                    }
                    var isForum = false
                    if case .forum = screen.effectiveLocation {
                        isForum = true
                    }
                    screen.activateSearch(filter: isForum ? .topics : .chats, query: nil, searchContentNode: searchContentNode)
                }
                self.headerHost = headerHost
            }
            headerHost.storySubscriptions = component.shared.storySubscriptions
            headerHost.activeSearch = self.activeSearch
            headerHost.uploadProgress = component.shared.storyUploadProgress
            if let screen = environment.controller() as? ChatListV2Screen {
                headerHost.secondaryModel = self.inlinePage != nil ? screen.inlineHeaderModel : nil
            }
            headerHost.secondaryTransition = self.inlineFraction
            let supportNarrowList = (environment.controller() as? ChatListV2Screen)?.supportNarrowList
            headerHost.supportNarrowList = supportNarrowList
            if self.supportListIsNarrow != (supportNarrowList != nil) {
                self.supportListIsNarrow = supportNarrowList != nil
                for (_, page) in self.pages {
                    page.supportKeepsRowsOnNextInsetChange = self.supportListIsNarrow
                }
            }
            headerHost.onAllowAutomaticOrder = { [weak screen = environment.controller() as? ChatListV2Screen] in
                screen?.allowAutomaticOrder()
            }
            // iPhone Duo: the header's back and icon buttons go into the side strip, above the vertical tab bar when
            // this list is a tab (spec 2026-10-06). A preview's layout is not the screen's.
            if let screen = environment.controller() as? ChatListV2Screen, !screen.previewing, let layout = screen.currentContainerLayout {
                let reservedBelow = (screen.parent as? TabBarController)?.verticalTabBarFrame(for: layout)
                headerHost.sideColumn = sideColumnRegion(layout: layout, minY: (layout.statusBarHeight ?? 0.0) + 8.0, reservedBelow: reservedBelow)
                headerHost.onOpenSideColumnOverflow = { [weak screen] sourceView, items in
                    screen?.openSideColumnOverflowMenu(sourceView: sourceView, items: items)
                }
            } else {
                headerHost.sideColumn = nil
            }
            let headerPanels = (environment.controller() as? ChatListV2Screen)?.headerPanels(isTablet: environment.deviceMetrics.type == .tablet)
            let searchAccessory = (environment.controller() as? ChatListV2Screen)?.sideListSearchAccessory()
            // The search's results start below the tags when they show (CLCN:1786-1789).
            ((environment.controller() as? ChatListV2Screen)?.v2SearchDisplayController?.contentNode as? ChatListSearchContainerNode)?.additionalTopInset = searchAccessory == nil ? 0.0 : ChatListTopicIconTagsComponent.slotHeight
            let headerHeight = headerHost.update(environment: environment, size: availableSize, headerPanels: headerPanels, searchAccessory: searchAccessory, transition: transition)
            if let headerView = headerHost.view.view, headerView.superview == nil {
                self.addSubview(headerView)
            }
            (environment.controller() as? ChatListV2Screen)?.setupStoryActions()
            if let bake = headerHost.bake, bake.isBaked {
                if headerHost.updateChangedPass {
                    // The header's pass changed (a layout, its stories, its content): the running recording records it
                    // again.
                    bake.rebake()
                    self.logBake(bake)
                } else if ChatListV2DebugSwitches.logsBakes {
                    // An update that changed nothing it draws (most of the chat list's data traffic) records nothing.
                    NSLog("CHATLIST-BAKE skipped: the update changed nothing the header draws")
                }
            }

            let insets = UIEdgeInsets(top: headerHeight, left: environment.safeInsets.left, bottom: environment.safeInsets.bottom, right: environment.safeInsets.right)
            self.layoutState = (availableSize, insets)
            self.pagesContainer.frame = CGRect(origin: CGPoint(), size: availableSize)
            // Folder reorder dims the pages and takes their touches (`ChatListContainerNode.update`).
            let isReorderingFolders = (environment.controller() as? ChatListV2Screen)?.isReorderingFolders ?? false
            transition.setAlpha(view: self.pagesContainer, alpha: isReorderingFolders ? 0.5 : 1.0)
            self.pagesContainer.isUserInteractionEnabled = !isReorderingFolders
            if !self.suppressesPageLayout {
                self.updatePages(transition: transition)
            }
            self.updateInlinePage(environment: environment, size: availableSize, headerHeight: headerHeight, transition: transition)
            self.updateToolbar(environment: environment, size: availableSize, transition: transition)

            return availableSize
        }

        // MARK: Pages

        /// Makes the pages that should exist, drops the others, wires the current one and lays them out side by side.
        private func updatePages(transition: ComponentTransition) {
            guard let component = self.component, let (size, insets) = self.layoutState else {
                return
            }
            let shared = component.shared
            let selected = shared.selectedFolder
            var ids: [ChatListV2FolderId]
            if self.hasAppeared, let folders = shared.folders {
                ids = chatListV2PageIds(order: folders.order, selected: selected)
            } else {
                ids = []
            }
            if !ids.contains(selected) {
                ids.append(selected)
            }
            if let pendingSwitchId = self.pendingSwitchId, !ids.contains(pendingSwitchId) {
                ids.append(pendingSwitchId)
            }
            for id in ids {
                let _ = self.ensurePage(id)
            }
            for (id, page) in self.pages where !ids.contains(id) {
                page.removeFromSuperview()
                self.pages.removeValue(forKey: id)
            }
            shared.retainPageData(Set(ids))

            if let page = self.page, self.wiredPage !== page {
                if let wiredPage = self.wiredPage {
                    self.unwire(wiredPage)
                }
                self.wire(page)
            }
            self.layoutPages(size: size, insets: insets, transition: transition)
        }

        /// The folder's page, made (and laid out) on first use.
        private func ensurePage(_ id: ChatListV2FolderId) -> ChatListV2PageView? {
            guard let component = self.component, let data = component.shared.pageData(for: id) else {
                return nil
            }
            // A folder's page keeps its data for life: a changed definition updates the data in place, and data goes only
            // with its page (`updatePages`).
            if let page = self.pages[id] {
                return page
            }
            let page = ChatListV2PageView(data: data, preloadMargin: ChatListV2ScreenComponent.rootPreloadMargin)
            page.onFirstContent = { [weak self, weak page] in
                guard let self, let page else {
                    return
                }
                if page === self.page {
                    // The list opens with the search field folded (reference 7); the chat side list's shown (CLCN:2012).
                    page.listView.scroll(toOffset: page.data.interactionHost.isSideList || self.supportListIsNarrow ? 0.0 : ChatListV2HeaderMetrics.initialOffset, transition: .immediate)
                } else {
                    self.matchToHeader(page)
                }
            }
            if let screen = self.environment?.controller() as? ChatListV2Screen {
                page.onEmptyAction = { [weak screen] filter in
                    screen?.emptyListAction(filter: filter)
                }
                page.onSecondaryEmptyAction = { [weak screen] in
                    screen?.secondaryEmptyAction()
                }
                page.onOpenArchiveSettings = { [weak screen] in
                    screen?.openArchiveSettings()
                }
                page.onBecameEmpty = { [weak screen] in
                    screen?.listBecameEmpty()
                }
            }
            self.pages[id] = page
            self.pagesContainer.addSubview(page)
            if case .all = id {
                self.rootPreloadItems.set(page.preloadItems.get())
            }
            if let (size, insets) = self.layoutState {
                page.frame = self.pageFrame(id: id, size: size)
                page.update(size: size, insets: insets, transition: .immediate)
            }
            page.setIsShown(self.isShown && id == component.shared.selectedFolder)
            return page
        }

        private func pageFrame(id: ChatListV2FolderId, size: CGSize) -> CGRect {
            guard let component = self.component else {
                return CGRect(origin: CGPoint(), size: size)
            }
            let order = component.shared.folders?.order ?? [.all]
            let selectedIndex = order.firstIndex(of: component.shared.selectedFolder) ?? 0
            let index = order.firstIndex(of: id) ?? selectedIndex
            return CGRect(origin: CGPoint(x: (CGFloat(index - selectedIndex) + self.pagerFraction) * size.width, y: 0.0), size: size)
        }

        private func layoutPages(size: CGSize, insets: UIEdgeInsets, transition: ComponentTransition) {
            for (id, page) in self.pages {
                transition.setFrame(view: page, frame: self.pageFrame(id: id, size: size))
                // VoiceOver reads the current page only (`ChatListContainerNode.applyItemNodeAsCurrent`, CLCN:189-192).
                page.accessibilityElementsHidden = page !== self.page
                // The current page's pass reports its offset, which applies the header laid out above.
                page.update(size: size, insets: insets, transition: page === self.page ? CoreListTransition(transition.containedViewLayoutTransition) : .immediate)
            }
        }

        /// A swipe's frame: the pages only move. Their size and insets are the last layout's, so their lists' passes
        /// (`layoutPages`: a full CoreList pass over up to 160 rows per page, and the current page's header report) would
        /// change nothing and cost about 2.4 ms per frame on the simulator, several times that on a phone. A neighbour
        /// whose rows moved is matched by `matchNeighbours`, which scrolls only a page that needs it.
        private func movePages(size: CGSize, transition: ComponentTransition) {
            for (id, page) in self.pages {
                transition.setFrame(view: page, frame: self.pageFrame(id: id, size: size))
            }
        }

        /// A page that is not current goes where switching to it leaves the header as it is (CLCN:825-842).
        private func matchToHeader(_ page: ChatListV2PageView) {
            guard let current = self.page, page !== current else {
                return
            }
            // The open stories strip goes with the header: the page takes the current one's stories inset first, so a
            // negative offset can land (the old container's `tempTopInset` is shared the same way).
            if page.listView.storiesInset != current.listView.storiesInset {
                page.listView.setStoriesInset(current.listView.storiesInset)
            }
            if let offset = chatListV2MatchedOffset(current: current.listView.offset, other: page.listView.offset) {
                page.scroll(toOffsetNearTop: offset, transition: .immediate)
            }
        }

        private func matchNeighbours() {
            for (_, page) in self.pages where page !== self.page {
                self.matchToHeader(page)
            }
        }

        /// Makes `id` current: its list drives the header from now on. Setting the selection can lay the screen out
        /// at once (the header model follows the current page synchronously), so a caller that keeps the outgoing page
        /// takes it out of `pages` first and passes it here.
        private func makeCurrent(_ id: ChatListV2FolderId, previous explicitPrevious: ChatListV2PageView? = nil) {
            guard let component = self.component, component.shared.selectedFolder != id else {
                return
            }
            let previous = explicitPrevious ?? self.page
            if let bake = self.headerHost?.bake, bake.isBaked, let previous {
                bake.end(at: chatListV2HeaderInput(previous.listView.offset))
            }
            previous?.selectionRecognizer.cancel()
            previous?.setIsShown(false)
            self.suppressesPageLayout = true
            component.shared.setSelectedFolder(id)
            self.suppressesPageLayout = false
            if let page = self.page {
                if let wiredPage = self.wiredPage {
                    self.unwire(wiredPage)
                }
                self.wire(page)
                page.setIsShown(self.isShown)
                self.applyStoriesPull(listView: page.listView)
                self.headerHost?.apply(offset: page.listView.offset, transition: .immediate)
            }
            // On the next turn: it can lay the screen out, which must not happen inside the switch.
            DispatchQueue.main.async { [weak self] in
                (self?.environment?.controller() as? ChatListV2Screen)?.folderBecameCurrent(id)
            }
            // The caller lays the screen out again with its own transition (the tabs and the header follow): a layout
            // from here would run inside the switch, before the caller has placed the outgoing page.
        }

        /// A tab's tap (`ChatListContainerNode.switchToFilter`): the selected tab scrolls to top; another switches with a
        /// 0.35 s spring once its page has rows. `completion` runs once the folder is current, or at once when there is
        /// nothing to switch to; a pending switch that this one replaces has its completion run first, when this one's
        /// does (the tab of the selected folder replaces nothing).
        func switchToFolder(_ id: ChatListV2FolderId, completion ownCompletion: (() -> Void)? = nil) {
            guard let component = self.component else {
                ownCompletion?()
                return
            }
            if id == component.shared.selectedFolder {
                self.scrollToTop()
                ownCompletion?()
                return
            }
            let replacedCompletion = self.pendingSwitchCompletion
            self.pendingSwitchCompletion = nil
            let completion: (() -> Void)?
            if ownCompletion == nil && replacedCompletion == nil {
                completion = nil
            } else {
                completion = {
                    replacedCompletion?()
                    ownCompletion?()
                }
            }
            (self.environment?.controller() as? ChatListV2Screen)?.dismissAllUndoControllers()
            self.pendingSwitchId = nil
            self.pendingSwitchDisposable.set(nil)
            guard let data = component.shared.pageData(for: id) else {
                completion?()
                return
            }
            if data.current != nil {
                self.finishSwitch(to: id)
                completion?()
            } else {
                self.pendingSwitchId = id
                self.pendingSwitchCompletion = completion
                // The page exists (laid out off screen) while its rows load.
                self.requestUpdate(transition: .immediate)
                self.pendingSwitchDisposable.set((data.dataReady.get()
                |> filter { $0 }
                |> take(1)
                |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                    guard let self, self.pendingSwitchId == id else {
                        return
                    }
                    self.pendingSwitchId = nil
                    let completion = self.pendingSwitchCompletion
                    self.pendingSwitchCompletion = nil
                    self.finishSwitch(to: id)
                    completion?()
                }))
            }
        }

        private func finishSwitch(to id: ChatListV2FolderId) {
            guard let component = self.component, let (size, _) = self.layoutState else {
                return
            }
            let order = component.shared.folders?.order ?? [.all]
            let previousId = component.shared.selectedFolder
            let previousIndex = order.firstIndex(of: previousId) ?? 0
            let index = order.firstIndex(of: id) ?? previousIndex
            let wasLoaded = self.pages[id] != nil
            guard let page = self.ensurePage(id) else {
                return
            }
            if !wasLoaded || abs(page.frame.minX) > size.width * 1.5 {
                // A page from further away comes in from one width beside the screen.
                page.frame = CGRect(origin: CGPoint(x: index < previousIndex ? -size.width : size.width, y: 0.0), size: size)
            }
            self.matchToHeader(page)
            // A page that stops being a neighbour slides out one width and goes (`switchToFilter`, CLCN:1055-1070); a
            // neighbour stays, laid out beside the new page. Taken out of the pages before the switch, whose layout
            // would drop it.
            var outgoingPage: ChatListV2PageView?
            let previousPage = self.pages[previousId]
            if !chatListV2PageIds(order: order, selected: id).contains(previousId) {
                outgoingPage = self.pages.removeValue(forKey: previousId)
            }
            self.makeCurrent(id, previous: previousPage)
            self.pagerFraction = 0.0
            let transition = ComponentTransition(animation: .curve(duration: 0.35, curve: .spring))
            if let previousPage = outgoingPage {
                let direction: CGFloat = index < previousIndex ? 1.0 : -1.0
                transition.setFrame(view: previousPage, frame: CGRect(origin: CGPoint(x: direction * size.width, y: 0.0), size: size), completion: { [weak previousPage] _ in
                    previousPage?.removeFromSuperview()
                })
            }
            self.requestUpdate(transition: transition)
            self.headerHost?.tabsView?.updateTabSwitchFraction(fraction: 0.0, isDragging: false, transition: transition)
            self.pinnedFractionMaybeChanged(transition: transition)
        }

        // MARK: The inline forum (CLCN:2533-2650, 1410-1510)

        func setInlinePage(data: ChatListV2PageData?, headerModel: ChatListV2HeaderModel?, animated: Bool) {
            guard let (size, _) = self.layoutState else {
                return
            }
            if let previous = self.inlinePage {
                self.inlinePage = nil
                self.departingInlinePage = previous
                previous.setIsShown(false)
                previous.selectionRecognizer.cancel()
                previous.accessibilityElementsHidden = true
                let transition: ComponentTransition = animated ? ComponentTransition(animation: .curve(duration: 0.4, curve: .spring)) : .immediate
                transition.setPosition(view: previous, position: CGPoint(x: previous.center.x + previous.bounds.width + UIScreenPixel, y: previous.center.y), completion: { [weak self, weak previous] _ in
                    previous?.removeFromSuperview()
                    if let self, self.departingInlinePage === previous {
                        self.departingInlinePage = nil
                    }
                })
            }
            if let data {
                let page = ChatListV2PageView(data: data, preloadMargin: ChatListV2ScreenComponent.rootPreloadMargin)
                // The header follows this list each frame (no recording for it).
                page.listView.coreList.physicsScrollEngine?.decelerationMode = .stepped
                page.backgroundColor = self.environment?.theme.chatList.backgroundColor
                page.accessibilityElementsHidden = self.pagesAccessibilityHidden
                page.onFirstContent = { [weak self, weak page] in
                    guard let self, let page else {
                        return
                    }
                    // At the header's fold as it is (CLCN:2596-2600).
                    let headerOffset = self.page.flatMap { chatListV2HeaderInput($0.listView.offset) } ?? ChatListV2HeaderMetrics.searchFold
                    page.listView.scroll(toOffset: max(0.0, headerOffset), transition: .immediate)
                }
                self.wireInline(page)
                if let screen = self.environment?.controller() as? ChatListV2Screen {
                    page.onEmptyAction = { [weak screen] filter in
                        screen?.emptyListAction(filter: filter)
                    }
                }
                let inlinePanRecognizer = InteractiveTransitionGestureRecognizer(target: self, action: #selector(self.inlinePanGesture(_:)), allowedDirections: { [weak self] _ in
                    return self?.inlinePage != nil ? [.rightCenter] : []
                }, edgeWidth: .widthMultiplier(factor: 1.0 / 6.0, min: 22.0, max: 80.0))
                inlinePanRecognizer.delegate = self
                inlinePanRecognizer.delaysTouchesBegan = false
                inlinePanRecognizer.cancelsTouchesInView = true
                page.addGestureRecognizer(inlinePanRecognizer)
                self.inlinePanRecognizer = inlinePanRecognizer

                self.insertSubview(page, aboveSubview: self.pagesContainer)
                page.frame = CGRect(origin: CGPoint(x: size.width, y: 0.0), size: size)
                self.inlinePage = page
                page.setIsShown(self.isShown)
                self.inlineFraction = 1.0
                self.inlineAwaitsPinnedFraction = true
                // An open strip closes (CLCN:2546-2549).
                if let headerView = self.headerHost?.headerView, headerView.storiesUnlocked, let current = self.page {
                    current.scroll(toOffsetNearTop: 0.0, transition: .spring(duration: 0.5))
                }
                self.requestUpdate(transition: animated ? ComponentTransition(animation: .curve(duration: 0.5, curve: .spring)) : .immediate)
            } else {
                self.inlineFraction = 0.0
                self.requestUpdate(transition: animated ? ComponentTransition(animation: .curve(duration: 0.4, curve: .spring)) : .immediate)
            }
        }

        private func updateInlinePage(environment: ViewControllerComponentContainer.Environment, size: CGSize, headerHeight: CGFloat, transition: ComponentTransition) {
            var highlighted: ChatListHighlightedLocation?
            if let inlinePage = self.inlinePage {
                let inlineSideInset = environment.safeInsets.left + 72.0
                var frame = CGRect(origin: CGPoint(x: inlineSideInset, y: 0.0), size: CGSize(width: size.width - inlineSideInset, height: size.height))
                frame.origin.x += (1.0 - self.inlineFraction) * frame.width
                transition.setFrame(view: inlinePage, frame: frame)
                inlinePage.backgroundColor = environment.theme.chatList.backgroundColor
                inlinePage.update(size: frame.size, insets: UIEdgeInsets(top: headerHeight, left: 0.0, bottom: environment.safeInsets.bottom, right: environment.safeInsets.right), transition: .immediate)
                if self.inlineSeparator.superlayer !== inlinePage.layer {
                    inlinePage.layer.addSublayer(self.inlineSeparator)
                }
                self.inlineSeparator.backgroundColor = environment.theme.rootController.navigationBar.separatorColor.cgColor
                self.inlineSeparator.frame = CGRect(origin: CGPoint(x: -UIScreenPixel, y: 0.0), size: CGSize(width: UIScreenPixel, height: frame.height))
                if case let .forum(peerId) = inlinePage.data.interactionHost.location {
                    highlighted = ChatListHighlightedLocation(location: .peer(id: peerId), progress: self.inlineFraction)
                }
            }
            var columnFraction = self.inlineFraction
            if let screen = environment.controller() as? ChatListV2Screen, screen.context.supportContext != nil {
                // Beside a chat the rows are the inline forum's column too, on every folder's page (CLCN:2280).
                var narrowLocation: ChatListHighlightedLocation?
                if let supportNarrowList = screen.supportNarrowList {
                    columnFraction = supportNarrowList.progress
                    narrowLocation = ChatListHighlightedLocation(location: highlighted?.location ?? .peer(id: supportNarrowList.peerId), progress: columnFraction)
                    highlighted = narrowLocation
                }
                for (_, page) in self.pages where page !== self.page {
                    page.setInlineNavigationLocation(narrowLocation, animated: false)
                }
                self.updateSupportNarrowTopEdge(environment: environment, width: size.width, narrowList: screen.supportNarrowList)
            }
            self.page?.setInlineNavigationLocation(highlighted, animated: !transition.animation.isImmediate)
            // The avatars column takes the pinned rows' colour as the forum slides in (CLCN:851-857).
            transition.setBackgroundColor(view: self.pagesContainer, color: environment.theme.chatList.backgroundColor.mixedWith(environment.theme.chatList.pinnedItemBackgroundColor, alpha: columnFraction))
            self.applyHeaderOffset(transition: transition)
            // The forum's slide and its rows tint the header's edge (CLCN:2583).
            self.pinnedFractionMaybeChanged(transition: transition)
        }

        /// The narrow list's rows fade under the status bar, where its header was (CLCN:2282-2296).
        private func updateSupportNarrowTopEdge(environment: ViewControllerComponentContainer.Environment, width: CGFloat, narrowList: ChatListV2SupportNarrowList?) {
            guard let narrowList, !narrowList.isRevealed else {
                self.supportNarrowTopEdge?.isHidden = true
                return
            }
            let topEdge: EdgeEffectView
            if let current = self.supportNarrowTopEdge {
                topEdge = current
            } else {
                topEdge = EdgeEffectView()
                topEdge.isUserInteractionEnabled = false
                self.supportNarrowTopEdge = topEdge
                self.insertSubview(topEdge, aboveSubview: self.pagesContainer)
            }
            let frame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: environment.fullStatusBarHeight + 12.0))
            topEdge.frame = frame
            topEdge.update(content: environment.theme.chatList.backgroundColor, rect: frame, edge: .top, edgeSize: frame.height, transition: .immediate)
            topEdge.isHidden = false
        }

        /// The header follows the list and the inline forum blended by the slide (CLCN:1928-1950).
        private func applyHeaderOffset(transition: ComponentTransition) {
            guard let inlinePage = self.inlinePage, let page = self.page else {
                return
            }
            let mainOffset = chatListV2HeaderInput(page.listView.offset)
            let inlineOffset = chatListV2HeaderInput(inlinePage.listView.offset)
            let offset = mainOffset * (1.0 - self.inlineFraction) + inlineOffset * self.inlineFraction
            self.headerHost?.apply(offset: .known(offset), transition: transition)
        }

        @objc private func inlinePanGesture(_ recognizer: InteractiveTransitionGestureRecognizer) {
            guard let inlinePage = self.inlinePage else {
                return
            }
            switch recognizer.state {
            case .changed:
                let translation = recognizer.translation(in: self).x
                self.inlineFraction = 1.0 - max(0.0, min(1.0, translation / inlinePage.bounds.width))
                self.requestUpdate(transition: .immediate)
            case .ended, .cancelled:
                let translation = recognizer.translation(in: self).x
                let velocity = recognizer.velocity(in: self).x
                var closes = false
                if abs(velocity) > 10.0 {
                    closes = translation > 0.0 && velocity > 0.0
                } else if abs(translation) > inlinePage.bounds.width / 2.0 {
                    closes = translation > inlinePage.bounds.width / 2.0
                }
                if closes {
                    (self.environment?.controller() as? ChatListV2Screen)?.setInlineChatList(location: nil, animated: true)
                } else {
                    self.inlineFraction = 1.0
                    self.requestUpdate(transition: ComponentTransition(animation: .curve(duration: 0.4, curve: .spring)))
                }
            default:
                break
            }
        }

        // MARK: The pager (CLCN:559-823)

        private func pagerDirections() -> InteractiveTransitionGestureRecognizerDirections {
            guard let component = self.component, let page = self.page, self.inlinePage == nil, !self.supportListIsNarrow else {
                return []
            }
            let order = component.shared.folders?.order ?? [.all]
            let isRoot: Bool
            if case .chatList(.root) = component.location {
                isRoot = true
            } else {
                isRoot = false
            }
            let directions = chatListV2PagerDirections(
                folderCount: order.count,
                storyPostingAvailable: (self.environment?.controller() as? ChatListV2Screen)?.isStoryPostingAvailable ?? false,
                hasActiveCall: component.context.sharedContext.callManager?.hasActiveCall ?? false,
                isRoot: isRoot,
                offset: page.listView.offset,
                storiesInset: page.listView.storiesInset,
                isListMoving: page.listView.isMoving,
                firstFolderSelected: order.first == component.shared.selectedFolder,
                isEditing: page.data.interactionHost.currentState.editing,
                lastFolderSelected: order.last == component.shared.selectedFolder,
                // Where this list is a tab and the tab bar takes swipes in this layout (compact, the horizontal bar), the
                // outward swipes are the tab bar's; anywhere else as before, the story camera included.
                leavesOutwardSwipesToTabs: (self.environment?.controller()?.parent as? TabBarController)?.takesSwipesBetweenTabs ?? false
            )
            return ChatListV2ScreenComponent.View.recognizerDirections(directions)
        }

        private static func recognizerDirections(_ directions: ChatListV2PagerDirections) -> InteractiveTransitionGestureRecognizerDirections {
            switch directions {
            case .none:
                return []
            case .both:
                return [.leftCenter, .rightCenter]
            case .towardsNext:
                return [.leftCenter]
            case .towardsPrevious:
                return [.rightCenter]
            case .rightFromLeftEdge:
                return [.rightEdge]
            }
        }

        /// What the folder pager leaves to the tab bar's swipe between tabs, for a touch at `point` in this view
        /// (`ChatListV2Screen.tabBarSwipeAllowedDirections`, as `ChatListControllerNode.tabBarSwipeAllowedDirections`):
        /// only on the lists, not on the header over them nor on a forum list sliding out over them, with no forum list
        /// in and no search; then `chatListV2TabSwipeDirections`. The pager's settle after a release, a tab tap's
        /// switch and a switch waiting for its rows do not hold it back, as on the old screen: the pager then leaves
        /// the outward swipes already, and a refusal here would leave them to the row under the finger.
        func tabBarSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
            guard let component = self.component, let page = self.page, self.inlinePage == nil, !self.supportListIsNarrow, self.activeSearch == nil else {
                return []
            }
            guard let hitView = self.hitTest(point, with: nil), hitView.isDescendant(of: self.pagesContainer) else {
                return []
            }
            let order = component.shared.folders?.order ?? [.all]
            let isRoot: Bool
            if case .chatList(.root) = component.location {
                isRoot = true
            } else {
                isRoot = false
            }
            // The pager's own drag: no new touch begins a swipe then.
            let isPagerMoving = self.isPagerDragging || !self.pagerFraction.isZero
            return ChatListV2ScreenComponent.View.recognizerDirections(chatListV2TabSwipeDirections(
                folderCount: order.count,
                isRoot: isRoot,
                offset: page.listView.offset,
                storiesInset: page.listView.storiesInset,
                firstFolderSelected: order.first == component.shared.selectedFolder,
                lastFolderSelected: order.last == component.shared.selectedFolder,
                isEditing: page.data.interactionHost.currentState.editing,
                isPagerMoving: isPagerMoving
            ))
        }


        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return false
        }

        /// Every other pan (the list's scroll, a pushed screen's) waits for the pager to fail.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if otherGestureRecognizer is InteractiveTransitionGestureRecognizer {
                return false
            }
            return otherGestureRecognizer is UIPanGestureRecognizer
        }

        @objc private func pagerGesture(_ recognizer: InteractiveTransitionGestureRecognizer) {
            guard let component = self.component, let (size, insets) = self.layoutState, let screen = self.environment?.controller() as? ChatListV2Screen else {
                return
            }
            // One folder, and the story camera: the pager's drag is only the camera's.
            let folders = component.shared.folders
            let order = folders?.order ?? [.all]
            guard let selectedIndex = order.firstIndex(of: component.shared.selectedFolder) else {
                return
            }
            let maxIndex = folders?.maxIndex ?? 0
            let canOpenStoryCamera = chatListV2PagerOpensStoryCamera(
                isCompact: self.environment?.metrics.widthClass == .compact,
                firstFolderSelected: order.first == component.shared.selectedFolder,
                allowsRightward: !recognizer.currentAllowedDirections.intersection(.right).isEmpty,
                storyPostingAvailable: screen.isStoryPostingAvailable,
                hasActiveCall: component.context.sharedContext.callManager?.hasActiveCall ?? false
            )
            let hasLiveStream = canOpenStoryCamera && screen.chatListHeaderView()?.storyPeerListView()?.isLiveStreaming == true
            switch recognizer.state {
            case .began:
                screen.dismissAllUndoControllers()
                self.pagerFractionOffset = 0.0
                let presentedFraction = self.page?.layer.presentation().flatMap { $0.frame.minX / size.width } ?? 0.0
                if canOpenStoryCamera, !hasLiveStream, self.pagerFraction.isZero, abs(presentedFraction) <= 0.001 {
                    let translation = recognizer.translation(in: self)
                    if translation.x > 0.0 || (translation.x.isZero && recognizer.velocity(in: self).x > 0.0) {
                        screen.storyCameraPanGestureChanged(transitionFraction: translation.x / size.width)
                        if screen.hasStoryCameraTransition {
                            return
                        }
                    }
                }
                if abs(presentedFraction) > 0.001 {
                    // A swipe caught a settling switch: it goes on from where the pages are.
                    self.pagerFractionOffset = presentedFraction
                    for (_, page) in self.pages {
                        page.layer.removeAllAnimations()
                    }
                }
                self.matchNeighbours()
                self.pagerFraction = self.pagerFractionOffset
                self.isPagerDragging = true
                self.layoutPages(size: size, insets: insets, transition: .immediate)
                self.headerHost?.tabsView?.updateTabSwitchFraction(fraction: self.pagerFraction, isDragging: true, transition: .immediate)
            case .changed:
                #if DEBUG
                let changedStart = CACurrentMediaTime()
                defer {
                    if ChatListV2DebugSwitches.scrollTrace {
                        NSLog("CL-PAGER changed %.2f ms pages=%ld fraction=%.3f", (CACurrentMediaTime() - changedStart) * 1000.0, self.pages.count, self.pagerFraction)
                    }
                }
                #endif
                let translation = recognizer.translation(in: self).x
                if canOpenStoryCamera {
                    if hasLiveStream {
                        if translation >= 30.0 {
                            recognizer.cancel()
                            screen.displayContinueLiveStream()
                        }
                        return
                    }
                    let cameraIsAlreadyOpened = screen.hasStoryCameraTransition
                    if selectedIndex <= 0 && translation > 0.0 {
                        self.pagerFractionOffset = 0.0
                        screen.storyCameraPanGestureChanged(transitionFraction: translation / size.width)
                    } else if translation <= 0.0 && cameraIsAlreadyOpened {
                        screen.storyCameraPanGestureChanged(transitionFraction: 0.0)
                    }
                    if cameraIsAlreadyOpened || (screen.hasStoryCameraTransition && self.pagerFraction.isZero && self.pagerFractionOffset.isZero && !self.isPagerDragging) {
                        return
                    }
                }
                var fraction = chatListV2PagerFraction(translation: translation, width: size.width, selectedIndex: selectedIndex, maxIndex: maxIndex, storyCamera: canOpenStoryCamera)
                var transition: ComponentTransition = .immediate
                if selectedIndex >= maxIndex && translation < 0.0, let limit = folders?.limit, selectedIndex >= Int(limit) - 1 {
                    // Past a non-premium account's last folder: the premium limit screen instead.
                    fraction = 0.0
                    self.pagerFractionOffset = 0.0
                    recognizer.isEnabled = false
                    recognizer.isEnabled = true
                    transition = ComponentTransition(animation: .curve(duration: 0.45, curve: .spring))
                    (self.environment?.controller() as? ChatListV2Screen)?.displayFolderLimit()
                }
                self.pagerFraction = fraction + self.pagerFractionOffset
                // On every change: a neighbour's rows can load or move at any point of the swipe.
                self.matchNeighbours()
                self.movePages(size: size, transition: transition)
                self.headerHost?.tabsView?.updateTabSwitchFraction(fraction: self.pagerFraction, isDragging: true, transition: transition)
                self.pinnedFractionMaybeChanged(transition: transition)
            case .ended, .cancelled:
                let translation = recognizer.translation(in: self).x
                let velocity = recognizer.velocity(in: self).x
                if screen.hasStoryCameraTransition {
                    // The camera finishes opening or closes from where the finger left it; the pages come back.
                    let wasDragging = self.isPagerDragging
                    self.isPagerDragging = false
                    if !self.pagerFraction.isZero || !self.pagerFractionOffset.isZero {
                        self.pagerFraction = 0.0
                        self.pagerFractionOffset = 0.0
                        self.layoutPages(size: size, insets: insets, transition: .immediate)
                    }
                    let cancelled = recognizer.state == .cancelled
                    screen.storyCameraPanGestureEnded(transitionFraction: cancelled ? 0.0 : translation / size.width, velocity: cancelled ? 0.0 : velocity)
                    if wasDragging {
                        self.headerHost?.tabsView?.updateTabSwitchFraction(fraction: 0.0, isDragging: false, transition: .immediate)
                        self.pinnedFractionMaybeChanged(transition: .immediate)
                    }
                    return
                }
                let index = chatListV2PagerReleaseIndex(translation: translation, velocity: velocity, width: size.width, selectedIndex: selectedIndex, maxIndex: maxIndex)
                self.isPagerDragging = false
                if index != selectedIndex, index < order.count {
                    let id = order[index]
                    if let page = self.pages[id] {
                        self.matchToHeader(page)
                    }
                    self.makeCurrent(id)
                }
                self.pagerFraction = 0.0
                self.pagerFractionOffset = 0.0
                let transition = ComponentTransition(animation: .curve(duration: 0.45, curve: .spring))
                self.requestUpdate(transition: transition)
                self.headerHost?.tabsView?.updateTabSwitchFraction(fraction: 0.0, isDragging: false, transition: transition)
                self.pinnedFractionMaybeChanged(transition: transition)
            default:
                break
            }
        }

        // MARK: The current page's callbacks

        private func unwire(_ page: ChatListV2PageView) {
            let listView = page.listView
            listView.onOffsetChanged = nil
            listView.shouldStopRelease = nil
            listView.onScrollingEnded = nil
            listView.onDragBegan = nil
            listView.onDragEnded = nil
            listView.onFlightBraked = nil
            listView.onFlightTick = nil
            page.onFlightChanged = nil
            self.contentsReadyDisposable?.dispose()
            self.contentsReadyDisposable = nil
            if self.wiredPage === page {
                self.wiredPage = nil
            }
        }

        private func wire(_ page: ChatListV2PageView) {
            self.wiredPage = page
            if let component = self.component {
                let shared = component.shared
                self.contentsReadyDisposable?.dispose()
                self.contentsReadyDisposable = (page.contentsReady.get()
                |> filter { $0 }
                |> take(1)).startStrict(next: { _ in
                    shared.listContentsReady.set(true)
                })
            }
            let listView = page.listView
            listView.onOffsetChanged = { [weak self, weak listView] offset, transition in
                guard let self, let listView else {
                    return
                }
                if listView.coreList.isScrollFlightActive {
                    // The flight's recording (or its ticks) owns the header.
                    return
                }
                self.updateStoriesPull(offset: offset, listView: listView)
                if self.inlinePage != nil {
                    self.applyHeaderOffset(transition: ComponentTransition(transition))
                } else {
                    self.headerHost?.apply(offset: offset, transition: ComponentTransition(transition))
                }
                if listView.isTracking {
                    self.updateOverscrollActions(offset: offset, listView: listView)
                }
                self.listReportedForPinnedTint(transition, listView: listView)
                self.page?.visibleRowsMaybeChanged()
                self.runBakeProbeIfNeeded()
            }
            listView.shouldStopRelease = { [weak self, weak listView] offset, velocity in
                // Not under a forum open inline, which has the header (CLCN:2433-2437).
                guard let self, let listView, self.inlinePage == nil, !self.supportListIsNarrow else {
                    return false
                }
                return chatListV2ReleaseStops(offset: offset, velocityPointsPerMs: velocity, storiesInset: listView.storiesInset)
            }
            listView.onScrollingEnded = { [weak self, weak listView] in
                // The next turn: a flight's end is reported before the header's recording settles on it.
                DispatchQueue.main.async {
                    guard let self, let listView, listView === self.page?.listView, !listView.isMoving, let headerHost = self.headerHost else {
                        return
                    }
                    if self.storiesPull.inset == 0.0 {
                        // The pull is over: flights are recorded again.
                        listView.coreList.physicsScrollEngine?.decelerationMode = .keyframe
                    }
                    // Nor does it snap to the header's folds under the inline forum (CLCN:2475-2479).
                    if self.inlinePage == nil, !self.supportListIsNarrow, let target = chatListV2SnapTarget(offset: listView.offset, storiesInset: listView.storiesInset, storiesUnlocked: headerHost.storiesUnlocked) {
                        if listView.coreList.physicsScrollEngine?.decelerationMode == .stepped {
                            // The pull is on: the header follows each frame, and the stories strip animates only so (it
                            // drops a pass's transition and jumped while the rows slid). The engine's animated scroll
                            // reports every frame, as ListView's `scrollToOffsetFromTop(_:animated: true)` did.
                            listView.animateScroll(toOffset: target)
                        } else {
                            listView.scroll(toOffset: target, transition: .uiKitScroll(duration: 0.3))
                        }
                    }
                }
            }
            listView.onDragBegan = { [weak self, weak listView, weak page] in
                // A drag is not a tap.
                page?.selectionRecognizer.cancel()
                guard let self, let listView, let page else {
                    return
                }
                if let component = self.component {
                    self.storiesPull.dragBegan(storiesShown: component.shared.storiesShown)
                    self.applyStoriesPull(listView: listView)
                }
                // Scrolling closes an open swipe (reference 4.4).
                page.data.interactionHost.updateState { state in
                    var state = state
                    state.peerIdWithRevealedOptions = nil
                    return state
                }
                self.allowOverscrollItemExpansion = true
                // Not while a hidden row waits to be revealed: the pull reveals it first (CLCN:2454-2462).
                self.allowOverscrollStoryExpansion = !page.hasItemsToBeRevealed()
                if let bake = self.headerHost?.bake, bake.isBaked {
                    bake.end(at: chatListV2HeaderInput(listView.offset))
                }
            }
            listView.onDragEnded = { [weak self] in
                self?.allowOverscrollItemExpansion = false
                self?.allowOverscrollStoryExpansion = false
            }
            page.onFlightChanged = { [weak self, weak listView] flight in
                guard let self, let listView else {
                    return
                }
                // The flight sets the tint from its sampling ticks; at its end (a landing, or a catch whose brake CoreList
                // has already written as the offset) once more, as nothing reports after a catch.
                if flight != nil {
                    self.stopPinnedTintLink()
                } else {
                    self.pinnedFractionMaybeChanged(transition: .immediate)
                }
                if ChatListV2DebugSwitches.disablesBake {
                    if let flight {
                        self.flightTimeline = listView.referenceTimeline(flight.timeline)
                    } else {
                        self.flightTimeline = nil
                        self.headerHost?.apply(offset: listView.offset, transition: .immediate)
                    }
                    return
                }
                guard let bake = self.headerHost?.bake else {
                    return
                }
                if let flight {
                    if let timeline = listView.referenceTimeline(flight.timeline) {
                        bake.bake(timeline, clock: listView.flightClock)
                        self.logBake(bake)
                    } else {
                        // The first row is not loaded: the whole flight is past the header, which stays folded.
                        bake.end(at: chatListV2HeaderInput(.unknown))
                    }
                } else {
                    bake.settle(at: chatListV2HeaderInput(listView.offset))
                }
            }
            listView.onFlightBraked = { [weak self, weak listView] braked in
                guard let self, let listView, !ChatListV2DebugSwitches.disablesBake, let bake = self.headerHost?.bake else {
                    return
                }
                if let timeline = listView.referenceTimeline(braked.timeline) {
                    bake.brake(to: timeline, clock: listView.flightClock)
                    self.logBake(bake)
                }
            }
            listView.onFlightTick = { [weak self] time in
                guard let self else {
                    return
                }
                // CoreList reseeds its offset to the flight's sample before this tick: the presented frames are where the
                // rows are, at the flight's own rate (120 Hz on ProMotion).
                self.pinnedFractionMaybeChanged(transition: .immediate)
                if ChatListV2DebugSwitches.disablesBake {
                    guard let timeline = self.flightTimeline, let offset = timeline.state(at: time).first else {
                        return
                    }
                    self.headerHost?.apply(offset: .known(offset), transition: .immediate)
                } else {
                    self.headerHost?.bake?.tick(at: time)
                }
                self.page?.visibleRowsMaybeChanged()
            }
        }

        /// The inline forum's list, wired as the current folder page is for what applies to a forum (CLCN:2568-2585; no
        /// stories, its header input blended rather than recorded): a slow release stops, the fold snaps, a drag cancels
        /// a tap and closes an open swipe, and a pull past −40 reveals the hidden General topic once per drag.
        private func wireInline(_ page: ChatListV2PageView) {
            let listView = page.listView
            listView.onOffsetChanged = { [weak self, weak listView, weak page] offset, transition in
                guard let self, let listView, let page else {
                    return
                }
                self.applyHeaderOffset(transition: ComponentTransition(transition))
                self.listReportedForPinnedTint(transition, listView: listView)
                if listView.isTracking, self.allowOverscrollItemExpansion, case let .known(value) = offset, value <= -40.0 {
                    self.allowOverscrollItemExpansion = false
                    page.revealScrollHiddenItem()
                }
                page.visibleRowsMaybeChanged()
            }
            listView.shouldStopRelease = { [weak listView] offset, velocity in
                guard let listView else {
                    return false
                }
                return chatListV2ReleaseStops(offset: offset, velocityPointsPerMs: velocity, storiesInset: listView.storiesInset)
            }
            listView.onScrollingEnded = { [weak self, weak listView] in
                DispatchQueue.main.async {
                    guard let self, let listView, listView === self.inlinePage?.listView, !listView.isMoving else {
                        return
                    }
                    if let target = chatListV2SnapTarget(offset: listView.offset, storiesInset: listView.storiesInset, storiesUnlocked: false) {
                        listView.scroll(toOffset: target, transition: .uiKitScroll(duration: 0.3))
                    }
                }
            }
            listView.onDragBegan = { [weak self, weak page] in
                page?.selectionRecognizer.cancel()
                guard let self, let page else {
                    return
                }
                // Scrolling closes an open swipe (reference 4.4).
                page.data.interactionHost.updateState { state in
                    var state = state
                    state.peerIdWithRevealedOptions = nil
                    return state
                }
                self.allowOverscrollItemExpansion = true
            }
            listView.onDragEnded = { [weak self] in
                self?.allowOverscrollItemExpansion = false
            }
        }

        /// The page the keyboard's chat shortcuts act on (`effectiveContainerNode.currentItemNode`): the inline forum's
        /// while it is open.
        var keyboardPage: ChatListV2PageView? {
            return self.inlinePage ?? self.page
        }

        /// A theme or language change reaches every loaded page.
        func updatePresentationData(_ presentationData: PresentationData) {
            self.forEachPage { page in
                page.updatePresentationData(presentationData)
            }
        }

        /// Every loaded page, the inline forum's included.
        func forEachPage(_ f: (ChatListV2PageView) -> Void) {
            for (_, page) in self.pages {
                f(page)
            }
            if let inlinePage = self.inlinePage {
                f(inlinePage)
            }
        }

        /// After archiving: the archive row's avatar plays its animation (`ChatListControllerNode.playArchiveAnimation`).
        func playArchiveAnimation() {
            guard let coreList = self.page?.listView.coreList else {
                return
            }
            for view in coreList.loadedItemViews {
                if let rowView = view as? ListViewItemCoreListView, let itemNode = rowView.itemNode as? ChatListItemNode {
                    itemNode.playArchiveAnimation()
                }
            }
        }

        func clearRowHighlight() {
            self.page?.selectionRecognizer.clearHighlight(animated: true)
        }

        /// The status bar tap and the tab's re-tap: the stories strip back to its start, the list to its top.
        func scrollToTop() {
            if let headerView = self.headerHost?.headerView, let componentView = headerView.headerContent.view as? ChatListHeaderComponent.View, let storyPeerListView = componentView.storyPeerListView() {
                storyPeerListView.scrollToTop()
            }
            if let inlinePage = self.inlinePage {
                inlinePage.scrollToTop()
            } else {
                self.page?.scrollToTop()
            }
        }

        var currentOffset: ChatListV2ScrollOffset? {
            return self.page?.listView.offset
        }

        /// The overscroll's actions while a finger pulls (CLCN:2353-2472): pulled past the strip's second stage, the focused
        /// peer's stories open, once per drag and not under the inline forum; past its first stage, or −40 without stories,
        /// hidden rows are revealed once per drag (and take the place of the story while there are any).
        private func updateOverscrollActions(offset: ChatListV2ScrollOffset, listView: ChatListV2ListView) {
            guard let page = self.page, let component = self.component else {
                return
            }
            var allowed = false
            var overscrollSelectedId: EnginePeer.Id?
            if let headerView = self.headerHost?.headerView, let componentView = headerView.headerContent.view as? ChatListHeaderComponent.View, let storyPeerListView = componentView.storyPeerListView() {
                overscrollSelectedId = storyPeerListView.overscrollSelectedId
                allowed = storyPeerListView.overscrollHiddenChatItemsAllowed
            }
            if page.hasItemsToBeRevealed() {
                overscrollSelectedId = nil
            }
            if let peerId = overscrollSelectedId {
                if self.allowOverscrollStoryExpansion && self.inlinePage == nil {
                    self.allowOverscrollStoryExpansion = false
                    self.allowOverscrollItemExpansion = false
                    HapticFeedback().tap()
                    (self.environment?.controller() as? ChatListV2Screen)?.openStories(peerId: peerId)
                }
                return
            }
            guard self.allowOverscrollItemExpansion else {
                return
            }
            if !allowed && !component.shared.storiesShown, case let .known(value) = offset, value + listView.storiesInset <= -40.0 {
                allowed = true
            }
            if allowed {
                self.allowOverscrollItemExpansion = false
                page.revealScrollHiddenItem()
            }
        }

        private var lastPinnedFraction: CGFloat?
        /// The tint follows the rows every frame while they move or an animated pass runs (main thread).
        private var pinnedTintTracking = ChatListV2LiveTracking()
        private var pinnedTintLink: SharedDisplayLinkDriver.Link?
        private var inlineAwaitsPinnedFraction = false

        /// The header's edge tint follows the pinned rows (`ChatListContainerNode.pinnedHeaderDisplayFraction`): during a
        /// swipe, a blend of the current page's and the neighbour's being revealed.
        /// A list's offset report: one writer of the tint per frame (`chatListV2PinnedTintAction`). A drag's frame and a
        /// rest set it at once; an animated pass's report starts the per-frame link, as the rows reach the header only as
        /// its animation runs (a scroll to the top from far away), and the link's first tick sets it.
        private func listReportedForPinnedTint(_ transition: CoreListTransition, listView: ChatListV2ListView) {
            switch chatListV2PinnedTintAction(passDuration: transition.isImmediate ? nil : transition.duration, isTracking: listView.isTracking, linkRunning: self.pinnedTintLink != nil) {
            case .setNow:
                self.pinnedFractionMaybeChanged(transition: .immediate)
            case let .trackPass(duration):
                self.trackPinnedTint(for: duration)
            case .stopLinkAndSetNow:
                self.stopPinnedTintLink()
                self.pinnedFractionMaybeChanged(transition: .immediate)
            case .leaveToLink:
                break
            }
        }

        /// The link follows the rows every display frame (the display's maximum rate) until they stop and `duration` (an
        /// animated pass's, stretched as Slow Animations stretch CoreList's) has passed.
        private func trackPinnedTint(for duration: Double) {
            self.pinnedTintTracking.extend(until: CACurrentMediaTime() + duration * UIView.animationDurationFactor() + 0.05)
            if self.pinnedTintLink == nil {
                self.pinnedTintLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                    self?.pinnedTintTick()
                })
            }
        }

        private func stopPinnedTintLink() {
            self.pinnedTintLink?.invalidate()
            self.pinnedTintLink = nil
        }

        private func pinnedTintTick() {
            self.pinnedFractionMaybeChanged(transition: .immediate, live: true)
            let isMoving = (self.page?.listView.isMoving ?? false) || (self.inlinePage?.listView.isMoving ?? false)
            if !self.pinnedTintTracking.continues(at: CACurrentMediaTime(), isMoving: isMoving) {
                self.stopPinnedTintLink()
            }
        }

        /// `live`: from where the rows are drawn this frame (the tint link); otherwise as CoreList presents them.
        private func pinnedFractionMaybeChanged(transition: ComponentTransition, live: Bool = false) {
            guard let page = self.page, let headerView = self.headerHost?.headerView, let component = self.component else {
                return
            }
            // While the link follows a pass it is the one writer; an immediate set from elsewhere (an update laying the
            // inline forum out) would read frames without the rows' slides for a frame.
            if !live, self.pinnedTintLink != nil, transition.animation.isImmediate {
                return
            }
            var transition = transition
            // A forum covering the folder's list entirely leaves it no weight.
            var fraction: CGFloat = (self.inlinePage != nil && self.inlineFraction >= 1.0) ? 0.0 : page.pinnedScrollFraction(live: live)
            if self.pagerFraction != 0.0, let order = component.shared.folders?.order, let selectedIndex = order.firstIndex(of: component.shared.selectedFolder) {
                let neighbourIndex = self.pagerFraction < 0.0 ? selectedIndex + 1 : selectedIndex - 1
                if neighbourIndex >= 0 && neighbourIndex < order.count, let neighbour = self.pages[order[neighbourIndex]] {
                    let amount = min(1.0, abs(self.pagerFraction))
                    fraction = (1.0 - amount) * fraction + amount * neighbour.pinnedScrollFraction(live: live)
                }
            }
            // The forum open inline blends in by its slide (CLCN:2507-2525).
            if let inlinePage = self.inlinePage {
                if self.inlineAwaitsPinnedFraction {
                    // Until its first rows the forum reads as having no pinned rows, and the header would head for the
                    // wrong colour; the first real value animates in as the forum slides.
                    if inlinePage.listView.loadedRange == nil {
                        return
                    }
                    self.inlineAwaitsPinnedFraction = false
                    if transition.animation.isImmediate {
                        transition = ComponentTransition(animation: .curve(duration: 0.5, curve: .spring))
                    }
                }
                fraction = (1.0 - self.inlineFraction) * fraction + self.inlineFraction * inlinePage.pinnedScrollFraction(live: live)
            }
            if self.lastPinnedFraction != fraction {
                self.lastPinnedFraction = fraction
                headerView.updateEdgeEffectForPinnedFraction(pinnedFraction: fraction, transition: transition)
            }
        }

        func setIsShown(_ isShown: Bool) {
            if self.isShown == isShown {
                return
            }
            self.isShown = isShown
            self.page?.setIsShown(isShown)
            self.inlinePage?.setIsShown(isShown)
            if isShown && !self.hasAppeared {
                // The neighbours load once the screen has appeared.
                self.hasAppeared = true
                self.updatePages(transition: .immediate)
            }
        }

        /// All Chats' history preload (only its page fills it), whichever page exists.
        private let rootPreloadItems = Promise<[ChatHistoryPreloadItem]>([])

        var historyPreloadItems: Signal<[ChatHistoryPreloadItem], NoError>? {
            return self.rootPreloadItems.get()
        }

        /// The pull's rule at every offset change (`ChatListV2StoriesPull`, CLCN:272-333).
        private func updateStoriesPull(offset: ChatListV2ScrollOffset, listView: ChatListV2ListView) {
            guard let component = self.component else {
                return
            }
            self.storiesPull.offsetChanged(offset, isTracking: listView.isTracking, storiesShown: component.shared.storiesShown)
            self.applyStoriesPull(listView: listView)
        }

        /// The pull's inset to the list and its expansion to the header. While the pull is on, and only then, the list
        /// decelerates stepped on the main thread: its releases move the strip, whose recording would cost tens of
        /// milliseconds (the strip lays out at every vertex), so the header follows each frame as on the old screen.
        private func applyStoriesPull(listView: ChatListV2ListView) {
            self.headerHost?.allowsAvatarsExpansion = self.storiesPull.startedAtTop
            if listView.storiesInset != self.storiesPull.inset {
                listView.setStoriesInset(self.storiesPull.inset)
            }
            if self.storiesPull.inset != 0.0 {
                if !listView.coreList.isScrollFlightActive {
                    listView.coreList.physicsScrollEngine?.decelerationMode = .stepped
                }
            } else if !listView.coreList.isScrollFlightActive {
                // As soon as the pull ends, under the finger too, so the release flies; and during a fling that started
                // in the pull, which the engine then hands to a keyframe flight on the same path. Left stepped until the
                // scroll ended, the rest of such a fling ran on the main thread and every turn longer than a frame froze
                // it (iPhone Duo, 2026-11-23: 35-47 ms turns mid-fling).
                listView.coreList.physicsScrollEngine?.decelerationMode = .keyframe
            }
        }

        private func logBake(_ bake: MotionBake) {
            if ChatListV2DebugSwitches.logsBakes, let cost = bake.lastCost {
                let breakdown = bake.lastCostBreakdown ?? (0.0, 0.0, 0.0)
                NSLog("CHATLIST-BAKE vertices=%d passes=%d ms=%.2f cpu=%.2f pass=%.2f capture=%.2f install=%.2f", cost.vertices, cost.passes, cost.milliseconds, cost.cpuMilliseconds, breakdown.pass, breakdown.capture, breakdown.install)
            }
        }

        /// DEBUG (`TG_CHATLIST_BAKE_PROBE=1`): one recording over the stories strip's range at the first resting offset,
        /// for the cost of the most expensive pass (the strip lays out at every vertex); then the header goes back.
        private func runBakeProbeIfNeeded() {
            guard ChatListV2DebugSwitches.bakeProbe, !self.didRunBakeProbe, let headerHost = self.headerHost, let bake = headerHost.bake, let listView = self.page?.listView, case .known = listView.offset else {
                return
            }
            self.didRunBakeProbe = true
            let wasAllowing = headerHost.allowsAvatarsExpansion
            headerHost.allowsAvatarsExpansion = true
            let count = 60
            let vertices = (0 ... count).map { index -> MotionTimeline.Vertex in
                let t = Double(index) / Double(count) * 0.5
                let fraction = 1.0 - pow(1.0 - Double(index) / Double(count), 3.0)
                return MotionTimeline.Vertex(t: t, channels: [CGFloat(-150.0 + 150.0 * fraction)])
            }
            bake.bake(MotionTimeline(beginTime: listView.flightClock.convertTime(CACurrentMediaTime(), from: nil), vertices: vertices), clock: listView.flightClock)
            self.logBake(bake)
            headerHost.allowsAvatarsExpansion = wasAllowing
            bake.end(at: chatListV2HeaderInput(listView.offset))
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
